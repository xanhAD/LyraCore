import ../app/language
import std/[os, strutils, times, jsonutils]
import ../engine/[workspace,state,sessions,tokenizer]
import ../app/[integration,clients,hooks,usage]
import ../app/terminal
import native

type
  View* = enum home,activity,filterView,connections,projects,preferences,privacy
  Action* = enum
    none,overview,events,cleaner,apps,projectsNav,options,security,choose,swap,play,restart,refresh,
    units,statsSwitch,memorySwitch,compactSwitch,motionSwitch,traySwitch,loginSwitch,forget,
    clearStats,clearCache,copyConfig,copyCommand,integrate,unlink,hideWindow,
    client0,client1,client2,client3,client4,client5,connectNow,openActivity,dataOptions,englishUI,vietnameseUI,
    scopeAll,scopeNow,openFilter,pasteInside,pasteLog,copyLog,discardLog,focusLogSwitch,
    lightSwitch,autoSwitch,hookSwitch,breakdownTab,dayPeriod,weekPeriod,monthPeriod,toolPeriod,codexPeriod,semanticSwitch,moreTools,
    project0,project1,project2,project3,project4,project5,remove0,remove1,remove2,remove3,remove4,remove5,
    row0,row1,row2,row3,row4,row5
  Zone* = object
    id*:Action
    x*,y*,w*,h*:int
  Entry* = object
    stamp*:int64
    tool*:string
    calls*:int64
    errors*,replyBytes*:int64
    measured*:bool
  LogBuffer* = object
    comparison*:Comparison
    raw*,filtered*:string
    preview*:seq[string]
    focus*:bool
  Prefs* = object
    last*:string
    folders*:seq[string]
    light*,autoUpdate*:bool
    reduceMotion*,minimizeToTray*,useVietnamese*:bool
  FolderInfo* = object
    available*:bool
    calls*:int64
    clients*:int
    stamp:Time
    path:string
  App* = object
    win*,icon*:H
    view*:View
    engine*:Engine
    prefs*:Prefs
    stats*,baseline*:Counts
    data*:ReportData
    codex*:CodexUsage
    appBase*:array[6,Counts]
    online*,configured*,hooked*:array[6,bool]
    servers*:array[6,ServerStatus]
    folders*:array[6,FolderInfo]
    period*,cpu*,ram*,toolPage*:int
    lastTime,lastCpu,checked:uint64
    hour:int64
    lastIndex:Time
    sinceOpen*:bool
    log*:LogBuffer
    selected*:Client
    recent*:seq[Entry]
    linked*:bool
    lastStats, lastOptions:Time
    bytes*,startup*,tray*,busy*,keyboard*,systemMotion*:bool
    hover*,pressed*,focus*,toggled*:Action
    zones*:seq[Zone]
    toast*:string
    toastAt*,animAt*,switchAt*,hoverAt*:uint64
    oldNav*:int
    width*,height*:int
    scale*:float

template titles*: untyped = [tr("Overview","Tổng quan"),tr("Activity","Hoạt động"),tr("Log filter","Lọc log"),tr("Connections","Kết nối"),tr("Projects","Dự án"),tr("Settings","Cài đặt"),tr("Privacy","Quyền riêng tư")]
proc sc*(app:App):bool = not app.prefs.reduceMotion and app.systemMotion
proc active*(app:App):bool = app.engine != nil
proc current*(app:App):string = (if app.active: app.engine.w.root else: "")
proc prefsFile():string = getCacheDir() / "lyracore" / "desktop.json"
proc cli*():string = getAppDir() / "lyracore.exe"

proc persist*(a:App) =
  if symlinkExists(prefsFile()): fail(tr("Invalid settings path.","Đường dẫn cài đặt không hợp lệ."))
  atomicWrite(prefsFile(), $toJson(a.prefs))

proc rememberFolder(p:var Prefs,path:string) =
  if path.len==0: return
  for i,item in p.folders:
    if cmpPaths(path,item)==0:
      p.folders.delete(i)
      break
  p.folders.insert(path)
  if p.folders.len>6: p.folders.setLen(6)

proc decodePrefs*(data:JsonNode):Prefs =
  # Upgrades from the original UI retain the project and use English by default.
  result.last=data{"last"}.getStr
  result.light=data{"light"}.getBool
  result.autoUpdate=data{"autoUpdate"}.getBool
  let folders=data{"folders"}.getElems
  for i in countdown(min(folders.len,6)-1,0): result.rememberFolder(folders[i].getStr)
  result.rememberFolder(result.last)
  result.reduceMotion=data{"reduceMotion"}.getBool
  result.minimizeToTray=data{"minimizeToTray"}.getBool
  result.useVietnamese=data{"useVietnamese"}.getBool

proc readPrefs*():Prefs =
  try:
    if fileExists(prefsFile()) and not symlinkExists(prefsFile()):
      result=decodePrefs(parseJson(readText(prefsFile(),65536)))
  except CatchableError: discard

proc number*(n:int64):string =
  let s = $n
  for i,ch in s:
    if i>0 and (s.len-i) mod 3 == 0: result.add tr(",",".")
    result.add ch

proc whenCalled*(stamp:int64):string =
  if stamp==0: return tr("No calls yet","Chưa có lượt gọi")
  let localTime=fromUnix(stamp div 1000).local
  tr(localTime.format("MMM d  HH:mm:ss"),localTime.format("dd/MM  HH:mm:ss"))

proc visibleStats*(a:App):Counts =
  if a.sinceOpen: a.stats.since(a.baseline) else: a.stats

proc prepareLog*(a:var App,text:string,focus:bool) =
  if text.len==0: fail(tr("Copy a text log first.","Hãy sao chép log văn bản trước."))
  if text.len>2*1024*1024: fail(tr("Paste up to 2 MiB of text.","Chỉ nhận tối đa 2 MiB văn bản."))
  var buf=LogBuffer(raw:text,focus:focus,filtered:summarizeLog(text,focus=focus))
  buf.comparison=compareSizes(tokenCount(text),tokenCount(buf.filtered),true)
  for line in buf.filtered.splitLines:
    if line.len>0: buf.preview.add prefix(line,300)
    if buf.preview.len==8: break
  a.log=buf

proc wired*(a:App):bool
proc stamp(path:string):Time =
  try: result=getLastModificationTime(path)
  except OSError: discard

proc checkClients*(a:var App) =
  let selected=a.selected
  for c in Client:
    a.selected=c
    a.configured[ord(c)]=a.wired()
    if c in {codex,cursor,claudeCode} and a.active:
      a.hooked[ord(c)]=c.containsHook(a.current,cli())
  a.selected=selected
  a.linked=a.configured[ord(selected)]
  a.checked=GetTickCount64()

proc checkFolders*(a:var App):bool =
  for i,path in a.prefs.folders:
    let prev=a.folders[i]
    var info=FolderInfo(path:path)
    try:
      if localFolder(path) and dirExists(path):
        let e=if path==a.current:a.engine else:newEngine(newWorkspace(path))
        info.available=true
        info.stamp=stamp(e.project / "stats")
        info.calls=if prev.path==path and prev.stamp==info.stamp:prev.calls else:e.totals().mcpCalls
        for j in 0..5:
          if connected(e.project,j): inc info.clients
    except CatchableError: discard
    if info!=prev:
      result=true
      a.folders[i]=info

proc inspect*(a:var App,force=false):bool =
  result=resources(a.lastTime,a.lastCpu,a.cpu,a.ram)
  if a.view==projects and a.checkFolders(): result=true
  if not a.active: return
  for i in 0..5:
    let live=serverStatus(a.engine.project,i,Version)
    if a.servers[i]!=live:
      a.servers[i]=live
      a.online[i]=live!=stopped
      result=true
  if force or GetTickCount64()-a.checked>10000:
    let before=a.configured
    let hooksBefore=a.hooked
    a.checkClients()
    result=result or before!=a.configured or hooksBefore!=a.hooked
  let changed=stamp(a.engine.project / "stats")
  let options=stamp(a.engine.project / "controls.json")
  let index=stamp(a.engine.project / "index")
  let hour=getTime().toUnix div 3600
  if not force and changed==a.lastStats and options==a.lastOptions and index==a.lastIndex and a.hour==hour: return
  a.hour=hour
  a.lastIndex=index
  a.lastStats=changed
  a.lastOptions=options
  let before=a.engine.controls
  let next=a.engine.readControls()
  a.engine.controls=next
  if next.privateMode or next.paused: a.codex=CodexUsage()
  let report=a.engine.reportData()
  let c=report.total
  result=result or report!=a.data or before!=next
  a.data=report
  if c.mcpCalls<a.stats.mcpCalls or c.lastMcpAt<a.stats.lastMcpAt:
    a.recent.setLen(0)
    a.baseline=Counts()
    a.appBase=default(array[6,Counts])
  if c.lastMcpAt>0 and (c.lastMcpAt!=a.stats.lastMcpAt or c.mcpCalls!=a.stats.mcpCalls):
    let diff=if a.stats.lastMcpAt==0: 1'i64 else: max(1'i64,c.mcpCalls-a.stats.mcpCalls)
    let errors=if a.stats.lastMcpAt==0: -1'i64 else: max(0'i64,c.mcpErrors-a.stats.mcpErrors)
    a.recent.insert(Entry(stamp:c.lastMcpAt,tool:c.lastTool,calls:diff,errors:errors,replyBytes:c.lastReplyBytes,measured:c.lastVersion.len>0))
    if a.recent.len>8: a.recent.setLen(8)
  a.stats=c

proc selectProject*(a:var App,path:string,remember=true) =
  if not localFolder(path) or not dirExists(path): fail(tr("Choose a folder on a local drive.","Hãy chọn một thư mục trên ổ đĩa cục bộ."))
  let w=newWorkspace(path)
  if not localFolder(w.root): fail(tr("The project must be on a local drive.","Dự án cần nằm trên ổ đĩa cục bộ."))
  let e=newEngine(w)
  a.engine=e
  a.period=0
  a.codex=CodexUsage()
  a.toolPage=0
  a.log=LogBuffer()
  a.sinceOpen=false
  a.stats=Counts()
  a.recent.setLen(0)
  discard a.inspect(true)
  a.baseline=a.stats
  a.appBase=a.data.apps
  if remember:
    a.prefs.last=w.root
    a.prefs.rememberFolder(w.root)
    a.persist()

proc mark*(a:var App,value:string) =
  a.toast=value
  a.toastAt=GetTickCount64()

proc control*(a:var App,action:Action) =
  let e=a.engine
  var ctrl=e.readControls()
  case action
  of play:
    ctrl.paused=not ctrl.paused
    a.mark(if ctrl.paused: tr("MCP tools paused","Đã tạm dừng công cụ MCP") else: tr("MCP tools enabled","Đã cho phép công cụ MCP"))
  of restart:
    ctrl.reload=revision()
    ctrl.paused=false
    a.mark(tr("MCP will reload on the next request","MCP sẽ nạp lại khi có yêu cầu tiếp theo"))
  of statsSwitch:
    ctrl.privateMode=not ctrl.privateMode
    ctrl.reload=revision()
    a.mark(if ctrl.privateMode: tr("Stopped saving statistics and index data","Đã dừng ghi thống kê và chỉ mục") else: tr("Local statistics enabled","Đã bật ghi thống kê cục bộ"))
  of memorySwitch:
    if ctrl.privateMode:
      a.mark(tr("Enable local storage first","Hãy bật lưu cục bộ trước"))
      return
    e.remember(not ctrl.rememberIndex)
    discard a.inspect(true)
    a.mark(if e.remembers: tr("Index reuse enabled for this project","Đã bật ghi nhớ chỉ mục dự án")
           else: tr("Reuse off. Clear cache to remove saved entries.","Đã tắt. Chọn Dọn bộ nhớ để xóa chỉ mục cũ."))
    return
  of semanticSwitch:
    ctrl.semantic=not ctrl.semantic
    a.mark(if ctrl.semantic:tr("Local semantic ranking on","Đã bật tìm kiếm ngữ nghĩa cục bộ")
           else:tr("Local semantic ranking off","Đã tắt tìm kiếm ngữ nghĩa cục bộ"))
  of compactSwitch:
    e.w.setCompact(not e.w.compact)
    ctrl.reload=revision()
    a.mark(tr("Response settings saved","Đã lưu chế độ rút gọn cho dự án"))
  of clearStats:
    ctrl.reset=revision()
    e.setControls(ctrl)
    discard e.prune("stats",0)
    a.recent.setLen(0)
    a.mark(tr("Project statistics cleared","Đã xóa thống kê của dự án"))
  of clearCache:
    ctrl.reload=revision()
    discard e.prune("index",0)
    a.mark(tr("Index cleared. The cache will refresh on the next call.","Đã xóa chỉ mục. Bộ nhớ tạm sẽ được làm mới."))
  else: return
  if action!=clearStats: e.setControls(ctrl)
  discard a.inspect()

proc wired*(a:App):bool =
  if not a.active or a.selected==generic: return false
  try:
    if a.selected==codex:
      let path=a.current / "AGENTS.md"
      return fileExists(path) and not symlinkExists(path) and "<!-- lyracore:begin -->" in readText(path,MaxSource)
    let file=a.selected.configFile(a.current)
    if file.len==0 or not fileExists(file) or symlinkExists(file) or symlinkExists(file.parentDir): return
    let cfg=parseJson(readText(file,MaxSource))
    let key=if a.selected==vscode: "servers" else: "mcpServers"
    result = cfg{key,"lyracore"} == a.selected.settings(a.current,cli()){key,"lyracore"}
  except CatchableError: discard

proc install*(a:var App,remove:bool) =
  if not remove and not fileExists(cli()): fail(tr("Keep lyracore.exe next to LyraCore Desktop.exe.","Hãy đặt lyracore.exe cạnh LyraCore Desktop.exe."))
  case a.selected
  of codex:
    if remove: a.engine.w.rules(false)
    else: discard a.engine.w.setup(cli())
  of generic: return
  else: discard a.selected.updateConfig(a.current,cli(),remove)
  a.checkClients()
  a.mark(if remove: tr("Project configuration removed","Đã gỡ cấu hình của dự án") else: tr("Saved. Start a new session in your MCP client.","Đã lưu. Mở phiên mới trong ứng dụng MCP."))

proc hit*(a:App,x,y:int):Action =
  for z in a.zones:
    if x>=z.x and x<z.x+z.w and y>=z.y and y<z.y+z.h: return z.id

proc jump*(a:var App,v:View) =
  if a.view==filterView and v!=filterView: a.log=LogBuffer()
  if v!=activity and a.period==5:
    a.period=0
    a.codex=CodexUsage()
  a.oldNav=ord(a.view)
  a.view=v
  if v==connections: a.checkClients()
  if v==projects: discard a.checkFolders()
  a.hover=none
  a.focus=none
  a.animAt=GetTickCount64()

proc keys*(a:var App,forward:bool) =
  a.keyboard=true
  if a.zones.len==0: return
  var i=if forward: -1 else: 0
  for j,z in a.zones:
    if z.id==a.focus: i=j
  a.focus=a.zones[(i+a.zones.len+(if forward: 1 else: -1)) mod a.zones.len].id
