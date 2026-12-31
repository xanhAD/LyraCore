# LyraCore

[**Download for Windows x64 · 0.2.1**](https://github.com/xanhAD/LyraCore/releases/download/v0.2.1/LyraCore-0.2.1-windows-x64.zip) · [Tiếng Việt](README.vi.md)

LyraCore helps AI apps read relevant code and skip repeated text. **Overview** shows which MCP clients are connected, how often they call LyraCore and how many tokens it returns.

## Set up once

1. Extract the ZIP. Keep `LyraCore Desktop.exe` and `lyracore.exe` together.
2. Open **LyraCore Desktop → Select project → Connections**.
3. Choose Codex (requires [Codex CLI](https://github.com/openai/codex)), Cursor, VS Code, Claude Desktop or Claude Code. Click **Connect** and restart the AI app. For other stdio clients, choose **Other MCP → Copy JSON**.

Use your AI app normally. It decides when to call MCP. **Connected** indicates an open session. The **Calls** column shows actual tool use. You can close Desktop.

For automatic filtering of simple builds and tests, enable **Connections → Filter builds and tests** in a supported Codex, Cursor or Claude Code project. Review the hook in your client. The counter shows how often the wrapper ran. From a terminal, use `lyracore setup --filter-builds` for Codex.

**Activity** compares requested pages, results and logs with the text returned, using the local `o200k_base` tokenizer. Earlier 0.2.0 savings are excluded. Your AI plan has separate usage limits. Use `max_tokens` to narrow a response, or `force_full` to restore omitted code.

No telemetry. Your AI app receives requested results and may send them to its provider. GitHub update checks are optional and off by default.

Build both Windows apps from source with Nim 2.2+ and `nimble desktop`. Run `nimble test` to verify.
