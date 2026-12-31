## Local count of ordinary text with the o200k_base vocabulary. No special
## tokens, message framing or provider-specific accounting.
import std/[strutils,unicode,heapqueue]

const rawVocab=staticRead("../../../data/o200k.bin")
let vocab=rawVocab
const slots=524288
var lookup:array[slots,uint32]
let start=ord(vocab[4])+256*ord(vocab[5])+65536*ord(vocab[6])

proc bucket(s:string,a,b:int):int =
  var h=2166136261'u32
  for i in a..<b: h=(h xor uint32(s[i]))*16777619'u32
  int(h and (slots-1))

proc prepare() =
  var i=start
  while i<vocab.len:
    let n=ord(vocab[i])
    var pos=bucket(vocab,i+1,i+n+1)
    while lookup[pos]!=0: pos=(pos+1) and (slots-1)
    lookup[pos]=uint32(i)
    i+=n+1

proc rank(s:string,a,b:int):int =
  if b-a>128: return high(int)
  var pos=bucket(s,a,b)
  while lookup[pos]!=0:
    let row=int(lookup[pos])
    if ord(vocab[row])==b-a and equalMem(unsafeAddr s[a],unsafeAddr vocab[row+1],b-a):
      return row # file offsets have the same order as merge ranks
    pos=(pos+1) and (slots-1)
  high(int)

proc pieces(s:string,a,b:int):int =
  if b-a==1 or rank(s,a,b)!=high(int): return 1
  if b-a<=48:
    var bounds:array[50,int]
    var costs:array[50,int]
    result=b-a
    for i in 0..result: bounds[i]=i+a
    for i in 0..<result-1: costs[i]=rank(s,bounds[i],bounds[i+2])
    while result>1:
      var best=0
      for i in 1..<result-1:
        if costs[i]<costs[best]: best=i
      if costs[best]==high(int): break
      dec result
      for i in best+1..result:
        bounds[i]=bounds[i+1]
        costs[i]=costs[i+1]
      for i in max(0,best-1)..min(best,result-2):
        costs[i]=rank(s,bounds[i],bounds[i+2])
    return
  # Long unbroken strings use a heap of adjacent merges, leftmost first.
  type Merge=tuple[price,left,mid,right:int]
  var queue:HeapQueue[Merge]
  result=b-a
  var next=newSeq[int](result+1)
  var prev=newSeq[int](result+1)
  for i in 0..result: next[i]=i+1; prev[i]=i-1
  template offer(i:int) =
    block:
      let l=i
      if l>=0 and next[l]<b-a:
        let m=next[l]
        let r=next[m]
        let price=rank(s,a+l,a+r)
        if price<high(int): queue.push((price,l,m,r))
  for i in 0..<result-1: offer(i)
  while queue.len>0:
    let m=queue.pop()
    if next[m.left]!=m.mid or next[m.mid]!=m.right: continue
    next[m.mid]= -1
    next[m.left]=m.right
    prev[m.right]=m.left
    dec result
    offer(prev[m.left])
    offer(m.left)

proc kind(r:int):char =
  if r<128:
    case char(r)
    of 'a'..'z': return 'L'
    of 'A'..'Z': return 'U'
    of '0'..'9': return 'N'
    of '\r','\n': return 'R'
    of '\t',' ','\f','\v': return 'W'
    else: return 'P'
  var lo=2
  var hi=start div 4
  while hi>lo+1:
    let k=(lo+hi) div 2
    let i=k*4
    let code=ord(vocab[i])+256*ord(vocab[i+1])+65536*ord(vocab[i+2])
    if code<=r: lo=k
    else: hi=k
  vocab[lo*4+3]

proc category(s:string,i:int):char {.inline.} =
  if i>=s.len: return '\0'
  if ord(s[i])<128: kind(ord(s[i]))
  else: kind(int(runeAt(s,i)))

proc advance(s:string,i:int):int {.inline.} =
  if ord(s[i])<128: i+1 else: min(s.len,i+runeLenAt(s,i))

proc boundary(s:string,a:int):int =
  let k=category(s,a)
  let j=advance(s,a)
  if k=='N':
    result=j
    for _ in 1..2:
      if category(s,result)=='N': result=advance(s,result)
    return
  let pre=k in {'P','W','M'}
  var i=if pre and category(s,j) in {'U','L','A','M'}:j else:a
  if category(s,i) in {'U','L','A','M'}:
    while category(s,i) in {'U','A','M'}: i=advance(s,i)
    while category(s,i) in {'L','A','M'}: i=advance(s,i)
    if i<s.len and s[i]=='\'':
      for suffix in ["'s","'t","'m","'d","'re","'ve","'ll"]:
        if s.len-i>=suffix.len and s[i..<i+suffix.len].toLowerAscii==suffix:
          i+=suffix.len
          break
    return i
  if k=='P' or (s[a]==' ' and category(s,j) in {'P','M'}):
    i=if k=='P':a else:j
    while category(s,i) in {'P','M'}: i=advance(s,i)
    while i<s.len and s[i] in {'\r','\n','/'}: inc i
    return i
  var lastNewline=a
  var prior=a
  i=a
  while category(s,i) in {'W','R'}:
    prior=i
    i=advance(s,i)
    if s[prior] in {'\n','\r'}: lastNewline=i
  if lastNewline>a: return lastNewline
  if i<s.len and prior>a: return prior
  max(j,i)

proc tokenCount*(s:string):int64 =
  var ready {.global.}:bool
  if not ready:
    prepare()
    ready=true
  var i=0
  while i<s.len:
    let stop=boundary(s,i)
    result+=pieces(s,i,stop)
    i=stop
