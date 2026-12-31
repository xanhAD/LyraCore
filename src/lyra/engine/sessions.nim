## Identify the client from initialize, independently of the configuration file.
## A kernel event exists only while a local stdio server holds a handle.
import std/strutils

const ClientLabels* = ["Codex","Cursor","VS Code","Claude Desktop","Claude Code","Other MCP"]

proc clientSlot*(name:string):int =
  let s=name.toLowerAscii.replace("_","-")
  if "codex" in s: 0
  elif "cursor" in s: 1
  elif "vscode" in s or "vs-code" in s or "vs code" in s or "visual studio code" in s: 2
  elif "claude-code" in s or "claude code" in s or "claude-cli" in s: 4
  elif "claude" in s: 3
  else: 5

when defined(windows):
  {.push stdcall, importc, dynlib:"kernel32.dll".}
  proc CreateEventW(attrs:pointer,manual,initial:int32,name:WideCString):pointer
  proc OpenEventW(access:uint32,inherit:int32,name:WideCString):pointer
  proc CloseHandle(h:pointer):int32
  {.pop.}
  proc event(project:string,slot:int):WideCStringObj =
    newWideCString("Local\\LyraCore-session-" & project[^40..^1] & "-" & $slot)

proc disconnect*(handle:var pointer) =
  when defined(windows):
    if handle!=nil: discard CloseHandle(handle)
  handle=nil

proc announce*(handle:var pointer,project:string,slot:int) =
  handle.disconnect()
  when defined(windows):
    handle=CreateEventW(nil,1,1,event(project,slot))

proc connected*(project:string,slot:int):bool =
  when defined(windows):
    let handle=OpenEventW(0x100000,0,event(project,slot))
    if handle!=nil:
      discard CloseHandle(handle)
      return true
