import std/[os, osproc, strutils, streams]
import ../engine/workspace
import ../mcp/protocol

const
  Start = "<!-- lyracore:begin -->"
  Stop = "<!-- lyracore:end -->"
  Rules = Start & "\n## LyraCore\n\n" & Guide & "\n" & Stop

proc rules*(w: Workspace, enable: bool) =
  let path = w.root / "AGENTS.md"
  if symlinkExists(path): fail("Refusing to edit a linked file")
  let old = if fileExists(path): readText(path, MaxSource) else: ""
  let a = old.find(Start)
  let b = old.find(Stop)
  if old.count(Start) != old.count(Stop) or old.count(Start) > 1 or b < a:
    fail("Conflicting LyraCore markers. No file changed")
  if enable:
    if a < 0: atomicWrite(path, old & (if old.len > 0: "\n\n" else: "") & Rules & "\n")
  elif a >= 0:
    var left = old[0..<a]
    var right = old[b+Stop.len..^1]
    if left.endsWith("\n\n"): left.setLen(left.len-2)
    right.removePrefix("\n")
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

proc codexRegistration*(enable: bool): string =
  let cli = findExe("codex")
  if cli.len == 0: fail("Codex CLI missing. Use client-config for manual setup")
  let args = if enable: @["mcp","add","lyracore","--",getAppFilename(),"mcp"]
             else: @["mcp","remove","lyracore"]
  let p = startProcess(cli, args=args, options={poDaemon,poStdErrToStdOut})
  defer: p.close()
  p.inputStream.close()
  result = p.outputStream.readAll()
  if p.waitForExit() != 0: fail(result)
