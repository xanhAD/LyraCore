## Rasterize the three folded ribbons consistently at small taskbar sizes.
import std/[os, osproc, strutils]
type XY = tuple[x,y:int]
const ribbons = [
  @[(1,5),(8,1),(8,16),(17,20),(11,24),(1,19)],
  @[(11,6),(17,3),(17,14),(11,17)],
  @[(19,8),(23,6),(23,16),(19,18)]]
const colors=[(105,228,188),(56,202,163),(54,166,143)]

proc inside(poly:seq[XY],x,y:float):bool =
  var j=poly.high
  for i,a in poly:
    let b=poly[j]
    if (a.y.float>y)!=(b.y.float>y) and x<(b.x-a.x).float*(y-a.y.float)/(b.y-a.y).float+a.x.float:
      result=not result
    j=i

proc put(s:var string,x:int,n=4) =
  for i in 0..<n: s.add char((x shr (i*8)) and 255)
proc render(size:int):string =
  for n in [40,size,size*2,0x200001,0,size*size*4,0,0,0,0]: result.put(n)
  for y in countdown(size-1,0):
    for x in 0..<size:
      var count,r,g,b:int
      for sy in 0..3:
        for sx in 0..3:
          let px=(x.float+(sx.float+0.5)/4)*24/size.float
          let py=(y.float+(sy.float+0.5)/4)*24/size.float
          for i,ribbon in ribbons:
            if inside(ribbon,px,py):
              inc count
              r+=colors[i][0]
              g+=colors[i][1]
              b+=colors[i][2]
              break
      for v in [b,g,r]: result.put(v div max(1,count),1)
      result.put(count*255 div 16,1)
  result.add repeat('\0',((size+31) div 32)*4*size)

const sizes=[16,24,32,48,64]
var icon,images:string
icon.put(0,2)
icon.put(1,2)
icon.put(sizes.len,2)
for size in sizes:
  let pixels=render(size)
  icon.put(size*257)
  icon.put(1,2)
  icon.put(32,2)
  icon.put(pixels.len)
  icon.put(6+16*sizes.len+images.len)
  images.add pixels
createDir("build")
writeFile("build/lyra.ico",icon & images)
writeFile("build/lyra.rc","1 ICON \"lyra.ico\"\n")
if execCmd("windres -I build -i build/lyra.rc -O coff -o build/lyra.res")!=0:
  quit("Install windres to embed the application icon.",1)
