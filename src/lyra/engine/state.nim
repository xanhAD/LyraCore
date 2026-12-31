## Per-client read baselines. A persistent symbol index can be enabled explicitly.
import std/[os, strutils, tables, times, algorithm, jsonutils]
{.push warning[Deprecated]: off.}
import std/sha1
{.pop.}
import workspace, views
import ../analysis/symbols

type
  SourceKind* = enum reading, extraction, logs
  Comparison* = object
    input*, output*, saved*, extra*: int64
    percentSaved*: float
  Controls* = object
    paused*, privateMode*, rememberIndex*: bool
    reload*, reset*: string
  Counts* = object
    reads*, hits*, diffs*, analyzed*, indexHits*, inputBytes*, outputBytes*: int64
    mcpCalls*, mcpErrors*, lastMcpAt*: int64
    readIn*, readOut*, extractIn*, extractOut*, logIn*, logOut*: int64
    diskHits*: int64
    lastTool*, lastVersion*: string
    lastReplyBytes*, mcpBytes*, measuredCalls*: int64
  IndexEntry* = ref object
    key: string
    items*: seq[Symbol]
    locations*: Table[string,seq[int]]
    complete*: bool
  Engine* = ref object
    w*: Workspace
    counts*: Counts
    controls*: Controls
    views*: ViewStore
    index: Table[string, IndexEntry]
    indexBytes: int
    project*, record: string

proc digest(s: string): string = $secureHash(s)

proc readControls*(e: Engine): Controls =
  let file = e.project / "controls.json"
  if not fileExists(file): return
  if symlinkExists(file): fail("Linked controls file")
  let data = parseJson(readText(file, 4096))
  if data.kind != JObject: fail("Invalid project controls")
  result = Controls(rememberIndex:data{"rememberIndex"}.getBool, paused: data{"paused"}.getBool, privateMode: data{"privateMode"}.getBool,
    reload: data{"reload"}.getStr, reset: data{"reset"}.getStr)

proc setControls*(e: Engine, value: Controls) =
  atomicWrite(e.project / "controls.json", $toJson(value))

proc revision*(): string = $getTime().toUnix & "-" & $getTime().nanosecond & "-" & $getCurrentProcessId()

proc newEngine*(w: Workspace): Engine =
  result = Engine(w: w)
  result.project = w.state / digest(w.root)
  let id = $getCurrentProcessId() & "-" & $getTime().toUnix & "-" & $getTime().nanosecond
  result.record = result.project / "stats" / (id & ".json")
  result.controls = result.readControls()

proc syncControls*(e: Engine): bool =
  ## Called at the tool boundary. A reload never kills Codex's stdio process.
  let next = e.readControls()
  if next.reload != e.controls.reload or next.privateMode != e.controls.privateMode or
      next.rememberIndex != e.controls.rememberIndex:
    let workspace = newWorkspace(e.w.root, e.w.allowRun, e.w.persist, e.w.state)
    e.w = workspace
    e.views = ViewStore()
    e.index.clear()
    e.indexBytes = 0
  if next.reset != e.controls.reset or next.privateMode != e.controls.privateMode:
    e.counts = Counts()
    e.record = e.project / "stats" / (revision() & ".json")
  e.controls = next
  not next.paused

proc remembers*(e: Engine): bool =
  (e.w.persist or e.controls.rememberIndex) and not e.controls.privateMode

proc remember*(e: Engine, enabled: bool) =
  var settings = e.readControls()
  if enabled and settings.privateMode: fail("Local storage is disabled in project settings")
  if settings.rememberIndex != enabled:
    settings.rememberIndex = enabled
    settings.reload = revision()
    e.setControls(settings)
  discard e.syncControls()

proc saveStats*(e: Engine) =
  if e.controls.privateMode: return
  try:
    let latest = e.readControls()
    if latest.privateMode or latest.reset != e.controls.reset: return
    atomicWrite(e.record, $toJson(e.counts))
  except CatchableError: discard # a read-only environment must still work

proc noteMcpCall*(e: Engine, name: string, failed: bool, replyBytes: int) =
  ## Only numeric metrics, protocol tool name, timestamp and server version.
  inc e.counts.mcpCalls
  if failed: inc e.counts.mcpErrors
  e.counts.lastTool = name
  e.counts.lastVersion = Version
  e.counts.lastReplyBytes = replyBytes
  e.counts.mcpBytes += replyBytes
  inc e.counts.measuredCalls
  e.counts.lastMcpAt = (epochTime() * 1000).int64
  e.saveStats()

proc totals*(e: Engine): Counts =
  for file in walkFiles(e.project / "stats" / "*.json"):
    try:
      let record = parseJson(readText(file,4096))
      if record.kind != JObject: continue
      for field,value in fieldPairs(result):
        when value is int64 and field notin ["lastMcpAt","lastReplyBytes"]:
          let n = record{field}.getBiggestInt(0)
          if n > 0 and n <= high(int64)-value: value += n
      let stamp = record{"lastMcpAt"}.getBiggestInt(0)
      if stamp > result.lastMcpAt and stamp < 253402300799000'i64:
        result.lastMcpAt = stamp
        result.lastTool = record{"lastTool"}.getStr
        result.lastVersion = record{"lastVersion"}.getStr
        result.lastReplyBytes = max(0'i64,record{"lastReplyBytes"}.getBiggestInt(0))
    except CatchableError: discard

proc since*(now, baseline: Counts): Counts =
  ## Subtract additive counters only. The most recent response is not a sum.
  result = now
  if now.mcpCalls<baseline.mcpCalls or now.inputBytes<baseline.inputBytes: return
  for field,n,b in fieldPairs(result,baseline):
    when n is int64 and field notin ["lastMcpAt","lastReplyBytes"]:
      n = max(0'i64, n-b)
  if result.mcpCalls==0:
    result.lastMcpAt=0
    result.lastTool=""
    result.lastVersion=""
    result.lastReplyBytes=0

proc lastCall*(c: Counts): string =
  if c.lastMcpAt == 0: return "—"
  let localTime = fromUnix(c.lastMcpAt div 1000).local()
  c.lastTool & " · " & localTime.format("yyyy-MM-dd HH:mm:ss")

proc compareSizes*(before, after: int64, asBytes = false): Comparison =
  result.input = if asBytes: before else: estimatedTokens(before)
  result.output = if asBytes: after else: estimatedTokens(after)
  result.saved = max(0'i64, result.input - result.output)
  result.extra = max(0'i64, result.output - result.input)
  if result.input > 0:
    result.percentSaved = 100.0 * result.saved.float / result.input.float

proc comparison*(c: Counts, asBytes = false): Comparison =
  compareSizes(c.inputBytes, c.outputBytes, asBytes)

proc breakdown*(c: Counts, asBytes = false): array[4, Comparison] =
  # Existing installations only stored total bytes. Keep these as a separate row.
  proc remainder(total, reads, extracts, logs: int64): int64 =
    result = total
    for n in [reads, extracts, logs]:
      result = max(0'i64, result - n)
  let oldIn = remainder(c.inputBytes, c.readIn, c.extractIn, c.logIn)
  let oldOut = remainder(c.outputBytes, c.readOut, c.extractOut, c.logOut)
  [compareSizes(c.readIn, c.readOut, asBytes),
   compareSizes(c.extractIn, c.extractOut, asBytes),
   compareSizes(c.logIn, c.logOut, asBytes),
   compareSizes(oldIn, oldOut, asBytes)]

proc stats*(c: Counts): string =
  result = "MCP calls: " & $c.mcpCalls & " (failed: " & $c.mcpErrors & ")" &
    "\nLast MCP tool: " & c.lastCall &
    "\nTotal Reads: " & $c.reads & "\nHits (Unchanged): " & $c.hits &
    "\nDiffs (Modified): " & $c.diffs & "\nIndex hits: " & $c.indexHits &
    "\nReused from disk: " & $c.diskHits & "\nParsed files: " & $c.analyzed & "\nCompared bytes (in / out): " &
    $c.inputBytes & " / " & $c.outputBytes
  if c.inputBytes > 0:
    let pct = (1 - c.outputBytes.float / c.inputBytes.float) * 100
    result.add "\nByte reduction: " & pct.formatFloat(ffDecimal, 1) & "%"

  let t = c.comparison()
  result.add "\nEstimated tokens (in / out): " & $t.input & " / " & $t.output &
    "\nEstimated tokens saved: " & $t.saved & " (" &
    t.percentSaved.formatFloat(ffDecimal, 1) & "%, " & $BytesPerToken & " bytes/token)"
  if t.extra > 0: result.add "\nEstimated extra tokens: " & $t.extra

proc measure*(e: Engine, original: int, output: string, kind: SourceKind) =
  e.counts.inputBytes += original
  e.counts.outputBytes += output.len
  case kind
  of reading:
    e.counts.readIn += original
    e.counts.readOut += output.len
  of extraction:
    e.counts.extractIn += original
    e.counts.extractOut += output.len
  of logs:
    e.counts.logIn += original
    e.counts.logOut += output.len

proc prune*(e: Engine, group = "index", limit = 5000, days = 30): int =
  if group notin ["stats","index"]: fail("Invalid cache group")
  if group=="index" and limit==0:
    e.index.clear()
    e.indexBytes=0
  var files: seq[(int64,string)]
  for path in walkFiles(e.project / group / "*.json"):
    if not symlinkExists(path):
      files.add (getLastModificationTime(path).toUnix, path)
  files.sort(Descending)
  let cutoff = getTime().toUnix - days.int64 * 86400
  for i, entry in files:
    if i >= limit or entry[0] < cutoff:
      removeFile(entry[1])
      inc result

proc buildIndex(lines:seq[string],ext,key:string):IndexEntry =
  ## Locations contain identifiers and line numbers, never function bodies.
  result=IndexEntry(key:key,items:parseSymbols(lines,ext),complete:true)
  var count=0
  for i,line in masked(lines,ext):
    for word in identifiers(line):
      if word.len>160:
        result.complete=false
        result.locations=default(Table[string,seq[int]])
        return
      let name=identifierKey(word,ext)
      template rows:untyped = result.locations.mgetOrPut(name,@[])
      if rows.len==0 or rows[^1]!=i+1:
        rows.add i+1
        inc count
      if count>8192 or result.locations.len>2048:
        # Oversized files use a direct reference scan instead of an incomplete index.
        result.complete=false
        result.locations=default(Table[string,seq[int]])
        return

proc validIndex(saved:IndexEntry,key,text:string):bool =
  if saved==nil or saved.key!=key: return false
  let n=text.countLines()
  for item in saved.items:
    if item.first<1 or item.last<item.first or item.last>n: return false
  for rows in saved.locations.values:
    var prior=0
    for row in rows:
      if row<=prior or row>n: return false
      prior=row
  true

proc indexSource*(e: Engine, path, text: string): IndexEntry =
  let ext=path.splitFile.ext.toLowerAscii
  # Compare actual contents, including edits with unchanged size or mtime.
  let key=digest("lyra-index-4:" & $defined(lyraPortable) & ext & "\0" & text)
  if path in e.index and e.index[path].key==key:
    inc e.counts.indexHits
    return e.index[path]
  let disk=e.project / "index" / (digest(path) & ".json")
  if e.remembers and fileExists(disk) and not symlinkExists(disk) and not symlinkExists(disk.parentDir):
    try:
      let saved=jsonTo(parseJson(readText(disk,MaxSource)),IndexEntry)
      if saved.validIndex(key,text):
        result=saved
        inc e.counts.indexHits
        inc e.counts.diskHits
    except CatchableError: discard
  if result==nil:
    result=buildIndex(text.splitLines,ext,key)
    inc e.counts.analyzed
    if e.remembers and not symlinkExists(disk.parentDir) and not symlinkExists(disk):
      try:
        let data= $toJson(result)
        let latest=e.readControls()
        if data.len<=MaxSource and not latest.privateMode and latest.reload==e.controls.reload:
          atomicWrite(disk,data)
      except CatchableError: discard
  let size=text.len+result.items.len*128+result.locations.len*128
  if e.index.len>=e.w.maxFiles or e.indexBytes+size>16*1024*1024:
    e.index.clear()
    e.indexBytes=0
  e.indexBytes+=size
  e.index[path]=result

proc indexFile*(e:Engine,path,text:string):seq[Symbol] =
  e.indexSource(path,text).items

proc referenceLines*(entry:IndexEntry,text,ext,symbol:string):seq[int] =
  if entry.complete and symbol.len<=160:
    return entry.locations.getOrDefault(identifierKey(symbol,ext))
  for i,line in masked(text.splitLines,ext):
    for word in identifiers(line):
      if sameName(word,symbol,ext):
        result.add i+1
        break
