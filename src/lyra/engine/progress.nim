## Project-local handoff. Only relative locations, fingerprints, times and
## check counters. Never serialize a query, command, log or source text.
import std/[os, times, strutils]
import workspace, state, views

proc checkpoint(e:Engine,key:string):string =
  if not e.remembers or e.controls.paused: return ""
  let path=e.project / "index" / (key & ".json")
  if symlinkExists(e.project) or symlinkExists(path.parentDir) or symlinkExists(path): return ""
  path

proc savePoint(e:Engine,key:string,data:JsonNode) =
  try:
    let path=e.checkpoint(key)
    if path.len==0: return
    let current=e.readControls()
    if current.privateMode or current.paused or current.reset!=e.controls.reset or
        (not current.rememberIndex and not e.w.persist): return
    data["time"]= %getTime().toUnix
    atomicWrite(path,$data)
  except CatchableError: discard # A read-only cache must not block a lookup.

proc saveFocus*(e:Engine,hits:seq[Fragment],cut:int) =
  if not e.remembers: return
  var rows=newJArray()
  for h in hits:
    if h.excerpt or h.stop>cut or h.stop<=h.start: continue
    rows.add %*[h.path.relativePath(e.w.root).slash,h.first,h.last,h.stamp.fingerprint]
    if rows.len>=4: break
  if rows.len>0: e.savePoint("focus",%*{"locations":rows})

proc saveChecks*(e:Engine,done,total,code:int) =
  if e.remembers: e.savePoint("checks",%*{"done":done,"total":total,"exit":code})

proc point(e:Engine,key:string):JsonNode =
  let path=e.checkpoint(key)
  if path.len==0 or not fileExists(path): return
  try:
    let data=parseJson(readText(path,32768))
    if data.kind==JObject: return data
  except CatchableError: discard

proc resumeProject*(e:Engine):string =
  if not e.remembers or e.controls.paused: fail("Enable project memory to resume")
  let focus=e.point("focus")
  let checks=e.point("checks")
  if focus!=nil and focus{"locations"}.getElems.len in 1..4:
    for row in focus["locations"]:
      if row.kind!=JArray or row.len!=4: continue
      let name=row[0].getStr
      let a=row[1].getInt
      let b=row[2].getInt
      if name.len==0 or isAbsolute(name) or a<1 or b<a or b>MaxSource: continue
      try:
        let path=e.w.resolve(name)
        let actual=path.relativePath(e.w.root).slash
        if name!=actual or path.splitFile.ext.toLowerAscii notin SourceExt: continue
        let text=readText(path,MaxSource)
        if result.len==0: result="Last focus\n"
        result.add actual
        if fileVersion(text).fingerprint==row[3].getStr: result.add ":" & $a & "-" & $b
        else: result.add " [changed, inspect again]"
        result.add "\n"
      except CatchableError: continue
  if checks!=nil:
    let n=checks{"total"}.getInt
    let done=checks{"done"}.getInt
    let at=checks{"time"}.getBiggestInt
    if done in 1..n and n<=8 and at in 1'i64..getTime().toUnix:
      result.add "Last check " & fromUnix(at).utc.format("yyyy-MM-dd HH:mm") & " UTC · " &
        $done & "/" & $n & " · exit " & $checks{"exit"}.getInt(-1)
  if result.len==0: result="No saved focus or checks for this project."
