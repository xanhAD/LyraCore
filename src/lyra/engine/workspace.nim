## Workspace boundaries, discovery and bounded UTF-8 I/O shared by every tool.
import std/[os, strutils, json, algorithm, tempfiles]
from std/unicode import validateUtf8
export json

const
  Version* = "0.4.1"
  MaxRead* = 8 * 1024 * 1024
  CompactBytes* = 3200
  MaxReply* = 512 * 1024
  MaxSource* = 1024 * 1024
  SourceExt* = [".nim", ".nims", ".nimble", ".py", ".pyi", ".rs", ".go", ".js",
    ".mjs", ".cjs", ".jsx", ".ts", ".tsx", ".java", ".kt", ".kts", ".cpp",
    ".cxx", ".cc", ".c", ".h", ".hpp", ".cs", ".rb", ".php", ".lua", ".luau",
    ".swift", ".dart", ".sh", ".scala", ".zig", ".vue", ".svelte"]
  Skip = [".git", ".hg", ".svn", ".lyracore", ".venv", "venv",
    "__pycache__", "node_modules", ".cache", "nimcache", "nimbledeps", ".idea",
    ".next", "dist", "build", "target", "coverage", ".pytest_cache", "vendor"]
  Binary = [".exe", ".dll", ".a", ".so", ".dylib", ".obj", ".o", ".bin", ".pyc",
    ".png", ".jpeg", ".jpg", ".gif", ".ico", ".webp", ".mp3", ".mp4", ".zip",
    ".7z", ".tar", ".gz", ".woff", ".ttf", ".db", ".pdf", ".class", ".wasm", ".age"]

type
  Workspace* = ref object
    root*, state*: string
    allowRun*, persist*, compact*: bool
    pageSize*, maxFiles*, budget*: int
    ignores*: seq[string]
  Listing* = object
    paths*: seq[string]
    limited*: bool
    skipped*: int

proc fail*(msg: string) {.noreturn.} =
  raise newException(ValueError, msg)

proc slash*(s: string): string = s.replace('\\','/')
const BytesPerToken* = 4
proc estimatedTokens*(bytes: int64): int64 =
  bytes div BytesPerToken + int64(bytes mod BytesPerToken != 0)
proc estimate*(s: string): int = estimatedTokens(s.len).int

proc prefix*(s: string, limit: int): string =
  var n = min(s.len, max(limit, 0))
  while n > 0 and n < s.len and (ord(s[n]) and 0xc0) == 0x80: dec n
  s[0 ..< n]

proc capped*(s: string, limit = MaxReply): string =
  if s.len <= limit: return s
  const note = "\n[output limited, narrow the request]"
  if limit <= note.len: return prefix(note, limit)
  prefix(s, limit - note.len) & note

proc compactReply*(s: string): string =
  ## Show a recoverable preview, preferably ending at a whole line.
  if s.len<=CompactBytes: return s
  const note="\n[Preview. Narrow the request or set force_full=true.]"
  result=prefix(s,CompactBytes-note.len)
  let last=result.rfind('\n')
  if last>result.len div 2: result.setLen(last)
  result.add note

proc atomicWrite*(path, data: string) =
  createDir(path.parentDir)
  let (f, tmp) = createTempFile(".lyra-", ".tmp", path.parentDir)
  try:
    try: f.write(data)
    finally: f.close()
    moveFile(tmp, path)
  finally:
    if fileExists(tmp): removeFile(tmp)

proc readText*(path: string, ceiling = MaxRead, keepBom = false): string =
  let f = open(path, fmRead)
  defer: f.close()
  let n = f.getFileSize()
  if n < 0 or n > ceiling: fail("File exceeds the " & $ceiling & " byte limit")
  result = newString(n.int)
  if n > 0 and f.readBuffer(addr result[0], n.int) != n.int:
    fail("File changed while reading, retry")
  if '\0' in result or validateUtf8(result) != -1: fail("Expected UTF-8 text")
  if result.count('\n') + result.count('\r') > 400000: fail("Too many lines")
  if not keepBom: result.removePrefix("\xEF\xBB\xBF")

proc safeName(name: string): bool =
  let n = name.toLowerAscii
  if n in [".git", ".hg", ".svn", "secrets", ".ssh", ".aws", ".gnupg", ".npmrc",
           ".netrc", ".pypirc", "id_rsa", "id_ed25519", "id_ecdsa", ".lyracore"]:
    return false
  if n.startsWith(".env") or ".env." in n or n.endsWith(".env") or "credentials" in n or
      n.splitFile.ext in [".pem", ".key", ".pfx", ".p12", ".jks", ".agekey"]: return false
  when defined(windows):
    if n.endsWith(' ') or n.endsWith('.') or ':' in n or '~' in n or
       n.split('.')[0] in ["con","prn","aux","nul","com1","lpt1"]: return false
  true

proc glob(pattern, value: string): bool =
  ## Iterative wildcard matcher. No regex compilation for untrusted rules.
  var p, i, retry: int
  var star = -1
  while i < value.len:
    if p < pattern.len and (pattern[p] == '?' or pattern[p] == value[i]):
      inc p
      inc i
    elif p < pattern.len and pattern[p] == '*':
      star = p
      retry = i
      inc p
    elif star >= 0:
      inc retry
      i = retry
      p = star + 1
    else: return false
  while p < pattern.len and pattern[p] == '*': inc p
  p == pattern.len

proc ignored(w: Workspace, rel: string): bool =
  for rule in w.ignores:
    let neg = rule.startsWith("!")
    let pat = if neg: rule[1..^1] else: rule
    let subject = if '/' in pat: rel else: rel.extractFilename
    if glob(pat, subject) or (pat.startsWith("**/") and glob(pat[3..^1], subject)):
      result = not neg

proc resolve*(w: Workspace, path: string, directory = false): string =
  if path.len == 0 or '\0' in path or '\n' in path or '\r' in path: fail("Invalid path")
  when defined(windows):
    if path.startsWith("\\\\") or path.startsWith("//") or ('*' in path) or ('?' in path):
      fail("Unsupported path")
  result = normalizedPath(absolutePath(path, w.root))
  if not result.isRelativeTo(w.root): fail("Path is outside workspace")
  var current = w.root
  var relative = ""
  for part in result.relativePath(w.root).slash.split('/'):
    if part in ["", "."]: continue
    if part == ".." or not safeName(part): fail("Protected path")
    current = current / part
    if symlinkExists(current): fail("Links and junctions are excluded")
    if relative.len > 0: relative.add '/'
    relative.add part
    if w.ignored(relative): fail("Ignored by project rules")
  if directory:
    if not dirExists(result): fail("Directory not found")
  elif not fileExists(result): fail("File not found")

proc newWorkspace*(root = ".", allowRun = false, persist = false,
                   stateDir = ""): Workspace =
  if not dirExists(root): fail("Workspace does not exist")
  result = Workspace(root: expandFilename(root).normalizedPath, allowRun: allowRun,
    persist: persist, compact: true, maxFiles: 5000, pageSize: 80, budget: 1000,
    state: if stateDir.len > 0: stateDir else: getCacheDir() / "lyracore")
  for name in [".gitignore", ".lyraignore"]:
    let path = result.root / name
    if not fileExists(path) or symlinkExists(path): continue
    for line in readText(path, 256*1024).splitLines:
      let rule = strutils.strip(line)
      if rule.len > 0 and rule[0] != '#' and rule.len <= 512:
        result.ignores.add rule.strip(chars = {'/'})
  let cfg = result.root / "lyracore.json"
  if fileExists(cfg) and not symlinkExists(cfg):
    let settings = parseJson(readText(cfg, 65536))
    if settings.kind != JObject: fail("Expected a JSON object in lyracore.json")
    result.pageSize = clamp(settings{"page_size"}.getInt(80), 5, 500)
    result.maxFiles = clamp(settings{"max_files"}.getInt(5000), 1, 50000)
    result.budget = clamp(settings{"repo_map_budget"}.getInt(1000), 32, 50000)
    result.compact = settings{"compact_output"}.getBool(true)
    if settings{"ignore"}.getElems.len > 0:
      for entry in settings["ignore"]:
        if entry.getStr.len in 1..512: result.ignores.add entry.getStr

proc config*(w: Workspace): JsonNode =
  %*{"root": w.root, "allow_run": w.allowRun, "persistent_index": w.persist,
     "page_size": w.pageSize, "max_files": w.maxFiles, "repo_map_budget": w.budget,
     "compact_output": w.compact, "ignore": w.ignores, "max_read_bytes": MaxRead}

proc listFiles*(w: Workspace, base: string, depth = 32, sourceOnly = false): Listing =
  let start = w.resolve(base, true)
  var queue = @[(start, 0)]
  var index, visited: int
  while index < queue.len:
    let (dir, level) = queue[index]
    inc index
    var children: seq[(PathComponent, string)]
    try:
      for kind, path in walkDir(dir, checkDir = true):
        inc visited
        if visited > 100000:
          result.limited = true
          break
        children.add (kind, path)
    except OSError:
      inc result.skipped
    children.sort(proc(a, b: (PathComponent,string)): int = cmp(a[1], b[1]))
    for (kind, path) in children:
      let name = path.extractFilename
      if kind in {pcLinkToFile, pcLinkToDir} or not safeName(name) or
          symlinkExists(path) or w.ignored(path.relativePath(w.root).slash): continue
      if kind == pcDir:
        if level < depth and name notin Skip: queue.add (path, level+1)
      else:
        let ext = path.splitFile.ext.toLowerAscii
        if ext in Binary or (sourceOnly and ext notin SourceExt): continue
        if result.paths.len >= w.maxFiles:
          result.limited = true
          return
        result.paths.add path
    if result.limited: break
