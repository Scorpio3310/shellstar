# Changelog

## 1.0.0

The first stable version. Shellstar runs eleven coding harnesses on a model on your own Mac, and every one but OpenClaw now has a native **Chat view** beside its terminal. New chats begin there.

- **Updating.** From beta 3 to beta 8, **Shellstar › Check for Updates…** installs this version. From beta 1, beta 2 or 0.6.1, download the disk image below and drag Shellstar to Applications. It takes nothing over from 0.6.1, and leaves that version's folder as it is. From now on your copy gets final versions only, unless you choose Beta in **Settings › About › Update Channel**.
- **If you'd rather have the terminal,** choose it in **Settings › Chats › Open New Chats In**, or hold ⌥ as you start a chat. **Chat | Terminal** (⌘J) moves a chat between the two at any time.
- **Known limits.** Hermes Agent asks only before edits and commands it thinks dangerous, and Block Internet doesn't cover its tools, which run outside the chat. A chat that opens in Terminal can't be kept off the internet. OpenClaw stays in its terminal. Qwen Code, Oh My Pi, Goose and OpenClaw have no browser for agents.

This is the short version. [Every change, in full](https://github.com/Scorpio3310/shellstar/blob/main/docs/history/1.0.0-betas.md) has the rest.

### New since beta 8

**The Chat view**

- **A conversation instead of a terminal.** Your messages are bubbles, the model's words are formatted text, and each tool call is a quiet line with what it came to: "84 lines", "1 failed". Once you go on, a turn's work is one line over its answer: "Worked for 12 min 4 s · 18 steps". ⌘+ and ⌘− change the text of both views.
- **You decide on a card.** Approvals show the whole command, or the whole change, with Deny, Allow Once and the answer the harness can remember. Questions show their choices. ⌘↩ allows once, after a long one's end was in view, and Esc denies.
- **A composer with everything at hand.** The model, the mode and the effort, `/` for commands, `@` for files, and pictures by paste or drop. What you send while a turn runs waits in a queue you can edit.
- **Changes you can review.** A strip counts the changed files and lines. **Review** shows the diffs and takes back a part, a file or everything.
- **Made for local models.** While a slow model loads or reads the prompt, the chat says which, and how long it will take. A finished turn has its speed and tokens under it, and a note says when a model writes a tool call as text or goes round in circles.
- **Room in the context.** From 85%, a strip offers **Compact Now** and **New Chat from Summary**, which takes your messages, the plan and the changed files to a fresh chat.
- **It asks before it trusts a folder.** Before a harness starts in a folder that can run code of its own (hooks, MCP servers, plugins), a card says what is there and waits for your yes. A click on a file or a link in the chat never runs or installs anything.
- **One conversation, one program.** A conversation that another chat or a terminal has open is not opened a second time, so neither loses messages.

**Around it**

- **Instructions for a project.** One sheet for the project's `AGENTS.md` and for notes that are yours alone, with **Read By**, which says what each harness makes of them.
- **What fills the context.** Click the context in the status bar: tools, memory files, messages and free space, each with its tokens. For Claude Code and Codex.
- **A quieter toolbar.** The engine and the model lead the status bar as one menu. The toolbar keeps **Chat | Terminal**, **Keep Mac Awake**, **Network** and the browser.
- **Next Chat Needing You** (⌥⌘A) goes round the chats that wait, finished or stopped.
- **The first start goes by what is on your Mac.** With Ollama and no oMLX, projects run on Ollama at once. Where a model is missing or too small, the window says why and what to do.
- **The benchmark** has a **Hard** suite in preview: six tasks that a local model often fails. It offers only models on this Mac and asks before it mixes versions of a harness. When the engine is gone it waits, then pauses, and the time the Mac sleeps doesn't count.

### New since 0.6.1

**A new icon and a fresh start**

- The icon is `>*`: a shell's prompt, and the asterisk that stands for whichever harness you choose. In the menu bar it turns while a chat works.
- Shellstar keeps its settings in `~/.config/shellstar` and is a new app to macOS, which asks again about notifications and folders. It runs on macOS 26 and 27.

**Engines and harnesses**

- **Ollama, or a server of your own,** beside oMLX: llama-server, LM Studio and any other with OpenAI's model list. Each project chooses its engine. A server on another computer is used only once you agree.
- **Qwen Code, Oh My Pi and Goose** are new. The app sets them up for the chat alone and writes none of their files.
- **Check Setup** (⇧⌘K) tests what a project's chats need: the engine, the model and its memory, tool calls, the harnesses and this Mac. Each problem has its fix beside it.
- **Settings that send Claude Code elsewhere** are found and named: an `env` block in one of its files can win over the local model.

**Chats and projects**

- **One sidebar.** Each project has its chats under it, with their state, title and harness.
- **Recent Chats of every harness,** newest first. A click goes on with that conversation in the harness it ran in.
- **You know when a chat needs you.** Marks, the Dock's number and notifications work for Codex, Copilot CLI, OpenCode, Pi, Qwen Code and Oh My Pi as they do for Claude Code.
- **A chat that stops says why,** and offers what helps: **Compact**, **Unload Other Models…** or **Resume with Another Model…**
- **A chat that goes in circles is noticed:** the same failing command, the same edit in vain, or one reply that takes minutes.
- **A watch while chats run** tells you when an engine stops answering or the Mac runs short of memory, also with the window closed.

**Network**

- **See what each chat reaches:** the hosts, why each was reached, and how much went each way. **Network History** sums it up over days and months.
- **Block Internet** keeps a harness and the programs it starts to this Mac and the local model. **Quiet** asks the harness not to send telemetry or look for updates.

**The browser for agents**

- **You see what the agent does:** its pointer in its own colour, with what it clicks and types in words.
- **Your click asks before it takes over,** and Return in the chat gives the browser back.
- **Tabs,** up to eight a chat, a look closer to Safari's, and **Clear Website Data…** for each project.
- **Shorter answers for small models:** after each step the agent reads only what changed on the page.
- **Hermes Agent** can use it too, once you turn on its skill in **Settings › Browser for Agents**.

**Harness Benchmark**

- **Which harness suits your model?** Window › Harness Benchmark (⇧⌘B) gives them the same tasks and compares what each solved, its time, tokens and tool errors, on one model or several.
- **Real work, hidden tests.** Tickets in TypeScript, Python, Go and Rust projects, in three sizes: **Quick**, **Standard** and **Full**.
- **Each run is shut in a sandbox** that reaches the model and nothing else, and never sees your engine's key.

**Settings, status bar and updates**

- **A new Settings window,** with a sidebar, a line under each choice and a search (⌘F).
- **The Mac's load in the status bar:** CPU, GPU and memory beside the model, its speed and its context. Right-click it to choose what it shows.
- **Shellstar updates itself.** Once a day it asks GitHub. **Install and Relaunch** checks the download's signature and Apple's notarization first. **Settings › About › Update Channel** chooses Stable or Beta.

## 0.6.1

- **The page's requests.** `browser_network` (`shellstar-browser network`) lists what the page asked for since the last call: the method, the status, the kind (the page, a frame, a script, a style, a picture, a font, `fetch`, XHR), the URL, how long it took, and why a request got no answer. `failed` keeps those that failed, a word of the URL those that match, and `all` every one of the last 500. It works while you have the browser, as reading does.
- **The browser's own errors in the console.** A request that failed now writes the line a browser's console shows for it: `Failed to load resource: the server responded with a status of 404 (Not Found)`, `Fetch API cannot load …` with WebKit's words when CORS refuses it, or why there was no answer at all. What the page's Content Security Policy refuses is written too. A picture or script that failed is one line, not two, and one that the server answered but the page could not use says what came (`the server answered 200 with text/plain`). The replies after a click count these among the new console errors.
- Passwords in URLs and the values of query parameters that look secret, such as `token`, `key` and `signature`, read `redacted` in those lines and in the list of requests.
- The list of requests comes from a part of WebKit that is not public API. Where a WebKit lacks it, `browser_network` says that it has nothing to list, and the rest of the browser works as before.

## 0.6.0

- **A browser beside a chat.** A chat in the window can have a browser to the right of its terminal, and the chat's agent drives it: it opens the project's dev server, reads the page as a short list of links, buttons and fields, clicks, types, waits for what it expects and reads the console. **View › Show Browser** (⌥⌘B) or the globe in the toolbar shows it, and so can the agent. A chat has one tab, and a project a website data store of its own, apart from other projects and from your other browsers.
- **Expand Browser.** **View › Expand Browser** (⇧⌥⌘B), or the arrows beside + above the page, gives the browser the chat's whole area, as a browser of its own, and **Show Chat Beside Browser** puts the terminal back. The chat goes on meanwhile, and its terminal comes back as it was.
- **You watch, and can take over.** The agent's pointer, with the harness's name, glides to each click and shows the press, and the strip above the page says who has the browser. Click in the page or press **Take Over**, and the agent waits until you press **Hand Back**. **Steps** under the page lists what it did. Your own pointer is never moved, and the app asks for no new permission.
- **Pages on your Mac open; other sites ask.** `localhost`, loopback addresses, names ending in `.localhost` or `.test`, and files inside the project open without a question. Any other site asks in the pane. What a page says reaches the model marked as data, not instructions. JavaScript from the agent runs only with **Allow Scripts in Pages**.
- **The question about a site is a dialog over the page.** The row under the page was easy to miss. Now the page dims and a dialog in its middle names the harness, the site with its icon or a globe, and the whole address, with the time left to answer on a ring. Choose **Only this time**, **Always for** the site in the project, or **Any site, until this chat closes**, then **Allow** (Return) or **Don't Allow** (Escape). Return and Escape answer it while the keyboard is in the page or the window, never while you type in the terminal or a field. It fits a pane 320 points wide.
- **Any site, until this chat closes.** The agent opens any site without asking in that chat. The button at the start of the address turns into a globe in the agent's colour, and its popover has **Ask Again**. It ends when the chat closes, and is kept nowhere. The agent's reply says so once. Files outside the project and `javascript:` and other such addresses stay refused.
- **Settings › Browser for Agents › Open Any Site Without Asking**, off at first, lets every chat open any site without asking. Pages can carry instructions aimed at the agent, and with it on nothing stops the agent from going where a page points. It is `anySite` in `browser.json`, and Reset to Defaults turns it off.
- **Most harnesses, without touching their settings.** Claude Code, Codex, OpenCode, Copilot CLI and Mistral Vibe get the browser's tools from an MCP server named in the words the chat starts with, and Pi gets a skill for the `shellstar-browser` command. Hermes and OpenClaw do not have it yet, and neither do chats in Terminal.app or from the Terminal menu.
- **Settings › Browser for Agents** turns the browser off and on, and **Forget Allowed Sites…** takes back every site you allowed always.
- **Point at an element.** **Point at Element**, beside the address and in the View menu, outlines the element under the pointer. Click one, and a line that names it, with the ref the agent can act on, is typed into the chat's input for you to finish and send. Option-click adds a picture of it. The page sees none of it.
- **Page sizes.** A menu beside the address lays the page out at a phone's, a tablet's, a laptop's or a desktop's size, or one of your own, shown whole and drawn smaller to fit the pane. **Fit to Pane** goes back. The agent has `browser_resize` for the same, to check a phone layout.
- **Dev servers open beside the chat.** A page on your Mac that a chat's program reaches for opens in the chat's browser instead of your default browser: a link you ⌘-click in the terminal, a page a program opens through `BROWSER` (`vite --open`, Create React App, Python's `webbrowser`, `gh`), and the address a dev server prints when it starts. That one opens when the browser has no page yet, and a bar offers it when another page is open, when you have the browser, or when the address was only mentioned. A `BROWSER` your shell files set is where every other page goes. **Open Dev Servers Beside the Chat** in Settings turns this off.
- **Use Browser Tools Without Asking**, in Settings and off at first, starts new chats with the browser's tools allowed in Claude Code, Codex, Copilot CLI and Mistral Vibe, so that they no longer ask before every step in the browser. Nothing else is allowed, and sites beyond your Mac still ask in the pane.
- `shellstar-browser`, in the app's `Contents/Helpers`, is that MCP server, and a command of its own. `Tests/BrowserBench` is a small shop with fourteen tasks for trying the browser with a real harness, a page whose layout changes at phone, tablet and desktop widths, and a server that opens itself with `$BROWSER` as a dev server does.

## 0.5.1

- **Launch options for a project.** **Launch Options** in a project's details (**Project › Launch Options…**) takes a line of extra arguments that are added every time the project's harness starts there: in the window, and in the Terminal menu too. Every word goes to the harness, such as `--permission-mode plan` for Claude Code. oMLX's own options go to oMLX: `--cross-session`, `--opus`, `--sonnet` and `--haiku` with Claude Code, and `--tools-profile` with OpenClaw. The sheet shows the command line the words lead to before you save. Quotes group words, a leading `~` is your home folder, and nothing else is expanded or run. The line is kept for one harness in one folder, in `project-options.json`. `--model` and `--api-key` are refused there: the model has its own row, and oMLX's key stays in oMLX's settings.
- **A chat in a git worktree of its own.** **Worktree…** beside New Chat (**File › New Chat in Worktree…**, ⌥⌘N) asks for the name of a new branch, has git make it from the commit you are on, checks it out in a folder beside the repository (`<project>-worktrees/<project>-<branch>`), and starts a chat there. The new folder is a project of its own from then on, with the model, the harness and the launch options of the one it came from. Your uncommitted changes stay where they are. The launcher never removes a worktree: that is `git worktree remove`.
- **Recent chats for Codex and OpenCode.** A project that uses Codex or OpenCode now has **Recent Chats** and **Resume…** in the window, as one with Claude Code has. The launcher reads Codex's own list of conversations and OpenCode's own database, read-only, and shows each chat's name, model and size. A click goes on with that very conversation (`codex resume <id>`, `opencode --session <id>`). The status bar under such a chat shows the model and the context figure of its conversation, and for Codex the effort. The mark for a chat that works stays with Claude Code: the other two do not say when they are at work.
- **The chats you had open come back.** The chats that were open when the app quit are listed again under Open Chats at the next start, marked **From last time**. Nothing runs in such a row, and no model is loaded, until you press **Continue**. For Claude Code, Codex and OpenCode that goes on with the very conversation that was open, not just the folder's newest. **Close** takes a row off the list. **Settings › Reopen Chats After Quitting** turns this off. The list is in `open-chats.json`, and holds folders, harnesses, models and conversation ids, nothing of what was said.
- **Resume** under a chat that has ended now goes on with that chat's own conversation when it is known. It used to take the folder's newest, which is another one when two chats ran in the same folder.

## 0.5.0

- A new icon: a prompt and its cursor.
- **Live speeds.** While the model is at work, the status bar's tokens a second and prefill speed are what oMLX reports for this second, as its Live Activity shows them. They used to be the average of the hour, which stood still. Between replies the average is shown again.
- **Harness updates.** oMLX starts a harness with its own updater off, so Claude Code never said that a newer version was out. The project now says so (**Claude Code 2.1.346 is available**), and **Update…** runs the harness's own update command in the window, after asking. Once a day the app asks the npm registry for the newest version, by the package's name and nothing else; **Settings › Check for Harness Updates** switches that off.
- **A first start that says what is missing.** With no projects yet, the window lists oMLX, the harness and the models with the state of each, and offers the next step: **Start oMLX**, the link to oMLX, or the command that installs a harness.
- **Default Harness** in Settings, and on the first-start screen, is the harness a new project starts with. The Terminal menu follows it.
- A project whose harness is not installed says so under **Harness**, with **How to Install…**.
- **Other harnesses.** A project can start Codex, OpenCode, OpenClaw, Hermes, Pi, Mistral Vibe or Copilot CLI in place of Claude Code: whatever oMLX can set up for a chat in a terminal. Choose it with **Harness**, above the model, or with T in the Terminal menu. Each folder keeps its own, in `project-harnesses.json`.
- oMLX says which harnesses are installed. One that is missing is listed under **Not Installed**, and choosing it shows the command that installs it. The launcher installs nothing.
- **Continue** and **Resume…** are passed on in each harness's own words, and are offered only for a harness that has them. The model list follows the harness too: Hermes needs a context window of 64K, and only Claude Code is held to the tier models.
- T in the Terminal menu used to change the tool for every folder, in the config. It now changes the selected folder's harness. `TOOL` in the config remains the harness of a folder that has none of its own, until **Default Harness** is chosen in the app.
- In the **menu bar** the icon's cursor blinks while a chat works. The three dots are gone, so the item keeps its width.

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

- **Load** and **Unload** in Model Status, with the memory a model uses or needs against the limit set in oMLX, and a time estimate while it loads. Unloading asks first when oMLX is answering a request, and names the harnesses of the running chats on that model, whose reply it can cut off.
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
