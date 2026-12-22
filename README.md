<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/images/icon-dark.png" width="140">
    <source media="(prefers-color-scheme: light)" srcset="docs/images/icon-light.png" width="140">
    <img alt="Shellstar" src="docs/images/icon-light.png" width="140">
  </picture>
</p>

<h1 align="center">Shellstar</h1>
<p align="center"><b>Your coding agents, on your own Mac</b><br>Claude Code, Codex, OpenCode and eight more harnesses on a model that runs on your Mac, through oMLX, Ollama or a server of your own. One native window for every project and every chat, as a conversation you can read or in its terminal.</p>

<p align="center"><a href="https://github.com/Scorpio3310/shellstar/releases/latest"><img src="https://img.shields.io/badge/Download-Shellstar%20for%20Mac-0A84FF?style=for-the-badge&logo=apple&logoColor=white" alt="Download Shellstar for Mac"></a></p>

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
  <img src="docs/images/hero-light.png" alt="The Shellstar window: a Claude Code chat in the Chat view that made the dark primary button readable, with its five steps folded into one line, the new colours in a code block, the two files it changed with Undo, Review and Commit…, and the composer with the model and Ask First; the sidebar with four projects, one chat at work, two finished and one that asks Run npm test -- auth?, with the bell over them; and the status bar with the engine, the context, the speed and the model's memory" width="840">
</picture></p>

## Why Shellstar

A coding harness is the program that lets a model work in your project: read the files, change them, run the tests. Claude Code is one. Shellstar starts the one you choose on a model of your own and keeps every chat in view.

<table>
<tbody><tr>
<td valign="top" width="50%"><picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/images/why-local-dark.png">
  <source media="(prefers-color-scheme: light)" srcset="docs/images/why-local-light.png">
  <img src="docs/images/why-local-light.png" alt="The foot of a chat: the two files it changed, the composer with the model, Qwen3.8-27B-oQ4e-mtp, and Ask First, and the status bar: oMLX, Context 19K of 256K, Writes 58 tok/s, Model 17 of 48 GB" width="400">
</picture><br><b>Runs on your Mac</b><br>Claude Code, Codex and nine more harnesses work on a model of your own, through oMLX, Ollama or your own server. No API key, no bill per token, and your code is not sent to a cloud model.</td>
<td valign="top" width="50%"><picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/images/why-harnesses-dark.png">
  <source media="(prefers-color-scheme: light)" srcset="docs/images/why-harnesses-light.png">
  <img src="docs/images/why-harnesses-light.png" alt="The panel of harness, model and engine: oMLX, Ollama and Custom Endpoint at the top, Claude Code, Codex, OpenCode, Hermes Agent, Pi, Qwen Code, Oh My Pi and Goose on the left, the models with their context windows on the right, one of them grey because Claude Code needs more" width="400">
</picture><br><b>Eleven harnesses, one click</b><br>Each folder remembers its engine, harness and model. Write your task and press Return: no launch command to type, in any of them.</td>
</tr></tbody>
<tbody><tr>
<td valign="top" width="50%"><picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/images/why-chat-dark.png">
  <source media="(prefers-color-scheme: light)" srcset="docs/images/why-chat-light.png">
  <img src="docs/images/why-chat-light.png" alt="A Qwen Code chat in the Chat view, with Chat and Terminal in the toolbar: a line for each file it read and each edit it was allowed to make, the checkout tests it ran, 9 passed, and its reply with a code block" width="400">
</picture><br><b>One Chat view for every harness</b><br>Every harness but OpenClaw reads as a conversation: steps fold into rows, approvals and plans are cards, and @ adds a file. ⌘J shows the same chat in its terminal.</td>
<td valign="top" width="50%"><picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/images/why-sidebar-dark.png">
  <source media="(prefers-color-scheme: light)" srcset="docs/images/why-sidebar-light.png">
  <img src="docs/images/why-sidebar-light.png" alt="The sidebar: the bell with the number of chats that need you and New Chat over four projects and their chats, one at work, one going in circles that says Same error 5×, one finished, and one that asks Run npm test -- auth?" width="400">
</picture><br><b>Every chat at a glance</b><br>Your projects and their chats in one list: which one works, which waits for you and what it asks, which goes in circles.</td>
</tr></tbody>
<tbody><tr>
<td valign="top" width="50%"><picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/images/why-instructions-dark.png">
  <source media="(prefers-color-scheme: light)" srcset="docs/images/why-instructions-light.png">
  <img src="docs/images/why-instructions-light.png" alt="Instructions for design-system: the project's AGENTS.md, and Read By, which says how Claude Code, Codex, OpenCode, Pi and the other harnesses read it" width="400">
</picture><br><b>Instructions once, for every harness</b><br>Write a project's AGENTS.md, or notes just for you, and every harness that can read them gets them when a chat starts. Read By says which can, and how.</td>
<td valign="top" width="50%"><picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/images/why-network-dark.png">
  <source media="(prefers-color-scheme: light)" srcset="docs/images/why-network-light.png">
  <img src="docs/images/why-network-light.png" alt="The Network page: 3 sites were reached and 1 is blocked, the switches Block Internet and Skip Statistics and Updates, and Your Sites, where youtube.com is blocked and github.com is not" width="400">
</picture><br><b>See what goes online</b><br>Each chat says whether anything leaves your Mac, and lists the sites it reaches and why. Block Internet keeps a harness and what it runs to your Mac, and Skip Statistics and Updates asks it to do without both.</td>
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
  <img src="docs/images/why-benchmark-light.png" alt="The Harness Benchmark's table with example figures: five models from 4B to 120B across, the tasks down, the hardest first, and for each whether it was solved every time, sometimes or never" width="400">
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

1. Open Shellstar. The window says what a chat needs and what of it is there: the engine, a harness and a model. Where something is missing, the way to it is beside it.
2. Choose a folder with **Open Folder…**, or drop one on the window. Its page opens, with a field for your first task.
3. Choose the harness and the model in the field, write what you want done, and press **Return**. The folder remembers both.

[First start](docs/guide.md#first-start) in the guide says what each row means.

<p align="center"><picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/images/welcome-dark.png">
  <img src="docs/images/welcome-light.png" alt="The welcome screen: the Engine, oMLX, Harness and Models rows, Compare Harnesses, notifications and the update check, and Check Setup, Just Chat and Open Folder" width="840">
</picture></p>

## Features

### A project's page

A project is a folder, and its page is where a chat begins: write the task, choose the harness, the model and the engine by their names in the field, and press Return.

<p align="center"><picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/images/page-dark.png">
  <img src="docs/images/page-light.png" alt="A project's page: What should Claude Code do in design-system?, and the field with a task in it, Claude Code, Qwen3.8-27B and oMLX by their names, Ask First, the branch and Send; under it that the model is loaded, the project's AGENTS.md and Project Settings…, and two things to begin with, Explain this project and Run the tests" width="840">
</picture></p>

### The Chat view

A new chat opens as a conversation. Its steps fold into rows that say what each came to, such as "12 passed". Approvals, questions and plans are cards, with the whole command or the edit's diff. A turn that changed files ends with **Undo**, which puts them all back, and **Review**, where you take back only what you don't want. With [Check After Each Turn](docs/guide.md#check-after-each-turn) your own tests say whether it is really done. **Chat | Terminal** (⌘J) shows the same conversation in its terminal and back; OpenClaw alone stays in its terminal.

<p align="center"><picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/images/chat-dark.png">
  <img src="docs/images/chat-light.png" alt="A Claude Code chat in the Chat view that found why the sign-in loops, changed the cookie the session is read from, and asks before it runs npm test -- auth, with Deny, Allow Commands Like This in This Project and Allow Once; under it the file it changed with Review, and the composer" width="840">
</picture></p>

### Many chats at once

Each chat stays in the sidebar under its project until you close it. One that asks, finishes, stops or [goes in circles](docs/guide.md#when-a-chat-may-be-stuck) while you are elsewhere gets a sign, a number on the Dock icon and a notification that takes you there. Chats on one engine take turns, so that each is answered at full speed, and [Run Later](docs/guide.md#run-later) works through a list of tasks overnight. A project's page has the earlier conversations of every harness, and **Search Inside Chats**, once you turn it on, finds what was said in them.

A chat in a worktree (⌥⌘N) works on a branch of its own, beside the others. **Commit…**, **Merge Back…** and **Remove Worktree…** then [take its work home](docs/guide.md#git-worktrees-and-your-editor).

<p align="center"><picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/images/plan-dark.png">
  <img src="docs/images/plan-light.png" alt="A Claude Code chat in Plan mode whose plan waits on an orange card, with Keep Planning, Accept Edits and Start; in the sidebar its row has a bell and asks Start on the plan?, and a chat in another project asks Run npm test -- auth?" width="840">
</picture></p>

### Just a question

A chat needs no project. **Just Chat**, or **File › New Chat Without a Project** (⌃⌘N), brings a page to write your question on, and a shortcut you record brings up a small window for it [over any app](docs/guide.md#chats-without-a-project). When it turns into work, **Go On in a Project…** opens a chat there with a summary and the files it made.

### Engines, harnesses and instructions

Every project has its own [engine](docs/guide.md#engines), [harness](docs/guide.md#harnesses), model and [instructions](docs/guide.md#instructions). oMLX, Ollama and a server such as llama-server or LM Studio run the models. The harnesses are Claude Code, Codex, OpenCode, OpenClaw, Hermes Agent, Pi, Mistral Vibe, Copilot CLI, Qwen Code, Oh My Pi and Goose; where npm has a newer version of one, the project says so, and **Update…** runs the harness's own update. When the Chat view can't follow a new version, the chat [goes on in its terminal](docs/guide.md#updating-a-harness).

### Models, memory and the status bar

The model list (⌘K) shows every model with its size and speed, the memory in use, and which one needs more than the engine may take. The status bar under a chat says in words how full the context is, how fast the model writes, and what the Mac's CPU, GPU and memory are doing. Click the context to see what fills it.

<p align="center"><picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/images/models-dark.png">
  <img src="docs/images/models-light.png" alt="Choose Model: the engine's models, loaded, on disk and too large, each with its context window, memory and speed, and 41 of 48 GB in use" width="840">
</picture></p>

### Check Setup

**Window › Check Setup…** (⇧⌘K) tests what a project's chats need: that the engine answers, that the model is loaded, fits in memory and really makes tool calls, and that no settings file of a harness sends chats elsewhere. Each row that needs a look says why and offers the fix.

<p align="center"><picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/images/check-setup-dark.png">
  <img src="docs/images/check-setup-light.png" alt="Check Setup for a project with Claude Code on oMLX, where everything checks out: the engine answers, the model is loaded and fits in memory, tool calls work, Claude Code knows the model's window, the Mac has memory to spare, and Keep to This Folder holds" width="840">
</picture></p>

### Browser for agents

A chat can have a browser beside it (⌥⌘B). The agent opens your dev server there, reads the page, clicks, types and reads the console, while a second pointer with the harness's name shows each step. **Take Over** makes the browser yours at any time, and **Point at Element** (⇧⌘C) tells the agent which element you mean. Pages on your Mac open at once; any other site asks you first. Every harness but OpenClaw can use it, though [a small model doesn't always do so by itself](docs/guide.md#the-browser-for-agents).

<p align="center"><picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/images/browser-dark.png">
  <img src="docs/images/browser-light.png" alt="A Claude Code chat in the Chat view beside its browser: a line for each step, Opened, Clicked Products and Clicked Add Mug to Cart with what came of it, and its pointer on Add to Cart in a shop on this Mac, with the capsule Clicking Add Notebook to Cart" width="840">
</picture></p>

### Network

The Network page says whether anything leaves your Mac, which sites a chat has reached and why, and how much went each way. **Block Internet** runs the harness and the programs it starts in a sandbox that reaches this Mac and the local model alone. It doesn't cover a proxy or tunnel that already runs on this Mac; [the guide](docs/guide.md#network) says what else is outside it. With **Your Sites** you block single sites instead, for one chat or for a project's new chats. **Skip Statistics and Updates** asks the harness, through its own switches, not to send usage statistics or look for updates.

**Keep to This Folder** holds a project's chats in a sandbox of their own: they change files only in the project, and read neither your keys nor your other projects. Then they can also work without asking. [What it holds, and what it doesn't](docs/guide.md#keep-to-this-folder), is in the guide.

<p align="center"><picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/images/network-dark.png">
  <img src="docs/images/network-light.png" alt="A Claude Code chat in the Chat view that looked whether the checkout should use zod, beside its Network page: 3 sites were reached and 1 is blocked, the switches Block Internet and Skip Statistics and Updates, Your Sites, where youtube.com is blocked and github.com is not, and who went where: git ls-remote, npm view and the pages it read, with how much went each way and www.youtube.com blocked" width="840">
</picture></p>

### Harness Benchmark

**Window › Harness Benchmark** (⇧⌘B) gives harnesses the same coding tasks on your Mac, on one model or several. Each run works in a sandbox, and hidden tests score what it left. **Quick**, the default, takes four tasks and about half an hour per harness. The result shows in a table which tasks each model and harness solved and why the others failed, with time and tokens, and says [what that can and can't tell you](docs/guide.md#how-the-benchmark-works). A turn of your own can be [kept as a task](docs/guide.md#my-tasks).

<p align="center"><picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/images/benchmark-dark.png">
  <img src="docs/images/benchmark-light.png" alt="A Harness Benchmark result with example figures for five made-up models: Largest-120B solved all 11 tasks, the table of tasks and models, and beside it why one run failed: 6 of 11 hidden tests pass, its last steps and the beginning of its change to transfers.py" width="840">
</picture></p>

<p align="center"><sub>Example figures, for models that don't exist.</sub></p>

The [full guide](docs/guide.md) has the rest: every key, the Terminal menu, launch options, Claude Code's settings, Software Update, and every pane of Settings.

## What stays on your Mac

- **Your code and your conversations.** The model runs on your Mac, and the app itself sends neither anywhere. Ollama's cloud models are marked **Cloud** and never chosen for you. A server of yours on another computer gets nothing until you agree that chats go there, and its key stays in the Keychain.
- **What the app reads.** The harnesses' records of conversations and oMLX's usage history, read-only. It takes what it shows, such as titles, sizes, models and token counts. For a project's branch and changes it runs `git status` with the repository's own hooks and filters switched off. **Commit…**, **Merge Back…** and **Remove Worktree…** change a repository only when you choose them, and nothing is ever pushed.
- **What it keeps.** Its state is in `~/.config/shellstar`, readable by you alone: your projects and their settings, the open chats with what each composer holds and their last turns that failed or were stopped, and the pictures you add to a chat, for 30 days. For **Undo** it keeps copies of a project's files from before and after each turn, for 7 days, until you switch that off. The network history and the benchmark's results stay on this Mac as well, until you export one. If you turn on **Search Inside Chats**, it also keeps an index of what you and the models wrote, readable by you alone, without tools' output, thinking or what looks like a key; **Delete Index…** in Settings removes it.
- **What it asks the internet by itself.** Two things a day, each with its switch in Settings: the npm registry for the newest version of the harness you are looking at, and GitHub for Shellstar's releases. The requests name the package, or the repository and Shellstar's version, and nothing else.
- **What harnesses report to it.** That a chat works, waits, finished or failed, with one short line and token counts, and of a tool call its name, a command's first words, an edited file's name and a fingerprint. Never a prompt, a reply or a tool's output. It comes over a socket that only your user can open.
- **The agent's browser** keeps each project's website data apart from Safari and from other projects, and clears it when you ask.
- **What a harness, its tools and your scripts connect to is up to them.** The Network page shows you, and **Block Internet** keeps a harness and what it runs to this Mac, within the limits above.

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
