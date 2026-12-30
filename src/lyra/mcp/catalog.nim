## Wire descriptors are keyed by the same enum used by the executor.
import std/[sequtils, strutils]
import ../engine/workspace

type
  Action* {.pure.} = enum
    readView = "read_view"
    outlineFile = "outline_file"
    openDefinition = "open_definition"
    locateName = "locate_name"
    traceName = "trace_name"
    runTask = "run_task"
    condenseLog = "condense_log"
    projectBrief = "project_brief"
    listPaths = "list_paths"
    sessionMetrics = "session_metrics"
    searchText = "search_text"
    symbolContext = "symbol_context"
  Operation* = object
    action*: Action
    args*: JsonNode
  Registry = array[Action,JsonNode]

proc str(desc: string, maxLen = 4096): JsonNode =
  %*{"type":"string","minLength":1,"maxLength":maxLen,"description":desc}
proc flag(desc: string): JsonNode =
  %*{"description":desc,"type":"boolean","default":false}
proc num(lo,hi: int,desc: string): JsonNode =
  %*{"type":"integer","minimum":lo,"maximum":hi,"description":desc}

proc descriptors(): Registry =
  let file = str("UTF-8 file path relative to the workspace or inside it")
  let root = str("Subdirectory to scan. Defaults to the workspace root")
  let symbol = str("Declaration name",160)
  let limit = num(1,200,"Maximum number of matches")
  let idx = num(1,5000,"Overload number starting at 1. Omit for all")
  let line = num(1,MaxRead+1,"Inclusive line number, starting at 1")
  template register(tool: Action, desc: string, properties, required: untyped) =
    result[tool] = %*{"name": $tool,"description":desc,
      "inputSchema":{"type":"object","properties":properties,"required":required,
        "additionalProperties":false},
      "annotations":{"readOnlyHint":tool != Action.runTask,
                     "openWorldHint":tool == Action.runTask}}
  register(Action.readView,"Read a file, page, symbol or lockfile entry. Returns changes on repeated reads.",
    {"file_path":file, "force_full":flag("Bypass cache and automatic paging"),
     "query":str("Literal text or dependency",256), "symbol":symbol,
     "occurrence":idx,"start_line":line,"end_line":line}, ["file_path"])
  register(Action.outlineFile,"List declarations and line ranges without function bodies.",
    {"file_path":file}, ["file_path"])
  register(Action.openDefinition,"Read a declaration and its implementation with line numbers.",
    {"file_path":file, "symbol_name":symbol, "occurrence":idx}, ["file_path","symbol_name"])
  register(Action.locateName,"Find declarations by name, with typo suggestions when needed.",
    {"query":symbol,"root_path":root,"exact":flag("Only exact identifiers"),"max_results":limit},["query"])
  register(Action.traceName,"Find identifier occurrences including declarations. Ignores comments and literals.",
    {"symbol_name":symbol,"root_path":root,"max_results":limit},["symbol_name"])
  register(Action.runTask,"Execute a trusted shell command. Requires explicit --allow-run at startup.",
    {"command":str("Shell command",32768),"cwd":root,"timeout":num(1,600,"Seconds, default 60"),
    "background":flag("Detach and discard output")},["command"])
  register(Action.condenseLog,"Remove ANSI sequences, repetitive lines and build noise. Preserve failures.",
    {"raw_output":{"type":"string","maxLength":2097152},
     "output_type":{"type":"string","enum":["auto","generic","pytest","cargo","npm","git","nim"]}},
    ["raw_output"])
  register(Action.projectBrief,"Rank files by identifier references under a token estimate.",
    {"root_path":root,"max_tokens":num(32,50000,"Budget using an estimate of 4 bytes per token"),
    "focus_files":{"description":"Paths to put first, followed by adjacent modules",
      "maxItems":100,"type":"array","items":file}},[])
  register(Action.listPaths,"List non-binary project files, respecting ignore rules.",
    {"root_path":root,"max_depth":num(0,32,"Subdirectory depth, default 4")},[])
  register(Action.sessionMetrics,"Session cache, index and byte counters.",{},[])
  register(Action.searchText,"Search for literal text, including comments, docs and configuration.",
    {"query":str("Text to find",512),"root_path":root,"max_results":limit,
    "ignore_case":flag("Ignore ASCII case")},["query"])
  register(Action.symbolContext,"Get definitions and candidate references in one request.",
    {"symbol_name":symbol,"root_path":root,"max_results":limit},["symbol_name"])

let registry = descriptors()

proc publicCatalog*(shell: bool): JsonNode =
  result = newJArray()
  for action, spec in registry:
    if shell or action != Action.runTask: result.add spec

proc prepare*(name: string, args: JsonNode): Operation =
  let action = parseEnum[Action](name)
  if $action != name: fail("Unknown action")
  let schema = registry[action]["inputSchema"]
  if args == nil or args.kind != JObject: fail("Expected an arguments object")
  for key in schema["required"]:
    if key.getStr notin args or args[key.getStr].kind == JNull: fail("Missing " & key.getStr)
  for key,v in args:
    let spec = schema{"properties",key}
    if spec == nil: fail("Unexpected argument: " & key)
    if v.kind == JNull: fail("Invalid null: " & key)
    let valid = case spec["type"].getStr
      of "string": v.kind == JString and v.getStr.len in spec{"minLength"}.getInt(0)..spec{"maxLength"}.getInt(4096) and
        ("enum" notin spec or spec["enum"].getElems.anyIt(it == v))
      of "integer": v.kind == JInt and v.getBiggestInt >= spec["minimum"].getInt and v.getBiggestInt <= spec["maximum"].getInt
      of "boolean": v.kind == JBool
      of "array": v.kind == JArray and v.len <= spec["maxItems"].getInt and
        v.getElems.allIt(it.kind == JString and it.getStr.len in 1..4096)
      else: false
    if not valid: fail("Invalid " & key)

  result = Operation(action:action,args:args)

proc validate*(name: string, args: JsonNode) = discard prepare(name,args)
