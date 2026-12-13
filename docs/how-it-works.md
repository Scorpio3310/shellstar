# How it works

Notes on what happens between a click in the launcher and a running Claude Code session. Line numbers and behaviour were checked against oMLX [v0.8.6rc2](https://github.com/jundot/omlx/tree/v0.8.6rc2) and can move in later versions.

## From the window to Claude Code

1. The app writes a short `.command` file and asks Terminal to open it.
2. That file runs `Claude-oMLX.command --native <mode> <folder> <model> [session]`. The mode is `new`, `continue` or `resume`. A session is accepted only with `resume` and only when it is a UUID.
3. The script changes to the folder and runs `omlx-cli launch claude --model <model>`, followed by `-- --continue`, `-- --resume` or `-- --resume <session>` when needed.
4. oMLX works out the server address, the models and the context window, sets the environment and replaces itself with `claude`.

The launcher never sets Claude Code's environment itself. oMLX does that, so the launcher keeps working when oMLX changes the details.

## What the launcher asks oMLX

Every request goes to the loopback address from oMLX's settings, with its API key as a bearer token, and follows no redirect.

| Request | When | Used for |
| --- | --- | --- |
| `GET /health` | While the window is open | Online, starting (HTTP 503 with status `loading`), not responding or offline |
| `GET /v1/models/status` | With each refresh | Context windows, which models are loaded or loading, their sizes and the memory limit |
| `GET /api/status` | Before an unload | Whether a request is being answered or is waiting |
| `POST /v1/models/<id>/load` | **Load** | Loads the model. oMLX answers when it is in memory, or refuses with 507 when it does not fit |
| `POST /v1/models/<id>/unload` | **Unload** | Frees the model. oMLX stops the requests that model is answering |

The Terminal menu does not talk to oMLX itself. It runs the app's helper, `Launcher --snapshot claude`, and reads lines of tab-separated fields: `status`, one `model` per model, one `saved` per folder with a saved model, `issue` when a tier model blocks every launch and `notice` for something to tell you once.

## What `omlx launch claude` does

| Step | File | What it does |
| --- | --- | --- |
| 1 | `~/.omlx/bin/omlx` | Shell script. Reads an optional base path into `OMLX_BASE_PATH`, then runs `omlx-cli` inside the app |
| 2 | `oMLX.app/Contents/MacOS/omlx-cli` | Shell script that runs `omlx.cli` with the bundled Python |
| 3 | `omlx/cli.py`, `launch_command()` [L577](https://github.com/jundot/omlx/blob/v0.8.6rc2/omlx/cli.py#L577) | Resolves the server, the models and the window |
| 4 | `omlx/integrations/claude.py`, `launch()` [L86](https://github.com/jundot/omlx/blob/v0.8.6rc2/omlx/integrations/claude.py#L86) | Builds the environment and executes `claude` |

Flags it understands: `--model`, `--host`, `--port`, `--api-key`, `--opus`, `--sonnet`, `--haiku`, `--cross-session` and `--tools-profile`. Everything after `--`, and any flag it does not recognise, goes to `claude` unchanged.

`launch_command()` in order:

1. **Server address.** Flags first, then `server.host` and `server.port` in `settings.json`. A wildcard address or TLS becomes `127.0.0.1`.
2. **Health check.** `GET /health`, which needs no key. If it fails, the command asks you to start the server.
3. **API key.** `--api-key`, else `auth.api_key` in `settings.json`, sent as a bearer token.
4. **Tier models.** Each of Opus, Sonnet and Haiku comes from its flag, else from `claude_code.*_model` in `settings.json`.
5. **Model windows.** `GET /v1/models/status` returns `max_context_window`, `max_tokens`, `model_type` and `enable_thinking` for each model ([L669](https://github.com/jundot/omlx/blob/v0.8.6rc2/omlx/cli.py#L669)).
6. **Model choice.** `--model`, else a picker over the language and vision models.
7. **Window check.** Every model involved must allow at least 48K. If one does not, the launch stops.
8. **Window to pass.** The smallest window among the chosen model and the three tier models, because Claude Code's limit covers the whole process, subagents included ([L773–784](https://github.com/jundot/omlx/blob/v0.8.6rc2/omlx/cli.py#L773-L784)).

The launcher repeats steps 5, 7 and 8 to show the window before you launch. That is why one small tier model lowers the number for every model in the list.

## The environment Claude Code gets

`launch()` starts from the current environment without the `PYTHON*` variables of the bundled Python, then sets:

| Variable | Value |
| --- | --- |
| `ANTHROPIC_BASE_URL` | `http://127.0.0.1:<port>` |
| `ANTHROPIC_AUTH_TOKEN` | The oMLX API key, or `omlx` when there is none. Treat it as a secret |
| `ANTHROPIC_API_KEY` | Empty |
| `ANTHROPIC_MODEL` | The chosen model |
| `ANTHROPIC_DEFAULT_{OPUS,SONNET,HAIKU}_MODEL` | The tier model, else the chosen model |
| `CLAUDE_CODE_SUBAGENT_MODEL` | The Haiku tier, else Sonnet, else Opus |
| `CLAUDE_CODE_MAX_CONTEXT_TOKENS` | The window from step 8 |
| `CLAUDE_CODE_AUTO_COMPACT_WINDOW` | The same value, only when it is between 100,000 and 1,000,000 |
| `CLAUDE_CODE_ATTRIBUTION_HEADER` | `0` |
| `CLAUDE_CODE_AUTO_MODE_SERVER` | `0` |
| `API_TIMEOUT_MS` | `3000000` |
| `CLAUDE_CODE_DISABLE_NONESSENTIAL_TRAFFIC` | `1`. With `--cross-session` it sets the separate update, error-report and feedback switches instead |

It also adds two arguments unless you pass your own: `--settings '{"useAutoModeDuringPlan":false}'` and `--disallowedTools LSP`. The second avoids a tool schema appearing mid-session, which would make a prefix-caching server process the whole prompt again.

Because oMLX sets the tier models, a resumed chat runs on the model you pick in the launcher, not on the one it was started with.

## How oMLX decides a model's window

`_configured_max_context_window()` in `omlx/server.py` ([L2422](https://github.com/jundot/omlx/blob/v0.8.6rc2/omlx/server.py#L2422)) tries three sources:

1. **The model's own profile**, `max_context_window` in `~/.omlx/model_settings.json`. It always wins.
2. **The native length** from the model's `config.json`. If `sampling.max_context_window_policy` is set, the smaller of the two applies.
3. **The Default Profile value**, `sampling.max_context_window`. It is used only when 1 and 2 give nothing, so it never applies to a model with a known native length.

`get_max_context_window()` ([L2476](https://github.com/jundot/omlx/blob/v0.8.6rc2/omlx/server.py#L2476)) then lowers the result when a loaded engine planned a smaller window to fit its memory budget. That is only known once the model is loaded, which is why the launcher marks the window of an unloaded model as an estimate.

A prompt longer than the window is rejected with HTTP 400 and the text `Prompt is too long: N tokens > M maximum context length`. Claude Code recognises that message and compacts.

To give Claude Code a smaller window, set **Context Window** on that model's own profile in oMLX, not on the Default Profile, then start a new session.

## Claude Code's side

- A model id Claude Code does not know is assumed to have a 1M window.
- `CLAUDE_CODE_MAX_CONTEXT_TOKENS` sets the window for ids that are not `claude-*`.
- `CLAUDE_CODE_AUTO_COMPACT_WINDOW` sets the compaction window, from 100K to 1M.
- The environment is read once at startup. A running session never sees a later change in oMLX. Quit and use **Continue** or **Resume** to pick it up in the same conversation.

## Where chats live

Claude Code writes one transcript per conversation to

```
~/.claude/projects/<folder path, every character except A–Z, a–z and 0–9 replaced by "-">/<session id>.jsonl
```

`CLAUDE_CONFIG_DIR` moves `~/.claude`. A transcript is a list of JSON records, one per line. The launcher reads only what it needs to draw a row:

| Shown | Taken from |
| --- | --- |
| Title | The name you gave the chat, else the generated title, else the first prompt you typed |
| Time | When the transcript last changed |
| Model, branch | The last reply in the main conversation |
| Size | The input, cached and output tokens of that reply |

It lists the 50 newest chats, skips transcripts without a prompt and those started outside a terminal, and reads large files from both ends instead of loading them whole. The record layout is internal to Claude Code and can change. When a field is missing the row shows less. It does not break the list.

`claude --continue` opens the newest conversation in the current folder. `claude --resume <session id>` opens a specific one, and `claude --resume` alone shows Claude Code's own picker. Transcripts older than `cleanupPeriodDays` (30 by default) are removed when Claude Code starts.
