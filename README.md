# LyraCore

[**Download Windows x64 · 0.4.2**](https://github.com/xanhAD/LyraCore/releases/download/v0.4.2/LyraCore-0.4.2-windows-x64.zip) · [Tiếng Việt](README.vi.md)

LyraCore is a native Windows app and local MCP server. It groups related lookups, skips repeated code and trims noisy terminal output.

## Set up once

1. Extract the ZIP and keep both executables together.
2. Open **LyraCore Desktop → Select project → Connections**.
3. Choose Codex (requires [Codex CLI](https://github.com/openai/codex)), Cursor, VS Code, Claude Desktop or Claude Code. Click **Connect**, review any requested hooks and restart your AI app. For other stdio clients, choose **Other MCP → Copy JSON**.

Your AI client decides when to call MCP. Desktop can stay closed. **Overview** shows the live MCP version or prompts you to restart the AI app. **Activity → Tools** ranks new MCP requests by reply tokens. **Activity → Codex** reads local token counts on demand for the current chat or the latest matching project chat found in the past week. Recent turns are ranked by uncached input plus output, separately from provider quota.

## Optional features

- **Connections** can filter simple builds, tests and read-only Git reports in supported Codex, Cursor and Claude Code versions.
- **Settings → Local semantic search** ranks related declarations using project vocabulary on your computer. No model download.
- Enable **Remember project structure** to resume the last inspected locations and check result with `lyracore resume`. Clearing the cache removes them.
- Run `lyracore doctor` to check MCP and hook status. Run trusted commands in order with `lyracore check "nimble build" "nimble test"`. It stops on the first failure.

Try `lyracore inspect "where is batch defined"`, `lyracore inspect "who calls batch and budgetFor"` or `lyracore inspect "src/desktop.nim:42"`. AI clients can ask the same questions through `task_context`. In compact mode, `[CACHED]` marks content already sent in this session. Use `force_full` for a fresh copy.

No telemetry. Your AI app receives requested results and may send them to its provider. Automatic GitHub updates are off by default.

To build on Windows with Nim 2.2+, run `nimble desktop`. Run `nimble test` to verify.
