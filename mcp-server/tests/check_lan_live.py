"""Temporary TLS MCP bound to this PC's LAN IP, using the live local DB."""

import argparse
import asyncio
import json
import os
import ssl
import subprocess
import sys
import tempfile
from pathlib import Path

import httpx2
from mcp import ClientSession
from mcp.client.streamable_http import streamable_http_client

from fx_analyzer_mcp.bridge import load_config
from fx_analyzer_mcp.deployment import configure, toml_string


async def check(host: str, port: int):
    cfg = load_config()
    if not cfg.targets:
        raise RuntimeError("No configured target")
    target = cfg.targets[0]
    with tempfile.TemporaryDirectory(prefix="fx-lan-check-") as folder:
        runtime = Path(folder)
        config = configure(runtime, cfg.bridge_root, host, target["symbol"], target["source_id"], target["chart_id"], port)
        config.write_text(config.read_text(encoding="utf-8").replace('v2_db = "data/fx-analyzer-v2.sqlite3"', "v2_db = " + toml_string(cfg.database)), encoding="utf-8")
        token = (runtime / "secrets/mcp-token.txt").read_text(encoding="ascii").strip()
        tls = ssl.create_default_context(cafile=str(runtime / "ca.pem"))
        url = f"https://{host}:{port}/mcp"
        with (runtime / "server.log").open("wb") as log:
            process = subprocess.Popen([sys.executable, "-m", "fx_analyzer_mcp.lan", "--config", str(config)],
                stdout=log, stderr=log, creationflags=subprocess.CREATE_NO_WINDOW if os.name == "nt" else 0)
            try:
                async with httpx2.AsyncClient(verify=tls, trust_env=False, timeout=5) as http:
                    for _ in range(100):
                        try:
                            response = await http.get(url)
                            if response.status_code == 401:
                                break
                        except httpx2.HTTPError:
                            pass
                        if process.poll() is not None:
                            raise RuntimeError("Temporary LAN MCP exited")
                        await asyncio.sleep(.1)
                    else:
                        raise RuntimeError("LAN MCP listener did not respond")
                    assert (await http.get(url)).status_code == 401
                    assert (await http.get(url, headers={"Authorization": "Bearer incorrect"})).status_code == 401
                    print(json.dumps({"url": url, "tls_verified": True, "unauthorized_rejected": True}), flush=True)
                async with httpx2.AsyncClient(verify=tls, trust_env=False, headers={"Authorization": "Bearer " + token}, timeout=20) as http:
                    async with streamable_http_client(url, http_client=http) as (read, write):
                        async with ClientSession(read, write) as session:
                            await session.initialize()
                            tools = await session.list_tools()
                            async def call(name, args):
                                result = await session.call_tool(name, args)
                                if result.is_error:
                                    raise RuntimeError("MCP call failed: " + name)
                                return result.structured_content or json.loads(result.content[0].text)
                            status = await call("get_server_status", {})
                            market = await call("get_market_context", target)
                            print(json.dumps({"tools": len(tools.tools), "collector": status["file_service"].get("status"),
                                "symbol": market.get("symbol"), "timeframes": list(market.get("bars", {})), "objects": len(market.get("objects", []))}), flush=True)
                            request = await call("prepare_analysis_context", {**target, "wait_seconds": 2})
                            for _ in range(12):
                                if request["status"] != "pending":
                                    break
                                await asyncio.sleep(1)
                                request = await call("get_refresh_status", {"request_id": request["id"]})
                            context = request.get("context", {})
                            print(json.dumps({"refresh": request["status"], "freshness": context.get("freshness"), "captured_at": context.get("captured_at")}), flush=True)
                            if request["status"] != "complete" or context.get("freshness") != "ready":
                                raise RuntimeError("Live EA refresh was not confirmed")
            finally:
                if process.poll() is None:
                    process.terminate()
                process.wait(timeout=10)
        print("Temporary LAN listener stopped; existing collector and stdio MCP unchanged", flush=True)


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--host", required=True)
    parser.add_argument("--port", type=int, default=8766)
    args = parser.parse_args()
    asyncio.run(check(args.host, args.port))
