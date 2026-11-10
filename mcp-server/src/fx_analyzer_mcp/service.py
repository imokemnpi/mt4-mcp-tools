"""Run the file collector and optional hourly analysis; no HTTP server required."""

import argparse
import json
import os
import sqlite3
import time
from contextlib import contextmanager
from pathlib import Path

from .analysis import HourlyAnalysis
from .bridge import FileBridge, atomic_write, load_config
from .deltas import canonical, now_utc
from .storage import MAX_BYTES, SnapshotStore, database_path, decode_snapshot


@contextmanager
def singleton(path):
    path.parent.mkdir(parents=True, exist_ok=True)
    with path.open("a+b") as handle:
        handle.seek(0)
        if os.name == "nt":
            import msvcrt
            if path.stat().st_size == 0:
                handle.write(b"0")
                handle.flush()
            handle.seek(0)
            msvcrt.locking(handle.fileno(), msvcrt.LK_NBLCK, 1)
        else:
            import fcntl
            fcntl.flock(handle, fcntl.LOCK_EX | fcntl.LOCK_NB)
        try:
            yield
        finally:
            if os.name == "nt":
                handle.seek(0)
                msvcrt.locking(handle.fileno(), msvcrt.LK_UNLCK, 1)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--once", action="store_true", help="collect files once; no model calls")
    parser.add_argument("--config", type=Path, help="configuration file")
    parser.add_argument("--import-v1-outbox", type=Path, help="archive legacy v1 JSON files without deleting originals")
    parser.add_argument("--legacy-db", type=Path, default=None)
    args = parser.parse_args()
    if args.config:
        os.environ["FX_ANALYZER_CONFIG"] = str(args.config.resolve())
    if args.import_v1_outbox:
        if not args.import_v1_outbox.is_dir():
            parser.exit(1, "Legacy outbox directory does not exist.\n")
        store = SnapshotStore(args.legacy_db or database_path())
        count = 0
        for path in sorted(args.import_v1_outbox.glob("*.json")):
            with path.open("rb") as stream:
                store.save(decode_snapshot(stream.read(MAX_BYTES + 1)))
            count += 1
        print(json.dumps({"archived": count, "original_files_preserved": True}))
        return
    config = load_config()
    bridge = FileBridge(config)
    try:
        with singleton(config.bridge_root / "service.lock"):
            if args.once:
                bridge.recover_requests()
                print(json.dumps(bridge.collect_once()))
                return
            hourly = HourlyAnalysis(bridge)
            last_heartbeat = 0.0
            print("FX Analyzer file service started", flush=True)
            try:
                while True:
                    try:
                        bridge.recover_requests()
                        counts = bridge.collect_once()
                        hourly.tick()
                        if time.monotonic() - last_heartbeat >= 5:
                            atomic_write(config.bridge_root / "service-status.json", canonical({
                                "updated_at": now_utc(), "status": "running", "collection": counts,
                                "hourly_analysis": hourly.configuration_status(),
                            }).encode("utf-8"))
                            last_heartbeat = time.monotonic()
                    except (OSError, ValueError, sqlite3.Error) as exc:
                        print("Service cycle failed: " + type(exc).__name__, flush=True)
                    time.sleep(1)
            except KeyboardInterrupt:
                pass
            finally:
                hourly.close()
    except OSError:
        parser.exit(1, "Service lock or file access unavailable; check whether another service is running.\n")


if __name__ == "__main__":
    main()
