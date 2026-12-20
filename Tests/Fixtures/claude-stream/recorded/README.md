Recorded from Claude Code 2.1.353 (`claude -p --input-format stream-json --output-format stream-json --verbose
--include-partial-messages --replay-user-messages --permission-prompt-tool stdio`) in a macOS VM, against a canned
Anthropic Messages API server (fake-anthropic.js, which answers by a keyword in the prompt: `[bash …]`, `[write …]`,
`[edit …]`, `[ask]`, `[todo]`, `[think]`, `[slow]`). The driver answered as the engine answers. Each line is prefixed:
"> " what the app wrote, "< " what Claude Code wrote on standard output, "! " on standard error, "^C" Ctrl+C to the
program's group, "= N" the program ended with status N, "# " a note. Home folders, the host's name and temporary
folders are scrubbed to /Users/someone, Someones-Mac and xx/yyyy; the project is /Users/someone/project.

- session: thinking, set_model, get_context_usage, /context, /cost, /compact and turns after them.
- permission: can_use_tool answered once, for the session, always, no, a question, a stop, and a mode for the session.
- interrupt, sigint: the interrupt request, one while idle, and Ctrl+C. sigint has one line added, marked: the engine's
  interrupt request, which Claude Code is taken not to answer, so that the engine sends Ctrl+C as recorded.
- resume, resume-terminal: `--resume <id>` of the session in session.jsonl, and of one a terminal began.
- controls: set_permission_mode acceptEdits, an Edit and a command that writes a file, get_context_usage.
- mention: @-mentions, which Claude Code expands itself (the model got the files' text as system reminders).
- bypass: bypassPermissions without --allow-dangerously-skip-permissions.

What the recordings settled, for the engine:
- Nothing comes before the first message but the answer to `initialize`. `system/init` comes with every turn, after
  `command_lifecycle` (queued, started) and before the turn's `status` "requesting".
- The user echo keeps the app's uuid, with `isReplay: true`. Claude Code echoes its own local commands the same way:
  `<local-command-stdout>Set model to …` after set_model (`local_command_run`), and after /compact the messages it keeps.
  A local command's output (/context, /cost) comes as a `<synthetic>` assistant message with `local_command_source`.
- `result.usage` is the turn's. `total_cost_usd` and `modelUsage` are the session's so far, earlier runs of a resumed
  one included; `model_usage_since_last_result` is the turn's, `{}` for a turn no model had a part in.
- An interrupt request is answered `{"still_queued":[]}`, also while idle, and the turn ends with an
  `error_during_execution` result: `is_error` true, `errors` ["[ede_diagnostic] …"], `terminal_reason`
  `aborted_streaming` (or `aborted_tools` when it was stopped at an approval). Ctrl+C writes that result and ends the
  program, with status 0.
- can_use_tool's `request_id` is a uuid. A denial's message is the tool_result's text; one with `interrupt` gives
  "The user doesn't want to proceed with this tool use. …". `setMode` suggestions sent back switch the session's mode.
- The `get_context_usage` request answers Claude Code's parts of the context without a turn; its `categories` leave the
  messages out, which `messageBreakdown` counts.
- TodoWrite is not among the tools in -p (2.1.353): the model's call of it fails with "No such tool available", and the
  engine shows no plan for it.
