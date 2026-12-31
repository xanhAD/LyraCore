## Small corpus-trained relevance model for task_context. Neither the vocabulary
## nor the query leaves the process. Fit an IDF-weighted context vector for
## query terms, then score unseen declarations against that vector.
import std/[math, strutils, tables]
import symbols

const
  MaxDocuments* = 3000
  Stop = ["and","the","this","with","for","from","let","var","else","proc","func",
    "type","const","result","int","string","return","bool","true","false","void",
    "function","export","class","import","self","def","object","new","nil","ref",
    "std","discard","public","private","static","value","file","code","find","how"]

type
  Doc = object
    path,version:string
    first:int
    words:seq[string]
  Corpus* = object
    docs:seq[Doc]
    frequency:CountTable[string]

proc words(text:string,limit:int):seq[string] =
  for ident in identifiers(text):
    var a=0
    for i in 0..ident.len:
      if i==ident.len or ident[i] in {'_', '$'} or
          (i>a and ident[i] in UppercaseLetters and
          (ident[i-1] in LowercaseLetters or (i+1<ident.len and ident[i+1] in LowercaseLetters))):
        if i-a in 2..60:
          let term=ident[a..<i].toLowerAscii
          if term notin Stop and term notin result:
            result.add term
            if result.len>=limit: return
        a=i+ord(i<ident.len and ident[i] in {'_', '$'})

proc full*(c:Corpus):bool = c.docs.len>=MaxDocuments

proc learn*(c:var Corpus,path,version:string,sym:Symbol,lines:seq[string]) =
  if c.full or sym.first<1 or sym.first>lines.len or sym.last<sym.first: return
  var context=sym.name & " "
  for i in sym.first..min(lines.len,min(sym.last,sym.first+12)):
    context.add lines[i-1].substr(0,220)
    context.add ' '
  let terms=words(context,32)
  if terms.len==0: return
  for term in terms: c.frequency.inc term
  c.docs.add Doc(path:path,version:version,first:sym.first,words:terms)

proc idf(c:Corpus,w:string):float =
  ln(1.0+(c.docs.len.float+1)/(1+c.frequency[w]).float)

proc expand(query:string):seq[string] =
  result=words(query,24)
  let q=query.toLowerAscii
  # Bilingual anchors for common coding tasks. The remaining associations
  # come from the project's own declarations and call sites.
  for (a,b) in [("đăng nhập","login auth session signin"),("tiết kiệm","token savings compact"),
      ("bộ nhớ","cache memory"),("kết nối","connect session client"),
      ("thống kê","stats metrics report"),("tìm kiếm","search query lookup"),
      ("lỗi","error failure diagnostic"),("lọc","filter compact summarize"),
      ("login","auth signin session"),("delete","remove erase prune"),
      ("save","write persist store"),("load","read fetch restore")]:
    if a in q:
      for term in b.splitWhitespace:
        if term notin result: result.add term

proc rank*(c:Corpus,query:string):Table[(string,string,int),int] =
  let terms=expand(query)
  var vector:Table[string,float]
  var weights=newSeq[float](c.docs.len)
  var norms=newSeq[float](c.docs.len)
  for i,d in c.docs:
    for word in d.words:
      let idf=c.idf(word)
      norms[i]+=idf*idf
      if word in terms: weights[i]+=idf
    norms[i]=sqrt(norms[i])
    if weights[i]==0: continue
    for word in d.words:
      if word notin terms and c.frequency[word]>1:
        vector.mgetOrPut(word,0.0)+=weights[i]*c.idf(word)/norms[i]
  var length=0.0
  for n in vector.values: length+=n*n
  length=sqrt(length)
  for i,d in c.docs:
    var similarity=0.0
    if length>0:
      for word in d.words: similarity+=c.idf(word)*vector.getOrDefault(word)
      similarity/=length*norms[i]
    let direct=weights[i]/norms[i]
    if direct>0 or similarity>=0.17:
      let key=(d.path,d.version,d.first)
      result[key]=max(result.getOrDefault(key),int(round(18*min(1.0,direct)+8*similarity))+ord(direct>0)*3)
