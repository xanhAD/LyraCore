<!-- lyracore:begin -->
## LyraCore

Use LyraCore MCP first for code. Start broad tasks with task_context. Combine definitions and uses with symbol_context(include_body=true) and scattered lines with read_view(ranges). Reuse context. For authorized builds and tests, prefer lyracore run if available. Use condense_log(file_path, focus=true) for existing logs.
<!-- lyracore:end -->

Keep tool output small. Batch independent checks, narrow large reads, and report test totals and relevant errors only.

## Releases

Keep the current version for documentation, packaging, licensing and folder cleanup.
Batch small fixes into occasional patch releases. Reserve minor versions for substantial features.
Keep LyraCore terms and third-party notices together in LICENSE.
