## Parse only. No imports are resolved and no macros or project scripts run.
import compiler/[ast, parser, idents, options, lineinfos]
import std/strutils

type NimDecl* = tuple[name,kind:string, first,last:int]

proc identName(n: PNode): string =
  case n.kind
  of nkIdent: result = n.ident.s
  of nkPostfix: result = identName(n[1])
  of nkPragmaExpr: result = identName(n[0])
  of nkAccQuoted:
    for child in n: result.add identName(child)
  else: discard

proc observe(conf: ConfigRef, info: TLineInfo, msg: TMsgKind, arg: string) =
  if msg in errMin..errMax: raise newException(ValueError,"Incomplete Nim source")

proc collect(n: PNode, declarations: var seq[NimDecl], local = false) =
  template record(id: PNode, tag: string) =
    let name = identName(id)
    let first = n.info.line.int
    if name.len > 0 and first > 0:
      declarations.add (name,tag,first,max(first,n.endInfo.line.int))
  case n.kind
  of nkProcDef, nkFuncDef, nkConverterDef, nkIteratorDef, nkMethodDef,
     nkMacroDef, nkTemplateDef:
    record(n[0], ($n.kind)[2 .. ^4].toLowerAscii)
    collect(n[^1],declarations,true)
  of nkTypeDef:
    record(n[0],"type")
  of nkConstDef:
    if not local: record(n[0],"const")
  of nkLetSection, nkVarSection:
    if not local:
      for child in n:
        if child.kind == nkIdentDefs:
          for i in 0 ..< child.len-2:
            let name = identName(child[i])
            if name.len > 0: declarations.add (name, (if n.kind==nkLetSection: "let" else:"var"),
              child.info.line.int, max(child.info.line.int,child.endInfo.line.int))
  of nkStmtList, nkStmtListExpr, nkTypeSection, nkConstSection, nkWhenStmt,
     nkElifBranch, nkElse, nkBlockStmt:
    for child in n: collect(child,declarations,local)
  else: discard

proc nimDeclarations*(lines: seq[string]): seq[NimDecl] =
  if lines.len >= 65000: raise newException(ValueError,"Too many source lines")
  var nesting = 0
  for line in lines:
    if line.len > 16384: raise newException(ValueError,"Long line")
    for ch in line:
      if ch in {'(', '[', '{'}: inc nesting
      if ch in {')', ']', '}'}: nesting = max(0,nesting-1)
      if nesting > 96: raise newException(ValueError,"Deep nesting")
  let conf = newConfigRef()
  conf.writelnHook = proc(s: string) = discard
  let tree = parser.parseString(lines.join("\n"),newIdentCache(),conf,
                                filename="lyra_source.nim", errorHandler=observe)
  collect(tree,result)
