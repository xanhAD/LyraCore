version = "0.1.0"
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

task benchmark, "Compare actual response sizes and cold/warm symbol lookups":
  exec "nim c -d:release -r --path:src --outdir:build/bench tests/benchmark.nim"
