## Run at project root. Reports byte counts and wall time, never model billing.
import std/[strutils, times, monotimes, os, osproc, streams, tempfiles]
import lyra/engine/[workspace, state, tokenizer]
import lyra/analysis/[reader, symbols, repository]
import lyra/app/terminal

proc report(label: string, original, returned: int) =
  let pct = 100 - returned.float*100/max(original,1).float
  echo label.alignLeft(26), align($original,8), align($returned,9), align(pct.formatFloat(ffDecimal,1),10), "%"

proc main() =
  let e = newEngine(newWorkspace())
  let file = "src/lyra/analysis/reader.nim"
  let text = readText(file)
  echo "Operation                   input B  reply B  reduction"
  let first = e.readSmart(file)
  report("First page",text.len,first.len)
  let cached = e.readSmart(file)
  doAssert cached.startsWith("[CACHED]")
  report("Repeat same page",text.len,cached.len)
  report("Outline",text.len,outline(text,".nim").len)
  let sym = symbolText(text,".nim","diff")
  doAssert "proc diff*" in sym
  report("Single Nim declaration",text.len,sym.len)
  let log = ("CC: file.nim\n[OK] test passed\n").repeat(200) & "Error: failure sample\n  source.nim(3, 7)"
  let filtered = e.filterOutput(log)
  doAssert "failure sample" in filtered
  report("Synthetic build log",log.len,filtered.len)
  for state in ["cold","warm"]:
    let start = getMonoTime()
    let res = e.findSymbol("readSmart",exact=true)
    doAssert file in res
    echo "Index ",state,": ",(getMonoTime()-start).inMicroseconds," us"
  echo "Parsed: ",e.counts.analyzed,"   Reused: ",e.counts.indexHits

# Optional: benchmark.exe <old-CLI> <new-CLI> <same LyraCore checkout>
# Replay identical requests over stdio and isolate all counters from the user.
proc replay(binary,root:string,scenario="suite"):int64 =
  let tmp=createTempDir("lyra-compare-","")
  defer: removeDir(tmp)
  for key in ["LOCALAPPDATA","XDG_CACHE_HOME","APPDATA"]: putEnv(key,tmp)
  let server=startProcess(absolutePath(binary),args=["mcp","--root",absolutePath(root)],options={poDaemon})
  defer: server.close()
  proc rpc(action:string,params:JsonNode):JsonNode =
    server.inputStream.writeLine($(%*{"jsonrpc":"2.0","id":1,"method":action,"params":params}))
    server.inputStream.flush()
    let reply=parseJson(server.outputStream.readLine())
    if "error" in reply: fail($reply["error"])
    reply["result"]
  let version=rpc("initialize",%*{"protocolVersion":"2025-11-25","clientInfo":{"name":"benchmark","version":"1"}})
  let catalog=rpc("tools/list",%*{})
  let task= %*{"query":"readSmart"}
  let symbol= %*{"symbol_name":"readSmart","include_body":true}
  var requests:seq[(string,JsonNode,string)]
  case scenario
  of "batch":
    if "batch_context" in $catalog:
      requests= @[("batch_context",%*{"calls":[{"name":"task_context","arguments":task},
          {"name":"search_text","arguments":task},{"name":"symbol_context","arguments":symbol}]},"[3]")]
  of "overlap":
    let path="src/lyra/mcp/tools.nim"
    let source=readFile(root / path).replace("\r\n","\n")
    let first=source.find("proc batch(")
    let stop=source.find("\nproc ",max(0,first))
    if first>=0 and stop>first:
      let start=1+source[0..<first].count('\n')
      let lines=source[first..<stop].strip.splitLines
      let cut=start+lines.len div 2
      requests= @[("read_view",%*{"file_path":path,"ranges": $start & "-" & $cut},"proc batch("),
        ("open_definition",%*{"file_path":path,"symbol_name":"batch"},lines[^1].strip)]
  of "location":
    if "proc batch(" in readFile(root / "src" / "lyra" / "mcp" / "tools.nim") and "\"inspect\"" in $catalog:
      requests= @[("task_context",%*{"query":"hàm batch ở đâu","inspect":true},"proc batch(")]
  of "inspect":
    let source=readFile(root / "src" / "lyra" / "mcp" / "tools.nim")
    if "proc budgetFor(" in source and "proc batch(" in source:
      let q= %*{"query":"budgetFor batch"}
      if "\"inspect\"" in $catalog:
        q["inspect"]= %true
        requests= @[("task_context",q,"Uses of ")]
      else:
        requests= @[("task_context",q,"tools.nim"),
          ("symbol_context",%*{"symbol_name":"batch","include_body":true},"tools.nim"),
          ("symbol_context",%*{"symbol_name":"budgetFor","include_body":true},"tools.nim")]
  of "separate":
    requests= @[("task_context",task,"readSmart"),("search_text",task,"readSmart"),
      ("symbol_context",symbol,"reader.nim:")]
  of "recover":
    let expand=if "remaining" in $catalog: %*{"query":"readSmart","remaining":true}
               else: %*{"query":"readSmart","force_full":true}
    requests= @[("search_text",task,"readSmart"),("search_text",expand,"readSmart")]
  else:
    echo "v",version["serverInfo"]["version"].getStr,"  tools/list: ",tokenCount($catalog)
    requests= @[("task_context",task,"readSmart"),("search_text",task,"readSmart"),
      ("project_brief",%*{},"src/lyra"),("symbol_context",%*{"symbol_name":"readSmart"},"readSmart"),
      ("list_paths",%*{},"src")]
  var seen=""
  for (name,args,marker) in requests:
    let reply=rpc("tools/call",%*{"name":name,"arguments":args})
    let body=reply["content"][0]["text"].getStr
    let cachedPaths=name=="list_paths" and "source paths in project_brief" in body and "README.md" in body
    let cachedDefinition=name=="symbol_context" and "proc readSmart" in seen and
      "reader.nim:" in body and "[CACHED]" in body and "Usage candidates" in body and "tools.nim:" in body
    if reply["isError"].getBool or (marker notin body and not cachedPaths and not cachedDefinition):
      fail("Missing expected result for " & name)
    seen.add body & "\n"
    let n=tokenCount(body)
    result+=n
    if scenario=="suite": echo "  ",name,"  ",n
  if scenario=="overlap" and requests.len>0:
    let source=readFile(root / "src" / "lyra" / "mcp" / "tools.nim").replace("\r\n","\n")
    let first=source.find("proc batch(")
    let stop=source.find("\nproc ",first)
    var offset=0
    for line in source[first..<stop].strip.splitLines:
      if line.strip.len==0: continue
      let pos=seen.find(line.strip,offset)
      if pos<0: fail("Missing batch line across replies")
      offset=pos+line.strip.len
  if scenario=="inspect" and requests.len>0:
    let source=readFile(root / "src" / "lyra" / "mcp" / "tools.nim").replace("\r\n","\n")
    for name in ["batch","budgetFor"]:
      let first=source.find("proc " & name & "(")
      let last=source.find("\nproc ",first)
      if last<0 or source[first..<last].strip notin seen: fail("Incomplete body for " & name)
  server.inputStream.close()
  if server.waitForExit(5000)!=0: fail("Server did not exit cleanly")
  if scenario=="suite": echo "  Total response text: ",result

if paramCount()==3:
  let before=replay(paramStr(1),paramStr(3))
  let after=replay(paramStr(2),paramStr(3))
  echo "Response text reduction: ",(100.0-100.0*after.float/before.float).formatFloat(ffDecimal,1),"%"
  for scenario in ["separate","batch","recover","inspect","location","overlap"]:
    let x=replay(paramStr(1),paramStr(3),scenario)
    let y=replay(paramStr(2),paramStr(3),scenario)
    if x>0 and y>0: echo scenario,": ",x," -> ",y
elif paramCount()==0: main()
else: quit("Expected old CLI, new CLI and path to the same LyraCore source tree",1)
