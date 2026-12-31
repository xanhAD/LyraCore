## A read-only loopback dashboard. All rendering is done by Nim.
import std/[asynchttpserver, asyncdispatch, strutils, os, jsonutils, times]
import ../engine/[workspace, state]

proc escape(s: string): string =
  s.multiReplace(("&","&amp;"),("<","&lt;"),(">","&gt;"),("\"","&quot;"))

const style = """
:root{--ink:#172c27;--muted:#566b64;--line:#dee6e1;--green:#087657;--mint:#83efbe;--sheet:#fff}
*{box-sizing:border-box}body{margin:0;color:var(--ink);background:#f4f7f5;font:14px/1.5 "Segoe UI",system-ui,sans-serif;font-variant-numeric:tabular-nums}
main,header{width:min(1100px,92%);margin:auto}nav,.card{background:var(--sheet);border:1px solid var(--line)}
nav{border-width:0 0 1px}header,.row,.pair,.brand,.live,.tabs,.unit,.label,footer{display:flex;align-items:center}
header,.row,.pair,footer{justify-content:space-between;gap:14px}header{height:70px}
.brand{font-size:21px;font-weight:700;letter-spacing:-.8px;gap:9px}.brand svg{width:31px;height:33px}
.folder{display:flex;align-items:center;gap:8px;border-left:1px solid var(--line);margin-left:11px;padding-left:19px;font-size:14px;font-weight:500;color:var(--muted);letter-spacing:0}
.folder span{white-space:nowrap;overflow:hidden;text-overflow:ellipsis;max-width:32vw}
.live{gap:9px;font-size:13px;color:var(--muted)}.live i{width:8px;height:8px;border-radius:100%;background:#0caa72;box-shadow:0 0 0 4px #e1f7ec}
.live a{margin-left:10px;border:1px solid var(--line);border-radius:9px;padding:7px;background:#fff;display:flex;color:var(--ink)}
svg{width:18px;height:18px;flex:none}a{color:var(--green);text-decoration:none}a:hover{color:#0d9b70}
h1,h2,p{margin:0}h1{font-size:clamp(25px,3vw,32px);font-weight:650;letter-spacing:-1.1px}
h2{font-size:17px;letter-spacing:-.4px;font-weight:650}.title{margin:29px 0 19px}
.tabs{padding:4px;background:#e6ece8;border-radius:11px}.tabs a{font-size:13px;line-height:28px;color:var(--muted);padding:0 18px;border-radius:7px;font-weight:600}
.tabs [aria-current]{color:var(--ink);background:white;box-shadow:0 1px 4px #142e2320}
.hero{position:relative;overflow:hidden;display:grid;grid-template-columns:1fr 1fr;align-items:center;padding:32px 39px;border-radius:21px;background:linear-gradient(107deg,#0b392f,#103f35 55%,#135043);color:#fff}
.wave{position:absolute;left:0;bottom:0;width:68%;height:100%;opacity:.17;pointer-events:none}
.mainstat,.chart{position:relative;min-width:0}.mainstat{padding-right:16px}.label{gap:9px;font-weight:500;font-size:15px}.label svg{color:var(--mint)}
.total{font-size:clamp(43px,6vw,68px);font-weight:600;letter-spacing:-.05em;line-height:1.19;margin:6px 0 12px;overflow-wrap:anywhere}
.unit{gap:10px;flex-wrap:wrap;font-size:13px;color:#c7e1d8}.saving,.more{display:inline-flex;align-items:center;border-radius:7px;background:#b8f7d4;color:#07553c;padding:3px 9px;font-size:14px;font-weight:650}.more{background:#ffddb9;color:#702c12}
.chart{border-left:1px solid #ffffff30;padding:3px 0 4px 10%}.chart .pair{color:#e0eee8}.chart b{font-size:17px;color:white;font-weight:600}
.track{height:11px;border-radius:10px;margin-top:9px;background:#ffffff1a;overflow:hidden}.track+.pair{margin-top:23px}.track i{display:block;background:#a6bfb9;height:100%;border-radius:10px}.track:last-child i{background:var(--mint)}
.metrics,.layout{display:grid;gap:16px;margin-top:16px}.metrics{grid-template-columns:repeat(4,1fr)}.card{min-width:0;border-radius:16px;box-shadow:0 1px 2px #1a3d301f}
.metrics .card{padding:19px 22px}.metrics .label{font-size:14px;color:var(--muted)}.metrics svg{color:var(--green)}
.metrics strong{display:block;font-size:30px;font-weight:600;letter-spacing:-1px;margin-top:4px;overflow-wrap:anywhere}
.layout{grid-template-columns:minmax(0,2.05fr) minmax(290px,1fr)}.layout .card{padding:22px 24px 18px}
table{border-collapse:collapse;width:100%;text-align:right;font-size:14px}th{text-align:inherit;font-weight:500;font-size:12px;color:var(--muted);padding:16px 0 10px}
th:first-child,td:first-child{text-align:left}td{border-top:1px solid #e9eeeb;padding:11px 0}td:last-child{color:var(--green);font-weight:600}
td.rise{color:#a74405}td.none{color:#8b9a95;font-weight:400}.data{overflow-x:auto}td+td,th+th{padding-left:12px;white-space:nowrap}
aside .pair{margin-top:15px;font-size:13px;color:var(--muted)}aside b{font-weight:600;color:var(--ink)}
.call{padding:12px 14px;background:#f3f7f5;border-radius:10px;margin-top:17px;font-size:12px;color:var(--muted)}
code{font:600 14px/1.6 Consolas,monospace;color:var(--green);display:block;overflow-wrap:anywhere;margin-top:3px}
footer{align-items:baseline;margin:18px 1px 32px;color:var(--muted);font-size:12px}footer p{max-width:775px}footer a{white-space:nowrap;font-weight:600}
@media(max-width:840px){.layout{grid-template-columns:1fr}.metrics{grid-template-columns:1fr 1fr}.hero{padding:27px}.chart{padding-left:7%}.metrics .card{padding:14px 18px}}
@media(max-width:620px){header{height:60px}.live span{display:none}.live a{margin-left:4px}.folder{margin-left:0;padding-left:9px}.folder svg{display:none}
.title{margin:20px 0 14px}.tabs a{padding:0 13px}.hero{grid-template-columns:1fr;padding:23px;gap:23px}.wave{width:100%;height:72%}.total{font-size:49px}
.chart{padding:16px 0 0;border-left:0;border-top:1px solid #ffffff30}.track+.pair{margin-top:14px}.metrics,.layout{gap:10px;margin-top:10px}
.metrics .label{font-size:12px;gap:6px}.metrics .card{padding:12px}.metrics strong{font-size:25px}.layout .card{padding:16px}
table{font-size:12px}th{font-size:11px}td+td,th+th{padding-left:6px}footer{flex-wrap:wrap}}
"""

proc number(n: int64): string =
  let s = $n
  for i, ch in s:
    if i > 0 and (s.len - i) mod 3 == 0: result.add '.'
    result.add ch

proc icon(path: string): string =
  """<svg aria-hidden="true" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.8" stroke-linecap="round" stroke-linejoin="round"><path d="""" &
    path & """"/></svg>"""

proc bar(label: string, n, scale: int64): string =
  let width = (100.0 * n.float / max(scale, 1).float).formatFloat(ffDecimal, 3)
  """<div class="pair"><span>""" & label & "</span><b>" & number(n) &
    """</b></div><div class="track"><i style="width:""" & width & """%"></i></div>"""

proc cell(label, path: string, n: int64): string =
  """<div class="card"><div class="label">""" & icon(path) & label &
    "</div><strong>" & number(n) & "</strong></div>"

proc page*(c: Counts, project: string, asBytes = false): string =
  let t = c.comparison(asBytes)
  let unit = if asBytes: "byte" else: "token"
  let scale = max(t.input, t.output)
  let active = """ aria-current="page""""
  let link = if asBytes: "/?unit=bytes" else: "/"
  result = """<!doctype html><html lang="vi"><head><meta charset="utf-8">
<title>LyraCore · """ & escape(project) & """</title>
<meta name="viewport" content="width=device-width,initial-scale=1">
<meta http-equiv="refresh" content="10">
<style>""" & style & """</style></head><body><nav><header>
<div class="brand"><svg viewBox="0 0 36 36" aria-hidden="true">
<path fill="#087657" d="M2 6 12 2v21l12 6-9 5-13-7Z"/>
<path fill="#17ae7e" d="m16 10 9-5v15l-9 5Z"/><path fill="#4dd9a4" d="m28 9 6-3v17l-6 4Z"/></svg>LyraCore
<div class="folder">""" & icon("M3 6a2 2 0 0 1 2-2h5l3 3h6a2 2 0 0 1 2 2v9a2 2 0 0 1-2 2H5a2 2 0 0 1-2-2Z") &
    "<span>" & escape(project) & """</span></div></div>
<div class="live"><i></i><span>Theo dõi cục bộ</span><a aria-label="Làm mới" title="Làm mới" href="""" & link &
    """">""" & icon("M21 4v6h-6M3 20v-6h6M5 8a8 8 0 0 1 13-2l3 4M19 16a8 8 0 0 1-13 2l-3-4") &
    """</a></div></header></nav><main><div class="row title"><h1>Tổng quan</h1>
<div class="tabs"><a href="/"""" & (if not asBytes: active else: "") &
    """>Token</a><a href="/?unit=bytes"""" & (if asBytes: active else: "") &
    """>Byte</a></div></div><section class="hero">
<svg class="wave" aria-hidden="true" preserveAspectRatio="none" viewBox="0 0 720 230" stroke="#75e3b5" fill="none" stroke-width=".8">"""
  for i in 0..19:
    result.add "<path d='M-10 " & $(184 + i*6) & "C230 " & $(355 - i*2) &
      " 334 " & $(34 + i*9) & " 492 " & $(152 + i*7) & "S694 175 760 246'/>"
  result.add """</svg><div class="mainstat"><div class="label">""" &
    icon("M3 5l7 7 4-4 7 9m-7 0h7v-7") & (if asBytes: "Byte" else: "Token") &
    """ đã tiết kiệm</div><div class="total">""" & number(t.saved) & """</div><div class="unit">"""
  if scale == 0:
    result.add "Chưa có dữ liệu. Hãy đọc tệp hoặc lọc log bằng LyraCore."
  elif t.extra > 0:
    result.add """<span class="more">Tăng """ & number(t.extra) & " " & unit & "</span>"
  else:
    result.add """<span class="saving">↓ """ & t.percentSaved.formatFloat(ffDecimal,1).replace('.',',') &
      "%</span>" & (if asBytes: "So với nội dung gốc" elif c.tokenSamples>0: "Theo o200k_base" else: "Ước tính trên toàn dự án")
  result.add """</div></div><div class="chart">""" & bar("Nội dung gốc",t.input,scale) &
    bar("LyraCore trả về",t.output,scale) & """</div></section><section class="metrics">""" &
    cell("Lượt gọi MCP","M2 12h5l3-8 4 16 3-8h5",c.mcpCalls) &
    cell("Lượt đọc tệp","M5 3h9l5 5v13H5ZM13 3v6h6M9 13h6M9 17h4",c.reads) &
    cell("Dùng lại nội dung","M4 9a8 8 0 1 1 0 6M4 3v6h6M12 8v5l3 2",c.hits) &
    cell("Bản so sánh","M6 4v16M3 7l3-3 3 3M18 20V4m-3 13 3 3 3-3",c.diffs) &
    """</section><section class="layout"><article class="card"><h2>Chi tiết theo thao tác</h2>
<div class="data"><table><thead><tr><th>Thao tác</th><th>Gốc</th><th>Trả về</th><th>Tiết kiệm</th></tr></thead><tbody>"""
  const names = ["Đọc tệp", "Trích mã", "Lọc log", "Chưa phân loại"]
  for i, row in c.breakdown(asBytes):
    let unused = row.input == 0 and row.output == 0
    if i == 3 and unused: continue
    result.add "<tr><td>" & names[i] & "</td>"
    if unused:
      result.add """<td class="none">—</td><td class="none">—</td><td class="none">—</td>"""
    else:
      result.add "<td>" & number(row.input) & "</td><td>" & number(row.output) & "</td>"
      if row.extra > 0: result.add """<td class="rise">−""" & number(row.extra) & "</td>"
      else: result.add "<td>" & number(row.saved) & "</td>"
    result.add "</tr>"
  result.add """</tbody></table></div></article><aside class="card"><h2>Hoạt động MCP</h2>
<div class="pair">Thành công<b>""" & number(max(0'i64,c.mcpCalls - c.mcpErrors)) &
    """</b></div><div class="pair">Gặp lỗi<b>""" & number(c.mcpErrors) &
    """</b></div><div class="call">Lần gọi gần nhất<code>""" & escape(if c.lastTool.len > 0: c.lastTool else: "—") & "</code>"
  if c.lastMcpAt > 0: result.add fromUnix(c.lastMcpAt div 1000).local.format("HH:mm:ss '·' dd/MM/yyyy")
  result.add """</div></aside></section><footer><p>"""
  if not asBytes:
    if c.tokenSamples>0:
      result.add "Đếm bằng o200k_base cho dữ liệu mới. Hạn mức AI được tính riêng. "
    else: result.add "Ước tính 1 token ≈ " & $BytesPerToken & " byte UTF-8. Số token tính phí tùy mô hình. "
  result.add "So sánh đoạn được yêu cầu, kết quả tra cứu hoặc log gốc với phần thực sự trả về. " &
    "Cập nhật mỗi 10 giây · " & now().format("HH:mm:ss") &
    """</p><a href="/api/status">Xem JSON ↗</a></footer></main></body></html>"""

proc status*(c: Counts, name: string): JsonNode =
  let rows = c.breakdown()
  var tools=newJObject()
  for i in c.rankedTools(): tools[ToolNames[i]]=toJson(c.tools[i])
  %*{"project":name, "version":Version, "metrics":toJson(c),"byTool":tools,
     "tokens":toJson(c.comparison()), "bytesPerToken":(if c.tokenSamples==0:BytesPerToken else:0),
     "tokenizer":(if c.tokenSamples>0:"o200k_base" else:"legacy"),"estimated":(c.tokenSamples==0), "tokensByAction":{"read":toJson(rows[0]),"extract":toJson(rows[1]),
     "log":toJson(rows[2]),"uncategorized":toJson(rows[3])}}

## Only two local LyraCore processes cooperate. No HTTP shutdown endpoint or PID lookup.
when defined(windows):
  from std/winlean import nil
  const PortBusy = winlean.WSAEADDRINUSE
  type StopSignal = winlean.Handle

  proc openEvent(access, inherit: int32, name: WideCString): winlean.Handle
    {.stdcall, dynlib: "kernel32", importc: "OpenEventW".}

  proc eventName(port: int): string = "Local\\LyraCore.Dashboard.Stop." & $port

  proc requestStop(port: int): bool =
    const EventModifyState = 0x0002'i32
    let handle = openEvent(EventModifyState, 0, newWideCString(eventName(port)))
    if handle == 0: return false
    defer: discard winlean.closeHandle(handle)
    winlean.setEvent(handle) != 0

  proc watchPort(port: int): StopSignal =
    var name = newWideCString(eventName(port))
    result = winlean.createEvent(nil, 0, 0, addr name[0])
    if result == 0: raiseOSError(osLastError())

  proc stopping(signal: StopSignal): bool =
    winlean.waitForSingleObject(signal, 0) == winlean.WAIT_OBJECT_0

  proc release(signal: StopSignal) = discard winlean.closeHandle(signal)
else:
  from std/posix import EADDRINUSE
  const PortBusy = EADDRINUSE
  type StopSignal = string

  proc marker(port: int): string =
    getCacheDir() / "lyracore" / "dashboard" / ($port & ".active")

  proc requestStop(port: int): bool =
    let path = marker(port)
    try:
      if not symlinkExists(path) and fileExists(path) and readText(path, 32) == "LyraCore web":
        return tryRemoveFile(path)
    except CatchableError: discard

  proc watchPort(port: int): StopSignal =
    result = marker(port)
    atomicWrite(result, "LyraCore web")

  proc stopping(signal: StopSignal): bool = not fileExists(signal)
  proc release(signal: StopSignal) = discard tryRemoveFile(signal)

proc startListener(server: AsyncHttpServer, port: int, automatic: bool) =
  var requested = false
  for attempt in 0..60:
    try:
      server.listen(Port(port), "127.0.0.1")
      return
    except OSError as err:
      # Windows can report WSAEACCES for a port held exclusively by another app.
      when defined(windows):
        if automatic and err.errorCode == 10013:
          server.close()
          break
      if port == 0 or err.errorCode != PortBusy: raise
      server.close() # listen allocates a new socket on every attempt
      # Signal only once. A third instance may be the new owner during retry.
      if not requested:
        requested = requestStop(port)
        if not requested and attempt >= 2: break
      sleep(50)
  if automatic:
    server.listen(Port(0), "127.0.0.1")
    stderr.writeLine("Port ", port, " is busy. Using a free port instead.")
  else:
    fail("Port " & $port & " is still in use. Try lyracore ui for a free port.")

proc dashboard*(e: Engine, port: int, once = false, automatic = false) =
  if port notin 0..65535: fail("Invalid port")
  let name = e.w.root.lastPathPart
  let server = newAsyncHttpServer(reuseAddr=not defined(windows),maxBody=1024)
  startListener(server, port, automatic)
  defer: server.close()
  let bound = server.getPort.uint16.int
  let signal = watchPort(bound)
  defer: signal.release()
  let host = "127.0.0.1:" & $bound
  let completed = newFuture[void]("dashboard.once")
  proc respondLocal(req: Request) {.async, gcsafe.} =
    let origin = req.headers.getOrDefault("Origin")
    if req.headers.getOrDefault("Host") != host or (origin.len > 0 and origin != "http://" & host):
      await req.respond(Http403,"Local access only")
      return
    if req.reqMethod != HttpGet:
      await req.respond(Http405,"Read only")
      return
    let headers = newHttpHeaders({"Cache-Control":"no-store","X-Content-Type-Options":"nosniff",
      "Referrer-Policy":"no-referrer","Cross-Origin-Resource-Policy":"same-origin",
      "Content-Security-Policy":"default-src 'none'; style-src 'unsafe-inline'; frame-ancestors 'none'"})
    case req.url.path
    of "/":
      headers["Content-Type"] = "text/html; charset=utf-8"
      await req.respond(Http200,page(e.totals(),name,req.url.query == "unit=bytes"),headers)
    of "/api/status":
      headers["Content-Type"] = "application/json"
      await req.respond(Http200,$status(e.totals(),name),headers)
    else: await req.respond(Http404,"Not found")
  proc handleOne(req: Request) {.async, gcsafe.} =
    try: await respondLocal(req)
    finally:
      if not completed.finished: completed.complete()
  echo "LyraCore  http://",host,"/  (Ctrl+C to stop)"
  stdout.flushFile()
  while true:
    let pending = if once: server.acceptRequest(handleOne)
                  else: server.acceptRequest(respondLocal)
    while not pending.finished:
      if signal.stopping(): return
      poll(100)
    pending.read()
    if once:
      discard waitFor completed.withTimeout(5000)
      return
