import std/[os, osproc, streams, strutils, times, monotimes, unicode]
import ../engine/[workspace, state, budget]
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

proc summarizeLog*(text: string, mode = "auto", failed = false, compact = true,
                   focus = false): string =
  let raw = cleanText(text)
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
        " passed [" in lowered or lowered.startsWith("pass ") or lowered.startsWith("✓ "))
      let build = mode in ["auto","cargo","nim","npm","git"] and
        (lowered.startsWith("cc: ") or lowered.startsWith("compiling ") or
         lowered.startsWith("downloading ") or lowered.startsWith("checking ") or
         lowered.startsWith("receiving objects:") or lowered.startsWith("resolving deltas:") or
         lowered.startsWith("npm http "))
      if test or build:
        if test: inc passed
        inc noise
        continue
    if context > 0: dec context
    if line == previous and not error and not failed:
      inc repeats
    else:
      flushRepeats()
      result.add line & "\n"
      previous = line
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
                   maxTokens=LogBudget, force=false, lead=""): string =
  let compact=e.w.compact and not force
  let body=summarizeLog(text,mode,failed,compact,focus)
  result=lead & (if compact:logPreview(body,maxTokens,lead.len==0) else:body)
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

proc runSmart*(e: Engine, command: string, cwd = ".", timeout = 60,
               background = false): tuple[output:string, code:int] =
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
  result.output=e.commandOutput(log,result.code,lead)
