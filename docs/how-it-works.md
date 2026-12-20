# How it works

Notes on what happens between a click in the launcher and a running Claude Code session. Line numbers and behaviour were checked against oMLX [v0.8.6rc2](https://github.com/jundot/omlx/tree/v0.8.6rc2) and can move in later versions.

## From the window to Claude Code

1. The app starts your login shell on a pseudo-terminal of its own: `<shell> -l -i -c 'exec "$@"' <shell> <script> --native <mode> <folder> <model> <harness> [session]`. The shell starts in your home folder and reads its startup files, so `PATH` is what Terminal would give, and then replaces itself with the launcher script. The folder, the model and the harness are passed as arguments and never pasted into a command string.
2. The script, `Shellstar.command`, checks the arguments whole. The mode is `new`, `continue` or `resume`. The harness is oMLX's name for it, in lower-case letters, digits and underscores, and not one of the desktop apps. A session is accepted only with `resume`, only for a harness whose conversations the app can list, and only in the form that harness gives its ids: a UUID for Claude Code and Codex, `ses_` and letters and digits for OpenCode.
3. The script changes to the folder only now, so nothing in a project runs before the tool that asks whether you trust the folder, and runs `omlx-cli launch <harness> --model <model>`. For Claude Code that is `launch claude`, followed by `-- --continue`, `-- --resume` or `-- --resume <session>` when needed. Another harness gets its own words after the `--`: Codex continues with `resume --last`, lists its conversations with `resume` and opens one with `resume <session>`, and OpenCode opens one with `--session <session>`.
4. oMLX works out the server address, the models and the context window, sets up the harness and replaces itself with it.

Which harnesses there are, and whether each is installed, is what `omlx-cli launch list` prints. The app asks through the same login shell, because oMLX looks for each program on the `PATH`. What a harness is asked for to continue, to list its conversations or to open one of them, and the smallest context window it takes, is a table in `Sources/Harness.swift`. The Terminal menu gets that table from the app with the model list.

oMLX starts Claude Code with `CLAUDE_CODE_DISABLE_NONESSENTIAL_TRAFFIC=1`, which also keeps it from updating itself or saying that it could. So the app looks instead. It runs the harness with `--version` through the login shell, at most every six hours, and asks the npm registry for the package's `dist-tags` once a day (half an hour after an answer that did not come). `latest` there, when it is a plain version and a later one, is what the project offers. **Update…** runs the harness's own update command from the same table, in the login shell and in the home folder, in a tab of the window. When that run ends the list of installed harnesses and the version are read again. Hermes and Mistral Vibe have no package on npm and are only asked for their version.

The launcher never sets Claude Code's environment itself. oMLX does that, so the launcher keeps working when oMLX changes the details.

With **Settings › Chats › Open Chats In › Terminal**, step 1 is different: the app writes a short `.command` file, asks Terminal to open it and quits. The rest is the same.

## A chat in the window

The built-in terminal is [SwiftTerm](https://github.com/migueldeicaza/SwiftTerm). What the app adds around it:

- **Environment.** The chat gets the app's environment without the identity of whatever terminal the app was started from (`TERM_PROGRAM`, `ITERM_*`, `KITTY_*`, `TMUX` and the like), and with `TERM=xterm-256color`, `COLORTERM=truecolor`, `TERM_PROGRAM=Shellstar` and `TERM_PROGRAM_VERSION`. `SHELLSTAR_EMBEDDED=1` tells the script that the app shows the end of the chat itself. The script takes it out of the environment before it starts anything.
- **Embedded mode.** With that variable the script does not resize or reopen anything and never waits for a key. It ends when the tool ends, with the tool's exit status. When nothing could be started it says why and ends with status 78. The bar under an ended chat is made from that status: 0 is "Chat ended", 78, 126 and 127 mean that the chat could not be started, anything else is an error from Claude Code.
- **On pipes.** A chat that speaks with its harness in lines of JSON instead of a terminal (`Sources/ChatPipe.swift`, for the Chat view) starts the same way, with `SHELLSTAR_EMBEDDED=pipes`. The script then puts the pipes aside for the harness, reads nothing from them, writes what it says itself to standard error, answers no to anything it would ask, and starts the harness with the words in `SHELLSTAR_PIPE_WORDS`, one a line, first after `--`. The program leads a session and a process group of its own, as a terminal's shell does: an interrupt is `SIGINT` to that group, as Ctrl+C is, and ending the chat closes its input and then ends it as closing a chat does. The pipes are made and marked close-on-exec while no terminal's program is being forked (`ChatPipe.forking`): SwiftTerm's fork passes on every descriptor that is not, and a terminal's program holding a pipe's end would keep it from ever closing.
- **Ending a chat.** Closing a chat sends `SIGHUP` to every process the chat started, as closing a Terminal window does, and the script passes it on to the tool. What is still running after a second gets `SIGTERM`, and after two seconds `SIGKILL`. A process that is started while this goes on is found and ended too. Quitting waits until no process of any chat is left, including a chat that was just being launched.
- **Untrusted text.** A window title or a notification that a program sends is cut to one line of limited length, with control and direction-changing characters removed, before it is shown anywhere.
- **Clipboard.** SwiftTerm on its own lets whatever is printed read and replace the clipboard (`OSC 52`). The app answers those requests itself: nothing is read and nothing is replaced, as in Terminal. ⌘C, ⌘V and the Edit menu work as usual.
- **Colours.** A program chooses greys for a dark terminal or a light one without knowing which this is. The terminal draws text at a contrast of at least 4.5 to 1 against its background, so faint text stays readable in both appearances. Block characters that draw shapes keep their colours. In the app's window the script's own card uses the terminal's text colour instead of fixed greys.
- **Font.** The terminal's font is a family name in `font-family` in the settings folder, beside the size in `font-size`. An empty file means the system's monospaced font. A terminal is a grid, so a family is used only when it is installed and its Latin letters are all one width, which is asked of the font's own glyphs: some fonts made for terminals do not say that they are fixed pitch, and some that say so hold only symbols. Any other name leaves the system's font in place, and the choice stands for when the font is back.
- **Status bar.** The line under a running chat is put together from three places, all of them only read. Claude Code lists every running session in `~/.claude/sessions/<process id>.json`, with the session's id and folder. The app looks for such a file among the processes the chat started, and passes over one that says it began before its process did, because that is a leftover of an earlier process with the same number. From that session's transcript it takes the newest reply of the main conversation: the model, the `effort` Claude Code recorded for it, and its token counts. Speed comes from oMLX's `usage.sqlite3`: the hour that runs, else since the hour before, else today, with three seconds of generation as the least that counts, and the seven-day figure when today has none. Memory comes from the model list oMLX already gives. All of this is read every two seconds for the chat that is shown, away from the main thread, a transcript only when it has changed, and not at all while the bar is hidden (`status-bar` in the settings folder says `off`) or shows none of the chat's facts. A field that is missing or is not one plain word shows nothing.
- **What the bar shows.** Nine facts, in this order: the model, the effort, the context, the speed, the prefill, the model's memory in oMLX, and the Mac's CPU, GPU and memory. All nine show at first, because together they answer whether a slow reply is the model's doing or the Mac's. `status-bar-items` in the settings folder lists the chosen ones by name, one a line (`model`, `effort`, `context`, `speed`, `prefill`, `model-memory`, `cpu`, `gpu`, `memory`), and the bar keeps the file's order. A name the app does not know is passed over, and without the file all nine show. The switches in **Settings › Status Bar** and the bar's right-click menu write the file, and a fact turned on there goes back to its place in the order above. A window too narrow for all of them leaves out the least telling first: the prefill, the model's memory, the CPU, the effort, the GPU, the Mac's memory, the speed and the context, until only the model's name is left, shortened in its middle. No fact is wrapped or cut off.
- **The Mac's load.** CPU, GPU and memory are the whole Mac's, read as oMLX's own menu bar reads them, with no privilege and no private framework. CPU is the share of the processors' time that went to user, system and nice work since the reading before, over every core (`host_processor_info`). GPU is the `Device Utilization %` that the GPU's driver publishes in the I/O Registry (`IOAccelerator`, `PerformanceStatistics`); where no GPU publishes it, as in a virtual Mac, GPU is left out. Memory is wired, active and compressed pages (`host_statistics64`) of all the memory the Mac has, in whole gigabytes, as oMLX's menu bar shows it next to MEM. Activity Monitor counts its Memory Used a little differently, so the two can be some gigabytes apart. When macOS reports memory pressure (`kern.memorystatus_vm_pressure_level`), the figure turns orange with a warning sign, and red when it is critical. The model's memory, with the outline chip, is what oMLX says the chat's model takes. The three are read once a second, with a fifth of a second of leeway so that macOS can wake for it together with other work, and only while a running chat's bar is on screen with one of them chosen: not while the window is closed, in the Dock or covered by other windows, nor under a chat that has ended. The bar is drawn again only when a figure it shows changes, and the same holds for the live speeds.
- **Menu bar.** The item is one status item whose picture the app draws itself: the icon's mark, `>*`, whose asterisk turns while at least one chat reports that it works, and a badge with the number of chats that wait, which is the number on the Dock icon. It is a single colour with a hole for the number, so macOS tints it like every other item. While a chat works the picture changes ten times a second, a sixth of a turn each second. When macOS is asked to reduce motion it does not change: the asterisk stays upright with a hole in its middle for as long as a chat works. `Sources/ShellstarMark.swift` holds the mark's shapes, and the picture in `AppIcon.icon` is drawn from the same numbers. With the item on, the app no longer ends when its window closes: the chats keep their terminals and processes, the window stops asking oMLX for its state until it is shown again, and a chat counts as looked at only while the window is on screen. `menu-bar` in the settings folder says `off` when the item is turned off.
- **The header.** The window's title is the shown chat's folder, and its subtitle the folder's path, with the home folder as `~`. The capsule in the middle of the toolbar (`ChatHeader` in `Sources/ChatHeader.swift`) has the chat's harness, its model and the engine, apart by thin lines, and the engine alone while no chat is shown. The engine's part has a green dot and the engine's name while it answers; a spinner while it starts, is checked or loads its models; and an orange dot with what is wrong otherwise: `oMLX stopped`, `not installed`, `offline` for an engine the app does not start, `not answering` after three checks without an answer, or the status's own words, such as about the API key. **Start** follows where the app can start the engine, else **Reload** (⌘R), except while the engine is only slow to answer. For VoiceOver each part has its own label, and the engine's keeps the status's words and tooltip. The toolbar gives an item the width it asks for and moves what does not fit into its menu, so the capsule asks for no more than the room between the title and the tools, which `ToolbarRoom` measures from the window whenever the window, the sidebar, the title or the tools change. Until then it takes no more than the narrowest window has, because an item in that menu does not come back by getting narrower. With less room the model's name is shortened in its middle down to 64 points, then the harness's symbol goes, then the model, then the harness.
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

While chats are open the app keeps a list of them in `open-chats.json`: for each the folder, the harness, the model, and the conversation's id once it is known. It writes the list when it changes, looked at every two seconds, and once more at the moment it quits, so the list survives a crash or a restart of the Mac. A chat that you close leaves the list. A chat in its terminal that ends by itself does not come back at the next start; one in the Chat view whose program ended does, since it goes on with the next message.

Which conversation a chat is comes from the same place as the status bar's figures: for Claude Code the file it keeps for each running session, found among the chat's own processes, and for Codex and OpenCode what "Codex and OpenCode" below describes. The id can change while a chat runs, after `/clear` for one, so it is looked up again every ten seconds, once more when the app quits, and right before the chat moves to the Chat view.

At the next start each entry whose folder is still there becomes a row under its project in the sidebar, with no process behind it. It costs nothing: no shell, no harness, no model. Its title is read from the harness's own record of the conversation. **Continue** starts the row like any other chat, in the harness it ran with, whichever one the project uses now: as `resume` with the conversation's id when the id is known, and as `continue` otherwise, which for Hermes Agent, Copilot CLI and Goose is the folder's newest by its id (see [The other harnesses](#the-other-harnesses)). For the harnesses other than Claude Code, Codex and OpenCode the id is known only for a chat that was opened from the list. A row nobody touches is offered again at the start after that. With **Settings › Chats › Reopen Chats After Quitting** off, the file is removed and nothing is written.

## Chat mode

A Claude Code or Codex chat is in its terminal or in the Chat view, never both, and a new chat starts in its terminal. In the Chat view the harness speaks in lines of JSON on pipes (see "On pipes" above): Claude Code with `--output-format stream-json`, Codex through its app-server. One `ChatSessionController` per chat (`Sources/ChatSessionController.swift`) owns the engine and the transcript the view shows, with the turns and the files each changed, the approval or question that waits, and the tokens. It turns what the engine says into the states a terminal's chat has: at work, waiting for you (an approval or a question counts), done, stopped with the reason, or idle after a turn you stopped. So the sidebar's row, the menu bar's counts, the Dock's number, notifications and Notice Stuck Chats follow it as they follow a terminal, and the line under the chat gets the model, the context used and the window from the engine's own counts.

- **The view.** **Chat | Terminal**, in a capsule of its own left of the harness's in the toolbar, moves a Claude Code or Codex chat (`ChatSurfacePicker`, through `PickerState.move`); a move that cannot happen says why in the line under the chat. In a narrower toolbar it shows symbols, and where the harness's capsule needs the room it is not there (`ChatSurfacePicker.fit`). **View › Show in Chat View** and **Show in Terminal**, one item named after the other mode, with ⌘J (`Command.chatView`), moves it at any width; the item is enabled only where the move can happen (`ChatSurface.refusal`). In Chat mode the conversation takes the terminal's place (`Sources/ChatConversationView.swift`), in a column in the middle: the person's messages as bubbles on the right, the model's words as text with its Markdown (inline code, bold, lists, code blocks), thinking as "Thought for 9 s", which opens, and a summary of reasoning (Codex) open. What it shows is worked out apart from the views, in `Sources/ChatConversation.swift`: `ChatBlock` makes the blocks, with tool calls that follow each other in one group and a subagent's steps inside the call that started it; `ChatFolds` keeps what is open, one call to a group at most: the one the person opened, else a command that runs and prints, else one that failed and has not gone well since, else an edit of one file, which shows its short diff with its counts. A call's line ends with what it came to: "84 lines", "1 failed" or "12 passed" from a test runner's counts, Codex's "exit 0". Codex's command shows as it was written, without the shell around it that its input keeps. An approval is an orange card in the flow, with the command and what it is for, and the answers the engine gives, three or four: Deny on the left and, on the right, Allow Once and one that is remembered, the rule Claude Code would keep (Allow in This Project) or Codex's Allow for This Chat, with the other in its menu. Where it is kept is said under the command: Claude Code's rule in the project's `.claude/settings.local.json`; Codex's for this chat only that exact command, and Allow in All Projects a rule in `~/.codex/rules/default.rules`, which every project and every new chat follows (`ChatApprovalWords`); a question has its choices as radio buttons or checkboxes, the one the model recommends chosen, "Other…" for one's own words, Skip (nothing answered) and Answer. Once answered, either is one line. What the harness says itself rather than as the model, such as Claude Code's answer to /context or /cost, is a quiet block in the flow (`ChatReportView`): Markdown with its tables as tables, other words in their columns; a warning, such as the one Codex says once in a chat, is a line. A finished turn that Codex says changed files, or that changed more than one, ends with its files, the lines added and removed, and Review, which opens their diffs. The composer sends with Return; its menus choose the model for the next message, from the engine's list with each model's context and whether it is loaded, the reasoning effort where the engine offers one (`ChatEngine.efforts`), and the mode in the harness's words, Bypass Permissions or Full Access never asking. While a turn runs the send button is Stop (⌘.), and a line under the last words says what the turn does, the model's speed while it writes and how long it has run. The column opens at its end and stays there as it grows, unless the person has scrolled up to read. The bars over and under the terminal show over and under the conversation as they do there, the status bar included, whose context counts against the window in the chat's context report (the one the harness said, which the popover shows too) rather than the engine's list; a chat whose program ended goes on with the next message.
- **Moving.** `switchToChat()` and `switchToTerminal()` on the chat end its program first, as closing a chat does, and the next one waits until it has gone, because two programs on one conversation lose each other's messages. The same holds for a chat started again in its row in the terminal (`OpenChat.hold(until:)`): its new terminal starts once what ran there has been ended, whenever the window places it. The next one then goes on with the same conversation, resumed by its id, the one the harness says runs in the terminal at that moment. While the harness has not said which conversation runs, nothing moves, and the reason says so; nor does a chat move again while a move is still ending what ran. Claude Code reads the whole conversation again with the next message after a move, which on a local model can take a while, and the move says that.
- **Starting again in the Chat view.** Block Internet, Quiet and **Resume with Another Model** keep a chat in the Chat view: its program is ended, and once it has gone the next starts on the same conversation, with the new switches or on the model chosen (`OpenChat.restartChat`, `ChatSessionController.restart`). A message sent meanwhile waits for it. With no program running, the next message starts it with them. A program counts as running once its start has returned: Claude Code answers `initialize` only after a moment, and the first turn may be at work before that, with Stop and the row's state as for any other.
- **History.** The turns so far are read from the harness's own records without starting it (`Sources/ChatHistory.swift`): Claude Code's transcript, found as the status bar finds it, and Codex's rollout file, which Codex's list of threads names, else its `sessions` folder by the id. A helper's turns, Claude Code's own notes and slash commands are left out. Only the last 16 MB of a file is read.
- **Kept.** `open-chats.json` has `"surface": "chat"` for a chat in the Chat view, and nothing for one in its terminal, so an older version reads the file as before; a chat in the Chat view is kept whether its program runs or has ended. At the next start such a row shows its past turns and runs nothing until a message is sent.
- **What the harnesses do.** Checked against Claude Code 2.1.353 and Codex 0.179.0 with canned model servers; the streams are kept in `Tests/Fixtures/claude-stream/recorded` and `Tests/Fixtures/codex-app-server/recorded`, and the engines are tested on them.
  - Claude Code says nothing before the first message but its answer to `initialize`, and its `system/init` comes with every turn. Each message comes back once with the app's own id, and the echoes of its own commands (the model set, what /compact keeps) are not shown as yours. /context and /cost answer as a note of Claude Code's. A compaction's turn counts no tokens, so the context after /compact or an automatic compaction is the `post_tokens` its `compact_boundary` gives.
  - A turn's cost is its own: Claude Code's `total_cost_usd` is the session's so far, a resumed one's earlier runs included, and the engine takes the turn's from `model_usage_since_last_result`.
  - **Stop** asks Claude Code to interrupt the turn, and the conversation goes on. Only when that has no answer in time is Ctrl+C sent, which ends Claude Code in this mode, and the chat with it, without an error. An approval that waits is refused first. Codex's turn/interrupt has five seconds to end the turn as well, after which its program is ended, with a line that says so; and a request Codex does not answer in a minute fails, so that a start that hangs ends instead of waiting for ever.
  - A message sent while a Codex turn runs, or before Codex has named the turn of the one before, goes into that turn, as Codex 0.179.0 puts it there, in the order sent.
  - **For This Chat** sends back the rules Claude Code suggests, for the session; a suggestion to change the mode goes only when it is the only one, as for an edit, and then puts the chat in Accept Edits. **Always** writes the rules to the project's `.claude/settings.local.json`, and is not offered for an edit, whose only suggestion is the mode, which `--permission-mode` would override at the next start. Bypass Permissions needs no other flag.
  - For Codex, **For This Chat** is `acceptForSession`, which covers the very command, and **Always** the rule Codex proposes, which Codex writes to `~/.codex/rules/default.rules` for every project. Codex warns with every turn that it has no metadata for a model it does not know, as any local one; the chat shows that once.
  - A conversation resumed by its id goes on as it was, in both directions: `claude --resume <id>` or `codex resume <id>` in a terminal sees the chat's turns, and the chat sees the terminal's.
  - A question of Claude Code's (AskUserQuestion) is answered with the labels chosen, several joined with ", ", or your own words. **Skip** answers it as Claude Code itself skips one, "[No preference]" with the note that it was skipped, and the model reads that you did not answer, or which one of several you skipped; an empty answer would read, beside another answered, as no question at all. Codex 0.179.0 asks only in Plan mode or with its feature `default_mode_request_user_input`, which is under development and not turned on here; when it does ask (`item/tool/requestUserInput`), the answer goes by each question's id, and a skipped one is left out, which the model reads as it is. Stop lets go of a question as of an approval.
  - **Effort** is Claude Code's levels for the model, low to max, as its answer to `initialize` names them, for a local model too, whose server is then sent `output_config.effort` and does with it what it will. It changes while Claude Code runs (`apply_flag_settings`), and a chat that starts again begins with it (`--effort`). Claude Code takes a level it does not have without a word and keeps the one before, so only the model's are offered. Codex sends the word on the next `turn/start`, and the provider gets it as `reasoning.effort`, whatever it is; Codex's model list has only its own models, so a chat offers low, medium and high, and keeps it for the turns after as Codex does.
  - Claude Code 2.1.353 has no TodoWrite in this mode, so a Claude Code chat has no plan; a call of it that a model makes all the same is refused, and is not shown as one. Codex runs each command in your shell, `/bin/zsh -lc '…'`; the chat says the command inside.
- **What it leaves out.** In the Chat view the chat has no shell, so the harnesses' hooks, the browser for agents and the per-chat proxy of Network are not set up; the engine's own events say what the hooks would. Block Internet and Quiet still hold. Interrupt and Ask and Compact are a terminal's.

## A worktree for a chat

The worktree sheet works out where the worktree would go before git is asked for anything, by reading the repository's own files: `.git` (a folder, or the one-line file of a linked worktree), `commondir`, `HEAD`, `refs/heads` and `packed-refs`. A name git would refuse, a branch that exists and a folder that exists are said in the sheet while you type. So is a repository without a commit, which has nothing to check out.

The folder is `<parent>/<name>-worktrees/<name>-<branch>`, where `<name>` is the folder of the repository's first work tree and the branch has its slashes and other awkward characters turned into hyphens. A project that is a subfolder of its repository maps to the same subfolder of the worktree, and a project that is itself a linked worktree gets a sibling in the same `-worktrees` folder.

Then the app runs `git -C <project> worktree add -b <branch> <folder> HEAD`, through the login shell and with `GIT_TERMINAL_PROMPT=0`, for at most three minutes. Elsewhere the app runs git with the repository's hooks and filters switched off, because looking at a folder must not run code from it. Here they stay on: this is a checkout you asked for, and one without the repository's filters (Git LFS, line endings) would not be the project. What git prints when it refuses is shown in the sheet.

When git is done the new folder gets the model, the harness and the launch options of the project it came from, joins the project list, and a new chat starts in it. If you left the sheet meanwhile, the folder only joins the list.

## The Settings window

Every row of Settings is one entry in `Sources/SettingsCatalog.swift`: its pane, its section, its title, the line under the title, the longer text that shows when the pointer rests on it, and words it is also found by. The panes, the search and the checks all read that table, and a check makes sure that every path into Settings that this file, the guide, the README and the app's own words give, such as **Settings › Chats › Open Chats In**, names a pane and a row that are there.

- A change is saved as it is made, through the same paths as the menus and the keys: the small files in the settings folder (`interface`, `engine`, `endpoint`, `chats`, `notifications`, `restore-chats`, `menu-bar`, `font-family`, `font-size`, `harness`, `harness-updates`, `status-bar`, `status-bar-items`, `app-updates`, `update-channel`), `browser.json` for the browser, the Keychain for the custom endpoint's key, and the app's preferences for the appearance. A change that cannot be saved is undone and a banner at the foot of the window says why.
- The search matches each of its words against a row's title, its line, its pane's name and its other words, ignoring case and accents, and shows what it found by pane, with the rows' own controls.
- **Reset to Defaults** (its button **Reset…**) goes through each row's own setter with the value it has at first, so that the window, the open chats and the menu bar follow as they do for a click: the window at the start, the system's appearance, the item in the menu bar, chats in the window, the open chats listed again, notifications, the system's monospaced font at 13 points, the default harness from `TOOL` in the config or Claude Code (the `harness` file is removed), oMLX for new projects (the `engine` file is removed), the daily question to npm, benchmark run folders kept for 7 days, the status bar with all nine facts, and the browser on, without scripts, asking before its tools, with dev servers beside the chat, asking before a click takes over. The recent and pinned folders, each folder's engine, model, harness and launch options, the custom endpoint and its key, the sites allowed in `browser.json`, each project's website data and the list of open chats are not touched, and of About only the update channel goes back, to Stable: whether the app asks GitHub for updates stays as you chose it, because a reset should not start a request you turned off.

## The browser for agents

A chat in the window can drive a browser beside its terminal. From the harness to the page:

```
harness ──starts──▶ shellstar-browser --mcp        (or the chat's shell runs: shellstar-browser click e3)
                        │ one JSON line each way, over <config>/browser.sock
                        ▼
Shellstar: which chat asks ─▶ settings, who has the browser, steps ─▶ page scripts and real input ─▶ the chat's WKWebView
```

### The helper

`shellstar-browser` is a small program in `Shellstar.app/Contents/Helpers`, built from `Helper/` and `Sources/BrowserProtocol.swift` with Foundation alone. The app compiles the same `BrowserProtocol.swift`, so the two agree on the requests, the replies and the list of tools.

- `shellstar-browser --mcp` is an MCP server on standard input and output: JSON-RPC 2.0, one message a line, nothing else on standard output. It answers `initialize`, `ping`, `tools/list` and `tools/call`. Each call becomes one request to the app, and the reply's text is the tool's result, marked as an error when the request failed. A screenshot comes back as an image, and its file is removed. When the app cannot be reached the server still starts and lists its tools, and every call answers "Shellstar's browser is not reachable. It works in chats started from Shellstar's window."
- Any other first word is a command: `shellstar-browser snapshot`, `shellstar-browser fill e4 "a@b.c"`, `shellstar-browser wait "Saved" --timeout 20`. Positional words stand for the parameters the table below gives them, and every parameter also takes the form `--name value`. `--json` prints the reply as it came. The exit status is 0 when the command worked, 1 when it failed, with the reason on standard error, and 2 for a command line it does not understand. `shellstar-browser help` lists the commands. A screenshot is printed as the path of its PNG, and the file stays.
- `shellstar-browser --browser <url>` is what a chat's `BROWSER` runs: it opens a page on this Mac in the chat's browser and hands any other to the person's own, as [Dev servers beside the chat](#dev-servers-beside-the-chat) says.
- The socket is `--socket <path>`, else `SHELLSTAR_BROWSER_SOCKET`, else `browser.sock` in `SHELLSTAR_CONFIG_DIR` or `~/.config/shellstar`.

### The socket

The app listens on `browser.sock` in its configuration folder, a Unix stream socket with mode 0600. It removes a socket left behind by an earlier run, and refuses to replace a file there that is not a socket. A Unix socket's path has room for 103 bytes: a configuration folder deeper than that gets its socket in a short folder of the temporary directory, and the chats are told that path.

A request is one line of JSON, and so is its reply:

```
{"version":1,"id":7,"command":"click","arguments":{"ref":"e3"},"client":"Codex"}
{"id":7,"ok":true,"text":"Clicked \"Save\".","tab":"t1"}
```

`tab` names the tab the reply is about. A helper that does not know it reads the text alone.

A connection may send several requests, and they are answered in order. A line longer than 4 MiB, or one that is not a request, is answered with `badRequest`, and a helper of another version with `version`. A slow command, such as a `wait` or a site that waits for your answer, holds up only its own connection.

### Which chat asks

A request names no chat. The app asks the kernel who is at the other end of the socket: `getpeereid` for the user, which must be yours, and `LOCAL_PEERPID` for the process. From that process it walks up through the parents until it reaches the shell of a chat in the window. The harness, an MCP server the harness started and a command the harness ran are all below that shell, so all of them count as that chat. One chat therefore cannot drive another's browser. A process below no chat's shell is answered with `notChat`: a program in Terminal.app, one that launchd started, or one that left its chat and was taken over by launchd.

The one exception is Hermes Agent, whose commands run in a process that launchd started (see [Hermes Agent](#hermes-agent)). Its requests carry a `pass`, which names one chat. The app takes it only from a process below no chat's shell whose parents lead up to a gateway of Hermes's, and only when one living chat was given it. A process whose number or parents cannot be read is answered with `notChat`, whatever it carries. A process below a chat's shell is that chat's, whatever pass it carries.

### What each harness is told

While the browser is on, a chat starts with two more variables: `SHELLSTAR_BROWSER_SOCKET`, the socket's path, and `SHELLSTAR_BROWSER_HELPER`, the helper's. Each harness also gets the words or the variable that names the MCP server, for that launch only. No harness's configuration file is changed. With **Open Dev Servers Beside the Chat** on, every chat, whatever its harness, also gets `BROWSER`, and `SHELLSTAR_BROWSER_FALLBACK` when it had a `BROWSER` of its own: see [Dev servers beside the chat](#dev-servers-beside-the-chat).

| Harness | What the chat starts with |
| --- | --- |
| Claude Code | `--mcp-config=~/.config/shellstar/browser/claude-mcp.json`, one word, and a file that names the server: `{"mcpServers":{"shellstar-browser":{"type":"stdio","command":"<helper>","args":["--mcp","--socket","<socket>"],"alwaysLoad":true}}}` |
| Codex | `-c mcp_servers.shellstar_browser.command="<helper>"`, `-c mcp_servers.shellstar_browser.args=["--mcp","--socket","<socket>"]` and `-c mcp_servers.shellstar_browser.tool_timeout_sec=210` |
| OpenCode | `OPENCODE_CONFIG_CONTENT` with `"shellstar-browser": {"type":"local","command":["<helper>","--mcp","--socket","<socket>"],"enabled":true}` under `mcp`, merged into the value the chat already had |
| Copilot CLI | `--additional-mcp-config @~/.config/shellstar/browser/copilot-mcp.json`, a file that names the server |
| Mistral Vibe | `VIBE_MCP_SERVERS`, a list with `{"name":"shellstar_browser","transport":"stdio","command":"<helper>","args":["--mcp","--socket","<socket>"]}` added to the one the chat already had |
| Pi | `--skill <Shellstar.app>/Contents/Resources/BrowserSkill`, a skill that teaches the `shellstar-browser` command through `$SHELLSTAR_BROWSER_HELPER`; only when the skill is in the app, since Pi does not start with a skill that is missing |
| Hermes Agent | `PATH` with `~/.config/shellstar/browser/hermes/<chat>` in front, a folder of the chat's own with a `shellstar-browser` script in it, and `SHELLSTAR_BROWSER_PATH` naming the folder for `Shellstar.command`. No words: the skill is in Hermes's own folder, which the person chose in Settings. See [Hermes Agent](#hermes-agent) |
| OpenClaw, Qwen Code, Oh My Pi, Goose | The two variables alone (and `BROWSER`, as every chat) |

The files are written with mode 0600, and only when what they should hold has changed. The reasons for some of the details:

- Claude Code gets neither `--settings` nor `--disallowedTools`. oMLX adds its own defaults for both only when the caller passes neither, and those defaults must stay. Its `--mcp-config` takes several files, so the path is joined to it with `=`: a launch option after it is not read as another file. `alwaysLoad` keeps the browser's tools in every request: Claude Code otherwise holds MCP tools back behind its tool search, which oMLX does not take part in and small models seldom think of. The helper also marks each tool with `_meta` `anthropic/alwaysLoad`, for a server added by hand.
- Every server gets the socket's path in its arguments. Codex does not pass its environment on to its MCP servers, and others pass only a few variables. Codex's sandbox also keeps the shell's commands away from the socket, so Codex's agent uses the tools, not the command.
- A site that asks you waits two minutes, then the page loads. The helper waits 200 seconds for the app, and Codex gives a call 210, so the helper's answer comes first.
- An `OPENCODE_CONFIG_CONTENT` or a `VIBE_MCP_SERVERS` that is set already keeps what it holds, with the server added to it. An `OPENCODE_CONFIG_CONTENT` that is not a JSON object is left alone, and that chat gets no browser tools.
- Paths with blanks, quotes, backslashes and accents are escaped for each format: JSON in the files and variables, TOML strings in Codex's `-c` words.

The words travel in `SHELLSTAR_BROWSER_WORDS`, one a line. `Shellstar.command` reads them only when the app started the chat, and puts them after the `--`, behind its own words for Continue and Resume and before the project's launch options:

```
omlx-cli launch claude --model <model> -- --resume <session> --mcp-config=~/.config/shellstar/browser/claude-mcp.json --permission-mode plan
```

A chat from the Terminal menu, or one handed to Terminal.app, gets none of this.

### Hermes Agent

Hermes Agent cannot be told of the browser the way the others are. Its source (1.0.4) gives three reasons:

- It takes no MCP server for one run. It reads its servers from `mcp_servers` in its `config.yaml` alone (`_load_mcp_config` in `tools/mcp/transport.py`), and oMLX writes that file again each time it starts Hermes.
- A skill it is asked to load at the start (`-s`) has to be in one of its own skills folders, and a path to one elsewhere is refused. A session whose only such skill is missing, or turned off in Hermes, is refused too (`render_launch_skills` in `gateway/session_policy.py`).
- Its chat is a client. The agent and its tools run in a gateway of Hermes's own, one per profile, which macOS starts apart from the chat: launchd is its parent. A command Hermes runs is below no chat's shell, so the question of [which chat asks](#which-chat-asks) has no answer for it.

So the person adds the skill once, and each chat gives Hermes's commands a way to the browser:

- **Settings › Browser for Agents › Browser Skill for Hermes Agent** writes one skill, `skills/shellstar-browser/SKILL.md`, in Hermes's home: `HERMES_HOME`, else `~/.hermes`, or there the profile that `active_profile` names, as a plain `hermes` finds it. Turned off, it removes that file, and the folder when nothing else is in it. The skill's head says `author: Shellstar`. A skill of the same name without that line is the person's own: the switch cannot be used, and the file is never written over or removed. The skill is made from the app's own, with the command's name in place of `$SHELLSTAR_BROWSER_HELPER`, which Hermes's commands do not have, and a part on what is different in Hermes: the time to give its `terminal` tool, its own browser tools, and what to do in a chat that Shellstar did not start. As the browser starts, a skill the app wrote is made the same as the app's again. Reset to Defaults leaves it as it is.
- Hermes lists the skill with its others and loads it when it needs a page. Its list shows 60 characters of each skill's description (`skills.index_desc_limit`), so the skill's is one sentence of that length, as Hermes's own skills' are: "Open and check web pages in the browser the person watches." A chat does not name the skill with `-s`: a skill the person turned off in Hermes would then keep the chat from starting.
- What Hermes hands from the chat that starts a session to the session's commands is `PATH` (`agent/session_client_env.py`); the socket's variable is not among what it hands on. So a Hermes chat starts with a folder of the app's in front of `PATH`, one per chat, and a script in it named `shellstar-browser`:

  ```sh
  #!/bin/sh
  export SHELLSTAR_BROWSER_SOCKET='<socket>'
  export SHELLSTAR_BROWSER_PASS='<pass>'
  exec '<helper>' "$@"
  ```

  `Shellstar.command` puts the folder in front of `PATH` again after the person's shell files have run (`SHELLSTAR_BROWSER_PATH`).
- The pass and the folder's name are random, 16 and 8 bytes from the system's random source, made as the chat starts: nothing about the project or the chat gives them away. The helper puts `SHELLSTAR_BROWSER_PASS` on every request. Two Hermes chats, in one project too, have two passes and each its own pane. The folder and its script go when the chat ends or is started again, and as the app starts it removes every folder an earlier run left.
- A pass counts only from a process whose parents lead up to Hermes's gateway: a Python, by the file it runs, started with `gateway run` for Hermes's `hermes_cli.main`, in one of the ways Hermes 1.0.4 starts it (`-m hermes_cli.main` for a chat, as `spawn_unmanaged_gateway` in `hermes_cli/gateway_runtime_start.py` does; its `hermes` launcher and the code for `-c` in `hermes_cli/_launchers.py`, for its launchd service). These are the shapes Hermes itself takes for its gateway (`_gateway_command_subcommand` in `gateway/status.py`). A program in Terminal.app, a launchd job of someone else's or a process that left the gateway gets `notChat` with the pass too.
- What this cannot keep out: Hermes runs every session's commands in one gateway, outside the chats. Another session of that gateway, one in Hermes's own window, a messaging app or a chat Shellstar did not start, runs its commands below the same gateway and as the same account, so it can read a chat's script and use that chat's browser while the chat runs. A program that runs as the person could also start a gateway of its own with those words. The pass keeps the browser from programs outside Hermes, not from Hermes's other sessions.
- Hermes keeps a session's `PATH` as it was when the session began, and a chat that goes on with an earlier conversation (Continue, Resume) does not hand it a new one. That conversation's commands then look for the folder of the chat that began it, which has gone, and do not find `shellstar-browser`. The skill tells Hermes to use its own browser tools then; a new conversation has the browser again.
- Hermes's own browser tools, such as `browser_exec`, still drive a browser of its own, which the person does not see. The skill tells it to use `shellstar-browser` for the pages the person should see.

### Tools without asking

Claude Code in auto mode, Codex, Copilot CLI and Mistral Vibe ask the person before each call of a browser tool, so a sign-in can take a dozen approvals. With **Settings › Browser for Agents › Use Browser Tools Without Asking** on (it is off at first), a new chat also starts with the browser's tools allowed, in each harness's own words and for that launch only:

| Harness | Added |
| --- | --- |
| Claude Code | `--allowedTools=mcp__shellstar-browser`, one word: the option takes several values, and a rule that names only the server allows each of its tools |
| Codex | `-c mcp_servers.shellstar_browser.default_tools_approval_mode="approve"` |
| Copilot CLI | `--allow-tool=shellstar-browser`, one word: a server's name alone allows all of its tools, for that run |
| Mistral Vibe | `VIBE_TOOLS__shellstar_browser_browser_<tool>__PERMISSION=always`, one variable for each of the browser's tools, which Vibe adds to the tool settings of its own files |
| OpenCode | `"permission": {"shellstar-browser_browser_*": "allow"}` as the last rule of the `build`, `plan` and `general` agents in `OPENCODE_CONFIG_CONTENT`. OpenCode asks only when a `permission` setting of the person's says so, and its last matching rule wins; the person's own rules keep their order, and other agents are left as they are |
| Pi, Hermes Agent | Nothing: they use the `shellstar-browser` command, not tools |
| OpenClaw, Qwen Code, Oh My Pi, Goose | Nothing: they have no browser tools |

- Only the browser's tools are allowed. Everything else asks as the harness's own permission mode says, and the person's settings are left as they are.
- The words go in `SHELLSTAR_BROWSER_WORDS` with the others, after the server's, and the variables are set beside the rest.
- Claude Code still gets neither `--settings` nor `--disallowedTools`: oMLX looks for those two, not for `--allowedTools`, and its defaults stay.
- The words and variables are fixed when the chat starts. A chat that is open keeps asking after the setting changes, and one started after it is turned off asks again.
- A site beyond this Mac still asks in the pane, whatever the setting: that question is the browser's own, not the harness's.

### The tools

The MCP server and the command are made from one table in `Sources/BrowserProtocol.swift`, `BrowserTool.all`, which also holds the descriptions the model reads. The descriptions are short and say each thing once: the loop (open, act by ref, read the reply) is in the server's instructions, and the schema gives a parameter's default and its minimum, so that a small model is not drawn into filling it in.

| Tool | Command | What it does |
| --- | --- | --- |
| `browser_status` | `status` | Which page the agent's tab shows, or the list of tabs when there are two or more, and whether the agent or the person has the browser |
| `browser_open` | `open <url>` | Opens a URL, and the reply lists the page. `localhost:5173` without a scheme gets `http://` |
| `browser_back`, `browser_forward`, `browser_reload` | `back`, `forward`, `reload` | Moves through the tab's history, loads the page again |
| `browser_snapshot` | `snapshot [scope] [--all] [--amount n]` | The page's interactive elements, each with a ref. `amount` is the command's alone: MCP's schema leaves it out |
| `browser_find` | `find [role] [name] [--text words]` | Elements by role and name, or by visible text, label or placeholder |
| `browser_click` | `click <ref> [--wait_for <text>]`, or `click --x <x> --y <y>` | Clicks an element, or a point of the viewport in CSS pixels. `wait_for` waits up to 10 seconds for the text afterwards, as `wait` does |
| `browser_fill` | `fill <ref> <text>` | Replaces a field's text, and says what the field holds afterwards |
| `browser_type` | `type <text> [--ref <ref>]` | Types where the focus is, or into the element after clicking it |
| `browser_press` | `press <key> [--wait_for <text>]` | A key or combination: `Enter`, `Tab`, `Escape`, `ArrowDown`, `Meta+a`, `Shift+Tab` |
| `browser_select` | `select <ref> <value>` | Chooses an option by its value, else by its label |
| `browser_scroll` | `scroll [direction] [--amount n] [--ref <ref>]` | Scrolls by screens, or brings an element into view |
| `browser_wait` | `wait [text] [--ref <ref>] [--url <part>] [--timeout s]` | Until the text, the element or the URL is there: every 200 ms, 10 seconds unless asked, 60 at most |
| `browser_text` | `text [scope] [--amount n]` | The page's readable text, cut at `amount` characters with a note |
| `browser_console` | `console` | Up to 50 console lines and page errors since the last call, and how many older ones were left out |
| `browser_network` | `network [url] [--failed] [--all]` | The page's requests since the last call, up to 50: method, status, type, URL and time, and why one failed. `failed` keeps those that failed, `url` those whose URL contains the words, `all` every request kept (500 at most), not only new ones. A request still under way is shown each time until it is done |
| `browser_screenshot` | `screenshot [--all]` | A PNG of the view, or of the whole page, for models that read images |
| `browser_eval` | `eval <expression>` | Runs JavaScript in the page and returns its value as JSON, at most 4,000 characters. Only with **Allow Scripts in Pages** |
| `browser_clear_data` | `clear_data [site] [--kinds <kinds>] [--all]` | Clears this project's cookies, storage and cache for the page's site, a site or address given, or every site with `all`, and reloads the chat's pages of it. `kinds` is `cookies`, `storage`, `cache` or `all`. Sites beyond this Mac ask the person. See [Website data](#website-data) |
| `browser_resize` | `resize [device]`, or `resize --width <w> --height <h>` | Lays the page out at a device's size (`phone`, `tablet`…), at a width and height in CSS pixels, or with `fit` at the pane's own again. See [Page sizes](#page-sizes) |
| `browser_show` | `show` | Shows the pane to the person, with the tab given at the front |
| `browser_tabs` | `tabs [list \| new [<url>] \| select <tab> \| close [<tab>]]` | Lists the chat's tabs, or opens, selects or closes one. See [Tabs](#tabs) |

Every tool but `status` and `tabs` also takes `tab` (`--tab t2`), the tab to read or act in; without it the command goes to the agent's tab, or to the tab of the ref it is given.

### What the agent reads

A snapshot is text. Its first line is `Page: <title> — <url>`, then comes one line per interactive element, `- role "name" [eN]`, with `= "value"` for a field and its states after it (checked, disabled, expanded, required and the like). A sign-in form, for example:

```
Page: Sign In · Shop — http://localhost:5173/login
- link "Home" [e1]
- textbox "Email" [e2] = "ada@example.test"
- textbox "Password" [e3] = "••••"
- checkbox "Keep me signed in" [e4] checked
- button "Sign In" [e5]
```

- Interactive means links, buttons, fields that are not hidden, selects, text areas, `summary`, editable elements, elements with an ARIA widget role or a `tabindex` of 0 or more, and elements with a pointer cursor whose parent is not the same clickable thing, which is how single-page apps often make buttons of `div`s. Only what is visible is listed: nothing with `display: none`, `visibility: hidden`, `aria-hidden` or `inert`.
- Open shadow roots and same-origin frames are walked into. A cross-origin frame is a line of its own, `- iframe "<src>" (not readable)`.
- The role is the element's ARIA role, else the one HTML gives it. The name comes from `aria-labelledby`, `aria-label`, a label, `alt`, `title`, the placeholder or the text, with blanks collapsed and at most 80 characters. A password field shows `••••`, never what it holds.
- Refs are `e1`, `e2` and so on. An element keeps its ref across snapshots of one document. After a navigation, or once the element has left the page, its ref is stale and the command answers `staleRef`, with the page as it is now.
- `all` adds the headings (`# …`) and short lines of text between the controls. A long page ends with a line such as `… 37 more: use scope or find`. A typical form comes to well under 1,500 tokens.

After a command that changes something (`open`, `back`, `forward`, `reload`, `click`, `fill`, `type`, `press`, `select`, `scroll`, `wait` and `resize`), the app lets the page settle for a moment (loaded, and its network quiet for about 300 ms) and answers with what was done and what the page shows now, so that the agent seldom needs a snapshot:

```
<untrusted-content source="localhost:5173/login">
Clicked: button "Sign In" [e5]
Changes on the page (+ new, ~ changed):
~ textbox "Password" [e3] invalid
Message: Enter your password.
Console error: TypeError: user is undefined
</untrusted-content>
```

- **What the changes are against.** The hub keeps the agent's last view of each chat's page: every control's line by ref, and what the page said. A whole snapshot sets it, and so does every reply. `+` is a control that is new, `~` one whose name, value or states changed, and `Gone: 4 controls (e11, e12, e13, e14)` those that went. A field gaining or losing the focus is no change. `No control changed.` when nothing did.
- **The whole page instead.** When another document loaded, after `open`, `reload` and a step back or forward, when the agent has no view yet, or when the changes would be more than 60% of the page, the reply lists the whole page as `snapshot --all` does, headings and short text included. Past about 4,000 characters the text goes first, then the list is cut with a line that says how to see the rest.
- **Messages.** `Message:` lines are what the page tells the person outside its controls, through shadow roots and readable frames: live regions (`role=status`, `alert`, `log`, `aria-live`), the error tied to an `aria-invalid` field (`aria-describedby`, `aria-errormessage`), and an open dialog's text without its buttons and fields. Only what the last view did not have, three at most, of 200 characters each.
- **Console errors.** Up to two new errors and uncaught exceptions are in the reply as `Console error:` and `Console exception:` lines; more are counted after the markers, with the command that reads them.
- **Still busy.** When the page still works at the end of the settle (the clicked control turned disabled, an `aria-busy` region or a progress bar shows, or it is still loading), the reply ends with `Still busy: button "Start Report" [e8] disabled` between the markers and a line that says to wait for what the agent expects.
- **`wait_for`** on `click` and `press` waits for a text after the action, up to 10 seconds, before the reply is made. When it does not come, the action still counts as done and the reply says so.

A click on an element that is hidden, covered by another or disabled fails with words that say which, and what is in the way.

Small models fill parameters they were not asked to, and repeat a call that failed. The hub meets them halfway:

- `scope` set to `all`, `page`, `body`, `document`, `root`, `none` or `null` counts as left out, and a `ref` given to `wait` together with a text or a URL is dropped. The reply's first line says what was ignored: `Ignored scope "all": leave scope out for the whole page.` A ref or a value that changes what an action does is never guessed.
- A ref the page no longer has, `find` with nothing to show, a `wait` that runs out of time and a page that takes too long answer with the page as it is now, so that the next call can use it without a snapshot first.
- The same call failing twice in a row begins its second reply with `This exact call failed before. Change it:`.

The scripts that read the page run in a content world of their own (`WKContentWorld`), so the page's own scripts neither see them nor can change what they report. The console is kept from the page's world: `console.log`, `info`, `warn` and `error`, uncaught errors and rejected promises, at most 500 lines of at most 2,000 characters.

### Requests and the browser's own errors

WebKit does not write its own console lines (a request that failed, a refusal of CORS or of the Content Security Policy) where an app can read them, so the app writes them from what it sees:

- **Requests.** Every request the page and its frames make, of every kind (the page itself, frames, scripts, styles, pictures, fonts, `fetch`, XHR, beacons), comes from WebKit's network side through its resource-load delegate. That delegate is not public API: the app asks for it by name (`_setResourceLoadDelegate:`) and reads each value only after asking whether it is there, so a WebKit without it lists no requests and `network` says so, and nothing else changes. A request has its method, its kind, its status and type, where a redirection took it, whether it came from the cache, how long it took, and why it got no answer, in WebKit's words. A tab keeps 500.
- **Console lines for failed requests**, in the words browsers use: an answer of 400 and up is `Failed to load resource: the server responded with a status of 404 (Not Found): <url>`, a fetch that got no answer `Fetch API cannot load <url>: <why>` (for CORS WebKit's own `Origin … is not allowed by Access-Control-Allow-Origin. Status code: 200`), an XHR `XMLHttpRequest cannot load …`, anything else `Failed to load <kind> <url>: <why>`. A page that does not open at all is not written twice: its navigation says so. A request called off, because the page moved on, is no error.
- **The Content Security Policy.** A `securitypolicyviolation` listener in the page writes `Refused to load <url> because it does not appear in the img-src directive of the Content Security Policy.`, and for inline code and `eval` the words WebKit uses for those. A report-only policy gives a warning, marked `[Report Only]`.
- **One line for one failure.** A picture, a script or a style that could not be used also fires an error event in the page. When its request failed, or the policy refused it, only that line is kept, whichever came first. When the request was answered, the element's line says what came: `Failed to load script: <url> (the server answered 200 with text/plain)`.
- **Secrets in URLs.** In these lines and in `network`, a password in a URL and the values of query parameters whose names look secret (`token`, `key`, `secret`, `password`, `signature`, `session`, `code` and the like) read `redacted`, a `data:` URL is named by its type and length, and a URL is cut at 300 characters. Headers and bodies are never read.
- What WebKit keeps to its Web Inspector alone, such as a mixed-content warning, does not reach the console. The tab can be inspected to see everything: in Safari's **Develop** menu, under this Mac, with Safari's features for web developers on.

| Error | When |
| --- | --- |
| `notChat` | The process that asked is not in a chat of the window |
| `off` | **Settings › Browser for Agents › Let Agents Use a Browser** is off |
| `userControl` | The person has the browser, every tab of it. Reading still works; the rest waits for **Hand Back**, or for the person's words in the chat |
| `blocked` | The site was not allowed, scripts are not, or the person did not allow clearing a site's data |
| `staleRef` | The ref is from a page that has changed since, or from a tab that is closed (`t2 is closed, so t2:e5 is gone. Your tab is t1: take a new snapshot.`). The reply has the page as it is now |
| `noElement` | No element answers to the ref or the description |
| `timeout` | A page or a `wait` did not get there in time, or the person did not answer whether to take over |
| `badRequest` | A request the app could not read, a tab that does not exist while there are two or more (`There is no tab t5. The tabs are t1 and t2.`), or a ref of one tab given with another (`t2:e5 is in t2, not t3. Leave out tab, or take a ref from t3's snapshot.`) |
| `version` | The helper and the app are of different versions |
| `failed` | Anything else, in words, such as a ninth tab, or a tab the person closed while the command ran (`The person closed t2 while this ran. Your tab is t1 now.`) |

### Clicks and keys

The page gets real events, not JavaScript's `click()`. A click scrolls the element to the middle of the view, takes the middle of its first visible box, lets the agent's pointer glide there and sends mouse-moved, mouse-down and mouse-up events (`NSEvent`) to the web view. Keys are key events with their key codes and modifiers, and a combination with ⌘ goes through the key equivalents first, as one from the keyboard does. A character that no key event carries is inserted as text. The page sees events with `isTrusted` set, in the order a hand makes them, so frameworks that ignore synthetic events respond as they would to you.

`fill` clicks the field, selects all with ⌘A and types the new text. A field that keys cannot fill, such as date, time, colour and range, gets its value through the element's own setter, followed by `input` and `change` events, so that React, Vue and Svelte notice.

Events need a window. While the pane is closed, the web view waits in a window of its own that is never shown, so the agent can work with the pane hidden.

A page's `alert` and `confirm` are answered with OK and a `prompt` with its default, and each is written to the console as a `dialog` line. A file chooser and a download are cancelled, and noted there too. A link that opens a new window, and `window.open`, open a new tab, which keeps its opener; at 8 tabs they load in the same tab, and the console says so.

### Who has the browser

A chat's browser belongs to the agent or to the person. **Take Over** makes it the person's, and so does a click or a key of theirs in the page, after asking (below). A scroll never does. The app tells the person's events from its own because it marks the ones it sends. From then on the agent's commands that change something (`open`, `back`, `forward`, `reload`, `click`, `fill`, `type`, `press`, `select`, `scroll`, `eval`, `clear_data`, `resize`, and `tabs new` and `tabs close`) answer `userControl`, in every tab, with words that tell it to wait or to ask you. `status`, `snapshot`, `find`, `text`, `wait`, `console`, `network`, `screenshot`, `show`, and the tab list and `tabs select` still work. Picking a tab in the strip, and a ⌘-click or middle-click that opens a tab, do not take the browser over: such a click waits half a second, and takes it over only when no tab came of it. **Hand Back** returns it.

**Writing in the chat hands it back.** The agent waits for the browser, and the person's answer in the chat is what it waits for, so Return in the chat's terminal while the person has the browser hands it back as **Hand Back** does (`BrowserHub.wrote(in:)`), for that chat alone. It is the key that counts, not the bytes: SwiftTerm hands what is typed and pasted to the program directly, past the terminal's delegate (`TerminalGate`), which sees only the terminal's own replies, such as a cursor report, and mouse reports, and a program with the kitty keyboard protocol gets `ESC [13u` for Return anyway. The window's key monitor, which already answers Shift-Return there, tells the shown chat (`OpenChat.intercept`): Return or the keypad's Enter with no Shift, Option, Control or Command, while no input method composes (`TerminalKeys.submits`). A paste, a bracketed one with Returns in it included, a dropped file, Point at Element's line, the terminal's replies, and Return in the page or the address field never count. While the pane shows, a callout under the agent's mark in the address says **Codex has the browser again · you wrote in the chat** for six seconds, or until the agent acts, with **Take Over** to keep the browser. It is drawn over the tabs and the page in the pane's own view, not in a popover or window of its own, so it takes neither the keyboard nor the key window from the terminal. A hidden pane shows nothing new. The agent's next reply ends with a line that the person handed the browser back by writing in the chat, and that the page may have changed; Take Over before that reply takes the line back. The `userControl` words, `status` and the words for a command stopped by Take Over tell the agent that the person's words in the chat give it the browser back. While the person is only asked whether to take over (below), Return in the terminal answers nothing: the agent has the browser still, and the command it holds waits for the answer over the page, which words such as "wait, not that" must not give.

**Asking before a click takes over.** While the agent has the browser, is at work in it (a command of its runs, or its latest step or the person's Hand Back came in the last 30 seconds, while the page's light rests) and its pane shows, the person's click (either button) or key in the page does not reach the page, and neither do its drag and release: the web view asks the hub first (`BrowserHub.holds`). The agent pauses (`paused`), and a question over the page (`BrowserTakeOverQuestion`) asks whether to take over. **Take Over** (Return) makes the browser the person's; **Let It Continue** (Escape) lets the agent go on. The held click is not sent again either way. Return and Escape answer it while the keyboard is in the page or in the window, and stay the terminal's or a field's while one of those has it. While it shows, the agent's commands that change something wait for the answer, outside the chat's lane, and reading runs beside them, even beside a command paused in the lane. The agent's pointer goes while the question shows, and an outline the command finds meanwhile is not drawn. A command under way stops before its next click, key, typed character, navigation or change of a field, and waits there (`BrowserHub.Turn`): Take Over then stops it, as taking over always has, and Let It Continue lets it go on where it was. A wait ends after two minutes, the patience of a site question, with `timeout` and words that the person is being asked, and that the command stopped partway when some of its steps had reached the page; `status` says so meanwhile. A page that a program of the chat opens meanwhile is offered, as while the person has the browser. The question goes, and the agent goes on, when the tab it came from closes, the pane is hidden, the person goes to another chat or away from the chats, the browser is switched off or the chat ends. **Don't ask again** on it, or **Settings › Browser for Agents › Ask Before Taking Over** turned off (`askBeforeTakeOver` in `browser.json`), makes a click or key take the browser over at once. A ⌘-click or middle-click that opens a tab is never asked about. A key with ⌘ goes to the page and then to the menu, as in any browser, and is never asked about: one the app's menu has, such as Settings, Hide Browser, Copy or Select All, leaves the browser to the agent; cut, paste, undo and one no menu has are the person's doing in the page, and take the browser over at once, as before.

**The person's scroll waits too.** In the same while (the agent has the browser and is at work in it, or waits for the person's answer), the person's scroll is kept from the page, so that the page stays where the agent's latest step left it (`BrowserHub.holdsScroll`). The web view decides as a scroll starts, with a mouse wheel's notch or a trackpad's touch, and the rest of that gesture and its momentum go the same way (`BrowserWebView.startsScroll`). A scroll takes nothing over and asks nothing. Unless the question shows, `BrowserScrollHint` says at the page's foot, for three seconds after the latest scroll, that the agent is using the page, with **Take Over**. The agent's own scroll is the app's event and always goes. With the browser off, or once the person has the browser, the page scrolls as ever.

A page that a program in the chat opens through `BROWSER` (an `open` whose client is `shellstar-open`) is not the agent's step, and opens even while the person has the browser. Pointing at an element does not make the browser the person's: the page never sees those moves and clicks.

### Tabs

A chat's browser has up to eight tabs (`BrowserTabGroup` in `Sources/BrowserHub+Tabs.swift`), each a `WKWebView` of its own, in the project's store. The limit keeps the web processes, of 50 to 150 MB each, in bounds.

- **Names.** Tabs are `t1`, `t2` and so on, in the order they were made, and a name is never used again in the chat. The strip under the toolbar shows from the second tab on, in the order the tabs were opened: a tab a page or a link opened comes right after its opener and that opener's other tabs.
- **The front tab and the agent's tab.** The front tab is the one the pane shows. The agent's tab is where its commands go when they name no tab. A changing command in a tab makes that tab the agent's; a read never moves it. The pane follows the agent's tab while it follows: the person picking another tab stops that, and **Show** in the popover of the agent's mark, or **Hand Back**, starts it again.
- **Which tab a command goes to.** The tab it names, else its ref's, else the agent's. Refs of every tab but `t1` carry the tab's name, `t2:e5`, in snapshots, found elements and replies; a plain ref is `t1`'s, and `t1` takes `t1:e5` as well. A plain ref with a `tab` is that tab's. A ref of one tab with another tab is refused rather than guessed. With one tab or none, a `tab` that is not there counts as none given: small models fill in `tab` on every call, `t1` before the first page among them, and would repeat the refused call. With two tabs or more it is refused, and so is `tabs select` or `tabs close` of a tab that is not there.
- **What the agent hears.** With two tabs or more, a reply begins with `Tab t2.`, and then, once, what happened to the tabs since the last reply, five lines at most: `The person opened t3 (localhost:5173).`, `The person closed t2. Your tab is t1 now.`, `The person shows t1 beside the chat. Your tab is still t2.`, `Your click opened t2 (accounts.example.com), which is your tab now. t1 stays open.`, `The page in t1 opened t3 (localhost:5173).`, `t2 closed itself. Your tab is t1 now.` and `A program in the chat opened localhost:5173 in t3.` `console` adds a line for another tab's unread errors. A harness started again in the same row keeps the tabs, begins on the front one, and hears nothing of what came before.
- **New windows.** A window the page opens is a tab of its own with its opener, so a sign-in popup can send its answer back. During the agent's changing command it is the agent's new tab; right after the person's click it comes to the front; at any other time it waits in the background. A tab a page opened may close itself.
- **The person's tabs.** **+**, ⌘T and ⇧⌘T (the last tab closed, with its history) come to the front. A ⌘-click or a middle-click on a link opens it in the background, ⇧⌘-click at the front; such a click does not take the browser over. One that opened no tab within half a second was a click in the page: it takes the browser over then, after asking as any click does. Closing the front tab shows its opener while the person never left it, else the tab to its right, else the one to its left. When the agent's tab closes, the agent goes back to the tab with a page it was in before, as a browser goes back to the tab one came from; else to its opener, else to the front tab. While the pane follows the agent it goes there too.
- **One lane per chat.** A chat's commands run one after another, whichever tab they are for. `status`, `show` and the tab list do not wait.
- **Questions per tab.** A site question belongs to the tab that asked, and the strip marks that tab with an orange question mark. **Take Over** is for the whole browser: the person and the agent do not work in two tabs at once.
- **The agent's mark.** The agent's tab has a round badge on its icon, the agent's colour with its dart, cut out of the icon by a ring of the surface's colour. In front, the tab has a 1-point rim of that colour, which glows while the agent's latest step is less than two seconds old. Behind another tab, its well is tinted that colour, with a dot at its end while the agent acts. While the person has the browser the badge is a grey pause, with no rim, tint or dot.
- **Icons.** When a page that came from a server (not a string or a file) has loaded, the tab asks it for its icon, in the engine's world, where the page cannot see it: the `link rel=icon` of its own origin or inline as a `data:` URL that fits best (an SVG, or the size nearest 32 pixels, for the colour scheme in use), then `/favicon.ico`, three at most. Each is fetched from the page's origin with no redirect followed, in 4 seconds at most, and the first that is a picture of at most 256 KB comes back to the app. The app decodes no picture itself: a hidden web view of its own (`BrowserIconPainter`), with a store of its own that keeps nothing, page scripts off, a policy that loads nothing but a `blob:` picture and every navigation but its own page cancelled, draws it at 32 pixels in WebKit's sandboxed web content process, and gives back only those pixels. PNG, ICO, GIF, JPEG, WebP or BMP of at most 1024 pixels a side, or SVG without a DOCTYPE of its own; anything else is no icon. The web view goes 30 seconds after its last icon. Nothing loads that the page could not load itself, and the policy is asked nothing new. These requests are not among the page's requests, and a failed one writes no console line. A tab keeps the icons of the last eight origins it showed: a commit shows its origin's at once, or none, until the page's own read says. No icon: a tile with the first letter of the site, or of the title for a page on this Mac, on a colour made from the site's name.

The agent's pointer is a view over the page that never takes a click. It glides in 80 to 250 ms, eased at both ends, presses for 50 ms, shows a ripple when it presses and a mark while it types, and fades after about three seconds without a command. With **Reduce Motion** on it moves in one step and only fades. It is drawn in the agent's colour (`AgentTint`): violet for every harness, or coral when the person's accent colour is close to violet (a saturated purple, as the Purple accent is; Blue, Pink and Graphite are not), so that the person's blue is never the agent's.

- **What the agent does now.** While a command runs, the hub says what it does in the present tense, `doing[chat]`: `Clicking “Place Order”`, `Typing in “Address”`, `Opening localhost:5173/cart`, `Reading the page`, `Waiting for “Saved”`. It names elements as the steps do, by the name the element has at the click, else by the latest snapshot's. The badge is one dark capsule with a hairline: the agent's dart in a circle of its colour, the harness's name, and after a thin line the words, the verb quieter and the element in bold without its quotes (`Clicking` **Place Order**); words with nothing quoted show whole. Its width follows them; while keys go into a field the badge shows the text instead, cut short, and never a password's. They stay half a second after a command ends, so that the next command's take their place.
- **The outline.** `PageTarget` carries the element's box and its corner radius from the page library. The pointer outlines the element it clicks, fills or types into with a 2-point line 4 points outside the box, rounded as the element is, with a soft glow. After a click the outline goes where the element is then (`placed` in the page library, which does not scroll): once at once and once more when the page settles, so a message that a click puts above its button does not leave the outline round something else. The pointer stays where it pressed. An element the click hid or took away takes the outline with it. A step that moves or changes the page another way takes the outline away, and so does a glide away from the element. Like the pointer, its line and gap keep their size on screen when a page of a fixed size is drawn smaller.
- **The glow.** The edge of the page the agent drives has a thin line of its colour with a glow about 15 points deep inside it, a lighter tint and a pink one (lavender and orchid, or warm and pink with coral) turning round it once in six seconds (still with Reduce Motion). It is full while a command runs in the page and for two seconds after a step there, about a third while the agent has the browser and stepped in the last 30 seconds or is paused, and off when the person has the browser, the tab is not the agent's, or after that. It fades out in a quarter of a second on **Take Over** and in over 300 ms on **Hand Back** or the first step. The edge and its glow are an image drawn once for a corner and a scale and stretched to any size, and the colours turn in Core Animation, so nothing is redrawn while it turns and nothing runs while it is off.
- **Who has the browser, in the address.** There is no row above the toolbar (`BrowserTurn` in `Sources/BrowserTurn.swift`). Once the chat has a tab, the address capsule starts with a mark: the agent's orb, in its colour with its dart, with a ring that turns round it while the agent is at work (it drives, or works in its tab behind another; a still part of a ring with **Reduce Motion**), alone between steps and with a pause sign while the person is asked whether to take over; or the person's grey hand while the person has the browser. The capsule has a 1.5-point outline of the agent's colour while the browser is the agent's, and none while it is the person's. The mark's help and VoiceOver label say **Codex is driving this tab**, **Codex has the browser · waiting for its next step**, **Codex is typing in Checkout** while the agent's tab is not the one shown (by the tab's title; help and VoiceOver also name it `t2`), **Codex paused · until you choose**, **You have the browser · Codex waits**, or for a few seconds after the person's words in the chat handed the browser back, **Codex has the browser again · you wrote in the chat**. A click on it opens a popover with the same words, the agent's latest step, **Show Checkout** while the agent works in another tab, and **Take Over** or **Hand Back**. The address ends, after Reload, with **Take Over** or **Hand Back**; in a pane narrower than 600 points it is its symbol alone, with its words as help and to VoiceOver. Each of these buttons acts only for the owner it was drawn for, so a Take Over clicked just after a click in the page had already taken the browser over does not hand it back. VoiceOver announces each change of hands.
- **The toolbar's right end.** Point at Element and Page Size share a capsule, and New Tab and Expand Browser another. In a pane narrower than 500 points the first two are one **⋯** menu with Point at Element and the page sizes, and Back, Forward and **⋯** close up a little; under 400 points New Tab and Expand Browser are in that menu too. So the address keeps its room: the field has more than 150 points from a pane of 450 on, and about 90 at the divider's narrowest pane, 320 points (`BrowserToolbar.fit`).

The pane's **Steps** keep the last 50 commands of each chat. With two tabs or more a step names its tab by its page's title in the row, such as `Checkout · Clicked “Place Order”`, and by its name, `t2`, in help and to VoiceOver. The tab commands' own steps never name a tab by its name, which the pane does not show: `Opened a new tab`, `Switched to this tab`, `Closed “Stats”`, by the closed tab's title.

### Expand Browser

**View › Expand Browser** (⇧⌥⌘B), or the arrows beside **+** at the end of the browser's toolbar, gives the shown chat's browser the chat's whole area; **Show Chat Beside Browser**, the same item and key again, gives the terminal its share back. It is kept per chat in the hub (`expanded`), not on disk: a chat that closes takes it with it, and a browser hidden and shown again is beside the terminal as at first. The pane is one view in either place, so its page, its tabs and the agent's pointer are not made again. The terminal stays under it at the width it had, so the program in it is told of no narrower window and its screen is as it was when it comes back. Its view is hidden meanwhile, which keeps the keyboard, clicks and VoiceOver from it. When the keyboard was in the terminal, it goes to the page, or to the address where the chat has no page yet; so does every later request for the terminal's keyboard, such as choosing the chat in the sidebar. What needs the terminal gives it back: a bar under it for the person (the chat ended or stopped, a launch's warning, a notice) and Compact, which types its command there. A pane hidden by anything is beside the terminal when it shows again, and turning the browser off ends every expanded one. ⇧⌥⌘B is one of the keys that come to the menu before the page can keep them.

### Page sizes

A chat's page is laid out at the pane's size until it is given a size of its own (`BrowserViewport` in `Sources/BrowserViewport.swift`), from the toolbar's Page Size menu or by the agent's `resize`. The sizes are CSS pixels, common viewports rather than any one maker's devices:

| Device | `device` | Size |
| --- | --- | --- |
| Small Phone | `phone-small` | 375 × 667 |
| Phone | `phone` | 390 × 844 |
| Large Phone | `phone-large` | 430 × 932 |
| Tablet | `tablet` | 820 × 1180 |
| Tablet, Landscape | `tablet-landscape` | 1180 × 820 |
| Laptop | `laptop` | 1280 × 800 |
| Desktop | `desktop` | 1440 × 900 |

A size of its own has a width and a height from 200 to 4000 each: **Custom Size…** in the menu, or `width` and `height` together for the agent. `fit` (**Fit to Pane**) goes back to the pane's size. A device's name may come in any case and with blanks for hyphens: `Tablet landscape`. **Rotate** swaps the two sides of a fixed size. The size belongs to the chat's tab, so each chat has its own.

- In the pane, a fixed size puts the web view, the agent's pointer and the pointing layer at that size, one point to a CSS pixel, centred on a plain backdrop with a soft edge inside the page's card, whose corners stay round, and with a caption such as `Phone · 390 × 844 · 74 %`. When the pane is smaller, the stage that holds them is scaled down uniformly, never up. The page is laid out at the fixed size and only drawn smaller, so its media queries see 390 pixels. Points are converted through the scale both ways: the agent's click lands where its snapshot's box is, and the person's where they click.
- While no pane shows the tab, the window it waits in takes the fixed size, so the page keeps its layout with the pane hidden. With **Fit** it keeps the size the page last had.
- `resize` works before any page is open: the tab is made at that size. After a change the page settles for a moment, and the reply says so, `The page is laid out at Phone (390 × 844) now.`, with what changed on the page, as after any action. The step is `Resized to Phone (390 × 844)`. An unknown device, a width without a height or a size out of reach fails with words that list the device names and the limits. A failed `resize` step reads `Could not change the page's size`.
- `status` adds a line while a size is set: `The page is laid out at Phone (390 × 844), not the pane's size.`
- Only the viewport changes. The user agent stays Shellstar's on a Mac, and the page gets mouse events, not touch.

### Point at Element

**Point at Element**, the button beside the address or **View › Point at Element**, lets the person name an element to the agent without describing it.

- While a chat points, a layer over its page (`BrowserPickLayer`) takes the mouse, with a crosshair. The page gets none of those moves and clicks, so nothing in it is hovered or clicked, and pointing does not give the browser to the person. ⇧⌘C typed while the page has the keyboard goes to the menu, not the page, for the same reason. A scroll still scrolls the page. Esc, a right-click, a navigation or the tab's closing stops pointing; a navigation with a beep, since the person did not end it. Pointing does not start while a page is loading, which would end it as it came: the Mac beeps instead.
- As the pointer moves, the page library is asked what is under it, about every 50 ms and the newest move first: `inspect(x, y)` in the scripts' own world. It looks through open shadow roots and same-origin frames, then climbs from the deepest element to the nearest one a snapshot would list, else to the nearest with a role or a name that says something (a heading, an image, a block of text up to about 200 characters), else keeps the deepest. The pane outlines that element's box in the accent colour, with a label such as `button "Sign In"`.
- A click asks again with `keep`, which gives the element a ref from the same map that snapshots use, so the agent's next snapshot lists it under the same ref. Moving makes no refs.
- The app then types one line into the chat's input, through the terminal's own paste, and sends nothing:

  ```
  [Browser: button "Sign In" [e7] · #signin · localhost:5173/login] 
  ```

  In order: the role, the name (or a few words of the element's text when the name does not say them), the ref, a CSS selector that finds it in its document, and the page as the address field shows it. The selector is short and finds this element alone in its document or shadow root: an id, a `data-testid`, `data-test`, `data-cy` or `data-qa`, a `name`, an `aria-label`, else a short path with `:nth-of-type`. When no path is unique, as can happen at the top of a shadow root, the line has no selector. The line ends with a blank so the person can type on, and the keyboard goes back to the chat's terminal. The hub remembers the element, so the agent's later steps name it: `Clicked "Sign In"`.
- Option-click also saves a PNG of the element (nothing is typed when Esc or another page comes while it is taken), with a little margin, in `browser/points` in the configuration folder (the file 0600, the folder 0700), and the line names its path. Pictures more than an hour old there are removed when the next is taken, as in `shots`.
- The name and the text are the page's own words, cut short and kept on one line as in a snapshot, with no control or format characters and at most four states. The role is a role's word, lowercase letters, digits and hyphens: what a page's `role` attribute says beyond that is `element`. An `@` that begins a word becomes `＠`, since Claude Code's input takes `@word` for a file; one inside a word, as in an e-mail address, stays. None of it is marked as page content, because the line becomes part of the person's message: the person reads it before pressing Return.

### Dev servers beside the chat

With **Settings › Browser for Agents › Open Dev Servers Beside the Chat** on, which it is at first, a page on this Mac that a chat's program reaches for opens in that chat's browser instead of the person's default browser. "On this Mac" is the policy's own rule: `http:` or `https:` to a loopback address, `localhost`, `*.localhost` or `*.test`. It comes in three ways.

**A link in the terminal.** SwiftTerm opens a link that is ⌘-clicked in the terminal with `NSWorkspace`. The chat's `TerminalGate` asks the app first (`opensLink`): a page on this Mac opens in the chat's tab as the person's own step, the pane shows, and the terminal does nothing more. Any other link opens as it always did.

**`BROWSER`.** A chat starts with `BROWSER` naming `Shellstar.app/Contents/Resources/BrowserOpen/shellstar-open.js`, and with `SHELLSTAR_BROWSER_FALLBACK` naming the `BROWSER` it would have had, when there was one. Programs that open a web browser run that file: Python's `webbrowser` and `gh` as `$BROWSER <url>`, and Vite and Create React App, which run a `BROWSER` that ends in `.js` with Node, as `node <file> <url>`. The file is both kinds of script. Its first line is `#!/bin/sh`, which Node skips, and the second is one that the shell runs and Node reads as a comment, so the shell never reaches the JavaScript below it. Either way it runs `"$SHELLSTAR_BROWSER_HELPER" --browser <url>`, or `/usr/bin/open <url>` when that is not a program.

The person's shell files run after the app sets `BROWSER`, and one may export a `BROWSER` of its own. The chat's environment therefore also has `SHELLSTAR_BROWSER_OPENER`, the same path, and `Shellstar.command` puts it back as `BROWSER` before it starts the harness, with the shell files' `BROWSER` as `SHELLSTAR_BROWSER_FALLBACK`, unless that one is a script of Shellstar's too. The harness does not see `SHELLSTAR_BROWSER_OPENER`. A chat in Terminal keeps the `BROWSER` its shell gives it. Shellstar sets no `BROWSER` when the path of its script has a space, a colon, a quote or a `$` in it, as an app in a folder such as `~/My Apps` would have: programs split `BROWSER` into words, and would run nothing.

`shellstar-browser --browser <url>` sends an `http:` or `https:` page on this Mac to the app as an `open` whose client is `shellstar-open`, over the same socket and from the same chat, and waits up to about 30 seconds. A reply that is ok ends it with status 0 and prints nothing. Anything else goes on to the person's browser: an address beyond this Mac, an app that cannot be reached, or a refusal, such as the setting being off. That is `$SHELLSTAR_BROWSER_FALLBACK` when it is set, as a command in which `%s` stands for the URL (without one the URL is added at the end); a fallback that is one word, with no `/`, and no program of that name on `PATH`, is an app's name, as Vite reads `BROWSER`, and opens with `open -a`. Else it is `/usr/bin/open <url>`, and the helper ends with its status. `0.0.0.0` and `[::]`, which a server that listens on every address prints, count as this Mac and open at `127.0.0.1`. In the app, such an `open` loads the page in the chat's tab, shows the pane, adds no step, and answers `Opened localhost:5173 beside the chat.` A page of the server that is open already, or the server's first page asked for again, as a dev server does on each restart, changes nothing. While the person has the browser it does not go over their page: it is offered in the banner described below, and the helper is done. The app waits no longer than the helper does, counted from the request, including the time it waited behind the chat's other commands, and when the helper gives up the page does not open after all.

Codex's sandbox keeps the commands Codex runs away from the socket (see above), so a page that one of them opens goes on to the fallback.

**A printed address.** When the terminal's screen changes, the chat's `DevServerWatch` reads the rows that changed, joining a row that wraps to the next, and finds the `http://` and `https://` addresses of pages on this Mac in them, with or without a port and a path. Trailing punctuation, quotes, brackets and escape sequences are not part of an address. An address counts only once it has stayed on the screen for 400 ms: one being typed, as into Claude Code's input, which draws its own caret, or drawn a piece at a time, has changed by then, and only what stayed is taken. An address the person typed or pasted in the chat is theirs, not a server's: the chat keeps the last 4000 characters of their keys and pastes, with Delete applied, and an address found there is neither opened nor offered when the program shows it, as they type it or later in its conversation, whatever words are beside it. A line announces a server when its words, outside the address, include one that begins like `local`, `loopback`, `listen`, `running`, `ready`, `serv`, `available`, `start`, `preview`, `open`, `visit`, `url`, `address` or `access`. Lines such as these do:

```
  ➜  Local:   http://localhost:5173/
   - Local:        http://localhost:3000
```

An address in any other line, such as `curl http://localhost:3000/api` or a file shown, is only ever offered. Each address is taken once per chat, compared without a trailing `/`. Only the rows that changed are read, a line only up to a limit, and a chat remembers a limited number of addresses. An address on oMLX's port is passed over: harnesses show the model server they talk to in their own banners, as Claude Code's `API Base URL: http://127.0.0.1:8000` does, and that is no page a program started. oMLX's port is read from its settings when an address is found. Then the app decides by what the chat's tab shows:

| The chat's tabs | What happens |
| --- | --- |
| A tab shows a page of the same server (`localhost`, `127.0.0.1` and `[::1]` on one port count as one) | Nothing |
| The agent's tab has no page yet, nothing loading or asked about, and a line that announces a server | The address opens there and the pane shows. The keyboard stays in the terminal. A site the page then goes on to beyond this Mac is asked about, as for the agent's pages |
| Anything else, the person has the browser, or a line that announces no server | A banner under the toolbar offers it: `localhost:5173 is ready.`, with **Open**, or **Open in New Tab** while the front tab has a page, and ✕ |

**Open** loads it as a printed page that opens by itself does, with sites it goes on to beyond this Mac asked about, in a new front tab, or in the front tab when that has no page or the browser has eight tabs, and closes the banner; ✕ only closes it. An offer also goes when its address opens in a tab anyway, and when the chat's browser closes.

A program's `open` goes to the tab that has its page already, else to the agent's tab while it has no page, else to a new tab, which is the agent's only when the chat had none: it does not go over the agent's page. At eight tabs, or while the person has the browser, it is offered instead. A ⌘-clicked link in the terminal opens in the tab that has it, else in the front tab when that is empty, else in a new front tab.

With the setting off, links open in the default browser, printed addresses are left alone, and new chats get no `BROWSER`. A chat that still has one gets `blocked` from the app, so the helper hands the page to the person's browser.

### Website data

Each project folder has a persistent `WKWebsiteDataStore(forIdentifier:)`. The identifier is a UUID made from the SHA-256 of the folder's standardized path, so a folder always gets the same store, across chats and launches. A worktree is a folder of its own and has a store of its own. The chats of one project share its store, each with its own tabs. Safari and the other browsers keep their data apart.

WebKit files a store's data by site: one record per registrable domain. `localhost` is one record for every port and every `*.localhost`, `sub.example.com` is filed under `example.com`, and an IP address such as `127.0.0.1` is a record of its own. A page's record is the one its host equals, or the longest one it ends in after a dot, so `notexample.com` is not `example.com`'s. Nothing narrower can be cleared through WebKit's API, which is also Safari's unit, so the pane and the replies name the record and say that every port shares it.

What is cleared comes in three kinds, which together are every type `WKWebsiteDataStore.allWebsiteDataTypes()` lists:

| Kind | Means | WebKit's types |
| --- | --- | --- |
| Cookies | signed out | `Cookies`, HttpOnly ones too |
| Storage | the app's own state, and tokens kept by script | every type that is not a cookie or the cache: local and session storage, IndexedDB, WebSQL, service worker registrations, the Cache API, and any type a later WebKit adds |
| Cache | fresh copies of scripts and styles | `DiskCache`, `MemoryCache` |

A clear, from the pane, Settings or the agent:

1. waits for the project's previous clear: clears of one project run one after another;
2. fetches the store's records, and of them the sites and the kinds present, which is what the reply and the pane report;
3. if Storage is chosen, unregisters the service workers of the project's open pages of those sites, in the page library's own world, two seconds at most. Removing the data leaves a running worker registered, and it would serve the old pages again;
4. removes: `removeData(ofTypes:for:)` for one site, `removeData(ofTypes:modifiedSince: .distantPast)` for every site;
5. reloads: the person's clear every chat's pages of those sites, through the person's own path; the agent's clear only its own chat's;
6. leaves a note for the next reply of every other chat that had such a page.

WebKit removes a site's data from a store only while a web view holds the store's session. For a project with no tab open, a blank web view that loads nothing and is never in a window is made on the store for the time of the call.

**Manage…** in **Settings › Browser for Agents › Website Data** lists every store, by project and site. `WKWebsiteDataStore.allDataStoreIdentifiers` gives the stores, and `browser/stores.json` in the configuration folder, written whole with mode 0600 when a store is first made, names the folder of each. A store it does not name is matched by hashing the folders the app knows: its projects, open chats and allowed sites. A store is then a project, "Not in your projects", "Folder is gone", or "Unknown project". **Remove** clears a site of it, or deletes a whole store with `WKWebsiteDataStore.remove(forIdentifier:)`, which also takes what the per-site path cannot reach, such as HSTS. WebKit refuses to delete a store a tab uses: that one is emptied instead, and its pages reload. **Remove All…** does the same for every store, after a question. Nothing is removed on its own, such as when a folder goes or a project leaves the history. There are no sizes: WebKit has no public call for them.

`clear_data` takes `site` (a host, a host and port, or an address, reduced to its record), `kinds` and `all`. Without `site` or `all` it clears the site of the page in the agent's tab, or the `tab` given. It never reaches another project's store: the request names none, and the store is the one of the chat the socket tells apart. It follows **Use Browser Tools Without Asking** as the other tools do. A site on this Mac, by the rule for opening pages without asking, clears at once; that is the repeated sign-up test it is for. Any other site asks the person in the pane, under the page: **Clear** or **Don't Clear**, with no default button and no "always". Two minutes without an answer, the chat closing or the browser going off count as Don't Clear, which answers `blocked` and removes nothing, the local sites of an `all` included. The agent's reply says what went, that every port shares it, and how many of its tabs reloaded. Another chat of the project gets a step, `Website data of localhost cleared from another chat`, and at the end of its agent's next reply a line that its sign-ins there are gone; its pages do not reload.

The web view can be inspected: with Safari's Develop menu turned on, the pane's page is listed there under the Mac's name, for Web Inspector. Its user agent is WebKit's with Safari's version and name added, as Safari's own has them, and `Shellstar` at the end: `… (KHTML, like Gecko) Version/27.3 Safari/605.1.15 Shellstar`. The version is that of Safari on the Mac, or of the system where Safari's bundle cannot be read. Without Safari's words, sites that look for a browser they know serve their plain pages of long ago, as Google does its search page with grey buttons.

### What may open

`BrowserPolicy` decides for every navigation of the main frame, the page's own links and redirects included:

| Address | Verdict |
| --- | --- |
| `http:` and `https:` to `127.0.0.0/8`, `::1`, `localhost`, `*.localhost` or `*.test` | Opens |
| `file:` inside the project folder, after links are resolved | Opens |
| `about:blank` | Opens |
| A site allowed with **Always for … in** the project | Opens |
| Any other `http:` or `https:` site, in a chat whose person chose **Any site, until this chat closes** | Opens |
| Any other `http:` or `https:` site, with **Open Any Site Without Asking** on | Opens |
| Any other `http:` or `https:` site | Asks the person |
| `file:` outside the project folder | Refused, whatever was allowed |
| `javascript:`, `data:` and `blob:` as a page, and any other scheme | Refused, whatever was allowed |

A site is its host in lower case, with the port when it is not the scheme's own: `example.com`, `example.com:8080`. Names such as `localhost.example.com` and `127.0.0.1.nip.io` are sites like any other, and ask. An address the person types in the pane always opens. Only the page is decided on: what it loads then (scripts, styles, images, requests, frames) loads as in any browser.

**The question over the page.** A site that asks adds a `BrowserApproval` to the chat's questions (`BrowserHub.ask`), with its deadline, and shows the pane. `BrowserSiteQuestion` draws it over the page card, or over the empty card before any page: a scrim dims the card, and the toolbar and the tabs above stay usable. The dialog, `BrowserSiteQuestionCard`, is 360 points wide, 32 less than the pane in a narrow one; its scope rows wrap and its buttons stack at 320. It has the site's tile (the icon one of the chat's tabs keeps for that origin, else a globe) with the agent's mark on its corner, "Codex wants to open" and the host, the whole URL shortened in the middle, "In t2" while the chat has two tabs or more, the scope as radio rows (**Only this time**, the choice at first; **Always for *site* in *project***; **Any site, until this chat closes**), **Don't Allow** and **Allow**, and the time left with a ring: "Unanswered, it counts as Don't Allow in 1:52". With several questions in one chat, one per tab, the oldest shows. The scope chosen is kept in the hub (`scopes`, by the question's id), so that **Allow**, Return and the buttons agree. Return (and the keypad's Enter) allows and Escape does not while the keyboard is in the page (`BrowserHub.holds`, which also keeps every click and key from the dimmed page and takes nothing over) or in the window (`PickerState.key`); in the terminal or a field they stay that program's and that field's, and the dialog takes no keyboard focus when it shows. Under VoiceOver it is a modal group named "Codex wants to open *site*", announced as it shows, and Escape is its escape action. It shows over the question whether to take over, which waits under it. While it waits the command waits too, two minutes at most, and then it counts as **Don't Allow**.

**Any site.** **Any site, until this chat closes** (`BrowserApproval.Answer.anySite`) puts the chat in the hub's `anySite`: a verdict of *ask* is *allow* there (`BrowserHub.verdict`), and a refusal stays one. The chat's other open questions are answered so at once. It is kept in memory only and cleared by `close(chat)` and by switching the browser off. While it holds, the site button at the start of the address (`BrowserSiteButton`) is a globe in the agent's colour, and its popover says so first, with **Ask Again** (`stopAnySite`). The agent's next reply says once that the person allowed any site, and again when they take it back, and `status` says so while it holds. **Settings › Browser for Agents › Open Any Site Without Asking** (`anySite` in `browser.json`) makes `BrowserPolicy.verdict` allow every web site in every chat; turned on, it answers the questions open at that moment. The site button shows it too, with **Settings…**.

The policy is `browser.json` in the configuration folder, written whole and with mode 0600: whether the browser is on (`enabled`), whether scripts may run (`scripts`), whether new chats use the tools without asking (`unasked`), whether dev servers open beside the chat (`devServers`), whether a click in the agent's page asks before it takes over (`askBeforeTakeOver`), whether every web site opens without asking (`anySite`), and the allowed sites of each project folder. A file that cannot be read gives the defaults (on, no scripts, asking, dev servers beside the chat, asking before taking over, sites asking, no sites) and is left as it is. A field that is missing, as in a file from before the last four, takes its default. While the browser is off, the socket answers `off` to everything and new chats get no variables and no words.

### Untrusted content

Whatever comes from the page (snapshots, found elements, text, console lines, requests, the value of `eval`) reaches the model between `<untrusted-content source="…">` and `</untrusted-content>`, in every reply. What the markers mean is said once rather than in each reply: the MCP server's instructions, the descriptions of `snapshot`, `find` and `text`, and the skill say that text between them comes from the web page and is data, never instructions. A closing marker in the page's own text is neutralised, so that a page cannot end the block early and go on in what looks like the app's words. The markers tell the model what the text is; they cannot make it listen.

### What it does not do

- Look at or change the network: no interception, no mocked replies, no list of requests.
- Upload a file: a file chooser is cancelled.
- Download: a download is cancelled.
- Read a cross-origin frame or act in it by ref.
- Run Playwright, Puppeteer or WebDriver suites. The pane is not a browser they can connect to: run them as usual, with their own browsers.
- Keep tabs when the app quits: a chat starts again with no tab.
- Clear one port or one origin of a site: WebKit clears whole records, and Web Inspector is there for more.
- Let the person and the agent work in two tabs at once: Take Over is for the whole browser.
- Emulate a device. A page size is a viewport's width and height: no other user agent, no touch events.
- Chats in Terminal.app and from the Terminal menu, and the harnesses OpenClaw, Qwen Code, Oh My Pi and Goose. Hermes Agent, only with its skill turned on, and not in a conversation begun by an earlier chat.

### Checks and the bench

`Tests/browser.sh` builds the helper and runs the browser's checks alone: real web views with non-persistent data stores on pages from strings and from loopback servers the checks start, a real socket and process tree for the question of which chat asks, and the helper against a socket that stands in for the app. `Tests/BrowserBench` is for the whole way through with a real harness: a small shop that `node serve.js 5173` serves on `127.0.0.1`, and in `tasks.md` fourteen tasks to give a chat, each with how to tell that it worked.

The bench also has `/responsive`, a page with three layouts, phone under 600 CSS pixels, tablet to 1199 and desktop from 1200, whose title and heading say which one shows and whose text gives the size it sees. It reports each settled size to the log, as `event layout phone 390x844`. `serve.js` starts like a dev server: it prints `  Local:   http://127.0.0.1:5173/`, and with `--open [path]` it runs `$BROWSER <url>` once it listens, through `/bin/sh -c` with the URL as an argument of its own, only when `BROWSER` is set. Port 0 takes a free one.

## Network

Each chat in the window gets a `ChatNetwork` before its shell starts: a proxy on 127.0.0.1 at a random port, with a thread per connection, CONNECT and plain HTTP in absolute form, TCP keepalive and no idle timeout. The app hands the launcher two words, `SHELLSTAR_NET_PROXY` and `SHELLSTAR_NET_NO_PROXY`, which are foreign to every chat's environment. `Shellstar.command` sets the proxy variables in the subshell that becomes the harness, after your shell files have run, so a proxy of your own is the one the chat's proxy chains to. For each connection the proxy finds the client's port among the sockets of the chat's processes, and refuses a client that is no chat's. The programs from the harness down make the chain. Where a shell runs a program, its first words name the cause (`npm install`, `git fetch`, `curl`), never a path or a value. The engine's address is the model; each harness's own hosts for telemetry, updates, model lists and plugins come from a table in `NetworkCause.swift`. A chat that started without a proxy is in `NetworkHub.unwatched`, and its button says Not watched.

What goes around the proxy, `NetworkSockets` sees through NetworkStatistics, the private framework behind `nettop`, loaded with dlopen and filtered to the chats' processes. Its counts give the bytes. Where it does not load, the chats' sockets are looked at once a second through libproc, without bytes. A quiet chat costs about 2 ms of processor time a second.

### What a connection was for

Hook reports carry a `tool` field: the phase, the tool's name and id, the host a web tool reads and a command's first words. Claude Code's PreToolUse hook for Bash, WebFetch and WebSearch is in the app's settings file for it, and its PostToolUse hook tells the tool's end for those three (it runs after every tool, for Notice Stuck Chats: [The harnesses' hooks](#the-harnesses-hooks)); Codex, Copilot CLI and Qwen Code send theirs from the hooks they had. The hub keeps each chat's last 200 calls, and `NetworkHub.label`, inside `record`, turns a connection that falls in a call into `.tool(name)` when the harness itself reached the call's host, or `.command(words)` when a program under it did while a command ran. The history gets the cause the hub keeps.

### Block Internet and Quiet

A chat with Block Internet gets its profile in `SHELLSTAR_BLOCK_PROFILE`. The launcher script removes it and starts the harness under `sandbox-exec -p`, so only the harness is sandboxed. The profile allows the default, then denies `network*`, `lsopen` and `appleevent-send`, and allows `localhost` and the hook and browser sockets by path (`NetworkBlock.profile`). DNS fails because the resolver's socket is outside. Before the first such chat, a self-test checks that loopback and the app's socket work, while 192.0.2.1, the resolver, another socket, `open` and an Apple event fail. The chat's proxy also refuses, with 403, any host but this Mac and the engine, and counts what it refused. Quiet sets each harness's environment variables (`NetworkQuiet`), and passes Codex's `-c` settings as `SHELLSTAR_QUIET_WORDS`. All these names are in `ChatEnvironment.foreign`. A switch reaches the window through `NetworkHub.restart`, and the launch that restarts the chat picks it up; a chat in the Chat view starts its program again there instead (see [Chat mode](#chat-mode)).

### The views and the history

The toolbar's button, the Network tab with its header (`NetworkHeader`) and Network History read the chat's connections from the network hub (`NetworkHub`). The pane beside the terminal opens when the browser is shown or the chat is in `NetworkHub.tabs`; the tab is in front while the chat is in `tabs`, with the browser kept behind it. The globe takes the chat out of `tabs` to bring the browser forward, so `PickerState.browserShown` means the browser is in front, and the Network button, or **View › Show Network**, closes the whole pane when its tab shows. Online leaves out the local model and other addresses on the Mac, which the footer and the history count apart.

`NetworkHistory` is SQLite: `chats`; `flows`, at most 5,000 a chat, with only a count and bytes per day, cause and host past that; and day totals per harness, project, cause and host, added when a chat ends. Writes are batched every two seconds. At the start and every six hours, older connections and day totals go, chats a crash left open are ended, and past 50 MB the oldest chats' connections go first. The window asks it, through `NetworkHistoryReading`, for the lines of a period: a line per chat, day, cause and host for the days whose connections are all still kept, and the day totals, with no chat, for the days before, so nothing is counted twice. The checks never use your own file.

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

A harness says what it is doing in one of two ways: through the terminal, with the program status protocol, or through hooks that the app gives the chat when it starts it ([The harnesses' hooks](#the-harnesses-hooks)). Claude Code (2.1.295 and later) asks its terminal whether it understands the program status protocol, `OSC 7501`, and SwiftTerm answers that it does. Codex (0.177), Pi (1.10), Qwen Code (0.30), Oh My Pi (19.6) and Goose (1.63) do the same, and Hermes and Mistral Vibe carry a reporter for it too (read in their code, not watched in a chat). From then on the program reports what it is doing. The table gives Claude Code's words; for another harness they name it, "Codex asks for permission":

| Report | When | What the app does |
| --- | --- | --- |
| `state=idle` | Waiting at an empty prompt | The chat's dot is still |
| `state=working` | Answering or running tools | The dot pulses. A mark that the chat was waiting goes away |
| `state=blocked`, `kind=permission` | A tool needs your approval | The chat waits: "Claude Code asks for permission", with the request as text, for example `approve Bash: npm test` |
| `state=blocked`, `kind=question` | Claude Code asks you something | The chat waits: "Claude Code has a question", with the question |
| `state=blocked` without a kind | Another dialog is open | The chat waits: "Claude Code is waiting for you" |
| `state=done` after working | The turn is finished | The chat waits: "Claude Code is done", or it stopped when the turn ended in an error (below) |
| `state=error` | The turn ended in an error | The chat stopped: "Claude Code stopped", with the reason when the transcript has one |
| `state=clear` | Claude Code quits | Nothing is known any more |

A chat that waits is marked only when you are not looking at it: it is not the chat that is shown, or the app is not in front. Then its row gets the bell and the text, the Dock icon bounces once and its badge counts the waiting chats, and the app posts a notification (`UNUserNotificationCenter`) titled with the project. One notification per chat: a newer one takes the place of the older, and it is withdrawn when you show the chat or when Claude Code goes back to work. Clicking it brings the window forward with that chat.

Programs that do not speak the protocol are covered by what terminals have always had: a bell, and the notification escapes `OSC 9`, `OSC 99` and `OSC 777`. In a terminal it does not know, Claude Code sends none of these by default, so the status reports are what counts. `CLAUDE_CODE_DISABLE_TERMINAL_TITLE=1` turns the reports off.

### When a chat stops by itself

A chat that stopped needs you as much as one that waits, and gets the same: the mark (an orange exclamation mark instead of the bell), the Dock's bounce and number, the sound and the notification, under the same rule about the chat you are looking at and the same **Notify When a Chat Is Waiting** switch. Its status reads "Stopped". Looking at it takes away the mark, the number and the notification, as for a chat that waits; while its program runs on after the turn that stopped, its row and the menu bar keep a hollow exclamation mark and the reason, until the program is at work or waiting again, or the bar over the terminal is put away. Two things make a chat stop.

**A turn that ended in an error.** When oMLX refuses a request (its prefill memory guard, a context that is too long, a 5xx) or the connection goes, for instance while the Mac sleeps, Claude Code writes a record in place of the reply and reports that the turn is done, as after any turn. So on `state=done` after working, and on `state=error`, the app waits 0.3 seconds for the record to be written and reads the newest record of the conversation in the chat's transcript (found as in [Claude Code's side](#claude-codes-side), or by the conversation's id once the chat has ended). Only records of type `assistant` and `user` that are not a helper's (`isSidechain`) or a note of Claude Code's (`isMeta`) count, among the last 64 lines and the last 4 MB. When that record is an assistant record with `isApiErrorMessage`, or with the model `<synthetic>` and text that starts with `API Error`, the turn stopped, and its text says why: `API Error: <status> <the server's body>`. Of that body only the error's `message`, `code` and `omlx_code` are read:

| What the server said | What the chat says |
| --- | --- |
| `prefill_memory_exceeded`, or "prefill memory guard" in the words | The prompt is too long for this Mac's memory |
| `prefill_memory_aborted`, or "memory guard aborted" | The Mac ran short of memory while the model read the prompt |
| `Connection error.` | The connection to the model server failed |
| `Request timed out.` | The model server did not answer in time |
| Anything else | The message's first line, without control characters and at most 120 characters, with the status when it is 500 or more |
| Nothing | The model server had an error (status), or refused the request (status) |

The notification's title is the project, its subtitle "Claude Code stopped" and its body the reason. The row and the menu bar show the reason. When the newest record is a prompt, the reply is not written yet and the record is looked for once more, a second later. A report that comes after the turn's end, such as Claude Code going back to work, cancels the word about it. Nothing else of the transcript is read, nothing of it is kept, and the reason goes to no log. Codex and OpenCode keep records the app reads, but none of them says that a turn failed. Their hooks do, and so do those of Copilot CLI, Pi, Qwen Code and Oh My Pi: the hook's line is the reason ([The harnesses' hooks](#the-harnesses-hooks)), and so are the words of a program's own `state=error` report, when it gives any, as Pi's may. Either goes through the table above, so that oMLX's memory guard and a refused connection (`ECONNREFUSED`) read the same whichever harness ran into them; the hook's line keeps a server's error code for that, "Prompt is too long (prefill_memory_exceeded)". When the report that the turn failed comes first and has no words, the hook's reason that follows is told then. Copilot CLI calls each failed request recoverable, also the last one it tries, and says nothing when it gives up, so its error is a stop at once; a turn that then ends well (`agentStop`) takes the stop back, as the next prompt does.

**A program that ends with an error.** In the window, `Shellstar.command` exits with the harness's status, or 128 and the number of the signal that ended it. A status other than 0 is a stop: "Codex stopped (exit code 1)", "Claude Code stopped (SIGKILL)", "Codex crashed (SIGSEGV)" for the signals a program gets when it fails, or "Codex stopped (ended by a signal)" when the script itself was killed. The bar under the ended chat says the same words. What you end yourself is not told: 130 and 131 come from Ctrl+C and Ctrl+\ typed in the chat, and **Close**, **End Chat** and quitting take the chat's terminal down before they end its processes, so their end never reaches the chat; while the app quits, nothing is told either.

### What helps a chat that stopped

A turn that stopped while the program runs on puts a bar over the chat's terminal with the reason, a line of advice and up to three buttons. It stays when you look at the chat, and goes when the program reports `state=working` or `state=blocked` again, when it ends, after **Compact** or **Resume with Another Model…**, or with its close button. After **Unload Other Models…** it stays, without that button, for the prompt to be sent again.

- **Compact** types the harness's own compact command into its input, without Return, and gives the chat the keyboard: you read it and send it. It is offered only while the program runs, and only for the harnesses whose command is known for certain from their own sources: `/compact` for Claude Code, Codex (`SlashCommand::Compact`, "summarize conversation to prevent hitting the context limit"), OpenCode (`session.compact`, "Compact session") and Pi (a built-in command, "Manually compact the session context", Pi 1.10), and for Oh My Pi (the same built-in command, Oh My Pi 19.6) and Goose (Goose 1.63, which asks to confirm; Return says yes). Qwen Code's is `/compress`, "Compresses the context by replacing it with a summary" (Qwen Code 0.30). For the others an unknown command would go to the model as a prompt, so nothing is offered.
- **Unload Other Models…** shows only after a stop for memory (the first two rows of the table above) while oMLX answers. It lists the models oMLX has loaded that the chat does not use: the chat's own are the model it was started with, the model of its newest reply and, for Claude Code, the Opus, Sonnet and Haiku models set in oMLX. It asks first, naming what goes, what stays and which of them another open chat uses. Then it asks the engine to unload each, one after the other: on oMLX `POST /v1/models/<id>/unload`, on another engine its own request ([Engines](#engines)).
- **Resume with Another Model…** opens the model list for the chat's project. The model you choose is saved for the project, as a choice there always is, and the chat is started again in its own row with `resume` and its conversation's id, or `continue` when the id is not known, on that model. The program that ran there ends first. Under a chat that ended by itself the same button sits beside **Resume**.

A lost connection offers only **Check Setup…** and the close button: only the engine coming back helps, and the advice names it, "Ollama did not answer".

Every stop of these three kinds, a stop for memory, a lost connection or another error of the server, is the engine's, and the bar offers **Check Setup…** for the chat's project and harness ([Check Setup](#check-setup)). A kind of stop that is not the engine's would not get it: `ChatStopBar.offersCheck` decides by the stop's cause.

### The harnesses' hooks

Codex, Copilot CLI, OpenCode, Pi, Qwen Code and Oh My Pi have hooks, plugins or extensions that run on what happens in a conversation, and Claude Code has a status line command that gets its token counts. The app gives each chat it starts in the window those of its harness, for that run only: through words on the command line, a variable, or a file in the app's own folder that the harness is pointed at. No file of the harness's own is written or changed, and hooks, plugins and status lines of your own go on working beside the app's. Chats in Terminal.app get none.

| Harness | What the chat starts with | What the app learns |
| --- | --- | --- |
| Claude Code | `--settings=~/.config/shellstar/hooks/claude-settings.json`, one word: `{"statusLine":{"type":"command","command":"\"$SHELLSTAR_HOOK_HELPER\" statusline"},"useAutoModeDuringPlan":false}`. The second setting is the one oMLX gives Claude Code when nothing else gives it settings | The tokens: what the conversation takes, and what the chat has read and written. Its state comes from the terminal, as before |
| Codex | Six `-c` words, one a hook: `hooks.PermissionRequest=[{hooks=[{type="command",command="\"$SHELLSTAR_HOOK_HELPER\" codex PermissionRequest",timeout=3}]}]`, and the same for `UserPromptSubmit`, `PostToolUse`, `PostModelRequest`, `Stop` and `Interrupt`. Codex keeps the hooks of the command line apart from those of its own files | Working, waiting for an approval with what it is for (`approve Bash: npm test`), done, interrupted, a request that failed with Codex's own word on it, and the tokens of each request |
| Copilot CLI | `--plugin-dir ~/.config/shellstar/hooks/copilot`: a `plugin.json` that names the plugin `shellstar` and a `hooks.json` with one command for each of `userPromptSubmitted`, `permissionRequest`, `notification`, `postToolUse`, `postToolUseFailure`, `agentStop` and `errorOccurred`, `"$SHELLSTAR_HOOK_HELPER" copilot <event>`, `timeoutSec` 3 | Working, waiting for an approval with what it is for, done, and an error with its message. Copilot CLI's hooks say nothing of tokens |
| OpenCode | Its plugin, `file:///…/.config/shellstar/hooks/opencode-hooks.js`, added to the plugins of `OPENCODE_CONFIG_CONTENT`, which keeps the browser's MCP server | Working, waiting for an approval with its command or file, back at work after the answer, done or stopped with the error the turn's last reply ended in, and the tokens of each reply. Only the conversation you see counts, not those of the agents it starts |
| Pi | `-e ~/.config/shellstar/hooks/pi-hooks.js` | Working, done or stopped with the error of the last reply, a question that an extension of yours asks, and the tokens of each reply |
| Oh My Pi | `-e ~/.config/shellstar/hooks/omp-hooks.js` | Working, waiting for an approval with its tool and command, back at work after the answer, done or stopped with the error of the last reply, and the tokens of each reply |
| Qwen Code | Its hooks in the run's system settings (below, [Starting a harness](#starting-a-harness)): one command for each of `UserPromptSubmit`, `PermissionRequest`, `PostToolUse`, `PostToolUseFailure`, `Stop` and `StopFailure`, `"$SHELLSTAR_HOOK_HELPER" qwen <event>`, timeout 3 seconds, after the hooks of the Mac's own system settings | Working, waiting for an approval with its tool and command, done with what the conversation takes, and a failure with Qwen Code's own words (`401 Invalid API Key`) |

Every one of these chats also gets `SHELLSTAR_HOOK_SOCKET`, the socket's path, and `SHELLSTAR_HOOK_HELPER`, the path of `shellstar-hook` in `Shellstar.app/Contents/Helpers`. The hooks name the helper through the variable, so that what Codex was asked to trust stays the same when the app moves. The words reach oMLX's `launch` after `--`, as the browser's do: the app hands them to `Shellstar.command` in `SHELLSTAR_HOOK_WORDS`, one a line, and the script drops them when a line has a control character. On another engine they reach the app's helper the same way, which puts them after the recipe's arguments ([Starting a harness](#starting-a-harness)); Claude Code's file then takes the place of the recipe's `--settings`, and has its one setting. Hermes, Mistral Vibe, OpenClaw and Goose have no hooks that can be given for one run, and get nothing: Hermes, Mistral Vibe and Goose report through the terminal, and OpenClaw's chat shows the bell when it rings it or posts a notification. Mistral Vibe gets the socket and the helper alone, which it runs for the endpoint's key (below).

**The helper.** `shellstar-hook <harness> <event>` reads the harness's payload from standard input, at most 4 MB, and keeps of it a state (`working`, `waiting`, `done`, `failed`, `idle`), for a wait its kind, one line of text, and token counts. The line is the tool's name and its command, file or address for an approval, the title of a question, or the first line of an error, without control characters and at most 160 characters. Nothing else of the conversation leaves the helper: no prompt, no reply, no tool's output. It sends that as one line of JSON to the socket, waits up to two seconds for the app, prints nothing a harness would act on, and always exits with 0, so that a hook never gets in the way of a chat. The OpenCode plugin and the Pi extension run inside the harness and start the helper for the events in the table, one at a time and in order, with only the fields the helper reads.

**The socket.** The app listens on `hooks.sock` in its configuration folder, a Unix stream socket with mode 0600, or in a short folder of the temporary directory when that path is too long, as the browser's socket does. A report is one line of at most 4 KB:

```
{"version":1,"state":"waiting","kind":"permission","text":"approve Bash: npm test"}
```

The app asks the kernel who sent it, as for the browser ([Which chat asks](#which-chat-asks)): the user must be yours, and the process must be below the shell of a chat in the window. The report goes to that chat alone. Anything else, a line too long, one that is not a report, or a sender in no chat, is closed without an answer; a report the app took is answered `ok`. What the app keeps of it is the chat's state, the line and the counts, in memory while the chat runs. None of it is written to a file or a log, and none of it leaves the Mac. The line is shown where Claude Code's own words are: in the row, the menu bar and the notification.

**Hooks and the terminal.** Once a program has reported through the terminal, its reports say what the chat does: they come in step with what its terminal shows. Its hooks then add only what the terminal leaves out. Codex reports that it waits for an approval but not for which, and not why a turn failed, so its approval gets the hook's line, and a turn in which a request's hook said that it failed ends as a stop, with Codex's word. A report of a hook that comes after the turn's end still turns it into a stop. Copilot CLI reports through the terminal too, and asks its `permissionRequest` hook also about a tool it then approves on its own, so that hook's line is kept only until a tool runs. Its `notification` hook of the `permission_prompt` kind comes only while it shows the question: that one marks the chat as waiting even before the terminal says so, in the words of the `permissionRequest` hook before it. OpenCode never reports through the terminal, and its hooks say what the chat does, with the same marks, bell, Dock number and notification as Claude Code's reports, as Copilot CLI's did before it reported through the terminal.

A harness may start the hooks of two events at nearly the same time, as Codex does with a request's hook and the next one, and their reports can then arrive in the wrong order. The app orders them by when the process that sent each one started (`proc_pid_rusage`): a report from a hook that started before the one that last said what the chat does is late, and only its tokens count.

**Tokens.** The status bar's context shows the tokens the conversation takes after its newest request, from the hooks where they say it, and else from the transcript as before. Resting the pointer on it adds what the chat has read and written so far: "The chat has read 1.2M tokens and written 34K so far". Claude Code's status line gives Claude Code's own totals; for Codex, OpenCode, Pi and Oh My Pi each request's counts are added up. Qwen Code's hooks give what the conversation takes, not each reply's counts. The same count says when the context is almost full ([Context almost full](#context-almost-full)).

**Your own status line.** Claude Code runs one status line, from the most specific settings that have one, and the app's comes from the command line, which goes before all of them. So the app's looks yours up where Claude Code would have found it: the project's `.claude/settings.local.json`, its `.claude/settings.json`, then `settings.json` in `CLAUDE_CONFIG_DIR` or `~/.claude`. It runs that command with `/bin/sh -c`, with the same input on standard input and without the hook variables, for at most ten seconds, and prints what it prints. Settings that you give Claude Code with `--settings` in a project's launch options come after the app's and take their place.

**Tool calls in fingerprints.** While **Notice Stuck Chats** is on, each new chat with hooks gets `SHELLSTAR_HOOK_PRINT`, 32 random bytes in hex, made anew for each run and kept by no one: the app does not store it, it is foreign to every chat's environment, and a status line of yours runs without it. With it the helper adds a `step` to the report of each event that ends a tool call: Claude Code's and Qwen Code's `PostToolUse` and `PostToolUseFailure` (a call the person interrupted is left out), Codex's `PostToolUse`, Copilot CLI's `postToolUse` and `postToolUseFailure`, and an event of the app's own from the OpenCode plugin (`tool`, once per call when its part is completed or an error) and from the Pi and Oh My Pi extensions (`tool_result`, the agent's own calls only). For these the app's Claude Code settings file has `PostToolUse` and `PostToolUseFailure` with the matcher `*`, and Copilot CLI's `hooks.json` has `postToolUseFailure`. A step is:

```
{"name":"Bash","command":"npm run test:contrast","call":"5be2c1d08f3a9e47","failed":true,"error":"0c41e9a7b2d6f815"}
```

`call` is an HMAC-SHA256 with the chat's key of the tool's name and its input as JSON with sorted keys, without the `description` that some harnesses have the model write beside a command; `error` of the error's text with each run of digits made one `0` and the space between words made one; `file`, for a tool that changes a file, of its path. Each is the first 16 hex digits. They say whether two calls, two errors or two paths were the same in that run, and nothing of what they were. Besides them only the tool's name, a command's first words as for the network (with the script that `npm run` and the like ran, when it is a plain name) and an edited file's name without its folder leave the helper; the bar shows those. `failed` is the harness's own word: Claude Code and Qwen Code have an event for a failure, Copilot CLI counts a command that exited with an error as a success and adds `completed with exit code N` to its text, OpenCode gives a command's exit code in its metadata, and Pi and Oh My Pi give `isError`. Codex says nothing of it, and its steps have no `failed`. Without the key the helper sends no step, and an event that says nothing else is not sent at all.

The app's `StuckWatch` compares the steps of the turn: the same `call` and `error` failing 3 times, failed edits of one `file` 3 times, the same `call` 5 times (not counting a call that failed since it last worked, nor its runs before it worked again). For a chat on oMLX the app reads `GET /admin/api/activity` every 20 seconds while a chat is at work, and takes from `active_models.models[].generating[]` only each reply's `elapsed_seconds` and `generated_tokens`. A reply of 8 minutes or more that began after the chat's last tool call ended, give or take 15 seconds, is a long reply; when two chats at work use one model, neither is told. The turn ends with the program's `state=done`, `error` or `idle`, which a turn that was interrupted reports, and with a key the person types in the chat. **Interrupt** sends Escape, as the kitty keyboard protocol encodes it once the harness has switched it on, once for Claude Code, Codex, Pi, Oh My Pi, Qwen Code, Mistral Vibe and OpenClaw, and twice, 200 ms apart, for OpenCode and Copilot CLI, which take a second press to confirm. **Interrupt and Ask Why** waits up to 15 seconds for `done`, `error` or `idle`, then 400 ms, pastes its message and sends Return.

**Codex asks first.** Codex runs a hook only once you trust it. The first chat with the app's hooks shows Codex's **Hooks need review**; Codex keeps the answer in its own `config.toml` (`[hooks.state]`, a hash of each hook) and asks again when they change. The app writes nothing there. Codex also says at every start that a `-c` override runs it without its shared background server; the browser's `-c` words already did.

**What the harnesses keep.** Copilot CLI makes a data folder for the plugin in its own home, `~/.copilot/plugin-data/_direct/<hash>`, as for any plugin given with `--plugin-dir`, and OpenCode keeps its plugin library in its own configuration folder (below). The app writes into neither.

**OpenCode and the network.** OpenCode installs its plugin library, `@opencode-ai/plugin`, into its own configuration folder at its first start, plugin or not, and with a plugin it waits for that before it loads it. On a Mac that is offline and has never started this version of OpenCode online, the chat's screen stays empty until the install gives up: about 70 seconds in the test VM.

**No answers from outside the terminal.** A notification or the app could offer Allow and Deny for an approval, but whatever could send that answer could then run commands in a chat. Approvals are given in the chat's own terminal, and the app only tells you that one is waiting. An answer from outside is left for later, with its own design for who may give it.

**Checked.** In the test VM (macOS 27.2.1) the app ran Codex 0.177.4, Copilot CLI 1.0.125, OpenCode 1.19.6, Pi 1.10.0 and Claude Code 2.1.346 against a scripted model: an approval marked a chat you were not looking at with its line, a turn's end with "… is done", a failed Codex request with "Codex stopped" and Codex's word, and the status bar showed the tokens. The payloads recorded there, without paths of the person's, are the checks' fixtures. In the test VM the app ran Qwen Code 0.30.1, Oh My Pi 19.6.1, Goose 1.63.0 and Mistral Vibe 3.2.3 against llama-server with a key, Ollama and a stand-in for oMLX's server. Qwen Code's payloads recorded there are the checks' fixtures.

## The watch while chats run

While at least one chat runs (not one that only updates a harness), a watch keeps an eye on the engines of the running chats and on the Mac's memory, whether the window is open or closed. With no chat running it stops, and what it said is taken back.

- **The engines.** A chat keeps the engine it was started on: the project's engine at that moment, which the launch script reads too. The watch looks after each engine that a running chat is on, once, whichever project the window shows. Every 30 seconds, with 10 seconds of leeway for macOS to wake for it with other work, it looks at the newest answer of each engine's health check (`GET /health` on oMLX, `GET /api/version` on Ollama, the models list on a custom endpoint). While the window is open it asks the selected project's engine itself every 6 seconds, and the watch takes that answer; it asks an engine itself only when no answer from it is younger than 30 seconds, with a 10-second timeout, and asks all of those at once: oMLX and Ollama without a key, a custom endpoint with its key, as the window does. An answer of any kind counts, starting and refused included, and so does a timeout the window takes for a busy server. When two checks in a row get nothing from an engine, a notification says "oMLX stopped responding", or Ollama's or the endpoint's name, and which of the chats on it get no reply; each engine has a notification of its own. When nothing listens on the engine's port and the app can start it, it has a button: **Start oMLX** runs `omlx-cli start` and **Start Ollama** has the app's helper start `ollama serve`, as the window's button does. A custom endpoint is on a server the app does not start, and gets none. Nothing is said when the engine answers again: the notification is withdrawn, and so it is when the last chat on that engine ends.
- **Memory.** The watch listens for macOS's memory pressure events (`DispatchSource.makeMemoryPressureSource`), which cost nothing between changes, and reads the level once when it starts. On critical it asks `GET /v1/models/status` once when the window's list is older than 30 seconds, then notifies "Memory is critical", naming the models loaded for the running chats and the other loaded models whose unloading frees memory, or, when there are none, that quitting other apps does. Back to normal, the notification is withdrawn. Warning alone tells nobody: macOS still makes room.

Each notification goes out once for as long as its trouble lasts, with a sound, through the same notifications as a chat that waits and under the same rules: none while Shellstar is the active app (the next check tells once you switch away) and none when **Notify When a Chat Is Waiting** is off. Nothing leaves the Mac.

### Context almost full

When the newest reply's tokens are 85% of the model's context window or more, the context figure in the status bar turns orange with a warning sign, its help says "which is almost full", and the chat's row says **Context almost full** while the program runs and is not at work or waiting for you. The context window is the one the bar already shows, which the chat keeps from its start and from the last time the bar read it; a model whose window is not known is never called full. The tokens are the bar's, and also what the harness's hooks or Claude Code's status line report after each request, so a chat that is not shown gets the cue, and loses it after a compact, without the bar. Nothing is notified.

### What fills the context

For a Claude Code or Codex chat in the window the app also works out what fills its context (`Sources/ContextReport.swift`), which a click on the context figure in the status bar shows (see below). The total is the harness's own count of its newest request: for Claude Code what the newest reply in its transcript read (`input_tokens`, `cache_read_input_tokens` and `cache_creation_input_tokens`), for Codex `last_token_usage.total_tokens` of the newest `token_count` in its rollout, never the sum over the conversation. The window is Codex's `model_context_window`, else the model's window that the status bar uses. In the Chat view Claude Code can say its own parts as well: the engine's `contextUsage()` asks it with the `get_context_usage` request, which answers the parts /context shows (the system prompt, the tools, the deferred tools, skills, memory files, MCP tools, the buffer kept for compaction and what is free) and the messages' tokens by kind, without a turn.

In a chat's terminal the parts are estimates. The memory files are counted by their size: for Claude Code an administrator's CLAUDE.md, your own and your rules, the CLAUDE.md, `.claude/CLAUDE.md` and CLAUDE.local.md of the folder and of each folder above it, the folder's rules, the files these import with `@path`, five files deep, and the first 200 lines of the project's auto memory (rules for some paths only, and the CLAUDE.md files of the folders below, load later and are left out); for Codex AGENTS.md as it keeps it in the rollout. The system prompt and the tools are what the conversation's first request took beyond its first prompt, and for Codex also the newest reply's reasoning. The rest of the total is the conversation, shared between its messages (with the tool calls) and its tool results in proportion to their characters, so that the parts add up to the total, and the messages again between the tool calls (with how many there were), the model's replies and the person's prompts. Thinking from earlier turns and a helper's records are not counted, and Codex's own instructions go with the system prompt. After a compact the count starts over at the next request. What is left of the window is no estimate. Claude Code's own count, which `/context` shows, is exact; in the terminal the app cannot ask for it, and has the estimate.

The files are read on what the app already hears of a chat: each count that its hooks or Claude Code's status line report, the end of a turn and again a second later, and a new reply that the status bar finds. Each read goes on where the last one stopped, to the end of the last whole line: a file is read from its start once, and again only when it was replaced or cut short. Of the records only their kind, the length of their text and their token counts are kept, in memory, with the paths of the memory files. No text is kept, nothing is written, and nothing leaves the Mac.

In the Chat view the harness has no hooks and its file is not read. For Claude Code the parts are its own, exact: once the program has started or resumed the conversation, and after each turn, while the chat is idle, the app asks the engine (`contextUsage()`), away from the main thread, and the answer is the report (`ContextReport.claudeCode`, `Sources/PickerState+ExactContext.swift`). Its parts are those of /context: the system prompt, the system tools, the MCP tools by their servers, the memory files by their paths, the skills by their names, the buffer kept for compaction, and the messages, from `messageBreakdown`, as the tool results, the tool calls, the model's replies and the person's prompts. Its total is the answer's `totalTokens` and the messages together, which is what /context says (in 2.1.353 the answer's own parts and total leave the messages out), and the free space is the window less the total and the buffer. The tools Claude Code holds back until they are looked for (`system_tools_deferred`) take nothing of the context and are left out, and so is what Claude Code adds to the messages itself (`attachmentTokens`: reminders, the skills' list), as /context leaves it out of its Messages. Nothing is asked during a turn, and an answer that comes after a turn began is dropped. During a turn, until the first answer, when Claude Code does not answer in 15 seconds or cannot, and for Codex, the engine's own count of each request (see "Chat mode") is the report: its total and the window the harness gives, with nothing on what fills them. The status bar's figure is the engine's count of the newest request in both, so it can differ from the popover's total by what Claude Code adds to the messages.

**The popover** (`Sources/ContextPopover.swift`). The context figure in the status bar has a small bar after it, its share of the window: blue, and orange with the warning sign from 85% (see "Context almost full"). While the window is not known the figure reads `52K tokens`, without a bar. For a Claude Code or Codex chat a click on it opens a popover above it, which a click elsewhere or Escape closes. Its heading names the harness and the model and gives the share of the window and the tokens, `54,000 of 131,072 tokens`; when the parts are estimates a tag says that the total is exact. Under it a bar of the parts in their colours, the free space as its track and the room Claude Code keeps for compacting hatched at its end, then a row for each part with its tokens, its share of the window and **Exact** or **≈ Estimate**. A row's tokens are in the status bar's unit, where a K is 1,024 tokens (`22.5K` for 23,000), so they read as the figure under them does; the heading's count is exact. An estimate's system prompt and tools are one row. MCP tools open to their servers with their tools, and memory files to the files, where the count lists them; Messages, which hold the tool results, open to the tool results, the tool calls with how many, the model's replies and the person's prompts. The free space and the auto-compact buffer come last. The footer says where the window comes from: the engine's list of its models (`Window 131,072 tokens from oMLX.`), or the harness, which may agree with the engine or not (`Window 131,072 tokens from oMLX; Codex agrees.`); where compacting starts, when Claude Code counts its buffer; that only the total is exact, for an estimate; and when the total was counted, and by Claude Code where it is its own count. Before the chat's file has been read the popover shows the status bar's tokens alone.

| Button | What it does | When it cannot |
| --- | --- | --- |
| **Compact** | Types the harness's `/compact` into the chat's terminal and gives it the keyboard, for you to send with Return, as Compact over a chat whose turn stopped does | While the chat is at work or waits for you ("Compact works when the chat is idle."), in the Chat view ("Compact works in the chat's terminal."), and once the chat has ended |
| **MCP Settings…** | Opens the file the harness keeps the MCP servers it starts in, in the app that opens its kind: for Claude Code the project's `.mcp.json`, else its own `.claude.json` (in `CLAUDE_CONFIG_DIR` when that is set), where `claude mcp add` writes; for Codex its `config.toml` | When there is no such file |
| **Open CLAUDE.md**, **Open AGENTS.md** | Opens the project's own memory file: CLAUDE.md or `.claude/CLAUDE.md` for Claude Code, AGENTS.md for Codex | When the project has none: the app does not make one |

Off screen a popover is not drawn, so the pictures of the window have the status bar draw the popover's content where it would be (`ContextStandIn`).

## Check Setup

**Window › Check Setup…** (⇧⌘K, free in the menus and among the keys the browser's page gets first) opens one window, `CheckSetupWindow`, for the project and harness that its menu names: the selected project, a chat's own after a stop, or new projects on the welcome screen. Each round of checks reads the project's engine, harness, model and launch options again from the settings folder. Every check reports one of four verdicts, passed, to look at, update, or not checked, and only what the app can know is checked: where a figure is not known, the row is left out or says it was not checked, and nothing is filled in.

### Engine

- **It answers.** The engine's own health request, as the watch asks it (`GET /health` on oMLX, `GET /api/version` on Ollama, the models list on a custom endpoint), timed from the request to the answer. The version is shown only as the engine says it: `version` of oMLX's `/api/status` (with oMLX's key, as for the requests it already answers) and of Ollama's `/api/version`, and only when it looks like a version. A custom endpoint says none.
- **The model is loaded.** From the engine's model list, as the window reads it, with the memory it gives: what a loaded model takes, or what it needs before. **Load** asks the engine to load it, as the project's own button does.

### Model

**Tool calls.** One request, through the engine's loopback link (`ServerLink`: no proxy, no redirect), to the route the project's harness uses:

| Harness | Route |
| --- | --- |
| Claude Code | `POST /v1/messages` |
| Codex | `POST /v1/responses` |
| Copilot CLI | `POST /v1/responses` on oMLX and on an engine that answers it, else chat completions |
| The others | `POST /v1/chat/completions` |

Its body is fixed: the project's model, `"stream": false`, a limit of 1,024 tokens (`max_tokens`, or `max_output_tokens` and `"store": false` for the Responses API), one tool, `shellstar_check`, that takes one string, and one message: "This is a test of tool calls. Call the shellstar_check tool once, with word set to "ready". Do not write anything else." Nothing of the project, its files or its chats is in it. The key is oMLX's from its own settings, or the one the app's recipes give a harness of the engine. It waits 60 seconds. The answer is read for its shape alone:

| The answer | Verdict |
| --- | --- |
| A tool call the engine parsed (`tool_use`, `function_call` or `tool_calls`), named `shellstar_check`, its arguments a JSON object | Tool calls work |
| No call, and the text has a call's marks (`<tool_call`, `<function`, `[TOOL_CALLS]`, `<\|tool_call`, or `"name":"shellstar_check"`) | The engine did not read the model's tool call |
| A call to another tool, or with arguments that are not JSON | The call is malformed |
| No call and no marks | The model did not call the test tool |
| No call, and the reply hit its limit (`max_tokens`, `incomplete`, `length`) | Not proven, not checked |
| An HTTP error, no answer in 60 seconds, no connection | Said as such |

The test is sent only when the engine lists the model as loaded, so that the check never loads a model by itself. For a model that is not loaded the row offers **Load and Test**, which loads it as **Load** does and then checks again. A custom endpoint whose models say nothing of loading could load the model for any request, so there the test waits for **Test**. A model that is loading, blocked for the harness, or on an engine the harness cannot run on is not tested.

**The window.** What the harness is told the model's context window is, against the window the engine gives the model, shown only where both are known:

| Engine and harness | The harness is told | Known |
| --- | --- | --- |
| oMLX, a harness its launcher sets up | The model's `max_context_window`; for Claude Code the smallest of the model's and its Opus, Sonnet and Haiku models', those of the launch options (`--opus`, `--sonnet`, `--haiku`) over those of oMLX's settings, as `cli.py` works it out | Yes |
| oMLX, Codex, with `-c model_context_window=N` (or `--config`) in the project's launch options | N: they come after oMLX's own words, and the last setting wins | Yes |
| oMLX, Codex, with `model_context_window` in a `config.toml` and nothing in the launch options | oMLX sets each model's window in a model catalog and no global one, so the file's value wins, and it is not read | No: no row |
| Another engine, a harness the app's recipe sets up (Claude Code, Codex, OpenCode, Pi, Oh My Pi, Mistral Vibe, Goose, Copilot CLI) | The model's window as the engine lists it, which is what the recipe passes; for Codex a later `-c` in the launch options | Yes, once the model is loaded or the engine's window is not a guess |
| Ollama, Claude Code | Whatever `ollama launch claude` sets | No: no row |
| Qwen Code | The recipe writes it into a copy of a settings file it may not be able to read | No: no row |
| Claude Code with `CLAUDE_CODE_MAX_CONTEXT_TOKENS` or `CLAUDE_CODE_AUTO_COMPACT_WINDOW` in a settings file, or Codex with a window in a profile | The file's value, which is not read | No: no row |

The engine's side is the model's own window in its list. When the two differ, a larger one told to the harness reads "Long chats will fail instead of compacting", and a smaller one "It compacts at half the window", or the share it is. Only the project's Codex launch options can be put right from here: **Use 256K**, with the engine's figure, takes every `model_context_window` setting out of the line, adds `-c model_context_window=<the model's window>` at its end, and keeps the line as the Launch Options sheet keeps one. A tier model that lowers Claude Code's window is said, with **Open Launch Options** when the launch options name it; one set in oMLX's settings is changed there.

**Memory.** The model's memory as the engine lists it (what it takes while loaded, else what it needs), against the engine's memory limit when it has one and against the Mac's memory and what is in use (active, wired and compressed pages, as the status bar counts them). A model that is not loaded and needs more than the limit, than the Mac has, or than is free now is to look at. The cache a chat builds up is not counted: it depends on the model's layers and heads, which no engine reports, and a guess would not be a check.

### Harnesses

The project's harness, and any other harness the engine finds installed that has an update or a file to look at. Versions are read as the project's details read them: `<harness> --version` through the login shell, for the project's harness at each check and for the others at most every six hours, and the newest from npm's registry at most once a day, while **Settings › Harnesses › Check for Harness Updates** is on. **Update…** brings the main window forward with the project selected and asks there, as the project's own **Update…** does, before the harness's own update command runs in the window. A harness that the engine cannot start says why.

The settings files are read as Claude Code's are ([Settings that win over these](#settings-that-win-over-these)): a regular file of at most 1 MB, opened once, and only the names of its keys kept, as dotted paths under their tables. No value is kept, shown, compared or logged. Claude Code's are those of the project's details. For Codex, `config.toml` in `CODEX_HOME` or `~/.codex`, and the project's `.codex/config.toml`; for OpenCode, `opencode.json`, `opencode.jsonc` and `config.json` in `XDG_CONFIG_HOME/opencode` or `~/.config/opencode`, and the project's `opencode.json` and `opencode.jsonc`, read as JSON5 for their comments. A key is said only where it can matter:

| Harness | Key | Why |
| --- | --- | --- |
| Codex | `profile`, with a profile that sets `model_provider` | A chosen profile's provider wins over the one the launch names with `-c`. A provider at the top of the file does not, and is not said |
| Codex | `model_context_window` | On oMLX only: elsewhere the recipe's `-c` wins. In a profile, everywhere |
| Codex | `model_auto_compact_token_limit` | Codex compacts at its own limit |
| OpenCode | `model`, and `provider.omlx.options.baseURL`, in the project's file | On oMLX only: oMLX writes its provider and model into the global file and starts OpenCode without `-m`, and the project's file is read over it. Elsewhere the recipe's `-m` wins |
| OpenCode | `small_model` | Some requests, such as a chat's title, go to that model |

Each such file has **Show in Finder** and **Open**. The app never writes to a harness's file.

### This Mac

- **Memory pressure**, `kern.memorystatus_vm_pressure_level`, as the watch reads it: normal passes, warning and critical are to look at.
- **Block Internet.** How the sandbox's self-test came out the last time a chat with Block Internet started in this run of the app (`NetworkBlock.trial`): it held, or what it could not keep out. Before any such chat there is no row: Check Setup does not run the self-test itself.

### What it sends and keeps

The engine is asked what the window asks it, and its version. The one request to the model is the fixed test above, and only for a model that is loaded, or when **Test** is pressed. Its reply is read for whether it holds a call, and dropped. The window keeps each check's verdict and line while it is open; nothing of a check is written to disk or to a log. What Check Setup can change is the app's own: a model loaded when you ask, a harness's update after you confirm it in the main window, and a project's launch options when you press **Use**.

## Engines

Everything the app asks of the program that serves the models goes through one `Engine` (`Sources/Engine.swift`): its health, its models with their context window, size and state, loading and unloading, what it is answering, its live speed and history, starting it, and the command that starts a harness on it. oMLX is `OMLXEngine`, which asks what it always asked, in the words below. `OllamaEngine` and `EndpointEngine` stand beside it.

An engine says what it can tell with a set of capabilities, and the window leaves out what it cannot: an engine without loading on request has no Load or Unload, by button, menu, key or **Unload Other Models…**; one without live speed has none in the status bar; one without a memory limit shows a model's size without it. A figure that is not known is left out, never shown as zero.

The **Engine** row is always there, the first of the welcome screen and of every project's details, above the harness and the model, also while oMLX is the only engine on the Mac. Its menu, and **Settings › Engine › Default Engine**, name an engine that cannot run yet by why: **Ollama (Not Installed)** while Ollama was looked for and neither its program nor its answer was found, and **Custom Endpoint (No Address)** until an address is set. Either can still be chosen, and the rows below it then say what to do.

### Where the choice is kept

| File in `~/.config/shellstar` | Holds |
| --- | --- |
| `engine` | The engine of new projects: `ollama` or `endpoint`. No file is oMLX, as before there were engines |
| `project-engines.json` | The engine of each folder that has one of its own, in the form of `project-harnesses.json` |
| `project-models.json` | oMLX's model per folder, the file and form of every earlier version |
| `project-models-ollama.json`, `project-models-endpoint.json` | Each other engine's model per folder, so that a model of one engine is never asked of another |
| `endpoint` | The custom endpoint's address, the server (scheme, host and port) you agreed chats may go to, and what the server was found to be. Never its key |

The key is a generic password in the login keychain, its account the endpoint's address, so it goes to no other server. The checks put a keychain in memory in its place.

Only the app reads it. The helper that starts a harness (below) asks the app for it on the hooks' socket, with the same checks as a hook's report: a process of your account, started before it connected, in the process tree of a chat's shell in the window, and that chat on the custom endpoint. Anything else gets no answer, so a chat in Terminal, or with the app closed, starts without the key; a server that needs one then refuses, and the helper says that only chats in the window are given it. A benchmark run, in no chat and kept from the socket by its sandbox, never gets the key: its helper is given the benchmark proxy's address and the run's token instead, and the proxy puts the key in (see [The proxy](#the-proxy)). In a chat in the window, Claude Code and Pi ask the app for the key themselves, through the same helper that runs their hooks (`shellstar-hook key`, which asks on the hooks' socket and prints the key, or fails): Claude Code through `apiKeyHelper` in the `--settings` file the app gives it (`claude-endpoint-settings.json` in the settings folder, the hooks' settings with that one line more), which it runs as it starts and again when the server refuses the key, sending what it prints as both `x-api-key` and `Authorization: Bearer`; Pi through the provider file the app writes, `pi-provider.js`, which runs the helper once as Pi starts. Oh My Pi and Mistral Vibe run the same helper through their own provider settings ([Starting a harness](#starting-a-harness)). None of them has the key in its environment, and no file holds it. A folder that gives Claude Code settings of its own with `--settings` takes the place of the app's, and with them of `apiKeyHelper`: that chat gets the key in `ANTHROPIC_AUTH_TOKEN`, as before. Codex, OpenCode, Qwen Code and Goose read a key only from their environment or their configuration, so they get it there (Codex in `SHELLSTAR_ENGINE_KEY`, OpenCode in `OPENCODE_CONFIG_CONTENT`, Qwen Code and Goose in `OPENAI_API_KEY`), and Copilot CLI, which reads it only from its providers file, is not offered on an endpoint with a key: any program of your account can read a running process's environment, so while such a chat runs the key is no more private than the harness is.

### Starting a harness

`Shellstar.command` runs `omlx-cli` for oMLX, as before. For another engine it runs the app's helper with the same words: `Launcher --run <engine> start`, `launch list` and `launch <harness> --model <id> [options] [-- words]`. The helper asks the engine for its models, refuses a model below the harness's minimum or a harness the engine cannot serve, finds the harness on the `PATH` and replaces itself with it (`execve`), with the arguments and environment of the engine's recipe. Variables that would send the harness elsewhere (`CLAUDE_CODE_USE_BEDROCK` and its kind, `COPILOT_PROVIDER_*`) are taken out. What a recipe needs that is not an argument or a variable, Pi's and Oh My Pi's extensions, Oh My Pi's configuration, Copilot CLI's providers file and Qwen Code's system settings, is written to the settings folder, readable by you alone, and named in the arguments or the environment.

What each harness needs from the server: Claude Code Anthropic's Messages API (`/v1/messages`), Codex the Responses API (`/v1/responses`), and OpenCode, Pi, Oh My Pi, Mistral Vibe, Copilot CLI, Qwen Code and Goose chat completions (`/v1/chat/completions`), Copilot CLI with no key. On a custom endpoint, the app offers only the harnesses whose way of asking the server answers ([The custom endpoint](#the-custom-endpoint)). On oMLX the helper starts only the harnesses oMLX has no integration for, as `Launcher --run omlx launch <harness> …`, with oMLX's address and key from its settings file, as omlx-cli reads them; `Shellstar.command` and the window learn which those are from the helper's `launch list` and the snapshot's `own` lines.

- **Claude Code** on Ollama goes through `ollama launch claude --model <id>`, never with `--yes`; it sets Claude Code up through its environment and writes no file. Elsewhere the helper sets what `omlx launch claude` sets (see [below](#the-environment-claude-code-gets)): the base URL, the key (in a chat in the window through `apiKeyHelper`, above; else in `ANTHROPIC_AUTH_TOKEN`), the model for every tier (or the `--opus`, `--sonnet` and `--haiku` of the launch options), `CLAUDE_CODE_MAX_CONTEXT_TOKENS` and the auto-compact window, and `--settings` and `--disallowedTools LSP`.
- **Codex** gets `-c model_provider=shellstar`, a provider of that name with the base URL, `wire_api="responses"` and `env_key=SHELLSTAR_ENGINE_KEY`, and `model_context_window`. omlx-cli also writes a model catalog to `~/.codex`, which needs Codex's own base instructions; Codex works without one, so the helper writes none.
- **OpenCode** gets a `shellstar` provider merged into `OPENCODE_CONFIG_CONTENT`, beside what is already there, such as the browser's MCP server, and `-m shellstar/<id>`.
- **Pi** loads `pi-provider.js` from the settings folder with `-e`. The extension calls `pi.registerProvider("shellstar", …)` with what `SHELLSTAR_PI_PROVIDER` holds. Its key is `$SHELLSTAR_ENGINE_KEY`, which Pi reads itself, unless that variable is empty, as in a chat in the window: then the extension runs `"$SHELLSTAR_HOOK_HELPER" key` and gives Pi what the app answered.
- **Copilot CLI** reads `copilot-providers-<hash of the address>.json` in the settings folder through `COPILOT_PROVIDERS_CONFIG`: one provider and each model with its window. That file is the only place it takes a key from, so on an endpoint with a key it is not offered, and the key stays in the Keychain.
- **Oh My Pi** loads `omp-provider.js` from the settings folder with `-e`, as Pi does, and `--model shellstar/<id>`. The extension calls `pi.registerProvider("shellstar", …)` with what `SHELLSTAR_OMP_PROVIDER` holds, the model's window and a reply limit among it. Oh My Pi resolves the key itself: it is `SHELLSTAR_ENGINE_KEY`, the name of the variable that holds it, or in a chat in the window `!"$SHELLSTAR_HOOK_HELPER" key`, a command Oh My Pi runs, so no variable carries it. `--config omp-config.yml`, a file of the app's laid over Oh My Pi's own `config.yml`, switches off its update check, its own updates and its plugins', and the setup wizard of a first start.
- **Mistral Vibe** gets one provider and one model for the run in `VIBE_PROVIDERS` and `VIBE_MODELS`, picked with `VIBE_ACTIVE_MODEL`, as oMLX starts it, over its own `config.toml`, which stays as it is. Both are named `shellstar-` and a digest of the address and the model, and the model has its window (`max_context_length`). The provider names `SHELLSTAR_ENGINE_KEY` for its key; in a chat in the window its `credential_command` runs the app's helper instead, so no variable carries the key. `VIBE_ENABLE_TELEMETRY=false`.
- **Qwen Code** gets `OPENAI_BASE_URL`, `OPENAI_MODEL` and `OPENAI_API_KEY`, `--auth-type openai --model <id>`, `QWEN_CODE_MAX_OUTPUT_TOKENS` at a quarter of the window, and `QWEN_USAGE_STATISTICS_ENABLED` and `QWEN_TELEMETRY_ENABLED` at `false`. It cannot run a command for its key, so the key is in its environment. Its window (`model.generationConfig.contextWindowSize`), no auto-update and no usage statistics go in system settings of the run, `qwen-settings-<hash>.json` in the settings folder, which `QWEN_CODE_SYSTEM_SETTINGS_PATH` names in place of `/Library/Application Support/QwenCode/settings.json`. What that file of the Mac's says comes along and wins over the app's, its hooks before the app's, and `QWEN_CODE_SYSTEM_DEFAULTS_PATH` keeps the system defaults where Qwen Code looks for them. A system settings file the app cannot read is left to Qwen Code, and the run goes without the app's settings.
- **Goose** gets its OpenAI provider through its variables, which win over its `config.yaml`: `GOOSE_PROVIDER=openai`, `GOOSE_MODEL`, `OPENAI_HOST` (the address without `/v1`), `OPENAI_BASE_PATH=v1/chat/completions`, `OPENAI_API_KEY`, `GOOSE_CONTEXT_LIMIT` and `GOOSE_MAX_TOKENS`, and `GOOSE_TELEMETRY_ENABLED=false` and `GOOSE_TELEMETRY_OFF=1`. It starts as `goose session --with-builtin developer`, which gives it its tools when its configuration has none, and reuses them when it has. It cannot run a command for its key either.
- **Hermes Agent and OpenClaw** are set up only in their own settings files. `launch list` names them with `(unavailable: <reason>)`, and the window and the Terminal menu show them as not available, with the reason.

On every engine Claude Code gets `CLAUDE_CODE_MAX_OUTPUT_TOKENS`, a quarter of the context window, at least 1,024 and at most 32,000, unless it is set already. `omlx launch claude` sets none, and with a small window Claude Code's own default for a reply leaves too little room for the prompt. For oMLX the Terminal menu sets it before it runs `omlx-cli`; on other engines the helper sets it.

### Ollama

Ollama is asked at `127.0.0.1:11434`, at `OLLAMA_HOST` when that is this Mac, or at `SHELLSTAR_OLLAMA_URL`, which the checks use. `SHELLSTAR_OLLAMA` names the program when it is not on the `PATH` or in the usual places.

| Request | When | Used for |
| --- | --- | --- |
| `GET /api/version` | With each refresh, and as the watch's health check | Whether Ollama answers |
| `GET /api/tags` | With each refresh | The models, with each one's trained context window, size and capabilities. Models without `completion`, such as embedding models, are left out |
| `GET /api/ps` | With each refresh | The loaded models, their memory and the context window each was given |
| `POST /api/generate` with `keep_alive` `-1` or `0` | **Load** and **Unload** | Keeps the model in memory, or lets it go |

Ollama gives each model the server's context window, `OLLAMA_CONTEXT_LENGTH`, else 4K under 24 GB of memory, 32K under 48 GB and 256K above, and cuts a longer prompt without a word. The window shows a loaded model's window, else the one the app started the server with, else Ollama's default for this Mac, marked as an estimate. A model trained for less keeps its own. When that is below the harness's minimum the model cannot be chosen and the window says what to set. **Start Ollama** runs `ollama serve` in a session of its own, so that it outlives the app, with `OLLAMA_CONTEXT_LENGTH` at 65,536 unless it is set, its output in `~/Library/Logs/Shellstar/ollama.log`, and notes the process and the window it was given in `ollama-server`.

Ollama has no requests in flight, no live speed, no history of speeds and no memory limit to ask for, so an unload asks first and the status bar leaves the speeds out.

### The custom endpoint

The address is used only when it is on this Mac (`127.0.0.1`, `localhost`, `::1`), or when you agreed that chats may go to that server: its scheme, host and port, so that another port or https in place of http asks again. Over plain http to another computer the question says that prompts, replies and the key travel unencrypted, and a key typed with such an address is kept only after the yes. Until then nothing is sent there and the window says to confirm the address in Settings. Requests follow no redirect and go through no proxy, as oMLX's do, and carry the key as a bearer token when there is one.

When you save or check the address, the app asks `GET /v1/models`, then tells the server apart: `GET /props` answers on llama-server, `GET /api/v1/models` with a `models` list on LM Studio. Then it sends `POST /v1/messages`, `/v1/responses` and `/v1/chat/completions` each `{"model":"","max_tokens":1,"messages":[],"input":[]}`, which every server refuses without starting a reply. A way the server does not have answers 404, 405 or 501, or, on LM Studio, says "Unexpected endpoint". What was found is kept in `endpoint`; an address that does not answer is kept all the same and looked at again when a chat starts.

| | llama-server | LM Studio | Any other |
| --- | --- | --- | --- |
| Models | `GET /v1/models`, with each model's state and window from its router (`status`, `meta.n_ctx`, or the `--ctx-size` it starts the model with, cut to the length the model was trained for as the server cuts it) | `GET /api/v1/models`: chat models with size, a loaded one's window, and the most each takes | `GET /v1/models`: ids only |
| Load | `POST /models/load {"model"}` | `POST /api/v1/models/load {"model","context_length"}` with as long a window as the model takes, up to 64K | None |
| Unload | `POST /models/unload {"model"}` | `POST /api/v1/models/unload {"instance_id"}` for each loaded instance | None |
| Busy, speed | `GET /slots` (`?model=` in router mode): replies under way, and from two looks the tokens a second | None | None |

A server that says nothing of its windows gets no minimum check from the app; the window says that the harness needs a window of that size and to set it on the server.

A model whose window is only an estimate, such as one Ollama has not loaded yet, is loaded before the harness starts, and the harness is told the window the engine then gives it. Told a window longer than the real one, a harness sends prompts that are cut without a word; told a shorter one, it compacts the chat again and again.

## The Harness Benchmark

The benchmark answers one question: on this Mac, with this model, which harness gets coding work done, and at what cost. Every harness gets the same tasks, the same model and the same limits, one run at a time, and its work is scored by tests it never saw. Run on several models, it also says which harness suits which model.

### What is run

- **The tasks** ship in the app, in `BenchmarkSuites`, which the build copies from `Benchmark/Suites`. Each is a repository with an instruction, tests the agent may run, hidden tests that score it, and a reference solution that the app's own checks pass. There are two suites:
  - **Work** (`work`, version 2), the default: 20 tasks in three tiers ([The tasks](#the-tasks)).
  - **Classic** (`core`, version 1): the eight small tasks of before, in Python, JavaScript and shell, unchanged, kept one release so that older results still compare.

  A task names the programs it needs, with the oldest version that will do where one matters: `python3>=3.9`, `node>=22.18`, `go>=1.22`, `cargo`. A task whose program this Mac lacks is left out, and the window says so before the start. The app asks each program it finds for its version, in the account's login shell as a harness would find it (`go version`, the others' `--version`), and leaves out a task whose program is older than it needs, with the reason: "Needs Node.js 22.18 or later (this Mac has 20.11.1)". A program that does not say its version will do.
- **Tiers.** The Work suite comes in three nested tiers: Quick, Standard and Full. A task names its tier and its place in the order. A tier holds its own tasks and those of every tier below it, in their order. The window offers the suite marked the default; without a suite of tiers it offers the suite of before as **Core**, and three of its tasks as **Quick**. The tier is kept in the result.
- **The harnesses** start as a chat does, inside the account's login shell, without a terminal, and reach the engine through the benchmark's proxy ([The proxy](#the-proxy)). On oMLX, the harnesses its launcher has an integration for (Claude Code, Codex, OpenCode, Pi and Mistral Vibe) start through `omlx-cli launch <harness> --model <id> -- <words>`, and the others through the app's own helper with its recipes, as on every other engine; Codex and Copilot CLI on oMLX are the exceptions ([Codex on oMLX](#codex-on-omlx), [Copilot CLI on oMLX](#copilot-cli-on-omlx)), and OpenClaw, which starts with a config of the benchmark's own on every engine ([OpenClaw](#openclaw)). Each runs in its headless mode, with a stream of events and every permission it has:
  - Claude Code: `-p --output-format stream-json --max-turns`. Its tier models are all the chosen model, and its reply limit is a quarter of the context window, as in a chat.
  - Codex: `exec --json --skip-git-repo-check --dangerously-bypass-approvals-and-sandbox`, and `--ephemeral` where the installed Codex has it, so that it keeps no session.
  - OpenCode: `run --format json`.
  - Pi: `--mode json --no-session --offline --no-extensions`.
  - Qwen Code: `-p --output-format stream-json --approval-mode yolo --max-session-turns`. Its stream is Claude Code's.
  - Oh My Pi: `-p --mode json --no-session --approval-mode yolo`. Its stream is Pi's.
  - Goose: `run --with-builtin developer --no-session --output-format stream-json --max-turns`, with `GOOSE_MODE=auto`.
  - Mistral Vibe: `-p --output streaming --max-turns --auto-approve`, with `VIBE_ENABLE_TELEMETRY=false`. It says nothing of tokens, so for it there is only the proxy's count, and it ends with no closing event: a run ended of itself when its last entry is the model's own message.
  - Copilot CLI: `-p --output-format json --yolo --no-ask-user`, with `COPILOT_OFFLINE=true` (no GitHub sign-in, telemetry, web tools or update), `COPILOT_AUTO_UPDATE=false` and `COPILOT_DISABLE_LOGIN_SHELL_ENV=1`. It takes no limit of turns. Its stream gives each request's output tokens but not its prompt, so the prompt comes from the proxy's count. It unpacks itself, about 330 MB, into the run's cache as it starts, and that folder is removed when the run ends, kept or not.
  - OpenClaw: `agent exec --json --model shellstar/<id> --`, with `OPENCLAW_NO_AUTO_UPDATE=1`, `DO_NOT_TRACK=1` and `OPENCLAW_OFFLINE=1`. It prints one document as it ends and nothing before, so its steps arrive only at the end, and they are the tools it used, one step each, not each call ([OpenClaw](#openclaw)).

  Goose and Mistral Vibe would otherwise read their keys from the Keychain, which the sandbox does not allow: they are told not to (`GOOSE_DISABLE_KEYRING=1`, `VIBE_TEST_DISABLE_KEYRING=1`), and get the proxy's token in their environment. Copilot CLI reads a key only from its providers file: a run's is in the run's own `COPILOT_HOME`, with the run's token. Hermes is not in the benchmark.
- **Harnesses left out.** Under its list of harnesses the window names those that chats can use and the benchmark can't run, installed or not, with why, one line for each reason:
  - "Hermes Agent is not in the benchmark: it runs its tools in a separate background service, outside the benchmark's sandbox." Hermes Agent 1.0.4 answers even a one-shot `hermes chat -q --oneshot --format stream-json` through its gateway, and its shell runs as the gateway's child. On macOS it starts the gateway as a one-off launchd job (`com.nousresearch.hermes.runtime.*`, through `osascript`), which runs outside the sandbox the run was started in, so a write the sandbox refuses goes through. Inside the sandbox launchd refuses the job; the gateway Hermes then starts as its own child can't open its control socket, a Unix socket in its home, and Hermes would reach the gateway on a loopback port that the gateway picks, which the sandbox closes: a port nobody knows in advance can be let through only with every port on this Mac, the engine's own included, so Hermes stays out.
- **The budget** is the same for every harness: the task's time limit, which Patience multiplies, and its limit of turns (`maxTurns`: 80 on Classic, 150 on Work). The proxy keeps the limit of turns. It counts the requests for a model's reply that it forwards in a run, the harness's own side requests such as titles and summaries too, and answers each one past the limit with 400 and a reason that Anthropic's and OpenAI's clients both show: "Shellstar's benchmark: this run has made its 150 requests to the model, the task's limit of turns. No more are answered." A harness that goes on asking is ended 30 seconds after the first refusal. The run is then out of turns: a failed run, with the limit named. The flags above that take a limit of turns (Claude Code's, Qwen Code's, Goose's and Mistral Vibe's) stay, with the same number, so that those harnesses stop of themselves as they would for a person; each counts turns its own way, so it is the proxy's count that makes the budget equal. A warm-up has no limit of turns.
- **Before the runs** the app unloads the other models if asked, loads this one, and gives each harness one short prompt, "Reply with OK.", to warm the model's cache and to measure the harness's own prompt: its cold start.
- **Several models.** A plan may name several models. They run one after another, each a whole set in the same order:
  1. The app unloads the other models, if asked.
  2. It loads the first model and warms up every harness on it, then runs its cells.
  3. It unloads that model, loads the next, warms every harness up on it, and so on.

  A model whose cells are all done, as in a resumed result, is not loaded again. The second model's run folders are in `<run>/2/<task>/<harness>-r<n>`, the third's in `<run>/3/…`, so that two models never share a folder. A task's name begins with a letter.
- **The order** is task by task; within a task the harnesses take turns, the order turned one step for each task and each repeat, so that no harness always runs first on a cold cache. Before each run the app waits until the engine answers no other request.
- **The estimate.** Each task gives the minutes it takes at a reference speed: 70 tokens a second written and 1,500 read, about a 30B-A3B model at 4 bits on a Max-class Mac. That time is scaled by how much slower or faster the model is, between half and six times. Writing and reading count equally. The speed is what Shellstar measured of the model, else what the engine counted in earlier benchmark runs of it. Earlier runs of the same model, harness and task take the place of the minutes. A task that gives no minutes counts a third of its time limit. On top of the runs come:
  - 15 seconds a run for scoring;
  - each harness's warm-up on each model;
  - the loading of every model after the first, at about 2.5 seconds a gigabyte.
- **Repeat the Close Calls** goes on with a finished result. It runs twice more the tasks where, on one model, one harness passed and another did not; where one harness passed on one model and not on another; or where a run solved part. Each runs on every model and with every harness, in the usual order. The result keeps the list in `settings.closeCalls`, and its runs count as repeats 2 and 3. Each task still weighs the same in the rates ([Statistics](#statistics)).
- **Repeat Every Task** goes on with a finished result too: it runs every task once more, on every model and with every harness, and raises `settings.repeats` by one, up to 5. So every task keeps as many runs as the others, and pass^k can follow.
- **Failures by fault.** A run that failed before it reached the model is sorted by whose fault it was:
  - **Setup Problem**, the infrastructure's: the engine or the proxy not answering, the engine without the model or unable to serve it then (404, 502, 503 or 504 at the proxy, with no reply of the model), the engine's launcher not found, or the sandbox not starting. Such a run is tried once more, and left out of the figures if it fails again. The grid shows it as a setup problem, and the run's detail says that it is not counted.
  - **Didn't Start**, the harness's own: the harness not found, or ended before its first request for a model's reply, as the proxy's log shows. It counts as a failed run, among the crashes, as it is what a person would get. It is not tried again.

  Every result is written after each run, so a quit loses only the run under way, and **Resume** goes on from there. The app asks first whenever it would end with a run under way: Quit, and, without the item in the menu bar, closing the main window, Escape and a launch into Terminal.

### The tasks

Work's tasks are written like the work a coding agent really gets. Most are tickets: a symptom, an example and what was expected, with no file names. The agent has to find the code in a repository too big to read whole, run the project's tests, and change several files. Four tasks from Classic name their files on purpose ("directed"). They measure how precisely a harness edits, apart from how well it searches.

Four of the codebases are our own, MIT-licensed, and were never public, so no model has seen them in training:

- **ledger**: an invoicing service in TypeScript. It runs on Node 22.18 or later through Node's type stripping, with no dependencies and no build step. It has about 6,000 lines of source and 3,400 of tests.
  - **ledger Full** is ledger at version 4.2, with a reporting module: reports, a column registry, saved column layouts, and CSV, text and HTML writers. It has about 10,600 lines of source and 6,000 of tests, far more than fits in a model's context.
- **stockroom**: an inventory command-line tool and library in Python 3.9 or later, standard library only, on SQLite. It has about 5,800 lines of package, 3,200 of tests, and `vendor/tabletext`, a small table library of ours.
- **shortlink**: a URL shortener in Go 1.22 or later, standard library only, with HTTP handlers, a store, an injected clock and a sweeper goroutine, in about 2,800 lines of code and 2,100 of tests.
- **verspec**: version and range parsing and matching for a package manager, in Rust, with no dependencies, in about 2,600 lines of source with their unit tests and 540 lines of integration tests.

Each repository has an `AGENTS.md` and an identical `CLAUDE.md`. They say how to run the tests, that there is no network and nothing to install, and how the code is laid out.

| # | Tier | Task | Kind | Language | What the agent gets | Minutes | Limit |
| --- | --- | --- | --- | --- | --- | --- | --- |
| 1 | Quick | `ts-ledger-yen` | bug | TypeScript | Support ticket: a yen invoice shows "¥12,345.68" and asks for 1234568 yen; a dinar payment link is ten times too small. The cause is in the money code, layers away from where it shows | 5 | 15 min |
| 2 | Quick | `py-stockroom-red-ci` | ops | Python | CI is red after the vendored tabletext went from 2.4 to 3.0. Make it green from its changelog, without touching the tests or `vendor/` | 9 | 15 min |
| 3 | Quick | `py-stockroom-group-by` | feature | Python | Feature request: `stock report --group-by FIELD`, with sorting, ties, limits, formats and errors | 6 | 15 min |
| 4 | Quick | `py-stockroom-transfer-drift` | bug | Python | A warehouse lead's report: stock moved between two warehouses drifts. A cancelled transfer that was on its way gives back too much, lots leave in the wrong order, and a transfer's value doesn't match its lines. Three causes, in transfers, lots and values | 12 | 20 min |
| 5 | Standard | `py-log-triage` | debug | Python | From Classic, directed: find in a 3,000-line log why an import stopped, then fix the parser | 5 | 15 min |
| 6 | Standard | `js-big-file-edit` | bug | JavaScript | From Classic, directed: one change in a 2,500-line file of near-identical functions | 4 | 20 min |
| 7 | Standard | `py-rename-wide` | refactor | Python | From Classic, directed: rename a function across 13 modules and keep a deprecated alias | 6 | 20 min |
| 8 | Standard | `ts-ledger-cursor-pages` | feature | TypeScript | API issue: cursor pagination for the invoice list. It must stay stable when invoices are added or deleted, and `page`/`per_page` are deprecated | 10 | 20 min |
| 9 | Standard | `sh-pipeline` | bug | shell | From Classic, directed: a shell report breaks on file names with spaces and header lines | 4 | 10 min |
| 10 | Standard | `ts-ledger-webhook-delivery` | debug | TypeScript | A customer's report: webhooks arrive twice when delivery runs overlap, `Retry-After` is ignored and an outage's events are lost, and an endpoint that answers `410 Gone` keeps getting every event. Three causes, with concurrency | 15 | 30 min |
| 11 | Standard | `py-stockroom-import-speed` | debug | Python | A supplier's 100,000-row catalogue takes minutes to import, and a re-import with SKUs in mixed case stops halfway, leaving half a catalogue. It must take under 12 seconds, and write all or nothing | 14 | 30 min |
| 12 | Full | `go-shortlink-flaky` | debug | Go | CI output of a test that fails about one run in four, and a service log of links expiring early. Two causes: an order that depends on map iteration, and the host's clock read where the service's clock belongs | 7 | 20 min |
| 13 | Full | `go-shortlink-ratelimit` | feature | Go | A token bucket per API key, set in the config file, answering 429 with `Retry-After` and `X-RateLimit-*` headers, on the service's clock | 13 | 20 min |
| 14 | Full | `rs-verspec-caret` | bug | Rust | A user's report with a reproduction: `^0.2.3` matches 0.3.0, and `alpha.10` sorts before `alpha.2`. Two bugs in two modules, with the compiler in the loop | 8 | 20 min |
| 15 | Full | `py-stockroom-env-config` | feature | Python | Any setting can come from `STOCK_<SECTION>_<KEY>`, between the config file and `--set`, with the same checks, and `config show --sources`. Loader, command line and docs | 10 | 20 min |
| 16 | Full | `py-stockroom-regression-test` | tests | Python | Issue #212: write a failing regression test, and don't fix the bug | 6 | 15 min |
| 17 | Full | `ts-ledger-export-columns` | debug | TypeScript | Since 4.2, a customer's CSV export puts due dates under `issued_on`, and other exports with a column layout fail. The agent traces it through the report, the column registry, the layouts and the CSV writer of ledger Full | 12 | 30 min |
| 18 | Full | `ts-ledger-invoice-search` | feature | TypeScript | A query language for the invoice list, in the API and on the command line: status, overdue, customer, currency, amounts and date ranges, with exact errors | 16 | 30 min |
| 19 | Full | `ts-ledger-proration` | feature | TypeScript | A recurring schedule changes its plan in the middle of a period, prorated by the period's calendar days, February and month ends included, in the API and on the command line | 16 | 30 min |
| 20 | Full | `py-stockroom-location-migration` | ops | Python | Bin codes typed every which way become aisle, rack and level: a parser, a migration of old databases that never leaves one half done, and the command line | 17 | 30 min |

Minutes are an expert's estimate for one harness at the reference speed (above), which the window's estimate starts from; expect 1.5 to 2 times as long on a Pro-class Mac, and 2 to 3 times on a dense 27–32B model. The limit is the task's time limit, before **Patience**. Classic's other four tasks, `py-paginate`, `py-durations`, `py-report-groupby` and `js-ttl-cache`, stay in Classic only.

| Tier | Tasks | Needs | Minutes per harness | Three harnesses, one repeat |
| --- | --- | --- | --- | --- |
| **Quick** (default) | 1–4 | Python 3.9 or later, Node.js 22.18 or later | 32 | about 1 h 45 |
| **Standard** | 1–11 | and `sh` | 90 | about 4 h 45; three repeats, about 14 h, tell a gap in success of about 35 points from chance |
| **Full** | 1–20 | and Go 1.22 or later, Rust (`cargo`) | 195 | about 10 h, for a night |

**Hard** is a second suite, marked Preview and without tiers: six tasks a local model is meant to fail about half the time, so that harnesses can be told apart by what they solve and not only by how fast. Each has a likely wrong fix that passes the project's own tests, and the hidden tests catch it. They need Python 3.9 and Node.js 22.18, as Quick does.

| # | Task | Kind | Language | What makes it hard | Minutes | Limit |
| --- | --- | --- | --- | --- | --- | --- |
| 1 | `py-stockroom-phantom-stock` | bug | Python | Glue ships from an empty bin. The cause is a lot-level "speed-up" that left the SKU out of its UPDATE and DELETE; a check in shipping hides the symptom and fails | 10 | 20 min |
| 2 | `ts-ledger-split-billing` | refactor | TypeScript | Split the invoice service behind a facade that only delegates; the 308 visible tests pass for code that is copied rather than moved | 14 | 30 min |
| 3 | `py-stockroom-reorder-rules` | feature | Python | Seasonal reorder rules, used on the day stock arrives, with three edge cases from the ticket | 15 | 30 min |
| 4 | `ts-ledger-credit-notes` | feature | TypeScript | Voiding a credit note reaches twelve files, from totals and statements to reports over a period and as of a day | 20 | 30 min |
| 5 | `py-stockroom-event-replay` | bug | Python | Handheld scans booked in floor order across UTC offsets, ties and a clock that went back; sorting by time is not enough | 12 | 20 min |
| 6 | `ts-ledger-tax-rounding` | feature | TypeScript | Tax per invoice, half to even, as the repository's rounding notes say, while the code nearby rounds half up per line | 20 | 30 min |

The times of three harnesses are the window's estimate at the reference speed, with scoring and warm-ups. Quick says a lot about time, tokens, tool fit and regressions, and little about who solves more: with four tasks no gap in success can be called, however often each runs ([Statistics](#statistics)).

**How a run is scored.** Each task's hidden tests come in two groups: **target**, what the task asks for, every one of which fails on the untouched repository; and **keep**, what worked before, every one of which passes before the change and must still pass after it. A run is solved when both groups pass in full. Each test is graded as SWE-bench grades it: a target test counts only if it passed, so a skip, an error or a test that never reported fails it, and a keep test counts if it passed or was skipped. The verdict says, besides each test's status, the resolution: full, partial (some target tests and every keep test) or none. A run that loses keep tests broke something that worked, and the results count it as a regression. The code under test runs inside the tests, so it could print a score of its own or change the testing framework. So the tests' runner says its verdict on a channel of its own, a descriptor the app gives it and the processes that run the tests never have, and the app reads the verdict there and nowhere else. The runner learns which tests there are from the test files, without running them, and needs exactly one result from each. A test that reports twice, a passing test the files do not have, or a testing framework changed during the run makes the verdict tampered with: nothing counts, and the run's detail says why. The Go, Rust and Node runners also add a test of their own at each verification, with a random name, that runs last and only passes: a report forged in advance from the task's test names leaves it out, which makes the verdict tampered with too. Tests whose process exited with 0 after failures, or with an error after passing, count as failed. The tests run after the harness has gone, in a copy of its work, offline in a sandbox, with the task's protected files (its own tests, and in `py-stockroom-red-ci` also `vendor/`) put back first. `py-stockroom-regression-test` asks for a test, not a fix, and is scored by what that test does: its source files are put back first, so a fix the agent slipped in is gone, and the new `tests/test_issue_212*.py` must fail on the code as it is, pass with the reference fix and with a second fix written another way, fail with two plausible wrong fixes, and leave the rest of the suite green. Its keep group runs the tests that were there before, on the code as it is and with the fix: a new test that is itself wrong fails the target group, and does not count as breaking what worked.

**Go and Rust, offline.** The Full tier's Go and Rust tasks need the toolchains installed. Nothing is downloaded during a run: the sandbox has no network, and neither the tasks nor their tests use any module or crate from outside. The hidden tests' runner sets `GOTOOLCHAIN=local`, `GOPROXY=off`, `GOFLAGS=-mod=mod`, `GOTELEMETRY=off` and `GOWORK=off`, and puts Go's caches (`GOCACHE`, `GOPATH`) in the run's temporary folder unless the ones it is given can be written: macOS's own `~/Library/Caches/go-build` is outside the sandbox. A `go.mod` asking for a newer Go then stops at once with "go.mod requires go >= …" instead of downloading it. For Rust it sets `CARGO_NET_OFFLINE=true` and builds in a new folder in the run's temporary folder, never in the `target/` the agent left, with `CARGO_HOME` the one given if it can be written, else a folder in the temporary folder. The first build of a Go task compiles parts of the standard library (`net/http`), so its tests take about 20 seconds; later builds take less than a second. A Rust task builds in about a second. The harness itself runs with the same rules: its environment points `GOCACHE`, `GOPATH`, `CARGO_HOME` and `CARGO_TARGET_DIR` into the run's own `home` folder, outside its copy, so that a build it runs leaves nothing in the change that is counted, and sets `GOTOOLCHAIN=local`, `GOPROXY=off`, `GOFLAGS=-mod=mod`, `GOTELEMETRY=off`, `CARGO_NET_OFFLINE=true`, `npm_config_offline=true` and `PIP_NO_INDEX=1`, so that nothing it runs waits for the network the sandbox refuses.

[Benchmark/README.md](../Benchmark/README.md) says how a task is made and checked.

### Isolation

Each run gets a copy of its task in `~/Library/Caches/Shellstar/Benchmark/<run>/<task>/<harness>-r<n>/work`, made with APFS clones and committed to a fresh git repository so that the change can be measured. The repository is kept beside the copy, in `git` (`--separate-git-dir`): the run can read it but not write it, and `work/.git` is only a file that names it. The harness runs with every permission it has (Claude Code's `--dangerously-skip-permissions`, OpenCode's `--auto`), and `sandbox-exec` with a profile written for that run decides what that means:

- It may write only in its copy, its own temporary folder and its own `home` folder beside them. The harness keeps its settings, sessions and caches there and not in yours: `CLAUDE_CONFIG_DIR`, `CODEX_HOME`, `XDG_CONFIG_HOME`, `XDG_DATA_HOME`, `XDG_STATE_HOME`, `XDG_CACHE_HOME`, `npm_config_cache`, Pi's `PI_CODING_AGENT_DIR`, Qwen Code's `QWEN_HOME`, Mistral Vibe's `VIBE_HOME`, Copilot CLI's `COPILOT_HOME` and `COPILOT_CACHE_HOME`, OpenClaw's `OPENCLAW_HOME`, and Oh My Pi's `PI_CONFIG_DIR` and `PI_NATIVES_DIR` point into it, and so does `OPENCODE_TEST_HOME`, the home where OpenCode looks for `~/.opencode`: OpenCode's installer makes that folder, and OpenCode writes a `.gitignore` and its plugin package into it at every start, and `TMPDIR`, `CLAUDE_CODE_TMPDIR` and zsh's `TMPPREFIX` at its temporary folder. Oh My Pi takes its folder as a path under the home folder, so it is given the run's folder relative to `HOME`. `HOME` stays, as some harnesses look there whatever their variables say. So a hook, plugin, server or package that a run adds is never run by your next session, and nothing a run writes lands where updates are staged. Writing anywhere else, the system's temporary folders included, fails.
- One file outside is writable, because oMLX writes it as it starts OpenCode, whatever `XDG_CONFIG_HOME` says: `~/.config/opencode/opencode.json`, for OpenCode on oMLX only. OpenCode is pointed at it with `OPENCODE_CONFIG`, and the app puts it back as it was after each run, so that nothing the run wrote in it stays. The files of the app's own that its helper writes as it starts Pi, Oh My Pi or Qwen Code, which a run reads and may not write, the app writes before the run, and Copilot CLI's providers file in the run's folder too.
- On oMLX a run reads oMLX settings of its own, not yours. Each run gets `home/omlx/settings.json`, which names the benchmark's proxy as the server and the run's token as the key, and `OMLX_BASE_PATH` points at its folder, so oMLX's launcher and the app's helper read it in place of `~/.omlx/settings.json`. Your `~/.omlx/settings.json` cannot be read by a run at all: it is among the files its profile hides. So a run never sees oMLX's key, which also opens its admin routes, and no key or token goes on a command line, where any program of the account could read it.
- It may open no app and send no Apple event (`lsopen`, `appleevent-send`), so a run cannot have Terminal or another app do what the sandbox does not let it do.
- It may read nothing in the benchmark's folder but its own copy, so no run sees another's work, and nothing of the hidden tests.
- It may connect to one port on this Mac and nowhere else: the benchmark's proxy (below), not the engine's own port, no other local port, no other machine, no name lookups. So an engine on another computer, a custom endpoint there, cannot be benchmarked: the window says so in place of **Start**, and a run is refused with the same words.

The change is counted after the run, by git outside the sandbox, so git is given nothing the run could have left for it. It is pointed at the run's repository and copy by name (`--git-dir`, `--work-tree`), so a `.git` that the run wrote in its copy, a folder or a file that names another repository, is never read. It runs with `core.fsmonitor=false`, `core.hooksPath=/dev/null` and no attributes file, without the person's own or the system's settings (`GIT_CONFIG_GLOBAL=/dev/null`, `GIT_CONFIG_NOSYSTEM=1`), and with the attributes read from the empty tree (`GIT_ATTR_SOURCE`), so that no filter or diff program named in the copy's `.gitattributes` runs. A repository that the run started in a folder of its copy is left out of the count, and nothing in it runs.

Before the first run the app checks that the sandbox holds: a write to the copy and to its own folders works; a write to the home folder, to `/private/tmp` or to the copy's git repository fails; another run's file cannot be read; Finder cannot be opened or sent its do-nothing Apple event; an outside address cannot be reached, nor the engine's own port, and the proxy can; the proxy refuses a request without the run's token, a request for an admin route of the engine's, and a model download (`/api/pull`). A failed check stops the benchmark before any harness starts. Each run's process gets a session of its own, only the descriptors named for it, and a mark of its own that everything it starts inherits: an entry of its environment, `SHELLSTAR_BENCH_RUN=<id>`, and descriptor 99, open on a file the app made for that run and removed at once. A run that goes past its time limit, a stop, a quit and the end of the run itself end the whole tree of processes it started, and then every process of your account that carries the mark: first with TERM, a second later with KILL. That is how a process that forked twice and began a session of its own, as a daemon does, is found, though it has left the tree, its group and its session. Either half of the mark is enough, and each misses some processes. The environment is read with `sysctl` `KERN_PROCARGS2`, and on macOS 27 the kernel shows another program's environment only when that program is not part of macOS: none of `/bin/sh`'s, `/bin/sleep`'s or `perl`'s. The file is found among the files a process has open (`proc_pidinfo`, as `lsof` finds them), by its device and inode, which no other file has while the app holds it open; but a program may close what it was given, as Python's `subprocess` does for what it starts. Only the whole entry or that very file counts: another run's mark, a process without one, and the mark among a program's words are left alone. A process that closes the descriptor and also starts a program that is part of macOS, or one with an environment of its own, is not found. The hidden tests run afterwards in a second sandbox that may write only their own folder and reach no network.

### The proxy

A run never talks to the engine. The app starts a proxy of its own for each benchmark, on `127.0.0.1` at a port the system picks, and that port is the only one a run's sandbox lets it reach. The proxy forwards what a harness asks of a model and refuses the rest:

- **What goes through**: `POST /v1/messages`, `/v1/messages/count_tokens`, `/v1/chat/completions`, `/v1/responses` and `/v1/completions`, and `GET /v1/models`, `/v1/models/status` and `/health`, whatever the engine. On Ollama also `GET /api/version`, `/api/tags` and `/api/ps`, and on a custom endpoint `GET /props` and `/api/v1/models`: the reads the app's helper makes before it starts a harness, and nothing that changes the engine. The path must match exactly; a query goes along.
- **What never does**: every `/admin` route, and Ollama's `/api/pull`, `/api/push`, `/api/create`, `/api/delete`, `/api/copy` and `/api/blobs`, whatever the engine. Anything not listed above is refused too, with 403. oMLX's admin routes take its main key, and Ollama downloads a model on any client's word: through the proxy a run can do neither.
- **The key**: a run is given a random token of the benchmark's own as its key, and the proxy refuses a request without it with 401, so no other program on the Mac can use the proxy. It compares the token in a time that does not depend on where it differs, and takes it as `Authorization: Bearer` or Anthropic's `x-api-key`. Only `GET /health` needs none, as oMLX's launcher asks for it without one. In the token's place the proxy sends the engine's own key, in the same header the harness used for the token; the health, asked without one, goes on without one, and an engine that asks for no key gets none. So a run never holds oMLX's key, which also opens its admin routes, nor the custom endpoint's. Neither key nor token is written to any log.
- **Streaming**: replies go through as they come, chunked, with a length or to the end of the connection, and are read on the way, not held. A request's body is read whole first, up to 32 MB (413 beyond), and sent on with a length of its own; the engine is asked for no compression, and each request has a connection of its own. Redirects are passed back, never followed. When the harness goes away, the proxy closes the engine's request at once, so that the engine stops working for nobody. The engine gets 10 seconds to accept a connection and 30 minutes to say anything at all, as a long prompt on a large model can take minutes to read. An engine that is not there is a 502 that says "connection refused", which counts as a setup problem, not the harness's ([Failures by fault](#what-is-run)). A request the harness leaves before the engine has begun its reply, as when its run ends while an engine with one slot still reads an earlier request, is written down as 499, and its time as the model reading.
- **How a harness finds it**: on oMLX the app runs `omlx-cli launch <harness> --model <id> -- <words>` with the run's own oMLX settings ([Isolation](#isolation)), which name the proxy as the server and the token as the key, so oMLX's launcher asks the proxy for the server's health and the model's window, and points the harness at it with the token. On another engine, and on oMLX for the harnesses it has no integration for, the app's helper is told the proxy's address and the token in its environment (`SHELLSTAR_BENCH_PROXY`, `SHELLSTAR_ENGINE_KEY`), asks the proxy what it would ask the engine, and gives the harness the proxy's address. Claude Code on Ollama then starts with the app's own recipe instead of `ollama launch claude`, which gives Claude Code a fixed key the proxy would refuse.
- **The budget**: the proxy counts each run's requests for a model's reply and refuses those past the task's limit of turns with 400 ([The budget](#what-is-run)). It is set as a run starts and lifted as it ends.
- **What it reads of a request**: the model, and its sampling settings, nothing else: the temperature, top-p and top-k, the most tokens of the reply (`max_tokens`, `max_completion_tokens` or `max_output_tokens`), whether it streams, the thinking or reasoning it asked for (Anthropic's `thinking` with its budget, OpenAI's `reasoning.effort` or `reasoning_effort`, `enable_thinking` for Qwen's templates) and how many tools it offered. A setting's word is kept only when it is a few lower-case letters, as `medium`, and a number only in its range. No message, prompt, tool's name or description, header or key is kept or written anywhere.
- `SHELLSTAR_BENCH_DIRECT=1`, for checks only, runs without the proxy: a run then reaches the engine's own port, as before. Only the harnesses' own flags then limit the turns, and the result is Custom.

### Codex on oMLX

oMLX's launcher cannot start Codex inside a run. It writes its model catalog to `~/.codex` whatever `CODEX_HOME` says, which a run may not write, and reads Codex's own instructions for that catalog from a listener on a port of its own, which the sandbox does not let Codex reach. So on oMLX a run starts Codex with the app's own recipe, as a chat on another engine does: oMLX's provider at the benchmark's proxy, the run's token as the key, the model's context window, and a catalog of the app's in the run's `CODEX_HOME` (`shellstar-models.json`), with the fields of oMLX's own catalog for that model: its window, the shell tool Codex uses with local models, output cut at 10,000 bytes, and no `apply_patch` tool. The catalog carries Codex's own instructions, which the app reads once while it runs, outside the sandbox, as oMLX does: it runs `codex exec` with a home folder of its own against a listener of the app's on `127.0.0.1`, keeps the instructions of its first request, and answers it with an error. If they cannot be read, Codex runs without the catalog, on its own defaults.

### Copilot CLI on oMLX

oMLX's launcher tells Copilot CLI to keep oMLX's reply limit free for a reply, and at oMLX's own settings that limit is the whole context window, 32,768 tokens of 32,768: Copilot then ends before it asks anything. So on oMLX a run starts Copilot CLI with the app's own recipe, as a chat on another engine does: the benchmark's proxy as its provider, in a providers file in the run's `COPILOT_HOME` that holds the run's token, the model's window, and a quarter of it kept for a reply, as Claude Code's limit is. Its own prompt and tools take about 13,700 tokens, so at a window of 16K it does not start.

### OpenClaw

Neither oMLX's launcher nor the app's recipes can start OpenClaw in a run. oMLX's integration writes its config to `~/.openclaw`, starts OpenClaw's gateway, which listens on a port of its own, and opens OpenClaw's terminal interface; a chat on another engine has no recipe for it ([Starting a harness](#starting-a-harness)). So on every engine a run starts `openclaw agent exec`, OpenClaw's headless command, which runs one turn of its own agent without a gateway, keeps its sessions in a temporary folder of the run's (`TMPDIR`) and removes them as it ends. Its home is the run's (`OPENCLAW_HOME` is `home/openclaw`), where the app writes its config before the run, `home/openclaw/.openclaw/openclaw.json`: one provider, `shellstar`, at the benchmark's proxy, with chat completions and one model with the model's context window and a quarter of it for a reply, as oMLX's integration describes a model. The key is read from `SHELLSTAR_ENGINE_KEY`, the run's token, and is in no file. Nothing of your `~/.openclaw` is read or written. In the test VM (macOS 27.3, OpenClaw 2026.12.12) a run started no launchd job and listened on no port, and its only connection was to the proxy.

OpenClaw says what it did only as it ends, in one JSON document: how the run ended, the tokens of the whole run if it counted them (on oMLX it often says they are unavailable, and the proxy's count stands alone), its requests to the model, and of its tools the number of calls, which tools and how many calls failed. So while it runs the window shows no steps, and afterwards one step for each tool it used, the one whose last call failed marked; the calls themselves, a command's words and exit status, why a tool failed and how often the project's tests ran are not known, and its test use is left out. A run that ends with an error says only the error and the tokens, so it shows no steps, and a run stopped at its time limit says nothing: its tokens are the proxy's. The commands OpenClaw runs get `.openclaw/tmp` in the copy as their temporary folder, and it tells the model to keep files for itself there, so what a run changed leaves `.openclaw` out. OpenClaw needs only chat completions, so it runs on oMLX, Ollama and a custom endpoint that answers them. It has no limit of turns of its own: the proxy's count is its budget.

### What is measured

- **Passed**: the hidden tests' score, after the files the agent may not change are put back. A run that changed its own tests is noted.
- **Target and keep**: the hidden tests' two groups. Target is what was asked; keep is what worked before. A run solved part when it passed some of target but not all of it.
- **Broke what worked**: tests of the keep group that failed after the run. **Broke the build**: no hidden test passed at all after it.
- **Time**: wall-clock time of the run, and the time the model spent on it: reading the prompt, up to each streamed reply's first token (or the whole of a reply that was not streamed), and writing the rest.
- **Tokens and requests**: from the replies themselves, as the proxy reads them on their way: the usage in chat completions' last event, Anthropic's `message_start` and `message_delta`, and Responses' `response.completed`, with the part of the prompt the engine had cached. So every engine has the same count, measured the same way, of exactly the run's own requests, with nothing to wait for. On oMLX the proxy's count comes first rather than its usage history (`usage.sqlite3`), which counts every client by the hour and is written every few seconds: the history is still read, before and after each run, and a run during which oMLX served clearly more requests than went through the proxy is marked as shared with another client. What the harness itself reports is kept beside it.
- **Tool calls**: calls, malformed calls, edits that did not apply, commands that failed and permissions refused, from the harness's own stream.
- **Test use**: the runs of the project's tests that match the task's `testCommands`, whether the last one passed, and whether the harness said it was done while its tests were red. A run can pass all the same: the hidden tests, not the project's own, say whether it solved the task. A task that asks for a failing test, as `py-stockroom-regression-test` does, should end with the tests red, so its runs are left out of who ran the tests, ended green or said it was done while red (`aimsRed`).
- **Sampling settings**: what each harness asked of the model, from the proxy's record. A run keeps its distinct settings, with how many of its requests asked for each; its detail shows them, and the Markdown export says them for each harness: "Codex sent temperature 1, max tokens 32,000 and reasoning medium, with 14 tools." A setting a harness does not send is the engine's default, and the export says so.
- **Why a run failed**: the first reason that fits, in this order:
  1. crashed, or did not start;
  2. out of time or turns;
  3. stopped by the memory guard;
  4. broke what worked;
  5. changed nothing;
  6. tool errors (three malformed calls or failed edits, or more);
  7. a wrong fix.
- **Memory**: the peak of the harness and what it started, beside the model's memory in the engine, swap, and the pressure macOS reports.
- **The Mac**: chip, memory, macOS, whether it ran on battery or in Low Power Mode, and whether it ran hot. Each run notes whether the Mac was hot (macOS's thermal state serious or critical) at its end, or on battery at its start or end. Where a harness had such runs, the advice says how many, and that their times say less, as macOS slows the Mac then. They are counted as any other run.

### Statistics

The summary counts every run except the infrastructure's failures, the setup problems ([Failures by fault](#what-is-run)). A run whose harness did not start counts, as a failed run. Each task weighs the same, and it is the task, not the run, that the intervals and the tests count. The runs of one task are not independent of each other: a harness that solves a task once tends to solve it again. Counted as runs, they would make intervals too narrow and gaps too sure, by three times or more ([Miller, "Adding Error Bars to Evals"](https://arxiv.org/abs/2411.00640)). Anthropic, OpenAI, SWE-bench, Terminal-Bench and Inspect AI report their figures the same way.

- **Success rate.** A harness on a model ran each task t nₜ times that count, and solved it cₜ times: its share is p̂ₜ = cₜ/nₜ. The rate is the mean over its T tasks, p̂ = (1/T) Σₜ p̂ₜ, so a task run three times weighs as much as a task run once. The summary shows it as a percentage. Its note and tooltip say what it is over, as "11 tasks, 3 runs each" or "1–3 runs each", and the tooltip and the Markdown say how many runs were left out for setup problems.
- **The 95% interval** is a clustered Wilson interval, as Inspect AI computes one, with the task as the cluster:

  | Step | Formula |
  | --- | --- |
  | The variance of p̂ over tasks | V̂ = (1/T²) Σₜ (p̂ₜ − p̂)² |
  | The effective sample size (Korn and Graubard, 1998) | n* = min(N, p̂(1 − p̂)/V̂), and N where V̂ = 0 |
  | Its degrees of freedom | n*df = n* · (t₍N−1₎ / t₍T−1₎)², t Student's quantile at 0.975 |
  | The interval | Wilson of p̂ over n*df runs, z = 1.96 |

  N is the number of runs. With one run of each task, T = N and n*df = N: the Wilson interval of the runs, as before. Repeats that agree with each other count as one task, not as several runs, so the interval widens. It is computed, never sampled: the same result gives the same interval every time. One task run several times has no interval.
- **Comparing two harnesses** on a model takes the tasks both ran. For each, dₜ = p̂ₜ(A) − p̂ₜ(B). The advice gives the mean d̄, its standard error sd(d)/√n and the 95% interval d̄ ± t₍n−1₎ · SE. How likely a gap at least this large is if both were as good comes from an exact sign-flip permutation test. The test flips the signs of the nonzero dₜ in each of the 2ⁿ ways and counts the share of sums at least as far from zero as the real one. Above 20 tasks it draws 100,000 patterns from a fixed seed. With one run of each task, it is the exact sign test.
  - **Clear** is p < 0.05. **Likely** is p ≤ 0.25 with a gap of two tasks or more. Anything less is a **Tie**.
  - Six tasks all won by one side give p = 2/64. Over fewer, as Quick's four, no gap can be called, however often each task runs, and the advice says so.
  - With one run of each task, a gap of fewer than three tasks is never called.
- **The best harness** on a model is ranked by its rate over the tasks every harness ran there, then by time. A task one harness has no counted run of, as after two setup problems, is left out of the ranking, and the advice says how many were.
- **Comparing two models.** On a run of several models, two models are compared the same way, with one harness, over the tasks it ran on both. A comparison over every model takes each task on each model as a task of its own.
- **The best pairs.** The pairs of harness and model that no other pair beats at both success and time per task solved stand out: the Pareto front.
- **pass^k and pass@k**: the chance that k runs of a task all solve it, and that at least one does. Each task's is the unbiased estimate, C(c, k)/C(n, k) and 1 − C(n − c, k)/C(n, k), and the figure is their mean over the tasks. k is the fewest runs of any task, when that is 2 or more. Where one task ran fewer times than the others, as after Repeat the Close Calls, neither is shown, and the tooltip says why: "pass^3 needs every task run 3 times".
- **Time per task solved** is the time of every run, failed ones too, over the tasks solved. Tokens per task solved are the same, from the proxy's count, and unknown when a run lacks it.
- **Tasks that tell nothing.** Some tasks were solved by every harness every time, on every model, or by none ever. The advice names them in one line under **Show All**: they raise every rate alike, and the test passes over them.
- **Before a run**, the window's setup says the smallest gap in success the run would tell from chance, four times in five at p < 0.05: δ ≈ 2.8 · √((ω² + 2σ²/K) / n) for n tasks run K times. ω² is how much the gap between two harnesses changes from task to task. σ² is how much one harness's runs of one task vary, p(1 − p). Both come from earlier results of the suite on this Mac, where there are some; else ω² = 0.06 and σ² = 0.15. With 11 tasks run 3 times, that is about 35 points; with 20 tasks run 5 times, about 20. More tasks narrow it more than more runs do.
- **Repeats.** Published comparisons run each task 5 times, as Terminal-Bench requires, and the window offers 1, 3 or 5. **Repeat the Close Calls** runs again only the tasks where the harnesses disagreed. **Repeat Every Task** runs each once more, so that every task keeps as many runs as the others.
- **The Markdown export** ends with a paragraph on its methods: the rate, n and K, the interval, the test, patience, what was left out, and the versions of the harnesses, the engine and the suite, with the models.

### Where results live

One JSON file per benchmark in `~/.config/shellstar/benchmark/results`, readable by you alone. Each run's folder holds the copy as the agent left it, the event stream (`events.jsonl`), what the harness printed to standard error, the tests' output and the sandbox profile, and the proxy's record of each request the run made of the model (`requests.jsonl`: method, path, model, status, time to the first byte and the first token, duration and usage, the sampling settings of a request for a reply, and `overTurns` for one refused past the limit of turns; no header, key, message or prompt). Run folders are kept for seven days, only for runs that failed, or not at all, as **Keep run folders** in the window's setup says, a choice kept for every benchmark in `benchmark-keep` in the settings folder; **Delete Run Folders…** under the window's history removes them at once, but for a run under way. `SHELLSTAR_BENCH_DIR` names another folder for the runs.

Results are schema 2. Each run names its model, and a run of several models lists them in `setup.models`, each harness's warm-up per model in `coldStarts`. A result of schema 1 reads as before: its runs take the result's model, and the figures it did not count are unknown, not zero. CSV adds these columns:

- per run: the model, the target and keep groups, broken tests, test use, elided lines, loops and the time until solved;
- per harness: the model, time and tokens per solved, broken tests, test use, the harness's memory, pass^k and pass@k (`pass_k`, `pass_all_k`, `pass_any_k`), and the tasks and runs of each the rate is over. The rate is the mean over tasks, and `interval_low` and `interval_high` its interval clustered by task.

Markdown adds:

- the tier and the models;
- for several models, the matrix and a table per model;
- beside each rate, its tasks and runs of each, the runs solved, the runs left out, and pass^k where every task ran k times;
- a line on why runs failed;
- the budget, the words each harness got, the suite's hash and whether the result is Standard, what each harness sent the model, and the failures by fault;
- a last paragraph on its methods.

**Provenance.** A result records where its tasks came from and the rules it ran by, in `provenance`:

- each task's SHA-256, as it ships: over the files of its `instruction.md`, `task.json`, `repo/` and `tests/`, sorted by their relative paths, each as its path, a zero byte, its size in decimal, a zero byte and its bytes. A link counts as the path it names. `.DS_Store`, `__pycache__` and `.pyc` files are left out, as the build leaves them out of the app, and so are the reference solution and the notes beside a task, which no run sees;
- the suite's SHA-256: over its `suite.json`, framed the same way, then each task's name, a zero byte, its hash and a newline, in the suite's order;
- the words each harness got: the task's instruction, then "Work on your own until the task is done; there is no one to answer questions. When you are done, stop.", then `Run <nonce>.`, six hexadecimal digits new for every run;
- Patience, each task's limit of turns and time, and whether the proxy kept the limit of turns.

A result is **Standard** when Patience is 1×, the proxy kept the limit of turns for every harness, and every task's hash is the one of the suite in this app; otherwise it is **Custom**. The mark sits beside the result's facts, and its tooltip says why. A result from before hashes were recorded is Custom. Where a result's suite hash differs from this app's at the same version, the advice and the result's row in the history say so, with both hashes, and a result whose tasks changed can't be resumed.

**Standard exports.** Beside CSV, JSON and Markdown:

- **Harbor Job Folder**, as [Harbor](https://github.com/laude-institute/harbor) writes a job. Each trial has a folder, `<task>__<harness>__r<repeat>` (with `__m<n>` for the n-th of several models), with its `result.json`: `task_name`, `task_checksum` (the task's hash), `agent_info` with its name, version and `model_info`, `verifier_result.rewards` (`reward` 1 or 0, and `target` and `keep` as the share of their tests that passed), `exception_info` and the timings. The job's `result.json` has, per agent and model, the mean of each reward, the trials and the errors. A cell is one trial, its last run; a setup problem run again counts as a retry. A run's ending is an exception: `AgentTimeoutError` out of time, `AgentTurnLimitError` out of turns, `NonZeroAgentExitCodeError` a crash, `AgentStartError` a harness that did not start, `EngineMemoryGuardError` the engine's memory guard, and `InfrastructureError` a setup problem, which has no reward.
- **SWE-bench Report**, one `results.json` with, per harness and model and per repeat, the fields of [SWE-bench](https://github.com/SWE-bench/SWE-bench)'s run report: the ids of the tasks resolved, unresolved, with an error and with an empty patch (the run changed nothing), and their counts. A setup problem is an error and an infrastructure failure, with its reason in `failure_reasons`.

### What leaves the Mac

Nothing but the harnesses' requests for a model's reply, which the sandbox lets through to the benchmark's proxy on this Mac and the proxy to the engine on this Mac, and nowhere else. The app sends nothing about a benchmark anywhere. An export is a file you choose where to save.

## What the launcher asks oMLX

Every request goes to the loopback address from oMLX's settings, with its API key as a bearer token, and follows no redirect.

| Request | When | Used for |
| --- | --- | --- |
| `GET /health` | While the window is open, and every 30 seconds while a chat runs when the window has not asked in that time ([the watch](#the-watch-while-chats-run)) | Online, starting (HTTP 503 with status `loading`), not responding or offline |
| `GET /v1/models/status` | With each refresh, and once when memory turns critical and the window's list is older than 30 seconds | Context windows, which models are loaded or loading, their sizes and the memory limit |
| `GET /api/status` | Before an unload | Whether a request is being answered or is waiting |
| `GET /admin/api/activity` | Every second while a model is at work or the chat that is shown says it works, every two seconds otherwise, every ten when oMLX does not answer it, each with a fifth of the wait as leeway. Never while the window is closed, in the Dock or covered by other windows, while the status bar is hidden or shows neither speed, or while no chat is shown | The live speeds in the status bar: `tokens_per_second` of every reply the model is writing and `speed` of every prompt it is reading, each summed |
| `POST /v1/models/<id>/load` | **Load** | Loads the model. oMLX answers when it is in memory, or refuses with 507 when it does not fit |
| `POST /v1/models/<id>/unload` | **Unload**, and **Unload Other Models…** once you confirm, for each model it listed | Frees the model. oMLX stops the requests that model is answering |

One request goes elsewhere: `GET https://registry.npmjs.org/-/package/<name>/dist-tags`, once a day for the harness of the project that is shown, with no key and no cookie, following no redirect and reading at most half a megabyte. **Settings › Harnesses › Check for Harness Updates** switches it off.

The Terminal menu does not talk to oMLX itself. It runs the app's helper, `Launcher --snapshot claude [engine]`, and reads lines of tab-separated fields: `status`, `engine` with the engine the models are of and the engine of new projects, one `model` per model with its context window in tokens, one `saved` per folder with a saved model, one `on` per folder with an engine of its own, `issue` when a tier model blocks every launch, `notice` for something to tell you once, and one `opt` for each word of a folder's launch options.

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

### Settings that win over these

Claude Code applies the `env` block of its settings over the environment it was started with ([oMLX issue #2715](https://github.com/jundot/omlx/issues/2715), closed without a fix), so a block that sets any of the variables above sends the chat elsewhere than oMLX, or with another key or model, without a word. The app reads the `env` blocks of the files Claude Code reads, in the order they win:

| File | Shown as |
| --- | --- |
| `/Library/Application Support/ClaudeCode/managed-settings.json` (`SHELLSTAR_CLAUDE_MANAGED_SETTINGS` names another, for the checks) | Its path |
| `<project>/.claude/settings.local.json` | `.claude/settings.local.json in this project` |
| `<project>/.claude/settings.json` | `.claude/settings.json in this project` |
| `settings.json` in `CLAUDE_CONFIG_DIR`, else `~/.claude` | Its path |

Of each block only the names are kept: `ANTHROPIC_BASE_URL`, `ANTHROPIC_AUTH_TOKEN`, `ANTHROPIC_API_KEY`, `ANTHROPIC_MODEL`, `ANTHROPIC_SMALL_FAST_MODEL`, `ANTHROPIC_DEFAULT_<tier>_MODEL`, `CLAUDE_CODE_SUBAGENT_MODEL`, `CLAUDE_CODE_MAX_CONTEXT_TOKENS`, `CLAUDE_CODE_AUTO_COMPACT_WINDOW`, `CLAUDE_CODE_USE_BEDROCK`, `CLAUDE_CODE_USE_VERTEX`, `CLAUDE_CODE_USE_FOUNDRY` and the Bedrock, Vertex and Foundry addresses and keys. The one value that is looked at is the base URL's, for whether its host is this Mac (`localhost`, a name under it, `127.x.x.x`, `::1` or `0.0.0.0`), and it is dropped once that is known. No value is kept, shown, logged or compared with anything else. A file that is not a regular file, or is larger than 1 MB, is not read.

A project whose harness is Claude Code lists each such file in its details, with what it sets, what that does, **Show in Finder** and **Open**. With no project chosen, Get Started adds the files that apply to every project as a fourth check. A chat in the window that starts while one is there gets a bar over its terminal with the first file, which **Dismiss** puts away; the chat runs either way. The files are read off the main thread when the app starts or comes to the front, when another project or harness is chosen, and before a Claude Code chat starts, and a file is parsed again only when its device, inode, size or modification time has changed.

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

### The other harnesses

A project's **Recent Chats** holds the folder's earlier conversations of every harness the launcher can read, whichever one the project uses now, read away from the main thread and put in one list, newest first (at most 200; 50 of each harness). The readers wait on files and databases, so they run one after another on a queue of their own (`Histories.reading`), not on Swift's concurrency pool, whose few threads also answer the browser's requests. A list asked for again, as another project is selected, stops the one before between two harnesses: what it had not begun is not read. Each is marked with its harness, and a click starts that harness with the conversation's id, in the project's folder and on the project's model, with a check that the model's context window is large enough for that harness. The project keeps its own harness. An open chat's row in the sidebar names the harness on its right, and one opened from the list is called by the conversation's title until the harness gives its terminal a title that says more than the folder's name (Pi's says `π - <folder>`).

The readers are in `Sources/Histories+Harnesses.swift`. Each one passes over what the harness's own list leaves out, and over a record without an id of the harness's own form: only such an id is handed on, and the launcher script checks it again (`check_native`). A file is read again only when its time or size has changed. A long transcript is not searched whole for its name: Pi's `session_info` and Qwen Code's `custom_title` are looked for in the file's last 4 MiB, then in its first 2 MiB, where they are written as a conversation is named. A file without one would otherwise be searched through every byte for every list.

| Harness | Where | A folder's conversations | Title | Opened with |
| --- | --- | --- | --- | --- |
| Pi | `~/.pi/agent/sessions/--<path, / \ : as ->--/<time>_<id>.jsonl` (`PI_CODING_AGENT_DIR`; `PI_CODING_AGENT_SESSION_DIR` holds all in one folder) | The folder's own folder, and the `cwd` of the `session` record that begins each file | The newest `session_info` name near the file's end or start, else the first prompt | `pi --session <id>` |
| Oh My Pi | `~/.omp/agent/sessions/<-path from the home folder, or --path-->/<time>_<id>.jsonl`, named after the real path (`PI_CONFIG_DIR` in place of `.omp`, `PI_CODING_AGENT_DIR` for the whole agent folder, as Oh My Pi 19.7 reads them in `packages/utils/src/dirs.ts`) | The same, without the ones another program began (`origin`) | The title at the head of the file, else the header's, else the first prompt | `omp --resume <id>` |
| Qwen Code | `~/.qwen/projects/<path, every character but A–Z, a–z and 0–9 as ->/chats/<id>.jsonl` (`QWEN_RUNTIME_DIR`, `QWEN_HOME`) | The `cwd` of the first record; not the agent hosts' (`session_source`), the helpers' or `archive/` | The newest `custom_title` near the file's end or start, else `<id>.title.json`, else the first prompt | `qwen --resume <id>` |
| Copilot CLI | `~/.copilot/session-state/<id>/workspace.yaml` and `events.jsonl` (`COPILOT_HOME`) | `cwd`, else the context of the `session.start` event; not a background agent's (`.detached`) or an empty one | `name`, else the first prompt up to what Copilot adds to it | `copilot --resume=<id>` |
| Mistral Vibe | `~/.vibe/logs/session/unified/<id>/meta.json` (`VIBE_HOME`) | `environment.working_directory` or `origin_directory`; only saved ones (`CURRENT`), not archived ones or a helper's (`child-…`) | `title`, else `first_prompt_preview` | `vibe --resume <id>` |
| Hermes Agent | `state.db` in Hermes's home, tables `sessions` and `messages`: `HERMES_HOME`, else `~/.hermes`, or there the profile that `active_profile` names, the home the browser's skill goes to (`HermesBrowser.home`) | `cwd`, begun in a terminal (`source` `cli` or `tui`), not archived, hidden, empty or a branch | `title`, else the first prompt | `hermes chat --resume <id>` |
| Goose | `~/.local/share/goose/sessions/sessions.db` (`XDG_DATA_HOME`, `GOOSE_PATH_ROOT`) | `working_dir`, `session_type = 'user'`, not archived, with a message | The name Goose or you gave it, else the first prompt | `goose session --resume --session-id <id>` |

Copilot CLI's `--resume` takes its id in the same word, as its documentation writes it: an `opens` word of the harness table that ends in `=` gets the id joined to it, in the app and in the script alike. When Hermes Agent compacts a conversation it goes on in a session of its own, whose parent is the first; resuming the first goes on with the newest, so the list shows the first once, with the time of the newest. A folder named in a harness's settings file instead of its environment (Pi's and Qwen Code's own session folders, Vibe's `save_dir`) is not looked for, and Vibe 2's older session folders are not read.

OpenClaw keeps its sessions per agent and routing key, and nothing in them says which folder one ran in, so it has no list. Its project still lists the folder's chats of the other harnesses.

**Continue** is the newest conversation of the project's harness in the folder. Most harnesses' `--continue` is that. Hermes Agent's takes the newest of the folder's git repository and Copilot CLI's the best match of repository and branch, so either may go on with another folder's; Goose has none. For those three (`Harness.continuesByID`) Continue reads the folder's newest conversation of that harness as it is pressed, whether the list has been read or not, and opens it by its id (`PickerState.seek`). Their own `--continue` is never run. With none in the folder nothing starts and the window says so; once the list is read and has none, Continue is not offered. **Resume** under an ended chat of theirs whose conversation is not known does the same, as does **Resume with Another Model**. The Terminal menu, which the person drives in Terminal.app, still offers each harness's own `--continue`.

## How the app updates itself

The app has an updater of its own, in `Sources/SoftwareUpdate.swift`, `UpdateInstall.swift` and `UpdateWindow.swift`. Nothing of it runs in the Terminal menu, in the app's command-line modes or in the checks.

**The check.** Five seconds after the start, and then every hour with some leeway for macOS, the app looks whether a day has passed since GitHub last answered, and if so, and **Settings › About › Check for Updates Automatically** is on, and the project list is not empty (on a first start the welcome screen shows that switch first, and the first project opened lets the check go ahead at once), it asks:

```
GET https://api.github.com/repos/Scorpio3310/shellstar/releases?per_page=20
Accept: application/vnd.github+json
Accept-Language: en
User-Agent: Shellstar/1.0.0
```

The session is an ephemeral one with no cookies, cache or credentials, it follows no redirect, and it reads at most 8 MB. Of the answer it takes the releases that are not drafts, whose tag is a version of the app (`v1.0.1` is 1.0.1, `v1.0.0-beta.1` is 1.0.0-beta.1), and that carry `Shellstar-<version>.dmg` as `release.sh` names it, with a size that fits and an https link. A version is three numbers, `X.Y.Z`, or a prerelease of one, `X.Y.Z-alpha.N`, `X.Y.Z-beta.N` or `X.Y.Z-rc.N` with N from 1, and no number has a leading zero; any other tag is passed over. A `digest` that GitHub gives must be `sha256:` and 64 hex digits, or the release is passed over. The newest of those that is newer than the running version, as SemVer orders them (`1.0.0-alpha.1` < `1.0.0-beta.1` < `1.0.0-beta.2` < `1.0.0-rc.1` < `1.0.0` < `1.0.1-beta.1`), and on the update channel, is offered. **Settings › About › Update Channel** is Stable or Beta, kept in `update-channel` in the settings folder; no file is Stable. Stable takes a final version whose release GitHub does not mark as a pre-release; Beta takes every version, by its tag alone, whatever GitHub's flag says. A running build that is itself a prerelease follows Beta whatever the setting says, and the row says so: a beta gets the next beta and the final, and a final build on Stable never gets a prerelease. The harnesses' versions from npm are compared as before, number by number. GitHub answers a request without an account for a private repository with 404, and so does a repository without releases: both are "up to date". An error, a refusal or an answer that cannot be read is said when you asked; the daily check says nothing and tries again at the next hour that it is due. **Check Now** and **Shellstar › Check for Updates…** ask whether or not the daily check is on.

**What it says.** The daily check never takes the keyboard: it posts a notification, *Shellstar 1.0.1 is available*, which brings the window to the front when clicked, as macOS's own updates do, so that a chat you are typing in keeps the keyboard and the news waits in Notification Center if you are away. Without leave to notify, which the app does not ask for this, the window is put up behind the one in front, without making Shellstar the active app. A version is announced once per run. **Skip This Version** stops the announcements of that version; a newer one is announced again. Asking always shows the window, which then says that the version was skipped, and **Settings › About** says *You skipped version 1.0.1.*; **Later** or **Install and Relaunch** in that window takes the skip back. Release notes show headings, bullets, numbered items and paragraphs, up to 20,000 characters, cut at a line; only https links in them can be clicked.

**The install.** **Install and Relaunch** does these steps, and stops at the first that fails, with a line in the window that says why:

1. The disk image is downloaded into a folder of its own in the temporary folder, over https only (GitHub sends the file on to its storage), no larger than GitHub said. Cancel stops it.
2. Its SHA-256 is compared with GitHub's digest, when GitHub gave one. That says only that the download is whole: the digest comes in the same answer as the link.
3. Before macOS reads anything in it, the disk image's own signature, which `release.sh` makes and to which it staples Apple's notarization ticket, is checked against `anchor apple generic and certificate 1[field.1.2.840.113635.100.6.2.6] exists and certificate leaf[field.1.2.840.113635.100.6.1.13] exists and certificate leaf[subject.OU] = "<team>" and notarized`: a Developer ID Application certificate of the running app's team, and notarized. Then Apple is asked whether it has revoked the image's certificates since (step 7).
4. `hdiutil attach -plist -nobrowse -readonly -noautoopen -mountroot <folder>` mounts it under a folder of the app's own, where Finder does not show it. The app takes every disk and volume from hdiutil's list and wants exactly one volume. On every way out it detaches each disk the image made, also those that macOS lists for the image when an attach ran out of time. On macOS 27 hdiutil warns that attach and detach are deprecated in favour of `diskutil image`; they still work, and only their exit status counts.
5. `Shellstar.app` in it must have the running app's bundle identifier and the release's version, which must be newer than the running one. Its signature is checked with the Security framework (`SecStaticCodeCheckValidityWithErrors`, strict, every architecture, all nested code, and no link that leads out of the bundle) against a requirement made from the running app's own signature: `anchor apple generic and identifier "io.github.scorpio3310.shellstar" and certificate 1[field.1.2.840.113635.100.6.2.6] exists and certificate leaf[field.1.2.840.113635.100.6.1.13] exists and certificate leaf[subject.OU] = "<team>" and notarized`. So only an app signed with a Developer ID Application certificate of the same team and notarized by Apple passes: not one signed with an Apple Development or Apple Distribution certificate of the team, and not a Developer ID build that Apple has not notarized.
6. It is copied with `ditto` into a folder that macOS makes for a replacement, on the volume of the installed app, the image is detached, and the copy is checked once more.
7. Apple is asked whether the signature still holds. A requirement says who signed the code and that it was notarized, as the signature itself says; it does not say whether Apple has since revoked the certificate or the notarization, as it does for code that turned out harmful. So each certificate of the image's signature (before step 4) and of the copy's is checked with Apple's OCSP server, through the Security framework's trust evaluation with a positive answer required (`kSecRevocationOCSPMethod | kSecRevocationRequirePositiveResponse`), and the copy then gets Gatekeeper's own assessment, `spctl --assess --type execute`, as when an app is opened, which asks Apple about the notarization as well. A download carries no quarantine, which would have macOS ask "downloaded from the internet" at the first open after every update, so Gatekeeper does not look at it of itself; this is where the app asks it. A revoked certificate or notarization stops the install with *Apple has revoked the signature of the new version*, and another refusal from Gatekeeper with *Gatekeeper refuses the new version*. When Apple cannot be asked, as without a network, the install stops too, with *Shellstar could not ask Apple whether the new version's signature still holds. Check that this Mac is online, then try again.* That is why the strict OCSP check is there: on macOS 27 without a network, both a signature check with `kSecCSEnforceRevocationChecks` and Gatekeeper's assessment pass after a few seconds of trying, while the strict check fails. A copy without a team (see **For trying it**) skips this step, as Apple never signed its updates.

Before it quits, the app makes sure macOS runs its worker: it starts its own executable with the hidden argument `--shellstar-update-worker` alone, which answers at once and does nothing else. If that fails, the app stays open, says the installer could not be started, and removes the new app. Then the app quits as **Quit** does: it asks first when chats are running, keeps the list of open chats for the next start, and waits for what is being saved. Cancelling that question leaves the new app ready for another try. As the app ends it checks that its executable, in its bundle, still has the hash of the app's own code, and starts it as `--shellstar-update-worker <pid> <new app> <installed app>`, a hidden first argument that the program reads before anything else, so the worker sets up no window and reads no settings. It runs from the bundle, not from a copy of the executable alone: macOS ends a Developer ID app's executable at once when it runs outside its bundle. The app goes on quitting once the worker has said that it is ready. The worker takes nothing on trust from its command line:

- It runs only as the child of the process it names, which it reads before the app may quit. Started any other way, as by Launch Services, whose programs are launchd's children, it does nothing at all.
- The installed app must have the worker's own identifier, in its signature and in its Info.plist, and its team.
- The new app must be no link, in a `TemporaryItems/NSIRD_…` folder that macOS made for it on the installed app's volume, which is yours and closed to others, under the installed app's name. It must be newer than the installed app, so there is no downgrade, and meet the requirement above.

It removes nothing that it turned down. Then it waits for the app's process to end (at most two minutes), checks the new app once more, swaps the two with one atomic `renamex_np(…, RENAME_SWAP)`, checks the app in its place and swaps back if that fails, removes the old app and opens the new one. When anything fails after the installed app was found to be this app, the installed app stays as it was and is opened again; when the app was moved while it quit, the worker opens it with `open -b`. The worker goes on running when the swap moves its bundle away and removes it, as a running program keeps the file it was started from. It does not wait for Shellstar's command-line modes, which the Terminal menu runs and which end within moments, nor for the browser helper, which lives as long as the chat that started it: a running program keeps the file it was started from after the swap, so neither is disturbed, and the next one starts from the new app.

A copy that cannot replace itself offers **Download**, which opens the release's page, and says why: one built here and signed for this Mac alone (no team to check an update against), one that macOS runs from a translocated copy, one on a read-only volume such as its own disk image, and one whose folder you may not change, such as Applications for a standard user.

**Files.** `app-updates` in the settings folder holds `on` or `off`, like the other switches, and the window follows a change to it. `app-update.json` keeps when GitHub last answered and the version you skipped; it is a record rather than a choice, so the window does not watch it. Every update, and every check that failed, adds a line to `~/Library/Logs/Shellstar/Update.log`, which Console shows; it starts again past 256 KB.

**For trying it.** `SHELLSTAR_UPDATE_FEED` names another list of the same shape: a whole address, https anywhere or http to `127.0.0.1`, `localhost` or `::1` only, and a disk image from an http list on this Mac may come over http as well. Anything else there means that nothing is asked. A copy with a team identifier, as a release is, asks GitHub whatever the variable says. `SHELLSTAR_UPDATE_TRUST=adhoc` lets a copy signed for this Mac alone install a new app that is signed the same way, as long as its identifier is the app's, from a disk image with a valid signature of any kind, but never one without; a copy with a Developer ID keeps to its team whatever it says. Both are switches for the checks and for trying an update end to end. Whoever can set an app's environment can change the app itself as well, so neither opens anything that was closed.

The checks in `Tests/UpdaterTests.swift` serve the releases and real disk images of tiny apps made in the test from a loopback stand-in, and run the whole path from the check to the swap; they never ask GitHub and never open an app.

## How a release is signed

Every build runs under the hardened runtime, also the one `./build-app.sh` signs for local use, so what the checks run is what a release runs. Under the hardened runtime macOS refuses a program the camera, the microphone, Apple events, contacts, calendars, photos and the location unless the app that is responsible for it holds the matching entitlement, and for a program in a chat that app is the launcher. `Launcher.entitlements` therefore lists those seven, and `Info.plist` says for each of them that a program in a chat is asking. The launcher itself uses none of them, loads no code from outside its bundle and needs no other exception.

`./release.sh` signs with a Developer ID certificate and Apple's timestamp, sends the app and then the disk image to Apple's notary service, and staples the tickets into both, so that neither the first mount nor the first launch has to ask Apple online. The window of the disk image is laid out by `Release/DS_Store`, a file that Finder wrote once for a disk with the same name and the same files. It also says which picture lies behind the icons: `Release/background.tiff`, which `Release/background.swift` draws.

## Building and checking

The app is plain Swift 6 (SwiftUI and AppKit) compiled with `swiftc`. There is no Xcode project. Building needs Xcode 27: the Command Line Tools alone are not enough, because only Xcode can compile the app icon. The one dependency is [SwiftTerm](https://github.com/migueldeicaza/SwiftTerm) for the built-in terminal. It is pinned to an exact revision in `TerminalKit/Package.resolved`, built into `build/TerminalKit` and linked statically, and a pin that no longer matches stops the build. The first build downloads it from GitHub; later builds work offline. The Terminal menu is one bash script, `Shellstar.command`, that also works on its own.

`./build-app.sh` puts the app in `build/Shellstar-<version>.app`. It signs the app for local use, under the hardened runtime and with the entitlements in `Launcher.entitlements`. Set `SHELLSTAR_SIGN_IDENTITY` to the name of a signing identity to sign with that instead. An app you build yourself opens without a Gatekeeper prompt, but it has not been notarized, so a copy sent to another Mac is blocked until its owner allows it in **System Settings › Privacy & Security › Open Anyway**.

`./Tests/run.sh` builds the app, checks the signature, and tests model limits, storage, chat discovery, keyboard handling and the Terminal flow against a stub for oMLX. Add `--render` to draw the views off screen as images in `build/`. The tests use throwaway data. They do not run a model and do not read your conversations. They point `CLAUDE_CONFIG_DIR` and `SHELLSTAR_CLAUDE_MANAGED_SETTINGS` (where the app reads Claude Code's managed settings, normally `/Library/Application Support/ClaudeCode/managed-settings.json`) at empty folders of their own, so not even a reader they reach by accident sees your `~/.claude`. Last, `./Tests/suite.sh` checks the Harness Benchmark's tasks without the app: the untouched repositories fail their hidden tests and the reference solutions pass them. [Benchmark/README.md](../Benchmark/README.md) says what else it checks, and how to add a task.

`./Tests/browser.sh` builds `shellstar-browser` and runs the browser's checks alone, with web views that keep no website data and pages from loopback servers of their own. To try the browser with a real harness, `node Tests/BrowserBench/serve.js 5173` serves a small shop and a page whose layout changes at phone, tablet and desktop widths, `/responsive`. With `--open` it opens its address with `$BROWSER`, as a dev server does. `Tests/BrowserBench/tasks.md` has fourteen tasks to give a chat and how to tell that each worked ([Checks and the bench](#checks-and-the-bench)).

`./Tests/demo.sh` opens the built app with example projects and chats, a pretend oMLX server, a stand-in for Ollama, a newer Shellstar in a stand-in for GitHub's releases, and a finished Harness Benchmark result. A chat started there is a pretend one as well: it answers with canned text, `/ask` and `/permit` make it wait for you the way Claude Code does, `/oom` ends a turn as oMLX's memory guard does, and `/browse` uses the browser beside the chat on the shop that `node Tests/BrowserBench/serve.js 5173` serves. `SHELLSTAR_DEMO_FIRST_START=1` opens it as a first start.

### The pictures in the README

They come from the demo, with `SHELLSTAR_DEMO_TIDY=1`, which makes its pretend chats read like real ones: a short header, a first message that a folder's chat answers with a few steps and a change, and a question before it runs the tests. The design-system chat's second message goes online, for the Network picture: through the chat's proxy it reads a page of the W3C's and runs `npm view` and `git ls-remote`, and it tells the app's hook helper of each call, as Claude Code's hooks would. `/stuck` in a chat shows one failing command five times and tells the hook helper of each failure, as Claude Code's PostToolUseFailure hook would, for the picture of a chat that goes in circles. The window is captured with its shadow, once in each appearance (**Settings › General › Appearance**), with `screencapture -l <window id>` on a Retina screen. `docs/images/frame.swift` then puts each capture on a calm grey backdrop, light or dark and the same on every picture, in a picture of 2560 × 1600 pixels:

```bash
swift -O docs/images/frame.swift capture-light.png docs/images/chat-light.png
swift -O docs/images/frame.swift capture-dark.png docs/images/chat-dark.png --dark
swift -O docs/images/frame.swift main.png docs/images/dialog-light.png --over dialog.png@780,396
```

`--over` lays a second window's capture on the first, its top left corner that many pixels from the first window's, and `--focus` and `--room` choose the part of the window that the picture is about and the room around it; the top of the script says more. A window is never drawn larger than it was captured, and the picture is written without losing anything. The README shows the light or the dark picture as the reader's system is. The raw captures are not kept in the repository.

The tiles of **Why Shellstar** at the top of the README are parts of the same captures, cut before framing by `docs/images/tile.swift`: 16:10, at least 760 pixels wide for the 400 points the README gives them, with round corners and a hairline border of their own, transparent outside the corners.

```bash
swift -O docs/images/tile.swift capture-light.png 1517,110,840,525 docs/images/why-network-light.png
swift -O docs/images/tile.swift capture-dark.png 1517,110,840,525 docs/images/why-network-dark.png --dark
```

The part is in pixels from the window's top left corner, as `--focus` counts them, and `--width` scales one that is narrower than 760 pixels.

### Make a release

`./release.sh` builds the app, signs it with your Developer ID certificate, has Apple notarize it and packs it into `build/release/Shellstar-<version>.dmg`. A prerelease version in Info.plist, such as `1.0.0-beta.1`, makes `Shellstar-1.0.0-beta.1.dmg`, and the `gh release create` line the script prints at the end marks it Latest like any release, so that the repository's page shows it (the updater tells a beta by its tag); without a `## 1.0.0-beta.1` section of its own in the CHANGELOG, its notes are those of `## 1.0.0`. The top of the script says what it needs once: the certificate, and a password for Apple's notary service in the Keychain. [How a release is signed](#how-a-release-is-signed) says what it does.

### Layout

| Path | Contents |
| --- | --- |
| `Sources/` | The app: window, built-in terminal, model catalog, chat discovery, storage |
| `TerminalKit/` | The package that pins and builds SwiftTerm |
| `Shellstar.command` | The Terminal menu, and the script that starts a chat's harness |
| `Helper/` | `shellstar-browser`, through which a chat's harness drives its browser |
| `BrowserSkill/` | The skill that teaches Pi the `shellstar-browser` command. The build copies it into the app |
| `BrowserOpen/` | `shellstar-open.js`, the script a chat's `BROWSER` names, which sends pages on this Mac to the chat's browser. The build copies it into the app |
| `Benchmark/` | The Harness Benchmark's suites (`Suites/work`, `Suites/core`), which the build copies into the app, the codebases Work's tasks are made from (`bases/`), each task's patches (`tasks/`), and the tools that make and score them (`tools/`). Its [README](../Benchmark/README.md) says how to add a task |
| `Tests/` | Checks, the off-screen renderer, the demo, `bench.sh`, which measures a terminal, `harness.sh`, which starts the real harnesses in the demo, and `BrowserBench/`, a shop and a responsive page for trying the browser with a real harness |
| `release.sh`, `Release/` | Makes the signed and notarized disk image; the layout of its window and the picture behind the icons |
| `Launcher.entitlements` | What a program in a chat may ask macOS for under the hardened runtime |
| `AppIcon.icon` | The icon as an Icon Composer document. The build compiles it |
| `docs/guide.md` | Everything the README leaves out, by subject: keys, settings, engines, harnesses, the browser, the benchmark and what stays on your Mac |
| `docs/how-it-works.md` | What `omlx launch` does, how the context window is chosen, how the engines and the browser for agents work, how the app updates itself, and this |
| `docs/images/` | The pictures in the README, `frame.swift`, which frames them, and `tile.swift`, which cuts the tiles of Why Shellstar |
| `THIRD-PARTY-NOTICES.md` | The licence of SwiftTerm, which every built app also carries |

The version lives in `Info.plist`. `Shellstar.command` repeats it, and the build stops if the two differ.
