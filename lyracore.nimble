version = "0.4.1"
author = "xanhAD and LyraCore contributors"
description = "Local code navigation and compact context for MCP clients"
license = "Proprietary"
srcDir = "src"
binDir = "bin"
bin = @["lyracore"]
requires "nim >= 2.2.0"

task test, "Run the Nim integration and regression suites":
  exec "nim c --outdir:build/tests src/lyracore.nim"
  exec "nim c -r --path:src --outdir:build/tests tests/test_all.nim"

task release, "Build the native executable":
  when defined(windows):
    exec "nim c -d:release --stackTrace:off --lineTrace:off --opt:size --passC:-g0 --passC:-flto --passL:-flto --passL:-s --outdir:bin src/lyracore.nim"
  else:
    exec "nim c -d:release --stackTrace:off --lineTrace:off --opt:size --outdir:bin src/lyracore.nim"

task desktop, "Build the native Windows desktop app and MCP server":
  when defined(windows):
    exec "nim c -r --outdir:build tools/icon.nim"
    let flags = " -d:release --stackTrace:off --lineTrace:off --opt:size --passC:-g0 --passC:-flto --passL:-flto --passL:-s "
    exec "nim c" & flags & "--outdir:bin src/lyracore.nim"
    exec "nim c" & flags & "--app:gui --passL:build/lyra.res --out:\"bin/LyraCore Desktop.exe\" src/desktop.nim"
    exec "nim c -r --hints:off --outdir:build tools/bundle.nim"
  else:
    quit("Desktop is available on Windows.", 1)

task benchmark, "Compare actual response sizes and cold/warm symbol lookups":
  exec "nim c -d:release -r --path:src --outdir:build/bench tests/benchmark.nim"
