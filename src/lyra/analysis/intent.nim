## Local, deterministic routing for English and Vietnamese code queries.
## Never turn text into a shell command or open a path outside the workspace.
import std/strutils
from std/unicode import toLower, runes, toUTF8

type
  LookupKind* = enum ranked, locations, callers, detail
  LookupPlan* = object
    kind*:LookupKind
    words*:seq[string]
    concepts*:seq[string]

proc folded(text:string):string =
  for rune in toLower(text).runes:
    let ch=rune.toUTF8
    if ch.len==1:
      if ch[0] in IdentChars+{'$'}: result.add ch
      else: result.add ' '
    elif ch in "àáảãạăằắẳẵặâầấẩẫậ": result.add 'a'
    elif ch in "èéẻẽẹêềếểễệ": result.add 'e'
    elif ch in "ìíỉĩị": result.add 'i'
    elif ch in "òóỏõọôồốổỗộơờớởỡợ": result.add 'o'
    elif ch in "ùúủũụưừứửữự": result.add 'u'
    elif ch in "ỳýỷỹỵ": result.add 'y'
    elif ch=="đ": result.add 'd'
    else: result.add ' '

proc lookupPlan*(query:string):LookupPlan =
  let phrase=" " & folded(query).splitWhitespace.join(" ") & " "
  template has(s:string):bool = (" " & s & " ") in phrase
  if has("who calls") or has("callers") or has("references to") or has("where is used") or
      has("ai goi") or has("noi goi") or has("cho goi") or has("dung o dau") or
      has("goi o dau") or (has("where") and (has("used") or has("called"))):
    result.kind=callers
  elif has("explain") or has("how does") or has("implementation of") or has("giai thich") or
      has("lam gi") or has("hoat dong") or has("phan tich"):
    result.kind=detail
  elif has("where is") or has("where are") or has("locate") or has("defined in") or
      has("find definition") or has("vi tri") or has("tim ham") or has("o dau") or
      has("dinh nghia") or has("file nao"):
    result.kind=locations
  if result.kind!=ranked:
    for word in query.split({' ', '\t', '\r', '\n', ',', ';', '(', ')', '?', ':', '.', '\x60', '\'', '"', '/'}):
      if word.len notin 1..160 or word[0] notin IdentStartChars+{'$'} or not word.allCharsInSet(IdentChars+{'$'}): continue
      if word.toLowerAscii in ["what","is","are","the","who","calls","called","callers","of","or","and","how","does",
          "this","work","function","method","class","where","used","defined","definition","in","to","references",
          "find","please","implementation","explain","locate","code","file","show","me","which","named","for",
          "ham","tim","vi","tri","o","dau","nam","trong","nao","ai","goi","su","dung","noi","cho","va",
          "dinh","nghia","cua","lam","gi","giai","thich","phan","tich","hoat","dong","duoc","bien","lop"]: continue
      if word notin result.words: result.words.add word
      if result.words.len>=4: break
  for (key,terms) in [("giao dien","layout draw render paint canvas"),("ve cua so","draw paint canvas"),
      ("cua so","window"),("thong ke","stats metrics report"),("cong cu","tool"),
      ("tiet kiem","savings compact"),("dang nhap","login authenticate signin"),("bo nho","memory cache"),
      ("ket noi","connect session client"),("tim kiem","search lookup"),("kiem thu","test"),
      ("loi","error failure"),("cau hinh","config settings"),("cap nhat","update upgrade"),
      ("luu trang thai","save persist"),("tep","file"),("thu muc","folder directory")]:
    if has(key):
      for term in terms.splitWhitespace:
        if term notin result.concepts: result.concepts.add term
  if has("log") and (has("loc") or has("giam") or has("rut gon") or has("nen")):
    result.concepts.add ["filter","summarize","output"]
  if result.concepts.len>0 and result.words.len==0 and result.kind!=detail: result.kind=ranked

proc recommended*(p:LookupPlan,query:string,inspect:bool):int =
  let n=max(1,p.words.len)
  case p.kind
  of locations: min(360,96*n+32)
  of callers: min(720,240*n+48)
  of detail: min(1200,580+140*n)
  of ranked:
    if inspect and p.concepts.len>0: 540
    elif inspect:
      let words=query.splitWhitespace.len
      if words==1: 720
      elif words<=2: 880
      else: 1080
    elif query.splitWhitespace.len==1: 360
    else: 480
