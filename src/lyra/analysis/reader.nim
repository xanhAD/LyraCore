import std/[os, strutils, parseutils]
import ../engine/[workspace, state, views]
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

proc readSmart*(e: Engine, file: string, startLine = 0, endLine = 0,
    force = false, query = "", symbol = "", occurrence = 0): string =
  var path = file
  var a = startLine
  var b = endLine
  parseSuffix(path, a, b)
  let resolved = e.w.resolve(path)
  let text = readText(resolved)
  let ext = resolved.splitFile.ext.toLowerAscii
  let sliced = a != 0 or b != 0
  if ord(sliced)+ord(symbol.len > 0)+ord(query.len > 0)>1:
    fail("Choose one of range, symbol or query")
  var key = $(%*[resolved, a,b,query,symbol,occurrence])
  var view: string
  if query.len > 0: view = lookup(text, query)
  elif symbol.len > 0:
    if text.len > MaxSource: fail("Source exceeds 1 MiB. Select a line range")
    view = symbolText(text, ext, symbol, occurrence)
  elif shielded(path) and not (force or sliced):
    view = "[Shielded] " & path.extractFilename & " (" & $text.len &
      " bytes). Use query, a line range or force_full."
  elif force and not sliced:
    if text.len > MaxReply: fail("Response too large. Request a line range or symbol")
    if shielded(path) or text.count('\n') >= e.w.pageSize: key.add "/full"
    view = text
  else:
    var lines = text.splitLines
    if lines.len > 1 and lines[^1].len == 0 and text.endsWith('\n'): lines.setLen(lines.len-1)
    if a < 0 or b < 0: fail("Invalid line range")
    a = max(1, a)
    if a > lines.len: fail("start_line exceeds total line count")
    if b == 0: b = min(lines.len, a + e.w.pageSize - 1)
    b = min(b, lines.len)
    if b < a: fail("Invalid line range")
    if sliced or b < lines.len:
      view = "Lines " & $a & "-" & $b & " of " & $lines.len & "\n" & numbered(lines,a,b)
      if b < lines.len: view.add "[next: start_line=" & $(b+1) & ", end_line=" &
          $min(lines.len,b+e.w.pageSize) & "]"
    else: view = text
  inc e.counts.reads
  view = capped(view)
  let previous = e.views.observe(key,view)
  result = view
  if not force:
    if previous.status == identical:
      inc e.counts.hits
      const note = "[CACHED] unchanged since last read. Use force_full to refresh."
      if view.len >= note.len: result = note
      elif view.len >= 8: result = "[CACHED]"
    elif previous.status == edited and e.w.compact:
      result = diff(previous.before, view)
      if result != view: inc e.counts.diffs
  e.measure(text.len, result, reading)
