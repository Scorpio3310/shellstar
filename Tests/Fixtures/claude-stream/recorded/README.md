Recorded from Claude Code 2.1.353 (`claude -p --input-format stream-json --output-format stream-json --verbose
--include-partial-messages --replay-user-messages --permission-prompt-tool stdio`) in a macOS VM, against a canned
Anthropic Messages API server (fake-anthropic.js, which answers by a keyword in the prompt: `[bash …]`, `[write …]`,
`[edit …]`, `[ask]`, `[ask multi]`, `[ask two]`, `[todo]`, `[think]`, `[slow]`, `[late]`). The driver answered as the engine answers. Each line is prefixed:
"> " what the app wrote, "< " what Claude Code wrote on standard output, "! " on standard error, "^C" Ctrl+C to the
program's group, "= N" the program ended with status N, "# " a note. Home folders, the host's name and temporary
folders are scrubbed to /Users/someone, Someones-Mac and xx/yyyy; the project is /Users/someone/project. Claude Code's own
descriptions of its commands, skills, agents and models, and its words around a compaction's summary, are replaced by
placeholders that keep the shape ("Bundled command 3.", "(removed) Bundled command 211."); the names stay.

- session: thinking, set_model, get_context_usage, /context, /cost, /compact and turns after them.
- permission: can_use_tool answered once, for the session, always, no, a question, a stop, and a mode for the session.
- interrupt, sigint: the interrupt request, one while idle, and Ctrl+C. sigint has one line added, marked: the engine's
  interrupt request, which Claude Code is taken not to answer, so that the engine sends Ctrl+C as recorded.
- resume, resume-terminal: `--resume <id>` of the session in session.jsonl, and of one a terminal began.
- controls: set_permission_mode acceptEdits, an Edit and a command that writes a file, get_context_usage.
- mention: @-mentions, which Claude Code expands itself (the model got the files' text as system reminders).
- bypass: bypassPermissions without --allow-dangerously-skip-permissions.
- ask: AskUserQuestion answered as the engine answers it: a choice, several, the person's own words, a skip, one of two
  skipped, both skipped, and a stop at the question. ask-shapes: other shapes of an answer, to see what the model reads.
- effort: --effort low at the start, then the apply_flag_settings request with effortLevel medium and max.
- stopped, stopped.transcript: a command that was allowed and is stopped while it runs, on the stream and in the
  transcript's records of the conversation. Claude Code gives it a refusal's words and corrects them in the same text;
  `tool_result_meta[].call_ended` and the record's `toolCallEnded` say "stopped_during_run".
- interrupted.transcript: not a stream but Claude Code's own transcript, its conversation's records only, of a turn
  interrupted before the model said anything (`[late]`, which answers after ten seconds), the run ended there, and the
  conversation resumed with `--resume` and one more message. As it resumed, Claude Code wrote a `<synthetic>` reply
  "No response requested." in place of the one that never came. It says nothing of it on the stream.
- workflow, agents, workflow-stopped, agent-stopped (Claude Code 2.1.356, CLAUDE_CODE_EMIT_SESSION_STATE_EVENTS=1 and
  CLAUDE_CODE_WORKFLOW_MAX_CONCURRENT_AGENTS=2): a workflow of three agents that each ask to run a command; two subagents
  and a message sent while they work; a workflow stopped by the interrupt request; one of two subagents stopped by stop_task.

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
- AskUserQuestion comes as can_use_tool. Its answer is an allow whose input has `answers`, the question's text to the
  labels or the words, several joined with ", ". The model reads "Your questions have been answered: …" for labels and
  "The user answered: … Read the answers carefully …" for words that are no label or with `annotations` notes. A skip
  is "[No preference]" with `annotations[question].unanswered` "skipped": "The user did not answer the questions." for
  all, "The user skipped question 2; a skip is not a yes." for one of two. An empty answer reads as a skip alone, but of
  two it is passed over as if there were no such question. A denial is an error with its message, not a skip.
- `initialize` names the models (`models`: alias, `resolvedModel`, `supportsEffort`, `supportedEffortLevels` low,
  medium, high, xhigh, max), a local model's too. The request's `output_config.effort` is the level of `--effort` and
  then of `apply_flag_settings` `{settings:{effortLevel}}`, which Claude Code answers success without a body; it
  answers success to a level it does not have too, and keeps the one before, and null goes back to the default.
  `get_settings` (not in these recordings) answers `applied` {model, effort, …}: "high" before anything was chosen, the
  level of `--effort` or of the last `apply_flag_settings` after, and null for a model that takes none.
  A level sent alone turns ultracode off, whether `/effort ultracode`, `--effort ultracode` or `{ultracode:true}` turned it
  on; sent with `ultracode: true` it stays on at that level (not in these recordings; seen with 2.1.353, `applied` of
  `get_settings`). 2.1.280 has no `ultracodeAvailable` there, and stays at xhigh when both are sent.
  set_max_thinking_tokens answers success and changes nothing in the request.
- Subagents run in the background unless told otherwise, workflows always. The call's result comes at once ("Async agent
  launched …", "Workflow launched in background …"), the turn's `result` while they work, and once one is done Claude Code
  tells the model in a turn of its own, whose `result` has `origin.kind` "task-notification". Of several that end together
  all but the last have a `result` with `num_turns` 0. `background_tasks_changed` lists all that is live each time, before
  `task_started` and after `task_notification`. An agent of a workflow that waits for its place has the state "start" and no
  `startedAt`. The interrupt request ends them all, with no `result`: `session_state_changed` "idle" is the end.
- TodoWrite is not among the tools in -p (2.1.353): the model's call of it fails with "No such tool available", and the
  engine shows no plan for it.
- A new conversation has no transcript until its first message, on pipes and in the terminal alike, though the
  terminal says its id at once (`sessions/<pid>.json`). `--resume` of one without a transcript ends at once with an
  `error_during_execution` result, `errors` ["No conversation found with session ID: …"], status 1.
  `--session-id <id>` begins a new one under that id, on pipes and in the terminal; `system/init` says it, and the
  transcript is written with the first message, after which `--resume` goes on with it. `--session-id` of one that has
  a transcript ends with "Error: Session ID … is already in use." on standard error, status 1.
