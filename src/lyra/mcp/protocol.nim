import std/unicode
import ../engine/[workspace, state, sessions, tokenizer]
import tools

const
  Protocols* = ["2025-11-25","2025-06-18","2025-03-26","2024-11-05"]
  Guide* = """Use LyraCore MCP first for code. Use task_context for locations, callers or file:line. Set inspect=true for implementations. Batch related lookups with batch_context. Combine definitions and uses with symbol_context(include_body=true) and scattered lines with read_view(ranges). Use remaining=true on search_text and trace_name for unseen hits. Reuse context. For authorized builds and tests, prefer lyracore check for a sequence of explicit commands or lyracore run for one command. Use condense_log(file_path, focus=true) for existing logs."""
  Resources = [("stats","Project counters","text/plain"),
               ("guide","Navigation guide","text/markdown"),
               ("config","Workspace settings","application/json")]
  PromptName = "plan_change"
  MaxFrame = 4 * 1024 * 1024

proc rpcError(id: JsonNode, code: int, message: string): JsonNode =
  %*{"jsonrpc":"2.0","id":id,"error":{"code":code,"message":capped(message,1024)}}

proc dispatch*(e: Engine, req: JsonNode): JsonNode =
  if req.kind != JObject or req{"jsonrpc"}.getStr != "2.0" or req{"method"}.getStr.len == 0:
    return rpcError(newJNull(), -32600, "Invalid request")
  let id = req{"id"}
  if id == nil: return nil
  if id.kind notin {JInt,JString}: return rpcError(newJNull(),-32600,"Invalid id")
  let action = req["method"].getStr
  let p = if "params" in req: req["params"] else: newJObject()
  if p.kind != JObject: return rpcError(id,-32602,"Expected object params")
  var answer = newJObject()
  case action
  of "initialize":
    if e.slot<0:
      e.slot=clientSlot(p{"clientInfo","name"}.getStr)
      if e.serving: announceServer(e.liveHandle,e.versionHandle,e.project,e.slot,Version)
    let client = p{"protocolVersion"}.getStr
    let agreed = if client in Protocols: client else: Protocols[0]
    answer = %*{"protocolVersion":agreed, "serverInfo":{"name":"lyracore","version":Version},
      "capabilities":{"tools":{"listChanged":false},"resources":{"subscribe":false},"prompts":{}},
      # Some hosts append these instructions to every tool description.
      "instructions":"Use task_context for locations, callers or file:line. Set inspect=true for bodies. Batch related lookups. max_tokens ≤ 50000 unless specified."}
  of "ping": discard
  of "tools/list": answer["tools"] = publicCatalog(e.w.allowRun)
  of "tools/call":
    let name = p{"name"}.getStr
    let args = if "arguments" in p: p["arguments"] else: newJObject()
    var op: Operation
    try: op = prepare(name,args)
    except ValueError as ex: return rpcError(id,-32602,ex.msg)
    if not e.syncControls():
      let content = %*[{"type":"text","text":"LyraCore is paused for this project. Resume in LyraCore Desktop."}]
      return %*{"jsonrpc":"2.0","id":id,"result":{"content":content,"isError":true}}
    e.startBucket()
    var reply: tuple[text:string, failed:bool]
    try: reply = e.execute(op)
    except CatchableError as ex: reply = (capped(ex.msg,2048),true)
    e.noteMcpCall($op.action,reply.failed,reply.text.len,if e.controls.privateMode: 0'i64 else: tokenCount(reply.text))
    answer = %*{"content":[{"type":"text","text":reply.text}],"isError":reply.failed}
  of "resources/templates/list": answer["resourceTemplates"] = newJArray()
  of "resources/list":
    var items = newJArray()
    for (key,title,mime) in Resources:
      items.add %*{"uri":"lyracore://" & key,"name":title,"mimeType":mime}
    answer["resources"] = items
  of "resources/read":
    let uri = p{"uri"}.getStr
    for (key,_,mime) in Resources:
      if uri == "lyracore://" & key:
        let body = case key
          of "config": $e.w.config
          of "stats": e.totals().stats
          else: Guide
        answer = %*{"contents":[{"uri":uri,"mimeType":mime,"text":body}]}
    if "contents" notin answer: return rpcError(id,-32002,"Resource not found")
  of "prompts/list":
    answer = %*{"prompts":[{"name":PromptName,"description":"Plan a focused code change",
      "arguments":[{"name":"task_description","required":true}]}]}
  of "prompts/get":
    let description = p{"arguments","task_description"}.getStr
    if p{"name"}.getStr != PromptName or description.len == 0:
      return rpcError(id,-32602,"Expected plan_change and task_description")
    let request = %*{"type":"text","text":description & "\n\n" & Guide}
    answer = %*{"description":"Inspect related code before proposing a change",
      "messages":[{"role":"user","content":request}]}
  else: return rpcError(id,-32601,"Unrecognized method")
  %*{"jsonrpc":"2.0","id":id,"result":answer}

proc handle*(e: Engine, line: string): string =
  if line.len > MaxFrame: return $rpcError(newJNull(),-32600,"Request too large")
  if validateUtf8(line) != -1: return $rpcError(newJNull(),-32700,"Invalid UTF-8")
  try:
    let answer = e.dispatch(parseJson(line))
    if not answer.isNil: result = $answer
  except JsonParsingError:
    result = $rpcError(newJNull(),-32700,"Parse error")
  except CatchableError as ex:
    result = $rpcError(newJNull(),-32603,ex.msg)

proc serve*(e: Engine) =
  e.serving=true
  defer:
    disconnect(e.versionHandle)
    disconnect(e.liveHandle)
    e.serving=false
  ## Read one bounded JSON object per line. stdout is reserved for MCP.
  var line = newStringOfCap(4096)
  while true:
    var ch: char
    try: ch = stdin.readChar()
    except EOFError:
      if line.len == 0: break
      ch = '\n'
    if ch == '\n':
      if line.len > 0:
        let answer = e.handle(line)
        if answer.len > 0:
          stdout.writeLine(answer)
          stdout.flushFile()
      line.setLen(0)
    elif line.len <= MaxFrame: line.add ch
