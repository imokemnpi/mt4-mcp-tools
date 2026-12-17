# FX Analyzer v2

**To move to another Windows PC, use the [Windows migration guide](docs/windows-migration.md) (in Japanese) and windows/Setup.ps1.**
They set up a dedicated environment with pinned dependencies that does not rely on Codex, and a LAN MCP server with TLS.
start-service.ps1 and the other scripts below belong to the existing local setup on the current PC.

Differences are collected from MT4 through files every 5 minutes, and an update is requested when an AI is consulted.
An hourly analysis worker is also included. Connecting a model and its credentials requires configuration.

```text
MT4 EA <- request files <- resident service <- MCP <- interactive AI
  |                            |                |
  +---- difference files ---> SQLite <----------+
                               |
                               +- hourly job -> configured model -> stored result
```

## Setup

Run these in the folder that contains this README (Python 3.11 or later).

```powershell
python -m venv .venv
.\.venv\Scripts\python.exe -m pip install -e .
Copy-Item config.example.toml config.local.toml
$env:FX_ANALYZER_CONFIG = Join-Path $PWD 'config.local.toml'
```

Set targets in config.local.toml to match the EA's source, chart and symbol.
If bridge_root is empty, MT4's common files folder is found from the Windows APPDATA folder.
Check that it matches the FILE_COMMON path shown in the EA's Experts log.
If the data folder is elsewhere, set bridge_root to its absolute path.

The v2 database defaults to data/fx-analyzer-v2.sqlite3 and is separate from the v1 database.
Paths are relative to the folder that contains the configuration file. Give the MCP server the same configuration file.

## Resident service

```powershell
.\.venv\Scripts\python.exe -m fx_analyzer_mcp.service
```

Stop it with Ctrl+C. Only one process runs per common folder.
Receiving and storing use only the standard library. To try it without the SDK, set PYTHONPATH to src and use your own Python.

```powershell
$env:PYTHONPATH = Join-Path $PWD 'src'
python -m fx_analyzer_mcp.service --once
```

--once collects the files a single time and calls no AI.
While the service is not running, the EA keeps its files, and they are collected when the service starts again.
The EA keeps each file until it is told that the data was stored in the database.

## MCP launch settings

- command: the absolute path of .venv/Scripts/python.exe
- args: ["-m", "fx_analyzer_mcp.server"]
- env: FX_ANALYZER_CONFIG set to the absolute path of config.local.toml

Registering the MCP server, installing the EA in MT4 and starting the service automatically are separate steps. Nothing is registered automatically.
Starting the MCP server alone does not start the EA or the resident service.

| Tool | Purpose |
|---|---|
| prepare_analysis_context | Requests an update for a consultation. If pending, check later with the request_id |
| get_refresh_status | Checks whether the matching observation was stored, and returns the input as of that moment |
| get_market_context | Gets stored market data. as_of selects a past observation |
| get_chart_objects | Gets lines, arrows and their Japanese descriptions |
| get_latest_analysis | Gets the latest scheduled job and the last successful analysis, kept apart |
| get_server_status | Observation status of the service, targets, and the hourly analysis configuration |
| get_analysis_settings | Policy such as the timeframes to use |
| get_recent_snapshots | Reads old v1 snapshots |

Include this in the instructions of the interactive AI: "When asked about the latest market, call prepare_analysis_context, and if it is pending, confirm completion with get_refresh_status."
complete means that the matching observation was stored in the database, but check freshness as well.
Do not treat stale, disconnected, history_incomplete or no_data as complete, current market data.
For questions about the past, use refresh=false or as_of, and state the time of the record being analyzed.

## Hourly analysis

Enable it with analysis.enabled=true. While settings are missing, its status is needs_configuration.
At every full hour (Japan time) it requests an update and, once the data is stored, fixes the input and calls the model.
After a start or wake from sleep, it runs once for the current hour and does not make up results for past hours.

So that any model can be chosen, models are connected through an adapter that runs an external command.
No code or credentials for a particular provider's API are set up yet.
After choosing a model, connect an adapter that calls its API.

- model: the name of the model to use
- command: the adapter's executable and arguments as an array. No shell is involved
- Credentials: manage them with environment variables passed to the service or similar. Never write them in arguments, the TOML file or logs
- Adapter specification: docs/model-adapter.md
- max_runs_per_day: the maximum number of calls per day, all targets combined. Default 24
- timeout_seconds: the limit for one call. Default 120 seconds

Set limits on cost and tokens on the model's side as well. A limit on the number of calls alone does not guarantee the cost.
Analysis is skipped when the latest observation or last tick is old, when collection failed, or when the market has not changed since the last run.
There is no notification for each run; results are stored in the database. They are treated as the AI's view, separate from the chart owner's own theory.
RAG over personal theory and real trading statistics are not connected at this stage, and the analysis input states that they are not registered.
The first version does not retry model calls automatically, to avoid being charged twice when a dropped connection or a service restart leaves the result unknown.

## Moving from v1

The old HTTP receiver and access to the old database remain. The new EA uses FILE_COMMON with schema_version=2 and does not mix with the old queue.
After stopping the old EA, the v1 outbox left in MT4's own data folder can be archived without deleting it.

```powershell
python -m fx_analyzer_mcp.service --import-v1-outbox '<old MT4 data folder>\MQL4\Files\FxAnalyzer\mt4-local\chart-1\outbox'
```

This saves to the old database and keeps the original files. --legacy-db changes the path of the old database.
To install the new EA, see ../mt4-ea/README.md.

## Verification

```powershell
.\.venv\Scripts\python.exe -m unittest discover -s tests -p 'test_*.py' -v
.\.venv\Scripts\python.exe tests/smoke.py
.\.venv\Scripts\python.exe tests/smoke_v2.py
```

These check storage, differences, resending, history, update requests and scheduled jobs with a temporary database.
The model used in the tests is a fixed local output; no real model or external API is called.
smoke_v2 covers a real stdio connection, the request files, a simulated EA, the database and the MCP response.
Installing with a real broker, matching the time difference and the SMA, and measuring CPU use and storage size still have to be done separately.

Design: ../docs/collection-analysis-design.md (in Japanese)
