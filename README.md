# mt4-mcp-tools

Tools that pass MT4 market data, hand-drawn lines and practice trades to AIs (Claude and Codex) over MCP. An EA that places the AIs' orders on a demo account is also included.

| Where | Contents |
|---|---|
| `mt4-ea/` | Four MT4 EAs (source) |
| `mcp-server/` | Receives and stores the data written by the EAs, the MCP server that gives it to the AIs, and tools for Docker and Windows |
| `docs/` | The initial design (in Japanese) |

The system that used these tools to run trading, reviews and meetings between the AIs is in [n8n-ai-trading](https://github.com/imokemnpi/n8n-ai-trading).

The tests in `mcp-server/tests/` date from the first version in November 2026, and some of them fail with the current one.

This is a personal experiment, not investment advice. The AI prompts, configuration files, certificates, tokens and trading records are not included, so some parts (such as the image in `mcp-server/n8n/codex`) cannot be built as they are. Addresses have been replaced with example values.
