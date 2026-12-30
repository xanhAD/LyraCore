import ./language
## JSON configurations for local MCP clients. Only an explicit user action
## writes a client file. Never replace an existing custom LyraCore entry.
import std/[os, strutils]
import ../engine/workspace

type Client* = enum
  codex, cursor, vscode, claudeDesktop, claudeCode, generic
template ClientNames*: untyped = ["Codex", "Cursor", "VS Code", "Claude Desktop", "Claude Code", tr("Other MCP","MCP khác")]

proc configFile*(client: Client, root: string): string =
  case client
  of cursor: root / ".cursor" / "mcp.json"
  of vscode: root / ".vscode" / "mcp.json"
  of claudeCode: root / ".mcp.json"
  of claudeDesktop:
    when defined(windows):
      let base = getEnv("APPDATA")
      if base.len == 0: return ""
      base / "Claude" / "claude_desktop_config.json"
    elif defined(macosx):
      getHomeDir() / "Library/Application Support/Claude/claude_desktop_config.json"
    else: ""
  else: ""

proc section(client: Client): string =
  if client == vscode: "servers" else: "mcpServers"

proc entry(client: Client, root, exe: string): JsonNode =
  result = %*{"command":exe, "args":["mcp", "--root", root]}
  if client in {vscode,claudeCode}: result["type"] = %"stdio"

proc settings*(client: Client, root, exe: string): JsonNode =
  result = newJObject()
  result[client.section] = %*{"lyracore": client.entry(root,exe)}

proc updateConfig*(client: Client, root, exe: string, remove=false): bool =
  let path = client.configFile(root)
  if path.len == 0: fail(tr("Set up this app manually.","Ứng dụng này dùng cấu hình thủ công."))
  if symlinkExists(path) or symlinkExists(path.parentDir) or dirExists(path):
    fail(tr("Cannot write to a redirected path.","Không thể ghi vào đường dẫn chuyển hướng."))
  let exists = fileExists(path)
  let before = if exists: readText(path, MaxSource,keepBom=true) else: "{}"
  var text = before
  text.removePrefix("\xEF\xBB\xBF")
  # Keep unsupported client files intact. A manual copy action is available.
  var data: JsonNode
  try: data = parseJson(text)
  except JsonParsingError: fail(tr("This file isn’t standard JSON. Use Copy JSON instead.","Tệp không phải JSON chuẩn. Hãy dùng nút sao chép."))
  if data.kind != JObject: fail(tr("The configuration must be a JSON object.","Cấu hình phải là một đối tượng JSON."))
  let section = client.section
  let expected = client.entry(root,exe)
  if section notin data: data[section] = newJObject()
  if data[section].kind != JObject: fail(tr("Invalid server list.","Danh sách máy chủ không hợp lệ."))
  let existing = data{section,"lyracore"}
  if existing != nil and existing != expected:
    fail(tr("Found a different LyraCore configuration. No changes made.","Đã có cấu hình LyraCore khác. Cấu hình cũ được giữ nguyên."))
  if remove:
    if existing == nil: return false
    data[section].delete("lyracore")
  else:
    if existing == expected: return false
    data[section]["lyracore"] = expected
  if exists != fileExists(path) or (exists and readText(path,MaxSource,keepBom=true) != before):
    fail(tr("The file just changed. Please try again.","Tệp vừa thay đổi. Hãy thử lại."))
  if exists:
    # JSONC, duplicate keys or unusual number syntax must not be silently lost.
    var canonical = ""
    var quoted, escaped: bool
    for c in text:
      if quoted or c notin Whitespace: canonical.add c
      if escaped: escaped = false
      elif c == '\\' and quoted: escaped = true
      elif c == '"': quoted = not quoted
    if canonical != $parseJson(text):
      fail(tr("Custom file format. Use Copy JSON and merge it manually.","Tệp có định dạng đặc biệt. Hãy dùng nút sao chép để ghép thủ công."))
  atomicWrite(path, pretty(data) & "\n")
  true
