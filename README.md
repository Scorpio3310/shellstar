<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/images/icon-dark.png" width="96">
    <source media="(prefers-color-scheme: light)" srcset="docs/images/icon-light.png" width="96">
    <img alt="Shellstar" src="docs/images/icon-light.png" width="96">
  </picture>
</p>

<h1 align="center">Shellstar</h1>
<p align="center"><b>Coding agents on local models, in one Mac window</b><br>Give Claude Code, Codex, OpenCode or one of eight more a task, on a model that runs on your own Mac.<br>See what each one does and what it connects to, and keep only the changes you want.</p>

<p align="center"><a href="https://github.com/Scorpio3310/shellstar/releases/latest"><picture><source media="(prefers-color-scheme: dark)" srcset="https://img.shields.io/badge/Download-Shellstar%20for%20Mac-ffffff?style=for-the-badge&logo=apple&logoColor=white"><img src="https://img.shields.io/badge/Download-Shellstar%20for%20Mac-000000?style=for-the-badge&logo=apple&logoColor=white" alt="Download Shellstar for Mac"></picture></a></p>

<p align="center">
  <a href="https://github.com/Scorpio3310/shellstar/releases/latest"><picture><source media="(prefers-color-scheme: dark)" srcset="https://img.shields.io/github/v/release/Scorpio3310/shellstar?label=version&color=ffffff"><img src="https://img.shields.io/github/v/release/Scorpio3310/shellstar?label=version&color=000000" alt="Latest version"></picture></a>
  <picture><source media="(prefers-color-scheme: dark)" srcset="https://img.shields.io/badge/macOS-26%2B-ffffff?logo=apple&logoColor=white"><img src="https://img.shields.io/badge/macOS-26%2B-000000?logo=apple&logoColor=white" alt="macOS 26 or later"></picture>
  <a href="LICENSE"><picture><source media="(prefers-color-scheme: dark)" srcset="https://img.shields.io/badge/licence-MIT-ffffff"><img src="https://img.shields.io/badge/licence-MIT-000000" alt="Licence: MIT"></picture></a>
</p>

<p align="center">Free and open source, under the MIT licence. For an Apple silicon Mac with macOS 26 or later.<br>You bring the agent and the model, on <a href="https://github.com/jundot/omlx">oMLX</a>, <a href="https://ollama.com">Ollama</a>, <a href="https://github.com/incoai/splash">Splash</a>, LM Studio or llama-server.</p>

<p align="center"><picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/images/hero-dark.png">
  <img src="docs/images/hero-light.png" alt="The Shellstar window: Chats, the projects and their chats in the sidebar, a Claude Code chat at work, with its steps in one line between two texts, the test it runs, the 2 files changed in this chat and the composer, over it Aster, a small violet star at a screen, Chat and Terminal and the button for the side pane at the top, and the status bar with the engine, the context, the speed and the model's memory" width="840">
</picture></p>

<p align="center">
  <a href="#how-it-works">How it works</a> ·
  <a href="#why-shellstar">Why Shellstar</a> ·
  <a href="#install">Install</a> ·
  <a href="#quickstart">Quickstart</a> ·
  <a href="#features">Features</a> ·
  <a href="docs/guide.md">Full guide</a> ·
  <a href="#development">Development</a>
</p>

## How it works

A coding agent is the program that lets a model work in your project: read the files, change them, run the tests. Claude Code is one. An engine, such as oMLX, Ollama or Splash, runs the model. You bring all three. Shellstar starts the agent on your model, shows what it does and lists the sites it reaches. The app, and the rest of this page, call an agent a **harness**.

<p align="center"><picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/images/how-it-works-dark.png">
  <img src="docs/images/how-it-works-light.png" alt="How the parts fit together. On your Mac: Shellstar, with your chats, what each one does and what it reaches, stands around the agent, such as Claude Code, Codex or OpenCode, which reads and changes your files and runs the tests. The agent talks to the engine, such as oMLX, Ollama, Splash, LM Studio or llama-server, which runs the model you chose. You bring the agent, the engine and the model. One line leaves the Mac, from the agent through the switch Block Internet to the internet, for pages, packages and statistics: listed for each chat, or blocked" width="840">
</picture></p>

The engine can go online too, for models or a web search. A chat with **Block Internet** can't use it for that.

## Why Shellstar

<table>
<tbody><tr>
<td valign="top" width="50%"><picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/images/why-local-dark.png">
  <source media="(prefers-color-scheme: light)" srcset="docs/images/why-local-light.png">
  <img src="docs/images/why-local-light.png" alt="The foot of a chat at work: the composer with the harness, the model with a green dot, as it is in memory, the effort High and Ask First, Aster over it, and the status bar with oMLX, the context, the writing speed and the model's memory" width="400">
</picture><br><b>Runs on your Mac</b><br>The model runs on oMLX, Ollama, Splash or your own server. No API key, no bill per token, and your code is not sent to a cloud model.</td>
<td valign="top" width="50%"><picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/images/why-network-dark.png">
  <source media="(prefers-color-scheme: light)" srcset="docs/images/why-network-light.png">
  <img src="docs/images/why-network-light.png" alt="The Network page: Only registry.npmjs.org can be reached, with the switches Block Internet, which is on, and Local Network, and Your Sites, where registry.npmjs.org is allowed" width="400">
</picture><br><b>See what goes online</b><br>Each chat says whether anything leaves your Mac, and lists the sites it reaches and why. Block Internet keeps a harness and what it runs to your Mac.</td>
</tr></tbody>
<tbody><tr>
<td valign="top" width="50%"><picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/images/why-harnesses-dark.png">
  <source media="(prefers-color-scheme: light)" srcset="docs/images/why-harnesses-light.png">
  <img src="docs/images/why-harnesses-light.png" alt="The harness's button in the field with its list open: Claude Code, Codex, OpenCode, Hermes Agent, Pi, Qwen Code, Oh My Pi and Goose, and More Harnesses… with 3 to install" width="400">
</picture><br><b>Eleven harnesses, one click</b><br>Each folder remembers its engine, harness and model. Write your task and press Return, with no launch command to type.</td>
<td valign="top" width="50%"><picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/images/why-chat-dark.png">
  <source media="(prefers-color-scheme: light)" srcset="docs/images/why-chat-light.png">
  <img src="docs/images/why-chat-light.png" alt="A Claude Code chat in the Chat view: what it did in one line, Read 2 files, ran a command, then 3 agents at work, each with its task, what it runs now, its time and Stop, and at the foot Aster with three small stars" width="400">
</picture><br><b>One Chat view for every harness</b><br>Every harness but OpenClaw reads as a conversation: steps fold into one line, agents at work share a frame, and approvals and plans are cards. ⌘J shows the same chat in its terminal.</td>
</tr></tbody>
<tbody><tr>
<td valign="top" width="50%"><picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/images/why-sidebar-dark.png">
  <source media="(prefers-color-scheme: light)" srcset="docs/images/why-sidebar-light.png">
  <img src="docs/images/why-sidebar-light.png" alt="The sidebar: Chats, then four projects and their chats, one at work, one going in circles, one finished, and one that asks Run npm test -- auth?" width="400">
</picture><br><b>Every chat at a glance</b><br>Your projects and their chats in one list: which one works, which waits for you and what it asks, which goes in circles.</td>
<td valign="top" width="50%"><picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/images/why-instructions-dark.png">
  <source media="(prefers-color-scheme: light)" srcset="docs/images/why-instructions-light.png">
  <img src="docs/images/why-instructions-light.png" alt="Instructions for design-system: the project's AGENTS.md, and Read By, which says how each harness reads it" width="400">
</picture><br><b>Instructions once, for every harness</b><br>Write a project's AGENTS.md, or notes just for you, and every harness that can read them gets them when a chat starts.</td>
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
  <img src="docs/images/why-benchmark-light.png" alt="The Harness Benchmark's table with example figures: five models across, the tasks down, the hardest first, and for each whether it was solved every time, sometimes or never" width="400">
</picture><br><b>Know which harness works best</b><br>The Harness Benchmark gives them the same tasks on your model, and shows which each solved and why the others failed.</td>
</tr></tbody>
</table>

Native Swift and SwiftUI, signed and notarized by Apple, and it updates itself.

## Install

Download `Shellstar-<version>.dmg` from the [Releases](https://github.com/Scorpio3310/shellstar/releases) page, open it and drag **Shellstar** to Applications. To build it yourself, see [Development](#development).

It needs:

- An Apple silicon Mac with macOS 26 or later.
- An engine: [oMLX](https://github.com/jundot/omlx) in Applications with a model of 48K context or more, [Ollama](https://ollama.com), [Splash](https://github.com/incoai/splash) on an M3 or later, or a server of your own such as llama-server or LM Studio.
- A harness: Claude Code as `claude` in your login shell, or another harness that the engine can start.

## Quickstart

1. Open Shellstar. The first time, the **First Steps** go through the harness and the model with you, say how to get what is missing, and let you choose how it looks and what may go online.
2. Choose a folder with **Open Folder…**, or drop one on the window, and its page opens. Or begin without one.
3. Write what you want done and press **Return**. The folder remembers the harness and the model.

[First start](docs/guide.md#first-start) in the guide goes through each step.

<p align="center"><picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/images/welcome-dark.png">
  <img src="docs/images/welcome-light.png" alt="The first of the First Steps, Your harness and model: at the left the harnesses, with Claude Code chosen over Codex and Pi, and the models of oMLX, which is running, with the one in memory chosen and 29 of 48 GB taken, then Later and Continue; at the right an example of a chat that reads a file, with Aster over the composer" width="840">
</picture></p>

## Features

### A project's page

A project is a folder, and its page is where a chat begins, also with **+** and **New Chat**: write the task, choose the harness, the model and how freely it works in the field, and press Return. The row under the field says what the project's chats reach, which command checks them, and which instructions and options they get, and at its end on which branch they work, or in which worktree.

<p align="center"><picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/images/page-dark.png">
  <img src="docs/images/page-light.png" alt="A project's page: New chat in coffee-store, the field with a task, the harness, the model, which is in memory, the effort and Ask First, on the tray that says what the chats are given: Files anywhere, Internet allowed, No instructions, npm test passed, No launch options and, at its end, main with 2 changes, then the project's chats: one that asks, one at work in a worktree and two that are done" width="840">
</picture></p>

### The Chat view

A new chat opens as a conversation. Its steps fold into one line between two texts, such as "Read 2 files, ran a command", which opens to each of them. Approvals, questions and plans are cards, with the whole command or the edit's diff. A turn that changed files ends with **Undo**, which puts them all back, and **Review**, where you take back only what you don't want. With [Check After Each Turn](docs/guide.md#check-after-each-turn) your own tests say whether it is really done.

**Chat | Terminal** (⌘J) shows the same conversation in its terminal. OpenClaw alone stays there.

<p align="center"><picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/images/chat-dark.png">
  <img src="docs/images/chat-light.png" alt="A Claude Code chat that found why the sign-in loops, and asks before it runs npm test -- auth: Deny, Allow Commands Like This in This Project and Allow Once; Aster over the composer has an exclamation mark" width="840">
</picture></p>

### Many chats at once

The sidebar has every open chat under its project. One that asks, finishes, stops or [goes in circles](docs/guide.md#when-a-chat-may-be-stuck) while you are elsewhere gets a sign, and a notification takes you there. Chats on one engine take turns, so that each is answered at full speed, and [Run Later](docs/guide.md#run-later) works through a list of tasks overnight. **Search Inside Chats**, once you turn it on, finds what was said in earlier ones.

A chat in a worktree (⌥⌘N) works on a branch of its own, beside the others. **Commit…**, **Merge Back…** and **Remove Worktree…** then [take its work home](docs/guide.md#git-worktrees-and-your-editor).

<p align="center"><picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/images/plan-dark.png">
  <img src="docs/images/plan-light.png" alt="A Claude Code chat in Plan mode whose plan waits on a card, with Keep Planning, Accept Edits and Start; in the sidebar two chats have a bell and say what they ask" width="840">
</picture></p>

### Just a question

A chat needs no project. **New Chat Without a Project** (⌃⌘N) brings a page to write your question on, and a shortcut you record brings up a small window for it [over any app](docs/guide.md#chats-without-a-project). When it turns into work, **Go On in a Project…** takes it along.

### Engines, harnesses and instructions

Every project has its own [engine](docs/guide.md#engines), [harness](docs/guide.md#harnesses), model and [instructions](docs/guide.md#instructions). The engine is oMLX, Ollama, Splash, or a server such as llama-server or LM Studio. The harnesses are Claude Code, Codex, OpenCode, OpenClaw, Hermes Agent, Pi, Mistral Vibe, Copilot CLI, Qwen Code, Oh My Pi and Goose; where npm has a newer version of one, the project says so, and **Update…** runs the harness's own update.

### Models, memory and the status bar

The model list (⇧⌥⌘K) shows every model with its size, and which one needs more than the engine may take. The status bar under a chat says in words how full the context is, how fast the model writes, how much memory it takes, and how busy the Mac is. Where [an engine](docs/guide.md#engines) on your Mac doesn't say, Shellstar measures the memory and counts the speed itself, with an **≈** before it.

<p align="center"><picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/images/models-dark.png">
  <img src="docs/images/models-light.png" alt="Models: the engine's models, loaded, on disk and too large, each with its context window, memory and speed" width="840">
</picture></p>

### Check Setup

**Window › Check Setup…** (⇧⌘K) tests what a project's chats need: that the engine answers, that the model fits in memory and really makes tool calls, and that no settings file sends chats elsewhere. Each row that needs a look says why and offers the fix.

<p align="center"><picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/images/check-setup-dark.png">
  <img src="docs/images/check-setup-light.png" alt="Check Setup for a project with Claude Code on oMLX, where the engine, the model, the harness, the Mac and Keep to This Folder all check out" width="840">
</picture></p>

### Browser for agents

The button at the end of the toolbar opens a browser beside the chat (⌥⌘B). The agent opens your dev server there, reads the page, clicks, types and reads the console, while a second pointer with the harness's name shows each step. **Take Over** makes the browser yours at any time, and **Point at Element** (⇧⌘C) tells the agent which element you mean. Pages on your Mac open at once; any other site asks you first. Every harness but OpenClaw can use it, though [a small model doesn't always do so by itself](docs/guide.md#the-browser-for-agents).

<p align="center"><picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/images/browser-dark.png">
  <img src="docs/images/browser-light.png" alt="A Claude Code chat beside its browser: one line for the 3 steps it took in a shop on this Mac, under it the click it makes now, and its pointer on Add to Cart, with the capsule Clicking Add Notebook to Cart" width="840">
</picture></p>

### Network

**Network**, beside it over the same pane, has the chat's connections: whether anything leaves your Mac, which sites the chat has reached and why, and how much went each way.

- **Block Internet** runs the harness and what it starts in a sandbox that reaches only this Mac and the local model. The model's server has the internet itself, so it gets only the model's own requests from such a chat. It doesn't cover a proxy or a tunnel that already runs on this Mac; [the guide](docs/guide.md#block-internet) says what else stays open. OpenClaw can't be held this way.
- **Your Sites** lets single sites through while the internet is blocked, or blocks single ones while it is open, for one chat or for a project's new chats. A stopped attempt has **Allow…** beside it.
- **Skip Statistics and Updates** asks the harness, through its own switches, to do without both.

**Keep to This Folder** is a sandbox for a project's chats: they change files only there and in temporary folders, and read neither your keys nor your other projects. Then they can also work without asking. [What it holds, and what it doesn't](docs/guide.md#keep-to-this-folder), is in the guide.

<p align="center"><picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/images/network-dark.png">
  <img src="docs/images/network-light.png" alt="A Claude Code chat with 2 steps that failed, beside its Network page: Only registry.npmjs.org can be reached. Block Internet is on, Your Sites has the one site that is allowed, under Stopped are zod.dev and github.com, each with Allow…, and under Went Out is what npm view fetched" width="840">
</picture></p>

### Harness Benchmark

**Window › Harness Benchmark** (⇧⌘B) gives harnesses the same coding tasks on your Mac, on one model or several. Each run works in a sandbox, and hidden tests score what it left. A table shows which tasks each solved, a click on a mark says why a run failed, and the guide says [what a result can and can't tell you](docs/guide.md#how-the-benchmark-works). **Quick**, the default, takes about half an hour per harness. A turn of your own can be [kept as a task](docs/guide.md#my-tasks).

<p align="center"><picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/images/benchmark-dark.png">
  <img src="docs/images/benchmark-light.png" alt="A Harness Benchmark result with example figures for five made-up models: the table of tasks and models, and beside it why one run failed, its last steps and the beginning of its change" width="840">
</picture></p>

<p align="center"><sub>Example figures, for models that don't exist.</sub></p>

The [full guide](docs/guide.md) has the rest, from every key to every pane of Settings.

## What stays on your Mac

- **Your code and your conversations** go to the model you chose, and the app itself sends them nowhere else. Ollama's cloud models are marked **Cloud** and never chosen for you. A server of yours on another computer gets nothing until you agree.
- **The app's state** is in `~/.config/shellstar`, readable by you alone. For **Undo** it keeps copies of a project's files, for 7 days, until you switch that off. **Search Inside Chats** keeps an index only once you turn it on.
- **Outside a project.** After a command, Shellstar asks macOS whether the files and folders named in it or in the script it runs, and the folder it runs in, have changed; it looks nowhere else and keeps only their names with the chat.
- **What it asks the internet by itself** is two things a day, each with its switch in Settings: npm for the newest version of the harness you are looking at, and GitHub for Shellstar's releases. The requests name the package, or Shellstar's version, and nothing else.
- **Your repositories.** The app commits and merges only when you choose **Commit…** or **Merge Back…**, and it never pushes.
- **What a harness, its tools and your scripts connect to is up to them.** The Network page shows you, and **Block Internet** keeps them to this Mac, within the limits above.

[What stays on your Mac](docs/guide.md#what-stays-on-your-mac) in the guide names what the app reads and keeps, and every request it makes. [Removing Shellstar](docs/guide.md#removing-shellstar) says how to remove that.

## Development

The app is plain Swift 6 (SwiftUI and AppKit) compiled with `swiftc`, without an Xcode project. Its one dependency is [SwiftTerm](https://github.com/migueldeicaza/SwiftTerm), pinned in `TerminalKit/`. Building needs Xcode 27.

```bash
git clone https://github.com/Scorpio3310/shellstar.git && cd shellstar
./build-app.sh     # the app, in build/Shellstar-<version>.app
./Tests/run.sh     # the checks, against a stub for oMLX
./Tests/demo.sh    # the app with example projects and pretend chats
```

The checks use throwaway data, run no model and read none of your conversations. [Building and checking](docs/how-it-works.md#building-and-checking) has the rest, down to releases and the layout of the repository, and [the notes before it](docs/how-it-works.md) say what happens between a click and a running chat.

## License

MIT. See [LICENSE](LICENSE). SwiftTerm is MIT as well, with its notice in [THIRD-PARTY-NOTICES.md](THIRD-PARTY-NOTICES.md).

## Acknowledgments

- [SwiftTerm](https://github.com/migueldeicaza/SwiftTerm) by Miguel de Icaza: the terminal every chat runs in, built through `TerminalKit/` and linked into the app.
- [oMLX](https://github.com/jundot/omlx): the engine Shellstar starts first, whose `omlx-cli launch` sets up the harnesses for its models. The layout of this README follows oMLX's.
- [Ollama](https://ollama.com), [Splash](https://github.com/incoai/splash), [llama.cpp](https://github.com/ggml-org/llama.cpp)'s llama-server and [LM Studio](https://lmstudio.ai): the other engines Shellstar can run chats on.
- The harnesses it starts: Claude Code, Codex, OpenCode, OpenClaw, Hermes Agent, Pi, Mistral Vibe, Copilot CLI, Qwen Code, Oh My Pi and Goose.

## Not affiliated

This is an independent project. It is not made, endorsed or supported by Anthropic, OpenAI, GitHub, Alibaba's Qwen team, Mistral AI or Nous Research, nor by the people behind OpenCode, OpenClaw, Pi, Oh My Pi, Goose, oMLX, Ollama, Splash, llama.cpp or LM Studio. Claude and Claude Code are trademarks of Anthropic; the names of the other harnesses, engines and models belong to their owners.
