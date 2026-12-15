# Changelog

## 1.0.0

The first release under this name. Versions 0.1 to 0.6.1 came before it, under the names Claude × oMLX, Claude oMLX and oStar.

- **oStar is now Shellstar**, with a new icon: `>*`, a shell's prompt and a star. The asterisk is also the shell's wildcard: whichever harness you choose. In the menu bar the asterisk turns while a chat works, where the cursor used to blink; for whoever has asked macOS for less motion it stays still with a hole in its middle.
- Shellstar starts afresh, in `~/.config/shellstar`, under its own preferences and as a new app to macOS (`io.github.scorpio3310.shellstar`): it takes over nothing that oStar or Claude oMLX kept, and leaves their folders as they are. It asks once more for notifications and, when a chat first reaches for them, for your folders, the camera and the like.
- The Terminal menu is `Shellstar.command`, with the name in its banner. The environment variables that began with `OCL_` begin with `SHELLSTAR_`.
- A chat's terminal says `TERM_PROGRAM=Shellstar`, where it said `oStar`: a script that looks for the old name has to look for the new one. The browser names itself `Shellstar` in its user agent, and so does the daily question to the npm registry.
- The browser's helper is `shellstar-browser` and its MCP server has that name, so a harness asks again before the browser's tools are first used, unless **Use Browser Tools Without Asking** is on. Its environment variables begin with `SHELLSTAR_BROWSER_`.
- `release.sh` looks for notarytool's Keychain profile under `shellstar-notary`.
- **The Mac's load in the status bar.** Beside what the chat runs on, the bar shows how busy the whole Mac is: `CPU 12%`, `GPU 87%` and `MEM 31 of 64 GB`, measured as oMLX's own menu bar measures them. The memory turns orange with a warning sign when macOS runs short of it, and red when that is critical. The model's memory in oMLX keeps the outline chip, and the model now has a cube for its mark.
- **Choose what the status bar shows.** Right-click the bar, or go to **Settings › Status Bar**, to turn each of the nine facts on or off. All nine show at first. The choice is kept in `status-bar-items` in the settings folder, one name a line, in the order the bar shows them.
- A window too narrow for the whole bar leaves out the least telling facts first, prefill and the model's memory before the rest, where it used to drop them from the end, and shortens the model's name in its middle when nothing else is left.
- The status bar does less work. The Mac's load is read once a second, only while a running chat's bar shows it on screen. oMLX's live speeds are not asked for while the window is in the Dock or covered by other windows, or while the bar shows neither speed, and they are asked for every second as soon as the chat says it is at work. The bar is drawn again only when what it shows changes, and its timers give macOS some leeway to wake for them together with other work.
- **A new Settings window.** Its panes are in a sidebar that runs the window's full height, as in System Settings: General, Chats, Terminal, Harnesses, Status Bar, Browser for Agents and About. Each row has its title and a line under it that says what a change does, and the longer explanation shows when the pointer rests on it. The window can be made larger and opens at the pane you left it on. As Apple's guidelines ask of a settings window, its minimize and zoom buttons are dimmed.
- **Search Settings**, at the top of the sidebar (⌘F), finds a row by its name, by what it does or by a word such as *Dock*, *JavaScript* or *npm*, and shows it with its control, by pane.
- **Launcher** in Settings is now **Start With**, in General, and **Terminal Font** is **Font**, in Terminal. **Text Size**, beside it, sets the chats' text size as ⌘+ and ⌘− do. **Status Bar Settings…** in the bar's right-click menu opens the Status Bar pane.
- **About**, in Settings, shows the version, the settings folder with **Show in Finder**, and **Reset to Defaults…**, which puts back every choice of the other panes after asking. Projects, pins, recent chats, models, each project's harness and launch options, the sites you allowed and the open chats stay as they are.
- A choice that cannot be saved is undone and says why in a banner at the foot of the Settings window.
- A change to `notifications` in the settings folder made outside the window is now taken up, as a change to the other settings is.
- Shellstar runs on macOS 26 as well as 27, as oMLX does. Nothing in it needed 27.
- **A chat that stops by itself tells you.** When a Claude Code turn ends in an error of the model's server, the chat no longer says "Claude Code is done": it gets an orange exclamation mark, the Dock's bounce and number, a sound and a notification, "Claude Code stopped", with the reason. oMLX's memory guard refusing a long prompt reads "The prompt is too long for this Mac's memory", a connection that went while the Mac slept "The connection to the model server failed", and any other error the server's own first line. The reason comes from the newest record of the conversation in Claude Code's transcript, and nothing else of it is read.
- The same goes for a harness that quits with an error or is killed while you look elsewhere, Codex and OpenCode included: "Codex stopped (exit code 1)", "Claude Code stopped (SIGKILL)". A chat that you end yourself, with Close, End Chat, Quit or Ctrl+C, tells nobody. The row and the menu bar say "Stopped".
- **Claude Code's settings that send a chat elsewhere.** An `env` block in `~/.claude/settings.json`, a project's `.claude/settings.json` or `.claude/settings.local.json`, or managed settings, wins over the address, key and model oMLX starts Claude Code with ([oMLX issue #2715](https://github.com/jundot/omlx/issues/2715)). A project's details now list such a file and the variables it sets, with **Show in Finder** and **Open**; Get Started shows the ones that apply to every project, and a Claude Code chat that starts while one is there says so above its terminal. Only the names are read, and for a base URL whether it is this Mac: no token, key or value is kept or shown.
- **What helps a chat that stopped.** When a Claude Code turn stops while the program runs on, a bar over the terminal says why and offers **Compact**, which types `/compact` for you to send, **Unload Other Models…** after oMLX's memory guard refused a prompt, which lists the loaded models the chat does not use, asks, and unloads them, and **Resume with Another Model…**, which goes on with the conversation in the same row on a model you choose from the model list. Compact is offered for Claude Code, Codex and OpenCode, whose own command `/compact` is, and for no harness whose command is not known for certain. **Resume with Another Model…** is also under a chat that ended by itself.
- **A watch while chats run**, also with the window closed. When oMLX does not answer two checks in a row, 30 seconds apart, a notification says "oMLX stopped responding", with **Start oMLX** when nothing listens and the app knows how to start it. When macOS says memory is critical, a notification names the model loaded for the chats and the others to unload. Each is told once and withdrawn when it is over, through the same notifications and switch as a chat that waits. The watch takes the window's own answers while it is open, asks `/health` itself only when nobody has for 30 seconds, hears of memory from macOS's events, and stops with the last chat.
- **Context almost full.** When a conversation takes 85% of the model's context window or more, the context figure in the status bar turns orange with a warning sign, and the chat's row says so.
- **Software Update.** Once a day Shellstar asks GitHub whether a newer release is out, and says so in a notification. Its window shows what is new, with **Install and Relaunch**, **Later** and **Skip This Version**; **Shellstar › Check for Updates…** asks at once. Install and Relaunch downloads the disk image, checks its digest and, before macOS opens it, that the image is signed with a Developer ID of the same team and notarized, then that the app in it is Shellstar, newer, signed with that Developer ID and notarized. It puts the app in place of the installed one and opens it, after quitting as Quit does. A copy that cannot replace itself, such as one that runs from its disk image, offers **Download** instead. What happened is in `~/Library/Logs/Shellstar/Update.log`.
- **Settings › About › Check for Updates Automatically** turns the daily question off, and **Check Now** beside it asks at once and says when it last did. The request names the repository and Shellstar's version, and nothing else. The switch is kept in `app-updates` in the settings folder, and Reset to Defaults leaves it as it is. Updates reach the app once releases are public: while the repository is private, GitHub tells the app that there is nothing new.
- **Every harness that can say what it is doing does.** Codex, Copilot CLI, OpenCode and Pi chats get the marks, the Dock's number and the notifications that Claude Code's had: "Codex asks for permission" with `approve Bash: npm test`, "Copilot CLI is done", and "OpenCode stopped" with the error the turn ended in. Codex and Pi report through the terminal, as Claude Code does; for what they leave out, and for Copilot CLI and OpenCode, the app gives each chat hooks of its own for that run: `-c` words for Codex, a plugin folder for Copilot CLI, a plugin in `OPENCODE_CONFIG_CONTENT` for OpenCode and an extension for Pi, in `~/.config/shellstar/hooks`. No file of a harness's own is written, and hooks of your own keep working. Codex asks once to trust the app's hooks. Hermes, Mistral Vibe and OpenClaw have no hooks that can be given for one run, and keep what they had.
- A hook passes on only a state, one short line and token counts, through `shellstar-hook` in the app to `hooks.sock` in the settings folder, which only your user can open; the app takes a report only from a process in one of its chats. No prompt, reply or tool output goes past the helper, and nothing of it is written down.
- **Tokens for every harness that counts them.** The status bar's context comes from the hooks of Codex, OpenCode and Pi, and resting the pointer on it says what the chat has read and written so far. Claude Code gets a status line of the app's for its counts, which runs the status line of your own settings and shows what it prints.
- Approvals are still given in the chat's terminal: the app offers no Allow or Deny of its own.

## 0.6.1

- **The page's requests.** `browser_network` (`ostar-browser network`) lists what the page asked for since the last call: the method, the status, the kind (the page, a frame, a script, a style, a picture, a font, `fetch`, XHR), the URL, how long it took, and why a request got no answer. `failed` keeps those that failed, a word of the URL those that match, and `all` every one of the last 500. It works while you have the browser, as reading does.
- **The browser's own errors in the console.** A request that failed now writes the line a browser's console shows for it: `Failed to load resource: the server responded with a status of 404 (Not Found)`, `Fetch API cannot load …` with WebKit's words when CORS refuses it, or why there was no answer at all. What the page's Content Security Policy refuses is written too. A picture or script that failed is one line, not two, and one that the server answered but the page could not use says what came (`the server answered 200 with text/plain`). The replies after a click count these among the new console errors.
- Passwords in URLs and the values of query parameters that look secret, such as `token`, `key` and `signature`, read `redacted` in those lines and in the list of requests.
- The list of requests comes from a part of WebKit that is not public API. Where a WebKit lacks it, `browser_network` says that it has nothing to list, and the rest of the browser works as before.

## 0.6.0

- **A browser beside a chat.** A chat in the window can have a browser to the right of its terminal, and the chat's agent drives it: it opens the project's dev server, reads the page as a short list of links, buttons and fields, clicks, types, waits for what it expects and reads the console. **View › Show Browser** (⌥⌘B) or the globe in the toolbar shows it, and so can the agent. A chat has one tab, and a project a website data store of its own, apart from other projects and from your other browsers.
- **You watch, and can take over.** The agent's pointer, with the harness's name, glides to each click and shows the press, and the strip above the page says who has the browser. Click in the page or press **Take Over**, and the agent waits until you press **Hand Back**. **Steps** under the page lists what it did. Your own pointer is never moved, and the app asks for no new permission.
- **Pages on your Mac open; other sites ask.** `localhost`, loopback addresses, names ending in `.localhost` or `.test`, and files inside the project open without a question. Any other site asks in the pane: **Allow Once**, **Always Allow** or **Don't Allow**. What a page says reaches the model marked as data, not instructions. JavaScript from the agent runs only with **Allow Scripts in Pages**.
- **Most harnesses, without touching their settings.** Claude Code, Codex, OpenCode, Copilot CLI and Mistral Vibe get the browser's tools from an MCP server named in the words the chat starts with, and Pi gets a skill for the `ostar-browser` command. Hermes and OpenClaw do not have it yet, and neither do chats in Terminal.app or from the Terminal menu.
- **Settings › Browser for Agents** turns the browser off and on, and **Forget Allowed Sites…** takes back every Always Allow.
- **Point at an element.** **Point at Element**, beside the address and in the View menu, outlines the element under the pointer. Click one, and a line that names it, with the ref the agent can act on, is typed into the chat's input for you to finish and send. Option-click adds a picture of it. The page sees none of it.
- **Page sizes.** A menu beside the address lays the page out at a phone's, a tablet's, a laptop's or a desktop's size, or one of your own, shown whole and drawn smaller to fit the pane. **Fit to Pane** goes back. The agent has `browser_resize` for the same, to check a phone layout.
- **Dev servers open beside the chat.** A page on your Mac that a chat's program reaches for opens in the chat's browser instead of your default browser: a link you ⌘-click in the terminal, a page a program opens through `BROWSER` (`vite --open`, Create React App, Python's `webbrowser`, `gh`), and the address a dev server prints when it starts. That one opens when the browser has no page yet, and a bar offers it when another page is open, when you have the browser, or when the address was only mentioned. A `BROWSER` your shell files set is where every other page goes. **Open Dev Servers Beside the Chat** in Settings turns this off.
- **Use Browser Tools Without Asking**, in Settings and off at first, starts new chats with the browser's tools allowed in Claude Code, Codex, Copilot CLI and Mistral Vibe, so that they no longer ask before every step in the browser. Nothing else is allowed, and sites beyond your Mac still ask in the pane.
- `ostar-browser`, in the app's `Contents/Helpers`, is that MCP server, and a command of its own. `Tests/BrowserBench` is a small shop with thirteen tasks for trying the browser with a real harness, a page whose layout changes at phone, tablet and desktop widths, and a server that opens itself with `$BROWSER` as a dev server does.

## 0.5.1

- **Launch options for a project.** **Launch Options** in a project's details (**Project › Launch Options…**) takes a line of extra arguments that are added every time the project's harness starts there: in the window, and in the Terminal menu too. Every word goes to the harness, such as `--permission-mode plan` for Claude Code. oMLX's own options go to oMLX: `--cross-session`, `--opus`, `--sonnet` and `--haiku` with Claude Code, and `--tools-profile` with OpenClaw. The sheet shows the command line the words lead to before you save. Quotes group words, a leading `~` is your home folder, and nothing else is expanded or run. The line is kept for one harness in one folder, in `project-options.json`. `--model` and `--api-key` are refused there: the model has its own row, and oMLX's key stays in oMLX's settings.
- **A chat in a git worktree of its own.** **Worktree…** beside New Chat (**File › New Chat in Worktree…**, ⌥⌘N) asks for the name of a new branch, has git make it from the commit you are on, checks it out in a folder beside the repository (`<project>-worktrees/<project>-<branch>`), and starts a chat there. The new folder is a project of its own from then on, with the model, the harness and the launch options of the one it came from. Your uncommitted changes stay where they are. The launcher never removes a worktree: that is `git worktree remove`.
- **Recent chats for Codex and OpenCode.** A project that uses Codex or OpenCode now has **Recent Chats** and **Resume…** in the window, as one with Claude Code has. The launcher reads Codex's own list of conversations and OpenCode's own database, read-only, and shows each chat's name, model and size. A click goes on with that very conversation (`codex resume <id>`, `opencode --session <id>`). The status bar under such a chat shows the model and the context figure of its conversation, and for Codex the effort. The mark for a chat that works stays with Claude Code: the other two do not say when they are at work.
- **The chats you had open come back.** The chats that were open when oStar quit are listed again under Open Chats at the next start, marked **From last time**. Nothing runs in such a row, and no model is loaded, until you press **Continue**. For Claude Code, Codex and OpenCode that goes on with the very conversation that was open, not just the folder's newest. **Close** takes a row off the list. **Settings › Reopen Chats After Quitting** turns this off. The list is in `open-chats.json`, and holds folders, harnesses, models and conversation ids, nothing of what was said.
- **Resume** under a chat that has ended now goes on with that chat's own conversation when it is known. It used to take the folder's newest, which is another one when two chats ran in the same folder.

## 0.5.0

- The app is now **oStar**, with a new icon: a prompt and its cursor. Until this version it was Claude oMLX.
- **Live speeds.** While the model is at work, the status bar's tokens a second and prefill speed are what oMLX reports for this second, as its Live Activity shows them. They used to be the average of the hour, which stood still. Between replies the average is shown again.
- **Harness updates.** oMLX starts a harness with its own updater off, so Claude Code never said that a newer version was out. The project now says so (**Claude Code 2.1.346 is available**), and **Update…** runs the harness's own update command in the window, after asking. Once a day the app asks the npm registry for the newest version, by the package's name and nothing else; **Settings › Check for Harness Updates** switches that off.
- **A first start that says what is missing.** With no projects yet, the window lists oMLX, the harness and the models with the state of each, and offers the next step: **Start oMLX**, the link to oMLX, or the command that installs a harness.
- **Default Harness** in Settings, and on the first-start screen, is the harness a new project starts with. The Terminal menu follows it.
- A project whose harness is not installed says so under **Harness**, with **How to Install…**.
- **Other harnesses.** A project can start Codex, OpenCode, OpenClaw, Hermes, Pi, Mistral Vibe or Copilot CLI in place of Claude Code: whatever oMLX can set up for a chat in a terminal. Choose it with **Harness**, above the model, or with T in the Terminal menu. Each folder keeps its own, in `project-harnesses.json`.
- oMLX says which harnesses are installed. One that is missing is listed under **Not Installed**, and choosing it shows the command that installs it. The launcher installs nothing.
- **Continue** and **Resume…** are passed on in each harness's own words, and are offered only for a harness that has them. The model list follows the harness too: Hermes needs a context window of 64K, and only Claude Code is held to the tier models.
- T in the Terminal menu used to change the tool for every folder, in the config. It now changes the selected folder's harness. `TOOL` in the config remains the harness of a folder that has none of its own, until **Default Harness** is chosen in the app.
- A chat in the window says `TERM_PROGRAM=oStar`. It used to say `Claude_oMLX`.
- In the **menu bar** the cursor of that mark blinks while a chat works. The three dots are gone, so the item keeps its width.
- Your settings come along. The first start copies `~/.config/omlx-claude-launcher` to `~/.config/ostar` and takes over the window's size and the appearance you chose. The old folder is left as it is: delete it, and the old app, once you no longer use them.
- To macOS this is a new app, `io.github.scorpio3310.ostar`. It asks once more whether oStar may send notifications, and again when a chat first reaches for your folders, the camera and the like.
- The Terminal menu is now `oStar.command`, and its banner says so.

## 0.4.1

- The app has an item in the **menu bar**. Three dots beside its mark move while a chat works, a badge counts the chats that wait for you, and its menu lists the open chats and brings the window back with the one you choose. With the item there, closing the window no longer ends the chats: they run on, the window comes back from the menu bar or the Dock, and **Quit** ends them. **Settings › Show in Menu Bar** turns the item off, and closing the window ends the app as before.
- **Open Folder…** has moved from the toolbar to the foot of the project list. In the toolbar it stood beside the buttons of the chat that is shown and looked like one of them.
- A window that is closed asks oMLX nothing and reads nothing for the status bar until it is shown again.

## 0.4.0

The first release. It comes as a disk image, signed with a Developer ID and notarized by Apple.

- **Keep Mac Awake** for a chat: the cup in the toolbar, **File › Keep Mac Awake** or a right-click on the chat keeps the Mac from going to sleep for as long as that chat runs. The display may still turn off.
- A **status bar** under each running chat: the model that gave the newest reply, its reasoning effort, the context in use, tokens a second and prefill speed as oMLX measured them just now, and the model's memory. **View › Hide Status Bar** (⌘/) turns it off.
- **Settings › Terminal Font** sets the font of the built-in terminal, from the installed fonts whose letters are all one width. The system's monospaced font stays the default.
- Every build runs under the hardened runtime. `./release.sh` makes the signed and notarized disk image.
- `Tests/bench.sh` measures the built-in terminal against any other. In our run it took in text five to seven times as fast as Terminal.app; `docs/how-it-works.md` has the numbers.
- Chats open in the app's own window. A built-in terminal runs Claude Code beside the project list, and **Open Chats** in the sidebar lists every chat that is open, so several can run at once. **Settings › Open Chats In › Terminal** keeps the old way.
- The app tells you when a chat waits for you. Claude Code reports what it is doing to the terminal, and when it asks for permission, has a question or finishes in a chat you are not looking at, the chat gets a bell and says what it waits for, the Dock icon bounces and counts the waiting chats, and macOS shows a notification that opens the chat. **Settings › Notify When a Chat Is Waiting** turns the notifications off.
- A chat's mark shows whether Claude Code runs, works, waits, has ended or has failed. An ended chat stays on screen with **Resume**, **New Chat** and **Close** under it.
- Closing a running chat, closing the window and quitting ask first, and leave no process behind.
- In a chat: Shift+Return for a new line, Option for the characters of your keyboard layout, files dropped as paths, links that open, find (⌘F), text size (⌘+, ⌘−, ⌘0) and colours that follow the app's appearance.
- What is printed in a chat cannot read or replace the clipboard, and faint text stays readable in the light and the dark appearance.
- New shortcuts: ⌘W closes the chat that is shown, ⌥⌘↓ and ⌥⌘↑ show the next and previous chat.
- Claude Code starts through your login shell (zsh, bash or fish) and no longer needs Terminal or permission to control it.
- The terminal is [SwiftTerm](https://github.com/migueldeicaza/SwiftTerm), pinned to an exact revision and linked into the app. The first build downloads it.
- `Tests/demo.sh` now runs a pretend chat in the window, with `/ask` and `/permit` to try the notifications.

## Previews

Before 0.4.0 the launcher was a private preview, numbered up to 0.3. Preview 0.3 brought the chats in the window, which are listed above.

### Preview 0.2

- **Load** and **Unload** in Model Status, with the memory a model uses or needs against the limit set in oMLX, and a time estimate while it loads. Unloading asks first when oMLX is answering a request.
- Tokens per second for a model, from oMLX's own usage history of the last seven days.
- The git branch and the number of uncommitted changes under the folder path.
- **Open in Editor** (E) for Cursor, Visual Studio Code, Zed, Nova, Sublime Text or Windsurf, or the app named by `EDITOR_APP`.
- A full menu bar with shortcuts for every command. Settings is a window of its own (⌘,), and the window title is the project's name.
- The launcher tells an oMLX that does not answer apart from one that is not running, and names the model setting that is too small when it blocks a launch.
- One window per set of settings: opening the app again brings the first window forward.
- A damaged file of saved models no longer stops the launcher. It starts empty and keeps the file for you.
- Changes made in the Terminal menu appear in the window when you come back to it.
- Terminal menu: relative folders resolve from where you ran it, a session of a few seconds that failed no longer joins the recent list, the config file is checked before it is read, and the menu survives a small window, Ctrl+Z and Ctrl+\.
- Built with Swift 6 for macOS 27. The app icon is compiled from `AppIcon.icon` at build time, which needs Xcode.
- MIT licence.

### Preview 0.1

- Earlier chats: the main window shows the three newest chats of the selected folder, and **Resume…** (R) opens a searchable list of up to 50 with the model, branch and size of each. Choosing one resumes exactly that chat.
- A warning marks a chat that is larger than the selected model's context window.
- **Claude Code Picker** in the chat list opens Claude Code's own picker, which is what R did before.
- The Terminal menu accepts a session to resume when the app starts it.
- Requires macOS 27. The version is now defined once, in `Info.plist`.
- `Tests/demo.sh` opens the app with example data for screenshots.

### Earlier previews

The native quick window, per-folder models, the model browser with context limits, appearance settings and the shared state with the Terminal menu.
