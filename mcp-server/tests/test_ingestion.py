"""Storage integrity and HTTP boundary tests without third-party dependencies."""

import copy
import json
import tempfile
import threading
import unittest
from concurrent.futures import ThreadPoolExecutor
from http.client import HTTPConnection
from pathlib import Path

from fx_analyzer_mcp.receiver import make_server
from fx_analyzer_mcp.storage import MAX_BYTES, SnapshotConflict, SnapshotStore, ValidationError, decode_snapshot

EXAMPLE = Path(__file__).resolve().parents[1] / "examples" / "snapshot.json"


class StoreTests(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory()
        self.addCleanup(self.temp.cleanup)
        self.store = SnapshotStore(Path(self.temp.name) / "records.sqlite3")
        self.snapshot = decode_snapshot(EXAMPLE.read_bytes())

    def test_retry_is_idempotent_and_edits_preserve_history(self):
        first = self.store.save(self.snapshot)
        self.assertTrue(first["inserted"])
        self.assertEqual(self.store.save(self.snapshot), {**first, "inserted": False})
        changed = copy.deepcopy(self.snapshot)
        changed["objects"][0]["description"] = "修正した理由"
        with self.assertRaises(SnapshotConflict):
            self.store.save(changed)
        changed["event_id"] = "demo-0002"
        changed["captured_at"] = "2026-11-09T10:06:00+09:00"
        self.store.save(changed)
        rows = self.store.recent("USDJPY")
        self.assertEqual(len(rows), 2)
        self.assertEqual(rows[0]["snapshot"]["objects"][0]["description"], "修正した理由")
        self.assertEqual(rows[1]["snapshot"], self.snapshot)

    def test_capture_time_controls_order_and_as_of(self):
        later = copy.deepcopy(self.snapshot)
        later.update(event_id="later", captured_at="2026-11-09T10:10:00+09:00")
        self.store.save(later)
        self.store.save(self.snapshot)
        self.assertEqual(self.store.recent("USDJPY", limit=1)[0]["snapshot"]["event_id"], "later")
        rows = self.store.recent("USDJPY", as_of="2026-11-09T01:07:00Z")
        self.assertEqual([r["snapshot"]["event_id"] for r in rows], ["demo-0001"])
        self.assertEqual(self.store.recent("USDJPY", source_id="another"), [])
        self.assertEqual(self.store.recent("USDJPY", chart_id="another"), [])

    def test_concurrent_duplicate_deliveries(self):
        with ThreadPoolExecutor(max_workers=4) as pool:
            results = list(pool.map(lambda _: self.store.save(self.snapshot), range(8)))
        self.assertEqual(sum(result["inserted"] for result in results), 1)
        self.assertEqual(len(self.store.recent("USDJPY")), 1)

    def test_invalid_payloads_do_not_create_database(self):
        bad_values = []
        for update in ({"schema_version": 2}, {"captured_at": "2026-11-09T10:05:02"}, {"bars": []}, {"extra": 1}):
            bad_values.append({**self.snapshot, **update})
        bad_bar = copy.deepcopy(self.snapshot)
        bad_bar["bars"][0]["high"] = 100
        bad_values.append(bad_bar)
        bad_sma = copy.deepcopy(self.snapshot)
        bad_sma["bars"][0]["sma21"] = float("nan")
        bad_values.append(bad_sma)
        duplicate = copy.deepcopy(self.snapshot)
        duplicate["objects"].append(duplicate["objects"][0])
        bad_values.append(duplicate)
        for payload in bad_values:
            with self.subTest(payload=payload):
                with self.assertRaises(ValidationError):
                    self.store.save(payload)
        self.assertFalse(self.store.path.exists())

    def test_bad_json_and_duplicate_keys(self):
        for raw in (b"{", b"\xff", b'{"schema_version":1,"schema_version":2}', b" " * (MAX_BYTES + 1)):
            with self.assertRaises(ValidationError):
                decode_snapshot(raw)

    def test_empty_database_read_has_no_side_effect(self):
        self.assertEqual(self.store.recent("USDJPY"), [])
        self.assertFalse(self.store.path.exists())
        with self.assertRaises(ValidationError):
            self.store.recent("USDJPY", limit=21)

    def test_ea_trend_ray_and_unknown_arrow_direction(self):
        payload = copy.deepcopy(self.snapshot)
        payload["objects"][0]["direction"] = "unknown"
        payload["objects"].append({
            "name": "trend-1", "kind": "trend_line", "description": '抵抗線 "確認"\n次の足を待つ',
            "anchors": [
                {"time": "2026-11-09T09:00:00+09:00", "price": 150.5},
                {"time": "2026-11-09T10:00:00+09:00", "price": 150.4},
            ],
            "ray_right": True,
        })
        self.store.save(decode_snapshot(json.dumps(payload, ensure_ascii=False).encode("utf-8")))
        self.assertEqual(self.store.recent("USDJPY")[0]["snapshot"], payload)
        for invalid in (1, "true", None):
            payload["objects"][-1]["ray_right"] = invalid
            with self.assertRaises(ValidationError):
                self.store.save(payload)


class ReceiverTests(unittest.TestCase):
    def setUp(self):
        StoreTests.setUp(self)
        self.token = "test-token-" + "x" * 32
        self.server = make_server(self.store, self.token, port=0)
        self.thread = threading.Thread(target=self.server.serve_forever, daemon=True)
        self.thread.start()
        self.addCleanup(self.stop_server)

    def stop_server(self):
        self.server.shutdown()
        self.server.server_close()
        self.thread.join(timeout=5)

    def request(self, payload=None, token=None, path="/v1/snapshots", content_type="application/json", extra_headers=None):
        body = json.dumps(payload or self.snapshot, ensure_ascii=False).encode("utf-8")
        headers = {"Content-Type": content_type, "Authorization": f"Bearer {self.token if token is None else token}"}
        headers.update(extra_headers or {})
        conn = HTTPConnection("127.0.0.1", self.server.server_port, timeout=5)
        try:
            conn.request("POST", path, body, headers)
            response = conn.getresponse()
            return response.status, json.loads(response.read())
        finally:
            conn.close()

    def test_http_create_retry_conflict(self):
        self.assertEqual(self.request()[0], 201)
        self.assertEqual(self.request()[0], 200)
        changed = {**self.snapshot, "objects": []}
        self.assertEqual(self.request(changed)[0], 409)
        self.assertEqual(self.store.recent("USDJPY")[0]["snapshot"], self.snapshot)

    def test_http_rejections_do_not_write(self):
        self.assertEqual(self.request(token="wrong")[0], 401)
        self.assertEqual(self.request(path="/unknown")[0], 404)
        self.assertEqual(self.request(content_type="text/plain")[0], 415)
        self.assertEqual(self.request({**self.snapshot, "bars": []})[0], 400)
        self.assertEqual(self.request(extra_headers={"Content-Length": str(MAX_BYTES + 1)})[0], 413)
        self.assertFalse(self.store.path.exists())


if __name__ == "__main__":
    unittest.main()
