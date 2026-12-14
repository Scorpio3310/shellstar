# oStar

A small native macOS app that starts [Claude Code](https://claude.com/claude-code), or another coding harness, against the local models served by [oMLX](https://github.com/jundot/omlx). Pick a project folder, pick a model, press Return. Claude Code opens right in the window, in that folder, talking to your own Mac instead of the cloud.

![A chat running in the window, with the open chats and the projects beside it](docs/images/built-in-terminal.png)

## What it does

- Lists the folders you work in, pinned ones first, and remembers a model for each.
- Starts Claude Code, or one of the other harnesses oMLX can set up: Codex, OpenCode, OpenClaw, Hermes, Pi, Mistral Vibe or Copilot CLI. Each folder remembers its own.
- Says when a newer version of the harness is out, and runs the harness's own update for you. A harness that oMLX starts does not update itself.
- Shows the context window Claude Code will get, the memory the model needs, and how fast it is answering, live while a reply is written.
- On a first start, lists what a chat needs (oMLX, a harness, a model) and offers the next step for whatever is missing.
- Loads a model ahead of time and unloads it when you need the memory back.
- Starts a new chat, continues the last one, or resumes any earlier chat in that folder.
- Runs the chats in its own window, several at a time, each in a built-in terminal. Terminal.app is still there if you prefer it.
- Tells you when Claude Code asks for permission, has a question or has finished in a chat you are not looking at: a mark in the sidebar, a number on the Dock icon and a notification.
- Keeps the Mac awake while a chat runs, for the chats you choose.
- Shows the git branch of the folder and how many uncommitted changes it has.
- Offers the same launcher as a keyboard-driven Terminal menu, if you prefer that.

It is a launcher. oMLX runs the models and Claude Code, or the harness you chose, does the work. This app only connects the two.

## Requirements

- An Apple silicon Mac with macOS 27.
- [oMLX](https://github.com/jundot/omlx) installed in Applications, with at least one model that has a context window of 48K or more.
- Claude Code available as `claude` in your login shell (zsh, bash or fish), or another harness that oMLX can launch.
- To build: Xcode 27. The Command Line Tools alone are not enough, because only Xcode can compile the app icon. The first build downloads [SwiftTerm](https://github.com/migueldeicaza/SwiftTerm), the terminal the chats run in, from GitHub. Later builds work offline.

## Install

Download `oStar-<version>.dmg` from the [Releases](https://github.com/Scorpio3310/claude-omlx-launcher/releases) page, open it and drag **oStar** to Applications. A release is signed with a Developer ID and notarized by Apple, so it opens without a warning from Gatekeeper.

![The window of the disk image: oStar, an arrow and the Applications folder](docs/images/disk-image.png)

### Build it yourself

```bash
git clone https://github.com/Scorpio3310/claude-omlx-launcher.git
cd claude-omlx-launcher
./build-app.sh
```

The app lands in `build/oStar-<version>.app`. Open it from there or drag it to Applications. An app you build yourself opens without a Gatekeeper prompt. It is signed for local use only and has not been notarized, so a copy sent to another Mac is blocked until its owner allows it in **System Settings › Privacy & Security › Open Anyway**.

### Make a release

`./release.sh` builds the app, signs it with your Developer ID certificate, has Apple notarize it and packs it into `build/release/oStar-<version>.dmg`. The top of the script says what it needs once: the certificate, and a password for Apple's notary service in the Keychain.

## Using it

Choose a folder with **Open Folder…** under the project list, or drop one on the window or on the app icon. Press **Return** and pick a model the first time. The launcher remembers that model for the folder.

![The window with a project, its model and its recent chats](docs/images/quick-window.png)

| Action | Quick window | Terminal menu |
| --- | --- | --- |
| New chat | Return or ⌘N | Return |
| Continue the last chat | C or ⇧⌘N | C |
| Resume an earlier chat | R or ⇧⌘O, or click a chat | R |
| Change the model for the folder | M or ⌘K | M |
| Change the harness for the folder | **Harness** in the project's details | T |
| Load or unload the model | L or ⌘L | |
| Choose a folder | N or ⌘O | N |
| Pin or unpin | F or ⌘D | F |
| Show in Finder | O | O |
| Open in your editor | E | E |
| Close the chat that is shown | ⌘W | |
| Show the next or previous open chat | ⌥⌘↓ or ⌥⌘↑ | |
| Bigger, smaller or default text in chats | ⌘+, ⌘− or ⌘0 | |
| Show or hide the status bar under a chat | ⌘/ | |
| Filter, or find in the chat that is shown | ⌘F or / | B, then type |
| Undo a removal | U or ⌘Z | U |
| Settings | ⌘, | , |
| Switch to the other interface once | Terminal button in the toolbar | G |
| More commands | The menu bar, or right-click a project | ? |

The single-letter keys work while neither a text field nor a chat has the keyboard. Every command is also in the menu bar.

### The first start

While the project list is empty, the window shows what a chat needs and where each of the three stands:

- **oMLX**: running, starting, not running (with **Start oMLX**) or not installed (with a link to it).
- **Harness**: which ones oMLX finds. When none is installed, **How to Install** shows the command for the one you choose. The launcher installs nothing itself.
- **Models**: how many oMLX has that the harness can use, and how many are loaded.

**Default Harness** there, and later in Settings, is the harness a new project starts with. Then choose a folder: **Open Folder…**, or drop one on the window.

### Chats in the window

A chat opens in the window, beside the project list, and is listed under **Open Chats** until you close it. You can run several at once and switch between them, or go back to a project and start another.

- The mark before a chat says how it is doing: a green dot while Claude Code runs (it pulses while Claude Code works), a bell when the chat waits for you, a tick when it has ended and an exclamation mark when it ended with an error.
- When Claude Code asks for permission, has a question or finishes while you are looking at something else, the chat gets the bell and says what it waits for. The Dock icon bounces once and shows how many chats are waiting, and macOS shows a notification that takes you to the chat when you click it. macOS asks once whether the app may notify. **Settings › Notify When a Chat Is Waiting** turns the notifications off. The bell and the number stay.

  ![A notification about a chat that asks for permission, with its bell in the sidebar and the number on the Dock icon](docs/images/chat-waiting.png)

- **Keep Mac Awake** keeps the Mac from going to sleep for as long as a chat runs, so that a long task is not cut off when you walk away. Turn it on for the chat that is shown with the cup in the toolbar or **File › Keep Mac Awake**, or right-click a chat in the list. The chat shows a cup while it holds the Mac awake. The display may still turn off, and a notebook still sleeps when its lid is closed. When the chat ends or is closed, the Mac sleeps again as it always did.

  ![A chat that keeps the Mac awake: the cup in the toolbar is on, and the chat's row shows a small cup](docs/images/keep-awake.png)

- The **status bar** under a running chat says what the chat is running on: the model that gave the newest reply, the reasoning effort of that reply, how much of the context window the conversation takes, how many tokens a second oMLX generates and reads (prefill), and the memory the model takes. Rest the pointer on a number to read what it is. The model and the effort follow `/model` and `/effort` with the next reply. While the model is at work the two speeds are live: they are what oMLX reports for this second, as its own Live Activity shows them, summed over every reply that model is writing, and they are drawn in the stronger colour. Between replies each falls back to the speed oMLX measured in the hour that runs, else since the hour before, else today, else over the last seven days. A narrow window drops facts from the end. **View › Hide Status Bar** (⌘/) or **Settings › Show Status Bar Under a Chat** turns it off.

  ![The status bar under a chat: model, effort, context, tokens a second, prefill and memory](docs/images/status-bar.png)

- The app keeps an item in the **menu bar**. The cursor of its mark blinks while a chat works, and a badge counts the chats that wait for you. Its menu lists the open chats, says what each is doing, and brings the window back with the one you choose. With the item there, closing the window leaves the chats running: the window comes back from the menu bar or the Dock, and **Quit** ends the chats. **Settings › Show in Menu Bar** turns the item off, and the app is its window again.

  ![The item in the menu bar with a chat that works and one that waits, and its menu of open chats](docs/images/menu-bar.png)

- **Settings › Terminal Font** sets the font of the built-in terminal for every chat. It lists the installed fonts whose letters are all one width, and starts with the system's monospaced font. The text size stays with ⌘+, ⌘− and ⌘0.
- Under a chat that has ended, **Resume** continues the folder's last conversation in the same place, **New Chat** starts an empty one, and **Close** removes the chat from the list. The conversation itself stays saved either way.
- Closing a running chat and quitting ask first, because they stop Claude Code. So does closing the window when the app has no item in the menu bar. Nothing is lost: resume the conversation later.
- The terminal behaves like the one you know. Shift+Return starts a new line, Option types the characters of your keyboard layout (`@`, `[`, `{` and so on), Option with an arrow moves by word, ⌘C and ⌘V copy and paste, and a file dropped on the chat is typed as its path. Faint text is drawn dark or light enough to read in both appearances.
- Claude Code starts through your login shell, as it does in Terminal, so it sees the same `PATH` and environment.
- The terminal is not the slow part. Measured side by side, it takes in text five to seven times as fast as Terminal.app and needs about as little of the processor while a chat works. [How it works](docs/how-it-works.md#how-fast-the-terminal-is) has the numbers.

To keep using Terminal.app for chats, choose **Settings › Open Chats In › Terminal**. The launcher then hands each chat to Terminal and quits, or waits in the menu bar when it has its item there.

### New chat, Continue and Resume

Claude Code keeps every conversation as a transcript on your Mac, grouped by the folder it was started in. The three buttons map to what Claude Code does with them:

- **New Chat** starts an empty conversation. Earlier ones stay where they are.
- **Continue** reopens the most recent conversation in the folder, with its full history.
- **Resume…** lists the earlier conversations in the folder so that you can go back to any of them.

![The chat list with a title, model, branch and size for each chat](docs/images/resume-chat.png)

The three newest chats also appear under **Recent Chats** in the main window. Each row shows the chat's name, or its first prompt when it has no name. The list adds the model that answered last, the git branch and the size of the conversation. A warning marks a chat that is larger than the selected model's context window, because Claude Code has to compact it before it can go on.

Things to know:

- The list covers chats started from a terminal in the selected folder. **Claude Code Picker** opens Claude Code's own list, which can also reach other folders.
- A chat keeps its history when you resume it with a different model.
- Claude Code deletes transcripts after 30 days by default. Change `cleanupPeriodDays` in Claude Code's settings to keep them longer.
- Do not resume the same chat in two windows at once. Both would write to one transcript.

### Other harnesses

Claude Code is what a folder starts until you choose otherwise. **Harness**, above the model in a project's details (T in the Terminal menu), lists the harnesses oMLX can set up for a chat in a terminal: Claude Code, Codex, OpenCode, OpenClaw, Hermes, Pi, Mistral Vibe and Copilot CLI. The choice is saved for that folder alone, so one project can run Codex while the next stays with Claude Code.

- oMLX configures the harness for the model and starts it. The launcher only says which one, and passes on **Continue** or **Resume** in the harness's own words.
- A harness oMLX does not find on your `PATH` is listed under **Not Installed**. Choosing it shows the command that installs it, to copy. The launcher installs nothing itself.
- **Continue** and **Resume…** appear for the harnesses that have them. Resume opens the harness's own list of earlier conversations, in a chat. The list of recent chats in the window, the warning about a chat that is too large and the status bar's effort and context figures come from Claude Code's transcripts, and are there for Claude Code only.
- The model list follows the harness: Claude Code needs a context window of 48K and holds every model to the Opus, Sonnet and Haiku models set in oMLX, Hermes needs 64K, and the others take any model.
- OpenClaw has neither: its chat always goes on with OpenClaw's own main session, and it needs OpenClaw's gateway, which oMLX starts.
- A harness other than Claude Code does not report what it is doing. Its chat shows the bell when the harness rings it or sends a notification, and the mark for a chat that works is not shown.
- oMLX also sets up desktop apps (Claude Desktop, the Codex app, DeepSeek Harness). They are not chats in a folder, and the launcher leaves them to oMLX.
- **Default Harness** in Settings names the harness of every folder that has none of its own, in the window and in the Terminal menu. Until one is chosen there, `TOOL` in the config file names it.

### Updating a harness

oMLX starts a harness with the harness's own updater switched off. Claude Code, for one, neither updates itself nor says that it could when it is started that way, so a harness you only ever start from here stays at the version you installed. The launcher fills that gap:

- It asks the harness of the project you are looking at which version it is (`claude --version`, through your login shell), and once a day it asks the npm registry which version is the newest. When yours is older the project says so: **Claude Code 2.1.346 is available**.
- **Update…** on that line runs the harness's own update command in the window, after asking: `claude update`, `codex update`, `opencode upgrade`, and so on. You see what it prints and can answer when it asks. **Update *Harness*…** in the Harness menu and in the Project menu does the same at any time, and the Harness menu also shows the installed version.
- The update is for your whole account, not for one project. Chats that are running keep the version they started with. When it has finished, **New Chat** under it starts one with the new version.
- Hermes and Mistral Vibe are not on npm, so the launcher cannot say when they have something newer. Their update command is offered all the same.
- **Settings › Check for Harness Updates** switches the daily question off. The Terminal menu neither checks nor updates.

### Models and memory

**Model Status** says where the selected model is:

- **Loaded**, with the memory it uses out of the limit set in oMLX. **Unload** frees that memory.
- **On disk**, with the memory it needs. **Load** asks oMLX to load it now, so that the first reply does not wait for it, and shows roughly how many seconds are left.
- **Too large**, when the model needs more memory than oMLX may use.

Unloading stops any reply that is in progress. When oMLX is answering a request, or does not say whether it is, the launcher asks before it unloads.

The row also shows tokens per second once oMLX has measured the model for at least ten seconds over the last seven days. The model list (M) shows the size and speed of every model and the memory in use.

### Git and your editor

Under the folder path the window shows the current branch and the number of uncommitted changes. A new folder counts as one change, whatever it holds. The count needs git from the Command Line Tools or Xcode. The window shows the branch alone without git. It does the same where a true count would mean running the repository's own filters (Git LFS, CRLF conversion and the like), and for a repository that belongs to another user.

**Open in Editor** (E) opens the folder in the app named by `EDITOR_APP` in the config file, else in the first of Cursor, Visual Studio Code, Zed, Nova, Sublime Text and Windsurf that is installed.

## What stays on your Mac

- The app talks to oMLX on a loopback address only and refuses redirects and proxies. It reads the health, model-status and server-status endpoints and, while a chat with the status bar is shown, oMLX's live activity for the two speeds. It asks oMLX to load or unload a model only when you press that button, and starts the oMLX server only when you press **Start oMLX**. It does not install or configure oMLX.
- For the speed it reads oMLX's usage history, `usage.sqlite3`, read-only. That file holds token counts and timings per hour, not conversations.
- For the branch and the changes it reads `.git` and runs `git status` with the repository's own hooks, filters and file-system monitor switched off, so that looking at a folder does not run code from it.
- To list chats it reads the transcripts under `~/.claude/projects` (or `CLAUDE_CONFIG_DIR`). It shows titles and sizes, writes nothing there, and sends nothing anywhere.
- For the status bar it reads which session Claude Code lists for the chat's own process (`~/.claude/sessions`) and, from that session's transcript, the model, the effort and the token counts of the newest reply. Nothing else of the conversation is looked at, and nothing is read while the status bar is hidden.
- Its own state is in `~/.config/ostar`: recent and pinned folders, the model and the harness per folder, the chosen interface, and the terminal's font and text size. Removing a folder from the list leaves the folder itself alone. A folder joins the recent list when its session ran for ten seconds or ended without an error (`MIN_SESSION` in the config changes the ten seconds).
- Until 0.5 the app was called Claude oMLX and kept its state in `~/.config/omlx-claude-launcher`. On its first start oStar copies that folder and leaves the old one as it is.
- If the file with the saved models cannot be read, the launcher starts with an empty list, keeps the damaged file next to it as `project-models.damaged-<time>.json` and says so once.
- To learn which harnesses are installed it runs oMLX's `omlx-cli launch list` through your login shell, as a chat would be started. That command only looks for the programs on your `PATH`. To learn which version a harness is it runs that harness with `--version` the same way.
- One request leaves your Mac: once a day the app asks the npm registry, `registry.npmjs.org`, for the newest version of the harness of the project you are looking at. The request names the package, such as `@anthropic-ai/claude-code`, and nothing else: no key, no cookie, nothing about you, your projects or your chats. Like any server, the registry sees the address the request comes from. **Settings › Check for Harness Updates** turns it off. Nothing is downloaded or installed until you choose **Update…**, and then it is the harness's own command that does it.
- The context window is the smallest one among the selected model and the Opus, Sonnet and Haiku models configured in oMLX, because Claude Code applies one limit to the whole session. An unloaded model may get a smaller window once it loads, so the number is an estimate until then.
- The Terminal menu reads `~/.config/ostar/config`, which is a shell file. Only use a config you wrote or trust. The menu refuses a config that belongs to another user or that others can write to.
- A chat in the window is a program of this app as far as macOS is concerned. When Claude Code or a tool it runs first reaches for your Documents, Desktop or Downloads folder, the camera, your contacts and the like, macOS asks on behalf of **oStar**. What you allowed Terminal does not carry over.
- What is printed in a chat cannot read or replace the clipboard. Only you copy and paste.
- The app learns that a chat waits from what Claude Code tells its terminal (the program status protocol, and a bell or a notification escape from other tools). The notification shows those words, such as the command that needs approval. It is made on your Mac and sent nowhere.
- What Claude Code, its tools and your project scripts connect to is up to them.

## Development

The app is plain Swift 6 (SwiftUI and AppKit) compiled with `swiftc`. There is no Xcode project. The one dependency is [SwiftTerm](https://github.com/migueldeicaza/SwiftTerm) for the built-in terminal. It is pinned to an exact revision in `TerminalKit/Package.resolved`, built into `build/TerminalKit` and linked statically, and a pin that no longer matches stops the build. The Terminal menu is one bash script, `oStar.command`, that also works on its own.

The build signs the app for local use, under the hardened runtime and with the entitlements in `Launcher.entitlements`. Set `OCL_SIGN_IDENTITY` to the name of a signing identity to sign with that instead.

```bash
./Tests/run.sh
```

builds the app, checks the signature, and tests model limits, storage, chat discovery, keyboard handling and the Terminal flow against a stub for oMLX. Add `--render` to draw the views off screen as images in `build/`. The tests use throwaway data. They do not run a model and do not read your conversations.

```bash
./Tests/demo.sh
```

opens the built app with example projects, chats and a pretend oMLX server. A chat started there is a pretend one as well: it answers with canned text, and `/ask` and `/permit` make it wait for you the way Claude Code does. The screenshots above come from it.

Layout:

| Path | Contents |
| --- | --- |
| `Sources/` | The app: window, built-in terminal, model catalog, chat discovery, storage |
| `TerminalKit/` | The package that pins and builds SwiftTerm |
| `oStar.command` | The Terminal menu, and the script that starts a chat's harness |
| `Tests/` | Checks, the off-screen renderer, the demo, `bench.sh`, which measures a terminal, and `harness.sh`, which starts the real harnesses in the demo |
| `release.sh`, `Release/` | Makes the signed and notarized disk image; the layout of its window and the picture behind the icons |
| `Launcher.entitlements` | What a program in a chat may ask macOS for under the hardened runtime |
| `AppIcon.icon` | The icon as an Icon Composer document. The build compiles it |
| `docs/how-it-works.md` | What `omlx launch` does and how the context window is chosen |
| `THIRD-PARTY-NOTICES.md` | The licence of SwiftTerm, which every built app also carries |

The version lives in `Info.plist`. `oStar.command` repeats it, and the build stops if the two differ.

## License

MIT. See [LICENSE](LICENSE). SwiftTerm is MIT as well. Its notice is in [THIRD-PARTY-NOTICES.md](THIRD-PARTY-NOTICES.md).

## Not affiliated

This is an independent project. It is not made, endorsed or supported by Anthropic or by the oMLX project. Claude and Claude Code are trademarks of Anthropic.
