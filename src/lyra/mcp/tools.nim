## The CLI and MCP transports dispatch the same validated operation.
import std/sequtils
import ../engine/[workspace, state, views]
import ../analysis/[symbols, reader, repository]
import ../app/terminal
import catalog
export catalog

type Outcome* = tuple[text:string, failed:bool]

proc execute*(e: Engine, op: Operation): Outcome =
  let a = op.args
  let root = a{"root_path"}.getStr(".")
  let file = a{"file_path"}.getStr
  let sym = a{"symbol_name"}.getStr
  let query = a{"query"}.getStr
  let limit = a{"max_results"}.getInt(25)
  let nth = a{"occurrence"}.getInt
  var sourceBytes = -1
  var rawSource=""
  case op.action
  of Action.readView:
    result.text = e.readSmart(file, a{"start_line"}.getInt, a{"end_line"}.getInt,
      a{"force_full"}.getBool, query, a{"symbol"}.getStr, nth, ranges=a{"ranges"}.getStr)
  of Action.openDefinition:
    result.text=e.readSmart(file,force=a{"force_full"}.getBool,symbol=sym,occurrence=nth,kind=extraction)
  of Action.outlineFile:
    let path = e.w.resolve(file)
    let text = readText(path, MaxSource)
    result.text = outline(text,e.indexFile(path,text))
    sourceBytes = text.len
    rawSource=text
  of Action.locateName:
    result.text = e.findSymbol(query,root,a{"exact"}.getBool,a{"max_results"}.getInt(15))
  of Action.traceName: result.text = e.search(sym,root,limit)
  of Action.searchText: result.text = e.search(query,root,limit,false,not a{"ignore_case"}.getBool)
  of Action.taskContext:
    result.text=e.taskContext(query,root,a{"max_results"}.getInt(4))
  of Action.symbolContext:
    result.text = e.traceContext(sym,root,limit,a{"include_body"}.getBool,a{"force_full"}.getBool)
  of Action.listPaths:
    result.text = e.directoryTree(root,a{"max_depth"}.getInt(4))
  of Action.projectBrief:
    result.text = e.repoMap(root,a{"max_tokens"}.getInt(e.w.budget),
      a{"focus_files"}.getElems.mapIt(it.getStr), compact=e.w.compact and not a{"force_full"}.getBool)
  of Action.condenseLog:
    let raw = if file.len>0: readText(e.w.resolve(file), 2*1024*1024)
              else: a{"raw_output"}.getStr
    result.text = e.filterOutput(raw,a{"output_type"}.getStr("auto"),focus=a{"focus"}.getBool)
  of Action.runTask:
    let run = e.runSmart(a{"command"}.getStr,a{"cwd"}.getStr("."),a{"timeout"}.getInt(60),
      a{"background"}.getBool)
    result = (run.output,run.code != 0)
  of Action.sessionMetrics: result.text = e.counts.stats
  result.text = capped(result.text)
  if e.w.compact and op.action in CachedTools - {Action.openDefinition}:
    # Recompute first so edits, file removals and changes to ignored paths are visible.
    let args = a.copy()
    if "force_full" in args: args.delete("force_full")
    let repeated=e.views.seenResult($op.action & $args,result.text)
    const cached="[CACHED] unchanged, force_full to restore"
    if repeated and not a{"force_full"}.getBool and result.text.len>cached.len:
      if sourceBytes<0:
        sourceBytes=result.text.len
        rawSource=result.text
      result.text=cached
      inc e.counts.hits
    elif not a{"force_full"}.getBool:
      result.text=compactReply(result.text)
  if sourceBytes>=0: e.measure(sourceBytes,result.text,extraction,rawSource)

proc invoke*(e: Engine, name: string, args: JsonNode): Outcome =
  defer: e.saveStats()
  e.execute(prepare(name,args))
