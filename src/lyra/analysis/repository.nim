import std/[os, strutils, sets, tables, algorithm, editdistance, sequtils]
import ../engine/[workspace, state, views, tokenizer, budget]
import symbols, reader, semantics, intent

type
  Report = object
    files, skipped, bytes: int
    limited: bool
  Module = object
    name: string
    defs: seq[Symbol]
    uses: HashSet[string]
    incoming, proximity: int
    pinned: bool

proc summary(r: Report): string =
  if r.limited: result.add "\n[scan limit reached]"
  if r.skipped > 0: result.add "\n[skipped oversized or unreadable files: " & $r.skipped & "]"

proc fileTier(name:string):int =
  ## Keep discovery deterministic and prefer implementations before examples or tests.
  let path=name.toLowerAscii
  let (_,stem,ext)=path.splitFile
  if ext notin SourceExt: return 3
  if stem.startsWith("test_") or stem.endsWith("_test") or stem.endsWith(".test") or
      stem.endsWith(".spec") or stem.endsWith("_spec"): return 2
  for part in path.split('/'):
    if part in ["tests","test","__tests__","spec","specs","fixtures"]: return 2
    if part in ["docs","examples","samples","demo","benchmarks"]: return 1

iterator scan(e: Engine, root: string, report: var Report, sourceOnly: bool):
    tuple[path, name, ext, text:string] =
  let listing = e.w.listFiles(root, sourceOnly=sourceOnly)
  report.limited = listing.limited
  report.skipped = listing.skipped
  var tiers:array[4,seq[string]]
  for path in listing.paths:
    if not shielded(path):
      tiers[fileTier(path.relativePath(e.w.root).slash)].add path
  for path in concat(tiers[0],tiers[1],tiers[2],tiers[3]):
    var text: string
    try: text = readText(path, MaxSource)
    except CatchableError:
      inc report.skipped
      continue
    report.bytes += text.len
    if report.bytes > 64*1024*1024:
      report.limited = true
      break
    inc report.files
    yield (path, path.relativePath(e.w.root).slash, path.splitFile.ext.toLowerAscii, text)

proc pathSet(names:seq[string]):string =
  ## Preserve path boundaries even for names with whitespace.
  var keys=names
  keys.sort()
  digest(keys.join("\0"))

proc groupedPaths(names:seq[string]):string =
  var groups=initOrderedTable[string,seq[string]]()
  for relative in names:
    let split=relative.rfind('/')
    let dir=if split<0:"." else:relative[0..<split]
    let file=relative[split+1..^1]
    groups.mgetOrPut(dir,@[]).add file
  for dir,files in groups:
    if result.len>0: result.add '\n'
    if files.len==1:
      if dir!=".": result.add dir & "/"
      result.add files[0]
    else:
      result.add dir & ":"
      for file in files:
        result.add " " & (if file.find(Whitespace)>=0: escape(file) else:file)

proc directoryTree*(e: Engine, root = ".", depth = 4, compact=false, reuse=false): string =
  let dir = e.w.resolve(root,true)
  let listing = e.w.listFiles(root, depth)
  result = dir.lastPathPart & "/\n"
  var prev: seq[string]
  var paths = listing.paths
  paths.sort()
  if compact:
    if reuse and e.views.mappedFiles.len>0 and not listing.limited and listing.skipped==0:
      var sources,more:seq[string]
      for path in paths:
        if path.splitFile.ext.toLowerAscii in SourceExt:
          sources.add path.relativePath(e.w.root).slash
        else: more.add path.relativePath(dir).slash
      if sources.len>=10 and sources.pathSet==e.views.mappedFiles:
        let delta="[CACHED] " & $sources.len & " source paths in project_brief. Remaining files:\n" &
          (if more.len==0:"(none)" else:groupedPaths(more))
        if delta.len<64000: return result & delta
    var lastDir=""
    for path in paths:
      let relative=path.relativePath(dir).slash
      let split=relative.rfind('/')
      let folder=if split<0:"." else:relative[0..<split]
      if folder!=lastDir:
        if lastDir.len>0: result.add '\n'
        result.add folder & ":"
        lastDir=folder
      let name=relative[split+1..^1]
      result.add " " & (if name.find(Whitespace)>=0: escape(name) else:name)
      if result.len>64000: return capped(result,64000)
    if listing.limited: result.add "\n[scan limit reached]"
    return
  for path in paths:
    let parts = path.relativePath(dir).slash.split('/')
    var shared = 0
    while shared < min(parts.len,prev.len) and parts[shared] == prev[shared]: inc shared
    for i in shared .. parts.high:
      result.add repeat("  ",i+1) & parts[i] & (if i < parts.high: "/\n" else: "\n")
    prev = parts
    if result.len > 64000: return capped(result,64000)
  if listing.limited: result.add "[scan limit reached]"

proc findSymbol*(e: Engine, query: string, root = ".", exact = false, limit = 15): string =
  if query.len notin 1..160: fail("Symbol name must have 1–160 bytes")
  let q = query.toLowerAscii
  var hits: seq[(int,int,string)]
  var r: Report
  for (path,name,ext,text) in scan(e, root,r,true):
    for sym in e.indexFile(path,text):
      let s = sym.name.toLowerAscii
      var rank = 0
      if not sameName(sym.name,query,ext):
        if exact: continue
        if q == s: rank = 1
        elif s.startsWith(q): rank = 2
        elif q in s: rank = 3
        elif q.len >= 3 and abs(q.len - s.len) <= 2 and editDistanceAscii(s,q) <= 2: rank = 4
        else: continue
      hits.add (rank,fileTier(name),name & ":" & $sym.first & "  " & sym.signature)
      if hits.len > limit*4:
        hits.sort()
        hits.setLen(limit)
  hits.sort()
  if hits.len == 0: result = "No definition found for " & query
  for (rank,_,line) in hits[0 ..< min(hits.len,limit)]:
    if rank == 4:
      if hits[0][0] < 4: break
      result.add "[similar] "
    result.add line & "\n"
  result.add r.summary

proc matchingLine*(raw,query:string,width:int,force=false,identifier=false):string =
  ## Byte budgets are independent of Unicode code point boundaries.
  ## Always retain the literal hit, even when it is larger than the preview.
  let line=raw.strip
  if line.len<=width or (force and line.len<=MaxReply-1024): return line
  let lower=line.toLowerAscii
  let needle=query.toLowerAscii
  var pos=line.find(query)
  if pos<0: pos=lower.find(needle)
  var n=query.len
  if pos<0 and identifier:
    for word in identifiers(line):
      if word.toLowerAscii.replace("_","")==needle.replace("_",""):
        pos=line.find(word)
        n=word.len
        break
  if pos<0: return capped(line,width)
  let size=max(n+24,width-8)
  var first=max(0,min(pos-(size-n) div 2,line.len-size))
  while first>0 and (ord(line[first]) and 0xc0)==0x80: dec first
  let last=min(line.len,first+size+3)
  var stop=last
  while stop<line.len and (ord(line[stop]) and 0xc0)==0x80: inc stop
  if first>0: result.add "… "
  result.add line[first..<stop]
  if stop<line.len: result.add " …"

proc search*(e: Engine, q: string, root = ".", limit = 25,
             references = true, sensitive = true, parts:ptr seq[Fragment]=nil, remaining=false, force=false): string =
  if q.len == 0: fail("Empty query")
  var r: Report
  var count, omitted: int
  let needle = if sensitive: q else: q.toLowerAscii
  for (path,name,ext,text) in scan(e,root,r,references):
    var firstHit=true
    let secondary=fileTier(name)>0
    let refs=if references: e.indexSource(path,text).referenceLines(text,ext,q) else: @[]
    if references and refs.len==0: continue
    let lines=text.splitLines
    var stamp:FileStamp
    var stamped=false
    template emitRow(row:int) =
      inc count
      if count>limit:
        if result.len==0: result="[No unseen hits]\n"
        result.add "[result limit reached]"
        return
      if not stamped and (parts!=nil or remaining):
        stamp=fileVersion(text)
        stamped=true
      let body=matchingLine(lines[row-1],q,320,force,references)
      var part=Fragment(path:path,stamp:stamp,first:row,last:row,excerpt:true,secondary:secondary)
      if remaining and (e.views.delivered(part) or e.views.seenExcerpt(part,body)):
        inc omitted
      else:
        let prefix=if firstHit or not e.w.compact: name & ":" else: "  "
        result.add prefix & $row & "  "
        part.start=result.len
        result.add body
        part.stop=result.len
        if parts!=nil: parts[].add part
        result.add '\n'
        firstHit=false
    if references:
      for row in refs:
        if row in 1..lines.len: emitRow(row)
    else:
      for i,line in lines:
        if needle in (if sensitive: line else: line.toLowerAscii): emitRow(i+1)
  if count == 0: result = "No matches for " & q
  elif count==omitted: result="[No unseen hits]"
  result.add r.summary

proc traceContext*(e: Engine, symbol, root: string, limit: int,
    includeBody=false, force=false, parts:ptr seq[Fragment]=nil): string =
  ## Resolve declaration and use sites against one snapshot per file.
  var report: Report
  var defs,uses: seq[string]
  var hits:seq[Fragment]
  var offset=0
  var candidate: tuple[path,name,text:string, first,last:int]
  var matches=0
  var more = false
  for (path,name,ext,text) in scan(e,root,report,true):
    var declared: HashSet[int]
    let entry=e.indexSource(path,text)
    for item in entry.items:
      if sameName(item.name,symbol,ext):
        declared.incl item.first
        inc matches
        if includeBody and matches==1:
          candidate=(path,name,text,item.first,item.last)
        if defs.len < limit:
          var signature=item.signature
          # A multi-line signature can only be elided if every contributing
          # line was sent verbatim for the same version of this file.
          if e.w.compact and not force and signature.len>32:
            let prior=e.views.overlaps(path,fileVersion(text),item.first,min(item.last,item.first+15))
            if prior.len>0 and prior[0].first==item.first:
              let lines=text.splitLines
              if item.first>=1 and prior[0].last<=lines.len:
                let source=lines[item.first-1..prior[0].last-1].join(" ").splitWhitespace.join(" ")
                if source.startsWith(signature.splitWhitespace.join(" ")): signature="[CACHED]"
          defs.add name & ":" & $item.first & "  " & signature
        else: more = true
    if uses.len >= limit:
      more = true
      continue
    let refs=entry.referenceLines(text,ext,symbol)
    if refs.len==0: continue
    let lines=text.splitLines
    var firstUse=true
    let secondary=fileTier(name)>0
    let stamp=fileVersion(text)
    for row in refs:
      if row notin 1..lines.len or row in declared: continue
      if uses.len>=limit:
        more=true
        break
      let prefix=if firstUse or not e.w.compact: name & ":" else: "  "
      let label=prefix & $row & "  "
      uses.add label & matchingLine(lines[row-1],symbol,300,force,true)
      if parts!=nil:
        hits.add Fragment(path:path,stamp:stamp,first:row,last:row,start:offset+label.len,
          stop:offset+uses[^1].len,excerpt:true,secondary:secondary)
      offset+=uses[^1].len+1
      firstUse=false
  let refs=if uses.len>0: uses.join("\n") else: "(none)"
  let suffix=(if more: "\n[results limited]" else: "") & report.summary
  template appendUses(head:string):string =
    block:
      let lead=head
      if parts!=nil:
        for hit in hits:
          var item=hit
          item.start+=lead.len
          item.stop+=lead.len
          parts[].add item
      lead & refs & suffix
  # Never guess between overloads, even when max_results hides a candidate.
  if includeBody and matches==1:
    let lines=candidate.text.splitLines
    let first=candidate.first
    let last=candidate.last
    if first>=1 and last>=first and last<=lines.len:
      let header=candidate.name & ":" & $first & "-" & $last & "\n"
      let body=lines[first-1..last-1].join("\n")
      let lead=header & body & "\nUses\n"
      if lead.len+refs.len+suffix.len <= (if e.w.compact and not force: CompactBytes else: MaxReply):
        let stamp=fileVersion(candidate.text)
        if parts!=nil:
          parts[].add Fragment(path:candidate.path,stamp:stamp,first:first,last:last,
            start:header.len,stop:header.len+body.len)
        elif e.w.compact:
          discard e.views.recordRange(candidate.path,stamp,first,last)
        return appendUses(lead)
      return appendUses(header & "[Body omitted. Use read_view.]\nUses\n")
  result=appendUses("Definitions\n" & (if defs.len>0:defs.join("\n") else:"(none)") &
    "\nUsage candidates\n")

proc rankModules(files: var seq[Module]) =
  ## Score distinct callers and direct neighbors of a pinned file exactly once.
  var source = initTable[string,int]()
  for i,file in files:
    for item in file.defs:
      if item.kind in ["let","const","val","var"] or item.name.len < 3: continue
      let key=identifierKey(item.name,file.name.splitFile.ext.toLowerAscii)
      let owner = source.getOrDefault(key,i)
      source[key] = if owner == i: i else: -1
  for i in 0..<files.len:
    var targets: HashSet[int]
    for word in files[i].uses:
      let destination = source.getOrDefault(word,-1)
      if destination >= 0 and destination != i: targets.incl destination
    for dest in targets:
      inc files[dest].incoming
      if files[i].pinned: inc files[dest].proximity
      if files[dest].pinned: inc files[i].proximity
  files.sort(proc(a,b:Module):int =
    result = cmp((b.pinned,b.proximity,b.incoming),(a.pinned,a.proximity,a.incoming))
    if result == 0: result = cmp(fileTier(a.name),fileTier(b.name))
    if result == 0: result = cmp(a.name,b.name))

proc snapshotPath(e:Engine):string = e.project / "index" / "structure.json"

proc structureEntry(idx:IndexEntry):JsonNode =
  var names:seq[string]
  for sym in idx.items:
    if names.len==6: break
    if sym.name.len in 2..80 and sym.kind notin ["let","var","field"] and sym.name notin names:
      names.add sym.name
  %*[idx.key,names]

proc projectChanges*(e:Engine,budget=800):string =
  ## A checkpoint holds relative source paths, index fingerprints and a few
  ## declaration names. Partial scans and previews never advance it.
  if not e.remembers: fail("Enable project memory before requesting changes")
  let path=e.snapshotPath
  if symlinkExists(path) or symlinkExists(path.parentDir): fail("Linked project memory")
  let policy= digest($(%e.w.ignores))
  var previous=newJObject()
  var initial=true
  if fileExists(path):
    let old=parseJson(readText(path,MaxRead))
    if old.kind!=JObject or "files" notin old or old["files"].kind!=JObject: fail("Invalid project checkpoint. Clear cache to reset.")
    if old{"policy"}.getStr==policy:
      previous=old["files"]
      initial=false
  var report:Report
  var current=newJObject()
  for (file,name,ext,text) in scan(e,".",report,true):
    let idx=e.indexSource(file,text)
    current[name]=structureEntry(idx)
  if report.limited or report.skipped>0:
    return "Checkpoint unchanged. Incomplete scan." & report.summary
  var added,modified,removed:seq[string]
  if not initial:
    for name,entry in current:
      let titles=entry[1].getElems.mapIt(it.getStr).join(", ")
      let suffix=if titles.len>0:"  " & titles else:""
      if name notin previous: added.add "+ " & name & suffix
      elif entry!=previous[name]: modified.add "~ " & name & suffix
    for name in previous.keys:
      if name notin current: removed.add "- " & name
  if initial:
    result="Saved project checkpoint (" & $current.len & " files)."
  elif added.len+modified.len+removed.len==0:
    return "No source changes."
  else:
    result="Changes +" & $added.len & " ~" & $modified.len & " -" & $removed.len & "\n" &
      (modified & added & removed).join("\n")
  if not result.fits(budget):
    return fitText(result,budget,"\n[Preview. Checkpoint unchanged. Use force_full.]")
  let content= $(%*{"policy":policy,"files":current})
  if content.len>MaxRead or result.len>MaxReply: fail("Checkpoint too large")
  let latest=e.readControls()
  if latest.privateMode or latest.reload!=e.controls.reload: fail("Memory setting changed")
  if not symlinkExists(path) and not symlinkExists(path.parentDir):
    atomicWrite(path,content)
  else: fail("Linked project memory")

proc repoMap*(e: Engine, root = ".", budget = 1000, focus: seq[string] = @[], compact = false, brief=false, complete:ptr string=nil): string =
  let ceiling = budget*4
  var report: Report
  var files: seq[Module]
  let init=e.remembers and root=="." and not fileExists(e.snapshotPath)
  let checkpoint=newJObject()
  for (path,name,ext,text) in scan(e, root,report,true):
    let entry=e.indexSource(path,text)
    if init: checkpoint[name]=structureEntry(entry)
    var file = Module(name: name, defs: entry.items)
    for f in focus:
      if name == f.slash or path.slash == f.slash or name.endsWith("/" & f.slash):
        file.pinned = true
    if entry.complete:
      for word in entry.locations.keys:
        if word.len>=2: file.uses.incl word
    else:
      for line in masked(text.splitLines,ext):
        for word in identifiers(line):
          if word.len in 2..160 and file.uses.len < 3000: file.uses.incl identifierKey(word,ext)
    files.add file
  if init and not report.limited and report.skipped==0:
    try:
      let latest=e.readControls()
      let path=e.snapshotPath
      let data= $(%*{"policy": digest($(%e.w.ignores)),"files":checkpoint})
      if not latest.privateMode and latest.reload==e.controls.reload and data.len<=MaxRead and
          not fileExists(path) and not symlinkExists(path) and not symlinkExists(path.parentDir):
        atomicWrite(path,data)
    except CatchableError: discard
  rankModules(files)
  result = "Repository map (" & $files.len & " files)" & report.summary & "\n"
  var blocks: seq[string]
  var space = ceiling - result.len - 24
  # Reserve one location per module before spending remaining bytes on details.
  for file in files:
    var head = file.name & "\n"
    if not compact and file.defs.len > 0:
      head.add "  " & $file.defs[0].first & " " & capped(file.defs[0].signature,90) & "\n"
    if head.len > space:
      if blocks.len == 0:
        blocks.add capped(head,space)
        space = 0
      break
    blocks.add head
    space -= head.len
  if compact:
    # Spend the remaining budget on callable names instead of long parameter lists.
    # Keep filenames visible even for modules with no recognized declarations.
    for i,group in blocks.mpairs:
      if brief and i>=10 and not files[i].pinned: continue
      var row=""
      for item in files[i].defs:
        if item.kind in ["let","const","val","var","field"]: continue
        let cell=(if row.len==0: "  " else: " ") & item.name & ":" & $item.first
        if row.len+cell.len+1 > min(space,if files[i].pinned: 200 elif brief: 48 else: 72): break
        row.add cell
      if row.len>0:
        group.add row & "\n"
        space-=row.len+1
  else:
    for level in 1..7:
      for i,group in blocks.mpairs:
        if level >= files[i].defs.len: continue
        let item = files[i].defs[level]
        let row = "  " & $item.first & " " & item.signature & "\n"
        if row.len <= space:
          group.add row
          space -= row.len
  if compact and brief and blocks.len>10:
    var ranked,extras:seq[string]
    for i,group in blocks:
      if i<10 or files[i].pinned or group!=files[i].name & "\n": ranked.add group
      else: extras.add files[i].name
    let folded=ranked.join("") & groupedPaths(extras) & "\n"
    if folded.len<blocks.join("").len and tokenCount(folded)<tokenCount(blocks.join("")):
      result.add folded
    else: result.add blocks.join("")
  else: result.add blocks.join("")
  if files.len > blocks.len: result.add "+" & $(files.len - blocks.len) & " more files"
  result = capped(result,ceiling)
  # Keep the wire-size cap and also enforce the requested token limit.
  if tokenCount(result)>budget:
    var lo=0
    var hi=result.len
    var fit=""
    while lo<hi:
      let mid=(lo+hi) div 2
      let trial=prefix(result,mid) & "\n…"
      if tokenCount(trial)<=budget:
        fit=trial
        lo=mid+1
      else: hi=mid
    result=fit
  elif complete!=nil and compact and brief and files.len==blocks.len and files.len>=10 and
      not report.limited and report.skipped==0 and result.len<ceiling:
    complete[]=pathSet(files.mapIt(it.name))

type Match=tuple[score:int,label,body:string,part:Fragment,ident:string,ending:int]

proc inspectRanked(e:Engine,best:seq[Match],terms:seq[string],root:string,
                   budget:int,parts:ptr seq[Fragment],callsOnly=false,targets:seq[string]= @[]):string =
  ## Return the declaration when it fits. For large definitions use the
  ## signature and a window around the most relevant matching line.
  let cap=if budget<=0:MaxReply else:budget
  var shown:seq[Fragment]
  var names=targets
  var fileTexts=initTable[string,string]()
  for hit in best:
    if hit.score*2<best[0].score or shown.len>=4: break
    var h=hit.part
    let name=h.path.relativePath(e.w.root).slash
    let path=e.w.resolve(name)
    if not fileTexts.hasKey(path): fileTexts[path]=readText(path,MaxSource)
    let text=fileTexts[path]
    if fileVersion(text).fingerprint!=h.stamp.fingerprint: fail("File changed during lookup. Retry.")
    let lines=text.splitLines
    let last=min(lines.len,hit.ending)
    if h.first notin 1..last: continue
    if hit.ident notin names: names.add hit.ident
    if callsOnly:
      if names.len==4: break
      continue
    var a=h.first
    var b=last
    let remaining=max(32,cap-tokenCount(result).int)
    let reserve=if best.len>1:min(160,cap div 4) else:min(96,cap div 4)
    let room=if budget<=0:remaining else:max(32,remaining-reserve)
    var body=if last-a<150 or budget<=0:lines[a-1..last-1].join("\n") else:""
    var head=name & ":" & $a & "-" & $last & "\n"
    if budget>0 and (body.len==0 or not fits(head & body,room)):
      var pivot=a
      var high=0
      for row in a+1..last:
        let lower=lines[row-1].toLowerAscii
        var value=0
        for term in terms:
          if term.len>=3 and term!=hit.ident.toLowerAscii and term in lower: inc value
        if value>high:
          high=value
          pivot=row
      a=max(a,pivot-3)
      b=min(last,a+11)
      if a>h.first: head.add capped(lines[h.first-1].strip,100) & "\n"
      head.add "[excerpt L" & $a & "]\n"
      body=lines[a-1..b-1].join("\n")
      while b>pivot and not fits(head & body,room):
        dec b
        body=lines[a-1..b-1].join("\n")
    if result.len>0 and not fits(result & head & body,cap): break
    h.first=a
    h.last=b
    result.add head
    h.start=result.len
    result.add body
    h.stop=result.len
    result.add "\n"
    shown.add h
    if parts!=nil: parts[].add h
    if tokenCount(result)>=cap-32: return
  # Resolve all requested symbols in one pass and divide the available
  # space fairly. Show line numbers for references already inside the bodies.
  var report:Report
  type Ref = tuple[label,body:string,part:Fragment]
  var samples=newSeq[seq[Ref]](names.len)
  let take=if names.len==1:3 else:2
  for (path,name,ext,text) in scan(e,root,report,true):
    let idx=e.indexSource(path,text)
    var lines:seq[string]
    var stamp:FileStamp
    var code:seq[string]
    for index,symbol in names:
      if samples[index].len>=take: continue
      let rows=idx.referenceLines(text,ext,symbol)
      if rows.len==0: continue
      if lines.len==0:
        lines=text.splitLines
        stamp=fileVersion(text)
        if callsOnly: code=masked(lines,ext)
      for row in rows:
        if row notin 1..lines.len: continue
        if callsOnly and not callsName(code,row-1,ext,symbol): continue
        if idx.items.anyIt(it.first==row and sameName(it.name,symbol,ext)): continue
        let inside=shown.anyIt(it.path==path and row in it.first..it.last)
        if inside and names.len==1: continue
        let body=if inside or names.len>1:"" else:matchingLine(lines[row-1],symbol,180,identifier=true)
        samples[index].add (name & ":" & $row,body,
          Fragment(path:path,stamp:stamp,first:row,last:row,excerpt:true))
        if samples[index].len>=take: break
    if samples.allIt(it.len>=take): break
  for j,symbol in names:
    if samples[j].len==0: continue
    var lead="Uses of " & symbol & " (sample)\n"
    if names.len>1:
      let line="Uses of " & symbol & " · " & samples[j].mapIt(it.label).join(", ") & "\n"
      if fits(result & line,cap): result.add line
      elif fits(result & lead & samples[j][0].label & "\n",cap):
        result.add lead & samples[j][0].label & "\n"
      continue
    for sample in samples[j]:
      let start=lead & sample.label
      if not fits(result & start & "  " & sample.body & "\n",cap):
        if fits(result & start & "\n",cap): result.add start & "\n"
        break
      result.add start & "  "
      var h=sample.part
      h.start=result.len
      result.add sample.body
      h.stop=result.len
      if parts!=nil: parts[].add h
      result.add "\n"
      lead=""
  result.add report.summary
  if callsOnly and result.len==0: result="No uses found."

proc diagnosticWindow(e:Engine,query,root:string,budget:int,parts:ptr seq[Fragment]):string =
  # Compiler references like src/foo.nim(24, 7), app.ts:24:3 or app.ts#L24.
  # Restrict this shortcut to relative source paths in the requested scope.
  let raw=query.strip
  for i,c in raw:
    if c notin {':','(','#'} or i<3: continue
    var pos=i+1
    if c=='#' and pos<raw.len and raw[pos]=='L': inc pos
    let start=pos
    while pos<raw.len and raw[pos] in Digits: inc pos
    if pos==start or pos-start>7: continue
    if pos<raw.len and raw[pos] notin {' ',':',',',')'}: continue
    let name=raw[0..<i].strip
    if name.isAbsolute or name.splitFile.ext.toLowerAscii notin SourceExt: continue
    let path=e.w.resolve(root/name)
    if not path.isRelativeTo(e.w.resolve(root,true)) or shielded(path): fail("Unsupported source location")
    let text=readText(path,MaxSource)
    let lines=text.splitLines
    let line=parseInt(raw[start..<pos])
    if line notin 1..lines.len: fail("Line outside source file")
    let label=path.relativePath(e.w.root).slash
    for radius in countdown(3,0):
      let a=max(1,line-radius)
      let b=min(lines.len,line+radius)
      let head=label & ":" & $a & "-" & $b & " (L" & $line & ")\n"
      let body=lines[a-1..b-1].join("\n")
      if radius>0 and not fits(head & body,budget): continue
      if parts!=nil:
        parts[].add Fragment(path:path,stamp:fileVersion(text),first:a,last:b,
          start:head.len,stop:head.len+body.len)
      return head & body

proc taskContext*(e:Engine,query,root:string,limit:int,parts:ptr seq[Fragment]=nil,
                  semantic=false, adaptive=false, inspect=false, budget=880):string =
  ## Local lexical ranking. Never execute the task or send a prompt elsewhere.
  let window=e.diagnosticWindow(query,root,budget,parts)
  if window.len>0: return window
  let plan=lookupPlan(query)
  let targeted=plan.words.len>0 and plan.kind!=ranked
  let input=if targeted: plan.words.join(" ") else: query
  if plan.kind==callers and plan.words.len>0:
    return e.inspectRanked(@[],@[],root,budget,parts,true,plan.words)
  if plan.kind==locations and plan.words.len==1:
    let located=e.findSymbol(plan.words[0],root,true,limit)
    if not located.startsWith("No definition"): return located
  let expandBody=inspect or plan.kind in {detail,callers}
  var terms:seq[string]
  for token in identifiers(input.toLowerAscii):
    if token.len in 2..96 and token notin terms and token notin
        ["the","how","can","and","for","fix","where","with","this","from","find","code","does","please"]:
      terms.add token
      if terms.len>=12: break
  if terms.len==0 and plan.concepts.len==0: fail("Include a filename, identifier or task keyword")
  let wantsTests=terms.anyIt(it in ["test","tests","spec","fixture","fixtures","benchmark"])
  # MCP names and code frequently differ only in casing, separators or a context suffix.
  let originalWords=input.splitWhitespace
  var primary,keys:seq[string]
  for term in terms:
    let flat=term.replace("_","")
    keys.add flat
    if flat.endsWith("context") and flat.len>=10:
      primary.add flat[0..^8]
  var best:seq[Match]
  var corpus:Corpus
  type Target=tuple[path,name,key:string,first,last:int,ident:string]
  var candidates:seq[Target]
  var report:Report
  proc order(a,b:Match):int =
    result=cmp(b.score,a.score)
    if result==0: result=cmp(a.label,b.label)
  for (path,name,ext,text) in scan(e,root,report,true):
    let entry=e.indexSource(path,text)
    let filename=name.toLowerAscii
    let tier=fileTier(name)
    var lines:seq[string]
    var stamp:FileStamp
    for sym in entry.items:
      if semantic and candidates.len<MaxDocuments and sym.kind notin ["let","var","field"]:
        if lines.len==0:
          lines=text.splitLines
          stamp=fileVersion(text)
        corpus.learn(path,entry.key,sym,lines)
        candidates.add (path,name,entry.key,sym.first,sym.last,sym.name)
      let ident=sym.name.toLowerAscii
      let signature=sym.signature.toLowerAscii
      let flat=ident.replace("_","")
      var score=0
      var matched=0
      for idx,term in terms:
        let key=keys[idx]
        if ident==term or (key.len>1 and flat==key):
          score += (if '_' in term: 52 else: 29)
          inc matched
        elif term in ident or (key.len>=4 and key in flat):
          score+=12
          inc matched
        elif term in signature: score+=5
        if term in filename: inc score
      if flat in primary: score+=52
      var concepts=0
      for conceptWord in plan.concepts:
        if conceptWord in ident:
          score+=18
          inc concepts
        elif conceptWord in filename: score+=2
      if concepts>=2: score+=24
      if score>0 and ident!=sym.name and sym.name in originalWords: score+=4
      if score==0: continue
      if matched>=2: score+=10
      if tier==2 and wantsTests: score+=9
      elif tier>0: score=max(1,score-tier*3)
      if sym.kind in ["var","let","field"] and terms.len>1: score=max(1,score-8)
      if (best.len>=limit and score<=best[^1].score): continue
      if lines.len==0:
        lines=text.splitLines
        stamp=fileVersion(text)
      if sym.first<1 or sym.first>lines.len: continue
      let last=min(min(lines.len,sym.last),sym.first+8)
      let raw=lines[sym.first-1..last-1].join("\n")
      let content=capped(raw,570)
      let part=Fragment(path:path,stamp:stamp,first:sym.first,last:last,
        stop:(if raw.len==content.len:raw.len else:0))
      best.add (score,name & ":" & $sym.first & "-" & $sym.last,content &
        (if last<sym.last: "\n[…]" else: ""),part,sym.name,sym.last)
      best.sort(order)
      if best.len>limit: best.setLen(limit)
  if semantic:
    let scores=corpus.rank(query)
    var ranked:seq[(int,int)]
    for i,item in candidates:
      let score=scores.getOrDefault((item.path,item.key,item.first))
      if score>0:
        let penalty=if wantsTests:0 else:fileTier(item.name)*2
        ranked.add (-max(1,score-penalty),i)
    ranked.sort()
    for (neg,i) in ranked:
      if best.len>=limit and -neg<=best[^1].score: break
      let t=candidates[i]
      let label=t.name & ":" & $t.first & "-" & $t.last
      var present=false
      for hit in best.mitems:
        if hit.label==label:
          hit.score=max(hit.score,-neg)
          present=true
      if not present:
        # Re-read only winning candidates. Never save a body or stale location.
        try:
          let path=e.w.resolve(t.name)
          let text=readText(path,MaxSource)
          if path!=t.path or e.indexSource(path,text).key!=t.key: continue
          let lines=text.splitLines
          let last=min(min(lines.len,t.last),t.first+8)
          if t.first<1 or last<t.first: continue
          let raw=lines[t.first-1..last-1].join("\n")
          let content=capped(raw,570)
          let part=Fragment(path:path,stamp:fileVersion(text),first:t.first,last:last,
            stop:(if raw.len==content.len:raw.len else:0))
          best.add (-neg,label,content & (if last<t.last:"\n[…]" else:""),part,t.ident,t.last)
        except CatchableError: continue
      best.sort(order)
      if best.len>limit: best.setLen(limit)
  if plan.kind==locations and best.len>0:
    for h in best:
      if h.score*2<best[0].score: break
      result.add h.label & "  " & h.ident & "\n"
    return result & report.summary
  if expandBody:
    if best.len==0:
      return e.search(input,root,min(6,limit),plan.kind==callers,false,parts)
    if adaptive and best.len>1 and plan.concepts.len>0:
      while best.len>1 and (best.len>2 or best[^1].score*4<best[0].score*3): best.setLen(best.len-1)
    return e.inspectRanked(best,terms,root,budget,parts,plan.kind==callers) & report.summary
  for item in best:
    # Avoid unrelated snippets after an unambiguous implementation hit.
    if adaptive and best[0].score>=(if semantic:52 else:29) and item.score*5<best[0].score*3: break
    result.add item.label & "\n"
    if parts!=nil and item.part.stop>0:
      var part=item.part
      part.start=result.len
      part.stop+=part.start
      parts[].add part
    result.add item.body & "\n"
  if best.len==0: result="No matching declarations. Try search_text."
  result.add report.summary
