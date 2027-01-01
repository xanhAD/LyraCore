import std/[os, strutils, unittest, osproc, streams, tempfiles, sequtils, httpclient, times]
import std/net
import lyra/engine/[workspace, state, views, sessions, tokenizer]
import lyra/analysis/[symbols, reader, repository]
import lyra/app/[terminal, integration, dashboard, clients, hooks, usage]
import lyra/mcp/[tools, protocol]
from std/unicode import validateUtf8
when defined(windows):
  from std/winlean import removeDirectoryW
  from lyra/desktop/model import decodePrefs, number, App, prepareLog, jump, View
  import lyra/app/[language,updates]

let temp = createTempDir("lyra-tests-", "")
let root = temp / "project with spaces"
let cache = temp / "cache"
createDir(root / "src")
let source = """type
  Greeter* = object
    name: string

proc helloWorld*(g: Greeter,
                 count: int = 1): string =
  let prefix = "helloWorld(fake)"
  # helloWorld is not code here
  result = g.name

proc helloWorld*(n: int): int = n + 1

proc callIt() =
  discard hello_world(4)
"""
writeFile(root / "src" / "hello.nim", source)
writeFile(root / "lib.py", "class A:\n    def greet(self):\n        return 42\n\ndef run():\n    return A().greet()\n")
writeFile(root / "book.txt", toSeq(1..100).mapIt("Line " & $it).join("\n"))
writeFile(root / ".env.production","blocked")
writeFile(root / "README.md","Tài liệu về HELLOWORLD")
writeFile(root / ".gitignore","junk/\n*.tmp\n")
writeFile(root / ".lyraignore", "hidden.*\n")
writeFile(root / "hidden.nim","proc nope() = discard")
writeFile(root / "key.pem","protected")
writeFile(root / "bad.txt","not\0text")
writeFile(root / "package-lock.json","""{"packages":{"node_modules/demo":{"version":"1.2.3"}}}""")
writeFile(temp / "outside.txt", "outside")
createDir(root / "junk")
writeFile(root / "junk" / "junk.nim","discard")
createDir(root / "node_modules")
writeFile(root / "node_modules" / "junk.nim","discard")

proc engine(run = false, persist = false): Engine =
  newEngine(newWorkspace(root,run,persist,cache))

suite "Workspace and limits":
  test "paths, traversal and siblings":
    let w = engine().w
    check w.resolve("src/../lib.py") == root / "lib.py"
    expect ValueError: discard w.resolve("../outside.txt")
    expect ValueError: discard w.resolve(temp / "outside.txt")
    expect ValueError: discard w.resolve("../project with spaces2",true)
    expect ValueError: discard w.resolve("junk/junk.nim")
  test "protected files stay blocked including force_full":
    let e = engine()
    for p in [".env.production","key.pem","bad.txt","hidden.nim","not-found"]:
      expect ValueError: discard e.readSmart(p,force=true)
  test "symlink exclusion where supported":
    let link = root / "link.txt"
    try: createSymlink(temp / "outside.txt", link)
    except OSError: discard
    if symlinkExists(link):
      expect ValueError: discard engine().w.resolve("link.txt")
      removeFile(link)
    else:
      when defined(windows):
        let dir = temp / "linked"
        createDir(dir)
        writeFile(dir / "other.txt","outside")
        let j = root / "junction"
        let setup = execCmdEx("cmd.exe /d /c mklink /J " & quoteShell(j) & " " & quoteShell(dir),
          options={poDaemon,poStdErrToStdOut})
        require setup.exitCode == 0
        check symlinkExists(j)
        expect ValueError: discard engine().w.resolve("junction/other.txt")
        check "other.txt" notin engine().directoryTree()
        require removeDirectoryW(newWideCString(j)) != 0
      else: skip()
  test "tree ignores and depth":
    let e = engine()
    let tree = e.directoryTree()
    check "hello.nim" in tree
    for bad in ["junk.nim","key.pem","node_modules","hidden.nim",".env.production"]:
      check bad notin tree
    check "hello.nim" notin e.directoryTree(".",0)
    check "hello.nim" in e.directoryTree("src",0)
  test "UTF-8 budgets":
    for i in 0..60:
      let s = capped("xin chào 🔋".repeat(10),i)
      check s.len <= i
      check validateUtf8(s) == -1

suite "Reader":
  test "bounded revision clock and large-view fingerprints":
    var views: ViewStore
    for i in 0..400:
      check views.observe($i, "view").status == initial
    check views.observe("0", "view").status == initial
    check views.observe("400", "view").status == identical
    check views.observe("400", "changed").before == "view"
    let large = repeat("A",150000)
    check views.observe("large",large).status == initial
    check views.observe("large",large).status == identical
    check views.observe("large",large & "B").status == refreshed
  test "cache metadata never inflates tiny views":
    let e = engine()
    writeFile(root / "tiny.txt","abc")
    check e.readSmart("tiny.txt") == "abc"
    check e.readSmart("tiny.txt") == "abc"
  test "cache scopes by view and client":
    let e = engine()
    check "Lines 1-80 of 100" in e.readSmart("book.txt")
    check "[CACHED]" in e.readSmart("book.txt")
    check "100: Line 100" in e.readSmart("book.txt#L99-L100")
    check "[CACHED]" in e.readSmart("book.txt",99,100)
    check "Line 100" in e.readSmart("book.txt",force=true)
    check "Lines 1-80" in engine().readSmart("book.txt")
    check e.counts.hits == 2
  test "overlaps return only unseen lines and never hide edits":
    let e=engine()
    let path=root / "overlap.txt"
    let data=readFile(root / "book.txt")
    writeFile(path,data)
    discard e.readSmart(path,1,30)
    discard e.readSmart(path,61,90)
    let middle=e.readSmart(path,11,80)
    check "[CACHED] 11-30" in middle and "[CACHED] 61-80" in middle
    check "Line 31" in middle and "Line 60" in middle
    check "Line 18" notin middle and "Line 75" notin middle
    check "Line 18" in e.readSmart(path,11,80,force=true)
    check "Line 16" in engine().readSmart(path,15,40)
    writeFile(path,data.replace("Line 16","Nội dung mới"))
    let edited=e.readSmart(path,14,50)
    check "Nội dung mới" in edited and "[CACHED]" notin edited
    e.w.compact=false
    check "Nội dung mới" in e.readSmart(path,14,50)
  test "page budget preserves long UTF-8 lines and explicit ranges":
    let e=engine()
    let path=root / "wide.txt"
    writeFile(path,"â".repeat(1200) & "\n" & "ữ".repeat(800) & "\nend")
    let page=e.readSmart(path)
    check "Lines 1-1 of 3" in page and "ữ" notin page
    check "ữ" in e.readSmart(path,2,3)
    check validateUtf8(page) == -1
  test "definitions share range cache and force_full restores the body":
    let e=engine()
    let p="src/hello.nim"
    discard e.readSmart(p,1,12)
    let args= %*{"file_path":p,"symbol_name":"helloWorld","occurrence":1}
    check "[CACHED]" in e.invoke("open_definition",args).text
    args["force_full"]= %true
    check "result = g.name" in e.invoke("open_definition",args).text
    check "[CACHED]" in e.readSmart(p,symbol="helloWorld",occurrence=1)
  test "discovery repeats are checked against the current result":
    let e=engine()
    let args= %*{"query":"OneTestOnly491"}
    let p=root / "verify-search.txt"
    writeFile(p,"OneTestOnly491 " & "x".repeat(100))
    let first=e.invoke("search_text",args).text
    check "[CACHED]" in e.invoke("search_text",args).text
    check first==engine().invoke("search_text",args).text
    check first==e.invoke("search_text",%*{"query":"OneTestOnly491","force_full":true}).text
    writeFile(p,"OneTestOnly491 changed " & "y".repeat(100))
    check "changed" in e.invoke("search_text",args).text
    e.w.compact=false
    check "changed" in e.invoke("search_text",args).text
  test "slice metrics count requested source only":
    let e=engine()
    discard e.readSmart("book.txt",10,11)
    check e.counts.readIn == "Line 10\nLine 11".len
  test "explicit ranges page safely, including suffixes and wide lines":
    let p=root / "pages.txt"
    let line="ữ".repeat(25)
    writeFile(p,toSeq(1..180).mapIt(line & $it).join("\n"))
    let e=engine()
    let first=e.readSmart(p,1,180)
    check first.len<=CompactBytes and "[next: start_line=" in first
    let next=first.split("start_line=")[1].split(']')[0].parseInt()
    check (line & $next) in e.readSmart(p,next,180)
    check (line & "180") in e.readSmart(p,1,180,force=true)
    check engine().readSmart(p & "#L1-180")==first
    writeFile(p,"ữ".repeat(3200) & "tail")
    let preview=e.readSmart(p,1,1)
    check preview.len<=CompactBytes and validateUtf8(preview) == -1
    check "force_full" in preview and "[CACHED]" notin e.readSmart(p)
    check "tail" in e.readSmart(p,1,1,force=true)
  test "large outputs are recoverable without hiding undisplayed source":
    let e=engine()
    let p=root / "large.nim"
    writeFile(p,"proc larger() =\n" & "  echo 12345\n".repeat(380) & "  echo 53689\n")
    let sym=e.invoke("open_definition",%*{"file_path":p,"symbol_name":"larger"}).text
    check sym.len<=CompactBytes and "force_full" in sym
    check "53689" in e.readSmart(p,378,382)
    let search=e.invoke("search_text",%*{"query":"echo 12345","max_results":200}).text
    check search.len<=CompactBytes and "force_full" in search
    let all=e.invoke("search_text",%*{"query":"echo 12345","max_results":200,"force_full":true}).text
    check all.len>CompactBytes
    removeFile(p)
  test "one request for scattered lines, no gaps or phantom cache hits":
    let e=engine()
    let args= %*{"file_path":"book.txt","ranges":"1-3, 12, 51-55"}
    let output=e.invoke("read_view",args).text
    check "Line 3\nL12\nLine 12" in output and "Line 55" in output
    check "Line 4" notin output and "Line 13" notin output
    check "Line 31" in e.readSmart("book.txt",29,37)
    check "[CACHED]" in e.invoke("read_view",args).text
    args["force_full"]= %true
    check output==e.invoke("read_view",args).text
    check e.counts.reads==4
  test "an end beyond EOF uses the true line range without another call":
    let e=engine()
    let result=e.readSmart("book.txt",ranges="3,98-130")
    check "L98-100" in result and "Line 100" in result and "Line 97" notin result
    expect ValueError: discard e.readSmart("book.txt",ranges="102-130")
  test "scattered lines reject invalid or mixed selectors":
    let e=engine()
    for bad in ["0,2","1-4,3","1-3,2-8","3,1",",2","1,", "101","-1","3-1","1,2,3,4,5,6,7,8,9"]:
      expect ValueError: discard e.readSmart("book.txt",ranges=bad)
    expect ValueError: discard e.readSmart("book.txt#L2",ranges="2,5")
    expect ValueError: discard e.readSmart("book.txt",query="Line",ranges="2,5")
    expect ValueError: discard e.readSmart("key.pem",ranges="1,2",force=true)
  test "invalid ranges":
    let e = engine()
    expect ValueError: discard e.readSmart("book.txt",4,3)
    expect ValueError: discard e.readSmart("book.txt#L0-4")
    expect ValueError: discard e.readSmart("book.txt",101,101)
    expect ValueError: discard e.readSmart("book.txt#L1-2",1,2)
  test "non-contiguous edits and small-file fallback":
    let e = engine()
    let p = root / "changes.txt"
    let original = readFile(root / "book.txt")
    writeFile(p,original)
    discard e.readSmart(p)
    writeFile(p,original.replace("Line 23","NEW").replace("Line 73","NEW2"))
    let changes = e.readSmart(p)
    check "[DIFF]" in changes
    check "-23: Line 23" in changes
    check "+73: NEW2" in changes
    check "Line 52" notin changes
    check e.counts.diffs == 1
    check diff("a","b") == "b"
  test "dependency lookup and lockfile protection":
    let e = engine()
    check "[Shielded]" in e.readSmart("package-lock.json")
    check "version: 1.2.3" in e.readSmart("package-lock.json",query="demo")
    check "No matches" in e.readSmart("package-lock.json",query="missing")
    check "packages" in e.readSmart("package-lock.json",force=true)
  test "UTF-8, BOM and line endings":
    writeFile(root / "vi.txt","\xEF\xBB\xBFĐây\r\nlà\r\nNim\r\n")
    check "2: là" in engine().readSmart("vi.txt#L2")

suite "Definitions, evidence and ranking":
  when not defined(lyraPortable):
    test "Nim AST handles grouped exports and quoted operators":
      let code = "const\n  size* = 42\n  flag = false\nproc `[]`*(a: int, i: int): int = a\n"
      check parseSymbols(code.splitLines, ".nim").mapIt(it.name) == @["size","flag","[]"]
      check "broken" in outline("proc broken(x: int) =\n  if x >\n",".nim")
  test "Nim multiline signatures, types, overloads and style-insensitive calls":
    let syms = parseSymbols(source.splitLines,".nim")
    check syms.mapIt(it.name) == @["Greeter","helloWorld","helloWorld","callIt"]
    check syms[1].first == 5
    check syms[1].last == 9
    check "result = g.name" in symbolText(source,".nim","hello_world",1)
    check "n + 1" notin symbolText(source,".nim","helloWorld",1)
    check "n + 1" in engine().readSmart("src/hello.nim",symbol="helloWorld",occurrence=2)
    check "fake" notin outline(source,".nim")
    check "prefix" notin outline(source,".nim")
  test "other source languages and balanced braces":
    for (ext, name, text) in [
        (".py","f","def f(n):\n  return n"),
        (".rs","f","pub fn f() {\n let s = \"}\";\n}"),
        (".go","Shade","func (p *Palette) Shade(slot uint8) string {\n  return p.tones[slot]\n}"),
        (".ts","add","export const add = (a: number) => { return a+1 }"),
        (".cpp","f","int f() {\n /* } */ return 1;\n}"),
        (".kt","send","fun send() {}"),
        (".java","verify","public boolean verify() { return true; }"),
        (".rb","calc","def calc(x)\n  x + 1\nend"),
        (".lua","add","local function add(n)\n  return n+1\nend"),
        (".luau","Start","function Client:Start()\n  print('ok')\nend")]:
      let decls = parseSymbols(text.splitLines,ext)
      check decls.len == 1
      if decls.len == 1:
        check decls[0].name == name
        check decls[0].last == text.splitLines.len
  test "Python class and method boundaries":
    let txt = engine().readSmart("lib.py",symbol="greet")
    check "return 42" in txt
    check "def run" notin txt
    check "class A" notin txt
  test "Rust match arms are not functions":
    let code = "fn read() {\n  match x {\n    Err(e) => { report(e); }\n  }\n}"
    check parseSymbols(code.splitLines,".rs").mapIt(it.name) == @["read"]
  test "search ignores literals and comments but text search includes them":
    let e = engine()
    let refs = e.search("helloWorld")
    check "hello_world(4)" in refs
    check "fake" notin refs
    check "not code" notin refs
    check "fake" in e.search("helloWorld",references=false)
    check "README.md" in e.search("helloWorld",references=false,sensitive=false)
    check "[similar]" in e.findSymbol("helloWorlt")
    check "No definition" in e.findSymbol("helloWorlt",exact=true)
  test "context separates definitions and uses from the same scan":
    let text = engine().traceContext("helloWorld",".",10)
    let sections = text.split("Usage candidates")
    require sections.len == 2
    check "proc helloWorld" in sections[0]
    check "proc helloWorld" notin sections[1]
    check "hello_world(4)" in sections[1]
  test "one symbol request includes a unique implementation and uses":
    let e=engine()
    let args= %*{"symbol_name":"greet","include_body":true}
    let code=e.invoke("symbol_context",args).text
    check "return 42" in code and "return A().greet()" in code
    check "def greet" in code and code.count("def greet")==1
    check "[CACHED]" in e.invoke("symbol_context",args).text
    args["force_full"]= %true
    check code==e.invoke("symbol_context",args).text
    let overloaded=e.traceContext("helloWorld",".",1,includeBody=true)
    check "Definitions" in overloaded and "result = g.name" notin overloaded
    check "return 42" notin e.traceContext("greet",".",5)
  test "focus and hard byte budget":
    let e = engine()
    let m = e.repoMap(budget=48,focus = @["lib.py"])
    check m.len <= 192 and tokenCount(m)<=48
    check m.splitLines[1] == "lib.py"
    check "hello.nim" in e.repoMap("src")
    check "lib.py" notin e.repoMap("src")
  test "disk index survives restarts and invalidates same-length edits":
    let p = root / "edit.nim"
    writeFile(p,"proc first() = discard")
    let a = engine(persist=true)
    check "first" in a.findSymbol("first",exact=true)
    let b = engine(persist=true)
    discard b.findSymbol("first")
    check b.counts.indexHits > 0
    writeFile(p,"proc other() = discard")
    check "edit.nim" in b.findSymbol("other",exact=true)
    check "edit.nim" notin b.findSymbol("first",exact=true)
    check b.prune("index",0) > 0

suite "Project memory":
  test "new process reuses signatures and call sites, edits refresh one file":
    let project=temp / "incremental"
    let storage=temp / "incremental-state"
    createDir(project)
    let p=project / "target.nim"
    let callsite=project / "use.nim"
    writeFile(p,"proc playNote*() = discard\n")
    writeFile(callsite,"# playNote is not a call\nplay_note()\n")
    proc session():Engine = newEngine(newWorkspace(project,false,false,storage))
    let first=session()
    let alreadyOpen=session()
    check not first.remembers
    first.remember(true)
    check alreadyOpen.syncControls() and alreadyOpen.remembers
    let initial=first.traceContext("playNote",".",10,true)
    check "use.nim:2" in initial and "use.nim:1" notin initial
    check first.counts.analyzed==2
    let coldMap=first.repoMap()
    let next=session()
    check next.traceContext("playNote",".",10,true)==initial
    check next.counts.diskHits==2 and next.counts.analyzed==0
    check next.repoMap()==coldMap
    check "play_note()" in next.search("playNote")
    let same= %*{"file_path":"target.nim","symbol_name":"playNote"}
    check "[CACHED]" in next.invoke("open_definition",same).text
    same["force_full"]= %true
    check "proc playNote" in next.invoke("open_definition",same).text
    check next.counts.analyzed==0
    let stamp=getLastModificationTime(callsite)
    writeFile(callsite,"# playNote is not a call\nstop_note()\n")
    setLastModificationTime(callsite,stamp)
    let changed=session()
    check "use.nim" notin changed.traceContext("playNote",".",10)
    check "use.nim:2" in changed.search("stopNote")
    check changed.counts.analyzed==1 and changed.counts.diskHits==1
    removeFile(p)
    check "target.nim" notin session().repoMap()
    changed.remember(false)
    check not session().remembers
    check alreadyOpen.syncControls() and not alreadyOpen.remembers
    check changed.prune("index",0)==3 # two index entries and the project checkpoint
  test "index stays off in private mode, including explicit persistence":
    let stateDir=temp / "memory-private"
    let e=newEngine(newWorkspace(root,false,true,stateDir))
    e.setControls(Controls(privateMode:true,rememberIndex:true))
    discard e.syncControls()
    check not e.remembers
    expect ValueError: e.remember(true)
    discard e.indexFile("module.nim",source)
    check not dirExists(e.project / "index")
  test "oversized reference table falls back to a complete scan":
    let e=engine()
    let text=toSeq(1..2200).mapIt("const identifier" & $it & " = true").join("\n") & "\ncallMe()"
    let idx=e.indexSource("irrelevant.js",text)
    check not idx.complete
    check idx.referenceLines(text,".js","callMe") == @[2201]

suite "Terminal and settings":
  test "automatic filtering retains failure evidence and respects the off switch":
    let e=engine()
    let log="CC: module.nim\n".repeat(400) & "[OK] parser\n".repeat(60) & "Error: bad input\n  src/parse.nim(8,4)\n[FAILED] parse\n"
    let body=e.commandOutput(log,7)
    check "bad input" in body and "parse.nim(8,4)" in body and "[FAILED] parse" in body
    check body.len<log.len div 10
    check "60 passed" in body
    check e.commandOutput("failed unexpectedly",2)=="failed unexpectedly"
    e.w.compact=false
    check e.commandOutput(log,7)==log

  test "log reduction retains diagnostics and nonzero exit":
    let e = engine()
    let log = "\e[32m[OK] passed\e[0m\n".repeat(60) & "Error: broken\n  src/test.nim(4,2)"
    let short = e.filterOutput(log)
    check short.len < log.len
    check "Error: broken" in short
    check "test.nim" in short
    check "\e" notin short
    check "[OK]" in e.filterOutput(log,failed=true)
    expect ValueError: discard e.runSmart("echo no")
    let run = engine(true).runSmart("echo tested")
    check run.code == 0
    check "tested" in run.output
    check engine(true).runSmart("echo managed",timeout=0).code==0
    when defined(windows):
      check engine(true).runSmart("echo failure & exit /b 7").code == 7
    else:
      check engine(true).runSmart("echo failure && exit 7").code == 7
  test "filter a local project log before transport, with diagnostic context":
    let e=engine()
    let data=toSeq(1..240).mapIt("preparing component " & $it).join("\n") &
      "\nstep 241\nError: lỗi thử nghiệm\n  module.nim(45,12)\n" &
      toSeq(1..240).mapIt("cleaning component " & $it).join("\n")
    writeFile(root / "compile.log",data)
    let focused=e.invoke("condense_log",%*{"file_path":"compile.log","focus":true}).text
    check "step 241" in focused and "Error: lỗi thử nghiệm" in focused
    check "module.nim(45,12)" in focused and "cleaning component 240" in focused
    check "lines omitted" in focused and focused.len<data.len div 5
    check validateUtf8(focused) == -1
    check focused==e.invoke("condense_log",%*{"raw_output":data,"focus":true}).text
    check "preparing component 160" in e.invoke("condense_log",%*{"file_path":"compile.log","force_full":true}).text
    check e.counts.logIn==3*data.len
    removeFile(root / "compile.log")
  test "log filter enforces workspace rules and one input":
    let e=engine()
    for args in [%*{},%*{"file_path":"key.pem"},%*{"file_path":"../outside.txt"},
                 %*{"file_path":"book.txt","raw_output":"another log"}]:
      expect ValueError: discard e.invoke("condense_log",args)
    check summarizeLog("hello",focus=true)=="hello"
  test "timeout returns 124":
    when defined(windows):
      let run = engine(true).runSmart("ping -n 5 127.0.0.1",timeout=1)
    else:
      let run = engine(true).runSmart("sleep 5",timeout=1)
    check run.code == 124
    check "timeout" in run.output
  test "settings, counters and reversible managed section":
    let e = engine()
    let path = root / "AGENTS.md"
    let original = "User instructions\r\nKeep these.\r\n"
    writeFile(path,original)
    e.w.rules(true)
    e.w.rules(true)
    check readFile(path).count("lyracore:begin") == 1
    e.w.rules(false)
    check readFile(path) == original
    e.w.setCompact(false)
    check not engine().w.compact
    e.w.setCompact(true)
    discard e.readSmart("lib.py")
    e.saveStats()
    check e.totals().reads > 0
    check e.prune("stats",0) > 0

suite "One-time project setup":
  test "refresh the managed block once and preserve local instructions and BOM":
    let folder = temp / "managed rules"
    createDir(folder)
    let w = newWorkspace(folder)
    let path = folder / "AGENTS.md"
    let userText = "\xEF\xBB\xBF# Custom rules\r\nKeep me.\r\n"
    writeFile(path, userText)
    w.rules(true, checkOnly=true)
    check readFile(path) == userText
    w.rules(true)
    let first = readFile(path)
    check first.startsWith(userText)
    check Guide.replace("\n","\r\n") in first
    w.rules(true)
    check readFile(path) == first
    w.rules(false)
    check readFile(path) == userText
    writeFile(path, userText & "<!-- lyracore:begin -->\nOld text\n<!-- lyracore:end -->\nMore rules")
    w.rules(true)
    let revised = readFile(path)
    check "Old text" notin revised
    check revised.count("lyracore:begin") == 1
    check revised.endsWith("\nMore rules")
    check revised.startsWith(userText)
  test "invalid markers stop setup before Codex can be changed":
    let folder = temp / "conflict"
    createDir(folder)
    let path = folder / "AGENTS.md"
    writeFile(path,"<!-- lyracore:begin -->\nUser text")
    expect ValueError: discard newWorkspace(folder).setup()
    check readFile(path) == "<!-- lyracore:begin -->\nUser text"
  test "ambiguous setup directories are rejected before registration":
    let exe = getAppDir() / addFileExt("lyracore", ExeExt)
    let p = startProcess(exe,args = ["setup",root,"--root",root],options={poDaemon,poStdErrToStdOut})
    defer: p.close()
    check "Usage: lyracore setup" in p.outputStream.readAll()
    check p.waitForExit(4000) != 0

suite "Token estimates":
  test "estimate UTF-8 bytes including empty data, rounding and large totals":
    check estimate("😊") == 1
    check estimatedTokens(5) == 2
    check estimatedTokens(high(int64)) == high(int64) div 4 + 1
    let empty = Counts().comparison()
    check empty.saved == 0 and empty.percentSaved == 0
    check "Chưa có dữ liệu" in page(Counts(),"no calls")
  test "project totals include larger responses and never claim negative savings":
    let e = engine()
    e.measure(40,"1234",reading)
    e.measure(4,"12345678",logs)
    let t = e.counts.comparison()
    check (t.input,t.output,t.saved,t.extra) == (11'i64,3'i64,8'i64,0'i64)
    check abs(t.percentSaved - 800.0/11.0) < 1e-6
    let growth = compareSizes(0,9)
    check growth.saved == 0 and growth.extra == 3 and growth.percentSaved == 0
    check "Estimated tokens saved: 8" in e.counts.stats
    check "Tăng 1 token" in page(Counts(inputBytes:4,outputBytes:8),"test")
  test "legacy bytes survive alongside new categories without double counting":
    let e = engine()
    atomicWrite(e.project / "stats" / "past.json", """{"inputBytes":800,"outputBytes":120}""")
    e.measure(200,"a".repeat(20),extraction)
    e.saveStats()
    let total = e.totals()
    check total.comparison().saved == 215
    check total.breakdown()[3].saved == 170
    check total.breakdown()[1].saved == 45
    check total.breakdown(true)[1].saved == 180
    let data = total.status("test")
    check data["tokens"]["saved"].getInt == 215
    check data["tokensByAction"]["uncategorized"]["input"].getInt == 200
    check data["tokensByAction"]["extract"]["output"].getInt == 5
    check e.prune("stats",0) > 0
  test "actual operations update only the matching counters":
    let e = engine()
    discard e.readSmart("book.txt",1,2)
    let outline=e.invoke("outline_file",%*{"file_path":"src/hello.nim"}).text
    discard e.filterOutput("test\n".repeat(20))
    let c = e.counts
    check c.readIn > 0 and c.extractIn == outline.len and c.logIn > 0
    check c.readIn + c.extractIn + c.logIn == c.inputBytes
    check c.readOut + c.extractOut + c.logOut == c.outputBytes
    check c.breakdown()[3].input == 0
  test "dashboard escapes labels and presents consistent estimates":
    let html = page(Counts(inputBytes:40000,outputBytes:4000,lastTool:"<script>"),"A&B")
    check "9.000" in html and "90,0%" in html
    check "&lt;script&gt;" in html and "A&amp;B" in html
    check "<script>" notin html

suite "Local token counts, project hooks and MCP activity":
  test "o200k_base handles Unicode, runs of whitespace and code":
    check tokenCount("")==0
    check tokenCount("hello world")==2
    check tokenCount("hello, world!")==4
    check tokenCount("こんにちは")==1
    check tokenCount("🙂")==1
    check tokenCount(" ".repeat(128))==1
    check tokenCount("123456789")==3
    check tokenCount("a".repeat(128))==16

  test "new comparisons use only counted samples and label the dashboard":
    let e=engine()
    e.measure(400,"old",reading)
    e.measure(11,"hello",reading,"hello world")
    let counts=e.counts
    check counts.comparison().input==2
    check counts.comparison().saved==1
    check counts.comparison(true).input==411
    check counts.breakdown()[0].output==1
    let data=status(counts,"sample")
    check not data["estimated"].getBool
    check data["tokenizer"].getStr=="o200k_base"
    check "o200k_base" in page(counts,"sample")

  test "task selection ranks exact symbols with bounded snippets":
    let e=engine()
    let answer=e.invoke("task_context",%*{"query":"fix helloWorld","max_results":1})
    check "hello.nim:" in answer.text and "proc helloWorld" in answer.text
    check answer.text.count("hello.nim:")==1 and "lib.py" notin answer.text
    check "No matching" in e.taskContext("unmatchedXYZ",".",3)
    expect ValueError: discard e.taskContext("  ",".",3)

  test "repeated reads recorded separately from total hits":
    let e=engine()
    discard e.readSmart("lib.py",1,3)
    check e.counts.repeatedReads==0
    discard e.readSmart("lib.py",1,3)
    check e.counts.repeatedReads==1 and e.counts.reads==2

  test "multiple clients, unknown apps and partial legacy stats":
    let dir=temp / "metrics"
    let a=newEngine(newWorkspace(root,false,false,dir))
    let b=newEngine(newWorkspace(root,false,false,dir))
    for i,name in ["Codex Desktop","Cursor","VSCode","claude-ai","Claude Code","custom"]:
      check clientSlot(name)==i
    discard a.dispatch(%*{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"clientInfo":{"name":"codex_cli_rs"}}})
    check a.slot==0
    b.slot=4
    a.startBucket()
    a.noteMcpCall("read_view",false,7,3)
    a.noteMcpCall("read_view",false,12,4)
    b.noteMcpCall("outline_file",true,3,1)
    let file=a.project / "stats" / "old.json"
    writeFile(file,"""{"mcpCalls":5,"inputBytes":400}""")
    let d=a.reportData()
    check d.total.mcpCalls==8 and d.total.mcpErrors==1
    check d.apps[0].mcpTokens==7 and d.apps[4].mcpTokens==1
    check d.hours[^1]==8 and d.days[^1]==8
    check d.apps[0].mcpCalls==2
    check d.apps[5].mcpCalls==0
    a.bucket-=1
    a.startBucket()
    a.noteMcpCall("read_view",false,14,6)
    check a.reportData().total.mcpTokens==14
    a.bucket-=1
    a.noteMcpCall("read_view",false,4,2)
    check a.reportData().total.mcpTokens==16
    a.controls.privateMode=true
    a.noteMcpCall("read_view",false,35,9)
    check a.reportData().total.mcpTokens==16

  test "hook install and removal preserve unrelated settings":
    let exe=getAppDir() / "lyracore.exe"
    for c in [clients.codex,clients.cursor,clients.claudeCode]:
      let path=c.hookPath(temp / "hook-project")
      let dir=path.parentDir.parentDir
      createDir(path.parentDir)
      writeFile(path,"""{"custom":123}""")
      c.configureHook(dir,exe,true)
      c.configureHook(dir,exe,true)
      check c.containsHook(dir,exe)
      c.configureHook(dir,exe,false)
      check not c.containsHook(dir,exe)
      check parseFile(path)["custom"].getInt==123
      writeFile(path,"{bad")
      expect ValueError: c.configureHook(dir,exe,true)
      check readFile(path)=="{bad"

  test "simple builds only and no second rewrite or privilege requests":
    let exe=getAppDir() / "lyracore.exe"
    for c in [clients.codex,clients.cursor,clients.claudeCode]:
      var request= %*{"tool_name":"Bash","tool_input":{"command":"nimble -y test","timeout":5000}}
      if c==clients.cursor: request["tool_name"]= %"Shell"
      let response=c.rewriteBuild(request,exe)
      let input=if c==clients.cursor:response["updated_input"] else:response["hookSpecificOutput"]["updatedInput"]
      check (" --client " & c.filterId & " run nimble -y test") in input["command"].getStr
      check input["timeout"].getInt==5000
      request["tool_input"]=input
      check c.rewriteBuild(request,exe).len==0
      for cmd in ["git push","git diff --output=out.txt","git clean -fd","nimble test && echo foo","npm test > a.txt","cargo test | more","nimble test\nexit"]:
        request["tool_input"]["command"]= %cmd
        check c.rewriteBuild(request,exe).len==0
      request["tool_input"]= %*{"command":"npm test","sandbox_permissions":"require_escalated"}
      check c.rewriteBuild(request,exe).len==0

  when defined(windows):
    test "live events remain until the last connection closes":
      let project=engine().project
      var x,y:pointer
      announce(x,project,1)
      announce(y,project,1)
      check connected(project,1) and not connected(project,0)
      disconnect(x)
      check connected(project,1)
      disconnect(y)
      check not connected(project,1)

    test "MCP version status follows live handles, independent of saved activity":
      let project=engine().project
      var old,live,marker:pointer
      check serverStatus(project,2,Version)==stopped
      announce(old,project,2)
      check serverStatus(project,2,Version)==otherServer
      announceServer(live,marker,project,2,Version)
      check serverStatus(project,2,Version)==mixedServers
      disconnect(old)
      check serverStatus(project,2,Version)==currentServer and connected(project,2)
      check serverStatus(project,2,"0.0.1")==otherServer
      disconnect(marker)
      disconnect(live)
      check serverStatus(project,2,Version)==stopped

    test "older preferences have no update consent and recent folders are unique":
      let old=decodePrefs(%*{"last":root})
      check old.folders == @[root] and not old.autoUpdate and not old.light
      let prefs=decodePrefs(%*{"last":root,"folders":[temp,root,temp],"light":true,"autoUpdate":true})
      check prefs.autoUpdate and prefs.light and prefs.folders == @[root,temp]

    test "release manifests bind the Windows version and updater digest":
      let hash="f".repeat(64)
      let zip=hash & "  LyraCore-0.2.0-windows-x64.zip\n"
      let packageLine=hash & "  " & Package & "\n"
      let current=parseRelease(zip & packageLine)
      check current.version=="0.2.0" and current.digest=="sha256:" & hash
      check parseRelease(zip).digest==""
      expect ValueError: discard parseRelease(zip & packageLine & packageLine)
      expect ValueError: discard parseRelease(zip.replace("0.2.0","../new"))
      expect ValueError: discard parseRelease(zip & "bad  " & Package)

    test "update integrity, stable versions and same-directory install":
      check newer("0.10.0","0.9.9") and not newer("0.2.0","0.2.0")
      expect ValueError: discard newer("0.3.0-beta","0.1.0")
      let version="101.2.3"
      let dir=temp / "staging"
      createDir(dir)
      let cli=dir / "lyracore.exe"
      let gui=dir / Product
      writeFile(cli,"old cli")
      writeFile(gui,"old gui")
      let blob=bundle(version,"MZcli","MZgui")
      check checksum("abc")=="sha256:ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad"
      expect ValueError: installBundle(dir,blob,version,checksum("invalid"))
      expect ValueError: installBundle(dir,blob,"0.0.1",checksum(blob))
      expect ValueError: discard unpack(blob,"0.3.1")
      expect ValueError: discard unpack(blob[0..^6],version)
      check readFile(cli)=="old cli" and readFile(gui)=="old gui"
      installBundle(dir,blob,version,checksum(blob))
      check readFile(cli)=="MZcli" and readFile(gui)=="MZgui"

suite "Comparable payloads and shared response budgets":
  test "implicit first page and continuations charge only the selected source":
    let e=engine()
    let data=readFile(root / "book.txt")
    let first=e.readSmart("book.txt")
    let last=e.readSmart("book.txt",81)
    check e.counts.readIn==data.len
    check e.counts.readTout==tokenCount(first)+tokenCount(last)
    check e.counts.comparison().saved==0
    let opening=engine()
    let one=opening.invoke("open_definition",%*{"file_path":"lib.py","symbol_name":"greet"})
    check opening.counts.extractTin==tokenCount(one.text)
    check opening.counts.comparison().saved==0
    let q=opening.readSmart("book.txt",query="Line 86")
    check opening.counts.readTin==tokenCount(q)

  test "a discovery call always contributes its actual reply":
    for (name,args) in [("task_context",%*{"query":"helloWorld"}),("search_text",%*{"query":"helloWorld"}),
                      ("project_brief",%*{}),("symbol_context",%*{"symbol_name":"helloWorld"}),
                      ("list_paths",%*{}),("trace_name",%*{"symbol_name":"helloWorld"}),
                      ("locate_name",%*{"query":"helloWorld"}),("outline_file",%*{"file_path":"lib.py"})]:
      let e=engine()
      let reply=e.invoke(name,args).text
      check e.counts.tokenSamples==1
      check e.counts.extractTin==tokenCount(reply) and e.counts.extractTout==tokenCount(reply)
      check e.counts.comparison().saved==0

  test "read limits preserve UTF-8, pagination and unseen code":
    let e=engine()
    let p=root / "token-page.txt"
    let lines=toSeq(1..60).mapIt("Dữ liệu thử nghiệm 🙂 " & $it)
    writeFile(p,lines.join("\n"))
    let first=e.invoke("read_view",%*{"file_path":"token-page.txt","max_tokens":68}).text
    check validateUtf8(first) == -1 and tokenCount(first)<=68
    check "start_line=" in first and "Dữ liệu" in first
    let next=first.split("start_line=")[1].split({',',']'})[0].parseInt
    check "[CACHED]" in e.invoke("read_view",%*{"file_path":"token-page.txt","max_tokens":68}).text
    let second=e.readSmart(p,next,next)
    check lines[next-1] in second
    let full=e.invoke("read_view",%*{"file_path":"token-page.txt","force_full":true}).text
    check full==lines.join("\n")
    removeFile(p)

  test "small discovery budgets do not poison the uncovered range":
    let e=engine()
    let p=root / "rangesLive.nim"
    let code="proc taskNeedle*() =\n" & toSeq(1..8).mapIt("  echo \"sample text " & $it & "\"").join("\n")
    writeFile(p,code)
    let short=e.invoke("task_context",%*{"query":"taskNeedle","max_tokens":32}).text
    check tokenCount(short)<=32 and "force_full" in short
    check "sample text 8" in e.readSmart(p,1,9)
    expect ValueError: discard e.invoke("search_text",%*{"query":"echo","max_tokens":31})
    removeFile(p)

  test "different tools share delivered bodies, never stale versions or partial snippets":
    let e=engine()
    let p=root / "joined.nim"
    let code="proc sharedRoute*() =\n  echo \"route implementation with details and some additional code\"\n  echo \"this is a different line\"\n"
    writeFile(p,code)
    let first=e.invoke("task_context",%*{"query":"sharedRoute"}).text
    check "route implementation" in first
    let args= %*{"symbol_name":"sharedRoute","include_body":true}
    let reused=e.invoke("symbol_context",args).text
    check "[CACHED]" in reused and "Uses" in reused
    check "[CACHED]" in e.invoke("open_definition",%*{"file_path":"joined.nim","symbol_name":"sharedRoute"}).text
    args["force_full"]= %true
    check "route implementation" in e.invoke("symbol_context",args).text
    let other=engine()
    discard other.readSmart(p,1,3)
    check "[CACHED]" in other.invoke("task_context",%*{"query":"sharedRoute"}).text
    writeFile(p,code.replace("route implementation","fresh implementation"))
    check "fresh implementation" in e.invoke("task_context",%*{"query":"sharedRoute"}).text
    writeFile(p,code & "  echo 1\n".repeat(15) & "  echo \"last hidden row\"\n")
    discard e.invoke("task_context",%*{"query":"sharedRoute"})
    check "last hidden row" in e.readSmart(p,19,19)
    removeFile(p)

  test "search and reference hits share excerpts but preserve original source and edits":
    let e=engine()
    let p=root / "rowtest.nim"
    let raw="  discard markForTest(111, 222, 333, 444, 555, 666, 777, 888, 999, 1000, 1234, 5678)\n"
    writeFile(p,raw)
    let search= %*{"query":"markForTest"}
    check "5678" in e.invoke("search_text",search).text
    let trace= %*{"symbol_name":"markForTest"}
    check "[CACHED]" in e.invoke("trace_name",trace).text
    check "5678" in e.readSmart(p,1,1)
    trace["force_full"]= %true
    check "5678" in e.invoke("trace_name",trace).text
    writeFile(p,raw.replace("5678","9012"))
    check "9012" in e.invoke("search_text",search).text
    removeFile(p)

  test "log budgets keep a failure and support explicit recovery":
    let e=engine()
    let raw=toSeq(1..500).mapIt("step " & $it).join("\n") & "\nError: damaged input\n" & "more lines\n".repeat(300)
    let args= %*{"raw_output":raw,"max_tokens":64}
    let reply=e.invoke("condense_log",args).text
    check tokenCount(reply)<=64 and "Error: damaged input" in reply
    check e.counts.logTout==tokenCount(reply)
    args["force_full"]= %true
    check "step 400" in e.invoke("condense_log",args).text
    let cli=engine(true)
    let cmd=cli.runSmart("echo ok")
    check cli.counts.logTout==tokenCount(cmd.output)

  test "old overcounted comparisons stay out of the new totals without dropping history":
    let e=newEngine(newWorkspace(root,false,false,temp / "v2-metrics"))
    atomicWrite(e.project / "stats" / "legacy.json",
      """{"client":0,"readTin":10000,"readTout":1,"tokenSamples":1,"mcpCalls":6,"mcpTokens":93,"inputBytes":99}""")
    e.slot=0
    e.measure(11,"hello",reading,"hello world")
    e.saveStats()
    let d=e.reportData()
    check d.total.comparison().saved==1 and d.total.inputBytes==11
    check d.apps[0].mcpCalls==6 and d.apps[0].mcpTokens==93
    check d.total.tokenSamples==1

suite "Local ranking, navigation and per-tool accounting":
  test "recover only unseen lines, also after an edit or a truncated preview":
    let dir=temp / "unseen"
    createDir(dir)
    let path=dir / "app.nim"
    let raw=toSeq(1..12).mapIt("discard pressMarker(" & $it & ", \"extra row details for a compact search\")").join("\n")
    writeFile(path,raw)
    let e=newEngine(newWorkspace(dir,false,false,cache))
    let args= %*{"query":"pressMarker","remaining":true}
    let first=e.invoke("search_text",%*{"query":"pressMarker"}).text
    check "remaining=true" in first and "pressMarker(4," notin first
    let more=e.invoke("search_text",args).text
    check "pressMarker(1," notin more and "pressMarker(4," in more and "pressMarker(12," in more
    check "No unseen hits" in e.invoke("search_text",args).text
    check "No unseen hits" in e.invoke("trace_name",%*{"symbol_name":"pressMarker","remaining":true}).text
    writeFile(path,raw.replace("(1,","(99,"))
    let updated=e.invoke("search_text",args).text
    check "pressMarker(99," in updated and "pressMarker(4," in updated
    let other=newEngine(newWorkspace(dir,false,false,cache))
    let preview=other.invoke("search_text",%*{"query":"pressMarker","max_tokens":35}).text
    check tokenCount(preview)<=35
    check "pressMarker(12," in other.invoke("search_text",args).text
    expect ValueError: validate("search_text",%*{"query":"x","remaining":true,"force_full":true})

  test "implementations precede tests and docs even when the result window is small":
    let dir=temp / "tiers"
    createDir(dir / "tests")
    createDir(dir / "zsrc" / "deep")
    writeFile(dir / "README.md","sourceNeedle")
    writeFile(dir / "tests" / "sample.nim","proc sourceNeedle() = discard\n" & "sourceNeedle()\n".repeat(40))
    writeFile(dir / "foo_test.go","func sourceNeedle() {}\n")
    writeFile(dir / "zsrc" / "deep" / "app.nim","proc sourceNeedle() = discard\n")
    let e=newEngine(newWorkspace(dir,false,false,cache))
    let file="zsrc/deep/app.nim"
    check file in e.search("sourceNeedle",limit=1,references=false)
    check file in e.search("sourceNeedle",limit=1)
    check file in e.findSymbol("sourceNeedle",limit=1)
    check file in e.taskContext("source_needle",".",1)
    check "tests/sample.nim" in e.taskContext("sourceNeedle tests",".",1)
    check "tests/sample.nim" in e.search("sourceNeedle","tests",1)
    let compact=e.invoke("search_text",%*{"query":"sourceNeedle"}).text
    check file in compact and "tests/sample.nim:" in compact and "tests/sample.nim:1-23" in compact
    let hidden=e.invoke("search_text",%*{"query":"sourceNeedle","remaining":true}).text
    check "tests/sample.nim:1" in hidden and file notin hidden

  test "compound task queries avoid unrelated matches unless explicitly requested":
    let dir=temp / "relevance"
    createDir(dir)
    writeFile(dir / "logic.nim","proc collect() = discard\nproc token() = discard\nproc collectStats() = discard\n")
    let e=newEngine(newWorkspace(dir,false,false,cache))
    let q="collect_context token costs"
    let first=e.invoke("task_context",%*{"query":q}).text
    check "proc collect()" in first and "proc token()" notin first
    check "proc token()" in e.invoke("task_context",%*{"query":q,"max_results":3}).text
    check "proc collectStats" in e.taskContext("collect_stats",".",1)

  test "batch compresses overlapping locations without dropping unseen hits":
    let dir=temp / "batch-overlap"
    createDir(dir)
    writeFile(dir / "app.nim",toSeq(1..18).mapIt("discard routeBatch(" & $it & ", \"a rather long repetitive invocation\")").join("\n"))
    let a= %*{"name":"search_text","arguments":{"query":"routeBatch"}}
    let b= %*{"name":"trace_name","arguments":{"symbol_name":"routeBatch"}}
    let separate=newEngine(newWorkspace(dir,false,false,cache))
    let cost=tokenCount(separate.invoke("search_text",a["arguments"]).text)+
      tokenCount(separate.invoke("trace_name",b["arguments"]).text)
    let e=newEngine(newWorkspace(dir,false,false,cache))
    let batch=e.invoke("batch_context",%*{"calls":[a,b]}).text
    check "app.nim:1,2,3 [seen]" in batch and "18" in batch
    check tokenCount(batch)<cost and e.counts.comparison().output==tokenCount(batch)
    check "routeBatch(18," in e.invoke("trace_name",%*{"symbol_name":"routeBatch","remaining":true}).text

  test "semantic retrieval learns a shared concept without a literal name match":
    let dir=temp / "semantic"
    createDir(dir)
    writeFile(dir / "one.nim","proc checkout() =\n  discard invoiceLedger()\n")
    writeFile(dir / "two.nim","proc reconcile() =\n  discard invoiceLedger()\n")
    writeFile(dir / "three.nim","proc authenticate() =\n  discard sessionCookie()\n")
    let e=newEngine(newWorkspace(dir,false,false,cache))
    check "reconcile" notin e.taskContext("checkout",".",4)
    let ranked=e.taskContext("checkout",".",4,semantic=true)
    check "checkout" in ranked and "reconcile" in ranked and "authenticate" notin ranked
    check "authenticate" in e.taskContext("đăng nhập",".",4,semantic=true)
    e.setControls(Controls(semantic:true))
    discard e.syncControls()
    check "reconcile" in e.invoke("task_context",%*{"query":"checkout"}).text
    check "reconcile" notin e.invoke("task_context",%*{"query":"checkout","semantic":false,"force_full":true}).text
    writeFile(dir / "two.nim","proc reconcile() = discard\n")
    check "reconcile" notin e.taskContext("checkout",".",4,semantic=true)
    check not dirExists(e.project / "index")

  test "project checkpoints persist adds, same-size edits and removals across sessions":
    let dir=temp / "checkpoint"
    createDir(dir)
    proc project():Engine=newEngine(newWorkspace(dir,false,false,cache))
    let first=project()
    expect ValueError: discard first.projectChanges()
    writeFile(dir / "one.nim","proc oldName() = discard\n")
    writeFile(dir / "gone.nim","proc oldFile() = discard\n")
    first.remember(true)
    discard first.repoMap()
    let path=first.project / "index" / "structure.json"
    check fileExists(path)
    let snapshot=readFile(path)
    check "discard" notin snapshot
    writeFile(dir / "one.nim","proc newName() = discard\n")
    removeFile(dir / "gone.nim")
    writeFile(dir / "fresh.nim","proc welcome() = discard\n")
    let partial=project()
    partial.w.maxFiles=1
    check "Incomplete" in partial.projectChanges()
    check snapshot==readFile(path)
    let message=project().invoke("project_brief",%*{"changes_only":true}).text
    check "+ fresh.nim" in message and "~ one.nim" in message and "- gone.nim" in message and "newName" in message
    check project().projectChanges()=="No source changes."
    let e=project()
    e.setControls(Controls(privateMode:true,rememberIndex:true))
    discard e.syncControls()
    expect ValueError: discard e.projectChanges()
    discard e.prune("index",0)
    check not fileExists(path)

  test "checkpoint previews and ignored files cannot advance the snapshot":
    let dir=temp / "partial-delta"
    createDir(dir)
    let e=newEngine(newWorkspace(dir,false,true,cache))
    discard e.projectChanges()
    for i in 1..12: writeFile(dir / ("entry" & $i & ".nim"),"proc testNode() = discard\n")
    writeFile(dir / ".env","ignored value")
    let preview=e.projectChanges(48)
    check "unchanged" in preview and tokenCount(preview)<=48
    let all=e.projectChanges(0)
    check "+12" in all and ".env" notin all
    check e.projectChanges()=="No source changes."

  test "batch validates the entire request before the first read":
    let e=engine(true)
    let a= %*{"name":"read_view","arguments":{"file_path":"book.txt"}}
    for bad in [%*{"name":"run_task","arguments":{"command":"echo no"}},
                %*{"name":"batch_context","arguments":{}},
                %*{"name":"read_view","arguments":{"file_path":"book.txt","force_full":true}},
                %*{"name":"project_brief","arguments":{"changes_only":true}},
                %*{"name":"search_text","arguments":{}},%*{"name":"task_context","arguments":[]},%*{}]:
      expect ValueError: discard e.invoke("batch_context",%*{"calls":[a,bad]})
    expect ValueError: discard e.invoke("batch_context",%*{"calls":[a]})
    expect ValueError: discard e.invoke("batch_context",%*{"calls":[a,a,a,a,a,a,a]})
    check e.counts.reads==0

  test "ordered batches respect a shared cap, item errors and exact transport totals":
    let e=engine()
    let a= %*{"name":"read_view","arguments":{"file_path":"book.txt"}}
    let b= %*{"name":"search_text","arguments":{"query":"helloWorld"}}
    let missing= %*{"name":"read_view","arguments":{"file_path":"nothing-here.txt"}}
    let args= %*{"max_tokens":384,"calls":[a,b,a,missing,b,a]}
    let reply=e.invoke("batch_context",args)
    check reply.failed and "Error:" in reply.text and "[6]" in reply.text
    check tokenCount(reply.text)<=384 and validateUtf8(reply.text) == -1
    check e.counts.comparison().output==tokenCount(reply.text)
    check e.counts.outputBytes==reply.text.len
    let success=engine().invoke("batch_context",%*{"calls":[a,b]})
    check not success.failed and "[1]" in success.text and "[2]" in success.text
    let privateEngine=engine()
    privateEngine.controls.privateMode=true
    let hidden=privateEngine.invoke("batch_context",%*{"calls":[a,b]})
    check privateEngine.counts.outputBytes==hidden.text.len and privateEngine.counts.tokenSamples==0

  test "schema slimming keeps names and types, full validation stays server side":
    let advertised=publicCatalog(true)
    check advertised.len==ToolNames.len
    for i,desc in advertised.getElems:
      check desc["name"].getStr==ToolNames[i]
    expect ValueError: validate("read_view",%*{"file_path":""})
    expect ValueError: validate("task_context",%*{"query":"test","semantic":"true"})
    expect ValueError: validate("project_brief",%*{"changes_only":true,"root_path":"nested"})
    check tokenCount($publicCatalog(false))<1194
    expect ValueError: validate("search_text",%*{"query":"x","max_tokens":50001})
    check publicCatalog(false).getElems[^1]{"inputSchema","properties","max_tokens","maximum"}.getInt==4096

  test "dense matches retain locations without falsely marking hidden lines":
    let p=root / "dense.nim"
    writeFile(p,toSeq(1..12).mapIt("discard exDetails(" & $it & ", \"several details unique to this particular call\")").join("\n"))
    let e=engine()
    let args= %*{"query":"exDetails"}
    let first=e.invoke("search_text",args).text
    check "more lines: 4-12" in first and "force_full" in first
    check "exDetails(12" in e.readSmart(p,12,12)
    args["force_full"]= %true
    check "exDetails(12" in e.invoke("search_text",args).text
    removeFile(p)

  test "per-tool totals, hour boundaries and recent deltas are independent":
    let e=newEngine(newWorkspace(root,false,false,temp / "tool-stats"))
    e.startBucket()
    e.noteMcpCall("read_view",false,70,17)
    let base=e.counts
    e.noteMcpCall("read_view",true,10,3)
    e.bucket-=1
    e.startBucket()
    e.noteMcpCall("search_text",false,150,60)
    let c=e.totals()
    check c.tools[0].calls==2 and c.tools[0].errors==1 and c.tools[0].tokens==20
    check c.since(base).tools[0].tokens==3
    check ToolNames[c.rankedTools()[0]]=="search_text"
    check status(c,"sample")["byTool"]["search_text"]["tokens"].getInt==60
    check "read_view 2 1 20" in e.invoke("session_metrics",%*{"tools_only":true}).text
    check c.mcpTokens==80
    e.controls.privateMode=true
    e.noteMcpCall("read_view",false,10,5)
    check e.totals().tools[0].tokens==20

  test "Git summaries preserve conflicts, changed lines and patches on demand":
    let statusLog="On branch test\n\nChanges not staged for commit:\n  (use \"git add ...\")\n\tboth modified:  core.nim\n"
    let patch="diff --git a/app.nim b/app.nim\nindex abc..def 100644\n--- a/app.nim\n+++ b/app.nim\n@@ -1 +1 @@\n-old\n+new\n"
    let brief=summarizeLog(patch,"git")
    check brief.len<patch.len and "@@ -1" in brief and "-old\n+new" in brief
    check "both modified:  core.nim" in summarizeLog(statusLog,"git")
    check "git add" notin summarizeLog(statusLog,"git")
    check summarizeLog(patch,"git",compact=false)==patch
    check summarizeLog(patch,"git",failed=true)==patch

  test "hook supports only simple Git reports and more build tools":
    let exe=getAppDir() / "lyracore.exe"
    for cmd in ["git status","git diff --staged","git log --oneline -5","cmake --build build","go test ./...","gradle check","ruff check"]:
      check clients.codex.rewriteBuild(%*{"tool_name":"Bash","tool_input":{"command":cmd}},exe).len>0
    for cmd in ["git log --output=foo","git diff --ext-diff","git add .","git status --porcelain","git diff | more","git commit","git reset --hard"]:
      check clients.codex.rewriteBuild(%*{"tool_name":"Bash","tool_input":{"command":cmd}},exe).len==0

  test "timestamps and build progress collapse while diagnostics stay visible":
    let raw="[12:00:01] running task\n[12:00:02] running task\n[12:00:03] running task\n[12:00:04] running task\n"
    check "repeated 3 times" in summarizeLog(raw)
    let log="=== RUN   Demo\n--- PASS: Demo (0.23s)\n".repeat(40) & "Error: unexpected output at step 85\n"
    check "40 passed" in summarizeLog(log) and "step 85" in summarizeLog(log)

suite "Focused tasks, saved progress, and Codex accounting":
  test "one request returns both implementations and real uses":
    let dir=temp / "single-call"
    createDir(dir)
    writeFile(dir / "lib.nim","proc calculateFee*(x:int):int =\n  result=x+13\nproc roundFee*(x:int):int =\n  result=x div 2\n")
    writeFile(dir / "client.nim","discard calculateFee(8)\ndiscard roundFee(7)\n")
    let e=newEngine(newWorkspace(dir,false,false,cache))
    let q= %*{"query":"calculateFee roundFee","inspect":true}
    let result=e.invoke("task_context",q).text
    check "result=x+13" in result and "result=x div 2" in result
    check "client.nim:" in result and "Uses of " in result
    check "CACHED" in e.invoke("task_context",q).text
    check not fileExists(e.project / "index" / "focus.json")
    expect ValueError: validate("task_context",%*{"query":"calculateFee","inspect":1})

  test "long declaration keeps the matched window and never caches skipped lines":
    let dir=temp / "context-window"
    createDir(dir)
    writeFile(dir / "jobs.nim","proc fetchInvoices() =\n" & "  discard unrelatedThing()\n".repeat(80) &
      "  discard latePayment()\n" & "  discard somethingElse()\n".repeat(120))
    let e=newEngine(newWorkspace(dir,false,false,cache))
    let body=e.invoke("task_context",%*{"query":"fetchInvoices latePayment","inspect":true,"max_tokens":180}).text
    check "latePayment()" in body and "excerpt L" in body and tokenCount(body)<=180
    check "unrelatedThing" in e.readSmart("jobs.nim",8,8)

  test "remaining never burns the same budget on a clipped first hit":
    let dir=temp / "long-hit"
    createDir(dir)
    writeFile(dir / "long.nim","discard uniqueLine(" & "field123, ".repeat(25) & "0)\n")
    let e=newEngine(newWorkspace(dir,false,false,cache))
    let q= %*{"query":"uniqueLine","remaining":true,"max_tokens":40}
    for i in 0..2:
      let body=e.invoke("search_text",q).text
      check "max_tokens=" in body and "field123" notin body and tokenCount(body)<=40
    q["max_tokens"]= %400
    check "field123" in e.invoke("search_text",q).text
    check "No unseen" in e.invoke("search_text",q).text

  test "resume is local, validates changes and excludes queries and source bodies":
    let dir=temp / "progress"
    createDir(dir)
    let p=dir / "compute.nim"
    writeFile(p,"proc getBilling() = discard hiddenPayload()\n")
    proc session():Engine = newEngine(newWorkspace(dir,false,true,cache))
    let e=session()
    discard e.invoke("task_context",%*{"query":"getBilling secretPrompt","inspect":true})
    let record=readFile(e.project / "index" / "focus.json")
    check "secretPrompt" notin record and "hiddenPayload" notin record
    let q= %*{"resume":true}
    check "compute.nim:1" in session().invoke("project_brief",q).text
    writeFile(p,"proc getBilling() = discard newerPayload()\n")
    check "[changed" in session().invoke("project_brief",q).text
    expect ValueError: validate("project_brief",%*{"resume":true,"changes_only":true})
    discard e.prune("index",0)
    check "No saved" in session().invoke("project_brief",q).text
    e.controls.privateMode=true
    discard e.invoke("task_context",%*{"query":"getBilling","inspect":true})
    check not fileExists(e.project / "index" / "focus.json")
    expect ValueError: discard e.invoke("project_brief",q)

  test "check reports completed steps, preserves failures and stops before the next command":
    let dir=temp / "ordered-checks"
    createDir(dir)
    let e=newEngine(newWorkspace(dir,true,true,cache))
    expect ValueError: discard engine().runChecks(@["echo test"])
    expect ValueError: discard e.runChecks(@["echo bad > bad.txt"," "])
    check not fileExists(dir / "bad.txt")
    let success=e.runChecks(@["echo [OK] compact","echo [OK] second"])
    check success.code==0 and "[2/2]" in success.output and "1 [OK]" in success.output
    let failCmd=when defined(windows): "echo Error: broken & exit /b 7" else: "echo Error: broken && exit 7"
    let failed=e.runChecks(@["echo start",failCmd,"echo unwanted > bad.txt"])
    check failed.code==7 and "broken" in failed.output and not fileExists(dir / "bad.txt")
    check "broken" notin readFile(e.project / "index" / "checks.json")
    check "2/3" in e.invoke("project_brief",%*{"resume":true}).text

  test "Codex records separate cached input and never double count reasoning":
    let values= %*{"input_tokens":1500,"cached_input_tokens":1400,"output_tokens":77,"reasoning_output_tokens":33}
    let event= %*{"type":"event_msg","payload":{"type":"token_count","info":{"total_token_usage":values}}}
    let u=parseTotals($event)
    check u.found and u.uncached==100 and u.cached==1400 and u.output==77 and u.reasoning==33
    event["payload"]["info"]["total_token_usage"]["cached_input_tokens"]= %9000
    check not parseTotals($event).found
    check not parseTotals("{incomplete").found

  test "Codex lookup scopes projects and uses the last valid snapshot exactly once":
    let dir=temp / "local-codex"
    let today=now()
    let day=dir / "sessions" / today.format("yyyy") / today.format("MM") / today.format("dd")
    createDir(day)
    let tid="00000000-0000-0000-0000-123456789abc"
    let path=day / ("rollout-test-" & tid & ".jsonl")
    let meta= %*{"type":"session_meta","payload":{"id":tid,"cwd":root}}
    let event= %*{"type":"event_msg","payload":{"type":"token_count","info":{"total_token_usage":
      {"input_tokens":120,"cached_input_tokens":70,"output_tokens":80,"reasoning_output_tokens":10}}}}
    writeFile(path,$meta & "\n" & ($event & "\n").repeat(2) & "{\"partial\"")
    let e=engine()
    check e.codexUsage(dir,"").uncached==50
    let other=newEngine(newWorkspace(temp,false,false,cache))
    check not other.codexUsage(dir,"").found
    let chat=other.codexUsage(dir,tid)
    check chat.found and chat.active and chat.otherFolder and chat.cached==70
    check not e.codexUsage(dir,"../bad").found
    e.controls.privateMode=true
    check not e.codexUsage(dir,tid).found

suite "Targeted requests and local usage diagnostics":
  test "Vietnamese and English location queries return the exact signature without its body":
    let dir=temp / "intent"
    createDir(dir)
    writeFile(dir / "router.nim","proc assignTicket() =\n  discard sensitiveDetail()\n")
    for query in ["hàm assignTicket ở đâu?", "vi tri ham assignTicket", "where is assignTicket defined?"]:
      let e=newEngine(newWorkspace(dir,false,false,cache))
      let answer=e.invoke("task_context",%*{"query":query,"inspect":true}).text
      check "router.nim:1" in answer and "assignTicket" in answer and "sensitiveDetail" notin answer
      check tokenCount(answer)<40
    let e=newEngine(newWorkspace(dir,false,false,cache))
    check "sensitiveDetail" in e.invoke("task_context",%*{"query":"giải thích assignTicket"}).text

  test "two targets have two distinct usage samples with or without their bodies":
    let dir=temp / "two-targets"
    createDir(dir)
    writeFile(dir / "engine.nim","proc readItem() = discard bodyOne()\nproc saveItem() = discard bodyTwo()\n")
    writeFile(dir / "main.nim","readItem()\nsaveItem()\n")
    for query in ["ai gọi readItem và saveItem", "who calls readItem and saveItem", "readItem saveItem"]:
      let e=newEngine(newWorkspace(dir,false,false,cache))
      let body=e.invoke("task_context",%*{"query":query,"inspect":true}).text
      check "Uses of readItem" in body and "Uses of saveItem" in body
      check "main.nim:1" in body and "main.nim:2" in body
      check ("bodyOne" in body)==query.startsWith("readItem")
      check ("bodyTwo" in body)==query.startsWith("readItem")
    let e=newEngine(newWorkspace(dir,false,false,cache))
    check tokenCount(e.invoke("task_context",%*{"query":"ai gọi readItem và saveItem","max_tokens":40}).text)<=40

  test "caller lookup excludes homonymous variables, string contents and comments":
    let dir=temp / "caller-only"
    createDir(dir)
    writeFile(dir / "jobs.nim","proc batch() = discard\nlet batch = 7\nlet x = batch + 1 # batch()\necho \"batch()\"\nobj.batch (x)\ndiscard batch[int](1)\necho obj.batch\n")
    let e=newEngine(newWorkspace(dir,false,false,cache))
    let hits=e.invoke("task_context",%*{"query":"ai gọi batch"}).text
    check "jobs.nim:5" in hits and "jobs.nim:6" in hits and "jobs.nim:7" in hits
    for bad in ["jobs.nim:1","jobs.nim:2","jobs.nim:3","jobs.nim:4"]: check bad notin hits

  test "natural Vietnamese UI and statistics requests rank implementations":
    let dir=temp / "native-search"
    createDir(dir)
    writeFile(dir / "code.nim","type Token = int\nproc toolStats() = discard\nproc draw() = discard\nproc filterOutput() = discard\n")
    let e=newEngine(newWorkspace(dir,false,false,cache))
    for (q,marker) in [("vẽ giao diện cửa sổ","draw"),("thống kê token theo công cụ","toolStats"),("giam dung luong log","filterOutput")]:
      check marker in e.taskContext(q,".",1)

  test "diagnostic positions skip global search and honor workspace scope":
    let dir=temp / "jump"
    createDir(dir / "nested")
    writeFile(dir / "jump.nim",toSeq(1..20).mapIt("discard fn(" & $it & ")").join("\n"))
    for q in ["jump.nim:12:3","jump.nim(12, 3) Error: failure","jump.nim#L12"]:
      let e=newEngine(newWorkspace(dir,false,false,cache))
      let body=e.invoke("task_context",%*{"query":q}).text
      check "fn(12)" in body and "fn(1)" notin body and e.counts.analyzed==0
    let e=newEngine(newWorkspace(dir,false,false,cache))
    expect ValueError: discard e.taskContext("../jump.nim:12","nested",1)
    expect ValueError: discard e.taskContext("jump.nim:21",".",1)

  test "a long UTF-8 hit retains the needle and full retrieval restores both ends":
    let dir=temp / "wide"
    createDir(dir)
    let raw="discard \"BEGIN" & "đồ".repeat(300) & "TargetKey" & "ñ".repeat(330) & "END\""
    writeFile(dir / "wide.nim",raw)
    let e=newEngine(newWorkspace(dir,false,false,cache))
    let args= %*{"query":"targetkey","ignore_case":true}
    let part=e.invoke("search_text",args).text
    check validateUtf8(part) == -1 and "TargetKey" in part and "BEGIN" notin part
    args["remaining"]= %true
    check "No unseen" in e.invoke("search_text",args).text
    args.delete("remaining")
    args["force_full"]= %true
    check raw in e.invoke("search_text",args).text

  test "runner summaries survive quiet checks even after many warnings":
    for line in ["=== 217 passed in 0.48s ===","Tests: 63 passed, 63 total","Test Files  3 passed (3)",
                 "test result: ok. 17 passed","Tests run: 8, Failures: 0","Ran 12 tests in 0.01s",
                 "ok\tproject/pkg\t0.5s","7 passing (32ms)"]:
      check isTestSummary(line)
    check not isTestSummary("downloaded 1 package")
    let run=engine(true).runChecks(@["echo 217 passed in 0.48s"])
    check run.code==0 and "217 passed" in run.output

  test "rank completed turn deltas by new input and output, ignoring cache and incomplete records":
    proc event(kind:string):string =
      $(%*{"type":"event_msg","timestamp":"2027-01-01T12:45:30.123Z","payload":{"type":kind}}) & "\n"
    proc count(input,cached,output:int):string =
      $(%*{"type":"event_msg","payload":{"type":"token_count","info":{"total_token_usage":{
        "input_tokens":input,"cached_input_tokens":cached,"output_tokens":output}}}}) & "\n"
    let start=event("task_started")
    let finish=event("task_complete")
    let data=start & count(1000,990,10) & finish & start & count(1100,1000,80) & finish &
      start & count(2000,1000,90) & event("turn_aborted") & start & count(4000,1200,900)
    let top=rankRecent(data,true)
    require top.len==2
    check top[0].uncached==90 and top[0].output==70 and top[0].cached==10
    check top[1].uncached==10 and top[1].output==10
    check rankRecent(data,false).len==1
    check rankRecent(count(100,70,30) & start & count(10,5,2) & finish,true).len==0

suite "Reusing delivered source without dropping unseen content":
  test "partial ranges share coverage across tool calls, versions and clients":
    let dir=temp / "coverage"
    createDir(dir)
    let file=dir / "partial.nim"
    let raw=toSeq(1..45).mapIt("discard call" & $it & "(1234, 5678, 9900)").join("\n")
    writeFile(file,raw)
    proc fresh():Engine=newEngine(newWorkspace(dir,false,false,cache))
    let e=fresh()
    let q= %*{"file_path":"partial.nim","ranges":"2-20,33-39"}
    discard e.readSmart("partial.nim",4,18)
    let delta=e.invoke("read_view",q).text
    check "[CACHED] 4-18" in delta and "call16(" notin delta
    for n in [2,3,19,20,33,39]: check "call" & $n & "(" in delta
    check "call25(" notin delta and "call25(" in e.readSmart("partial.nim",25,25)
    check "[CACHED]" in e.invoke("read_view",q).text
    check "call16(" in fresh().invoke("read_view",q).text
    q["force_full"]= %true
    check "call16(" in e.invoke("read_view",q).text
    q.delete("force_full")
    writeFile(file,raw.replace("call16","callXX"))
    let changed=e.invoke("read_view",q).text
    check "callXX" in changed and "[CACHED]" notin changed

  test "a clipped alternative may not mark missing rows as seen":
    let dir=temp / "clipped-overlap"
    createDir(dir)
    writeFile(dir/"rows.nim",toSeq(1..120).mapIt("echo \"unique" & $it & " content along the way\"").join("\n"))
    let e=newEngine(newWorkspace(dir,false,false,cache))
    discard e.readSmart("rows.nim",1,10)
    let first=e.invoke("read_view",%*{"file_path":"rows.nim","ranges":"1-20,90-100","max_tokens":45}).text
    check tokenCount(first)<=45
    check "unique100" in e.readSmart("rows.nim",100,100)

  test "discovery and definitions can share a partial body and preserve formatting":
    let dir=temp / "definition-reuse"
    createDir(dir)
    let code="proc updateBalance() =\n" & toSeq(1..17).mapIt("  discard account(" & $it & ", 100, 200)").join("\n")
    writeFile(dir/"bank.nim",code)
    for name in ["open_definition","symbol_context","task_context"]:
      let e=newEngine(newWorkspace(dir,false,false,cache))
      discard e.readSmart("bank.nim",1,10)
      let q=case name
            of "symbol_context": %*{"symbol_name":"updateBalance","include_body":true}
            of "task_context": %*{"query":"updateBalance","inspect":true}
            else: %*{"file_path":"bank.nim","symbol_name":"updateBalance"}
      let part=e.invoke(name,q).text
      check "[CACHED]" in part and "account(1," notin part
      for i in 10..17: check "  discard account(" & $i & "," in part
      q["force_full"]= %true
      check "account(1," in e.invoke(name,q).text

  test "project tree reuses only complete and current source inventories":
    let dir=temp / "map-and-tree"
    createDir(dir/"src")
    for i in 1..21: writeFile(dir/"src"/("name" & $i & ".nim"),"proc unit" & $i & "() = discard\n")
    writeFile(dir/"README.md","Help")
    proc fresh():Engine=newEngine(newWorkspace(dir,false,false,cache))
    let e=fresh()
    let brief=e.invoke("project_brief",%*{}).text
    for i in 1..21: check "name" & $i & ".nim" in brief
    let extra=e.invoke("list_paths",%*{}).text
    check "21 source paths" in extra and "README.md" in extra
    check "name10.nim" in e.invoke("list_paths",%*{"force_full":true}).text
    check "name10.nim" in fresh().invoke("list_paths",%*{}).text
    let limited=fresh()
    discard limited.invoke("project_brief",%*{"max_tokens":48})
    check "name10.nim" in limited.invoke("list_paths",%*{}).text
    removeFile(dir/"src"/"name2.nim")
    writeFile(dir/"src"/"replacement.nim","discard")
    let changed=e.invoke("list_paths",%*{}).text
    check "replacement.nim" in changed and "name2.nim" notin changed and "[CACHED]" notin changed

  test "repeated logs use content and option identity, builds stay visible":
    let e=engine()
    let raw="Error: unable to read the build manifest\n  at source.nim:1\n"
    let args= %*{"raw_output":raw}
    check "manifest" in e.invoke("condense_log",args).text
    check "[CACHED]" in e.invoke("condense_log",args).text
    args["force_full"]= %true
    check "manifest" in e.invoke("condense_log",args).text
    args.delete("force_full")
    args["raw_output"]= %raw.replace("manifest","document")
    check "document" in e.invoke("condense_log",args).text
    args["focus"]= %true
    check "document" in e.invoke("condense_log",args).text
    for i in 0..1: check "manifest" in e.commandOutput(raw,1)

suite "Local dashboard":
  test "relaunch reclaims the same port for a different project with an open client":
    let exe = getAppDir() / addFileExt("lyracore", ExeExt)
    let old = startProcess(exe,args = ["ui","0","--root",root],options={poDaemon})
    defer:
      if old.running: old.terminate()
      old.close()
    let url = old.outputStream.readLine().splitWhitespace[1]
    let port = url.split(':')[2].strip(chars={'/'})
    let previous = newHttpClient(timeout=3000)
    defer: previous.close()
    check parseJson(previous.getContent(url & "api/status"))["project"].getStr == root.lastPathPart
    let other = temp / "other workspace"
    createDir(other)
    let fresh = startProcess(exe,args = ["web",port,"--root",other],options={poDaemon,poStdErrToStdOut})
    defer:
      if fresh.running: fresh.terminate()
      fresh.close()
    let started = fresh.outputStream.readLine()
    require url in started
    check old.waitForExit(4000) == 0
    let client = newHttpClient(timeout=3000)
    defer: client.close()
    check parseJson(client.getContent(url & "api/status"))["project"].getStr == other.lastPathPart
    let last = startProcess(exe,args = ["ui","--port",port,"--once","--root",root],options={poDaemon,poStdErrToStdOut})
    defer:
      if last.running: last.terminate()
      last.close()
    require url in last.outputStream.readLine()
    check fresh.waitForExit(4000) == 0
    let finalClient = newHttpClient(timeout=3000)
    defer: finalClient.close()
    check parseJson(finalClient.getContent(url & "api/status"))["project"].getStr == root.lastPathPart
    check last.waitForExit(4000) == 0

  test "a foreign listener keeps its port and receives no shutdown request":
    let foreign = net.newSocket()
    defer: foreign.close()
    foreign.bindAddr(net.Port(0), "127.0.0.1")
    foreign.listen()
    let port = foreign.getLocalAddr()[1]
    let exe = getAppDir() / addFileExt("lyracore", ExeExt)
    let child = startProcess(exe,args = ["web",$port,"--root",root],options={poDaemon,poStdErrToStdOut})
    defer:
      if child.running: child.terminate()
      child.close()
    check child.waitForExit(5000) == 1
    check "lyracore ui" in child.outputStream.readLine()
    check foreign.getLocalAddr()[1] == port
  test "renders metrics, denies other origins and cannot change settings":
    proc request(path: string, verb = HttpGet, origin = ""): (HttpCode, string) =
      let exe = getAppDir() / addFileExt("lyracore", ExeExt)
      let p = startProcess(exe,args = ["ui","0","--once","--root",root],options={poDaemon})
      defer: p.close()
      let url = p.outputStream.readLine().splitWhitespace[1]
      let client = newHttpClient(timeout=3000)
      defer: client.close()
      if origin.len > 0: client.headers["Origin"] = origin
      let res = client.request(url & path,httpMethod=verb)
      result = (res.code,res.body)
      check p.waitForExit(6000) == 0
    check "Theo dõi cục bộ" in request("")[1]
    check "Token đã tiết kiệm" in request("")[1]
    check "Byte đã tiết kiệm" in request("?unit=bytes")[1]
    let json = parseJson(request("api/status")[1])
    check json["project"].getStr == "project with spaces"
    check json["version"].getStr == Version
    check json["estimated"].getBool == (json["metrics"]["tokenSamples"].getInt==0)
    check json["tokens"].hasKey("saved")
    check request("other")[0] == Http404
    check request("",HttpPost)[0] == Http405
    check request("",origin="https://example.org")[0] == Http403

suite "Desktop controls and client setup":
  test "show only new calls and keep the last server metadata separate":
    let e=newEngine(newWorkspace(root,false,false,temp / "scope"))
    e.noteMcpCall("read_view",false,321)
    let first=e.totals()
    check first.lastVersion==Version and first.lastReplyBytes==321
    check first.since(first).lastTool.len==0
    e.noteMcpCall("symbol_context",false,440)
    let after=e.totals()
    let delta=after.since(first)
    check after.measuredCalls==2 and after.mcpBytes==761
    check delta.lastReplyBytes==440 and delta.measuredCalls==1 and delta.mcpBytes==440
    check delta.mcpCalls==1 and delta.lastVersion==Version
    check first.since(after).mcpCalls==1
    check e.prune("stats",0)>0
  when defined(windows):
    test "log preview is transient and separate from project counters":
      var panel:App
      panel.jump(View.filterView)
      panel.prepareLog("CC: build.nim\n".repeat(100) & "Error: check\n",true)
      check panel.log.raw.len>panel.log.filtered.len and "check" in panel.log.filtered
      check panel.stats.inputBytes==0 and panel.stats.logOut==0
      panel.jump(View.home)
      check panel.log.raw.len==0 and panel.log.filtered.len==0

  when defined(windows):
    test "English default, migration and Vietnamese number formatting":
      let prior=decodePrefs(%*{"last":"repo","reduceMotion":true,"minimizeToTray":false})
      check prior.last=="repo" and prior.reduceMotion and not prior.useVietnamese
      check not vietnamese and number(12345)=="12,345"
      check ClientNames[ord(generic)]=="Other MCP"
      vietnamese=decodePrefs(%*{"useVietnamese":true}).useVietnamese
      check number(12345)=="12.345" and ClientNames[ord(generic)]=="MCP khác"
      vietnamese=false
  test "local pause, soft restart and private counters work in an open MCP session":
    let e = newEngine(newWorkspace(root,false,true,temp / "desktop"))
    let message = %*{"jsonrpc":"2.0","id":1,"method":"tools/call","params":{
      "name":"read_view","arguments":{"file_path":"book.txt","start_line":1,"end_line":20}}}
    let one=e.dispatch(message)
    check not one["result"]["isError"].getBool
    check "[CACHED]" in e.dispatch(message)["result"]["content"][0]["text"].getStr
    var changed = Controls(paused:true)
    e.setControls(changed)
    check e.dispatch(message)["result"]["isError"].getBool
    check e.totals().mcpCalls == 2
    changed.paused=false
    changed.reload=revision()
    e.setControls(changed)
    check one == e.dispatch(message)
    check e.totals().mcpCalls == 3
    changed.privateMode=true
    e.setControls(changed)
    let privateReply=e.dispatch(message)
    check not privateReply["result"]["isError"].getBool
    discard e.indexFile("hello.nim",source)
    check not dirExists(e.project / "index")
    check e.totals().mcpCalls == 3
    changed.privateMode=false
    e.setControls(changed)
    discard e.dispatch(message)
    check e.totals().mcpCalls == 4
    changed.reset=revision()
    e.setControls(changed)
    discard e.prune("stats",0)
    discard e.dispatch(message)
    check e.totals().mcpCalls == 1
    check newEngine(newWorkspace(root,false,false,temp / "separate")).readControls()==Controls()
  test "stdio client profiles support spaces and keep other registrations":
    let dir=temp / "client foo"
    let exe=getAppDir() / "lyracore.exe"
    for client in [clients.cursor,clients.vscode,clients.claudeCode]:
      let file=client.configFile(dir)
      let name=if client==clients.vscode:"servers" else:"mcpServers"
      let initial = %*{"custom":true}
      initial[name]= %*{"test":{"command":"other"}}
      atomicWrite(file,pretty(initial))
      check client.updateConfig(dir,exe)
      let data=parseJson(readFile(file))
      check data[name]["test"]==initial[name]["test"]
      check data[name]["lyracore"]["args"] == %*["mcp","--root",dir]
      check data[name]["lyracore"]["command"].getStr==exe
      check not client.updateConfig(dir,exe)
      expect ValueError: discard client.updateConfig(dir,"different.exe")
      check client.updateConfig(dir,exe,true)
      check parseJson(readFile(file)) == initial
    check clients.claudeDesktop.settings(dir,exe)["mcpServers"].hasKey("lyracore")
    check clients.generic.settings(dir,exe)["mcpServers"]["lyracore"]["args"].len == 3
  test "nonstandard client files remain untouched":
    let dir=temp / "manual"
    let path=clients.vscode.configFile(dir)
    for text in ["{ broken", "{ /* keep comment */ }", """{"v":1,"v":2}"""]:
      atomicWrite(path,text)
      expect ValueError: discard clients.vscode.updateConfig(dir,"app")
      check readFile(path)==text

suite "MCP protocol":
  let e = engine()
  test "only tool calls count as MCP use, with no argument logging":
    let tracker = engine()
    let previous = tracker.totals().mcpCalls
    discard tracker.dispatch(%*{"jsonrpc":"2.0","id":10,"method":"tools/list"})
    discard tracker.invoke("list_paths", %*{})
    check tracker.totals().mcpCalls == previous
    let good = tracker.dispatch(%*{"jsonrpc":"2.0","id":11,"method":"tools/call",
      "params":{"name":"search_text","arguments":{"query":"PrivateQuery_4258"}}})
    check not good["result"]["isError"].getBool
    check tracker.counts.lastTool == "search_text"
    for file in walkFiles(tracker.project / "stats" / "*.json"):
      check "PrivateQuery_4258" notin readFile(file)
    discard tracker.dispatch(%*{"jsonrpc":"2.0","id":12,"method":"tools/call",
      "params":{"name":"read_view","arguments":{"file_path":"missing-file"}}})
    check tracker.totals().mcpCalls == previous + 2
    check tracker.counts.mcpErrors == 1
    check tracker.counts.lastTool == "read_view"
    check tracker.counts.lastMcpAt > 0
  test "older counter data remains readable":
    let tracker = engine()
    let before = tracker.totals()
    atomicWrite(tracker.project / "stats" / "older.json", """{"reads":17,"hits":9}""")
    check tracker.totals().reads == before.reads + 17
    check tracker.totals().hits == before.hits + 9
    check tracker.totals().mcpCalls == before.mcpCalls
  test "negotiation, notifications, malformed messages and recovery":
    for version in Protocols:
      let req = %*{"jsonrpc":"2.0","id":"client","method":"initialize","params":{"protocolVersion":version}}
      let res = e.dispatch(req)
      check res["result"]["protocolVersion"].getStr == version
      check res["id"].getStr == "client"
    check e.handle("""{"jsonrpc":"2.0","method":"notifications/initialized"}""") == ""
    check parseJson(e.handle("{"))["error"]["code"].getInt == -32700
    check e.dispatch(%*{"jsonrpc":"2.0","id":1,"method":"invalid"})["error"]["code"].getInt == -32601
    check e.dispatch(%*{"jsonrpc":"2.0","id":1,"method":"ping"})["result"].kind == JObject
  test "catalog only advertises permitted operations":
    check publicCatalog(false).len == 13
    check publicCatalog(true).len == 14
    check publicCatalog(false).getElems.allIt(it["name"].getStr != "run_task")
    for descriptor in publicCatalog(true):
      check descriptor["inputSchema"]["properties"].kind == JObject
  test "validation and operational failures":
    for a in [%*{},%*{"file_path":"x","start_line": -1},%*{"file_path":false},
              %*{"file_path":"x","bad":1}]:
      expect ValueError: validate("read_view",a)
    let res = e.dispatch(%*{"jsonrpc":"2.0","id":1,"method":"tools/call","params":{
      "name":"run_task","arguments":{"command":"echo fail"}}})
    check res["result"]["isError"].getBool
  test "native resource addresses and prompt":
    for uri in ["lyracore://stats","lyracore://config","lyracore://guide"]:
      let res = e.dispatch(%*{"jsonrpc":"2.0","id":1,"method":"resources/read","params":{"uri":uri}})
      check res["result"]["contents"][0]["text"].getStr.len > 0
    let res = e.dispatch(%*{"jsonrpc":"2.0","id":1,"method":"prompts/get","params":{
      "name":"plan_change","arguments":{"task_description":"fix it"}}})
    check "fix it" in res["result"]["messages"][0]["content"]["text"].getStr
  test "real MCP process over stdio, including every tool":
    let exe = getAppDir() / addFileExt("lyracore", ExeExt)
    let server = startProcess(exe,args = ["mcp","--root",root,"--allow-run"],options={poDaemon})
    defer: server.close()
    let tx = server.inputStream
    let rx = server.outputStream
    proc rpc(action:string,params: JsonNode):JsonNode =
      tx.writeLine($(%*{"jsonrpc":"2.0","id":42,"method":action,"params":params}))
      tx.flush()
      let line = rx.readLine()
      if line.len == 0: raise newException(IOError,"Missing MCP reply")
      let response = parseJson(line)
      check response["id"].getInt == 42
      check "error" notin response
      response["result"]
    check rpc("initialize",%*{"protocolVersion":"2025-11-25","clientInfo":{"name":"Cursor"}})["serverInfo"]["name"].getStr == "lyracore"
    when defined(windows):
      let local=newEngine(newWorkspace(root))
      check connected(local.project,1)
    tx.writeLine("""{"jsonrpc":"2.0","method":"notifications/initialized"}""")
    let discovered = rpc("tools/list",%*{})["tools"]
    check discovered.len == 14
    for t in discovered:
      let name = t["name"].getStr
      let args = case name
        of "read_view","outline_file": %*{"file_path":"lib.py"}
        of "open_definition": %*{"file_path":"lib.py","symbol_name":"greet"}
        of "locate_name","search_text","task_context": %*{"query":"greet"}
        of "trace_name","symbol_context": %*{"symbol_name":"greet"}
        of "batch_context": %*{"calls":[{"name":"list_paths","arguments":{}},
          {"name":"locate_name","arguments":{"query":"greet"}}]}
        of "run_task": %*{"command":"echo ready"}
        of "condense_log": %*{"raw_output":"Error: test"}
        else: %*{}
      let res = rpc("tools/call",%*{"name":name,"arguments":args})
      check res["content"][0]["text"].getStr.len > 0
      check not res["isError"].getBool
    tx.close()
    check server.waitForExit(4000) == 0
    when defined(windows): check not connected(local.project,1)

if temp.parentDir.normalizedPath == getTempDir().normalizedPath and temp.lastPathPart.startsWith("lyra-tests-"):
  removeDir(temp)
