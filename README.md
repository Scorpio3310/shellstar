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
  <img src="docs/images/hero-light.png" alt="The Shellstar window: a Claude Code chat in the Chat view that made the dark primary button readable, with its steps folded into rows, the new colours in a code block, the two files it changed with Review, and the composer with the model; the sidebar with four projects, one chat at work with a cup, two done and one waiting with a bell; and the status bar with the engine, the model, the context and the Mac's load" width="840">
</picture></p>

## Why Shellstar

A coding harness is the program that lets a model work in your project: read the files, change them, run the tests. Claude Code is one. Shellstar starts the one you choose on a model of your own and keeps every chat in view.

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
</picture><br><b>Instructions once, for every harness</b><br>Write a project's AGENTS.md, or notes just for you, and every harness that can read them gets them when a chat starts. Read By says which can, and how.</td>
<td valign="top" width="50%"><picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/images/why-network-dark.png">
  <source media="(prefers-color-scheme: light)" srcset="docs/images/why-network-light.png">
  <img src="docs/images/why-network-light.png" alt="The Network tab: Online, 3 hosts, Block Internet and Quiet, the filters, and the hosts the chat reached, each with why: git ls-remote, npm view and WebFetch" width="400">
</picture><br><b>See what goes online</b><br>Each chat lists the hosts it reaches and why. Block Internet keeps a harness and what it runs to your Mac, and Quiet asks it not to send telemetry or look for updates.</td>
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

1. Open Shellstar. The window says what a chat needs and what of it is there: the engine, a harness and a model. Where something is missing, the way to it is beside it.
2. Choose a folder with **Open Folder…**, or drop one on the window.
3. Press **Return**, and pick a model the first time. The folder remembers its engine, harness and model.

[First start](docs/guide.md#first-start) in the guide says what each row means.

<p align="center"><picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/images/welcome-dark.png">
  <img src="docs/images/welcome-light.png" alt="The welcome screen: the Engine, oMLX, Harness and Models rows, Compare Harnesses, notifications and the update check, and Check Setup and Open Folder" width="840">
</picture></p>

## Features

### The Chat view

A new chat opens as a conversation. Its steps fold into rows that say what each came to, such as "12 passed". Approvals, questions and plans are cards in the flow. The composer chooses the model and the mode, adds a file with `@` and a picture you paste, and lists the commands at `/`. A turn that changed files ends with **Review**, where you can take back what you don't want. **Chat | Terminal** (⌘J) shows the same conversation in its terminal and back; OpenClaw alone stays in its terminal.

<p align="center"><picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/images/chat-dark.png">
  <img src="docs/images/chat-light.png" alt="A Claude Code chat in the Chat view that changed the cookie a session is read from and asks before it runs npm test -- auth, with Deny, Allow Commands Like This in This Project and Allow Once; under it the file it changed with Review, and the composer" width="840">
</picture></p>

### Many chats at once

Each chat stays in the sidebar under its project until you close it. One that asks, finishes or stops while you are elsewhere gets a mark, a number on the Dock icon and a notification that takes you there. One that stopped says why and offers what helps, and one that [goes in circles](docs/guide.md#when-a-chat-may-be-stuck) can be interrupted. **Recent Chats** lists the earlier conversations of every harness, each one click away. **Worktree…** (⌥⌘N) starts a chat on a branch of its own, so that two chats can change one project.

<p align="center"><picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/images/plan-dark.png">
  <img src="docs/images/plan-light.png" alt="A Claude Code chat in Plan mode whose plan waits on an orange card, with Keep Planning, Accept Edits and Start; in the sidebar its row has a bell and says Start on the plan, and a chat in another project waits to run npm test -- auth" width="840">
</picture></p>

### Engines, harnesses and instructions

Every project has its own [engine](docs/guide.md#engines), [harness](docs/guide.md#harnesses), model and [instructions](docs/guide.md#instructions), chosen in its details. oMLX, Ollama and a server such as llama-server or LM Studio run the models. The harnesses are Claude Code, Codex, OpenCode, OpenClaw, Hermes Agent, Pi, Mistral Vibe, Copilot CLI, Qwen Code, Oh My Pi and Goose; where npm has a newer version of one, the project says so, and **Update…** runs the harness's own update.

### Models, memory and the status bar

The model list (M) shows every model with its size and speed, the memory in use, and which one needs more than the engine may take. Under a running chat the status bar has the engine and the model, how much of the context window the conversation takes, tokens a second, and the Mac's CPU, GPU and memory. Click the context to see what fills it; right-click the bar to choose what it shows.

<p align="center"><picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/images/models-dark.png">
  <img src="docs/images/models-light.png" alt="Choose Model: the engine's models, loaded, on disk and too large, each with its context window, memory and speed, and 41 of 48 GB in use" width="840">
</picture></p>

### Check Setup

**Window › Check Setup…** (⇧⌘K) tests what a project's chats need: that the engine answers, that the model is loaded, fits in memory and really makes tool calls, and that no settings file of a harness sends chats elsewhere. Each row that needs a look says why and offers the fix.

<p align="center"><picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/images/check-setup-dark.png">
  <img src="docs/images/check-setup-light.png" alt="Check Setup for a project with Codex on oMLX: the engine answers, the model is loaded and fits in memory, tool calls work, Codex knows the model's window, and Claude Code has an update" width="840">
</picture></p>

### Browser for agents

A chat can have a browser beside it (⌥⌘B). The agent opens your dev server there, reads the page, clicks, types, and reads the console, so that it can check what it builds. A second pointer with the harness's name shows each step. **Take Over** makes the browser yours at any time, and **Point at Element** (⇧⌘C) types a line about the element you click into the chat. Pages on your Mac open at once; any other site asks you first. OpenClaw, Qwen Code, Oh My Pi and Goose can't use it yet.

<p align="center"><picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/images/browser-dark.png">
  <img src="docs/images/browser-light.png" alt="A Claude Code chat in the Chat view beside its browser: the browser steps it took, folded into rows, and its pointer on Add to Cart in a shop on this Mac, with the capsule Clicking Add Notebook to Cart" width="840">
</picture></p>

### Network

The Network button shows what the chat has reached: the hosts off your Mac, why each was reached, and how much went each way. **Block Internet** runs the harness and the programs it starts in a sandbox that reaches this Mac and the local model alone. It doesn't cover Hermes Agent's tools, which run outside the chat, or a proxy or tunnel that already runs on this Mac, and [the guide](docs/guide.md#network) says what else is outside it. **Quiet** asks the harness, through its own switches, not to send telemetry or look for updates. **Window › Network History…** sums it up over days and months.

<p align="center"><picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/images/network-dark.png">
  <img src="docs/images/network-light.png" alt="A Claude Code chat in the Chat view that read WCAG 2.2 and looked for a newer wcag-contrast, beside its Network tab: the hosts it reached, each with why, a web page it read or a command it ran, and how much went each way, with Block Internet and Quiet on top and the local model apart" width="840">
</picture></p>

### Harness Benchmark

**Window › Harness Benchmark** (⇧⌘B) gives harnesses the same coding tasks on your Mac, on one model or several. Each run works in a sandbox, and hidden tests score what it left. **Quick**, the default, takes four tasks and about half an hour per harness. The result says what each harness solved, its time and tokens per task, what it broke, and what that means in a few plain sentences. [How the benchmark works](docs/guide.md#how-the-benchmark-works) says what a result can and can't tell you.

<p align="center"><picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/images/benchmark-dark.png">
  <img src="docs/images/benchmark-light.png" alt="A Harness Benchmark result of four harnesses on one model: what the results say and a summary per harness" width="840">
</picture></p>

The [full guide](docs/guide.md) has the rest: every key, the Terminal menu, launch options, Claude Code's settings, Software Update, and every pane of Settings.

## What stays on your Mac

- The app talks to oMLX and Ollama on this Mac alone. Ollama's cloud models are marked **Cloud** and never chosen for you, as their prompts go to ollama.com. A custom endpoint on another computer gets nothing until you agree that chats go there. Its key is kept in the Keychain and given only to that server and to the harnesses whose chats run on it.
- It reads the harnesses' records of conversations and oMLX's usage history read-only, and takes of a conversation only what it shows, such as its title, size, model and token counts.
- If you turn on **Search Inside Chats**, Shellstar keeps an index of what you and the models wrote in `~/Library/Application Support/Shellstar/Search`, readable by you alone. It is a second copy of those words: tools' output, thinking and what looks like a key stay out. A chat that goes from its harness's records goes from the index, and **Delete Index…** in Settings removes all of it. The search does not find the middle of a word, nor what comes before the newest 16 MB of a chat's record.
- Its own state is in `~/.config/shellstar`: your projects and their settings, the open chats with what each Chat view's composer holds (words you have not sent and queued messages) and its last few turns that were stopped or failed, the titles of Chat-view conversations, and the pictures you paste or drop into a chat, kept in `attachments` for 30 days and readable by you alone.
- For a project's branch and changes it runs `git status` with the repository's own hooks and filters switched off, so that looking at a folder runs no code from it.
- The hooks through which a harness says that its chat waits pass on only the state, one short line and token counts, never a prompt, a reply or a tool's output, over a socket that only your user can open. To notice a chat that goes in circles they add fingerprints of each tool call, made with a key of that run's own, the tool's name, a command's first words and an edited file's name. The notification is made on your Mac and sent nowhere.
- Check Setup's test of tool calls is one short request with a fixed prompt to the project's engine, sent only to a model that is loaded already or when you press **Test**. Of the harnesses' settings files it keeps only the names of keys, never a value.
- The browser for agents keeps each project's website data apart from Safari and from other projects, clears it when you ask, and a program outside the window's chats gets no browser. The one exception is a command Hermes Agent runs for one of its chats there, which carries a pass for that chat's project. Hermes's skills folder gets the browser's skill only when you turn it on in Settings.
- Two requests leave your Mac on their own, once a day each: to the npm registry for the newest version of the harness you are looking at, and to GitHub for Shellstar's releases. Each names only the package or the repository, and each has its switch in Settings.
- The Harness Benchmark runs only when you press **Start**, in a sandbox where a run reaches the engine's model and nothing else, and a result leaves the Mac only when you export it and send it yourself.
- What Claude Code, its tools and your project scripts connect to is up to them. **Watch Network Traffic** shows you what that is, through a proxy on this Mac of each chat's own that sees hosts and bytes and never what is inside, and **Block Internet** keeps the harness, and what it runs in the chat, to this Mac.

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
