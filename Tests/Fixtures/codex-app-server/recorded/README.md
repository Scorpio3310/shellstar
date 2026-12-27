Recorded from codex-cli 0.179.0 (`codex … app-server`) in a macOS VM, against a canned OpenAI Responses API server
(fake-openai.js, which answers by a keyword in the prompt: `[cmd …]`, `[patch …]`, `[think]`, `[slow]`, `[ask]`,
`[ask two]`), with the
provider in -c words as the app's recipe has them and model_context_window=32768. The driver answered as the engine
answers. "> " what the app wrote, "< " what the server wrote on standard output, "! " on standard error, "# " a note.
Home folders and the host's name are scrubbed to /Users/someone and Someones-Mac; the project is /Users/someone/project.
Codex's own descriptions of its models, reasoning efforts, service tiers and skills, and its collaboration-mode
instructions, are replaced by placeholders that keep the shape ("A model 1.", "An effort 2."); the names stay.

- session: approvals of commands (accept, decline, acceptForSession, acceptWithExecpolicyAmendment, cancel with
  turn/interrupt) and of patches (accept, decline, acceptForSession), and model/list.
- always: a new thread after it, in which the command allowed always is not asked about and the one allowed for that
  session is.
- stopped: turn/interrupt while a command runs, with experimentalApi. The app has said `experimentalApi: true` since then,
  and so does its line in the older recordings, which were made without it.
- interrupt: turn/interrupt during a reply. auto: on-request with workspace-write, where nothing is asked.
- words-after: the provider's -c words after `app-server`, which work as well as before it.
- resume, resume-back, resume-terminal: thread/resume of session.jsonl's thread, again after `codex exec resume` went on
  with it in a terminal, and of a thread `codex exec` began.
- ask: item/tool/requestUserInput answered as the engine answers it (a choice, the person's words, a skip, one of two
  skipped, a stop at the question), with `--enable default_mode_request_user_input`. ask-default: without it.
- effort: turn/start with effort low, none, and high.
- busy: two turn/start requests at once, before either is answered, and one while a slow turn runs.
- hooks-trust: hooks/list of a thread started with the app's -c hooks in a fresh CODEX_HOME, config/batchWrite of their
  hashes under hooks.state (upsert, reloadUserConfig), and hooks/list again. Only those requests, after session.jsonl's
  handshake; the thread's id is session.jsonl's.
- mcp, subagent: a tool of an MCP server, and a subagent that asks from a thread of its own, both written down by
  `Tests/live/run.sh codex installed more`, whose app is the engine itself.
- subagents-stopped: Stop once the reply is over, while a subagent and one that another subagent started run a command: a
  turn/interrupt for each thread that works and thread/backgroundTerminals/clean for each subagent, and the conversation
  goes on. By `Tests/live/run.sh codex installed agents`.

What the recordings settled, for the engine:
- initialize's result echoes clientInfo in `userAgent` ("shellstar/0.179.0 (…) unknown (shellstar; 1.0)").
- `thread/started` comes after the first turn/start, not after thread/start; the thread/start result has the thread.
- Codex says `warning` "Model metadata for `demo-model` not found. …" with every turn/start for a model it does not
  know, `remoteControl/status/changed`, `account/rateLimits/updated`, `thread/goal/cleared`, and on thread/resume a
  `deprecationNotice` about full-history hydration.
- The userMessage item has `clientId`, the app's clientUserMessageId.
- A command's approval carries `proposedExecpolicyAmendment` and `availableDecisions`; acceptForSession covers the very
  command, and the amendment is written to $CODEX_HOME/rules/default.rules as a prefix_rule, for every project.
- `thread/tokenUsage/updated` has `total`, `last` and `modelContextWindow` (31129 for model_context_window=32768).
- model/list answers Codex's own models, not the provider's.
- turn/start's `effort` goes to the provider as `reasoning.effort`, any word (none, minimal, max and turbo as well), and
  Codex keeps it for the turns after and with the thread (thread/resume's `reasoningEffort`); thread/start's is null for
  a model Codex does not know, unless its config.toml has a `model_reasoning_effort`, which `config/read` says at any time.
  An `effort` of null, on turn/start or thread/settings/update, changes nothing. `collaborationMode` {mode "default",
  settings {model, reasoning_effort null, developer_instructions null}} takes the effort away again; so does a
  thread/resume with a `model`, which goes back to the one of config.toml.
- The model's request_user_input reaches the app as `item/tool/requestUserInput` only in Plan mode (turn/start's
  `collaborationMode`, which takes the experimental API) or with the feature `default_mode_request_user_input`, under
  development, which Codex warns of with every turn. Otherwise the model reads "request_user_input is unavailable in
  Default mode". Codex wants choices for every question, and sets isOther. Meanwhile the thread's status has
  `waitingOnUserInput`; there is no item for the call. The answer `{answers:{id:{answers:[…]}}}` is what the model
  reads, as it is: a question left out (`{answers:{}}` for all) is a skip. An error answer reads as `{"answers":{}}` too.
  turn/interrupt resolves the request (`serverRequest/resolved`) without an answer.
- A turn/start while a turn runs, or before the one before it is answered, goes into that turn: the response names the
  same turn, and the userMessage item comes in it, with the app's id. No second turn is begun.
