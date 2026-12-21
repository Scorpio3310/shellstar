<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/images/icon-dark.png" width="140">
    <source media="(prefers-color-scheme: light)" srcset="docs/images/icon-light.png" width="140">
    <img alt="Shellstar" src="docs/images/icon-light.png" width="140">
  </picture>
</p>

<h1 align="center">Shellstar</h1>
<p align="center"><b>Your coding agents, on your own Mac</b><br>Claude Code, Codex, OpenCode and eight more harnesses on a model that runs on your Mac, through oMLX, Ollama or a server of your own. One native window for every project and every chat, as a conversation you can read or in its terminal.</p>

<p align="center">
  <img src="https://img.shields.io/badge/license-MIT-blue" alt="License: MIT">
  <img src="https://img.shields.io/badge/platform-macOS%2026%2B%20%7C%20Apple%20Silicon-black?logo=apple" alt="Platform: macOS 26 or later, Apple Silicon">
  <img src="https://img.shields.io/badge/Swift-6-orange?logo=swift" alt="Swift 6">
</p>

<p align="center">
  <a href="#why-shellstar">Why Shellstar</a> ·
  <a href="#install">Install</a> ·
  <a href="#quickstart">Quickstart</a> ·
  <a href="#features">Features</a> ·
  <a href="docs/guide.md">Full guide</a> ·
  <a href="docs/how-it-works.md">How it works</a> ·
  <a href="#development">Development</a>
</p>

---

<p align="center"><picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/images/hero-dark.png">
  <img src="docs/images/hero-light.png" alt="The Shellstar window: a Claude Code chat in the Chat view that made the dark primary button readable, with its steps folded into rows, the new colours in a code block, the two files it changed with Review, and the composer with the model; the sidebar with four projects, one chat at work with a cup, two done and one waiting with a bell; and the status bar with the engine, the model, the context and the Mac's load" width="840">
</picture></p>

## Why Shellstar

<table>
<tbody><tr>
<td valign="top" width="50%"><picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/images/why-local-dark.png">
  <source media="(prefers-color-scheme: light)" srcset="docs/images/why-local-light.png">
  <img src="docs/images/why-local-light.png" alt="The foot of a chat: the composer with the model, Qwen3.8-27B-oQ4e-mtp, and its 256K, and the status bar: oMLX, 19K of 256K, 61 tok/s, the CPU and the memory" width="400">
</picture><br><b>Runs on your Mac</b><br>Claude Code, Codex and nine more harnesses work on a model of your own, through oMLX, Ollama or your own server. No API key, no bill per token, and your code is not sent to a cloud model.</td>
<td valign="top" width="50%"><picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/images/why-harnesses-dark.png">
  <source media="(prefers-color-scheme: light)" srcset="docs/images/why-harnesses-light.png">
  <img src="docs/images/why-harnesses-light.png" alt="The Harness menu: Claude Code, Codex, OpenCode, Hermes Agent, Pi, Oh My Pi and Goose, and OpenClaw among those not installed" width="400">
</picture><br><b>Eleven harnesses, one click</b><br>Each folder remembers its engine, harness and model. Press Return and the chat starts: no launch command to type, in any of them.</td>
</tr></tbody>
<tbody><tr>
<td valign="top" width="50%"><picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/images/why-chat-dark.png">
  <source media="(prefers-color-scheme: light)" srcset="docs/images/why-chat-light.png">
  <img src="docs/images/why-chat-light.png" alt="A Qwen Code chat in the Chat view, with Chat and Terminal in the toolbar: the edit it was allowed to make, the tests it ran and its reply" width="400">
</picture><br><b>One Chat view for every harness</b><br>Every harness but OpenClaw reads as a conversation: steps fold into rows, approvals and plans are cards, and @ adds a file. ⌘J shows the same chat in its terminal.</td>
<td valign="top" width="50%"><picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/images/why-sidebar-dark.png">
  <source media="(prefers-color-scheme: light)" srcset="docs/images/why-sidebar-light.png">
  <img src="docs/images/why-sidebar-light.png" alt="The sidebar: four projects and their chats, one at work with a cup, one going in circles that says Same failing command 5×, two done and one waiting with a bell to run npm test -- auth" width="400">
</picture><br><b>Every chat at a glance</b><br>Your projects and their chats in one list: which one works, which waits for you and what it asks, which goes in circles.</td>
</tr></tbody>
<tbody><tr>
<td valign="top" width="50%"><picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/images/why-instructions-dark.png">
  <source media="(prefers-color-scheme: light)" srcset="docs/images/why-instructions-light.png">
  <img src="docs/images/why-instructions-light.png" alt="Instructions for design-system: the project's AGENTS.md, and Read By, which says how Claude Code, Codex, OpenCode, Pi and the other harnesses read it" width="400">
</picture><br><b>Instructions once, for every harness</b><br>Write a project's AGENTS.md, or notes just for you, and every harness gets them when a chat starts. Read By says how each one reads them.</td>
<td valign="top" width="50%"><picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/images/why-network-dark.png">
  <source media="(prefers-color-scheme: light)" srcset="docs/images/why-network-light.png">
  <img src="docs/images/why-network-light.png" alt="The Network tab: Online, 3 hosts, Block Internet and Quiet, the filters, and the hosts the chat reached, each with why: git ls-remote, npm view and WebFetch" width="400">
</picture><br><b>See what goes online</b><br>Each chat lists the hosts it reaches and why. Block Internet keeps a chat on your Mac, and Quiet asks each harness not to send telemetry or look for updates.</td>
</tr></tbody>
<tbody><tr>
<td valign="top" width="50%"><picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/images/why-browser-dark.png">
  <source media="(prefers-color-scheme: light)" srcset="docs/images/why-browser-light.png">
  <img src="docs/images/why-browser-light.png" alt="The agent's pointer on Add to Cart in a shop on this Mac, with its capsule: Claude Code, Clicking Add Notebook to Cart" width="400">
</picture><br><b>A browser for the agent</b><br>The agent opens your dev server beside the chat and clicks through it while you watch. Click the page and it asks whether you take over.</td>
<td valign="top" width="50%"><picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/images/why-benchmark-dark.png">
  <source media="(prefers-color-scheme: light)" srcset="docs/images/why-benchmark-light.png">
  <img src="docs/images/why-benchmark-light.png" alt="The Harness Benchmark's summary of four harnesses on one model, and the top of Success Against Time" width="400">
</picture><br><b>Know which harness works best</b><br>The Harness Benchmark runs the same tasks on your model in every harness but Hermes Agent, and reports them the way published evaluations do.</td>
</tr></tbody>
</table>

Native Swift and SwiftUI, signed and notarized by Apple, and it updates itself.

## Install

Download `Shellstar-<version>.dmg` from the [Releases](https://github.com/Scorpio3310/shellstar/releases) page, open it and drag **Shellstar** to Applications. A release is signed with a Developer ID and notarized by Apple, and from then on the app updates itself. To build it yourself, see [Development](#development).

It needs:

- An Apple silicon Mac with macOS 26 or later.
- An engine: [oMLX](https://github.com/jundot/omlx) in Applications with a model of 48K context or more, [Ollama](https://ollama.com), or a server of your own such as llama-server or LM Studio.
- A harness: Claude Code as `claude` in your login shell, or another harness that the engine can start.

## Quickstart

Open Shellstar. While the project list is empty, the window says what a chat needs and where each stands: the engine, the harness and the models, with notifications and the update check below and **Check Setup…** at the foot. Then choose a folder with **Open Folder…** or drop one on the window, press **Return** and pick a model the first time. The chat starts in the window, in the Chat view, and the folder remembers its engine, harness and model. [First start](docs/guide.md#first-start) in the guide says what each row means.

<p align="center"><picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/images/welcome-dark.png">
  <img src="docs/images/welcome-light.png" alt="The welcome screen: the Engine, oMLX, Harness and Models rows, Compare Harnesses, notifications and the update check, and Check Setup and Open Folder" width="840">
</picture></p>

## Features

Shellstar is a launcher. The engine runs the models and the harness you chose does the work. The app connects the two, one project folder at a time, and keeps an eye on the chats while they run.

### The Chat view

A new chat opens as a conversation, in every harness but OpenClaw, which stays in its terminal. Your messages are bubbles and the model's words are text with its Markdown and code blocks. Its steps fold into rows that say what each came to, such as "12 passed", and open on a command's output or an edit's diff. Approvals, questions and plans are cards in the flow, with the answer the harness can remember. The composer chooses the model and the mode, adds a file with `@` and a picture you paste or drop, and lists the commands at `/`. A turn that changed files ends with them and **Review**, and the context figure in the status bar says what fills the window and offers **Compact**. **Chat | Terminal** in the toolbar, or ⌘J, shows the same conversation in its terminal and back; **Settings › Chats › Open New Chats In** starts new chats there instead.

<p align="center"><picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/images/chat-dark.png">
  <img src="docs/images/chat-light.png" alt="A Claude Code chat in the Chat view that changed the cookie a session is read from and asks before it runs npm test -- auth, with Deny, Allow Commands Like This in This Project and Allow Once; under it the file it changed with Review, and the composer" width="840">
</picture></p>

### Chats in the window

A chat stays in the sidebar under its project until you close it, so several can run at once. The window's subtitle names its harness and folder, and the status bar starts with its engine and model. **New Chat** (Return) starts an empty conversation, **Continue** (C) goes on with the newest, and **Recent Chats** lists the earlier ones of every harness, each tagged with the harness it ran in (R shows them all). When a chat asks for permission, has a question or has finished while you are elsewhere, its row gets a bell and says what it waits for, or a blue check when it is done; the Dock icon counts it, and a notification takes you there. A chat that stops by itself says why, with a bar that offers **Compact**, **Unload Other Models…** or **Resume with Another Model…**.

<p align="center"><picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/images/plan-dark.png">
  <img src="docs/images/plan-light.png" alt="A Claude Code chat in Plan mode whose plan waits on an orange card, with Keep Planning, Accept Edits and Start; in the sidebar its row has a bell and says Start on the plan, and a chat in another project waits to run npm test -- auth" width="840">
</picture></p>

### When a chat goes in circles

A local model sometimes gets stuck: it runs the same failing command again and again, keeps failing to edit one file, or writes one reply for minutes without doing anything. Within the turn, a bar over the chat says so, with **Interrupt**, **Interrupt and Ask Why**, which stops the turn and asks the model what blocks it, and **Resume with Another Model…**. The chat's row gets orange arrows in a circle and a line such as "Same failing command 5×", and a chat you are not looking at sends a notification. Only fingerprints of the tool calls are compared, never what they print. [When a chat may be stuck](docs/guide.md#when-a-chat-may-be-stuck) in the guide says what each harness reports.

<p align="center"><picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/images/stuck-dark.png">
  <img src="docs/images/stuck-light.png" alt="A Claude Code chat that ran the same failing command five times, with a bar over its terminal: Interrupt, Interrupt and Ask Why, and Resume with Another Model; its row in the sidebar says Same failing command 5×" width="840">
</picture></p>

### Engines

oMLX runs the models unless you choose otherwise. Ollama on this Mac and a custom endpoint, a server such as llama-server or LM Studio that lists its models at `/v1/models`, run them as well. **Engine** in a project's details chooses the engine of that project alone, and **Settings › Engine › Default Engine** the one of new projects. The window lists the engine's models, loads and unloads them and shows the memory they take, as far as the engine tells it.

<p align="center"><picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/images/engine-dark.png">
  <img src="docs/images/engine-light.png" alt="A project's details with the Engine menu open: oMLX, Ollama and Custom Endpoint (No Address)" width="840">
</picture></p>

### Harnesses

Claude Code is what a folder starts until you choose otherwise. **Harness** lists Codex, OpenCode, OpenClaw, Hermes, Pi, Mistral Vibe, Copilot CLI, Qwen Code, Oh My Pi and Goose too, and the choice is kept for that folder alone. On oMLX, oMLX sets up the harnesses it knows for the model; the app sets up the others itself on every engine, oMLX included, as it sets up every harness on Ollama and on an endpoint: for that chat alone, without writing a file of the harness's own. When a newer version of a harness is out, a line under **Harness** says so, and **Update…** runs the harness's own update in the window. Every harness but OpenClaw runs in the Chat view too, as Qwen Code does below.

<p align="center"><picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/images/harness-dark.png">
  <img src="docs/images/harness-light.png" alt="A Qwen Code chat in the Chat view: the edit to the checkout form it was allowed to make, the checkout tests it ran, which passed, and its reply with a code block; the sidebar with Qwen beside its chat" width="840">
</picture></p>

### Instructions

**Instructions** in a project's details says which instructions the project has, such as `AGENTS.md · 15 lines`, and warns when a harness would miss them. **Edit…** opens them: **In the Project** is the folder's AGENTS.md, which the app writes only when you press **Save**, and **Just for Me** is yours alone, kept in the app and given to the harness when a chat starts. **Read By** says what each of the eleven harnesses makes of them, and why one misses them. Claude Code reads AGENTS.md beside CLAUDE.md in every chat the app starts, and a folder with only a CLAUDE.md can have it read by every harness that can, with no file changed.

<p align="center"><picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/images/instructions-dark.png">
  <img src="docs/images/instructions-light.png" alt="Instructions for design-system: In the Project and Just for Me, the project's AGENTS.md with its build steps and rules, and Read By, where Claude Code, Codex, OpenCode, Pi, Oh My Pi, Copilot CLI, Qwen Code, Goose, Hermes Agent and Mistral Vibe each read AGENTS.md" width="840">
</picture></p>

### Models, memory and the status bar

Under **Model** in a project's details, one line says whether the model is loaded, the context window the harness gets, the memory the model takes and how fast it answers, with **Load** or **Unload** beside it. The model list (M) shows every model with its size and speed, the memory in use, and which one needs more memory than oMLX may use. Under a running chat the status bar starts with the engine and the model, then the effort, how much of the context window the conversation takes, tokens a second, prefill, and the Mac's CPU, GPU and memory; a right-click chooses which of them it shows.

<p align="center"><picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/images/models-dark.png">
  <img src="docs/images/models-light.png" alt="Choose Model: the engine's models, loaded, on disk and too large, each with its context window, memory and speed, and 41 of 48 GB in use" width="840">
</picture></p>

### Check Setup

**Window › Check Setup…** (⇧⌘K) checks in one window what a project's chats need: that the engine answers and the model is loaded, that the model really makes tool calls, with one short test request, that the harness expects no larger context window than the engine gave the model, that the model fits in memory, which harnesses have an update, and settings files of the harnesses that could send chats elsewhere. Each row that needs a look says why and offers the fix, such as **Load**, **Update…** or **Use 256K** for Codex's window. The bar over a chat that stopped because of its engine opens it too. [Check Setup](docs/guide.md#check-setup) in the guide has every check.

<p align="center"><picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/images/check-setup-dark.png">
  <img src="docs/images/check-setup-light.png" alt="Check Setup for a project with Codex on oMLX: the engine answers, the model is loaded and fits in memory, tool calls work, Codex knows the model's window, and Claude Code has an update" width="840">
</picture></p>

### Browser for agents

A chat can have a browser beside it (⌥⌘B). The agent opens your dev server there, reads the page, clicks, types, and reads the console and the page's requests, so that it can check what it builds. A second pointer with the harness's name shows each click, and while the agent works in the page your scroll waits, so that it doesn't lose its place. **Take Over** makes the browser yours at any time, and **Point at Element** (⇧⌘C) types a line about the element you click into the chat. Pages on your Mac open at once; any other site asks you first.

<p align="center"><picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/images/browser-dark.png">
  <img src="docs/images/browser-light.png" alt="A Claude Code chat in the Chat view beside its browser: the browser steps it took, folded into rows, and its pointer on Add to Cart in a shop on this Mac, with the capsule Clicking Add Notebook to Cart" width="840">
</picture></p>

### Network

The Network button in the toolbar shows what the shown chat has reached, beside the chat in the browser's place: the hosts off your Mac, why each was reached (the harness's telemetry or update check, a tool, a command) and how much went each way, with the local model apart. On top, **Block Internet** keeps the chat's harness, and everything it runs, off the internet while the local model stays reachable, and **Quiet** asks the harness, through its own switches, not to send telemetry or look for updates. **Window › Network History…** sums the connections over days and months.

<p align="center"><picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/images/network-dark.png">
  <img src="docs/images/network-light.png" alt="A Claude Code chat in the Chat view that read WCAG 2.2 and looked for a newer wcag-contrast, beside its Network tab: the hosts it reached, each with why, a web page it read or a command it ran, and how much went each way, with Block Internet and Quiet on top and the local model apart" width="840">
</picture></p>

### Worktrees

**Worktree…** beside New Chat (⌥⌘N) starts a chat on a new branch, in a git worktree beside the repository, so that two chats can change one project without getting in each other's way. The worktree is a project of its own from then on, with the model, the harness and the launch options of the one it came from, and its chats are listed under the repository with the branch's name. The project's header shows the branch and how many changes are not committed. The launcher never removes a worktree or a branch.

### Harness Benchmark

**Window › Harness Benchmark** (⇧⌘B) gives harnesses the same coding tasks on your Mac, on one model or several to see which harness suits which model. Each run works in a sandbox, and hidden tests score what each harness left. **Quick**, the default, takes four tasks and about half an hour per harness; **Standard** and **Full** take eleven and twenty. Every harness but Hermes Agent can take part, and the window says why Hermes can't. The result shows what each harness solved, its time and tokens per task solved, the tests it broke that had passed before, whether it ran the project's tests, and what all that means in a few plain sentences. From a project's **Harness** and **Model** rows, **Compare Harnesses on *model*…**, **Which Harness Suits *model*?…** and **Compare Models for *harness*…** open the window set up for that question. [The Harness Benchmark](docs/guide.md#the-harness-benchmark) in the guide has the rest, and [How the benchmark works](docs/guide.md#how-the-benchmark-works) what a result can and can't tell you.

<p align="center"><picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/images/benchmark-dark.png">
  <img src="docs/images/benchmark-light.png" alt="A Harness Benchmark result of four harnesses on one model: what the results say and a summary per harness" width="840">
</picture></p>

### Software Update

Once a day the app asks GitHub for a newer release and installs it when you say so, after checking that it is signed by the same team and notarized by Apple; **Settings › About** turns the check off or chooses Stable or Beta versions.

The [full guide](docs/guide.md) has the rest: every key, the Terminal menu, launch options, Claude Code's settings, what each engine tells the window, and every pane of Settings.

## What stays on your Mac

- The app talks to oMLX and Ollama on this Mac alone. A custom endpoint on another computer gets nothing until you agree that chats go there, and its key stays in the Keychain.
- It reads the harnesses' records of conversations and oMLX's usage history read-only, and takes of a conversation only what it shows, such as its title, size, model and token counts.
- Its own state is in `~/.config/shellstar`: your projects and their settings, the open chats with what each Chat view's composer holds (words you have not sent and queued messages), the titles of Chat-view conversations, and the pictures you paste or drop into a chat, kept in `attachments` for 30 days and readable by you alone.
- For a project's branch and changes it runs `git status` with the repository's own hooks and filters switched off, so that looking at a folder runs no code from it.
- The hooks through which a harness says that its chat waits pass on only the state, one short line and token counts, never a prompt, a reply or a tool's output, over a socket that only your user can open. To notice a chat that goes in circles they add fingerprints of each tool call, made with a key of that run's own, the tool's name, a command's first words and an edited file's name. The notification is made on your Mac and sent nowhere.
- Check Setup's test of tool calls is one short request with a fixed prompt to the project's engine, sent only to a model that is loaded already. Of the harnesses' settings files it reads only the names of keys, never a value.
- The browser for agents keeps each project's website data apart from Safari and from other projects, clears it when you ask, and a program outside the window's chats gets no browser. The one exception is a command Hermes Agent runs for one of its chats there, which carries a pass for that chat's project. Hermes's skills folder gets the browser's skill only when you turn it on in Settings.
- Two requests leave your Mac on their own, once a day each: to the npm registry for the newest version of the harness you are looking at, and to GitHub for Shellstar's releases. Each names only the package or the repository, and each has its switch in Settings.
- The Harness Benchmark runs only when you press **Start**, in a sandbox with no network but the engine, and a result leaves the Mac only when you export it and send it yourself.
- What Claude Code, its tools and your project scripts connect to is up to them. **Watch Network Traffic** shows you what that is, through a proxy on this Mac of each chat's own that sees hosts and bytes and never what is inside, and **Block Internet** keeps a chat to this Mac.

[What stays on your Mac](docs/guide.md#what-stays-on-your-mac) in the guide names every file the app reads and every request it makes.

## Development

The app is plain Swift 6 (SwiftUI and AppKit) compiled with `swiftc`, without an Xcode project. Its one dependency is [SwiftTerm](https://github.com/migueldeicaza/SwiftTerm), pinned in `TerminalKit/`. Building needs Xcode 27.

```bash
git clone https://github.com/Scorpio3310/shellstar.git && cd shellstar
./build-app.sh     # the app, in build/Shellstar-<version>.app
./Tests/run.sh     # the checks, against a stub for oMLX
./Tests/demo.sh    # the app with example projects and pretend chats
```

The checks use throwaway data, run no model and read none of your conversations. [Building and checking](docs/how-it-works.md#building-and-checking) has the rest: signing, the browser's checks and bench, the demo and the pictures in this README, releases, and the layout of the repository.

## License

MIT. See [LICENSE](LICENSE). SwiftTerm is MIT as well. Its notice is in [THIRD-PARTY-NOTICES.md](THIRD-PARTY-NOTICES.md).

## Acknowledgments

- [SwiftTerm](https://github.com/migueldeicaza/SwiftTerm) by Miguel de Icaza: the terminal every chat runs in, built through `TerminalKit/` and linked into the app.
- [oMLX](https://github.com/jundot/omlx): the engine Shellstar starts first, whose `omlx-cli launch` sets up the harnesses for its models. The layout of this README follows oMLX's.
- [Ollama](https://ollama.com), [llama.cpp](https://github.com/ggml-org/llama.cpp)'s llama-server and [LM Studio](https://lmstudio.ai): the other engines Shellstar can run chats on.
- The harnesses it starts: Claude Code, Codex, OpenCode, OpenClaw, Hermes Agent, Pi, Mistral Vibe, Copilot CLI, Qwen Code, Oh My Pi and Goose.

## Not affiliated

This is an independent project. It is not made, endorsed or supported by Anthropic, OpenAI, GitHub, Alibaba's Qwen team, Mistral AI or Nous Research, nor by the people behind OpenCode, OpenClaw, Pi, Oh My Pi, Goose, oMLX, Ollama, llama.cpp or LM Studio. Claude and Claude Code are trademarks of Anthropic; the names of the other harnesses, engines and models belong to their owners.
