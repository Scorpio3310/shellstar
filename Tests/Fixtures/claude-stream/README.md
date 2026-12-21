Written by hand from the documented shapes: the Agent SDK's types (@anthropic-ai/claude-agent-sdk 0.3.353,
claude-agent-sdk 0.2.200), Anthropic's streaming docs, and the lines Claude Code 2.1.346 printed for the benchmark
(Tests/BenchFixtures/claude-*.jsonl). recorded/ has streams recorded from Claude Code 2.1.353, which settled what was a
guess here (see recorded/README.md): can_use_tool's `request_id` is a uuid, a refused call's tool_result is the denial's
message, and after an interrupt the `error_during_execution` result has `is_error` true and an `[ede_diagnostic]` line in
`errors`, with "[Request interrupted by user]" as a user line. Ids, paths, texts and token counts here are made up.

plan.jsonl puts the rest in one turn for the engine's checks: a TodoWrite plan, a Task agent whose own Read and text
come as whole messages with its `parent_tool_use_id`, an automatic compaction (`status` "compacting", then
`compact_boundary`), and AskUserQuestion asked through can_use_tool. What is a guess there still: the agent's result as
blocks of text, and the automatic compaction (a manual one, recorded, ends with `status` null and `compact_result`
"success"). AskUserQuestion's result text is as recorded. TodoWrite is not among Claude Code 2.1.353's tools in -p.

tasks.jsonl is not written by hand: Claude Code 2.1.353's own lines, recorded in the VM against the canned server with
`CLAUDE_CODE_ENABLE_TODO_TOOLS=1` and scrubbed (the answer to `initialize` left out). With it Claude Code has
TaskCreate, TaskUpdate, TaskList and TaskGet behind its tool search, and asks no permission for them. The first turn
loads them with ToolSearch, creates two tasks, moves them on, lists them and gets one; the second deletes one and lists
what is left. Each result comes with `tool_use_result`: `{task: {id, subject}}` for TaskCreate, `{success, taskId,
updatedFields, statusChange}` for TaskUpdate, `{tasks: [{id, subject, status, blockedBy}]}` for TaskList. Claude Code
keeps the list with the session (`tasks/<session>/<n>.json` in its folder), so a conversation that goes on keeps it.

not-signed-in.jsonl is api-error.jsonl's turn as Claude Code 2.1.357 ends it when it has no sign-in and no key (VM,
2026-12-21, a fresh `CLAUDE_CONFIG_DIR`): a synthetic message and a result with `api_error` "no_credential", in its words
"Not logged in · Please run /login". The Chat view's card for it is a sign-in's.
