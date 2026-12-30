## Device independent coordinates, GDI+ vector shapes and Windows system fonts.
import std/[math, tables]
import native

type
  F = float32
  Bounds = object
    x,y,w,h:F
  P* = object
    x*,y*:F
  Startup = object
    version:U
    callback:H
    thread,codecs:I
  Ink* = uint32
  Align* = enum left, center, right
  Canvas* = object
    g*:H
    dc,bmp,old:H
    width,height:I
  FontKey = tuple[size:int,bold:bool,mono:bool]
var fonts:Table[FontKey,H]
var formats:array[Align,H]
var token:uint
{.push stdcall,importc,dynlib:"gdiplus.dll",discardable.}
proc GdiplusStartup(t:ptr uint,input:ptr Startup,output:H):I
proc GdiplusShutdown(t:uint)
proc GdipCreateFromHDC(dc:H,g:ptr H):I
proc GdipDeleteGraphics(g:H):I
proc GdipGraphicsClear(g:H,col:Ink):I
proc GdipSetSmoothingMode(g:H,mode:I):I
proc GdipSetTextRenderingHint(g:H,hint:I):I
proc GdipScaleWorldTransform(g:H,x,y:F,order:I):I
proc GdipTranslateWorldTransform(g:H,x,y:F,order:I):I
proc GdipCreateSolidFill(color:Ink,b:ptr H):I
proc GdipCreateLineBrush(a,b:ptr P,c1,c2:Ink,wrap:I,brush:ptr H):I
proc GdipDeleteBrush(b:H):I
proc GdipCreatePen1(col:Ink,width:F,unit:I,pen:ptr H):I
proc GdipSetPenLineCap197819(p:H,a,b,d:I):I
proc GdipDeletePen(p:H):I
proc GdipCreatePath(mode:I,p:ptr H):I
proc GdipAddPathArc(p:H,x,y,w,h,start,sweep:F):I
proc GdipClosePathFigure(p:H):I
proc GdipDrawPath(g,pen,p:H):I
proc GdipFillPath(g,b,p:H):I
proc GdipDeletePath(p:H):I
proc GdipFillRectangle(g,b:H,x,y,w,h:F):I
proc GdipFillEllipse(g,b:H,x,y,w,h:F):I
proc GdipDrawEllipse(g,pen:H,x,y,w,h:F):I
proc GdipDrawArc(g,pen:H,x,y,w,h,start,sweep:F):I
proc GdipDrawLines(g,pen:H,pts:ptr P,n:I):I
proc GdipFillPolygon(g,brush:H,pts:ptr P,n,mode:I):I
proc GdipCreateFontFamilyFromName(name:WideCString,collection:H,family:ptr H):I
proc GdipDeleteFontFamily(family:H):I
proc GdipCreateFont(family:H,size:F,style,unit:I,font:ptr H):I
proc GdipDeleteFont(font:H):I
proc GdipCreateStringFormat(flags,lang:I,fmt:ptr H):I
proc GdipSetStringFormatAlign(fmt:H,alignment:I):I
proc GdipSetStringFormatLineAlign(fmt:H,alignment:I):I
proc GdipSetStringFormatTrimming(fmt:H,trim:I):I
proc GdipDeleteStringFormat(fmt:H):I
proc GdipDrawString(g:H,text:WideCString,n:I,font:H,box:ptr Bounds,fmt,brush:H):I
when defined(lyraPreview):
  proc GdipCreateBitmapFromHBITMAP(b,pal:H,image:ptr H):I
  proc GdipSaveImageToFile(image:H,path:WideCString,codec,params:H):I
  proc GdipDisposeImage(image:H):I
{.pop.}

proc initDrawing*() =
  var startup = Startup(version:1,codecs:1)
  if GdiplusStartup(addr token,addr startup,nil)!=0: raise newException(IOError,"GDI+ unavailable")
  for a in Align:
    GdipCreateStringFormat(0x1000,0,addr formats[a])
    GdipSetStringFormatAlign(formats[a],ord(a).I)
    GdipSetStringFormatLineAlign(formats[a],1)
    GdipSetStringFormatTrimming(formats[a],3)

proc shutdownDrawing*() =
  for font in fonts.values: GdipDeleteFont(font)
  for fmt in formats: GdipDeleteStringFormat(fmt)
  GdiplusShutdown(token)

proc canvas*(target:H,width,height:I,scale:float):Canvas =
  result.width=width
  result.height=height
  result.dc=CreateCompatibleDC(target)
  result.bmp=CreateCompatibleBitmap(target,width,height)
  result.old=SelectObject(result.dc,result.bmp)
  GdipCreateFromHDC(result.dc,addr result.g)
  GdipSetSmoothingMode(result.g,4)
  GdipSetTextRenderingHint(result.g,4)
  discard GdipScaleWorldTransform(result.g,scale.F,scale.F,0)

proc slide*(c:Canvas,y:int) = GdipTranslateWorldTransform(c.g,0,y.F,0)
proc clear*(c:Canvas,col:Ink) = GdipGraphicsClear(c.g,col)
proc present*(c:Canvas,target:H,saveTo="") =
  GdipDeleteGraphics(c.g)
  BitBlt(target,0,0,c.width,c.height,c.dc,0,0,0x00cc0020)
  SelectObject(c.dc,c.old)
  when defined(lyraPreview):
    if saveTo.len>0:
      var image:H
      var png = [0x557cf406'u32,0x11d31a04'u32,0x0000739a'u32,0x2ef31ef8'u32]
      GdipCreateBitmapFromHBITMAP(c.bmp,nil,addr image)
      GdipSaveImageToFile(image,newWideCString(saveTo),addr png[0],nil)
      GdipDisposeImage(image)
  DeleteObject(c.bmp)
  DeleteDC(c.dc)

proc mix*(a,b:Ink,t:float):Ink =
  let f=clamp(t,0.0,1.0)
  for shift in [0,8,16,24]:
    let ca=((a shr shift) and 255).float
    let cb=((b shr shift) and 255).float
    result = result or (U(round(ca+(cb-ca)*f)) shl shift)

proc fill(color:Ink):H = discard GdipCreateSolidFill(color,addr result)
proc pen(col:Ink,width:float):H =
  GdipCreatePen1(col,width.F,2,addr result)
  discard GdipSetPenLineCap197819(result,2,2,0)

proc box*(c:Canvas,x,y,w,h:int,col:Ink,r=0,edge:Ink=0,finish:Ink=0) =
  if w<=0 or h<=0: return
  var brush:H
  if finish!=0:
    var a=P(x:x.F,y:y.F)
    var b=P(x:(x+w).F,y:(y+h).F)
    GdipCreateLineBrush(addr a,addr b,col,finish,0,addr brush)
  else: brush=fill(col)
  defer: GdipDeleteBrush(brush)
  if r<=0:
    GdipFillRectangle(c.g,brush,x.F,y.F,w.F,h.F)
    return
  var path:H
  let d=min(min(w,h),2*r).F
  GdipCreatePath(0,addr path)
  GdipAddPathArc(path,x.F,y.F,d,d,180,90)
  GdipAddPathArc(path,(x+w).F-d,y.F,d,d,270,90)
  GdipAddPathArc(path,(x+w).F-d,(y+h).F-d,d,d,0,90)
  GdipAddPathArc(path,x.F,(y+h).F-d,d,d,90,90)
  GdipClosePathFigure(path)
  GdipFillPath(c.g,brush,path)
  if edge!=0:
    let p=pen(edge,1)
    GdipDrawPath(c.g,p,path)
    GdipDeletePen(p)
  GdipDeletePath(path)

proc dot*(c:Canvas,x,y,r:int,color:Ink) =
  let b=fill(color)
  GdipFillEllipse(c.g,b,(x-r).F,(y-r).F,(r*2).F,(r*2).F)
  GdipDeleteBrush(b)

proc arc*(c:Canvas,x,y,r:int,start,sweep,width:float,col:Ink) =
  let p=pen(col,width)
  if sweep>=360:
    GdipDrawEllipse(c.g,p,(x-r).F,(y-r).F,(r*2).F,(r*2).F)
  elif sweep>0:
    GdipDrawArc(c.g,p,(x-r).F,(y-r).F,(r*2).F,(r*2).F,start.F,sweep.F)
  GdipDeletePen(p)

proc lines*(c:Canvas,points:openArray[P],col:Ink,width=1.5) =
  let p=pen(col,width)
  GdipDrawLines(c.g,p,unsafeAddr points[0],points.len.I)
  GdipDeletePen(p)

proc line*(c:Canvas,x,y,x2,y2:int,col:Ink,width=1.0) =
  c.lines([P(x:x.F,y:y.F),P(x:x2.F,y:y2.F)],col,width)

proc shape*(c:Canvas,x,y,size:int,points:openArray[(int,int)],col:Ink,solid=false,weight=1.65) =
  var pts:array[32,P]
  for i,pt in points:
    pts[i]=P(x:x.F+pt[0].F*size.F/24,y:y.F+pt[1].F*size.F/24)
  if solid:
    let b=fill(col)
    GdipFillPolygon(c.g,b,addr pts[0],points.len.I,0)
    GdipDeleteBrush(b)
  else:
    c.lines(pts.toOpenArray(0,points.high),col,weight)

proc label*(c:Canvas,text:string,x,y,w,h,size:int,clr:Ink,bold=false,align=left,mono=false) =
  if text.len == 0 or w<=0: return
  let key=(size,bold,mono)
  if key notin fonts:
    var family,font:H
    let face=if mono: "Consolas" elif bold: "Segoe UI Semibold" else: "Segoe UI"
    if GdipCreateFontFamilyFromName(newWideCString(face),nil,addr family)!=0:
      GdipCreateFontFamilyFromName(newWideCString("Segoe UI"),nil,addr family)
    GdipCreateFont(family,size.F,0,2,addr font)
    GdipDeleteFontFamily(family)
    fonts[key]=font
  let brush=fill(clr)
  let pad=0.17*size.float
  var rect=Bounds(x:x.F-pad.F,y:y.F,w:w.F+2*pad.F,h:h.F)
  GdipDrawString(c.g,newWideCString(text),-1,fonts[key],addr rect,formats[align],brush)
  GdipDeleteBrush(brush)
