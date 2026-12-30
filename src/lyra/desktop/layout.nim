import ../app/language
## Immediate-mode desktop view. Animations use bounded easing. No idle animation loop.
import std/[math,strutils]
import ../engine/[workspace,state]
import ../app/clients
import native, paint, model

const
  bg = 0xff101416'u32
  side = 0xff14191c'u32
  panel = 0xff191f22'u32
  edge = 0xff2a3235'u32
  ink = 0xfff1f6f5'u32
  sub = 0xff9eaeaf'u32
  soft = 0xff869797'u32
  accent = 0xff69e4bc'u32
  dark = 0xff0f352c'u32
  teal = 0xff1d3833'u32
  blue = 0xff91b9fd'u32
  lilac = 0xffbda5fa'u32
  amber = 0xfff6bc79'u32
  red = 0xffff9998'u32
  navW = 214
  mainX = navW+32

proc ease(t:float):float =
  let x=1-clamp(t,0.0,1.0)
  1-x*x*x
proc progress*(a:App,t:uint64,duration:int):float =
  if t==0 or not a.sc: return 1.0
  ease((GetTickCount64()-t).float/duration.float)
proc icon(c:Canvas,id:Action,x,y:int,col:Ink,sz=20) =
  template draw(pts:untyped) = c.shape(x,y,sz,pts,col)
  template circ(cx,cy,r:int) = c.arc(x+cx*sz div 24,y+cy*sz div 24,max(1,r*sz div 24),0,360,1.6,col)
  case id
  of overview:
    for dx in [3,14]:
      for dy in [3,14]:
        draw([(dx,dy),(dx+7,dy),(dx+7,dy+7),(dx,dy+7),(dx,dy)])
  of events: draw([(2,12),(6,12),(9,4),(14,20),(17,12),(22,12)])
  of apps,integrate:
    draw([(7,7),(17,7),(17,12),(14,16),(10,16),(7,12),(7,7)])
    draw([(9,3),(9,7)])
    draw([(15,3),(15,7)])
    draw([(12,16),(12,20),(8,21)])
  of security:
    draw([(12,2),(21,6),(20,14),(17,19),(12,22),(7,19),(4,14),(3,6),(12,2)])
    draw([(8,12),(11,15),(16,9)])
  of options:
    for (j,k) in [(6,9),(12,16),(18,7)]:
      draw([(3,j),(k-2,j)])
      draw([(k+2,j),(21,j)])
      circ(k,j,2)
  of choose:
    draw([(2,6),(3,5),(9,5),(12,8),(20,8),(22,10),(22,18),(20,20),(4,20),(2,18),(2,6)])
  of play: c.shape(x,y,sz,[(7,4),(20,12),(7,20)],col,true)
  of restart,refresh:
    c.arc(x+sz div 2,y+sz div 2,sz*8 div 24,-60,308,1.7,col)
    draw([(5,3),(5,9),(11,9)])
  of statsSwitch:
    draw([(4,20),(4,12)])
    draw([(11,20),(11,5)])
    draw([(18,20),(18,9)])
  of compactSwitch:
    draw([(4,4),(20,4),(20,20),(4,20),(4,4)])
    draw([(8,9),(16,9)])
    draw([(8,14),(13,14)])
  of clearCache:
    draw([(12,2),(22,8),(12,13),(2,8),(12,2)])
    draw([(2,13),(12,18),(22,13)])
    draw([(2,17),(12,22),(22,17)])
  of clearStats: draw([(4,5),(21,5),(19,20),(6,20),(4,5),(11,5),(11,3),(15,3),(15,5)])
  of copyCommand,copyConfig:
    draw([(7,8),(20,8),(20,21),(7,21),(7,8)])
    draw([(4,16),(3,16),(3,3),(16,3),(16,5)])
  of hideWindow: draw([(4,9),(12,17),(20,9)])
  of swap: draw([(9,6),(15,12),(9,18)])
  of loginSwitch:
    draw([(3,5),(21,5),(21,17),(3,17),(3,5)])
    draw([(12,17),(12,21)])
    draw([(7,21),(17,21)])
  else:
    circ(12,12,9)
    draw([(8,12),(11,15),(17,9)])

proc logo(c:Canvas,x,y,s:int) =
  c.shape(x,y,s,[(1,5),(8,1),(8,16),(17,20),(11,24),(1,19)],accent,true)
  c.shape(x,y,s,[(11,6),(17,3),(17,14),(11,17)],0xff38caa3'u32,true)
  c.shape(x,y,s,[(19,8),(23,6),(23,16),(19,18)],0xff36a68f'u32,true)

proc zone(a:var App,c:Canvas,id:Action,x,y,w,h:int) =
  a.zones.add Zone(id:id,x:x,y:y,w:w,h:h)
  if a.keyboard and a.focus==id: c.box(x-2,y-2,w+4,h+4,0'u32,10,accent)

proc toned(a:App,id:Action,col:Ink,bright=false):Ink =
  if a.pressed==id: return mix(col,bg,0.2)
  if a.hover==id: return mix(col,ink,(if bright:0.2 else:0.085)*a.progress(a.hoverAt,150))
  col

proc button(a:var App,c:Canvas,id:Action,x,y,w:int,text:string,primary=false,glyph=none,danger=false,h=38) =
  a.zone(c,id,x,y,w,h)
  let color=if primary:dark elif danger:red else:ink
  let base=if primary: accent elif danger:0xff342427'u32 else:0xff242d30'u32
  c.box(x,y,w,h,a.toned(id,base,primary),10,(if primary or danger: 0'u32 else:0xff354043'u32))
  let withIcon=glyph!=none
  if withIcon:
    let offset=if text.len==0: (w-18) div 2 else: 13
    c.icon(glyph,x+offset,y+(h-18) div 2,color,18)
  let p=if withIcon: 26 else: 0
  c.label(text,x+p,y,w-p,h,14,color,true,center)

proc toggle(a:var App,c:Canvas,id:Action,x,y:int,on:bool) =
  a.zone(c,id,x-7,y-6,58,36)
  var t=if on: 1.0 else: 0.0
  if id==a.toggled:
    let f=a.progress(a.switchAt,230)
    t=if on: f else: 1-f
  c.box(x,y,44,24,a.toned(id,mix(0xff48555a'u32,accent,t)),12)
  c.dot(x+12+int(round(20*t)),y+12,8,mix(ink,dark,t))

proc sidebar(a:var App,c:Canvas) =
  c.box(0,0,navW,a.height,side)
  c.box(navW-1,0,1,a.height,edge)
  c.logo(23,27,31)
  c.label("LyraCore",64,22,128,38,23,ink,true)
  c.label(tr("WORKSPACE","KHÔNG GIAN"),25,98,150,22,11,soft,true)
  let now=ord(a.view)
  let move=a.progress(a.animAt,270)
  let activeY=135+int(round((now.float*move+a.oldNav.float*(1-move))*50))
  c.box(14,activeY,navW-28,43,teal,11)
  c.box(14,activeY+11,3,21,accent,2)
  for i,title in titles:
    let y=135+i*50
    let key=Action(ord(overview)+i)
    a.zone(c,key,14,y,navW-28,43)
    if i!=now and a.hover==key: c.box(14,y,navW-28,43,a.toned(key,side),10)
    let fg=if i==now:accent else:sub
    c.icon(key,29,y+11,fg)
    c.label(title,63,y,134,42,15,fg,true)
  let langY=a.height-198
  c.box(17,langY,navW-34,38,bg,10,edge)
  for i,name in ["English","Tiếng Việt"]:
    let key=if i==0: englishUI else: vietnameseUI
    let x=20+i*87
    let chosen=i==ord(vietnamese)
    a.zone(c,key,x,langY+3,87,32)
    c.box(x,langY+3,87,32,a.toned(key,if chosen:teal else:bg),8)
    c.label(name,x,langY+3,87,32,13,if chosen:accent else:sub,true,center)
  a.zone(c,hideWindow,16,a.height-143,navW-32,37)
  c.box(16,a.height-143,navW-32,37,a.toned(hideWindow,side),9)
  c.icon(hideWindow,26,a.height-134,sub,17)
  c.label(tr("Hide to tray","Thu về khay"),57,a.height-143,125,37,14,sub)
  c.box(25,a.height-90,navW-50,1,edge)
  c.icon(security,25,a.height-69,accent,22)
  c.label(tr("Running locally","Chạy cục bộ"),57,a.height-74,140,28,14,ink,true)
  c.label("Windows  •  v" & Version,57,a.height-48,148,20,12,soft)

proc header(a:var App,c:Canvas,w:int) =
  c.label(titles[ord(a.view)],mainX,23,w-185,43,29,ink,true)
  c.icon(choose,mainX,72,sub,16)
  c.label(if a.active:a.current else:tr("No project selected","Chưa chọn dự án"),mainX+24,67,w-205,24,13,sub)
  a.button(c,choose,mainX+w-153,35,153,tr("Select project","Chọn dự án"),true,choose, h=42)

proc hero(a:var App,c:Canvas,x,y,w:int) =
  let t=a.stats.comparison(a.bytes)
  let grow=a.progress(a.animAt,810)
  c.box(x,y,w,188,0xff183e39'u32,20,0xff2d554e'u32,0xff10292e'u32)
  let cx=x+w-125
  let cy=y+94
  # A layered wave made of real curves, behind the animated savings dial.
  let count = 84
  var pts:array[85,P]
  for j in 0..24:
    for k in 0..count:
      let u=k.float/count.float
      let phase=u*7.1+float(j)*0.042+(1-grow)*1.6
      let yy=99+31*sin(phase)+19*sin(phase*1.65)+float(j-12)*(1.1+0.64*cos(phase*1.1))
      pts[k]=P(x:float32((x+w-420).float+413*u),y:float32(y.float+yy))
    c.lines(pts,mix(0x003ce9cc'u32,0x537bf5cf'u32,0.27+0.72*float(j)/24),0.8)
  c.dot(cx,cy,76,0xff123032'u32)
  c.arc(cx,cy,65,0,360,10,0xff294c4c'u32)
  c.arc(cx,cy,65,-90,t.percentSaved*3.6*grow,10,accent)
  if t.percentSaved>0:
    let angle=PI*2*t.percentSaved*grow/100-PI/2
    let xx=cx+int(round(cos(angle)*65))
    let yy=cy+int(round(sin(angle)*65))
    c.dot(xx,yy,9,0x6569e4bc'u32)
    c.dot(xx,yy,4,0xffd6fff3'u32)
  let percent=(t.percentSaved*grow).formatFloat(ffDecimal,1).replace(".",tr(".",",")) & "%"
  c.label(percent,cx-57,cy-32,114,39,26,ink,true,center)
  c.label(tr("Reduction","Mức giảm"),cx-55,cy+5,110,23,13,0xffa5cbc1'u32,false,center)
  c.label(if a.bytes: tr("Bytes saved","Byte đã tiết kiệm") else: tr("Tokens saved  ·  Estimate","Token tiết kiệm  ·  Ước tính"),x+26,y+19,w-295,26,15,0xffb7dfd4'u32,true)
  let total=number(int64(round(t.saved.float*grow)))
  c.label(total,x+24,y+43,w-265,71,(if total.len>13:33 elif total.len>10:40 else:52),ink,true)
  let leftValue=if t.extra>0: tr("Extra ","Tăng ") & number(t.extra) else: number(t.input)
  c.dot(x+30,y+134,4,0xffa3c5cc'u32)
  c.label(if t.extra>0: tr("Overhead","Chênh lệch") else: tr("Original","Nội dung gốc"),x+43,y+121,145,24,13,0xffb4cfc8'u32)
  c.label(leftValue,x+42,y+143,157,26,16,ink,true)
  c.dot(x+205,y+134,4,accent)
  c.label(tr("Returned","LyraCore trả về"),x+218,y+121,154,24,13,0xffb4cfc8'u32)
  c.label(number(t.output),x+217,y+143,w-436,26,16,ink,true)

proc statCard(c:Canvas,x,y,w:int,key:Action,title:string,value:int64,color:Ink) =
  c.box(x,y,w,111,panel,15,edge)
  c.box(x+16,y+16,29,29,mix(panel,color,0.12),9)
  c.icon(key,x+21,y+21,color,19)
  c.label(title,x+54,y+15,w-61,30,14,sub,true)
  c.label(number(value),x+17,y+48,w-34,49,31,ink,true)

proc overviewPage(a:var App,c:Canvas,w:int) =
  let x=mainX
  let s=a.stats
  a.hero(c,x,112,w)
  let cell=(w-42) div 4
  for i,(key,title,value,tint) in [(events,tr("MCP calls","Lượt gọi MCP"),s.mcpCalls,accent),
      (compactSwitch,tr("File reads","Lượt đọc tệp"),s.reads,blue),(clearCache,tr("Cache hits","Dùng lại"),s.hits,lilac),
      (statsSwitch,tr("MCP errors","Lỗi MCP"),s.mcpErrors,amber)]:
    let ww=if i==3: w-3*(cell+14) else:cell
    c.statCard(x+i*(cell+14),316,ww,key,title,value,tint)
  let y=444
  let paused=a.engine.controls.paused
  let pvt=a.engine.controls.privateMode
  c.box(x,y,w,175,panel,16,edge)
  c.label(tr("MCP tools","Công cụ MCP"),x+23,y+16,176,32,18,ink,true)
  let tone=if paused:amber else:accent
  c.box(x+165,y+19,110,27,mix(panel,tone,0.1),13)
  c.dot(x+181,y+32,4,tone)
  c.label(if paused: tr("Paused","Tạm dừng") else:tr("Enabled","Cho phép"),x+193,y+18,80,28,13,tone,true)
  c.label(if pvt:tr("Recording off • Showing saved statistics","Đã dừng ghi mới • Hiển thị số liệu đã lưu") elif s.mcpCalls==0: tr("No requests recorded yet","Chưa ghi nhận yêu cầu nào") else: tr("Latest   ","Gần nhất   ") & s.lastTool & "   ·   " & whenCalled(s.lastMcpAt),x+23,y+52,w-204,27,14,sub)
  a.button(c,play,x+w-158,y+26,136,if paused:tr("Resume","Tiếp tục") else:tr("Pause","Tạm dừng"),false,if paused:play else:none)
  c.box(x+22,y+95,w-44,1,edge)
  a.button(c,connectNow,x+22,y+113,177,tr("Connect app","Kết nối ứng dụng"),false,apps)
  a.button(c,restart,x+211,y+113,145,tr("Reload MCP","Nạp lại MCP"),false,restart)
  a.button(c,openActivity,x+w-181,y+113,159,tr("View activity","Xem hoạt động"),false,events)
  c.label(if a.bytes:tr("Bytes from file reads, code extracts and filtered logs.","Tổng dung lượng của các lượt đọc, trích mã và lọc log.") else:tr("Estimated at 4 UTF-8 bytes per token. Actual usage varies by model.","Ước tính theo 4 byte UTF-8 mỗi token. Số token tính phí tùy mô hình."),x+2,636,w-170,28,13,sub)
  a.button(c,units,x+w-137,633,137,if a.bytes:tr("Show tokens","Xem token") else:tr("Show bytes","Xem byte"),h=34)

proc activityPage(a:var App,c:Canvas,w:int) =
  let x=mainX
  c.box(x,112,w,243,panel,16,edge)
  c.label(tr("Savings","Mức tiết kiệm"),x+22,126,w-210,32,18,ink,true)
  a.button(c,units,x+w-140,126,120,if a.bytes:tr("Show tokens","Xem token") else:tr("Show bytes","Xem byte"),h=32)
  let cols = [x+22,x+w-399,x+w-274,x+w-145]
  for j,txt in [tr("Operation","Thao tác"),tr("Original","Ban đầu"),tr("Returned","Trả về"),tr("Saved","Tiết kiệm")]:
    c.label(txt,cols[j],171,if j==0:200 else:118,26,13,sub,false,if j==0:left else:right)
  for i,row in a.stats.breakdown(a.bytes):
    let y=201+36*i
    c.box(x+22,y,w-44,1,edge)
    c.label([tr("File reads","Đọc tệp"),tr("Code extracts","Trích mã"),tr("Log filtering","Lọc log"),tr("Other","Chưa phân loại")][i],cols[0],y,181,36,14,ink)
    for j,n in [row.input,row.output,row.saved]:
      let value = if j==2 and row.extra>0: "−" & number(row.extra) else: number(n)
      c.label(value,cols[j+1],y,118,36,14,if j==2:accent else:ink,j==2,right)
  c.box(x,371,w,292,panel,16,edge)
  c.label(tr("Recent activity","Hoạt động gần đây"),x+22,390,289,30,18,ink,true)
  if a.engine.controls.privateMode:
    c.label(tr("Recording is off","Đã tắt ghi thống kê"),x+23,432,w-46,30,14,amber)
  elif a.recent.len==0:
    c.label(tr("No MCP calls recorded for this project.","Chưa có lượt gọi MCP trong dự án này."),x+23,432,w-46,30,14,sub)
  else:
    for i,event in a.recent:
      if i>=5: break
      let y=429+i*37
      c.box(x+22,y,w-44,1,edge)
      c.dot(x+27,y+19,4,if event.errors>0:amber else:accent)
      c.label(event.tool,x+42,y,w-421,37,15,ink,true,mono=true)
      c.label(if event.errors<0:tr("Latest call","Lần gọi gần nhất") else: number(event.calls) & tr((if event.calls==1:" call  ·  " else:" calls  ·  ")," lượt  ·  ") & number(event.errors) & tr((if event.errors==1:" error" else:" errors")," lỗi"),x+w-368,y,171,37,13,sub,false,right)
      c.label(whenCalled(event.stamp),x+w-182,y,155,37,14,sub,false,right)
  c.label(tr("Each row shows the last tool called during a refresh interval.","Mỗi dòng hiển thị công cụ cuối cùng trong một lần cập nhật."),x+22,622,w-44,28,13,sub)

proc connectPage(a:var App,c:Canvas,w:int) =
  let x=mainX
  c.label(tr("Choose an MCP client that supports stdio","Chọn ứng dụng dùng MCP qua stdio"),x,104,w,28,15,sub)
  let col=(w-24) div 3
  for k in Client:
    let i=ord(k)
    let id=Action(ord(client0)+i)
    let bx=x+(i mod 3)*(col+12)
    let y=150+(i div 3)*75
    let sel=a.selected==k
    let color=if sel:accent else:ink
    a.zone(c,id,bx,y,col,62)
    c.box(bx,y,col,62,a.toned(id,if sel:teal else:panel),13,if sel:accent else:edge)
    c.label(["◎","◈","<>","✳","✳","{ }"][i],bx+11,y+7,36,46,19,[ink,accent,blue,amber,amber,lilac][i],true,center)
    c.label(ClientNames[i],bx+53,y,col-58,62,15,color,true)
  let sel=a.selected
  c.box(x,307,w,356,panel,16,edge)
  c.label(ClientNames[ord(sel)],x+23,323,w-260,36,21,ink,true)
  let status=if a.linked and sel==codex: tr("Instructions added","Đã có hướng dẫn") elif a.linked: tr("Configured","Đã cấu hình") else: "MCP   /   stdio"
  c.label(status,x+w-208,323,184,36,14,(if a.linked:accent else:sub),true,right)
  let manual=sel==generic
  let path=if sel==codex:tr("Register via the Codex CLI and update AGENTS.md for this project.","Đăng ký với Codex CLI và cập nhật AGENTS.md trong dự án.")
           elif manual:tr("Paste the JSON or launch command into your MCP client.","Dán cấu hình JSON hoặc lệnh khởi chạy vào ứng dụng hỗ trợ MCP.")
           else:sel.configFile(a.current)
  c.label(path,x+24,363,w-49,31,14,sub)
  c.box(x+22,407,w-44,120,bg,11,edge)
  c.label(tr("Command","Chương trình"),x+38,415,142,28,13,soft,true)
  c.label(cli(),x+38,440,w-78,24,14,ink,mono=true)
  c.label(tr("Arguments","Tham số"),x+38,465,150,25,13,soft,true)
  c.label(if sel==codex: "mcp" else: "mcp --root \"" & a.current & "\"",x+38,488,w-78,25,14,ink,mono=true)
  if manual:
    a.button(c,copyConfig,x+22,545,198,tr("Copy JSON","Sao chép JSON"),true,copyConfig)
    a.button(c,copyCommand,x+232,545,182,tr("Copy command","Sao chép lệnh"),false,copyCommand)
  else:
    a.button(c,integrate,x+22,545,160,tr("Connect","Tích hợp"),true,integrate)
    if a.linked: a.button(c,unlink,x+194,545,165,if sel==codex:tr("Remove rules","Gỡ hướng dẫn") else:tr("Disconnect","Gỡ cấu hình"))
    a.button(c,copyConfig,x+(if a.linked:371 else:194),545,193,if sel==codex:tr("Copy command","Sao chép lệnh") else:tr("Copy JSON","Sao chép JSON"),false,copyConfig)
  c.label(if manual:tr("Your client must support running a local MCP server.","Ứng dụng cần hỗ trợ chạy máy chủ cục bộ.") elif sel==claudeDesktop:tr("Applies to this Windows account. Restart Claude after saving.","Cấu hình áp dụng cho tài khoản Windows này. Mở lại Claude sau khi lưu.") else:tr("After saving, reopen the project or start a new chat.","Sau khi lưu, mở lại dự án hoặc bắt đầu phiên trò chuyện mới."),x+23,600,w-46,36,14,sub)

proc row(a:var App,c:Canvas,id:Action,x,y,w:int,title,subtitle:string,on:bool) =
  c.label(title,x+22,y+8,w-120,28,16,ink,true)
  c.label(subtitle,x+22,y+36,w-122,24,13,sub)
  a.toggle(c,id,x+w-69,y+22,on)

proc preferencesPage(a:var App,c:Canvas,w:int) =
  let x=mainX
  c.label(tr("Application","Ứng dụng"),x,102,w,32,17,ink,true)
  c.box(x,146,w,216,panel,16,edge)
  a.row(c,motionSwitch,x,148,w,tr("Animations","Hiệu ứng chuyển động"),tr("Animate page transitions, charts and switches","Chuyển trang, biểu đồ và công tắc"),not a.prefs.reduceMotion)
  a.row(c,traySwitch,x,218,w,tr("Close to system tray","Thu về khay khi đóng"),tr("Click the LyraCore tray icon to reopen the app","Nhấp vào biểu tượng LyraCore để mở lại"),a.prefs.minimizeToTray)
  a.row(c,loginSwitch,x,288,w,tr("Start with Windows","Khởi động cùng Windows"),tr("Run in the system tray when you sign in","Chạy trong khay hệ thống khi đăng nhập"),a.startup)
  for y in [217,287]: c.box(x+22,y,w-44,1,edge)
  c.label(tr("Current project","Dự án hiện tại"),x,379,w,32,17,ink,true)
  c.box(x,422,w,240,panel,16,edge)
  if a.active:
    a.row(c,compactSwitch,x,429,w,tr("Compact responses","Rút gọn phản hồi"),tr("Skip repeated code and send only changes when possible","Chỉ trả về phần mã đã đổi khi có thể"),a.engine.w.compact)
    a.row(c,statsSwitch,x,500,w,tr("Save statistics locally","Lưu thống kê trên máy"),tr("Turn off to stop saving statistics and new index entries","Tắt để ngừng ghi số liệu và chỉ mục mới"),not a.engine.controls.privateMode)
    for y in [499,571]: c.box(x+22,y,w-44,1,edge)
    a.button(c,clearCache,x+22,594,165,tr("Clear cache","Dọn bộ nhớ"),false,clearCache)
    a.button(c,clearStats,x+200,594,164,tr("Clear stats","Xóa thống kê"),false,clearStats,true)
    a.button(c,forget,x+w-174,594,151,tr("Forget project","Quên dự án"))
  else: a.button(c,swap,x+22,450,181,tr("Select project","Chọn dự án"),true,choose)

proc privacyPage(a:var App,c:Canvas,w:int) =
  let x=mainX
  c.box(x,112,w,146,0xff183e39'u32,18,0xff2d554e'u32,0xff10292e'u32)
  c.icon(security,x+29,158,accent,52)
  c.label(tr("Your data stays on your device","Dữ liệu nằm trên máy bạn"),x+108,135,w-124,42,23,ink,true)
  c.label(tr("LyraCore sends no code, logs or usage data to its developers.","LyraCore không gửi mã, log hay số liệu sử dụng về nhà phát triển."),x+109,180,w-132,33,15,0xffb5dfd1'u32)
  c.box(x,275,w,386,panel,16,edge)
  let items=[
    (tr("No tracking","Không theo dõi"),tr("No ads, behavioral tracking or online crash reports.","Ứng dụng không có quảng cáo, đo hành vi hay báo lỗi trực tuyến."),tr("The desktop app reads local data and opens no network ports.","Giao diện đọc dữ liệu cục bộ, không mở cổng mạng.")),
    (tr("Local storage","Dữ liệu cục bộ"),tr("Saved locally are your folder, settings, counts, last call time and tool name.","LyraCore nhớ thư mục, cài đặt, số lượt, thời điểm và tên công cụ gần nhất."),tr("The optional index can contain snippets. Clear it in Settings.","Chỉ mục tùy chọn có thể chứa đoạn mã. Bạn có thể xóa trong Cài đặt.")),
    (tr("Connected AI apps","Ứng dụng AI do bạn kết nối"),tr("Your MCP client receives the tool results it requests, which may include code.","Ứng dụng MCP nhận kết quả mà nó yêu cầu, có thể gồm mã nguồn."),tr("Its provider determines how that app handles or transmits results.","Cách ứng dụng đó xử lý hoặc gửi dữ liệu phụ thuộc vào nhà cung cấp."))]
  for i,item in items:
    let y=294+i*100
    c.icon([security,clearCache,apps][i],x+21,y+6,accent,20)
    c.label(item[0],x+55,y,w-83,30,17,ink,true)
    c.label(item[1],x+55,y+32,w-76,24,14,sub)
    c.label(item[2],x+55,y+56,w-76,24,14,sub)
  a.button(c,dataOptions,x+54,605,185,tr("Manage data","Quản lý dữ liệu"),false,options)

proc draw*(a:var App,c:Canvas) =
  a.zones.setLen(0)
  c.clear(bg)
  a.sidebar(c)
  let w=a.width-mainX-32
  let slide=int(round(12*(1-a.progress(a.animAt,240))))
  c.slide(slide)
  a.header(c,w)
  if not a.active and a.view notin {preferences,privacy}:
    c.box(mainX,112,w,500,panel,19,edge)
    for j in 0..19:
      var wave:array[100,P]
      for i in 0..wave.high:
        let u=i.float/wave.high.float
        let y=235.0+(sin(u*9.5+j.float*0.06+(1-a.progress(a.animAt,800))*2)*40+(j-10).float*4)*abs(cos(u*PI))
        wave[i]=P(x:float32(mainX+22)+float32(u*float(w-44)),y:float32(y))
      c.lines(wave,0x384bddb1'u32,0.9)
    c.dot(mainX+w div 2,234,64,panel)
    c.logo(mainX+w div 2-37,195,74)
    c.label(tr("Get started with LyraCore","Bắt đầu với LyraCore"),mainX+25,294,w-50,53,30,ink,true,center)
    c.label(tr("Drop a project folder here or select one from your computer.","Kéo thư mục dự án vào đây hoặc chọn từ máy tính."),mainX+20,354,w-40,33,16,sub,false,center)
    a.button(c,swap,mainX+w div 2-100,423,200,tr("Select folder","Chọn thư mục"),true,choose,h=46)
  else:
    case a.view
    of home:a.overviewPage(c,w)
    of activity:a.activityPage(c,w)
    of connections:a.connectPage(c,w)
    of preferences:a.preferencesPage(c,w)
    of privacy:a.privacyPage(c,w)
  c.slide(-slide)
  if a.toast.len>0:
    let y=a.height-63+int(12*(1-a.progress(a.toastAt,225)))
    let tw=min(w,510)
    c.box(mainX+(w-tw) div 2,y,tw,47,teal,13,accent)
    c.label(a.toast,mainX+(w-tw) div 2+10,y,tw-20,47,14,ink,true,center)
