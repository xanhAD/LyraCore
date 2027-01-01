import std/[os, osproc, streams, strutils, times, monotimes, unicode]
import ../engine/[workspace, state, budget, progress, views, tokenizer]
when not defined(windows):
  import std/posix

proc cleanText(s: string): string =
  var i = 0
  while i < s.len:
    if s[i] == '\e' and i+1 < s.len and s[i+1] == '[':
      i += 2
      while i < s.len and s[i] notin {'@'..'~'}: inc i
    elif s[i] == '\e' and i+1 < s.len and s[i+1] == ']':
      i += 2
      while i < s.len and s[i] != '\a' and not s.continuesWith("\e\\", i): inc i
      if i < s.len and s[i] == '\e': inc i
    elif s[i] in {'\n','\t',' '..'\xff'}: result.add s[i]
    elif s[i] == '\r' and not s.continuesWith("\r\n", i): result.add '\n'
    inc i
  if validateUtf8(result) != -1:
    for c in result.mitems:
      if ord(c) >= 128: c = '?'

proc diagnostic(line:string):bool =
  let s=line.toLowerAscii
  "error" in s or "fail" in s or "panic" in s or "exception" in s or
    "traceback" in s or "warning" in s or "fatal" in s or "assert" in s or
    "mismatch" in s

proc focusLog(raw:string):string =
  ## Opt-in focus keeps the header, final summary and context around failures.
  if raw.len<=1600: return raw
  let lines=raw.splitLines
  var through=1
  var next=0
  var found=false
  for i,line in lines:
    if diagnostic(line):
      found=true
      through=max(through,i+5)
      let start=max(next,i-2)
      if start>next: result.add "[... " & $(start-next) & " lines omitted ...]\n"
      next=start
    if i>=lines.len-4 or i<=through:
      if next<i and next>through:
        result.add "[... " & $(i-next) & " lines omitted ...]\n"
        next=i
      while next<=i:
        result.add lines[next] & "\n"
        inc next
  if not found or result.len>=raw.len: result=raw

proc gitReport(raw:string):string =
  # Preserve every hunk, conflict, file path, user message and exit status.
  # Only collapse well-known Git boilerplate in human-readable reports.
  let rows=raw.splitLines
  let diff=raw.startsWith("diff --git ")
  let status=raw.startsWith("On branch ") or raw.startsWith("HEAD detached ")
  let history=raw.startsWith("commit ")
  if not (status or history or diff): return raw
  var skip=0
  for i,line in rows:
    if i<skip: continue
    if diff and line.startsWith("diff --git a/") and i+3<rows.len and
        rows[i+1].startsWith("index ") and rows[i+2].startsWith("--- a/") and
        rows[i+3].startsWith("+++ b/"):
      let name=rows[i+2][6..^1]
      if rows[i+3][6..^1]==name and line=="diff --git a/" & name & " b/" & name:
        result.add "diff " & name & "\n"
        skip=i+4
        continue
    if status and (line.startsWith("  (use \"git ") or line.startsWith("  (use 'git ")): continue
    if (history or status) and line.len==0: continue
    if history and line.startsWith("    "): result.add line[4..^1] & "\n"
    else: result.add line & "\n"
  if result.len==0 or result.len>=raw.len: result=raw

proc progressKey(line:string):string =
  # Collapse timestamped duplicates, retaining the first full timestamp.
  if line.len>13 and line[0]=='[' and line[3]==':' and line[6]==':' and line[9]==']' and
      line[1..2].allCharsInSet(Digits) and line[4..5].allCharsInSet(Digits) and
      line[7..8].allCharsInSet(Digits): return line[10..^1]
  line

proc summarizeLog*(text: string, mode = "auto", failed = false, compact = true,
                   focus = false): string =
  let raw = cleanText(text)
  if mode=="git":
    if compact and not failed and raw.len<=65536: return gitReport(raw)
    if raw.len<=65536: return raw
  let lines = raw.splitLines
  var previous = ""
  var repeats, noise, passed: int
  var context = 0
  template flushRepeats() =
    if repeats > 0:
      result.add "  [repeated " & $repeats & " times]\n"
      repeats = 0
  for line in lines:
    let lowered = strutils.strip(line).toLowerAscii
    let error = diagnostic(lowered)
    if error: context = 8
    if not failed and context == 0 and mode != "generic":
      let test = mode in ["auto","pytest","cargo","nim","npm"] and
        (lowered.startsWith("[ok] ") or lowered.endsWith(" ... ok") or
        " passed [" in lowered or lowered.startsWith("pass ") or lowered.startsWith("✓ ") or
        lowered.startsWith("--- pass: ") or
        (lowered.startsWith("test ") and lowered.endsWith(" ... passed")))
      let build = mode in ["auto","cargo","nim","npm","git"] and
        (lowered.startsWith("cc: ") or lowered.startsWith("compiling ") or
         lowered.startsWith("downloading ") or lowered.startsWith("checking ") or
         lowered.startsWith("receiving objects:") or lowered.startsWith("resolving deltas:") or
         lowered.startsWith("=== run ") or lowered.startsWith("building cxx object ") or lowered.startsWith("building c object ") or
         lowered.startsWith("[info] downloading from ") or lowered.startsWith("[info] downloaded from ") or
         lowered.startsWith("npm http "))
      if test or build:
        if test: inc passed
        inc noise
        continue
    if context > 0: dec context
    let key=if mode=="generic":line else:progressKey(line)
    if key == previous and not error and not failed:
      inc repeats
    else:
      flushRepeats()
      result.add line & "\n"
      previous = key
  flushRepeats()
  if noise > 0:
    result.add "[omitted " & $noise & " build/pass lines"
    if passed>0: result.add ", " & $passed & " passed"
    result.add "]\n"
  if not compact or result.len >= raw.len: result = raw
  if focus and compact: result=focusLog(result)
  if result.len > 65536 and compact:
    let focused=focusLog(result)
    if focused.len<result.len: result=focused
  if result.len > 65536:
    var pos = result.len - 32768
    while pos < result.len and (ord(result[pos]) and 0xc0) == 0x80: inc pos
    result = prefix(result,32768) & "\n[large log: middle omitted]\n" & result[pos..^1]

proc logPreview(text:string,limit:int,canRestore:bool):string =
  if text.fits(limit): return text
  let note=if canRestore:"\n[Log preview. Use force_full=true.]" else:"\n[Log preview. Rerun without filtering for full output.]"
  let rows=text.splitLines
  var pivot= -1
  for i,line in rows:
    if not diagnostic(line): continue
    let lower=line.toLowerAscii
    if pivot<0: pivot=i
    if "error" in lower or "fatal" in lower or "panic" in lower or "[failed]" in lower:
      pivot=i
      break
  if pivot<0:
    # Keep the last summary even on a very noisy successful build.
    var tail=rows.high
    while tail>0 and rows[tail].len==0: dec tail
    let last=rows[tail]
    if last.len<256 and (note & "\n" & last).fits(limit):
      return fitText(text,limit,note & "\n" & last)
    return fitText(text,limit,note)
  let slice=rows[pivot..min(rows.high,pivot+30)].join("\n")
  result=fitText(slice,limit,note)
  if result==slice:
    result=fitText(slice & note,limit,note)

proc filterOutput*(e: Engine, text: string, mode = "auto", failed = false, focus = false,
                   maxTokens=LogBudget, force=false, lead="", logKey=""): string =
  let compact=e.w.compact and not force
  let body=summarizeLog(text,mode,failed,compact,focus)
  result=lead & (if compact:logPreview(body,maxTokens,lead.len==0) else:body)
  # Only compare explicit, repeatable MCP log lookups. Never suppress the
  # result of a fresh build or retain log text in the session journal.
  if compact and logKey.len>0 and result.len<=MaxReply:
    let key="log/" & $(%*[logKey,mode,focus,maxTokens])
    let same=e.views.seenResult(key,text)
    if same and tokenCount(result)>tokenCount("[CACHED]"):
      result="[CACHED]"
      inc e.counts.hits
      inc e.counts.repeatedReads
  e.measure(text.len,result,logs,text)

proc commandOutput*(e:Engine,log:string,code:int,lead=""):string =
  ## Reduce build/test output at the process boundary, before transport.
  ## Apply diagnostic focus only to failed commands and recognizable build logs.
  var build=false
  var failures=false
  for line in log.splitLines:
    let s=strutils.strip(line).toLowerAscii
    if s.startsWith("cc: ") or s.startsWith("[ok] ") or s.startsWith("[suite]") or
        s.startsWith("compiling ") or s.startsWith("pass ") or
        s.startsWith("checking ") or s.startsWith("✓ "): build=true
    if s.startsWith("[failed]") or s.startsWith("error:") or " error " in s or
        "error:" in s or "traceback (" in s or "assertionerror" in s or
        s.startsWith("fatal:") or s.startsWith("panic:"): failures=true
    if build and failures: break
  # Unknown failures can contain the only useful diagnostic. Leave them intact.
  let protect=code!=0 and not failures
  result=e.filterOutput(log,failed=protect,focus=failures and (code!=0 or build),
    maxTokens=(if build or failures:LogBudget else:0),lead=lead)

proc available(p: Process): bool =
  when defined(windows): p.hasData
  else:
    var fd = TPollfd(fd:cint(p.outputHandle),events:POLLIN)
    poll(addr fd,1,0) > 0 and (fd.revents and POLLIN) != 0

proc stopTree(p: Process) =
  when defined(windows):
    let helper = getEnv("SystemRoot", "C:\\Windows") / "System32" / "taskkill.exe"
    if fileExists(helper):
      try:
        let killer = startProcess(helper, args = ["/PID", $p.processID, "/T", "/F"],
          options = {poDaemon,poStdErrToStdOut})
        discard killer.waitForExit(2000)
        killer.close()
      except OSError: discard
  else:
    if getpgid(Pid(p.processID)) == Pid(p.processID):
      discard posix.kill(Pid(-p.processID), SIGKILL)
  if p.running: p.kill()

proc isTestSummary*(line:string):bool =
  ## Accept runner totals, not a per-test progress marker or arbitrary log.
  let s=strutils.strip(line.toLowerAscii,chars={' ', '\t', '='})
  if s.len==0: return false
  if s.startsWith("test result:") or s.startsWith("tests:") or
     s.startsWith("test suites:") or s.startsWith("tests run:") or
     s.startsWith("[info] tests run:") or s.startsWith("passed!") or
     s.startsWith("failed!") or s.startsWith("total tests:") or
     s.startsWith("ran ") and " test" in s and " in " in s: return true
  if s.startsWith("ok\t") or (s.startsWith("ok ") and '\t' in s): return true
  if s.startsWith("tests ") or s.startsWith("test files ") or s.startsWith("suites "):
    return " passed" in s or " failed" in s or " skipped" in s
  if s[0] notin Digits: return false
  for tag in [" passed"," failed"," skipped"," xfailed"," deselected"," error"," pending"," passing"," failing"]:
    let at=s.find(tag)
    if at>0 and s[at-1] in Digits: return true

proc runSmart*(e: Engine, command: string, cwd = ".", timeout = 60,
               background = false, checkStep=""): tuple[output:string, code:int] =
  if not e.w.allowRun: fail("Shell disabled. Start the trusted server with --allow-run")
  if command.len == 0 or '\0' in command: fail("Invalid command")
  let dir = e.w.resolve(cwd,true)
  when defined(windows):
    let shell = getEnv("SystemRoot", "C:\\Windows") / "System32" / "cmd.exe"
    let script = if background: "(" & command & ") >NUL 2>&1 <NUL" else: command
    let p = startProcess(quoteShell(shell) & " /d /s /c \"" & script & "\"",
      workingDir=dir, options={poDaemon,poStdErrToStdOut,poEvalCommand})
  else:
    let script = if background: "exec >/dev/null 2>&1 </dev/null\n" & command else: command
    let p = startProcess("/bin/sh", workingDir=dir, args=["-c", script],
      options={poDaemon,poStdErrToStdOut})
  defer: p.close()
  p.inputStream.close()
  if background: return ("Background PID " & $p.processID, 0)
  let deadline = getMonoTime() + initDuration(seconds=timeout)
  var buf = newString(16384)
  var log, tail: string
  var total: int
  let channel = p.outputStream
  const cap = 1024*1024
  while true:
    if timeout>0 and getMonoTime() >= deadline:
      p.stopTree()
      result.code = 124
      break
    if p.available():
      let n = channel.readData(addr buf[0],buf.len)
      if n > 0:
        total += n
        let keep = min(n, cap-log.len)
        if keep > 0: log.add buf[0..<keep]
        if n > keep: tail.add buf[keep..<n]
        if tail.len > cap*2: tail = tail[^cap..^1]
        continue
    if not p.running:
      if p.available(): continue
      result.code = p.waitForExit()
      break
    sleep(5)
  if total > 2*cap: log.add "\n[capture limit reached]\n"
  log.add tail[max(0,tail.len-cap)..^1]
  let lead=(if result.code==124:"[timeout] " else:"") & "[exit " & $result.code & "]\n"
  if checkStep.len>0:
    let header="[" & checkStep & "] "
    if result.code!=0:
      result.output=e.filterOutput(log,failed=true,focus=true,maxTokens=LogBudget,lead=header & lead)
    else:
      var tests=0
      var notes,summaries:seq[string]
      for line in log.splitLines:
        let item=strutils.strip(cleanText(line))
        let lower=item.toLowerAscii
        if lower.startsWith("[ok] "): inc tests
        if isTestSummary(item):
          let summary=capped(item,240)
          if summary notin summaries:
            if summaries.len>=4: summaries.delete(0)
            summaries.add summary
        elif (lower.startsWith("[failed]") or "warning:" in lower or "error:" in lower or
            " tests passed" in lower or " tests failed" in lower or " passed," in lower) and notes.len<5:
          notes.add capped(item,200)
      result.output=header & "exit 0"
      if tests>0: result.output.add " · " & $tests & " [OK]" & (if total>2*cap:" (partial)" else:"")
      if summaries.len>0: result.output.add "\n" & summaries.join("\n")
      if notes.len>0: result.output.add "\n" & notes.join("\n")
      e.measure(log.len,result.output,logs,log)
    return
  if command.startsWith("git ") or command.startsWith("\"git\" "):
    result.output=e.filterOutput(log,mode="git",failed=result.code!=0,maxTokens=0,lead=lead)
  else: result.output=e.commandOutput(log,result.code,lead)

proc runChecks*(e:Engine,commands:seq[string]):tuple[output:string,code:int] =
  # CLI only. Each shell gets exactly one explicitly provided command.
  if not e.w.allowRun: fail("Shell disabled")
  if commands.len notin 1..8: fail("Expected 1–8 quoted commands")
  for command in commands:
    if command.len>32768 or strutils.strip(command).len==0 or '\0' in command: fail("Invalid check command")
  var done=0
  for i,command in commands:
    let step=e.runSmart(command,timeout=600,checkStep= $(i+1) & "/" & $commands.len)
    inc done
    if i>0: result.output.add '\n'
    result.output.add step.output
    result.code=step.code
    if step.code!=0: break
  e.saveChecks(done,commands.len,result.code)
  e.saveStats()
