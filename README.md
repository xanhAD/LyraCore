# LyraCore

A local MCP server and command-line toolkit written in Nim. Explore dependencies, inspect code and reduce repeated context in coding assistants.

**[Download LyraCore 0.1.0 for Windows x64](https://github.com/xanhAD/LyraCore/releases/download/v0.1.0/LyraCore-0.1.0-windows-x64.zip)** · [Release notes](https://github.com/xanhAD/LyraCore/releases/tag/v0.1.0) · [SHA-256](SHA256SUMS)

## Quick start

Extract the archive to a stable folder, then run these commands in PowerShell from that folder.

```powershell
.\lyracore.exe --version
.\lyracore.exe --root 'D:\Projects\MyApp' map 700
.\lyracore.exe --root 'D:\Projects\MyApp' context main
```

To register for the current Codex user, run `.\lyracore.exe install`, then open a new session. Use `.\lyracore.exe uninstall` to remove the registration. For other desktop clients, `.\lyracore.exe client-config --root 'D:\Projects\MyApp'` prints an MCP JSON snippet.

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

Run `lyracore.exe stats` in the workspace root. It reports the number of tool calls, failures and the most recent tool with a local timestamp. Startup, tool discovery and direct CLI requests do not count as MCP calls. Run `lyracore.exe on` in a project to add a preference for LyraCore to its `AGENTS.md`.

## Distribution

This repository publishes Windows binaries, checksums, a combined license and an encrypted source snapshot for maintainer recovery. The executable runs without a decryption key. The snapshot contains no private identity.

© 2026 xanhAD. [LyraCore terms and Nim MIT license](LICENSE)
