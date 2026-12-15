# mt4-mcp-tools

MT4 の相場データ・手描きライン・練習トレードを、MCP を通して AI（Claude・Codex）に渡すための道具です。AI の注文をデモ口座に出す EA も入っています。

| 場所 | 内容 |
|---|---|
| `mt4-ea/` | MT4 の EA 4つ（ソース） |
| `mcp-server/` | EA が書き出したデータの受け取り・保存と、AI に渡す MCP サーバー、Docker と Windows 用の道具 |
| `docs/` | 初期の設計 |

AI 同士の売買・振り返り・会議を動かす側は [n8n-ai-trading](https://github.com/imokemnpi/n8n-ai-trading) にあります。

`mcp-server/tests/` は 2026年11月の初期版のもので、今の版では一部が通りません。

個人の実験用で、投資の助言ではありません。設定ファイル、証明書、トークン、取引の記録は含みません。アドレスは例示用の値に置き換えてあります。
