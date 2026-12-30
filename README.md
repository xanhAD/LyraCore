# LyraCore

[Hướng dẫn tiếng Việt](README.vi.md) · [Nim source](src/) · [Tests](tests/)

A local MCP server and command-line toolkit written in Nim. Explore dependencies, inspect code and reduce repeated context in coding assistants.

**[Download LyraCore 0.1.0 for Windows x64](https://github.com/xanhAD/LyraCore/releases/download/v0.1.0/LyraCore-0.1.0-windows-x64.zip)** · [Release notes](https://github.com/xanhAD/LyraCore/releases/tag/v0.1.0) · [SHA-256](SHA256SUMS)

## One-time setup for Codex

Extract the Windows archive to a permanent location. Make sure `codex` is available in PowerShell. From the extracted folder, run this command with the path to the project you open in Codex.

```powershell
.\lyracore.exe setup "D:\Projects\MyApp"
```

**Open a new chat in that project** and ask a normal question, such as “Where does this app validate a login?” Codex reads the project's `AGENTS.md` and can select LyraCore for code navigation automatically. There is no need to name tools or keep the dashboard open. A question that can be answered from existing context may need no tool call.

- Run `setup` once per project. With LyraCore on your PATH, run `lyracore setup` in the project root. Keep the executable in place after setup.
- The first run registers the MCP server through the Codex CLI if it is absent. Later runs reuse it and update only the managed LyraCore section of the project's `AGENTS.md`.
- To remove that section, run `.\lyracore.exe --root "D:\Projects\MyApp" off`. Use `uninstall` to remove the user-wide Codex registration. The individual `install` and `on` commands remain available.
- For other MCP clients, `.\lyracore.exe --root "D:\Projects\MyApp" client-config` prints a configuration snippet. For direct CLI navigation try `.\lyracore.exe --root "D:\Projects\MyApp" map 700`.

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

Open the printed URL, normally [127.0.0.1:4242](http://127.0.0.1:4242/). Running `web` again asks the previous LyraCore dashboard on that port to exit, then serves the current project at the same address. Each project keeps its own counters.

If another application or an older dashboard cannot release the default port, `web` selects a free one. An explicit port such as `web 4243` stays fixed and reports a conflict if unavailable. Use `ui` to run a separate dashboard alongside the first. The read-only page refreshes every 10 seconds on loopback. Press Ctrl+C to stop.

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
