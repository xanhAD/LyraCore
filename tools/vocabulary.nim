## Regenerate data/o200k.bin with:
## nim c -r tools/vocabulary.nim o200k_base.tiktoken UnicodeData.txt
## OpenAI merge ranks and Unicode character data are covered in LICENSE.
import std/[os,strutils,base64]

proc category(s:string):char =
  case s
  of "Lu","Lt": 'U'
  of "Ll": 'L'
  of "Lm","Lo": 'A'
  of "Mc","Mn","Me": 'M'
  of "Nd","Nl","No": 'N'
  of "Zs","Zl","Zp": 'W'
  else: 'P'

var cats=newString(0x110000)
for c in cats.mitems: c='P'
var rangeStart=0
for line in lines(paramStr(2)):
  let fields=line.split(';',3)
  let code=fromHex[int](fields[0])
  if fields[1].endsWith(", First>"): rangeStart=code
  let start=if fields[1].endsWith(", Last>"):rangeStart else:code
  for i in start..code: cats[i]=category(fields[2])
for i in [9,10,11,12,13,133]: cats[i]='W'
var data="LYR2\0\0\0\0"
for i,c in cats:
  if i==0 or c!=cats[i-1]:
    for n in 0..2: data.add char((i shr (8*n)) and 255)
    data.add c
let offset=data.len
for n in 0..3: data[4+n]=char((offset shr (8*n)) and 255)
var count=0
for line in lines(paramStr(1)):
  let pair=line.split(' ')
  if pair.len<2: continue
  let token=decode(pair[0])
  doAssert parseInt(pair[1])==count and token.len in 1..128
  data.add char(token.len)
  data.add token
  inc count
doAssert count==199998
createDir("data")
writeFile("data/o200k.bin",data)
echo count," ranks in ",data.len," bytes"
