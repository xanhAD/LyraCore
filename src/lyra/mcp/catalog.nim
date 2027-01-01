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
    taskContext = "task_context"
    batchContext = "batch_context"
  Operation* = object
    action*: Action
    args*: JsonNode
    calls*:seq[Operation]
    batched*:bool
  Registry = array[Action,JsonNode]

const CachedTools* = {Action.outlineFile, Action.openDefinition, Action.locateName,
  Action.traceName, Action.projectBrief, Action.listPaths, Action.searchText, Action.symbolContext, Action.taskContext}

proc str(desc: string, maxLen = 4096): JsonNode =
  result = %*{"type":"string","minLength":1,"maxLength":maxLen}
  if desc.len>0: result["description"] = %desc
proc flag(desc: string): JsonNode =
  %*{"description":desc,"type":"boolean"}
proc num(lo,hi: int,desc: string): JsonNode =
  result = %*{"type":"integer","minimum":lo,"maximum":hi}
  if desc.len>0: result["description"] = %desc

proc descriptors(): Registry =
  let file = str("")
  let root = str("")
  let symbol = str("",160)
  let limit = num(1,200,"")
  let idx = num(1,5000,"1-based overload")
  let line = num(1,MaxRead+1,"")
  template register(tool: Action, desc: string, properties, required: untyped) =
    result[tool] = %*{"name": $tool,"description":desc,
      "inputSchema":{"type":"object","properties":properties,"required":required,
        "additionalProperties":false},
      "annotations":{"readOnlyHint":tool != Action.runTask,
                     "openWorldHint":tool == Action.runTask}}
    if tool in CachedTools + {Action.readView,Action.condenseLog} - {Action.projectBrief}:
      result[tool]["inputSchema"]["properties"]["max_tokens"]=num(32,50000,"")
    if tool in {Action.searchText,Action.traceName}:
      result[tool]["inputSchema"]["properties"]["remaining"]=flag("Unseen hits only")
    if tool in CachedTools:
      result[tool]["inputSchema"]["properties"]["force_full"] = %*{"type":"boolean"}
  register(Action.readView,"Read code by symbol, query or line.",
    {"file_path":file, "force_full":flag("Bypass cache and paging"),
     "query":str("Literal text or dependency",256), "symbol":symbol,
     "ranges":str("1-based, e.g. 3-8,20",160), "occurrence":idx,"start_line":line,"end_line":line}, ["file_path"])
  register(Action.outlineFile,"Signatures and line ranges.",
    {"file_path":file}, ["file_path"])
  register(Action.openDefinition,"Read one implementation.",
    {"file_path":file, "symbol_name":symbol, "occurrence":idx}, ["file_path","symbol_name"])
  register(Action.locateName,"Find definitions by name.",
    {"query":symbol,"root_path":root,"exact":flag("Only exact identifiers"),"max_results":limit},["query"])
  register(Action.traceName,"Code references including declarations.",
    {"symbol_name":symbol,"root_path":root,"max_results":limit},["symbol_name"])
  register(Action.runTask,"Execute a trusted shell command. Requires explicit --allow-run at startup.",
    {"command":str("Shell command",32768),"cwd":root,"timeout":num(1,600,"Seconds, default 60"),
    "background":flag("Detach and discard output")},["command"])
  register(Action.condenseLog,"Filter logs. Prefer file_path.",
    {"file_path":file, "force_full":{"type":"boolean"}, "focus":flag("Keep diagnostics with context"), "raw_output":{"type":"string","maxLength":2097152},
     "output_type":{"type":"string","enum":["auto","generic","pytest","cargo","npm","git","nim"]}},
    [])
  register(Action.projectBrief,"Project map or changes since last checkpoint.",
    {"root_path":root,"resume":{"type":"boolean"},"changes_only":{"type":"boolean"},"max_tokens":num(32,50000,"o200k_base text tokens"),
    "focus_files":{"description":"Prioritize these paths",
      "maxItems":100,"type":"array","items":file}},[])
  register(Action.listPaths,"Project file tree.",
    {"root_path":root,"max_depth":num(0,32,"Subdirectory depth, default 4")},[])
  register(Action.sessionMetrics,"Session counters by tool.",{"tools_only":{"type":"boolean"}},[])
  register(Action.searchText,"Literal search including comments.",
    {"query":str("Text to find",512),"root_path":root,"max_results":limit,
    "ignore_case":flag("Ignore ASCII case")},["query"])
  register(Action.taskContext,"Where, callers or file:line. inspect adds bodies.",
    {"inspect":{"type":"boolean"},"semantic":{"type":"boolean"},"query":str("",512),"root_path":root,"max_results":num(1,8,"")},["query"])
  register(Action.symbolContext,"Definitions and uses. Body if unique.",
    {"symbol_name":symbol,"root_path":root,"max_results":limit,"include_body":{"type":"boolean"}},["symbol_name"])

  register(Action.batchContext,"Ordered lookups, shared budget.",
    {"calls":{"type":"array","minItems":2,"maxItems":6,"items":{"type":"object",
      "properties":{"name":{"type":"string"},"arguments":{"type":"object"}},
      "required":["name","arguments"],"additionalProperties":false}},
      "max_tokens":num(384,4096,"")},["calls"])

let registry = descriptors()

proc wireCatalog(shell:bool):JsonNode =
  # Keep exhaustive validation in prepare. Advertise the type and the limits
  # the caller needs for planning, without duplicating internal size guards.
  result=newJArray()
  for action,desc in registry:
    if not shell and action==Action.runTask: continue
    let spec=desc.copy()
    let schema=spec["inputSchema"]
    if schema["required"].len==0: schema.delete("required")
    if action!=Action.runTask: spec.delete("annotations")
    for key,field in schema["properties"]:
      if key=="calls": continue
      if key notin ["ranges","force_full","focus","timeout","remaining"] and "description" in field:
        field.delete("description")
      if field{"type"}.getStr=="string":
        for k in ["minLength","maxLength"]:
          if k in field: field.delete(k)
      if key in ["start_line","end_line","occurrence"]:
        field.delete("maximum")
        field.delete("minimum")
      # One common ceiling in initialize. Keep the tighter batch limit inline.
      if key=="max_tokens" and field{"maximum"}.getInt==50000: field.delete("maximum")
      if key=="focus_files": field["items"]= %*{"type":"string"}
    result.add spec

let catalogs=[wireCatalog(false),wireCatalog(true)]

proc publicCatalog*(shell: bool): JsonNode =
  catalogs[ord(shell)].copy()

proc prepare*(name: string, args: JsonNode): Operation =
  let action = parseEnum[Action](name)
  if $action != name: fail("Unknown action")
  let schema = registry[action]["inputSchema"]
  if args == nil or args.kind != JObject: fail("Expected an arguments object")
  if action == Action.condenseLog and ("file_path" in args)==("raw_output" in args):
    fail("Choose file_path or raw_output")
  for key in schema["required"]:
    if key.getStr notin args or args[key.getStr].kind == JNull: fail("Missing " & key.getStr)
  var calls:seq[Operation]
  for key,v in args:
    let spec = schema{"properties",key}
    if spec == nil: fail("Unexpected argument: " & key)
    if v.kind == JNull: fail("Invalid null: " & key)
    if action==Action.batchContext and key=="calls":
      if v.kind!=JArray or v.len notin 2..6: fail("Expected 2–6 code lookups")
      for item in v:
        if item.kind!=JObject or item.len!=2: fail("Expected name and arguments")
        let target=item{"name"}.getStr
        let child=item{"arguments"}
        if target notin ["read_view","open_definition","locate_name","trace_name","project_brief",
            "list_paths","search_text","symbol_context","task_context","outline_file"]:
          fail("Expected a code lookup")
        if child==nil or child.kind!=JObject or child{"force_full"}.getBool or child{"changes_only"}.getBool:
          fail("Run full reads and checkpoint updates separately")
        calls.add prepare(target,child)
      continue
    let valid = case spec["type"].getStr
      of "string": v.kind == JString and v.getStr.len in spec{"minLength"}.getInt(0)..spec{"maxLength"}.getInt(4096) and
        ("enum" notin spec or spec["enum"].getElems.anyIt(it == v))
      of "integer": v.kind == JInt and v.getBiggestInt >= spec["minimum"].getInt and v.getBiggestInt <= spec["maximum"].getInt
      of "boolean": v.kind == JBool
      of "array": v.kind == JArray and v.len <= spec["maxItems"].getInt and
        v.getElems.allIt(it.kind == JString and it.getStr.len in 1..4096)
      else: false
    if not valid: fail("Invalid " & key)

  if args{"remaining"}.getBool and args{"force_full"}.getBool:
    fail("Choose remaining or force_full")
  if action==Action.projectBrief and args{"resume"}.getBool and
      (args{"changes_only"}.getBool or "root_path" in args or "focus_files" in args):
    fail("Resume applies to the whole project")
  if action==Action.projectBrief and args{"changes_only"}.getBool and
      (args{"root_path"}.getStr(".")!="." or "focus_files" in args):
    fail("Changes apply to the whole project")
  result = Operation(action:action,args:args,calls:calls)

proc validate*(name: string, args: JsonNode) = discard prepare(name,args)
