## The CLI and MCP transports dispatch the same validated operation.
import std/[sequtils,strutils]
import ../engine/[workspace, state, views, budget, tokenizer]
import ../analysis/[symbols, reader, repository]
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

proc groupHits(source:string,hits:seq[Fragment],kept:var seq[Fragment]):string =
  # Preserve all file and line locations. Dense runs get a few example
  # lines followed by the remaining locations, never phantom cache hits.
  var pos,cursor:int
  var folded=false
  while pos<hits.len:
    let current=hits[pos]
    if current.stop>source.len: break
    var last=pos
    if current.excerpt:
      while last+1<hits.len and hits[last+1].excerpt and hits[last+1].path==current.path and
          hits[last+1].stop<=source.len: inc last
    let through=if last-pos>=5:pos+2 else:last
    for i in pos..through:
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
      for i in through+1..last:
        if i>through+1: result.add ','
        result.add $hits[i].first
      cursor=hits[last].stop
      folded=true
    pos=last+1
  result.add source[cursor..^1]
  if folded: result.add "\n[force_full for all matches]"

proc deliver(e:Engine,op:Operation,source:string,hits:seq[Fragment],limit:int):string =
  # Compare against the answer for this request, not the size of every
  # file scanned. Apply the budget first, so unseen rows never enter history.
  var parts:seq[Fragment]
  let group=limit>0 and hits.len>=6 and "max_results" notin op.args and
    op.action in {Action.symbolContext,Action.traceName,Action.searchText}
  let preview=if group:groupHits(source,hits,parts) else:source
  if not group: parts=hits
  let raw=fitText(preview,limit)
  result=raw
  if e.w.compact:
    let args=op.args.copy()
    if "force_full" in args: args.delete("force_full")
    let repeated=e.views.seenResult($op.action & $args,raw)
    const cached="[CACHED] unchanged, force_full to restore"
    let cut=if raw!=preview: max(0,raw.rfind("\n[Preview.")) else: raw.len
    var saved=false
    if limit>0 and repeated and raw.len>cached.len and tokenCount(raw)>tokenCount(cached):
      result=cached
      saved=true
    elif limit>0:
      var body=""
      var cursor=0
      for part in parts:
        if part.stop>cut or part.start<cursor: continue
        let content=raw[part.start..<part.stop]
        if not e.views.delivered(part) and not (part.excerpt and e.views.seenExcerpt(part,content)): continue
        if content.len<=8: continue
        body.add raw[cursor..<part.start]
        body.add "[CACHED]"
        cursor=part.stop
      if cursor>0:
        body.add raw[cursor..^1]
        body.add "\n[force_full to restore]"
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
  let total=op.args{"max_tokens"}.getInt(1280)
  var available=total
  var cost=0'i64
  var payloadBytes=0
  for i,item in op.calls:
    var part=item
    part.args=item.args.copy()
    let share=max(32,available div (op.calls.len-i)-12)
    let requested=part.args{"max_tokens"}.getInt(defaultBudget(part.action))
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
  let cap=if force or not e.w.compact:0 else:a{"max_tokens"}.getInt(defaultBudget(op.action))
  var parts:seq[Fragment]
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
  of Action.traceName: result.text = e.search(sym,root,limit,parts=addr parts)
  of Action.searchText: result.text = e.search(query,root,limit,false,not a{"ignore_case"}.getBool,addr parts)
  of Action.taskContext:
    result.text=e.taskContext(query,root,a{"max_results"}.getInt(4),addr parts,a{"semantic"}.getBool(e.controls.semantic))
  of Action.symbolContext:
    result.text = e.traceContext(sym,root,limit,a{"include_body"}.getBool,force,addr parts)
  of Action.listPaths:
    result.text = e.directoryTree(root,a{"max_depth"}.getInt(4),e.w.compact and not force)
  of Action.projectBrief:
    if a{"changes_only"}.getBool:
      result.text=e.projectChanges(if force:0 else:a{"max_tokens"}.getInt(e.w.budget))
      e.measure(result.text.len,result.text,extraction,result.text)
      return
    result.text = e.repoMap(root,a{"max_tokens"}.getInt(if force:e.w.budget else:min(650,e.w.budget)),
      a{"focus_files"}.getElems.mapIt(it.getStr), compact=e.w.compact and not force, brief=("max_tokens" notin a))
  of Action.condenseLog:
    let raw = if file.len>0: readText(e.w.resolve(file), 2*1024*1024)
              else: a{"raw_output"}.getStr
    result.text = e.filterOutput(raw,a{"output_type"}.getStr("auto"),focus=a{"focus"}.getBool,maxTokens=cap,force=force)
  of Action.runTask:
    let run = e.runSmart(a{"command"}.getStr,a{"cwd"}.getStr("."),a{"timeout"}.getInt(60),
      a{"background"}.getBool)
    result = (run.output,run.code != 0)
  of Action.sessionMetrics:
    result.text=if a{"tools_only"}.getBool:e.counts.toolStats() else:e.counts.stats
  result.text = capped(result.text)
  if op.action in CachedTools - {Action.openDefinition}:
    let ceiling=if op.action==Action.projectBrief and cap>0: a{"max_tokens"}.getInt(e.w.budget) else: cap
    result.text=e.deliver(op,result.text,parts,ceiling)

proc invoke*(e: Engine, name: string, args: JsonNode): Outcome =
  defer: e.saveStats()
  e.execute(prepare(name,args))
