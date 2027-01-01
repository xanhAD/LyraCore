<!-- lyracore:begin -->
## LyraCore

Use LyraCore MCP first for code. Use task_context for locations, callers or file:line. Set inspect=true for implementations. Batch related lookups with batch_context. Combine definitions and uses with symbol_context(include_body=true) and scattered lines with read_view(ranges). Use remaining=true on search_text and trace_name for unseen hits. Reuse context. For authorized builds and tests, prefer lyracore check for a sequence of explicit commands or lyracore run for one command. Use condense_log(file_path, focus=true) for existing logs.
<!-- lyracore:end -->

Keep tool output small. Batch independent checks, narrow large reads, and report test totals and relevant errors only.

## Releases

Keep the current version for documentation, packaging, licensing and folder cleanup.
Group fixes and features into patch releases on the 0.4.x line (0.4.1, 0.4.2, …, 0.4.10).
Increase only the final number unless the project owner explicitly requests a different version line.
Keep LyraCore terms and third-party notices together in LICENSE.
