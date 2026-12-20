Written by hand from the documented shapes, not recorded: the Agent SDK's types (@anthropic-ai/claude-agent-sdk 0.3.353,
claude-agent-sdk 0.2.200), Anthropic's streaming docs, and the lines Claude Code 2.1.346 printed for the benchmark
(Tests/BenchFixtures/claude-*.jsonl). Replace them with lines recorded from `claude -p --input-format stream-json
--output-format stream-json --verbose --include-partial-messages --replay-user-messages`, without paths of the person's.

What is a guess here: the CLI's own `request_id` for can_use_tool, a refused call's tool_result text, and after an
interrupt the `[Request interrupted by user]` message, `is_error` and the empty `errors` of the `error_during_execution`
result. Ids, paths, texts and token counts are made up.

plan.jsonl puts the rest in one turn for the engine's checks: a TodoWrite plan, a Task agent whose own Read and text
come as whole messages with its `parent_tool_use_id`, an automatic compaction (`status` "compacting", then
`compact_boundary`), and AskUserQuestion asked through can_use_tool. What is a guess there too: the agent's result as
blocks of text, AskUserQuestion's result text after the answer, and the `status` line that ends the compaction.
