Recorded from codex-cli 0.179.0 (`codex … app-server`) in a macOS VM, against a canned OpenAI Responses API server
(fake-openai.js, which answers by a keyword in the prompt: `[cmd …]`, `[patch …]`, `[think]`, `[slow]`), with the
provider in -c words as the app's recipe has them and model_context_window=32768. The driver answered as the engine
answers. "> " what the app wrote, "< " what the server wrote on standard output, "! " on standard error, "# " a note.
Home folders and the host's name are scrubbed to /Users/someone and Someones-Mac; the project is /Users/someone/project.

- session: approvals of commands (accept, decline, acceptForSession, acceptWithExecpolicyAmendment, cancel with
  turn/interrupt) and of patches (accept, decline, acceptForSession), and model/list.
- always: a new thread after it, in which the command allowed always is not asked about and the one allowed for that
  session is.
- interrupt: turn/interrupt during a reply. auto: on-request with workspace-write, where nothing is asked.
- words-after: the provider's -c words after `app-server`, which work as well as before it.
- resume, resume-back, resume-terminal: thread/resume of session.jsonl's thread, again after `codex exec resume` went on
  with it in a terminal, and of a thread `codex exec` began.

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
