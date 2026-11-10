import copy
import json
import os
import subprocess
import sys
import tempfile
import time
import unittest
from datetime import datetime, timedelta, timezone
from pathlib import Path

from fx_analyzer_mcp.analysis import HourlyAnalysis, context_health, latest_analysis, run_model
from fx_analyzer_mcp.bridge import Config, FileBridge, atomic_write
from fx_analyzer_mcp.deltas import EventStore, MissingBase, canonical, decode_event, now_utc
from fx_analyzer_mcp.storage import SnapshotConflict, TIMEFRAMES, ValidationError
from fx_analyzer_mcp.service import singleton


def example(sequence=1, *, mode="baseline", previous=None, captured=None, stream="chart-1-1"):
    captured = captured or now_utc()
    opened = (datetime.fromisoformat(captured) - timedelta(minutes=5)).isoformat()
    return {
        "schema_version": 2, "source_id": "test-mt4", "chart_id": "chart-1", "symbol": "USDJPY",
        "event_id": f"chart-1-{sequence}", "event_sequence": sequence, "stream_id": stream,
        "previous_event_id": previous, "mode": mode, "captured_at": captured,
        "chart_timeframe": "M5", "sma_applied_price": "close", "settings_version": "test-close",
        "request_ids": [], "observation_status": {"connected": True, "history_complete": True, "last_tick_at": captured},
        "bars_upsert": [{"timeframe": tf, "open_time": opened, "is_closed": False,
            "open": 150.0, "high": 150.2, "low": 149.9, "close": 150.1, "sma21": 150.0, "sma75": 149.8} for tf in TIMEFRAMES],
        "objects_upsert": [{"name": "entry", "kind": "arrow", "description": '買い候補 "確認"\nまだ実売買ではない',
            "anchors": [{"time": opened, "price": 149.8}], "direction": "buy"}],
        "objects_delete": [],
    }


class DeltaFixture:
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory()
        self.addCleanup(self.temp.cleanup)
        self.config = Config(Path(self.temp.name) / "bridge", Path(self.temp.name) / "v2.sqlite3")
        self.bridge = FileBridge(self.config)
        self.store = self.bridge.store
        self.initial = example(captured=(datetime.now(timezone.utc) - timedelta(seconds=5)).isoformat())

    def delta(self, seq=2):
        result = example(seq, mode="delta", previous=f"chart-1-{seq - 1}")
        result["bars_upsert"] = []
        result["objects_upsert"] = []
        return result

    def publish(self, event):
        path = self.bridge.chart_folder(event["source_id"], event["chart_id"]) / "outbox" / f"{event['event_sequence']:020}.json"
        atomic_write(path, canonical(event).encode("utf-8"))
        return path


class DeltaTests(DeltaFixture, unittest.TestCase):
    def test_delta_dedup_and_unchanged_entities_do_not_grow(self):
        self.store.apply(self.initial)
        unchanged = self.delta()
        unchanged["bars_upsert"] = self.initial["bars_upsert"]
        unchanged["objects_upsert"] = self.initial["objects_upsert"]
        self.store.apply(unchanged)
        self.assertFalse(self.store.apply(unchanged)["inserted"])
        with self.store.connection() as conn:
            self.assertEqual(conn.execute("SELECT count(*) FROM revisions").fetchone()[0], 7)
            self.assertEqual(conn.execute("SELECT count(*) FROM events").fetchone()[0], 2)
        altered = copy.deepcopy(unchanged)
        altered["objects_delete"] = ["entry"]
        altered["objects_upsert"] = []
        with self.assertRaises(SnapshotConflict):
            self.store.apply(altered)

    def test_closed_bar_edit_and_delete_preserve_fixed_context(self):
        first = self.store.apply(self.initial)["event_pk"]
        changed = self.delta()
        changed["bars_upsert"] = [copy.deepcopy(self.initial["bars_upsert"][0])]
        changed["bars_upsert"][0].update(close=150.15, is_closed=True)
        changed["objects_delete"] = ["entry"]
        self.store.apply(changed)
        before = self.store.context("test-mt4", "chart-1", "USDJPY", event_pk=first)
        after = self.store.context("test-mt4", "chart-1", "USDJPY")
        self.assertEqual(len(before["objects"]), 1)
        self.assertEqual(after["objects"], [])
        self.assertFalse(before["bars"]["M5"][0]["is_closed"])
        self.assertTrue(after["bars"]["M5"][0]["is_closed"])
        self.assertEqual(self.store.context("test-mt4", "chart-1", "USDJPY", as_of=self.initial["captured_at"])["event_pk"], first)
        recreated = self.delta(3)
        recreated["objects_upsert"] = self.initial["objects_upsert"]
        self.store.apply(recreated)
        latest = self.store.context("test-mt4", "chart-1", "USDJPY")
        self.assertNotEqual(before["objects"][0]["object_ref"], latest["objects"][0]["object_ref"])

    def test_missing_predecessor_and_settings_change_are_not_applied(self):
        with self.assertRaises(MissingBase):
            self.store.apply(self.delta())
        self.store.apply(self.initial)
        invalid = self.delta()
        invalid["settings_version"] = "changed"
        with self.assertRaises(ValidationError):
            self.store.apply(invalid)
        with self.store.connection() as conn:
            self.assertEqual(conn.execute("SELECT count(*) FROM events").fetchone()[0], 1)

    def test_new_baseline_prevents_late_old_stream_overwrite(self):
        self.store.apply(self.initial)
        reset = example(4, stream="reset")
        reset["objects_upsert"] = []
        self.store.apply(reset)
        late = self.delta(3)
        self.assertEqual(self.store.apply(late)["disposition"], "superseded")
        self.assertEqual(self.store.context("test-mt4", "chart-1", "USDJPY")["event_id"], "chart-1-4")

    def test_empty_delta_completes_only_correlated_committed_request(self):
        self.store.apply(self.initial)
        request = self.bridge.refresh("test-mt4", "chart-1", "USDJPY")
        self.assertEqual(self.bridge.refresh_status(request["id"])["status"], "pending")
        event = self.delta()
        event["request_ids"] = [request["id"]]
        self.publish(event)
        self.assertEqual(self.bridge.collect_once()["applied"], 1)
        ready = self.bridge.refresh_status(request["id"])
        self.assertEqual(ready["status"], "complete")
        self.assertEqual(ready["context"]["event_id"], event["event_id"])
        self.store.apply(self.delta(3))
        self.assertEqual(self.bridge.refresh_status(request["id"])["context"]["event_id"], event["event_id"])

    def test_expired_and_wrong_symbol_requests_are_not_completed(self):
        self.store.apply(self.initial)
        wrong = self.bridge.refresh("test-mt4", "chart-1", "EURUSD")
        expired = self.bridge.refresh("test-mt4", "chart-1", "USDJPY")
        with self.store.connection() as conn:
            conn.execute("UPDATE refresh_requests SET expires_at=? WHERE id=?", (self.initial["captured_at"], expired["id"]))
        event = self.delta()
        event["request_ids"] = [wrong["id"], expired["id"]]
        self.store.apply(event)
        self.assertEqual(self.store.request(wrong["id"])["status"], "pending")
        self.assertEqual(self.store.request(expired["id"])["status"], "timeout")

    def test_partial_file_ignored_and_lost_receipt_recreated(self):
        path = self.publish(self.initial)
        atomic_write(path.with_suffix(".part"), b"{")
        self.assertEqual(self.bridge.collect_once()["applied"], 1)
        ack = path.parent.parent / "receipts" / (path.stem + ".ack")
        self.assertTrue(ack.exists())
        ack.unlink()
        self.assertEqual(self.bridge.collect_once()["duplicate"], 1)
        self.assertEqual(ack.read_bytes(), b"ok\n")
        self.assertEqual(self.bridge.collect_once()["rejected"], 0)

    def test_invalid_file_quarantined_and_missing_base_requests_resync(self):
        path = self.publish(self.initial)
        atomic_write(path, b"{invalid}")
        self.assertEqual(self.bridge.collect_once()["rejected"], 1)
        self.assertTrue((path.parent.parent / "rejected" / path.name).exists())
        waiting = self.publish(self.delta())
        self.assertEqual(self.bridge.collect_once()["waiting"], 1)
        requests = list((waiting.parent.parent / "requests").glob("*.req"))
        self.assertEqual(len(requests), 1)
        self.assertIn(b"baseline", requests[0].read_bytes())
        self.bridge.collect_once()
        self.assertEqual(len(list(requests[0].parent.glob("*.req"))), 1)

    def test_invalid_v2_fields_and_traversal_rejected(self):
        for patch in ({"source_id": "../escape"}, {"event_sequence": True}, {"request_ids": ["../bad"]}, {"objects_delete": ["entry"]}):
            with self.assertRaises(ValidationError):
                decode_event(canonical({**self.initial, **patch}).encode("utf-8"))

    def test_resync_baseline_is_not_starved_by_waiting_events(self):
        self.bridge.batch_limit = 2
        self.publish(self.delta(2))
        self.publish(self.delta(3))
        self.publish(example(4, stream="reset"))
        self.assertEqual(self.bridge.collect_once()["waiting"], 2)
        result = self.bridge.collect_once()
        self.assertEqual(result["applied"], 1)
        self.assertEqual(self.store.context("test-mt4", "chart-1", "USDJPY")["event_id"], "chart-1-4")
        self.bridge.collect_once()
        with self.store.connection() as conn:
            self.assertEqual(conn.execute("SELECT count(*) FROM events WHERE disposition='superseded'").fetchone()[0], 2)

    def test_service_once_cli_collects_without_model(self):
        self.publish(self.initial)
        result = subprocess.run([sys.executable, "-m", "fx_analyzer_mcp.service", "--once"],
            env={**os.environ, "FX_ANALYZER_CONFIG": "", "FX_ANALYZER_BRIDGE_ROOT": str(self.config.bridge_root), "FX_ANALYZER_V2_DB": str(self.config.database)},
            capture_output=True, timeout=10, check=True)
        self.assertEqual(json.loads(result.stdout)["applied"], 1)
        self.assertEqual(self.store.context("test-mt4", "chart-1", "USDJPY")["event_id"], self.initial["event_id"])

    def test_service_lock_rejects_second_owner(self):
        lock = Path(self.temp.name) / "service.lock"
        with singleton(lock):
            with self.assertRaises(OSError):
                with singleton(lock):
                    self.fail("second owner acquired lock")


class AnalysisTests(DeltaFixture, unittest.TestCase):
    def configure_worker(self):
        self.config.hourly_enabled = True
        self.config.model = "test-fixture-model"
        self.config.targets = [{"source_id": "test-mt4", "chart_id": "chart-1", "symbol": "USDJPY"}]
        sections = {"observed_facts": ["検証用の出力"], "theory_alignment": [], "conditional_scenarios": [], "missing_information": ["理論は未登録"]}
        self.config.analysis_command = [sys.executable, "-c", "import json,sys; data=json.load(sys.stdin); assert data['context']['symbol']=='USDJPY'; print(" + repr(json.dumps(sections, ensure_ascii=False)) + ")"]
        worker = HourlyAnalysis(self.bridge)
        self.addCleanup(worker.close)
        return worker, sections

    def complete_hourly_refresh(self):
        with self.store.connection() as conn:
            request = conn.execute("SELECT id FROM refresh_requests WHERE status='pending' ORDER BY issued_at DESC LIMIT 1").fetchone()[0]
        event = copy.deepcopy(self.initial)
        event["captured_at"] = now_utc()
        event["observation_status"]["last_tick_at"] = event["captured_at"]
        event["request_ids"] = [request]
        self.store.apply(event)

    def test_hourly_model_input_saved_and_slot_not_duplicated(self):
        worker, expected = self.configure_worker()
        worker.tick()
        self.complete_hourly_refresh()
        worker.tick()
        for _ in range(100):
            worker.finish()
            if worker.future is None:
                break
            time.sleep(.02)
        result = latest_analysis(self.store, "test-mt4", "chart-1", "USDJPY")
        self.assertEqual(result["last_success"]["result"], expected)
        self.assertIsNotNone(result["last_success"]["input_event_pk"])
        worker.tick()
        with self.store.connection() as conn:
            self.assertEqual(conn.execute("SELECT count(*) FROM analysis_jobs").fetchone()[0], 1)
            self.assertEqual(conn.execute("SELECT sum(attempts) FROM analysis_jobs").fetchone()[0], 1)

    def test_unconfigured_hourly_never_runs(self):
        self.config.hourly_enabled = True
        worker = HourlyAnalysis(self.bridge)
        self.addCleanup(worker.close)
        self.assertEqual(worker.configuration_status(), "needs_configuration")
        worker.tick()
        with self.store.connection() as conn:
            self.assertEqual(conn.execute("SELECT count(*) FROM analysis_jobs").fetchone()[0], 0)

    def test_stale_or_missing_history_is_not_ready(self):
        self.store.apply(self.initial)
        context = self.store.context("test-mt4", "chart-1", "USDJPY")
        self.assertEqual(context_health(context, 300), "ready")
        self.assertEqual(context_health(context, 300, datetime.now(timezone.utc) + timedelta(hours=1)), "stale")
        context["observation_status"]["history_complete"] = False
        self.assertEqual(context_health(context, 300), "history_incomplete")

    def test_adapter_rejects_unstructured_output(self):
        with self.assertRaisesRegex(RuntimeError, "invalid_model_output"):
            run_model([sys.executable, "-c", "print('{}')"], "fixture", {}, 5)

    def test_daily_call_budget_prevents_model_start(self):
        worker, _ = self.configure_worker()
        self.config.max_runs_per_day = 1
        worker.tick()
        self.complete_hourly_refresh()
        with self.store.connection() as conn:
            conn.execute("INSERT INTO analysis_jobs(id,source_id,chart_id,symbol,slot,config_version,status,created_at,started_at,attempts) VALUES('already-called','other','other','X','previous','old','failed',?,?,1)", (now_utc(), now_utc()))
        worker.tick()
        self.assertIsNone(worker.future)
        with self.store.connection() as conn:
            self.assertEqual(conn.execute("SELECT error FROM analysis_jobs WHERE request_id IS NOT NULL").fetchone()[0], "daily_call_limit")

    def test_restart_does_not_retry_unknown_model_call(self):
        with self.store.connection() as conn:
            conn.execute("INSERT INTO analysis_jobs(id,source_id,chart_id,symbol,slot,config_version,status,created_at) VALUES('crashed','test-mt4','chart-1','USDJPY','old','old','running',?)", (now_utc(),))
        worker = HourlyAnalysis(self.bridge)
        self.addCleanup(worker.close)
        with self.store.connection() as conn:
            row = conn.execute("SELECT status,error FROM analysis_jobs WHERE id='crashed'").fetchone()
        self.assertEqual(tuple(row), ("failed", "service_restarted_outcome_unknown"))


if __name__ == "__main__":
    unittest.main()
