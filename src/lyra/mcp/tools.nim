## The CLI and MCP transports dispatch the same validated operation.
import std/[sequtils,strutils]
import ../engine/[workspace, state, views, budget, tokenizer, progress]
import ../analysis/[symbols, reader, repository, intent]
import ../app/terminal
import catalog
export catalog

type Outcome* = tuple[text:string, failed:bool]

proc defaultBudget(action:Action):int =
  case action
  of Action.locateName,Action.listPaths: 260
  of Action.traceName,Action.searchText: 360
  of Action.taskContext,Action.outlineFile: 480
  of Action.symbolContext,Action.openDefinition: 800
  of Action.condenseLog: LogBudget
  else: ReadBudget

proc budgetFor(op:Operation):int =
  if "max_tokens" in op.args: return op.args["max_tokens"].getInt
  if op.args{"remaining"}.getBool: return 800
  if op.action==Action.symbolContext and op.args{"include_body"}.getBool: return 980
  if op.action==Action.taskContext:
    let q=op.args{"query"}.getStr
    let plan=lookupPlan(q)
    if op.args{"inspect"}.getBool or plan.kind!=ranked: return plan.recommended(q,op.args{"inspect"}.getBool)
    let words=op.args{"query"}.getStr.splitWhitespace.len
    if words>=5: return 620
    if words==1 and "max_results" notin op.args: return 360
  defaultBudget(op.action)

proc rowSuffix(hits:seq[Fragment],first,last:int):string =
  # The first number is already part of the generated file label.
  var i=first
  while i<=last:
    var j=i
    while j<last and hits[j+1].first==hits[j].first+1: inc j
    if i>first: result.add "," & $hits[i].first
    if j-i>=3: result.add "-" & $hits[j].first
    else:
      for k in i+1..j: result.add "," & $hits[k].first
    i=j+1

proc groupHits(e:Engine,op:Operation,source:string,hits:seq[Fragment],kept:var seq[Fragment]):string =
  # Preserve all file and line locations. Dense runs get a few example
  # lines followed by the remaining locations, never phantom cache hits.
  var pos,cursor:int
  var folded=false
  let preferCode="max_results" notin op.args and hits.anyIt(not it.secondary)
  while pos<hits.len:
    let current=hits[pos]
    if current.stop>source.len: break
    var last=pos
    if current.excerpt:
      while last+1<hits.len and hits[last+1].excerpt and hits[last+1].path==current.path and
          hits[last+1].stop<=source.len: inc last
    if preferCode and current.excerpt and current.secondary and last>pos:
      # Keep every secondary location, without treating any as seen.
      result.add source[cursor..<current.start].strip(leading=false)
      result.add hits.rowSuffix(pos,last)
      cursor=hits[last].stop
      pos=last+1
      folded=true
      continue
    let through=if last-pos>=5 and "max_results" notin op.args:pos+2 else:last
    # A batch can refer to earlier rows in this session with one list per file.
    # Preserve each location and never count hidden rows as delivered.
    var next=pos
    if op.batched and current.excerpt:
      while next<=through:
        let h=hits[next]
        if not e.views.delivered(h) and not e.views.seenExcerpt(h,source[h.start..<h.stop]): break
        inc next
      if next-pos>=2:
        let prefix=source[cursor..<current.start]
        result.add prefix.strip(leading=false)
        result.add hits.rowSuffix(pos,next-1)
        result.add " [seen]"
        cursor=hits[next-1].stop
      else: next=pos
    for i in next..through:
      var item=hits[i]
      result.add source[cursor..<item.start]
      let body=source[item.start..<item.stop]
      cursor=item.stop
      item.start=result.len
      result.add body
      item.stop=result.len
      kept.add item
    if through<last:
      result.add "\n  more lines: "
      result.add $hits[through+1].first & hits.rowSuffix(through+1,last)
      cursor=hits[last].stop
      folded=true
    pos=last+1
  result.add source[cursor..^1]
  if folded and not op.batched:
    result.add (if op.action==Action.symbolContext:"\n[force_full for details]" else:"\n[remaining=true or force_full]")

proc deliver(e:Engine,op:Operation,source:string,hits:seq[Fragment],limit:int):string =
  # Compare against the answer for this request, not the size of every
  # file scanned. Apply the budget first, so unseen rows never enter history.
  var parts:seq[Fragment]
  let group=limit>0 and not op.args{"remaining"}.getBool and
    hits.len>=2 and ("max_results" notin op.args or op.batched) and
    op.action in {Action.symbolContext,Action.traceName,Action.searchText}
  let preview=if group:e.groupHits(op,source,hits,parts) else:source
  if not group: parts=hits
  let raw=fitText(preview,limit)
  result=raw
  if e.w.compact:
    let args=op.args.copy()
    if "force_full" in args: args.delete("force_full")
    let repeated=e.views.seenResult($op.action & $args,raw)
    const cached="[CACHED]"
    let cut=if raw!=preview: max(0,raw.rfind("\n[Preview.")) else: raw.len
    var saved=false
    if op.action==Action.taskContext and (op.args{"inspect"}.getBool or lookupPlan(op.args{"query"}.getStr).kind==detail):
      e.saveFocus(parts,cut)
    if limit>0 and op.args{"remaining"}.getBool and parts.len>0 and parts[0].stop>cut:
      # A truncated first line cannot move the cursor. Return a usable budget,
      # not the same partial source forever. Never mark that line as delivered.
      let needed=max(limit+1,tokenCount(preview[0..<parts[0].stop]).int+24)
      result=fitText("[Unseen line too long. Retry remaining with max_tokens=" & $needed & "]",limit)
    elif limit>0 and not op.args{"remaining"}.getBool and repeated and raw.len>cached.len and tokenCount(raw)>tokenCount(cached):
      result=cached
      saved=true
    elif limit>0:
      var body=""
      var cursor=0
      for part in parts:
        if part.stop>cut or part.start<cursor: continue
        let content=raw[part.start..<part.stop]
        if content.len<=8: continue
        var replacement=""
        if e.views.delivered(part) or (part.excerpt and e.views.seenExcerpt(part,content)):
          replacement="[CACHED]"
        elif not part.excerpt and part.last>part.first:
          replacement=e.views.missingRows(part.path,part.stamp,part.first,part.last,content.splitLines,part.first)
        if replacement.len==0 or replacement.len>=content.len: continue
        body.add raw[cursor..<part.start]
        body.add replacement
        cursor=part.stop
      if cursor>0:
        body.add raw[cursor..^1]
        if not op.batched and "force_full" notin raw: body.add "\n[force_full to restore]"
        if body.fits(limit) and body.len<raw.len and tokenCount(body)<tokenCount(raw):
          result=body
          saved=true
    if saved: inc e.counts.hits
    for part in parts:
      if part.stop<=cut:
        e.views.remember(part,raw[part.start..<part.stop])
  e.measure(raw.len,result,extraction,raw)

proc execute*(e:Engine,op:Operation):Outcome

proc batch(e:Engine,op:Operation):Outcome =
  let total=op.args{"max_tokens"}.getInt(min(2048,640+op.calls.len*220))
  var available=total
  var cost=0'i64
  var payloadBytes=0
  # Reserve a minimum for each call, then allocate by expected complexity.
  # A short result returns all unused tokens to the following calls.
  let budgets=op.calls.mapIt(min(4096,it.budgetFor))
  var weight=budgets.foldl(a+b)
  for i,item in op.calls:
    var part=item
    part.batched=true
    part.args=item.args.copy()
    let free=max(0,available-44*(op.calls.len-i))
    let requested=budgets[i]
    let share=32+(free*requested div weight)
    weight-=requested
    part.args["max_tokens"]= %min(share,requested)
    let prefix=(if i==0:"" else:"\n") & "[" & $(i+1) & "] "
    var body:string
    let before=e.counts
    try:
      let outcome=e.execute(part)
      body=outcome.text
      if outcome.failed: result.failed=true
    except CatchableError as ex:
      body=fitText("Error: " & ex.msg,share)
      result.failed=true
    if tokenCount(body)>share:
      # Compact output may be disabled. Never cache an unseen tail.
      e.views=ViewStore()
      e.counts=before
      body=fitText(body,share)
    result.text.add prefix & body
    let n=tokenCount(body)
    if e.counts.outputBytes==before.outputBytes and e.counts.tokenSamples==before.tokenSamples:
      e.measure(body.len,body,extraction,body)
    cost+=n
    payloadBytes+=body.len
    available=total-tokenCount(result.text).int
  # Charge framing once. A batch is one transport call, including when a
  # subrequest fails. All individual comparisons were recorded by execute.
  let extra=result.text.len-payloadBytes
  e.counts.outputBytes+=extra
  e.counts.extractOut+=extra
  if not e.controls.privateMode: e.counts.extractTout+=tokenCount(result.text)-cost

proc execute*(e: Engine, op: Operation): Outcome =
  let a = op.args
  let root = a{"root_path"}.getStr(".")
  let file = a{"file_path"}.getStr
  let sym = a{"symbol_name"}.getStr
  let query = a{"query"}.getStr
  let limit = a{"max_results"}.getInt(25)
  let nth = a{"occurrence"}.getInt
  let force=a{"force_full"}.getBool
  if a{"remaining"}.getBool and not e.w.compact: fail("remaining requires compact_output")
  let cap=if force or not e.w.compact:0 else:op.budgetFor
  var parts:seq[Fragment]
  var mapKey=""
  case op.action
  of Action.batchContext: return e.batch(op)
  of Action.readView:
    result.text = e.readSmart(file, a{"start_line"}.getInt, a{"end_line"}.getInt,
      a{"force_full"}.getBool, query, a{"symbol"}.getStr, nth, ranges=a{"ranges"}.getStr,maxTokens=cap)
  of Action.openDefinition:
    result.text=e.readSmart(file,force=a{"force_full"}.getBool,symbol=sym,occurrence=nth,kind=extraction,maxTokens=cap)
  of Action.outlineFile:
    let path = e.w.resolve(file)
    let text = readText(path, MaxSource)
    result.text = outline(text,e.indexFile(path,text))
  of Action.locateName:
    result.text = e.findSymbol(query,root,a{"exact"}.getBool,a{"max_results"}.getInt(15))
  of Action.traceName: result.text = e.search(sym,root,limit,parts=addr parts,remaining=a{"remaining"}.getBool,force=force)
  of Action.searchText: result.text = e.search(query,root,limit,false,not a{"ignore_case"}.getBool,addr parts,a{"remaining"}.getBool,force)
  of Action.taskContext:
    result.text=e.taskContext(query,root,a{"max_results"}.getInt(4),addr parts,a{"semantic"}.getBool(e.controls.semantic),
      cap>0 and "max_results" notin a,a{"inspect"}.getBool,cap)
  of Action.symbolContext:
    result.text = e.traceContext(sym,root,limit,a{"include_body"}.getBool,force,addr parts)
  of Action.listPaths:
    result.text = e.directoryTree(root,a{"max_depth"}.getInt(4),e.w.compact and not force,
      reuse=root=="." and "max_depth" notin a and ("max_tokens" notin a or op.batched))
  of Action.projectBrief:
    if a{"resume"}.getBool:
      result.text=e.resumeProject()
    elif a{"changes_only"}.getBool:
      result.text=e.projectChanges(if force:0 else:a{"max_tokens"}.getInt(e.w.budget))
      e.measure(result.text.len,result.text,extraction,result.text)
      return
    if not a{"resume"}.getBool: result.text = e.repoMap(root,a{"max_tokens"}.getInt(if force:e.w.budget else:min(650,e.w.budget)),
      a{"focus_files"}.getElems.mapIt(it.getStr), compact=e.w.compact and not force, brief=("max_tokens" notin a or op.batched),complete=addr mapKey)
  of Action.condenseLog:
    let raw = if file.len>0: readText(e.w.resolve(file), 2*1024*1024)
              else: a{"raw_output"}.getStr
    result.text = e.filterOutput(raw,a{"output_type"}.getStr("auto"),focus=a{"focus"}.getBool,maxTokens=cap,force=force,
      logKey=(if file.len>0:"file/" & file else:"stdin"))
  of Action.runTask:
    let run = e.runSmart(a{"command"}.getStr,a{"cwd"}.getStr("."),a{"timeout"}.getInt(60),
      a{"background"}.getBool)
    result = (run.output,run.code != 0)
  of Action.sessionMetrics:
    result.text=if a{"tools_only"}.getBool:e.counts.toolStats() else:e.counts.stats
  result.text = capped(result.text)
  if op.action in CachedTools - {Action.openDefinition}:
    let ceiling=if op.action==Action.projectBrief and cap>0: a{"max_tokens"}.getInt(e.w.budget) else: cap
    let completeMap=mapKey.len>0 and root=="." and result.text.fits(ceiling)
    result.text=e.deliver(op,result.text,parts,ceiling)
    if completeMap: e.views.mappedFiles=mapKey

proc invoke*(e: Engine, name: string, args: JsonNode): Outcome =
  defer: e.saveStats()
  e.execute(prepare(name,args))
