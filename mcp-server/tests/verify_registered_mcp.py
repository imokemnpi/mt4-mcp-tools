"""Verify the user's actual registered FX MCP, including live refresh."""

import asyncio
import json
import os
from pathlib import Path
import tomllib

from mcp import Client
from mcp.client.stdio import StdioServerParameters


async def main():
    config = tomllib.loads((Path.home() / ".codex/config.toml").read_text(encoding="utf-8"))
    entry = config["mcp_servers"]["fx-analyzer"]
    env = {**os.environ, **entry.get("env", {})}
    local = tomllib.loads(Path(env["FX_ANALYZER_CONFIG"]).read_text(encoding="utf-8"))
    target = local["targets"][0]
    parameters = StdioServerParameters(command=entry["command"], args=entry.get("args", []), env=env)
    async with Client(parameters) as client:
        async def call(name, args):
            result = await client.call_tool(name, args)
            if result.is_error:
                raise RuntimeError(f"MCP tool failed: {name}")
            return result.structured_content or json.loads(result.content[0].text)
        tools = await client.list_tools()
        print(json.dumps({"registered_server": "fx-analyzer", "tool_count": len(tools.tools)}), flush=True)
        status = await call("get_server_status", {})
        print(json.dumps({"file_service": status["file_service"].get("status"), "hourly_analysis": status["hourly_analysis"]}), flush=True)
        context = await call("get_market_context", target)
        print(json.dumps({"symbol": context.get("symbol"), "timeframes": list(context.get("bars", {})), "objects": len(context.get("objects", [])), "captured_at": context.get("captured_at")}), flush=True)
        request = await call("prepare_analysis_context", {**target, "wait_seconds": 2})
        for _ in range(12):
            if request["status"] != "pending":
                break
            await asyncio.sleep(1)
            request = await call("get_refresh_status", {"request_id": request["id"]})
        ready = request.get("context", {})
        print(json.dumps({"refresh_status": request["status"], "freshness": ready.get("freshness"), "captured_at": ready.get("captured_at")}), flush=True)
        if request["status"] != "complete" or ready.get("freshness") != "ready":
            raise RuntimeError("Live refresh was not confirmed")


if __name__ == "__main__":
    asyncio.run(main())
