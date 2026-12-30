## Run at project root. Reports byte counts and wall time, never model billing.
import std/[strutils, times, monotimes]
import lyra/engine/[workspace, state]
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

main()
