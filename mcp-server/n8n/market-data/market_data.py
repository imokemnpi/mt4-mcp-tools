"""Expose the latest stored chart observations to the private n8n network."""

import json
import sqlite3
from contextlib import closing, contextmanager
from datetime import datetime, timezone
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

from fx_analyzer_mcp.analysis import context_health
from fx_analyzer_mcp.bridge import load_config
from fx_analyzer_mcp.deltas import EventStore
from fx_analyzer_mcp.drawings import DrawingBridge
from fx_analyzer_mcp.review_export import LIMITS


class ReadOnlyEventStore(EventStore):
    @contextmanager
    def connection(self):
        with closing(sqlite3.connect(self.path.as_uri() + "?mode=ro", uri=True, timeout=10)) as conn:
            conn.row_factory = sqlite3.Row
            yield conn


def latest_market_data(*, for_analysis=False):
    config = load_config()
    if not config.database.is_file():
        raise FileNotFoundError("Configured chart database is unavailable")
    store = ReadOnlyEventStore(config.database)
    now = datetime.now(timezone.utc)
    charts = []
    drawings = DrawingBridge(config) if for_analysis else None
    for target in config.targets:
        location = {key: target[key] for key in ("source_id", "chart_id", "symbol")}
        scope = (location["source_id"], location["chart_id"], location["symbol"])
        context = store.analysis_context(*scope, LIMITS) if for_analysis else store.context(*scope, limit=20)
        freshness = context_health(context, config.max_tick_age_seconds, now)
        charts.append({
            **location,
            "freshness": freshness,
            "captured_at": context.get("captured_at"),
            "last_tick_at": context.get("observation_status", {}).get("last_tick_at"),
            "bars": context.get("bars", {}),
            **({"main_pc_drawings": drawings.get(*scope)} if drawings else {}),
        })
    return {"read_at": now.isoformat(), "charts": charts}


class MarketDataHandler(BaseHTTPRequestHandler):
    def do_GET(self):
        if self.path not in ("/market-context", "/analysis-context"):
            self.send_json(404, {"error": "not_found"})
            return
        try:
            data = latest_market_data(for_analysis=self.path == "/analysis-context")
        except (OSError, ValueError, sqlite3.Error) as error:
            self.log_error("Chart database read failed: %s", type(error).__name__)
            self.send_json(503, {"error": "chart_database_unavailable"})
            return
        if not any(chart["bars"] for chart in data["charts"]):
            self.send_json(503, {"error": "no_chart_observations"})
            return
        self.send_json(200, {"marketContext": data})

    def send_json(self, status, data):
        body = json.dumps(data, ensure_ascii=False).encode("utf-8")
        self.send_response(status)
        self.send_header("Content-Type", "application/json; charset=utf-8")
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)


if __name__ == "__main__":
    ThreadingHTTPServer(("0.0.0.0", 8080), MarketDataHandler).serve_forever()
