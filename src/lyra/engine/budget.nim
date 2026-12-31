## Ordinary text tokens only. Keep the independent hard byte cap.
import std/strutils
import workspace, tokenizer

const
  ReadBudget* = 900
  LogBudget* = 1200

proc fits*(text:string,limit:int):bool =
  limit<=0 or (text.len<=CompactBytes and (text.len<=limit or tokenCount(text)<=limit))

proc fitText*(text:string,limit:int,note="\n[Preview. Narrow the request or set force_full=true.]"):string =
  if text.fits(limit): return text
  var lo=0
  var hi=min(text.len,CompactBytes-note.len)
  result=note
  while lo<=hi:
    let mid=(lo+hi) div 2
    let sample=prefix(text,mid) & note
    if sample.fits(limit):
      result=sample
      lo=mid+1
    else: hi=mid-1
  let n=result.len-note.len
  if n>0:
    let last=result.rfind('\n',0,n-1)
    if last>n div 2:
      let row=result[0..<last] & note
      if row.fits(limit): result=row
