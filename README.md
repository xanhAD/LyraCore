# LyraCore

[**Download for Windows x64 · 0.2.0**](https://github.com/xanhAD/LyraCore/releases/download/v0.2.0/LyraCore-0.2.0-windows-x64.zip) · [Tiếng Việt](README.vi.md)

LyraCore helps AI apps read relevant code and skip repeated text. **Overview** shows which MCP clients are connected, how often they call LyraCore and how many tokens it returns.

## Set up once

1. Extract the ZIP. Keep `LyraCore Desktop.exe` and `lyracore.exe` together.
2. Open **LyraCore Desktop → Select project → Connections**.
3. Choose Codex (requires [Codex CLI](https://github.com/openai/codex)), Cursor, VS Code, Claude Desktop or Claude Code. Click **Connect** and restart the AI app. For other stdio clients, choose **Other MCP → Copy JSON**.

Use your AI app normally. It decides when to call MCP. **Connected** indicates an open session. The **Calls** column shows actual tool use. You can close Desktop.

For automatic build log filtering, turn on **Connections → Filter builds and tests** per project in compatible versions of Codex, Cursor or Claude Code. Restart the client and review its hook permissions. For manual use, run `lyracore run npm test` or paste text into **Log filter**.

**Activity** shows local `o200k_base` text counts. Savings compare measured input with returned text. Your AI plan has separate usage limits. Older estimates are labeled and excluded from new token totals.

No telemetry. Your AI app receives requested results and may send them to its provider. GitHub update checks are optional and off by default.

Build both Windows apps from source with Nim 2.2+ and `nimble desktop`. Run `nimble test` to verify.
