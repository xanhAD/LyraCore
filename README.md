# LyraCore

[**Download 0.1.2 for Windows x64**](https://github.com/xanhAD/LyraCore/releases/download/v0.1.2/LyraCore-0.1.2-windows-x64.zip) · [Tiếng Việt](README.vi.md)

LyraCore reduces how much code AI apps need to read. See estimated savings in **Overview** and trim terminal output in **Log filter** before sharing it.

## Get started

1. Extract the ZIP. Keep `LyraCore Desktop.exe` and `lyracore.exe` in the same folder.
2. Open **LyraCore Desktop** → **Select project** → **Connections**.
3. Choose Cursor, VS Code, Claude Desktop, Claude Code or Codex (requires [Codex CLI](https://github.com/openai/codex)). Click **Connect** and restart your AI app.

For other MCP stdio clients, choose **Other MCP → Copy JSON** and paste the configuration into your client. You can close LyraCore Desktop after setup.

Enable **Settings → Remember project structure** to reuse a local index of signatures and references. Run tests through `lyracore run` to filter terminal output before sharing it with AI.

LyraCore runs locally and sends no code or usage data to its developers. Your AI app may send tool results to its own provider.
