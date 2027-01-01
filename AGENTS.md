<!-- lyracore:begin -->
## LyraCore

Use LyraCore MCP first for code. Use task_context first and batch_context for related lookups. Combine definitions and uses with symbol_context(include_body=true) and scattered lines with read_view(ranges). Use remaining=true on search_text and trace_name for unseen hits. Reuse context. For authorized builds and tests, prefer lyracore run if available. Use condense_log(file_path, focus=true) for existing logs.
<!-- lyracore:end -->

Keep tool output small. Batch independent checks, narrow large reads, and report test totals and relevant errors only.

## Releases

Keep the current version for documentation, packaging, licensing and folder cleanup.
Batch small fixes into occasional patch releases. Reserve minor versions for substantial features.
Keep LyraCore terms and third-party notices together in LICENSE.
