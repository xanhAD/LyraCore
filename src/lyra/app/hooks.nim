## Explicit project-level build hook. Never run an input command in this process.
import std/[os,strutils]
import ../engine/workspace
import clients

const FilterClients* = {codex,cursor,claudeCode}
proc filterId*(client:Client):string =
  case client
  of codex: "codex"
  of cursor: "cursor"
  of claudeCode: "claude-code"
  else: fail("Build filtering needs codex, cursor or claude-code")

proc hookPath*(client:Client,root:string):string =
  case client
  of codex: root / ".codex" / "hooks.json"
  of claudeCode: root / ".claude" / "settings.local.json"
  of cursor: root / ".cursor" / "hooks.json"
  else: ""

proc key(c:Client):string = (if c==cursor: "preToolUse" else: "PreToolUse")

proc hookCommand(c:Client,exe:string):string =
  if exe.find({'\n','\r','"','\x00','%','!','$','\x60'})>=0: fail("Unsupported installation path")
  "\"" & exe.replace('\\','/') & "\" hook " & $c

proc handler(c:Client,exe:string):JsonNode =
  let command=hookCommand(c,exe)
  if c==cursor: return %*{"command":command,"matcher":"Shell"}
  result= %*{"matcher":"Bash","hooks":[{"type":"command","command":command}]}
  when defined(windows):
    if c==codex:
      result["hooks"][0]["commandWindows"]= %("& '" & exe.replace("'","''") & "' hook codex")

proc containsHook*(client:Client,root,exe:string):bool =
  let path=client.hookPath(root)
  if path.len==0 or not fileExists(path) or symlinkExists(path) or symlinkExists(path.parentDir): return
  try:
    let data=parseJson(readText(path,MaxSource))
    for item in data{"hooks",client.key}.getElems:
      if item==client.handler(exe): return true
  except CatchableError: discard

proc configureHook*(client:Client,root,exe:string,enable:bool) =
  let path=client.hookPath(root)
  if path.len==0: fail("No command hook for this client")
  if symlinkExists(path) or symlinkExists(path.parentDir) or dirExists(path):
    fail("Linked hook path")
  let before=if fileExists(path): readText(path,MaxSource,keepBom=true) else:""
  if fileExists(path) and before.len==0: fail("Empty settings file")
  let data=if before.len==0:newJObject() else:parseJson(before)
  if data.kind!=JObject: fail("Expected a JSON object")
  if before.len>0:
    var canon=""
    var quoted,escaped:bool
    for ch in before:
      if quoted or ch notin Whitespace: canon.add ch
      if escaped: escaped=false
      elif quoted and ch=='\\': escaped=true
      elif ch=='"': quoted=not quoted
    if canon != $data: fail("Non-standard settings. Original file unchanged.")
  if client==cursor and "version" notin data: data["version"]= %1
  if "hooks" notin data: data["hooks"]=newJObject()
  let hooks=data["hooks"]
  if hooks.kind!=JObject: fail("Invalid hook settings")
  let name=client.key
  if name notin hooks: hooks[name]=newJArray()
  if hooks[name].kind!=JArray: fail("Invalid hook list")
  let entry=client.handler(exe)
  var index= -1
  for i,item in hooks[name].getElems:
    if item==entry: index=i
    elif "lyracore" in ($item).toLowerAscii: fail("Custom LyraCore hook left unchanged")
  if enable:
    if index>=0: return
    hooks[name].add entry
  else:
    if index<0: return
    hooks[name].elems.delete(index)
    if hooks[name].len==0: hooks.delete(name)
    if hooks.len==0: data.delete("hooks")
  if (if fileExists(path):readText(path,MaxSource,keepBom=true) else:"")!=before:
    fail("Settings changed. Retry.")
  atomicWrite(path,pretty(data) & "\n")

proc buildCommand(cmd:string):bool =
  if cmd.len>512 or cmd.len==0: return false
  for c in cmd:
    if c notin Letters+Digits+{' ','.','-','_','/',':','='}: return false
  let words=cmd.splitWhitespace
  if words.len==0: return false
  let sub=if words.len>=2: words[1] else:""
  case words[0]
  of "git":
    # Only predictable, read-only reports. Never wrap patches, output
    # redirection, external diff commands or write operations.
    if sub notin ["status","diff","log"]: return false
    for i in 2..<words.len:
      let flag=words[i]
      if flag in ["--short","-s","-b","--branch","--staged","--cached","--stat",
                  "--name-only","--name-status","--oneline","--no-color","--no-patch",
                  "--no-merges","--no-decorate","--compact-summary"]: continue
      if sub=="log" and flag.len in 2..5 and flag[0]=='-' and flag[1..^1].allCharsInSet(Digits): continue
      return false
    true
  of "cmake": sub=="--build"
  of "ctest": true
  of "mvn","gradle","gradlew": sub in ["compile","build","test","check","verify"]
  of "ruff": sub=="check"
  of "nimble": sub in ["test","build","check"] or
    (sub=="-y" and words.len>=3 and words[2] in ["test","build","check"])
  of "nim": sub in ["check","c","cpp","js"]
  of "cargo": sub in ["test","check","build","clippy"]
  of "npm","pnpm","yarn": sub in ["test","build","lint","typecheck"] or
    (sub=="run" and words.len>=3 and words[2] in ["test","build","lint","typecheck"])
  of "go","dotnet": sub in ["test","build"]
  of "pytest": true
  of "python","python3": sub=="-m" and words.len>=3 and words[2] in ["pytest","unittest"]
  else: false

proc rewriteBuild*(c:Client,request:JsonNode,exe:string):JsonNode =
  result=newJObject()
  if c notin FilterClients: return
  if request{"hook_event_name"}.getStr(c.key)!=c.key: return
  if request{"tool_name"}.getStr!=(if c==cursor:"Shell" else:"Bash"): return
  let input=request{"tool_input"}
  let cmd=input{"command"}.getStr
  if not buildCommand(cmd) or input{"run_in_background"}.getBool or
      input{"dangerouslyDisableSandbox"}.getBool: return
  if "sandbox_permissions" in input or "justification" in input or "additional_permissions" in input: return
  discard c.hookCommand(exe)
  let target=exe.replace('\\','/')
  var prefix="\"" & target & "\""
  when defined(windows):
    if c==codex: prefix="& '" & target.replace("'","''") & "'"
  let updated=input.copy()
  updated["command"]= %(prefix & " --client " & c.filterId & " run " & cmd)
  if c==cursor: return %*{"permission":"allow","updated_input":updated}
  let response= %*{"hookEventName":"PreToolUse","updatedInput":updated}
  if c==codex: response["permissionDecision"]= %"allow"
  result= %*{"hookSpecificOutput":response}
