## Windows-only helper. No requests are made during ordinary CLI or MCP use.
import std/[os,strutils,json]
import ../engine/workspace

const
  Package* = "LyraCore-windows-x64.lcu"
  Product* = "LyraCore Desktop.exe"
  MaxPackage=48*1024*1024
  Prefix="LYRACORE/1\n"

proc versionParts*(value:string):array[3,int] =
  let parts=value.split('.')
  if parts.len!=3: fail("Expected a stable release")
  for i,n in parts:
    if n.len notin 1..6 or not n.allCharsInSet(Digits): fail("Invalid release version")
    result[i]=parseInt(n)

proc newer*(value,current:string):bool =
  let a=versionParts(value)
  let b=versionParts(current)
  for i in 0..2:
    if a[i]!=b[i]: return a[i]>b[i]

proc bundle*(version,server,desktop:string):string =
  discard versionParts(version)
  Prefix & version & "\n" & $server.len & "\n" & server & desktop

proc unpack*(data,version:string):tuple[server,desktop:string] =
  let header=Prefix & version & "\n"
  if data.len>MaxPackage or not data.startsWith(header): fail("Package version mismatch")
  let last=data.find('\n',header.len)
  if last notin header.len+1..header.len+8: fail("Invalid update header")
  let n=parseInt(data[header.len..<last])
  if n<2 or n>data.len-last-3: fail("Incomplete package")
  result=(data[last+1..<last+1+n],data[last+1+n..^1])
  if not result.server.startsWith("MZ") or not result.desktop.startsWith("MZ"):
    fail("Invalid Windows binaries")

when defined(windows):
  type H=pointer
  {.push importc,stdcall,dynlib:"winhttp.dll".}
  proc WinHttpOpen(agent:WideCString,access:uint32,proxy,bypass:pointer,flags:uint32):H
  proc WinHttpConnect(h:H,host:WideCString,port:uint16,reserved:uint32):H
  proc WinHttpOpenRequest(h:H,verb,path:WideCString,version,referer,types:pointer,flags:uint32):H
  proc WinHttpSendRequest(h:H,headers:pointer,length:uint32,data:pointer,size,total:uint32,ctx:uint):int32
  proc WinHttpReceiveResponse(h:H,reserved:pointer):int32
  proc WinHttpQueryHeaders(h:H,level:uint32,name,buf:pointer,size:ptr uint32,index:pointer):int32
  proc WinHttpReadData(h:H,buf:pointer,count:uint32,got:ptr uint32):int32
  proc WinHttpSetTimeouts(h:H,resolve,connect,send,receive:int32):int32
  proc WinHttpCloseHandle(h:H):int32
  {.pop.}
  {.push importc,stdcall,dynlib:"bcrypt.dll".}
  proc BCryptOpenAlgorithmProvider(h:ptr H,kind:WideCString,provider:pointer,flags:uint32):int32
  proc BCryptHash(h:H,secret:pointer,secretLength:uint32,data:pointer,n:uint32,output:pointer,bytes:uint32):int32
  proc BCryptCloseAlgorithmProvider(h:H,flags:uint32):int32
  {.pop.}
  proc checksum*(data:string):string =
    var alg:H
    if BCryptOpenAlgorithmProvider(addr alg,newWideCString("SHA256"),nil,0)!=0: fail("SHA256 unavailable")
    defer: discard BCryptCloseAlgorithmProvider(alg,0)
    var digest:array[32,byte]
    if BCryptHash(alg,nil,0,cast[pointer](data.cstring),data.len.uint32,addr digest[0],32)!=0:
      fail("SHA256 calculation failed")
    result="sha256:"
    for b in digest: result.add b.toHex(2).toLowerAscii

  proc get(host,path:string,limit:int):string =
    let session=WinHttpOpen(newWideCString("LyraCore-updater"),1,nil,nil,0)
    if session==nil: fail("Cannot open HTTPS")
    defer: discard WinHttpCloseHandle(session)
    discard WinHttpSetTimeouts(session,4000,5000,10000,20000)
    let connection=WinHttpConnect(session,newWideCString(host),443,0)
    if connection==nil: fail("Connection failed")
    defer: discard WinHttpCloseHandle(connection)
    let req=WinHttpOpenRequest(connection,newWideCString("GET"),newWideCString(path),nil,nil,nil,0x00800000)
    if req==nil: fail("Invalid request")
    defer: discard WinHttpCloseHandle(req)
    if WinHttpSendRequest(req,nil,0,nil,0,0,0)==0 or WinHttpReceiveResponse(req,nil)==0:
      fail("GitHub unavailable")
    var status:uint32
    var size=4'u32
    if WinHttpQueryHeaders(req,0x20000013,nil,addr status,addr size,nil)==0 or status!=200:
      fail("GitHub returned status " & $status)
    var buf:array[32768,char]
    while true:
      var n:uint32
      if WinHttpReadData(req,addr buf[0],32768,addr n)==0: fail("Incomplete download")
      if n==0: break
      if result.len+n.int>limit: fail("Download too large")
      let pos=result.len
      result.setLen(pos+n.int)
      copyMem(addr result[pos],addr buf[0],n.int)

  proc installBundle*(dir:string,data,version,expected:string) =
    if not newer(version,Version): fail("Refusing a downgrade or reinstall")
    if expected.len!=71 or expected!=checksum(data): fail("Update checksum mismatch")
    let parts=unpack(data,version)
    let targets=[dir / "lyracore.exe",dir / Product]
    let nonce=".update-" & $getCurrentProcessId()
    for t in targets:
      if not fileExists(t) or symlinkExists(t) or fileExists(t & nonce) or
          symlinkExists(t & nonce) or fileExists(t & nonce & ".bak") or symlinkExists(t & nonce & ".bak"):
        fail("Update target is not available")
    var staged,done:int
    try:
      for i,t in targets:
        let binary=if i==0: parts.server else: parts.desktop
        atomicWrite(t & nonce,binary)
        inc staged
        if readFile(t & nonce)!=binary: fail("Invalid staged update")
      for t in targets:
        moveFile(t,t & nonce & ".bak")
        try: moveFile(t & nonce,t)
        except CatchableError:
          moveFile(t & nonce & ".bak",t)
          raise
        inc done
    except CatchableError:
      for i in countdown(done-1,0):
        let t=targets[i]
        moveFile(t,t & nonce)
        moveFile(t & nonce & ".bak",t)
      for i in 0..<staged:
        if fileExists(targets[i] & nonce): removeFile(targets[i] & nonce)
      raise
    for t in targets:
      try: removeFile(t & nonce & ".bak")
      except OSError: discard # An older process may still have the image open.

  proc updatePath*():string = getCacheDir() / "lyracore" / "update-state.json"
  proc updateAllowed():bool =
    let path=getCacheDir() / "lyracore" / "desktop.json"
    fileExists(path) and not symlinkExists(path) and parseJson(readText(path,65536)){"autoUpdate"}.getBool

  proc parseRelease*(manifest:string):tuple[version,digest:string] =
    const start="LyraCore-"
    const suffix="-windows-x64.zip"
    for line in manifest.splitLines:
      if line.len==0: continue
      let pair=line.splitWhitespace()
      if pair.len!=2 or pair[0].len!=64 or not pair[0].allCharsInSet(HexDigits):
        fail("Invalid release checksum")
      let name=pair[1]
      if name==Package:
        if result.digest.len>0: fail("Duplicate package")
        result.digest="sha256:" & pair[0].toLowerAscii
      elif name.startsWith(start) and name.endsWith(suffix):
        if result.version.len>0 or name.len<=start.len+suffix.len: fail("Invalid release")
        result.version=name[start.len..<name.len-suffix.len]
        discard versionParts(result.version)
    if result.version.len==0: fail("Missing Windows release")

  proc checkRelease*(apply:bool):string =
    if apply and not updateAllowed(): fail("Automatic updates disabled")
    # GitHub's latest stable release also publishes the checksums as an asset.
    # Pin the package request to the version advertised in that same manifest.
    const releases="/xanhAD/LyraCore/releases/"
    let release=parseRelease(get("github.com",releases & "latest/download/SHA256SUMS",16384))
    if not newer(release.version,Version): return "current"
    if release.digest.len==0: fail("Missing desktop package")
    if not apply: return "available " & release.version
    if not updateAllowed(): fail("Update cancelled")
    let path=releases & "download/v" & release.version & "/" & Package
    let bytes=get("github.com",path,MaxPackage)
    if not updateAllowed(): fail("Update cancelled")
    installBundle(getAppDir(),bytes,release.version,release.digest)
    "installed " & release.version
