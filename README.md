# LyraCore

[Hướng dẫn tiếng Việt](README.vi.md) · [Nim source](src/) · [Tests](tests/)

A local MCP server and command-line toolkit written in Nim. Explore dependencies, inspect code and reduce repeated context in coding assistants.

**[Download LyraCore 0.1.0 for Windows x64](https://github.com/xanhAD/LyraCore/releases/download/v0.1.0/LyraCore-0.1.0-windows-x64.zip)** · [Release notes](https://github.com/xanhAD/LyraCore/releases/tag/v0.1.0) · [SHA-256](SHA256SUMS)

## Quick start

Extract the Windows archive to a stable folder. Open PowerShell there. Replace `D:\Projects\MyApp` with the root folder you open in Codex.

```powershell
.\lyracore.exe --version
.\lyracore.exe install
.\lyracore.exe --root 'D:\Projects\MyApp' web
```

Open a **new Codex chat in the same project folder**. Ask it to use a specific tool.

> Use LyraCore MCP to call project_brief. Choose a source file from the result and read its first 20 lines with read_view. Tell me what it does.

Watch **Lượt gọi MCP** at [127.0.0.1:4242](http://127.0.0.1:4242/). It should increase with each call. The web page is a monitor. Starting it does not route your prompts through LyraCore. If you see no change, check `codex mcp get lyracore`, the workspace root and the latest tool name.

- `install` registers the executable with the Codex CLI once per user. Keep the executable at its registered path. Use `.\lyracore.exe uninstall` to remove the registration.
- Optionally run `.\lyracore.exe --root 'D:\Projects\MyApp' on` to add a LyraCore preference to the project's `AGENTS.md`. Use `off` to remove the managed section. Codex still decides which tools to call.
- For other MCP clients, `.\lyracore.exe --root 'D:\Projects\MyApp' client-config` prints a configuration snippet. For direct CLI navigation try `.\lyracore.exe --root 'D:\Projects\MyApp' map 700`.

## Working with LyraCore

| Task | MCP tools |
| --- | --- |
| Explore the workspace | `project_brief`, `list_paths` |
| Inspect source | `read_view`, `outline_file`, `open_definition` |
| Locate names and usages | `locate_name`, `trace_name`, `symbol_context`, `search_text` |
| Review output | `condense_log`, `session_metrics` |

The default configuration exposes 11 tools. Adding `--allow-run` enables `run_task` with your account's shell privileges. Only use this option with a trusted client. The shell is not sandboxed.

LyraCore parses Nim with the Nim compiler parser. Other languages use lexical matching, so check candidates before making edits. The optional `--persist` flag saves declaration signatures on disk.

## See how many tokens you save

From the extracted folder, start the dashboard for the same project your assistant uses.

```powershell
.\lyracore.exe --root 'D:\Projects\MyApp' web
```

Open [127.0.0.1:4242](http://127.0.0.1:4242/). Switch between estimated tokens and measured bytes. The dashboard refreshes every 10 seconds, runs only on loopback, and needs no JavaScript. Use `web 4243` for a different port or `ui` for a free port. Press Ctrl+C to stop.

For each file read, code extraction or filtered log, LyraCore compares the original full text with the returned content. It totals the UTF-8 bytes on each side and divides by four, rounding up. The difference estimates net savings across CLI and MCP. Each row rounds independently. Older counters appear as uncategorized. Model billing and conversation overhead are outside this estimate.

Run `lyracore stats` for a text report or use `GET /api/status` on the dashboard for JSON. Counters stay on your computer.

## Check whether your assistant is using MCP

Run `.\lyracore.exe --root 'D:\Projects\MyApp' stats` for the project total, failures and most recent MCP tool. Only valid MCP tool calls increment the MCP counter. Startup, tool discovery, dashboard visits and direct CLI commands leave it unchanged. Token estimates combine eligible CLI and MCP operations. A map request can increase the call count without changing the token estimate.

## Build and test

Use the full Nim distribution with the `compiler/` directory, Nimble and a C compiler. Tested with Nim 2.4.4 and MinGW x64. There are no third-party Nimble dependencies.

```powershell
git clone https://github.com/xanhAD/LyraCore.git
Set-Location LyraCore
nimble test
nimble release
.\bin\lyracore.exe --version
```

The entry point is [src/lyracore.nim](src/lyracore.nim). See [MCP](src/lyra/mcp/), [analysis](src/lyra/analysis/), [engine](src/lyra/engine/) and [CLI integrations and web dashboard](src/lyra/app/). The [test suite](tests/test_all.nim) covers the CLI, MCP protocol and local dashboard. Use `nimble benchmark` to measure response sizes and lookup speed.

The [source ZIP](https://github.com/xanhAD/LyraCore/releases/download/v0.1.0/LyraCore-0.1.0-source.zip) includes the Nim files, tests and build configuration. The original release tag predates source publication. Use the named ZIP or clone `main` for the complete source. See [LICENSE](LICENSE) for terms.

© 2026 xanhAD. [LyraCore terms and Nim MIT license](LICENSE)
