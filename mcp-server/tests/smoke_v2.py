"""Real stdio MCP -> refresh file -> simulated EA -> collector -> frozen context."""

import asyncio
import json
import os
import sys
import tempfile
from pathlib import Path

from mcp import Client
from mcp.client.stdio import StdioServerParameters

from fx_analyzer_mcp.bridge import Config, FileBridge, atomic_write
from fx_analyzer_mcp.deltas import canonical
from test_deltas import example


async def main():
    with tempfile.TemporaryDirectory() as folder:
        cfg = Config(Path(folder) / "bridge", Path(folder) / "v2.sqlite3")
        bridge = FileBridge(cfg)
        event = example()
        path = bridge.chart_folder("test-mt4", "chart-1") / "outbox" / "00000000000000000001.json"
        atomic_write(path, canonical(event).encode("utf-8"))
        bridge.collect_once()
        parameters = StdioServerParameters(command=sys.executable, args=["-m", "fx_analyzer_mcp.server"],
            env={**os.environ, "FX_ANALYZER_CONFIG": "", "FX_ANALYZER_V2_DB": str(cfg.database), "FX_ANALYZER_BRIDGE_ROOT": str(cfg.bridge_root)})
        async with Client(parameters) as client:
            async def call(name, arguments):
                result = await client.call_tool(name, arguments)
                assert not result.is_error, result
                return result.structured_content or json.loads(result.content[0].text)
            target = {"source_id": "test-mt4", "chart_id": "chart-1", "symbol": "USDJPY"}
            current = await call("get_market_context", target)
            assert current["event_id"] == event["event_id"]
            assert len(current["bars"]) == 6
            objects = await call("get_chart_objects", target)
            assert objects["objects"][0]["description"] == event["objects_upsert"][0]["description"]
            request = await call("prepare_analysis_context", {**target, "wait_seconds": 0})
            assert request["status"] == "pending"
            request_file = path.parent.parent / "requests" / (request["id"] + ".req")
            assert request_file.exists()
            response = example(2, mode="delta", previous=event["event_id"])
            response.update(bars_upsert=[], objects_upsert=[], request_ids=[request["id"]])
            atomic_write(path.with_name("00000000000000000002.json"), canonical(response).encode("utf-8"))
            bridge.collect_once()
            ready = await call("get_refresh_status", {"request_id": request["id"]})
            assert ready["status"] == "complete"
            assert ready["context"]["event_id"] == response["event_id"]
            assert ready["context"]["freshness"] == "ready"
            reports = await call("get_latest_analysis", target)
            assert reports["status"] == "no_analysis"
            print("PASS: MCP market context, Japanese objects, refresh request, file ingestion and committed response")


if __name__ == "__main__":
    asyncio.run(main())
