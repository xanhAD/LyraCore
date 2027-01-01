## On-demand, local-only Codex totals. Read bounded slices, keep no chat
## records or prompts. This module is not reachable from any MCP operation.
import std/[os, strutils, times, algorithm, json]
import ../engine/[workspace,state]

type CodexUsage* = object
  found*,active*,otherFolder*:bool
  uncached*,cached*,output*,reasoning*:int64

proc parseTotals*(line:string):CodexUsage =
  if line.len>65536 or "\"token_count\"" notin line: return
  try:
    let record=parseJson(line)
    if record{"type"}.getStr!="event_msg" or record{"payload","type"}.getStr!="token_count": return
    let u=record{"payload","info","total_token_usage"}
    if u==nil or u.kind!=JObject: return
    let input=u{"input_tokens"}.getBiggestInt(-1)
    let cached=u{"cached_input_tokens"}.getBiggestInt(-1)
    let output=u{"output_tokens"}.getBiggestInt(-1)
    let reasoning=u{"reasoning_output_tokens"}.getBiggestInt(0)
    if input notin 0'i64..9_000_000_000_000_000'i64 or output notin 0'i64..9_000_000_000_000_000'i64 or
        cached notin 0'i64..input or reasoning notin 0'i64..output: return
    result=CodexUsage(found:true,uncached:input-cached,cached:cached,output:output,reasoning:reasoning)
  except CatchableError: discard

proc chunk(f:File,n:int):string =
  result=newString(n)
  if n>0: result.setLen(f.readBuffer(addr result[0],n))

proc readTotals(path,project,thread:string):CodexUsage =
  if symlinkExists(path): return
  let f=open(path,fmRead)
  defer: f.close()
  let size=f.getFileSize()
  let head=f.chunk(min(size,262144).int)
  let ending=head.find('\n')
  if ending<0: return
  let first=parseJson(head[0..<ending])
  if first{"type"}.getStr!="session_meta": return
  let cwd=first{"payload","cwd"}.getStr
  let same=cwd.len>0 and cmpPaths(normalizedPath(cwd),project)==0
  if thread.len>0:
    if first{"payload","id"}.getStr!=thread: return
  elif not same: return
  let bytes=min(size,1024*1024).int
  f.setFilePos(size-bytes)
  let tail=f.chunk(bytes)
  var finish=tail.len
  while finish>0:
    let pos=tail.rfind('\n',0,finish-1)
    if pos<0 and size>bytes: break
    if finish-pos<=65537:
      let usage=parseTotals(tail[pos+1..<finish])
      if usage.found:
        result=usage
        result.active=thread.len>0
        result.otherFolder=not same
        return
    finish=pos

proc codexUsage*(e:Engine,home=getEnv("CODEX_HOME",getHomeDir()/".codex"),
                 thread=getEnv("CODEX_THREAD_ID")):CodexUsage =
  if e.controls.privateMode or e.controls.paused or not isAbsolute(home): return
  when defined(windows):
    if home.startsWith("\\\\") or home.startsWith("//"): return
  if thread.len>0 and (thread.len!=36 or not thread.allCharsInSet(HexDigits+{'-'})): return
  let sessions=home / "sessions"
  if symlinkExists(home) or symlinkExists(sessions) or not dirExists(sessions): return
  let today=now()
  var candidates:seq[(Time,string)]
  for age in 0..(if thread.len==0:6 else:59):
    let day=today-initTimeInterval(days=age)
    let folder=sessions/day.format("yyyy")/day.format("MM")/day.format("dd")
    try:
      if symlinkExists(folder.parentDir.parentDir) or symlinkExists(folder.parentDir) or
          symlinkExists(folder) or not dirExists(folder): continue
      for kind,path in walkDir(folder):
        let name=path.extractFilename
        if kind!=pcFile or not name.startsWith("rollout-") or not name.endsWith(".jsonl"): continue
        if thread.len>0 and not name.endsWith("-" & thread & ".jsonl"): continue
        candidates.add (getLastModificationTime(path),path)
        if candidates.len>=512: break
      if candidates.len>=512 or (thread.len>0 and candidates.len>0): break
    except CatchableError: discard
  candidates.sort(Descending)
  for i,item in candidates:
    if i>=32: break
    try:
      let usage=readTotals(item[1],e.w.root,thread)
      if usage.found: return usage
    except CatchableError: discard

proc usageSummary*(e:Engine):string =
  if e.controls.privateMode or e.controls.paused: return "Local metrics disabled."
  let usage=e.codexUsage()
  if not usage.found: return "No matching local Codex totals found."
  result=if usage.active:"Codex current chat" else:"Codex latest project chat (7 days)"
  if usage.otherFolder: result.add " (different starting folder)"
  result.add "\nUncached input " & $usage.uncached & " · cached input " & $usage.cached &
    " · output " & $usage.output & " (includes reasoning " & $usage.reasoning & ")"
