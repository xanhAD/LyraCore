import std/[os, strutils]
import lyra/engine/[workspace, state]
import lyra/mcp/[tools, protocol]
import lyra/app/[integration, terminal, dashboard, clients, hooks]
import lyra/engine/tokenizer
import lyra/app/usage
when defined(windows): import lyra/engine/sessions
when defined(windows): import lyra/app/updates

const Help = "LyraCore " & Version & """  •  local code navigation for MCP
Usage: lyracore [command] [--root PATH] [--persist] [--allow-run]

  mcp | server                Serve JSON-RPC on stdio (default)
  tools                       List MCP tools and schemas
  call TOOL [JSON]            Call a tool once with a JSON arguments object
  map [budget] | tree [depth] Inspect the project
  read PATH [first [last]]    Read text or PATH#L10-25
  outline PATH                List declarations
  symbol PATH NAME [index]    Print a definition or a specific overload
  find NAME | refs NAME       Find definitions or code references
  context NAME | search TEXT  Inspect a symbol or find literal text
  update --check              Check GitHub for a newer stable Windows build
  count                       Count o200k_base text tokens from stdin
  inspect "task keywords"     Find relevant implementations and use sites
  resume                      Last inspected locations and check result
  check "build" "test"        Run 1–8 explicit commands, stop at first failure
  focus "task keywords"       Rank relevant project code
  hooks on|off|status --client ID  Project build filter (codex, cursor, claude-code)
  filter [mode]               Filter log data from stdin
  run COMMAND                 Run a shell command, retain exit status (600s)
  status | stats              Inspect settings or accumulated local counters
  web [port]                  Replace the local dashboard on this port (default 4242)
  ui [port]                   Same dashboard with a free port by default
  changes                     Show project changes since the last complete checkpoint
  semantic [on|off]           Rank task matches using local project vocabulary
  stats --codex               Read local Codex chat totals on demand
  doctor [--client ID]        Diagnose live MCP and build filtering
  stats --tools               Rank MCP tools by reply tokens
  memory [on|off]             Reuse the project symbol index between local sessions
  cache-prune [limit] [days]  Prune the optional persistent index
  clean [--stats|--cache]     Clear project counters or index (default both)
  setup [PROJECT] [--filter-builds]  Connect once and optionally filter builds
  setup [PROJECT] --client ID Register with cursor, vscode, claude or claude-code
  on | off                    Add/remove the managed AGENTS.md section
  output [on|off]             Get/set compact mode in lyracore.json
  client-config [--client ID] Print JSON for stdio (default mcpServers)
  install | uninstall         Register/remove lyracore in Codex for this user
  --version | --help          Version or usage

Paths must stay inside the workspace. --persist enables a disk symbol index.
--allow-run grants shell access to the MCP client. Only use with trusted clients."""

proc main() =
  let args = commandLineParams()
  var root = "."
  var clientId = ""
  var inputs: seq[string]
  var persist, allowRun, hasRoot, filterBuilds: bool
  var i = 0
  while i < args.len:
    let arg = args[i]
    case arg
    of "--client":
      inc i
      if i >= args.len: fail("Missing client name")
      clientId = args[i].toLowerAscii
    of "--root":
      inc i
      if i >= args.len: fail("Missing --root directory")
      root = args[i]
      hasRoot = true
    of "--filter-builds": filterBuilds=true
    of "--persist": persist = true
    of "--allow-run": allowRun = true
    of "--help","-h","help":
      echo Help
      return
    of "--version","version","-v":
      echo "lyracore ",Version
      return
    of "run","check":
      if inputs.len == 0:
        inputs.add args[i..^1]
        break
      inputs.add arg
    else:
      if arg.startsWith("--root="):
        root = arg[7..^1]
        hasRoot = true
      else: inputs.add arg
    inc i
  let cmd = if inputs.len > 0: inputs[0] else: "mcp"
  when defined(windows):
    if cmd=="update":
      if inputs.len!=2 or inputs[1] notin ["--check","--apply"]: fail("Usage: lyracore update --check")
      let apply=inputs[1]=="--apply"
      let answer=checkRelease(apply)
      if apply: atomicWrite(updatePath(),$(%*{"status":answer}))
      echo answer
      return
  if filterBuilds and cmd!="setup": fail("--filter-builds is a setup option")
  if cmd=="hook":
    try:
      if inputs.len!=2: return
      let c=parseEnum[Client](inputs[1])
      let req=parseJson(stdin.readAll())
      let plan=rewriteBuild(c,req,getAppFilename())
      if plan.len>0:
        let cwd=req{"cwd"}.getStr(getCurrentDir())
        let context=newEngine(newWorkspace(cwd))
        if context.controls.paused or not context.w.compact:
          echo "{}"
          return
      echo plan
    except CatchableError: echo "{}"
    return
  if cmd=="count":
    echo tokenCount(stdin.readAll())
    return
  if clientId.len > 0 and cmd notin ["setup","client-config","hooks","run","doctor"]: fail("Use --client with setup, hooks or client-config")
  let client = case clientId
    of "": (if cmd == "setup": codex else: generic)
    of "cursor": cursor
    of "vscode": vscode
    of "claude","claude-desktop": claudeDesktop
    of "claude-code": claudeCode
    of "codex": codex
    of "generic": generic
    else: fail("Unknown MCP client")
  if (filterBuilds or cmd=="hooks" or (cmd=="run" and clientId.len>0)) and client notin FilterClients:
    fail("Build filtering needs --client codex, cursor or claude-code")
  if cmd == "setup":
    if inputs.len > 2 or (inputs.len == 2 and (hasRoot or inputs[1].startsWith("-"))):
      fail("Usage: lyracore setup [PROJECT]")
    if inputs.len == 2: root = inputs[1]
    if root.len == 0: fail("Missing project directory")
  let w = newWorkspace(root,allowRun or cmd in ["run","check"],persist)
  let e = newEngine(w)
  proc arg(n:int): string =
    if n >= inputs.len: fail("Missing argument. See lyracore --help")
    inputs[n]
  proc call(name:string, params:JsonNode) =
    let reply = e.invoke(name,params)
    echo reply.text
    if reply.failed: quit(1)
  case cmd
  of "server","mcp": e.serve()
  of "tools": echo pretty(publicCatalog(w.allowRun))
  of "call": call(arg(1), if inputs.len>2: parseJson(arg(2)) else: newJObject())
  of "map": call("project_brief",%*{"max_tokens":if inputs.len>1: parseInt(arg(1)) else: w.budget})
  of "tree": call("list_paths",%*{"max_depth":if inputs.len>1: parseInt(arg(1)) else: 4})
  of "read":
    var a = %*{"file_path":arg(1)}
    if inputs.len > 2: a["start_line"] = %parseInt(arg(2))
    if inputs.len > 3: a["end_line"] = %parseInt(arg(3))
    call("read_view",a)
  of "outline": call("outline_file",%*{"file_path":arg(1)})
  of "symbol":
    var a = %*{"file_path":arg(1),"symbol_name":arg(2)}
    if inputs.len > 3: a["occurrence"] = %parseInt(arg(3))
    call("open_definition",a)
  of "find": call("locate_name",%*{"query":arg(1)})
  of "refs": call("trace_name",%*{"symbol_name":arg(1)})
  of "context": call("symbol_context",%*{"symbol_name":arg(1)})
  of "search": call("search_text",%*{"query":arg(1)})
  of "inspect": call("task_context",%*{"query":arg(1),"inspect":true})
  of "resume": call("project_brief",%*{"resume":true})
  of "check":
    let checks=e.runChecks(inputs[1..^1])
    echo checks.output
    quit(checks.code)
  of "focus": call("task_context",%*{"query":arg(1)})
  of "hooks":
    if inputs.len!=2 or arg(1) notin ["on","off","status"]: fail("Use hooks on|off|status --client ID")
    if arg(1)!="status": client.configureHook(w.root,getAppFilename(),arg(1)=="on")
    let active=client.containsHook(w.root,getAppFilename())
    echo "Build hook: ",(if active:"configured" else:"off")
    if active:
      echo "Filtered builds recorded: ",e.reportData().apps[ord(client)].filteredRuns
      if client==codex: echo "Review the project hook in Codex before its first run."
  of "filter": call("condense_log",%*{"raw_output":stdin.readAll,
      "output_type":if inputs.len>1: arg(1) else: "auto"})
  of "run":
    discard arg(1)
    let shell = if inputs.len == 2: arg(1) else: quoteShellCommand(inputs[1..^1])
    if clientId.len>0:
      e.slot=ord(client)
      inc e.counts.filteredRuns
    # Wrapped builds retain their host's timeout. The MCP run_task cap
    # remains separate, including its requirement for explicit --allow-run.
    let run=e.runSmart(shell,timeout=(if clientId.len>0:0 else:600))
    e.saveStats()
    echo run.output
    quit(run.code)
  of "doctor":
    let selected=if client==generic:codex else:client
    let report=e.reportData()
    let counters=report.apps[ord(selected)]
    echo "LyraCore ",Version," · ",ClientNames[ord(selected)]
    if e.controls.paused: echo "Paused. Resume in Desktop."
    if e.controls.privateMode: echo "Local metrics disabled."
    if not w.compact: echo "Compact output off. Use lyracore output on to enable."
    when defined(windows):
      case serverStatus(e.project,ord(selected),Version)
      of stopped: echo "MCP offline for this folder. Check the client registration and reopen the project."
      of currentServer:
        echo "MCP connected v",Version
        if counters.mcpCalls==0 and not e.controls.privateMode: echo "No tool calls recorded for this client."
      of mixedServers: echo "Mixed MCP versions. Restart the AI client."
      of otherServer: echo "MCP version mismatch. Restart the AI client."
    else: echo "Live connection detection requires Windows."
    if counters.mcpCalls>0: echo "Recorded calls ",counters.mcpCalls," · errors ",counters.mcpErrors
    if selected in FilterClients:
      if not selected.containsHook(w.root,getAppFilename()): echo "Optional build hook off or points to another executable."
      elif e.controls.privateMode: echo "Build hook configured. Metrics disabled."
      elif counters.filteredRuns==0: echo "Build hook configured, no filtered runs recorded. Check approval in the AI client."
      else: echo "Filtered runs ",counters.filteredRuns
  of "status": echo pretty(w.config)
  of "stats":
    if inputs.len==2 and arg(1)=="--codex": echo e.usageSummary()
    elif inputs.len==2 and arg(1)=="--tools": echo e.totals().toolStats()
    else: echo e.totals().stats
  of "changes": call("project_brief",%*{"changes_only":true,"force_full":true})
  of "semantic":
    if inputs.len>2 or (inputs.len==2 and arg(1) notin ["on","off"]): fail("Usage: lyracore semantic [on|off]")
    if inputs.len==2:
      var ctrl=e.readControls()
      ctrl.semantic=arg(1)=="on"
      e.setControls(ctrl)
      discard e.syncControls()
    echo "Local semantic ranking: ",(if e.controls.semantic:"on" else:"off")
  of "memory":
    if inputs.len>2 or (inputs.len==2 and arg(1) notin ["on","off"]): fail("Usage: lyracore memory [on|off]")
    if inputs.len==2: e.remember(arg(1)=="on")
    echo "Project index: ", (if e.remembers: "on" else: "off")
  of "ui", "web":
    let defaultPort = inputs.len == 1 or arg(1) == "--once"
    let port = if defaultPort: (if cmd == "web": 4242 else: 0)
               elif arg(1) == "--port": parseInt(arg(2))
               else: parseInt(arg(1))
    e.dashboard(port, "--once" in inputs, automatic=defaultPort and cmd == "web")
  of "cache-prune":
    let limit = if inputs.len > 1: parseInt(arg(1)) else: 5000
    let days = if inputs.len > 2: parseInt(arg(2)) else: 30
    if limit < 0 or days notin 0..36500: fail("Invalid pruning parameters")
    echo "Pruned ",e.prune("index",limit,days)," entries"
  of "clean","reset-stats":
    if inputs.len > 1 and arg(1) notin ["--stats","--cache"]: fail("Expected --stats or --cache")
    if "--stats" notin inputs and cmd == "clean": echo "Index: ",e.prune("index",0)
    if "--cache" notin inputs: echo "Counters: ",e.prune("stats",0)
  of "setup":
    if client == codex: echo w.setup()
    elif client == generic: echo pretty(client.settings(w.root,getAppFilename()))
    else:
      discard client.updateConfig(w.root,getAppFilename())
      echo "MCP configuration: ",client.configFile(w.root)
    if filterBuilds:
      client.configureHook(w.root,getAppFilename(),true)
      echo "Build filter configured. Review the hook and reopen the AI client."
  of "on","off":
    w.rules(cmd=="on")
    echo "Project rules ", cmd
  of "output":
    if inputs.len > 1:
      if arg(1) notin ["on","off"]: fail("Use on or off")
      w.setCompact(arg(1)=="on")
    echo "Compact output: ", w.compact
  of "client-config": echo pretty(client.settings(w.root,getAppFilename()))
  of "install","enable","disable","uninstall":
    echo codexRegistration(cmd in ["install","enable"])
  else: fail("Unknown command. See lyracore --help")

when isMainModule:
  try: main()
  except CatchableError as ex:
    stderr.writeLine("LyraCore: " & ex.msg)
    quit(1)
