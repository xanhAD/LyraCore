## Session views have their own bounded clock. A digest is sufficient for a
## repeat check. Only retain full baselines when they fit the diff budget.
import std/[tables, deques]
{.push warning[Deprecated]: off.}
import std/sha1
{.pop.}

const
  HistorySize = 256
  TextBudget = 8 * 1024 * 1024
  BaselineLimit = 128 * 1024

type
  Revision* = enum initial, identical, edited, refreshed
  Change* = object
    status*: Revision
    before*: string
  Snapshot = object
    signature: SecureHash
    baseline: string
    recent: bool
  Span* = tuple[first, last: int]
  Coverage = object
    version: SecureHash
    spans: seq[Span]
  ViewStore* = object
    mappedFiles*:string
    ranges: Table[string, Coverage]
    excerpts: Table[string, tuple[version, body:SecureHash]]
    clock: Deque[string]
    journal: Table[string,Snapshot]
    used: int

proc reclaim(store: var ViewStore, extra: int) =
  while store.clock.len >= HistorySize or store.used+extra > TextBudget:
    let cursor = store.clock.popFirst()
    if store.journal[cursor].recent:
      store.journal[cursor].recent = false
      store.clock.addLast cursor
    else:
      store.used -= store.journal[cursor].baseline.len
      store.journal.del(cursor)

proc observe*(store: var ViewStore, request, view: string): Change =
  let key = $secureHash(request)
  let signature = secureHash(view)
  if store.journal.hasKey(key):
    let old = store.journal[key]
    if old.signature == signature:
      store.journal[key].recent = true
      return Change(status:identical)
    if old.baseline.len > 0:
      result = Change(status:edited,before:old.baseline)
    else: result.status = refreshed
    store.used -= old.baseline.len
    store.journal.del key
    let n = store.clock.len
    for i in 0..<n:
      let prior = store.clock.popFirst()
      if prior != key: store.clock.addLast prior
  let keep = if view.len <= BaselineLimit: view else: ""
  store.reclaim(keep.len)
  store.journal[key] = Snapshot(signature:signature,baseline:keep,recent:true)
  store.clock.addLast key
  store.used += keep.len

proc seenResult*(store: var ViewStore, request, response: string): bool =
  ## Discovery responses need equality checks only, never a copy of the source.
  store.observe("result/" & request, $secureHash(response)).status == identical

proc fileVersion*(text: string): SecureHash = secureHash(text)

proc fingerprint*(stamp:SecureHash):string = $stamp

proc recordRange*(store: var ViewStore, path: string, version: SecureHash, first,last: int): seq[Span] =
  ## Track only delivered, contiguous source ranges, scoped to this file version.
  ## Return the parts of the current request already present in the session.
  if path notin store.ranges and store.ranges.len >= 64: store.ranges.clear()
  var current = store.ranges.getOrDefault(path)
  if current.version != version: current = Coverage(version:version)
  var merged: seq[Span]
  var lo=first
  var hi=last
  var inserted=false
  for span in current.spans:
    if span.first <= last and span.last >= first:
      result.add (max(first,span.first),min(last,span.last))
    if span.last < lo-1:
      merged.add span
    elif span.first > hi+1:
      if not inserted:
        merged.add (lo,hi)
        inserted=true
      merged.add span
    else:
      lo=min(lo,span.first)
      hi=max(hi,span.last)
  if not inserted: merged.add (lo,hi)
  if merged.len > 32: merged = @[(first,last)]
  store.ranges[path] = Coverage(version:version,spans:merged)

type
  FileStamp* = SecureHash
  Fragment* = object
    ## Half-open byte offsets in a generated reply. No source is stored here.
    path*:string
    stamp*:FileStamp
    first*,last*,start*,stop*:int
    excerpt*,secondary*:bool

proc overlaps*(store:ViewStore,path:string,version:FileStamp,first,last:int):seq[Span] =
  let current=store.ranges.getOrDefault(path)
  if current.version!=version: return
  for span in current.spans:
    if span.first<=last and span.last>=first:
      result.add (max(first,span.first),min(last,span.last))

proc delivered*(store:ViewStore,part:Fragment):bool =
  let prior=store.overlaps(part.path,part.stamp,part.first,part.last)
  prior.len==1 and prior[0]==(part.first,part.last)

proc seenExcerpt*(store:ViewStore,part:Fragment,body:string):bool =
  let key=part.path & ":" & $part.first
  store.excerpts.hasKey(key) and store.excerpts[key]==(part.stamp,secureHash(body))

proc remember*(store:var ViewStore,part:Fragment,body:string) =
  if part.excerpt:
    # A stripped search hit is useful for a second search, never proof that
    # a complete source line (including indentation) has been delivered.
    if store.excerpts.len>=512: store.excerpts.clear()
    store.excerpts[part.path & ":" & $part.first]=(part.stamp,secureHash(body))
  else:
    discard store.recordRange(part.path,part.stamp,part.first,part.last)
