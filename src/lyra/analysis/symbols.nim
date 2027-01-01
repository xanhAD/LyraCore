## A non-executing lexical index. All offsets are measured in original source lines.
import std/[strutils, tables]
import ../engine/workspace
when not defined(lyraPortable):
  import nimast

type
  Symbol* = object
    name*, kind*, signature*: string
    first*, last*: int
  Lexer = object
    closing: string
    depth: int
  Token = tuple[word: string, col: int]

const
  IdStart = Letters + {'_', '$', '\x80'..'\xff'}
  IdChar = IdStart + Digits
  NimExt = [".nim", ".nimble", ".nims"]
  Python = [".py", ".pyi"]
  Lua = [".lua", ".luau"]
  Modifiers = ["pub", "public", "protected", "private", "export", "async", "default",
    "static", "abstract", "inline", "override", "final", "suspend", "sealed",
    "open", "unsafe", "virtual", "mut", "extern", "internal", "local", "partial",
    "constexpr", "explicit", "readonly", "declare", "data", "native", "comptime"]

proc mask(lex: var Lexer, s, ext: string): string =
  ## Hide comments and literals without moving columns. Carry block state across lines.
  result = repeat(' ', s.len)
  let nim = ext in NimExt
  let python = ext in Python
  let lua = ext in Lua
  let hashComments = nim or python or ext in [".sh", ".rb", ".php"]
  var i = 0
  template at(pat: string): bool = continuesWith(s, pat, i)
  while i < s.len:
    if lex.closing.len > 0:
      if lex.closing == "]#" and at("#["):
        inc lex.depth
        i += 2
      elif at(lex.closing):
        i += lex.closing.len
        if lex.depth > 0: dec lex.depth
        else: lex.closing.setLen(0)
      else: inc i
    elif nim and at("#["):
      lex.closing = "]#"
      i += 2
    elif lua and at("--[["):
      lex.closing = "]]"
      i += 4
    elif lua and at("[["):
      lex.closing = "]]"
      i += 2
    elif not (nim or python or lua) and at("/*"):
      lex.closing = "*/"
      i += 2
    elif (hashComments and s[i] == '#') or (lua and at("--")) or
        (not (nim or python or lua or ext in [".rb", ".sh"]) and at("//")):
      break
    elif at("\"\"\"") or (python and at("'''")):
      lex.closing = s[i .. i+2]
      i += 3
    elif s[i] in {'"', '\'', '\x60'} and not (nim and s[i] == '\x60') and
        not (ext == ".rs" and s[i] == '\'' and i+2 < s.len and s[i+2] != '\'') and
        not (nim and s[i] == '\'' and i>0 and s[i-1] in Digits):
      let quote = s[i]
      inc i
      while i < s.len:
        if s[i] == '\\': i += 2
        elif s[i] == quote:
          inc i
          break
        else: inc i
    else:
      result[i] = s[i]
      inc i

proc masked*(lines: seq[string], ext: string): seq[string] =
  var lex: Lexer
  for line in lines: result.add lex.mask(line, ext)

iterator identifiers*(line: string): string =
  var i = 0
  while i < line.len:
    if line[i] in IdStart:
      let start = i
      while i < line.len and line[i] in IdChar: inc i
      yield line[start ..< i]
    else: inc i

proc tokens(s: string): seq[Token] =
  var i = 0
  while i < s.len and result.len < 256:
    let start = i
    if s[i] in IdStart:
      while i < s.len and s[i] in IdChar: inc i
    elif s[i] == '\x60':
      inc i
      while i < s.len and s[i] != '\x60': inc i
      if i < s.len: inc i
    else:
      inc i
      if s[start] in Whitespace: continue
    result.add (s[start ..< i], start)

proc nimName*(name: string): string =
  if name.len == 0: return ""
  name[0] & name[1..^1].replace("_","").toLowerAscii

proc identifierKey*(name,ext:string):string =
  if ext in NimExt: nimName(name) else: name

proc sameName*(a,b,ext: string): bool =
  if ext in NimExt: nimName(a) == nimName(b) else: a == b

proc declaration(s, ext: string, inTypes: bool): tuple[kind, name: string] =
  let t = tokens(s)
  if t.len == 0: return
  template word(n: int): string = (if (n) < t.len: t[n].word else: "")
  var k = 0
  while word(k) in Modifiers:
    if word(k) == "pub" and word(k+1) == "(":
      while k < t.len and word(k) != ")": inc k
    inc k
  let key = word(k)
  let nim = ext in NimExt
  if nim:
    if key in ["proc","func","method","macro","iterator","template","converter",
               "type","const","let","var","distinct"]:
      if word(k+1).len > 0: result = (key, word(k+1))
    elif inTypes and ("=" in s):
      result = ("type", key)
  elif key in ["def","class","interface","trait","object","enum","struct","namespace",
               "union","module","protocol","record","fn","fun","func","function","type","impl"]:
    var n = k + 1
    if ext == ".go" and key == "func" and word(n) == "(":
      while n < t.len and word(n) != ")": inc n
      inc n
    if word(n) in ["&", "*"]: inc n
    if ext in Lua or ext == ".rb":
      while word(n+1) in [".",":"]: n += 2
    result = (key, word(n))
  elif key in ["const","let","var","val","alias"] and word(k+1).len > 0:
    result = ((if "=>" in s or "function" in s: "function" else: key), word(k+1))
  elif word(k+1) == "=" and word(k+2) == "function":
    result = ("function", key)
  elif ext notin Python and ext notin Lua and ext notin [".rb",".rs",".go",".zig"] and
      key notin ["return","if","else","while","for","do","switch","catch","throw",
                 "new","match","case","assert","await","try","import","from","use"]:
    for n in k ..< t.len:
      if word(n) in ["=", ".", ";", "{", "}", "->", "!"]: break
      if word(n) == "(" and n > k:
        let name = word(n-1)
        if name notin ["if","for","switch","while","catch","when","match"] and
            ('{' in s or n > k+1 or s.endsWith("(") or s.endsWith(")")) and
            (n > k+1 or not s.endsWith(";")):
          result = ("function", name)
        break
  result.name = result.name.strip(chars={'\x60'})
  if result.name.len == 0 or result.name.len > 160 or
      (result.name[0] notin IdStart and not (nim and '\x60' in s)):
    result = ("","")

proc indentation(s: string): int =
  while result < s.len and s[result] in {' ', '\t'}: inc result

proc lexicalSymbols(lines: seq[string], ext: string): seq[Symbol] =
  let code = masked(lines, ext)
  let indented = ext in NimExt or ext in Python or ext == ".rb" or ext in Lua
  var braces: seq[(int,int)]
  var closing = initTable[(int,int),int]()
  var next = newSeq[int](code.len)
  var stack: seq[int]
  for i in countdown(code.high, 0):
    if code[i].strip.len == 0: continue
    let spaces = indentation(code[i])
    while stack.len > 0 and indentation(code[stack[^1]]) > spaces: discard stack.pop()
    next[i] = if stack.len > 0: stack[^1] else: code.len
    stack.add i
  if not indented:
    for i,line in code:
      for col,c in line:
        if c == '{': braces.add (i,col)
        elif c == '}' and braces.len > 0: closing[braces.pop()] = i
  var typesAt = -1
  var skipHeader = -1
  for i,raw in code:
    if i <= skipHeader or raw.len > 16384: continue
    let s = raw.strip()
    if s.len == 0: continue
    let spaces = indentation(raw)
    if spaces <= typesAt: typesAt = -1
    if ext in NimExt and s == "type":
      typesAt = spaces
      continue
    let (kind, name) = declaration(s, ext, typesAt >= 0)
    if name.len == 0: continue
    if spaces > 0 and kind in ["const","let","var","val"]: continue
    var last = i
    var signature = ""
    var balance = 0
    var foundBody = false
    var headEnd = i
    for j in i .. min(i+30, code.high):
      var finish = code[j].len
      for col, ch in code[j]:
        case ch
        of '(', '[': inc balance
        of ')', ']': balance = max(0,balance-1)
        of '=':
          if balance == 0 and ext in NimExt and kind notin ["type","const","let","var"]:
            finish = col + 1
            foundBody = true
            break
        of ':':
          if balance == 0 and ext in Python:
            finish = col+1
            foundBody = true
            break
        of '{':
          if balance == 0 and not indented:
            finish = col
            last = closing.getOrDefault((j,col), j)
            foundBody = true
            break
        else: discard
      if signature.len < 512:
        let part = lines[j][0 ..< finish].strip
        if j == i and kind in ["const","let","var","val"] and '=' in part:
          signature.add " " & part.split('=',1)[0].strip
        else:
          signature.add " " & part
      headEnd = j
      if foundBody: break
      if balance == 0:
        if not indented and j < code.high and code[j+1].strip.startsWith("{"): continue
        break
    skipHeader = headEnd
    if indented:
      var stop = next[i]
      while stop <= headEnd and stop > i: stop = next[stop]
      last = max(headEnd, stop-1)
      if stop < code.len and (ext in Lua or ext == ".rb") and
          code[stop].strip.startsWith("end"): last = stop
      while last > headEnd and lines[last].strip.len == 0: dec last
    if kind == "function" and not foundBody and not indented and
        "=>" notin s and "function" notin s and ext notin [".kt",".sh"]: continue
    result.add Symbol(name: name, kind: kind, first: i+1, last: max(last,headEnd)+1,
        signature: capped(signature.strip, 320))

proc parseSymbols*(lines: seq[string], ext: string): seq[Symbol] =
  when not defined(lyraPortable):
    if ext in NimExt:
      try:
        let decls = nimDeclarations(lines)
        var byLine = initTable[int,Symbol]()
        for s in lexicalSymbols(lines,ext): byLine[s.first] = s
        for d in decls:
          if d.first notin 1..lines.len: continue
          let fallback = byLine.getOrDefault(d.first)
          let head = if fallback.signature.len > 0: fallback.signature
                     else: capped(lines[d.first-1].strip,320)
          let last = if d.last > d.first: d.last else: max(d.first,fallback.last)
          result.add Symbol(name:d.name,kind:d.kind,signature:head,first:d.first,
            last:min(last,lines.len))
        return
      except CatchableError:
        discard # editors routinely send unfinished declarations
  result = lexicalSymbols(lines,ext)

proc outline*(text:string, symbols:seq[Symbol]): string =
  let lines = text.splitLines
  if symbols.len == 0:
    return "[No recognized declarations, preview]\n" & capped(lines[0 ..< min(20,lines.len)].join("\n"), 2000)
  for sym in symbols:
    result.add $sym.first & "-" & $sym.last & "  " & sym.signature
    if sym.last > sym.first: result.add " …"
    result.add '\n'
    if result.len > MaxReply: return capped(result)

proc outline*(text,ext:string):string = outline(text,parseSymbols(text.splitLines,ext))

proc numbered*(lines: seq[string], first, last: int): string =
  for n in first..last:
    result.add $n & ": " & lines[n-1] & "\n"
    if result.len > MaxReply: return capped(result)

proc symbolSelection*(text, ext, name: string, occurrence:int, symbols:seq[Symbol]):
    tuple[body: string, ranges: seq[tuple[first, last: int]]] =
  let lines = text.splitLines
  var matches = 0
  for sym in symbols:
    if sameName(sym.name, name, ext):
      inc matches
      if occurrence != 0 and occurrence != matches: continue
      result.ranges.add (sym.first, sym.last)
      result.body.add "Symbol '" & sym.name & "' found at lines " & $sym.first & "-" & $sym.last & "\n"
      result.body.add numbered(lines, sym.first, sym.last)
      if result.body.len > MaxReply:
        result.body = capped(result.body)
        result.ranges.setLen(0)
        return
  if result.body.len == 0: fail("Symbol '" & name & "' was not found")

proc symbolText*(text, ext, name: string, occurrence = 0): string =
  symbolSelection(text,ext,name,occurrence,parseSymbols(text.splitLines,ext)).body

proc callsName*(code:seq[string],line:int,ext,name:string):bool =
  ## Only inspect masked source. A reference in a binding or an expression
  ## is not necessarily a call. Recognize f(...), obj.f (...) and f[T](...).
  let row=code[line]
  var i=0
  while i<row.len:
    if row[i] notin IdStart:
      inc i
      continue
    let first=i
    while i<row.len and row[i] in IdChar: inc i
    if not sameName(row[first..<i],name,ext): continue
    var j=i
    while j<row.len and row[j] in Whitespace: inc j
    # Nim allows calls with the receiver as the only argument, e.g. x.total.
    # Field access has the same spelling, so these are candidate uses.
    if ext in NimExt and first>0 and row[first-1]=='.' and
        (j==row.len or row[j] in {',',')',']','}','.'}): return true
    if j<row.len and row[j]=='[' and ext in NimExt:
      let close=row.find(']',j)
      if close>=0: j=close+1
    if j+1<row.len and row[j]=='?' and row[j+1]=='.': j+=2
    while j<row.len and row[j] in Whitespace: inc j
    if j<row.len and row[j]=='(': return true
    if j==row.len and line+1<code.len and code[line+1].strip.startsWith("("): return true
