import std/[os, strutils, parseutils]
import ../engine/[workspace, state, views, budget]
import symbols

proc shielded*(path: string): bool =
  let file = path.extractFilename.toLowerAscii
  let ext = file.splitFile.ext
  case ext
  of ".json": file.endsWith("-lock.json") or file.endsWith(".lock.json") or
    file in ["npm-shrinkwrap.json","deno.lock.json"]
  of ".yaml", ".yml": file.splitFile.name.endsWith("-lock")
  of ".css", ".js", ".mjs": file.splitFile.name.endsWith(".min")
  of ".map", ".lock": true
  else: file in ["go.sum","bun.lockb"]

proc lookup(text, query: string): string =
  let needle = query.toLowerAscii
  if needle.len == 0: fail("Query cannot be empty")
  if text.strip.startsWith("{") and text.len <= 2*1024*1024:
    try:
      let doc = parseJson(text)
      for group in ["packages","dependencies"]:
        let deps = doc{group}
        if deps != nil and deps.kind == JObject:
          for key, entry in deps:
            let name = key.toLowerAscii
            if name == needle or name.endsWith("node_modules/" & needle):
              let version = entry{"version"}.getStr
              if version.len > 0: return key & " version: " & version
    except JsonParsingError: discard
  let lines = text.splitLines
  var count, until: int
  for i,line in lines:
    let col = line.toLowerAscii.find(needle)
    if col >= 0:
      until = i+3
      inc count
    if col >= 0 or (count > 0 and i <= until):
      var start = max(0, col - 80)
      while start > 0 and (ord(line[start]) and 0xc0) == 0x80: dec start
      result.add $(i+1) & ": " & capped(line[start..^1], 300) & "\n"
    if count >= 12: break
  if count == 0: result = "No matches for " & query

proc diff*(before, after: string): string =
  ## Prefix/suffix trimming bounds the LCS matrix even on long files.
  let a = before.splitLines
  let b = after.splitLines
  var first, tail: int
  while first < min(a.len,b.len) and a[first] == b[first]: inc first
  while tail < min(a.len,b.len)-first and a[^(tail+1)] == b[^(tail+1)]: inc tail
  let n = a.len - first - tail
  let m = b.len - first - tail
  if n == 0 and m == 0: return after
  if (n+1)*(m+1) > 300000: return after
  var lcs = newSeq[int32]((n+1)*(m+1))
  template cell(i,j: int): untyped = lcs[(i)*(m+1)+(j)]
  for i in countdown(n-1,0):
    for j in countdown(m-1,0):
      cell(i,j) = if a[first+i] == b[first+j]: 1 + cell(i+1,j+1)
                  else: max(cell(i+1,j), cell(i,j+1))
  result = "[DIFF] previous view → current view\n"
  var i, j: int
  while i < n or j < m:
    if i < n and j < m and a[first+i] == b[first+j]:
      inc i
      inc j
      continue
    let startI = i
    let startJ = j
    var changes = ""
    while i < n or j < m:
      if i < n and j < m and a[first+i] == b[first+j]: break
      if j == m or (i < n and cell(i+1,j) >= cell(i,j+1)):
        changes.add "-" & a[first+i] & "\n"
        inc i
      else:
        changes.add "+" & b[first+j] & "\n"
        inc j
    result.add "@@ -" & $(first+startI+ord(i>startI)) & "," & $(i-startI) &
      " +" & $(first+startJ+ord(j>startJ)) & "," & $(j-startJ) & " @@\n" & changes
    if result.len >= after.len: return after

proc parseSuffix(path: var string, first,last: var int) =
  let pos = path.rfind("#L")
  if pos < 0: return
  var i = pos+2
  var a,b: int
  let used = parseInt(path, a, i)
  if used <= 0: return
  i += used
  b = a
  if i < path.len and path[i] == '-':
    inc i
    if i < path.len and path[i]=='L': inc i
    let n = parseInt(path, b, i)
    if n <= 0: return
    i += n
  if i != path.len: return
  if a <= 0 or b < a or first != 0 or last != 0: fail("Invalid or duplicate line range")
  first = a
  last = b
  path.setLen(pos)

proc compactPage(lines: seq[string], first,last: int, seen: seq[Span]): string =
  ## Keep source verbatim. A range header replaces repeated line numbers.
  var cursor=first
  for span in seen:
    if cursor < span.first:
      result.add "Lines " & $cursor & "-" & $(span.first-1) & "\n"
      for i in cursor..<span.first: result.add lines[i-1] & "\n"
    result.add "[CACHED] " & $span.first & "-" & $span.last & "\n"
    cursor=span.last+1
  if cursor<=last:
    result.add "Lines " & $cursor & "-" & $last & " of " & $lines.len & "\n"
    for i in cursor..last: result.add lines[i-1] & "\n"
  if seen.len>0: result.add "[force_full to restore]\n"
  if last<lines.len: result.add "[next: start_line=" & $(last+1) & "]"

proc readRanges(e: Engine, path,text,ranges:string, force:bool, limit:int): string =
  ## One file snapshot, up to eight ordered ranges. No intervening lines.
  let lines=text.splitLines
  let count=lines.len-ord(lines.len>1 and lines[^1].len==0 and text.endsWith('\n'))
  var spans: seq[Span]
  var raw=""
  var original=0
  for part in ranges.split(','):
    var spec="#L" & part.strip
    var first,last:int
    parseSuffix(spec,first,last)
    if spec.len>0 or first<1 or last>count or spans.len>=8 or
        (spans.len>0 and spans[^1].last>=first):
      fail("Use up to 8 ordered, non-overlapping ranges within the file")
    spans.add (first,last)
    if result.len>0:
      result.add '\n'
      raw.add '\n'
      inc original
    result.add "L" & $first & (if last>first: "-" & $last else: "") & "\n"
    for i in first..last:
      if i>first: result.add '\n'
      result.add lines[i-1]
      if i>first: raw.add '\n'
      raw.add lines[i-1]
      original+=lines[i-1].len+ord(i>first)
      if result.len>MaxReply: fail("Response too large. Select fewer lines")
  inc e.counts.reads
  if e.w.compact:
    if not force and not result.fits(limit):
      result=fitText(result,limit)
      # Undelivered lines are neither cache hits nor savings.
      e.measure(result.len,result,reading,result)
      return
    else:
      let version=fileVersion(text)
      var seen=true
      for span in spans:
        let prior=e.views.recordRange(path,version,span.first,span.last)
        if prior.len!=1 or prior[0]!=span: seen=false
      const note="[CACHED] unchanged, force_full to restore"
      if seen and not force and result.len>note.len:
        result=note
        inc e.counts.hits
  if result.startsWith("[CACHED]"): inc e.counts.repeatedReads
  e.measure(original,result,reading,raw)

proc readSmart*(e: Engine, file: string, startLine = 0, endLine = 0,
    force = false, query = "", symbol = "", occurrence = 0, kind = reading, ranges = "", maxTokens=ReadBudget): string =
  let limit=if force or not e.w.compact:0 else:maxTokens
  var path = file
  var a = startLine
  var b = endLine
  parseSuffix(path, a, b)
  let resolved = e.w.resolve(path)
  let text = readText(resolved)
  let ext = resolved.splitFile.ext.toLowerAscii
  let sliced = a != 0 or b != 0
  if ord(sliced)+ord(symbol.len > 0)+ord(query.len > 0)+ord(ranges.len > 0)>1:
    fail("Choose one of range, symbol or query")
  if ranges.len>0: return e.readRanges(resolved,text,ranges,force,limit)
  var key = $(%*[resolved, a,b,query,symbol,occurrence])
  var view, shorter: string
  var reused = false
  var baseline:string
  if query.len > 0:
    view = lookup(text, query)
    baseline=view
  elif symbol.len > 0:
    if text.len > MaxSource: fail("Source exceeds 1 MiB. Select a line range")
    let selection = symbolSelection(text,ext,symbol,occurrence,e.indexFile(resolved,text))
    view = selection.body
    baseline=view
    # Definitions and line ranges share a snapshot, even across MCP tools.
    if e.w.compact and selection.ranges.len in 1..16 and view.fits(limit) and view.len < MaxReply:
      let snapshot = fileVersion(text)
      var locations = ""
      reused=true
      for span in selection.ranges:
        let covered=e.views.recordRange(resolved,snapshot,span.first,span.last)
        if covered.len!=1 or covered[0]!=span: reused=false
        locations.add " " & $span.first & "-" & $span.last
      if reused: shorter="[CACHED] " & symbol & locations & " (force_full to restore)"
  elif shielded(path) and not (force or sliced):
    view = "[Shielded] " & path.extractFilename & " (" & $text.len &
      " bytes). Use query, a line range or force_full."
    baseline=view
  elif force and not sliced:
    if text.len > MaxReply: fail("Response too large. Request a line range or symbol")
    if shielded(path) or text.count('\n') >= e.w.pageSize: key.add "/full"
    view = text
    baseline=text
    if e.w.compact:
      let last=max(1,text.count('\n')+ord(not text.endsWith('\n')))
      discard e.views.recordRange(resolved,fileVersion(text),1,last)
  else:
    var lines = text.splitLines
    if lines.len > 1 and lines[^1].len == 0 and text.endsWith('\n'): lines.setLen(lines.len-1)
    if a < 0 or b < 0: fail("Invalid line range")
    a = max(1, a)
    if a > lines.len: fail("start_line exceeds total line count")
    if b == 0: b = min(lines.len, a + e.w.pageSize - 1)
    b = min(b, lines.len)
    if b < a: fail("Invalid line range")
    # Cover explicit end_line and #Lx-y too. Reserve room for the range and
    # continuation markers. An oversized single line is never marked as seen.
    let compact=e.w.compact and not force
    if compact:
      var size=0
      for i in a..b:
        size+=lines[i-1].len+1
        if size>CompactBytes-160 and i>a:
          b=i-1
          break
    let stamp=fileVersion(text)
    # Select a complete page before mutating the shared coverage cache.
    # With no explicit range the first page still represents just lines a..b.
    # The same request always selects the same page, even after cache hits.
    # Grow to the largest complete prefix within the budget, including hints.
    if compact and b>a and (sliced or b<lines.len or not text.fits(limit)):
      if not compactPage(lines,a,b,@[]).fits(limit):
        var lo=a
        var hi=b-1
        while lo<hi:
          let mid=lo+(hi-lo+1) div 2
          if compactPage(lines,a,mid,@[]).fits(limit): lo=mid
          else: hi=mid-1
        b=lo
    if sliced or b<lines.len:
      view="Lines " & $a & "-" & $b & " of " & $lines.len & "\n" & numbered(lines,a,b)
      if b<lines.len: view.add "[next: start_line=" & $(b+1) & ", end_line=" &
          $min(lines.len,b+e.w.pageSize) & "]"
      baseline=lines[a-1..b-1].join("\n")
      if (not sliced or endLine==0) and (b<lines.len or text.endsWith('\n')): baseline.add '\n'
    else:
      baseline=text
      view=text
    if compact:
      let seen=e.views.overlaps(resolved,stamp,a,b)
      if seen.len>0 or ((sliced or b<lines.len) and (b-a>=10 or not view.fits(limit))):
        shorter=compactPage(lines,a,b,seen)
        reused=seen.len>0
        if not shorter.fits(limit):
          shorter=compactPage(lines,a,b,@[])
          reused=false
    if e.w.compact and view.len<=MaxReply and
        (view.fits(limit) or (shorter.len>0 and shorter.fits(limit))):
      discard e.views.recordRange(resolved,stamp,a,b)
    key.add "/" & $b
  if kind==reading: inc e.counts.reads
  if not view.fits(limit) and (shorter.len==0 or not shorter.fits(limit)):
    # Never diff an incomplete preview or mistake an omitted line for a hit.
    result=fitText(view,limit)
    e.measure(result.len,result,kind,result)
    return
  view = capped(view)
  let previous = e.views.observe(key,view)
  result = view
  if not force and e.w.compact:
    if previous.status == identical:
      inc e.counts.hits
      const note = "[CACHED] unchanged, force_full to restore"
      if view.len >= note.len: result = note
      elif view.len >= 8: result = "[CACHED]"
    else:
      if shorter.len>0 and shorter.fits(limit) and (shorter.len<view.len or not view.fits(limit)):
        result=shorter
      if previous.status == edited:
        let patch = diff(previous.before, view)
        if patch.len < result.len and patch.fits(limit):
          result=patch
          inc e.counts.diffs
      if reused and result==shorter: inc e.counts.hits
  if previous.status==identical or reused: inc e.counts.repeatedReads
  if not result.fits(limit): result=fitText(result,limit)
  e.measure(baseline.len,result,kind,baseline)
