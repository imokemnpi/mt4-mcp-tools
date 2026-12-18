# MT4 EAs

| Folder | EA | Role |
|---|---|---|
| `ai-trader/` | FxAiTrader | Places the AIs' orders on an MT4 **demo account** and returns the results. Moves the stop of an open position, only in the direction that reduces the loss |
| `sub-pc/` | FxAnalyzerCollector | Writes market data to files and shows the direction panel (`sub-pc/README.md` describes the early v2) |
| `main-pc/` | FxAnalyzerDrawings | Sends hand-drawn lines from MT4 on another PC, shows Claude's direction panel and draws the trading PC's trades (display only) |
| `practice/` | FxAnalyzerPractice | Practice trades and their records |

Only the source is included. Compile the .mq4 file in each `src/` with MetaEditor.
The server addresses in `main-pc/` and `practice/` are example values; change them to match your own setup. Certificates and tokens are not included.

**FxAiTrader really places orders.** It is meant for experiments on a demo account. Use it at your own risk.
