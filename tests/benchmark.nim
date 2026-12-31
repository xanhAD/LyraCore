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
proc replay(binary,root:string):int64 =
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
  echo "v",version["serverInfo"]["version"].getStr,"  tools/list: ",tokenCount($rpc("tools/list",%*{}))
  for (name,args,marker) in [("task_context",%*{"query":"readSmart"},"readSmart"),
      ("search_text",%*{"query":"readSmart"},"readSmart"),("project_brief",%*{},"src/lyra"),
      ("symbol_context",%*{"symbol_name":"readSmart"},"readSmart"),("list_paths",%*{},"src")]:
    let reply=rpc("tools/call",%*{"name":name,"arguments":args})
    let body=reply["content"][0]["text"].getStr
    if reply["isError"].getBool or marker notin body: fail("Missing expected result for " & name)
    let n=tokenCount(body)
    result+=n
    echo "  ",name,"  ",n
  server.inputStream.close()
  if server.waitForExit(5000)!=0: fail("Server did not exit cleanly")
  echo "  Total response text: ",result

if paramCount()==3:
  let before=replay(paramStr(1),paramStr(3))
  let after=replay(paramStr(2),paramStr(3))
  echo "Response text reduction: ",(100.0-100.0*after.float/before.float).formatFloat(ffDecimal,1),"%"
elif paramCount()==0: main()
else: quit("Expected old CLI, new CLI and path to the same LyraCore source tree",1)
