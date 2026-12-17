# FX Analyzer Collector v2

An MT4 EA that writes differences to files every 5 minutes, on an update request during a consultation, or when its button is pressed.
It makes no HTTP requests, calls no AI and places no orders.

## Installation

1. Compile the source src/FxAnalyzerCollector.mq4, or use the compiled EX4 described below.
2. In MT4, open File > Open Data Folder and copy the EX4 to MQL4/Experts.
3. Attach it to the chart and set SourceId and ChartKey, the broker's UTC offset and the price the SMA is applied to.
4. Start the file collection service as described in ../../mcp-server/README.md.
5. Make the FILE_COMMON path in the EA log match the service's bridge_root, and compare times and SMA values on a demo account.

No WebRequest allow list or HTTP token is needed.
One EA collects prices for six timeframes, but objects only from the main window of the chart it is attached to.
To collect lines drawn on another chart, attach another EA there with a different ChartKey.
A chart holds only one EA, so choose a chart where this does not replace a trading EA.

## Build

```powershell
.\build.ps1 -MetaEditor 'C:\Program Files (x86)\MetaTrader 4\metaeditor.exe'
```

Output is produced only when the source compiles with 0 errors and 0 warnings.
If Windows refuses the copy into the project, use the EX4 in the temporary folder shown by the script.
The output of that build:

```text
C:\Users\<user>\AppData\Local\Temp\fx-analyzer-build-5a9dd6be938945f4a15fd4e46d494859\FxAnalyzerCollector.ex4
```

If the temporary file is gone, build again from the source. The EA is not attached to a chart automatically.

## Inputs

| Input | Meaning |
|---|---|
| InpSourceId | Fixed ID of the MT4 installation. Default mt4-local. Use a different name for each terminal |
| InpChartKey | Fixed chart ID. Default chart-1. Use a different name for each chart |
| InpBrokerUtcOffsetMinutes | Broker time minus UTC, in minutes. Required. 120 for UTC+2 |
| InpOffsetSchedule | History of offset changes such as daylight saving time. See below |
| InpSmaAppliedPrice | Price the SMA is applied to. Default PRICE_CLOSE. Match the SMA on your chart |
| InpClosedBarsPerTimeframe | Number of closed bars in the first output. Default 100, from 1 to 499. The bar still forming is also collected |
| InpPollSeconds | How often to check for a new M5 bar and for request files. Default 2 seconds, from 1 to 10 |
| InpMaxQueuedSnapshots | Maximum number of files not yet confirmed as stored. Default 1000, plus one slot for a recovery baseline |
| InpUpDownArrowsAsTradeDirections | Treat an up arrow as buy and a down arrow as sell. Default true |

SourceId and ChartKey are 1 to 40 letters, digits, hyphens or underscores.
A file lock prevents running the same source and chart twice.

## Updates and differences

- The initial history and all objects are written only at start and on resynchronization.
- Normally the changes in each timeframe are written when a new M5 bar is detected.
- When a request file arrives for a consultation, data is collected on the next timer tick.
- The "FX: Save snapshot" button updates manually.
- Editing an object does not trigger collection. Its final state is recorded at the next update.

While idle, the EA checks only the M5 open time, requests and storage receipts; it does not copy bars or scan objects each time.
A normal update compares the bars since the last one plus a few recent bars, and writes only those that changed.
The SMA is calculated from the same bar array and is null when there is not enough history. shift=0 is still forming; shift>=1 is closed.
At first the EA waits until all six timeframes have at least 2 bars. If there are fewer bars than required, it sets history_complete=false.
Marks created and deleted within 5 minutes, and intermediate text edits, cannot be recorded.

After a restart the EA writes a baseline for a new stream and keeps the old outbox.
While running, it can catch up on a delay of up to 497 new bars. A larger gap needs a new baseline.
Resynchronization restores the configured number of recent bars; it does not completely fill gaps outside that range.
Price corrections older than the normal scan are also checked with the baseline.

The coordinates and descriptions of arrows, horizontal lines and trend lines are recorded, and whether a trend line extends to the right.
Indicator buffers and marks in subwindows are not covered.
Arrows with arbitrary Wingdings codes have direction unknown. An arrow's position is not the fill price, and the EA does not judge whether a real trade took place.
In the description you can note in everyday words whether it is a real trade, a candidate or a review, the timeframe used and the reason.

## Shared files

```text
Terminal/Common/Files/FxAnalyzer/<SourceId>/<ChartKey>/
  sequence.bin
  instance.lock
  requests/       service -> EA
  outbox/         EA -> service. Only finished .json files are visible
  receipts/       notices after storing in the database
  rejected/       data that failed validation
```

The EA only saves files; it does not wait for the service or an AI to respond.
Only events with a storage receipt are deleted from the outbox.
When the queue is full or the disk runs out of space, collection is held back and this is written to the Experts log.
Deleting sequence.bin causes IDs to be reused, so do not delete it while the EA is in use.
For a full reset, use a new SourceId.

## UTC offset and daylight saving time

Keep the PC clock accurate and set the broker's offset explicitly. It is never guessed.
If the broker uses daylight saving time, give a history that covers all the bars and objects collected.

```text
InpBrokerUtcOffsetMinutes = 120
InpOffsetSchedule = 2026.03.29 01:00=180;2026.10.25 01:00=120
```

This is a made-up example. Times are in UTC, oldest first, 32 entries at most.
InpBrokerUtcOffsetMinutes applies before the first change, and each listed offset applies from its time on.
100 weekly bars need about 2 years of offset history. An ambiguous time is not guessed; collection is held back.
captured_at is when the data was observed. An arrow's time is its drawing coordinate, so a mark added later is not treated as a past observation.

## Migration and testing

The v1 queue in MT4's own MQL4/Files does not move to the new common folder automatically.
Stop the old EA first, then save the v1 queue with the migration command of mcp-server. The originals are kept.

Compilation, and the file and MCP link with a simulated EA, have been verified.
Checking descriptions, the UTC offset and the SMA in a real MT4, restarting, and measuring CPU use and storage size are still to be done.
The EA refuses to start in the Strategy Tester; it is meant to be checked on a live chart of a demo account.
