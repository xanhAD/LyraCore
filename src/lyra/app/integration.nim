import std/[os, osproc, strutils, streams]
import ../engine/workspace
import ../mcp/protocol

const
  Start = "<!-- lyracore:begin -->"
  Stop = "<!-- lyracore:end -->"
  Rules = Start & "\n## LyraCore\n\n" & Guide & "\n" & Stop

proc rules*(w: Workspace, enable: bool, checkOnly = false) =
  let path = w.root / "AGENTS.md"
  if symlinkExists(path): fail("Refusing to edit a linked file")
  if dirExists(path): fail("AGENTS.md must be a regular file")
  let old = if fileExists(path): readText(path, MaxSource, keepBom=true) else: ""
  let a = old.find(Start)
  let b = old.find(Stop)
  if old.count(Start) != old.count(Stop) or old.count(Start) > 1 or b < a:
    fail("Conflicting LyraCore markers. No file changed")
  if enable:
    let newline = if "\r\n" in old: "\r\n" else: "\n"
    let section = Rules.replace("\n", newline)
    let updated = if a < 0:
        old & (if old.len > 0: newline & newline else: "") & section & newline
      else:
        old[0..<a] & section & old[b+Stop.len..^1]
    if updated.len > MaxSource: fail("AGENTS.md would exceed 1 MiB")
    if not checkOnly and updated != old: atomicWrite(path, updated)
  elif a >= 0:
    var left = old[0..<a]
    var right = old[b+Stop.len..^1]
    if left.endsWith("\r\n\r\n"): left.setLen(left.len-4)
    elif left.endsWith("\n\n"): left.setLen(left.len-2)
    if right.startsWith("\r\n"): right.removePrefix("\r\n")
    else: right.removePrefix("\n")
    if left.len+right.len == 0: removeFile(path)
    else: atomicWrite(path,left & right)

proc setCompact*(w: Workspace, enabled: bool) =
  let path = w.root / "lyracore.json"
  if symlinkExists(path): fail("Refusing to edit a linked file")
  let settings = if fileExists(path): parseJson(readText(path,65536)) else: newJObject()
  if settings.kind != JObject: fail("Invalid project settings")
  settings["compact_output"] = %enabled
  atomicWrite(path, pretty(settings) & "\n")
  w.compact = enabled

proc clientConfig*(w: Workspace): JsonNode =
  %*{"mcpServers":{"lyracore":{"command":getAppFilename(),"args":["mcp","--root",w.root]}}}

proc codexMcp(args: seq[string], cwd: string): tuple[code: int, output: string] =
  let cli = findExe("codex")
  if cli.len == 0: fail("Codex CLI missing. Install it or use client-config for manual setup.")
  let p = startProcess(cli, workingDir=cwd, args=args, options={poDaemon,poStdErrToStdOut})
  defer: p.close()
  p.inputStream.close()
  # On Windows a short pipe read can end in the middle of the JSON response.
  let rx = p.outputStream
  var line: string
  while rx.readLine(line): result.output.add line & "\n"
  result.code = p.waitForExit()

proc codexRegistration*(enable: bool, cwd = "", executable = getAppFilename()): string =
  let args = if enable: @["mcp","add","lyracore","--",executable,"mcp"]
             else: @["mcp","remove","lyracore"]
  let reply = codexMcp(args, cwd)
  if reply.code != 0: fail(reply.output)
  reply.output

proc registered(root: string): bool =
  # Only the documented missing-server case permits a new registration.
  let reply = codexMcp(@["mcp","get","lyracore","--json"], root)
  if reply.code != 0:
    if "No MCP server named 'lyracore' found" in reply.output: return false
    fail("Could not check LyraCore. Run codex mcp get lyracore to inspect the configuration.")
  var server: JsonNode
  try: server = parseJson(reply.output)
  except JsonParsingError: fail("Unexpected response from Codex. Check codex mcp get lyracore.")
  if server{"name"}.getStr != "lyracore" or not server{"enabled"}.getBool:
    fail("The LyraCore registration is disabled or invalid. Check codex mcp get lyracore.")
  let command = server{"transport","command"}.getStr
  if command.isAbsolute and not fileExists(command):
    fail("The registered executable is missing. Run lyracore install from its new location.")
  true

proc setup*(w: Workspace, executable = getAppFilename()): string =
  w.rules(true, checkOnly=true)
  let existing = registered(w.root)
  if not existing:
    discard codexRegistration(true, w.root, executable)
    if not registered(w.root): fail("Codex did not save the LyraCore registration.")
  w.rules(true)
  let status = if existing: "Reused existing Codex MCP registration." else: "Registered LyraCore with Codex."
  status & "\nProject instructions: " & (w.root / "AGENTS.md") &
    "\nOpen a new Codex chat here and ask your coding question as usual."
