import lyra/app/language
## LyraCore Desktop for Windows. Build with nimble desktop.
when not defined(windows): {.error:"LyraCore Desktop requires Windows".}
import std/[os, strutils, math, osproc]
import lyra/desktop/[native,paint,model,layout]
import lyra/engine/[workspace,state]
when defined(lyraPreview): import lyra/engine/sessions
import lyra/app/[clients,updates,hooks,usage]

var app:App
var taskbarCreated:U
const AppName = "LyraCore Desktop"
const Animation=1
const Monitor=2
const Dismiss=3

proc redraw() = InvalidateRect(app.win,nil,0)
proc animate() =
  if app.sc: SetTimer(app.win,Animation,16,nil)
  redraw()

proc alert(msg:string,ask=false):bool =
  let flags = if ask: 0x124'u32 else: 0x30'u32
  MessageBoxW(app.win,newWideCString(msg),newWideCString(AppName),flags)==6

var updater:Process
proc startUpdater() =
  if not app.prefs.autoUpdate or updater!=nil: return
  try:
    updater=startProcess(cli(),args=["update","--apply"],options={poDaemon,poStdErrToStdOut})
  except OSError:
    app.mark(tr("Unable to start updater","Không thể khởi động trình cập nhật"))

proc pollUpdater() =
  if updater==nil or updater.running: return
  let ok=updater.peekExitCode()==0
  updater.close()
  updater=nil
  if not app.prefs.autoUpdate: return
  var status=""
  if ok:
    try: status=parseJson(readText(updatePath(),4096)){"status"}.getStr
    except CatchableError: discard
  app.mark(if status.startsWith("installed "):tr("Update installed. Restart LyraCore and your AI app.","Đã cập nhật. Mở lại LyraCore và ứng dụng AI.")
           elif status=="current":tr("LyraCore is up to date","Bạn đang dùng phiên bản mới nhất")
           else:tr("Could not update from GitHub","Không thể cập nhật từ GitHub"))
  SetTimer(app.win,Dismiss,6000,nil)
  animate()

proc caption() =
  var darkMode=int32(not app.prefs.light)
  var titleColor=if app.prefs.light:0x00ffffff'i32 else:0x001c1914'i32
  DwmSetWindowAttribute(app.win,20,addr darkMode,4)
  DwmSetWindowAttribute(app.win,35,addr titleColor,4)

proc show() =
  if app.tray:
    discard notify(app.win,app.icon,false)
    app.tray=false
  ShowWindow(app.win,9)
  SetForegroundWindow(app.win)
  SetTimer(app.win,Monitor,2000,nil)
  discard app.inspect()
  app.animAt=GetTickCount64()
  animate()

proc hide() =
  if not app.tray and notify(app.win,app.icon,true):
    app.tray=true
    KillTimer(app.win,Monitor)
    KillTimer(app.win,Animation)
    ShowWindow(app.win,0)

proc trayMenu() =
  let menu=CreatePopupMenu()
  defer: DestroyMenu(menu)
  AppendMenuW(menu,0,1,newWideCString(tr("Open LyraCore","Mở LyraCore")))
  AppendMenuW(menu,0,2,newWideCString(tr("Exit","Thoát")))
  var p:Point
  GetCursorPos(addr p)
  SetForegroundWindow(app.win)
  let action=TrackPopupMenu(menu,0x102,p.x,p.y,0,app.win,nil)
  if action==1: show()
  if action==2: DestroyWindow(app.win)

proc changeProject(path:string) =
  if path.len==0: return
  app.selectProject(path)
  app.jump(home)
  if app.stats.mcpCalls==0: app.jump(connections)
  animate()

proc command(id:Action) =
  if id==none or app.busy: return
  app.busy=true
  defer: app.busy=false
  app.toast=""
  case id
  of overview..security: app.jump(View(ord(id)-ord(overview)))
  of row0..row5:
    app.selected=Client(ord(id)-ord(row0))
    app.jump(connections)
  of project0..project5:
    let i=ord(id)-ord(project0)
    if i<app.prefs.folders.len: changeProject(app.prefs.folders[i])
  of remove0..remove5:
    let i=ord(id)-ord(remove0)
    if i<app.prefs.folders.len:
      if app.prefs.folders[i]==app.current: app.engine=nil
      if app.prefs.folders[i]==app.prefs.last: app.prefs.last=""
      app.prefs.folders.delete(i)
      app.persist()
      discard app.checkFolders()
  of moreTools:
    let count=app.visibleStats().rankedTools.len
    app.toolPage=(app.toolPage+1) mod max(1,(count+3) div 4)
  of breakdownTab..codexPeriod:
    app.toolPage=0
    app.period=ord(id)-ord(breakdownTab)
    app.codex=if app.period==5 and app.active:app.engine.codexUsage() else:CodexUsage()
    app.animAt=GetTickCount64()
    app.oldNav=ord(app.view)
  of lightSwitch:
    app.prefs.light=not app.prefs.light
    app.persist()
    caption()
  of hookSwitch:
    if not app.active or app.selected notin {codex,cursor,claudeCode}: return
    let enable=not app.hooked[ord(app.selected)]
    let msg=if enable:tr("Filter simple builds, tests and read-only Git reports with lyracore run? This adds a project hook. Review any permission prompts in the client.","Dùng lyracore run để lọc build, test và báo cáo Git chỉ đọc? Thao tác này thêm hook cho dự án. Hãy kiểm tra yêu cầu cấp quyền trong ứng dụng.")
            else:tr("Remove the project build hook?","Gỡ hook lọc log của dự án?")
    if alert(msg & "\n\n" & app.selected.hookPath(app.current),true):
      app.selected.configureHook(app.current,cli(),enable)
      app.checkClients()
      app.mark(tr("Saved. Reopen your AI app.","Đã lưu. Mở lại ứng dụng AI."))
      app.toggled=id
      app.switchAt=GetTickCount64()
  of autoSwitch:
    if not app.prefs.autoUpdate and not alert(tr("Check GitHub on launch and install newer stable releases? GitHub sees your IP. No project data is included.","Kiểm tra GitHub lúc mở app và tự cài bản ổn định mới hơn? GitHub thấy địa chỉ IP. LyraCore không gửi dữ liệu dự án."),true): return
    app.prefs.autoUpdate=not app.prefs.autoUpdate
    try: app.persist()
    except CatchableError:
      app.prefs.autoUpdate=not app.prefs.autoUpdate
      raise
    app.toggled=id
    app.switchAt=GetTickCount64()
    startUpdater()
  of englishUI,vietnameseUI:
    let old=app.prefs.useVietnamese
    app.prefs.useVietnamese=id==vietnameseUI
    try: app.persist()
    except CatchableError:
      app.prefs.useVietnamese=old
      raise
    vietnamese=app.prefs.useVietnamese
    app.mark(tr("Language set to English","Đã chọn tiếng Việt"))
  of scopeAll,scopeNow:
    app.toolPage=0
    app.sinceOpen=id==scopeNow
    app.animAt=GetTickCount64()
    app.oldNav=ord(app.view)
  of openFilter: app.jump(filterView)
  of pasteLog,pasteInside:
    app.prepareLog(pastedLog(app.win),true)
    app.animAt=GetTickCount64()
    app.oldNav=ord(app.view)
  of focusLogSwitch:
    if app.log.raw.len>0:
      app.prepareLog(app.log.raw,not app.log.focus)
      app.toggled=id
      app.switchAt=GetTickCount64()
  of copyLog:
    if app.log.filtered.len>0:
      copyText(app.win,app.log.filtered)
      app.mark(tr("Filtered log copied","Đã sao chép log rút gọn"))
  of discardLog:
    app.log=LogBuffer()
    app.focus=none
  of choose,swap: changeProject(pickFolder(app.win))
  of connectNow: app.jump(connections)
  of openActivity: app.jump(activity)
  of dataOptions: app.jump(preferences)
  of client0..client5:
    app.selected=Client(ord(id)-ord(client0))
    app.linked=app.wired()
  of hideWindow: hide()
  of motionSwitch,traySwitch,loginSwitch,compactSwitch,statsSwitch,memorySwitch,semanticSwitch:
    case id
    of motionSwitch:
      app.prefs.reduceMotion=not app.prefs.reduceMotion
      app.persist()
    of traySwitch:
      app.prefs.minimizeToTray=not app.prefs.minimizeToTray
      app.persist()
    of loginSwitch:
      setStartup(not app.startup)
      app.startup=startup()
    else:
      if app.active: app.control(id)
    app.toggled=id
    app.switchAt=GetTickCount64()
  of forget:
    for i,path in app.prefs.folders:
      if path==app.current:
        app.prefs.folders.delete(i)
        break
    app.prefs.last=""
    app.persist()
    app.engine=nil
    app.stats=Counts()
    app.recent.setLen(0)
    app.jump(home)
  of play,restart:
    if app.active: app.control(id)
  of clearCache,clearStats:
    if not app.active: return
    let text=if id==clearStats:tr("Clear stats","Xóa thống kê") else:tr("Clear index and cache","Xóa chỉ mục và bộ nhớ tạm")
    if alert(text & tr(" for this project?\n\n"," của dự án này?\n\n") & app.current,true): app.control(id)
  of refresh:
    discard app.inspect(true)
    app.linked=app.wired()
  of units:
    app.bytes=not app.bytes
    app.animAt=GetTickCount64()
  of copyCommand,copyConfig:
    if not app.active: return
    let text=if app.selected==codex: quoteShellCommand([cli(),"setup",app.current])
             elif id==copyCommand: quoteShellCommand([cli(),"mcp","--root",app.current])
             else: pretty(app.selected.settings(app.current,cli()))
    copyText(app.win,text)
    app.mark(tr("Copied to clipboard","Đã sao chép vào bộ nhớ tạm"))
  of integrate,unlink:
    if not app.active: return
    let remove=id==unlink
    let target=if app.selected==codex: app.current / "AGENTS.md"
               else: app.selected.configFile(app.current)
    let action=if remove: tr("Remove LyraCore","Gỡ cấu hình LyraCore") else: tr("Set up LyraCore","Tích hợp LyraCore")
    let extra=if app.selected==codex:
                (if remove: tr("This removes project instructions only. Global registration stays in place.","Chỉ gỡ hướng dẫn dự án. Đăng ký chung vẫn được giữ.")
                 else: tr("This registers the server if needed and updates project instructions.","Lệnh này đăng ký máy chủ nếu cần và cập nhật hướng dẫn dự án."))
              elif app.selected==claudeDesktop: tr("This account-wide configuration points to the selected folder.","Cấu hình dùng cho tài khoản này và trỏ đến thư mục đã chọn.")
              else: tr("This configuration includes local paths. Review it before committing to Git.","Cấu hình có đường dẫn cục bộ. Kiểm tra trước khi đưa tệp vào Git.")
    if alert(action & tr(" for "," cho ") & ClientNames[ord(app.selected)] & "?\n\n" & target & "\n\n" & extra,true):
      SetCursor(LoadCursorW(nil,cast[H](32514)))
      try: app.install(remove)
      finally: SetCursor(LoadCursorW(nil,cast[H](32512)))
      if not remove and app.selected in FilterClients and not app.hooked[ord(app.selected)]:
        if alert(tr("Filter builds, tests and read-only Git reports for this project? Review the hook in your AI app.",
                    "Tự lọc log build, test và báo cáo Git chỉ đọc cho dự án này? Hãy xem lại hook trong ứng dụng AI.") &
                  "\n\n" & app.selected.hookPath(app.current),true):
          app.selected.configureHook(app.current,cli(),true)
          app.checkClients()
          app.mark(tr("Filter configured. Review the hook in your AI app.","Đã cấu hình. Xem lại hook trong ứng dụng AI."))
  else: discard
  if app.toast.len>0: SetTimer(app.win,Dismiss,3000,nil)
  animate()

proc repaint(w:H) =
  var ps:Paint
  let target=BeginPaint(w,addr ps)
  defer: EndPaint(w,addr ps)
  var rc:Rect
  GetClientRect(w,addr rc)
  if rc.r<=0 or rc.b<=0: return
  let dpi=GetDpiForWindow(w).float/96
  app.scale=min(min(rc.r.float/966,rc.b.float/690),max(dpi,min(rc.r.float/1090,rc.b.float/722)))
  app.width=int(round(rc.r.float/app.scale))
  app.height=int(round(rc.b.float/app.scale))
  let c=canvas(target,rc.r,rc.b,app.scale)
  app.draw(c)
  c.present(target)

proc perWindow(w:H,msg:U,wp,lp:int):int =
  case msg
  of 0x24: # WM_GETMINMAXINFO
    let l=cast[ptr Limits](lp)
    let dpi=GetDpiForWindow(w).float/96
    l.minTrack=Point(x:I(785*dpi),y:I(584*dpi))
  of 0x2e0: # DPI changed
    let r=cast[ptr Rect](lp)
    SetWindowPos(w,nil,r.l,r.t,r.r-r.l,r.b-r.t,0x14)
  of 0x14: return 1
  of 0x0f: repaint(w)
  of 5:
    if wp==1:
      KillTimer(w,Monitor)
      KillTimer(w,Animation)
    else:
      SetTimer(w,Monitor,2000,nil)
      InvalidateRect(w,nil,0)
  of 0x113:
    case wp
    of Monitor:
      if not app.busy and IsIconic(w)==0 and IsWindowVisible(w)!=0:
        pollUpdater()
        if app.inspect(): redraw()
    of Animation:
      if not app.sc or (app.progress(app.animAt,820)>=1 and app.progress(app.hoverAt,160)>=1 and
          app.progress(app.switchAt,240)>=1 and app.progress(app.toastAt,230)>=1):
        KillTimer(w,Animation)
      redraw()
    of Dismiss:
      KillTimer(w,Dismiss)
      app.toast=""
      redraw()
    else: discard
  of 0x200,0x201,0x202:
    if app.scale<=0: return 0
    let x=int(float(lp and 65535)/app.scale)
    let y=int(float((lp shr 16) and 65535)/app.scale)
    let id=app.hit(x,y)
    if app.hover!=id:
      app.hover=id
      app.hoverAt=GetTickCount64()
      animate()
    if id!=none: SetCursor(LoadCursorW(nil,cast[H](32649)))
    if msg==0x201:
      app.keyboard=false
      app.focus=id
      app.pressed=id
      redraw()
    elif msg==0x202:
      let pressed=app.pressed
      app.pressed=none
      if pressed==id: command(id)
      redraw()
  of 0x100:
    case wp
    of 9: app.keys(GetKeyState(16)>=0)
    of 13,32: command(app.focus)
    of 27: app.jump(home)
    of 116: command(refresh)
    of 79:
      if GetKeyState(17)<0: command(choose)
    of 86:
      if app.view==filterView and GetKeyState(17)<0: command(pasteLog)
    of 49..55:
      if GetKeyState(17)<0: app.jump(View(wp-49))
    else: discard
    animate()
  of 0x233:
    let drop=cast[H](wp)
    let n=DragQueryFileW(drop,0,nil,0)
    let buf=newWideCString(int(n)+1)
    discard DragQueryFileW(drop,0,buf,n+1)
    DragFinish(drop)
    changeProject($buf)
  of 0x8042:
    if lp==0x202 or lp==0x203: show()
    elif lp==0x205: trayMenu()
  of 0x10:
    if app.prefs.minimizeToTray:
      hide()
      if not app.tray: DestroyWindow(w)
    else: DestroyWindow(w)
  of 2:
    if app.tray: discard notify(w,app.icon,false)
    PostQuitMessage(0)
  else:
    if taskbarCreated!=0 and msg==taskbarCreated and app.tray:
      app.tray=notify(w,app.icon,true)
      if not app.tray: show()
    else: return DefWindowProcW(w,msg,wp,lp)

proc windowProc(w:H,msg:U,wp,lp:int):int {.stdcall.} =
  try: return perWindow(w,msg,wp,lp)
  except CatchableError as ex:
    if msg==0x113:
      KillTimer(w,wp)
      app.mark(tr("Could not read project data","Không đọc được dữ liệu dự án"))
      redraw()
    else:
      discard alert(ex.msg)
      redraw()

proc run() =
  SetProcessDpiAwarenessContext(cast[H](-4))
  let com=CoInitializeEx(nil,2)
  defer:
    if com>=0: CoUninitialize()
  initDrawing()
  defer: shutdownDrawing()
  let args=commandLineParams()
  app.prefs=readPrefs()
  vietnamese=app.prefs.useVietnamese
  when defined(lyraPreview):
    if "--preview" in args:
      vietnamese="--vi" in args
      app.prefs.light="--light" in args
  app.startup=startup()
  var motion=1'i32
  SystemParametersInfoW(0x1042,0,addr motion,0)
  app.systemMotion=motion!=0
  var folder=app.prefs.last
  let ri=args.find("--root")
  if ri>=0 and ri<args.high: folder=absolutePath(args[ri+1])
  elif args.len>0 and not args[0].startsWith("-"): folder=absolutePath(args[0])
  if folder.len>0 and localFolder(folder) and dirExists(folder):
    try: app.selectProject(folder,ri>=0 and "--preview" notin args)
    except CatchableError as ex: discard alert(ex.msg)
  let instance=GetModuleHandleW(nil)
  app.icon=LoadIconW(instance,cast[H](1))
  if app.icon==nil: app.icon=LoadIconW(nil,cast[H](32512))
  let cls=newWideCString("LyraCore.Native.Desktop")
  var wc=WindowClass(size:sizeof(WindowClass).U,style:3,callback:windowProc,instance:instance,
    icon:app.icon,smallIcon:app.icon,cursor:LoadCursorW(nil,cast[H](32512)),name:cls)
  if RegisterClassExW(addr wc)==0: raiseOSError(osLastError())
  var area:Rect
  SystemParametersInfoW(48,0,addr area,0)
  let scale=min(GetDpiForSystem().float/96,min((area.r-area.l-30).float/1080,(area.b-area.t-24).float/752))
  let width=I(1080*scale)
  let height=I(752*scale)
  let win=CreateWindowExW(0,cls,newWideCString(AppName),0x00cf0000,
    area.l+(area.r-area.l-width) div 2,area.t+(area.b-area.t-height) div 2,width,height,nil,nil,instance,nil)
  if win==nil: raiseOSError(osLastError())
  app.win=win
  caption()
  taskbarCreated=RegisterWindowMessageW(newWideCString("TaskbarCreated"))
  DragAcceptFiles(win,1)
  when defined(lyraPreview):
    if "--preview" in args:
      var ps:Paint
      let target=BeginPaint(win,addr ps)
      app.width=1060
      app.height=710
      if "--sample" in args:
        app.period=1
        app.online[0]=true
        app.servers[0]=currentServer
        for i in 0..23: app.data.hours[i]=int64((i*739+153) mod 1618)
      if "--tools" in args: app.period=4
      if "--codex" in args and app.active:
        app.period=5
        app.codex=app.engine.codexUsage()
      discard app.checkFolders()
      for v in View:
        app.view=v
        if v==filterView and "--sample" in args:
          app.prepareLog("CC: main.nim\n[OK] workspace opened\n".repeat(160) & "Error: unknown field status\n  src/report.nim(54, 9)\n[FAILED] compile",true)
        let c=canvas(target,1060,710,1)
        app.draw(c)
        c.present(target,getAppDir() / ($v & ".png"))
      EndPaint(win,addr ps)
      DestroyWindow(win)
      return
  if app.active and app.stats.mcpCalls==0: app.jump(connections)
  startUpdater()
  if "--tray" in args: hide()
  if not app.tray:
    ShowWindow(win,1)
    app.animAt=GetTickCount64()
    SetTimer(win,Monitor,2000,nil)
    animate()
  var msg:Message
  while GetMessageW(addr msg,nil,0,0)>0:
    TranslateMessage(addr msg)
    DispatchMessageW(addr msg)

when isMainModule:
  try: run()
  except CatchableError as ex:
    when defined(lyraPreview): stderr.writeLine(ex.msg)
    else: discard alert(ex.msg)
