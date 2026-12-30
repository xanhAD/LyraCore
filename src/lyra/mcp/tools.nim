## The CLI and MCP transports dispatch the same validated operation.
import std/[os, strutils, sequtils]
import ../engine/[workspace, state]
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
  case op.action
  of Action.readView:
    result.text = e.readSmart(file, a{"start_line"}.getInt, a{"end_line"}.getInt,
      a{"force_full"}.getBool, query, a{"symbol"}.getStr, nth)
  of Action.outlineFile, Action.openDefinition:
    let path = e.w.resolve(file)
    let text = readText(path, MaxSource)
    let ext = path.splitFile.ext.toLowerAscii
    result.text = if op.action == Action.openDefinition: symbolText(text,ext,sym,nth)
                  else: outline(text,ext)
    e.measure(text.len, capped(result.text), extraction)
  of Action.locateName:
    result.text = e.findSymbol(query,root,a{"exact"}.getBool,a{"max_results"}.getInt(15))
  of Action.traceName: result.text = e.search(sym,root,limit)
  of Action.searchText: result.text = e.search(query,root,limit,false,not a{"ignore_case"}.getBool)
  of Action.symbolContext:
    result.text = e.traceContext(sym,root,limit)
  of Action.listPaths:
    result.text = e.directoryTree(root,a{"max_depth"}.getInt(4))
  of Action.projectBrief:
    result.text = e.repoMap(root,a{"max_tokens"}.getInt(e.w.budget),
      a{"focus_files"}.getElems.mapIt(it.getStr))
  of Action.condenseLog:
    result.text = e.filterOutput(a{"raw_output"}.getStr,a{"output_type"}.getStr("auto"))
  of Action.runTask:
    let run = e.runSmart(a{"command"}.getStr,a{"cwd"}.getStr("."),a{"timeout"}.getInt(60),
      a{"background"}.getBool)
    result = (run.output,run.code != 0)
  of Action.sessionMetrics: result.text = e.counts.stats
  result.text = capped(result.text)

proc invoke*(e: Engine, name: string, args: JsonNode): Outcome =
  defer: e.saveStats()
  e.execute(prepare(name,args))
