<!-- lyracore:begin -->
## LyraCore

Use the LyraCore MCP server first when a task needs code navigation in this project.
Do this automatically, even when the user does not mention LyraCore.
Choose the most direct tool for the task. Use project_brief for orientation,
symbol_context for a named routine, open_definition for its implementation,
search_text for a literal, or read_view for specific lines. Reuse existing
context when sufficient. If MCP is unavailable, use the local CLI or normal
file tools. No tool call is needed for a question that requires no code lookup.
<!-- lyracore:end -->

## Releases

Keep the current version for documentation, packaging, licensing and folder cleanup.
Batch small fixes into occasional patch releases. Reserve minor versions for substantial features.
Keep LyraCore terms and third-party notices together in LICENSE.
