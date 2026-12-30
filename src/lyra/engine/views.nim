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
  ViewStore* = object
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
