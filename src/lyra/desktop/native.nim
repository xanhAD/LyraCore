import ../app/language
## Small Unicode Win32 bindings. All drawing, dialogs and tray integration use
## libraries that ship with Windows. This module has no web or network client.
import std/[os, strutils]

type
  H* = pointer
  I* = int32
  U* = uint32
  Point* = object
    x*,y*: I
  Rect* = object
    l*,t*,r*,b*: I
  WinProc* = proc(w: H, msg: U, wp,lp: int): int {.stdcall.}
  WindowClass* = object
    size*,style*: U
    callback*: WinProc
    extra, winExtra: I
    instance*,icon*,cursor*,brush*,menu*: H
    name*: WideCString
    smallIcon*: H
  Message* = object
    hwnd: H
    msg: U
    wp,lp: int
    time: U
    point: Point
    padding: U
  Paint* = object
    dc*: H
    erase: I
    bounds: Rect
    restore, update: I
    extra: array[32,byte]
  Limits* = object
    reserved,maxSize,maxPos,minTrack*,maxTrack: Point
  Tray = object
    size: U
    win: H
    id,flags,callback: U
    icon: H
    tip: array[128,uint16]
    state,mask: U
    info: array[256,uint16]
    timeout: U
    caption: array[64,uint16]
    infoFlags: U
    guid: array[16,byte]
    balloon: H
  GuiId = object
    a: U
    b,c: uint16
    d: array[8,byte]
  ComObj = ptr object
    methods: ptr UncheckedArray[pointer]

{.push stdcall, importc, dynlib:"user32.dll".}
proc RegisterClassExW*(cls:ptr WindowClass):uint16
proc CreateWindowExW*(ex:U,cls,title:WideCString,style:U,x,y,width,height:I,parent,menu,instance,param:H):H
proc DefWindowProcW*(w:H,m:U,a,b:int):int
proc DestroyWindow*(w:H):I {.discardable.}
proc PostQuitMessage*(code:I)
proc GetMessageW*(msg:ptr Message,w:H,lo,hi:U):I
proc TranslateMessage*(msg:ptr Message):I {.discardable.}
proc DispatchMessageW*(msg:ptr Message):int {.discardable.}
proc LoadCursorW*(instance,name:H):H
proc LoadIconW*(instance,name:H):H
proc SetCursor*(cur:H):H {.discardable.}
proc ShowWindow*(w:H,cmd:I):I {.discardable.}
proc SetForegroundWindow*(w:H):I {.discardable.}
proc SetWindowPos*(w,after:H,x,y,width,height:I,flags:U):I {.discardable.}
proc SetTimer*(w:H,id:int,delay:U,callback:H):int {.discardable.}
proc KillTimer*(w:H,id:int):I {.discardable.}
proc IsIconic*(w:H):I
proc IsWindowVisible*(w:H):I
proc GetClientRect*(w:H,rect:ptr Rect):I {.discardable.}
proc SystemParametersInfoW*(action,param:U,data:H,flags:U):I {.discardable.}
proc InvalidateRect*(w:H,r:ptr Rect,clear:I):I {.discardable.}
proc GetCursorPos*(p:ptr Point):I {.discardable.}
proc ScreenToClient*(w:H,p:ptr Point):I {.discardable.}
proc GetKeyState*(key:I):int16
proc BeginPaint*(w:H,s:ptr Paint):H
proc EndPaint*(w:H,s:ptr Paint):I {.discardable.}
proc MessageBoxW*(w:H,text,title:WideCString,flags:U):I
proc SetProcessDpiAwarenessContext*(ctx:H):I {.discardable.}
proc GetDpiForSystem*():U
proc GetDpiForWindow*(w:H):U
proc OpenClipboard(w:H):I
proc GetClipboardData(format:U):H
proc EmptyClipboard():I
proc CloseClipboard():I
proc SetClipboardData(format:U,mem:H):H
proc CreatePopupMenu*():H
proc AppendMenuW*(menu:H,flags:U,id:int,text:WideCString):I {.discardable.}
proc TrackPopupMenu*(menu:H,flags:U,x,y,res:I,w,r:H):I
proc DestroyMenu*(menu:H):I {.discardable.}
proc RegisterWindowMessageW*(msg:WideCString):U
proc PostMessageW*(w:H,msg:U,a,b:int):I {.discardable.}
{.pop.}
{.push stdcall, importc, dynlib:"kernel32.dll".}
proc GetModuleHandleW*(name:H):H
proc GetTickCount64*():uint64
proc GlobalSize(h:H):int
proc GlobalAlloc(flags:U,n:int):H
proc GlobalLock(h:H):H
proc GlobalUnlock(h:H):I
proc GlobalFree(h:H):H
proc GetDriveTypeW(path:WideCString):U
{.pop.}
{.push stdcall, importc, dynlib:"gdi32.dll".}
proc CreateCompatibleDC*(dc:H):H
proc CreateCompatibleBitmap*(dc:H,w,h:I):H
proc SelectObject*(dc,obj:H):H {.discardable.}
proc DeleteObject*(obj:H):I {.discardable.}
proc DeleteDC*(dc:H):I {.discardable.}
proc BitBlt*(dst:H,x,y,w,h:I,src:H,sx,sy:I,op:U):I {.discardable.}
{.pop.}
proc DwmSetWindowAttribute*(w:H,attr:U,data:H,sz:U):I {.stdcall,importc,dynlib:"dwmapi.dll",discardable.}
proc Shell_NotifyIconW(op:U,tray:ptr Tray):I {.stdcall,importc,dynlib:"shell32.dll".}
proc DragAcceptFiles*(w:H,enable:I) {.stdcall,importc,dynlib:"shell32.dll".}
proc DragQueryFileW*(drop:H,index:U,path:WideCString,n:U):U {.stdcall,importc,dynlib:"shell32.dll".}
proc DragFinish*(drop:H) {.stdcall,importc,dynlib:"shell32.dll".}
{.push stdcall, importc, dynlib:"ole32.dll".}
proc CoInitializeEx*(reserved:H,flags:U):I
proc CoUninitialize*()
proc CoCreateInstance(cls:ptr GuiId,outer:H,context:U,iid:ptr GuiId,obj:ptr ComObj):I
proc CoTaskMemFree(p:H)
{.pop.}

proc notify*(win,icon:H,add:bool):bool =
  var tray = Tray(size:sizeof(Tray).U,win:win,id:1,flags:7,callback:0x8042,icon:icon)
  for i,c in "LyraCore Desktop": tray.tip[i] = uint16(c)
  Shell_NotifyIconW((if add: 0'u32 else: 2'u32), addr tray) != 0

proc pastedLog*(w:H):string =
  ## Direct paste only. No hooks, monitoring or background clipboard reads.
  if OpenClipboard(w)==0: raiseOSError(osLastError())
  defer: discard CloseClipboard()
  let mem=GetClipboardData(13)
  if mem==nil: return ""
  let size=GlobalSize(mem)
  if size<2: return ""
  if size>4*1024*1024+2: raise newException(IOError,tr("Use a shorter log.","Hãy dán đoạn log ngắn hơn."))
  let data=GlobalLock(mem)
  if data==nil: raiseOSError(osLastError())
  defer: discard GlobalUnlock(mem)
  let chars=cast[ptr UncheckedArray[uint16]](data)
  for i in 0..<(size div 2):
    if chars[i]==0: return $cast[WideCString](data)
  raise newException(IOError,tr("Invalid clipboard text.","Văn bản trong bộ nhớ tạm bị lỗi."))

proc copyText*(w:H,text:string) =
  let wide = newWideCString(text)
  let bytes = (wide.len+1)*2
  if OpenClipboard(w) == 0: raiseOSError(osLastError())
  defer: discard CloseClipboard()
  let mem = GlobalAlloc(2,bytes)
  if mem == nil: raiseOSError(osLastError())
  let p = GlobalLock(mem)
  if p == nil:
    discard GlobalFree(mem)
    raiseOSError(osLastError())
  copyMem(p,addr wide[0],bytes)
  discard GlobalUnlock(mem)
  if EmptyClipboard() == 0 or SetClipboardData(13,mem) == nil:
    discard GlobalFree(mem)
    raiseOSError(osLastError())

proc localFolder*(path:string):bool =
  if path.len < 3 or not path[0].isAlphaAscii or path[1] != ':' or path[2] notin {'\\','/'}: return false
  GetDriveTypeW(newWideCString(path[0..1] & "\\")) in [2'u32,3'u32,6'u32]

proc pickFolder*(w:H):string =
  ## IFileOpenDialog with FOS_PICKFOLDERS, filesystem only, no recent documents.
  type
    Release = proc(p:ComObj):U {.stdcall.}
    SetOptions = proc(p:ComObj,flags:U):I {.stdcall.}
    SetTitle = proc(p:ComObj,title:WideCString):I {.stdcall.}
    Show = proc(p:ComObj,w:H):I {.stdcall.}
    GetResult = proc(p:ComObj,item:ptr ComObj):I {.stdcall.}
    GetName = proc(p:ComObj,kind:U,name:ptr WideCString):I {.stdcall.}
  var cls = GuiId(a:0xdc1c5a9c'u32,b:0xe88a,c:0x4dde,d:[0xa5'u8,0xa1,0x60,0xf8,0x2a,0x20,0xae,0xf7])
  var iid = GuiId(a:0xd57c7288'u32,b:0xd4ad,c:0x4768,d:[0xbe'u8,2,0x9d,0x96,0x95,0x32,0xd9,0x60])
  var dlg,item:ComObj
  if CoCreateInstance(addr cls,nil,1,addr iid,addr dlg) < 0:
    raise newException(IOError,tr("Could not open the folder picker.","Không mở được hộp chọn thư mục."))
  defer: discard cast[Release](dlg.methods[2])(dlg)
  if cast[SetOptions](dlg.methods[9])(dlg,0x02000860) < 0: return
  discard cast[SetTitle](dlg.methods[17])(dlg,newWideCString(tr("Select a project folder","Chọn thư mục dự án")))
  if cast[Show](dlg.methods[3])(dlg,w) < 0: return
  if cast[GetResult](dlg.methods[20])(dlg,addr item) < 0: return
  defer: discard cast[Release](item.methods[2])(item)
  var name:WideCString
  if cast[GetName](item.methods[5])(item,0x80058000'u32,addr name) >= 0:
    result = $name
    CoTaskMemFree(name)

# A per-user login item. Written only when the user opts in.
const RunKey = r"Software\Microsoft\Windows\CurrentVersion\Run"
const ValueName = "LyraCoreDesktop"
proc RegGetValueW(key:H,sub,name:WideCString,flags:U,typ,data:H,sz:ptr U):I {.stdcall,importc,dynlib:"advapi32.dll".}
proc RegSetKeyValueW(key:H,sub,name:WideCString,typ:U,data:WideCString,sz:U):I {.stdcall,importc,dynlib:"advapi32.dll".}
proc RegDeleteKeyValueW(key:H,sub,name:WideCString):I {.stdcall,importc,dynlib:"advapi32.dll".}
proc currentUser():H = cast[H](-2147483647)
proc startupValue():string = "\"" & getAppFilename() & "\" --tray"
proc startup*():bool =
  var buf = newWideCString(1024)
  var sz = 2048'u32
  RegGetValueW(currentUser(),newWideCString(RunKey),newWideCString(ValueName),2,nil,addr buf[0],addr sz)==0 and $buf==startupValue()
proc setStartup*(enabled:bool) =
  let key = newWideCString(RunKey)
  let name = newWideCString(ValueName)
  let value = newWideCString(startupValue())
  let code = if enabled: RegSetKeyValueW(currentUser(),key,name,1,value,U(2*(value.len+1)))
             else: RegDeleteKeyValueW(currentUser(),key,name)
  if code != 0: raiseOSError(OSErrorCode(code))

type MemoryCounters = object
  cb,faults:uint32
  peak,working:uint
  rest:array[6,uint]

{.push importc,stdcall,dynlib:"kernel32.dll".}
proc GetCurrentProcess():H
proc GetProcessTimes(h:H,creation,finish,kernel,user:ptr uint64):int32
proc GetActiveProcessorCount(group:uint16):uint32
{.pop.}
proc GetProcessMemoryInfo(h:H,c:ptr MemoryCounters,n:uint32):int32 {.importc,stdcall,dynlib:"psapi.dll".}

proc resources*(lastTime,lastCpu:var uint64,cpu,ram:var int):bool =
  let current=GetTickCount64()
  if current-lastTime<1200 and lastTime!=0: return
  var c=MemoryCounters(cb:sizeof(MemoryCounters).uint32)
  var creation,finish,kernel,user:uint64
  let process=GetCurrentProcess()
  if GetProcessMemoryInfo(process,addr c,c.cb)!=0:
    let mb=int(c.working div (1024*1024))
    result=mb!=ram
    ram=mb
  if GetProcessTimes(process,addr creation,addr finish,addr kernel,addr user)!=0:
    if lastTime!=0 and kernel+user>=lastCpu:
      let dt=(current-lastTime)*max(1'u64,GetActiveProcessorCount(65535).uint64)
      let pct=min(1000,int((kernel+user-lastCpu) div (10*dt)))
      result=result or cpu!=pct
      cpu=pct
    lastCpu=kernel+user
    lastTime=current
