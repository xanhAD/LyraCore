<!-- lyracore:begin -->
## LyraCore

Use LyraCore MCP first for code. Prefer symbol_context with include_body=true for implementation and uses, read_view with ranges for scattered lines, and search_text for literals. Reuse context. Set force_full only for missing details.
<!-- lyracore:end -->

Keep tool output small. Batch independent checks, narrow large reads, and report test totals and relevant errors only.

## Releases

Keep the current version for documentation, packaging, licensing and folder cleanup.
Batch small fixes into occasional patch releases. Reserve minor versions for substantial features.
Keep LyraCore terms and third-party notices together in LICENSE.
