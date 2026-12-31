# LyraCore

[**Download Windows x64 · 0.3.0**](https://github.com/xanhAD/LyraCore/releases/download/v0.3.0/LyraCore-0.3.0-windows-x64.zip) · [Tiếng Việt](README.vi.md)

LyraCore is a native Windows app and local MCP server. It groups related lookups, skips repeated code and trims noisy terminal output.

## Set up once

1. Extract the ZIP and keep both executables together.
2. Open **LyraCore Desktop → Select project → Connections**.
3. Choose Codex (requires [Codex CLI](https://github.com/openai/codex)), Cursor, VS Code, Claude Desktop or Claude Code. Click **Connect**, review any requested hooks and restart your AI app. For other stdio clients, choose **Other MCP → Copy JSON**.

Your AI client decides when to call MCP. Desktop can stay closed. **Overview** shows active sessions and calls. **Activity → Tools** ranks new MCP requests by reply tokens. Counts use `o200k_base` for text. Provider usage limits are separate.

## Optional features

- **Connections** can filter simple builds, tests and read-only Git reports in supported Codex, Cursor and Claude Code versions.
- **Settings → Local semantic search** ranks related declarations using project vocabulary on your computer. No model download.
- Enable **Remember project structure** and run `lyracore changes` to set a checkpoint. Run it again to see changed source files. Clearing the cache removes the checkpoint.

MCP clients can group 2–6 code lookups with `batch_context`. Use `force_full` on an individual lookup for omitted code.

No telemetry. Your AI app receives requested results and may send them to its provider. Automatic GitHub updates are off by default.

To build on Windows with Nim 2.2+, run `nimble desktop`. Run `nimble test` to verify.
