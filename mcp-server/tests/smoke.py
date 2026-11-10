"""Exercise discovery and tools over a real stdio MCP connection."""

import asyncio
import json
import os
import sys
import tempfile
from pathlib import Path

from mcp import Client
from mcp.client.stdio import StdioServerParameters

from fx_analyzer_mcp.storage import SnapshotStore, decode_snapshot


async def main() -> None:
    with tempfile.TemporaryDirectory() as folder:
        await check_connection(Path(folder) / "smoke.sqlite3")


async def check_connection(database: Path) -> None:
    example = Path(__file__).resolve().parents[1] / "examples" / "snapshot.json"
    snapshot = decode_snapshot(example.read_bytes())
    SnapshotStore(database).save(snapshot)
    parameters = StdioServerParameters(
        command=sys.executable,
        args=["-m", "fx_analyzer_mcp.server"],
        env={**os.environ, "FX_ANALYZER_DB": str(database)},
    )
    async with Client(parameters) as client:
        tools = await client.list_tools()
        names = {tool.name for tool in tools.tools}
        expected = {"get_server_status", "get_analysis_settings", "get_recent_snapshots"}
        assert expected <= names, names
        for name in sorted(expected):
            arguments = {"symbol": "USDJPY"} if name == "get_recent_snapshots" else {}
            result = await client.call_tool(name, arguments)
            assert not result.is_error, result
            if name == "get_recent_snapshots":
                data = result.structured_content or json.loads(result.content[0].text)
                assert data["count"] == 1, data
                assert data["snapshots"][0]["snapshot"] == snapshot, data
            print(f"PASS: {name}")


if __name__ == "__main__":
    asyncio.run(main())
