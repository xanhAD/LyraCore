# LyraCore

[Tiếng Việt](README.vi.md)

LyraCore helps Codex save tokens by reading the parts of your code it needs and skipping unchanged content on repeat reads.

## Set up once per project

1. [Download LyraCore for Windows x64](https://github.com/xanhAD/LyraCore/releases/download/v0.1.0/LyraCore-0.1.0-windows-x64.zip) and extract it to a folder you’ll keep.
2. If you don’t have the `codex` command, install the [Codex CLI](https://github.com/openai/codex).
3. Open PowerShell in the folder containing `lyracore.exe`. Replace `D:\Projects\MyApp` with your project folder and run this command.

```powershell
.\lyracore.exe setup "D:\Projects\MyApp"
```

**Open a new Codex chat in that project** and ask a question as usual, like “Where does this app handle login?” Codex can use LyraCore automatically.
