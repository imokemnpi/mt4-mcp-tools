"""Relay local MCP Toolkit stdio requests to the existing authenticated FX MCP."""
import http.client
import json
import os
import ssl
import sys

HOST = "10.0.0.9"
PORT = 8766
LIMIT = 16 * 1024 * 1024


def main():
    token = os.environ["FX_MCP_TOKEN"].strip()
    context = ssl.create_default_context(cafile="/fx-runtime/ca.pem")
    version = None
    while line := sys.stdin.buffer.readline(LIMIT + 1):
        if len(line) > LIMIT:
            raise ValueError("MCP request exceeds the adapter limit")
        request = json.loads(line)
        if not isinstance(request, dict):
            continue
        headers = {"Authorization": "Bearer " + token, "Content-Type": "application/json",
                   "Accept": "application/json, text/event-stream"}
        if version and request.get("method") != "initialize":
            headers["MCP-Protocol-Version"] = version
        conn = http.client.HTTPSConnection(HOST, PORT, context=context, timeout=60)
        try:
            conn.request("POST", "/mcp", line, headers)
            response = conn.getresponse()
            if response.status == 202 and "id" not in request:
                continue
            if response.status != 200 or response.headers.get_content_type() != "application/json":
                raise ValueError(f"Unexpected FX Analyzer HTTP response: {response.status}")
            raw = response.read(LIMIT + 1)
            if len(raw) > LIMIT:
                raise ValueError("MCP response exceeds the adapter limit")
            reply = json.loads(raw)
            if request.get("method") == "initialize" and "result" in reply:
                version = reply["result"]["protocolVersion"]
        except (OSError, ValueError, http.client.HTTPException) as error:
            print(f"FX Analyzer unavailable: {type(error).__name__}", file=sys.stderr)
            if "id" not in request:
                continue
            reply = {"jsonrpc":"2.0","id":request["id"],
                     "error":{"code":-32000,"message":"FX Analyzer HTTPS request failed"}}
        finally:
            conn.close()
        print(json.dumps(reply, separators=(",", ":")), flush=True)


if __name__ == "__main__":
    main()
