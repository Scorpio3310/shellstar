# How it works

Notes on what happens between a click in the launcher and a running Claude Code session. Line numbers and behaviour were checked against oMLX [v0.8.6rc2](https://github.com/jundot/omlx/tree/v0.8.6rc2) and can move in later versions.

## From the window to Claude Code

1. The app starts your login shell on a pseudo-terminal of its own: `<shell> -l -i -c 'exec "$@"' <shell> <script> --native <mode> <folder> <model> <harness> [session]`. The shell starts in your home folder and reads its startup files, so `PATH` is what Terminal would give, and then replaces itself with the launcher script. The folder, the model and the harness are passed as arguments and never pasted into a command string.
2. The script, `oStar.command`, checks the arguments whole. The mode is `new`, `continue` or `resume`. The harness is oMLX's name for it, in lower-case letters, digits and underscores, and not one of the desktop apps. A session is accepted only with `resume`, only for a harness whose conversations the app can list, and only in the form that harness gives its ids: a UUID for Claude Code and Codex, `ses_` and letters and digits for OpenCode.
3. The script changes to the folder only now, so nothing in a project runs before the tool that asks whether you trust the folder, and runs `omlx-cli launch <harness> --model <model>`. For Claude Code that is `launch claude`, followed by `-- --continue`, `-- --resume` or `-- --resume <session>` when needed. Another harness gets its own words after the `--`: Codex continues with `resume --last`, lists its conversations with `resume` and opens one with `resume <session>`, and OpenCode opens one with `--session <session>`.
4. oMLX works out the server address, the models and the context window, sets up the harness and replaces itself with it.

Which harnesses there are, and whether each is installed, is what `omlx-cli launch list` prints. The app asks through the same login shell, because oMLX looks for each program on the `PATH`. What a harness is asked for to continue, to list its conversations or to open one of them, and the smallest context window it takes, is a table in `Sources/Harness.swift`. The Terminal menu gets that table from the app with the model list.

oMLX starts Claude Code with `CLAUDE_CODE_DISABLE_NONESSENTIAL_TRAFFIC=1`, which also keeps it from updating itself or saying that it could. So the app looks instead. It runs the harness with `--version` through the login shell, at most every six hours, and asks the npm registry for the package's `dist-tags` once a day (half an hour after an answer that did not come). `latest` there, when it is a plain version and a later one, is what the project offers. **Update…** runs the harness's own update command from the same table, in the login shell and in the home folder, in a tab of the window. When that run ends the list of installed harnesses and the version are read again. Hermes and Mistral Vibe have no package on npm and are only asked for their version.

The launcher never sets Claude Code's environment itself. oMLX does that, so the launcher keeps working when oMLX changes the details.

With **Settings › Open Chats In › Terminal**, step 1 is different: the app writes a short `.command` file, asks Terminal to open it and quits. The rest is the same.

## A chat in the window

The built-in terminal is [SwiftTerm](https://github.com/migueldeicaza/SwiftTerm). What the app adds around it:

- **Environment.** The chat gets the app's environment without the identity of whatever terminal the app was started from (`TERM_PROGRAM`, `ITERM_*`, `KITTY_*`, `TMUX` and the like), and with `TERM=xterm-256color`, `COLORTERM=truecolor`, `TERM_PROGRAM=oStar` and `TERM_PROGRAM_VERSION`. `OCL_EMBEDDED=1` tells the script that the app shows the end of the chat itself. The script takes it out of the environment before it starts anything.
- **Embedded mode.** With that variable the script does not resize or reopen anything and never waits for a key. It ends when the tool ends, with the tool's exit status. When nothing could be started it says why and ends with status 78. The bar under an ended chat is made from that status: 0 is "Chat ended", 78, 126 and 127 mean that the chat could not be started, anything else is an error from Claude Code.
- **Ending a chat.** Closing a chat sends `SIGHUP` to every process the chat started, as closing a Terminal window does, and the script passes it on to the tool. What is still running after a second gets `SIGTERM`, and after two seconds `SIGKILL`. A process that is started while this goes on is found and ended too. Quitting waits until no process of any chat is left, including a chat that was just being launched.
- **Untrusted text.** A window title or a notification that a program sends is cut to one line of limited length, with control and direction-changing characters removed, before it is shown anywhere.
- **Clipboard.** SwiftTerm on its own lets whatever is printed read and replace the clipboard (`OSC 52`). The app answers those requests itself: nothing is read and nothing is replaced, as in Terminal. ⌘C, ⌘V and the Edit menu work as usual.
- **Colours.** A program chooses greys for a dark terminal or a light one without knowing which this is. The terminal draws text at a contrast of at least 4.5 to 1 against its background, so faint text stays readable in both appearances. Block characters that draw shapes keep their colours. In the app's window the script's own card uses the terminal's text colour instead of fixed greys.
- **Font.** The terminal's font is a family name in `font-family` in the settings folder, beside the size in `font-size`. An empty file means the system's monospaced font. A terminal is a grid, so a family is used only when it is installed and its Latin letters are all one width, which is asked of the font's own glyphs: some fonts made for terminals do not say that they are fixed pitch, and some that say so hold only symbols. Any other name leaves the system's font in place, and the choice stands for when the font is back.
- **Status bar.** The line under a running chat is put together from three places, all of them only read. Claude Code lists every running session in `~/.claude/sessions/<process id>.json`, with the session's id and folder. The app looks for such a file among the processes the chat started, and passes over one that says it began before its process did, because that is a leftover of an earlier process with the same number. From that session's transcript it takes the newest reply of the main conversation: the model, the `effort` Claude Code recorded for it, and its token counts. Speed comes from oMLX's `usage.sqlite3`: the hour that runs, else since the hour before, else today, with three seconds of generation as the least that counts, and the seven-day figure when today has none. Memory comes from the model list oMLX already gives. All of this is read every two seconds for the chat that is shown, away from the main thread, a transcript only when it has changed, and not at all while the bar is hidden (`status-bar` in the settings folder says `off`). A field that is missing or is not one plain word shows nothing.
- **Menu bar.** The item is one status item whose picture the app draws itself: the icon's mark, whose cursor blinks while at least one chat reports that it works, and a badge with the number of chats that wait, which is the number on the Dock icon. It is a single colour with a hole for the number, so macOS tints it like every other item. While a chat works the picture changes twice a second. When macOS is asked to reduce motion it does not change: the cursor is drawn hollow for as long as a chat works. With the item on, the app no longer ends when its window closes: the chats keep their terminals and processes, the window stops asking oMLX for its state until it is shown again, and a chat counts as looked at only while the window is on screen. `menu-bar` in the settings folder says `off` when the item is turned off.
- **Staying awake.** **Keep Mac Awake** is a choice for one chat. While at least one such chat runs, the app holds a single power assertion of the kind `caffeinate -i` takes (`PreventUserIdleSystemSleep`): the Mac does not go to sleep by itself, the display may still turn off, and closing a notebook's lid still puts it to sleep. `pmset -g assertions` lists the hold under the app's name. It is let go when the last of those chats ends or is closed, and macOS drops it by itself if the app ends in any other way.

## A project's launch options

A project's extra arguments are one line of text, kept as typed in `project-options.json` under the key `<harness>:<folder>`. The line is never handed to a shell. The app splits it into words itself (`Sources/LaunchOptions.swift`): blanks separate words, single quotes keep everything, double quotes keep everything but `\"` and `\\`, a backslash outside quotes takes the next character, and a leading unquoted `~` or `~/` becomes the home folder. Variables, globs and command substitution are not a thing here: they stay the characters that were typed.

The words are then sorted by where they go. `omlx-cli launch` has a few options of its own, and which ones depends on the harness: `--cross-session`, `--opus`, `--sonnet` and `--haiku` for Claude Code, `--tools-profile` for OpenClaw. Those stand before the `--`. Every other word stands after it, behind the launcher's own words for Continue and Resume:

```
omlx-cli launch claude --model <model> --cross-session -- --resume <session> --permission-mode plan
```

A `--` in the line itself ends the sorting: every word after it is the harness's. `--model` and `--api-key` are refused before that point, and an option of oMLX's that lacks its value, or has one oMLX would not take, is refused with the reason, so that a line that is saved is a line oMLX will accept.

The script does not read the file. It gets the words from the app's helper, with the models and the harnesses: one `opt` line per word, with the folder, the harness, `o` or `h` for the side of the `--` it belongs on, and the word last on the line, so that it may be empty or hold blanks. A line of options that cannot be read is left out whole. The hand-off from the window to the script (`--native …`) is unchanged: the script looks the folder's words up itself, so a chat started in the window and one started in the Terminal menu get the same ones.

## The chats that were open

While chats are open the app keeps a list of them in `open-chats.json`: for each the folder, the harness, the model, and the conversation's id once it is known. It writes the list when it changes, looked at every two seconds, and once more at the moment it quits, so the list survives a crash or a restart of the Mac. A chat that you close leaves the list. A chat that ends by itself stays on it for as long as its row stays in the window.

Which conversation a chat is comes from the same place as the status bar's figures: for Claude Code the file it keeps for each running session, found among the chat's own processes, and for Codex and OpenCode what "Codex and OpenCode" below describes. The id can change while a chat runs, after `/clear` for one, so it is looked up again every ten seconds and once more when the app quits.

At the next start each entry whose folder is still there becomes a row under Open Chats with no process behind it. It costs nothing: no shell, no harness, no model. Its title is read from the harness's own record of the conversation. **Continue** starts the row like any other chat, as `resume` with the conversation's id when the id is known and the project still uses the harness the chat ran with, and as `continue` otherwise. A row nobody touches is offered again at the start after that. With **Settings › Reopen Chats After Quitting** off, the file is removed and nothing is written.

## A worktree for a chat

The worktree sheet works out where the worktree would go before git is asked for anything, by reading the repository's own files: `.git` (a folder, or the one-line file of a linked worktree), `commondir`, `HEAD`, `refs/heads` and `packed-refs`. A name git would refuse, a branch that exists and a folder that exists are said in the sheet while you type. So is a repository without a commit, which has nothing to check out.

The folder is `<parent>/<name>-worktrees/<name>-<branch>`, where `<name>` is the folder of the repository's first work tree and the branch has its slashes and other awkward characters turned into hyphens. A project that is a subfolder of its repository maps to the same subfolder of the worktree, and a project that is itself a linked worktree gets a sibling in the same `-worktrees` folder.

Then the app runs `git -C <project> worktree add -b <branch> <folder> HEAD`, through the login shell and with `GIT_TERMINAL_PROMPT=0`, for at most three minutes. Elsewhere the app runs git with the repository's hooks and filters switched off, because looking at a folder must not run code from it. Here they stay on: this is a checkout you asked for, and one without the repository's filters (Git LFS, line endings) would not be the project. What git prints when it refuses is shown in the sheet.

When git is done the new folder gets the model, the harness and the launch options of the project it came from, joins the project list, and a new chat starts in it. If you left the sheet meanwhile, the folder only joins the list.

## How fast the terminal is

`Tests/bench.sh` measures a terminal from inside it: it writes large files and waits for the terminal to answer a cursor report, which it does only after it has taken in everything before it. The same script ran in a chat of the app and in Terminal.app, both in a window of 92 columns and 38 rows, twice each, in a macOS 27.2 virtual machine with 8 cores of an M5 Ultra. The numbers are the mean of the two runs.

| What was written | Built-in terminal | Terminal.app |
| --- | --- | --- |
| Plain text, 200 MB | 1.3 s (149 MB/s) | 7.8 s (26 MB/s) |
| Text with colours on every word, 219 MB | 1.7 s (133 MB/s) | 12.2 s (18 MB/s) |
| Accents, Asian text and emoji, 97 MB | 0.7 s (139 MB/s) | 4.0 s (24 MB/s) |
| A full screen drawn again 15,000 times | 0.43 s | 2.3 s |
| The last 12 lines drawn again 30,000 times, as Claude Code draws | 0.26 s | 1.15 s |
| A working chat for 20 seconds: 13 lines drawn again 12 times a second | 0.95 s of processor time | 1.13 s of processor time |
| Memory of the app afterwards | 158 MB, as before | 973 MB, up from 151 MB |

What this says and what it does not:

- The built-in terminal takes in text five to seven times as fast. Neither is ever the slow part of a chat: a model that writes 40 tokens a second sends a few hundred bytes a second.
- At the pace of a real chat both need about a twentieth of one processor core.
- The memory differs because of what is kept. The built-in terminal keeps the last 10,000 lines of a chat, and Terminal.app with its standard settings keeps everything.
- The time is until the terminal has taken the text in, not until every line was painted: both draw only what is on screen when the display refreshes. How long a key takes to appear was not measured.
- All of it was measured in a virtual machine. On the Mac itself the times will differ, and that was not measured.

## How the app knows that a chat waits

Claude Code (2.1.295 and later) asks its terminal whether it understands the program status protocol, `OSC 7501`, and SwiftTerm answers that it does. From then on Claude Code reports what it is doing:

| Report | When | What the app does |
| --- | --- | --- |
| `state=idle` | Waiting at an empty prompt | The chat's dot is still |
| `state=working` | Answering or running tools | The dot pulses. A mark that the chat was waiting goes away |
| `state=blocked`, `kind=permission` | A tool needs your approval | The chat waits: "Claude Code asks for permission", with the request as text, for example `approve Bash: npm test` |
| `state=blocked`, `kind=question` | Claude Code asks you something | The chat waits: "Claude Code has a question", with the question |
| `state=blocked` without a kind | Another dialog is open | The chat waits: "Claude Code is waiting for you" |
| `state=done` after working | The turn is finished | The chat waits: "Claude Code is done" |
| `state=clear` | Claude Code quits | Nothing is known any more |

A chat that waits is marked only when you are not looking at it: it is not the chat that is shown, or the app is not in front. Then its row gets the bell and the text, the Dock icon bounces once and its badge counts the waiting chats, and the app posts a notification (`UNUserNotificationCenter`) titled with the project. One notification per chat: a newer one takes the place of the older, and it is withdrawn when you show the chat or when Claude Code goes back to work. Clicking it brings the window forward with that chat.

Programs that do not speak the protocol are covered by what terminals have always had: a bell, and the notification escapes `OSC 9`, `OSC 99` and `OSC 777`. In a terminal it does not know, Claude Code sends none of these by default, so the status reports are what counts. `CLAUDE_CODE_DISABLE_TERMINAL_TITLE=1` turns the reports off.

## What the launcher asks oMLX

Every request goes to the loopback address from oMLX's settings, with its API key as a bearer token, and follows no redirect.

| Request | When | Used for |
| --- | --- | --- |
| `GET /health` | While the window is open | Online, starting (HTTP 503 with status `loading`), not responding or offline |
| `GET /v1/models/status` | With each refresh | Context windows, which models are loaded or loading, their sizes and the memory limit |
| `GET /api/status` | Before an unload | Whether a request is being answered or is waiting |
| `GET /admin/api/activity` | Every second while a model is at work, every two seconds otherwise, every ten when oMLX does not answer it. Never while the window is closed, the status bar is hidden or no chat is shown | The live speeds in the status bar: `tokens_per_second` of every reply the model is writing and `speed` of every prompt it is reading, each summed |
| `POST /v1/models/<id>/load` | **Load** | Loads the model. oMLX answers when it is in memory, or refuses with 507 when it does not fit |
| `POST /v1/models/<id>/unload` | **Unload** | Frees the model. oMLX stops the requests that model is answering |

One request goes elsewhere: `GET https://registry.npmjs.org/-/package/<name>/dist-tags`, once a day for the harness of the project that is shown, with no key and no cookie, following no redirect and reading at most half a megabyte. **Settings › Check for Harness Updates** switches it off.

The Terminal menu does not talk to oMLX itself. It runs the app's helper, `Launcher --snapshot claude`, and reads lines of tab-separated fields: `status`, one `model` per model, one `saved` per folder with a saved model, `issue` when a tier model blocks every launch, `notice` for something to tell you once, and one `opt` for each word of a folder's launch options.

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

### Codex and OpenCode

Both keep their conversations in SQLite databases of their own. The launcher opens them read-only (`Sources/Histories.swift`), asks only for the columns it shows, and checks first which columns a table has: a layout that has changed shows less or nothing, never an error.

**Codex** lists its conversations in `~/.codex/state_<n>.sqlite` (`CODEX_HOME` moves `~/.codex`; the highest `<n>` is the layout in use), one row a conversation in the table `threads`, and writes each conversation to a file under `~/.codex/sessions/<year>/<month>/<day>/rollout-<time>-<id>.jsonl`.

| Shown | Taken from |
| --- | --- |
| Title | `name`, the name Codex or you gave the chat, else `title`, `preview` or `first_user_message` |
| Time, model, branch | `updated_at_ms`, `model`, `git_branch` |
| Size, effort | The newest `token_count` event and the newest `turn_context` record in the conversation's file: what the last request took, not the running total in `tokens_used` |

The list is the rows whose `cwd` is the folder, with `source = 'cli'`, not archived and without a parent thread. That is what `codex resume` lists too: no `codex exec` runs and no helper threads. A conversation's file is read only when its path lies inside `~/.codex/sessions`.

**OpenCode** keeps everything in `~/.local/share/opencode/opencode.db` (`XDG_DATA_HOME` moves `~/.local/share`). A conversation is a row of the table `session`, with its `directory`, `title` and `time_updated`. The size and the model come from the newest finished assistant message in the table `message`: its `tokens` and `modelID`. Archived sessions and those with a `parent_id` are left out. The same file has tables for OpenCode's accounts and credentials. No query names them.

Both programs write through a write-ahead log, and what they wrote last often lies only in that log. A database with its log and the log's index beside it is read through them, as the owner itself would read it. One without them is read as it stands. The launcher never makes a file in another program's folder.

Neither program says which of its processes has which conversation, and a chat can begin another conversation inside the same process. So for a running chat:

- **Codex** holds its conversation's file open for as long as it writes to it. The launcher asks macOS which files the chat's own processes have open (`proc_pidinfo`, names only), and the one under `~/.codex/sessions` names the conversation. With several, it is the newest that was begun in the terminal.
- **OpenCode** has nothing of the kind. The launcher takes the conversation that changed last in the chat's folder since the chat's shell began. That is only asked when one OpenCode chat runs in the folder. With two there, each keeps what was last known of it: the conversation it was opened with, or nothing. An OpenCode started in the same folder outside the launcher can be taken for the chat's.

`codex resume <id>` and `opencode --session <id>` open a specific conversation. Neither harness reports when it is at work, so the mark for a working chat is not shown for them.

## How a release is signed

Every build runs under the hardened runtime, also the one `./build-app.sh` signs for local use, so what the checks run is what a release runs. Under the hardened runtime macOS refuses a program the camera, the microphone, Apple events, contacts, calendars, photos and the location unless the app that is responsible for it holds the matching entitlement, and for a program in a chat that app is the launcher. `Launcher.entitlements` therefore lists those seven, and `Info.plist` says for each of them that a program in a chat is asking. The launcher itself uses none of them, loads no code from outside its bundle and needs no other exception.

`./release.sh` signs with a Developer ID certificate and Apple's timestamp, sends the app and then the disk image to Apple's notary service, and staples the tickets into both, so that neither the first mount nor the first launch has to ask Apple online. The window of the disk image is laid out by `Release/DS_Store`, a file that Finder wrote once for a disk with the same name and the same files. It also says which picture lies behind the icons: `Release/background.tiff`, which `Release/background.swift` draws.
