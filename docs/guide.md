# The Shellstar guide

Everything the [README](../README.md) leaves out, by subject. [How it works](how-it-works.md) goes one level down: what the app asks of each engine and harness, what it reads, and why.

- [Install](#install)
- [First start](#first-start)
- [Chats](#chats)
  - [A project's page](#a-projects-page) and [the sidebar](#the-sidebar)
  - [The Chat view](#the-chat-view) and [the terminal](#the-terminal)
  - [Go On Without Me](#go-on-without-me), [Keep to This Folder](#keep-to-this-folder), [Check After Each Turn](#check-after-each-turn) and [Run Later](#run-later)
  - [Earlier chats](#new-chat-continue-and-resume), [chats without a project](#chats-without-a-project) and [Search Inside Chats](#search-inside-chats)
  - [Chats that wait](#waiting-chats-and-notifications), [stop](#when-a-chat-stops) or [may be stuck](#when-a-chat-may-be-stuck)
- [Keys](#keys)
- [The status bar](#the-status-bar)
- [Models and memory](#models-and-memory)
- [Engines](#engines)
- [Harnesses](#harnesses)
- [Git, worktrees and your editor](#git-worktrees-and-your-editor)
- [The browser for agents](#the-browser-for-agents)
- [Network](#network)
- [Check Setup](#check-setup)
- [The Harness Benchmark](#the-harness-benchmark)
- [Software Update](#software-update)
- [Settings](#settings)
- [Removing Shellstar](#removing-shellstar)
- [What stays on your Mac](#what-stays-on-your-mac)

## Install

A release is a disk image, `Shellstar-<version>.dmg`, on the [Releases](https://github.com/Scorpio3310/shellstar/releases) page: open it and drag **Shellstar** to Applications. It is signed with a Developer ID and notarized by Apple, so it opens without a warning from Gatekeeper, and from then on the app updates itself ([Software Update](#software-update)).

`./build-app.sh` in a clone of the repository puts the app in `build/Shellstar-<version>.app`. Open it from there or drag it to Applications. An app you build yourself opens without a Gatekeeper prompt. It is signed for local use only and has not been notarized, so a copy sent to another Mac is blocked until its owner allows it in **System Settings › Privacy & Security › Open Anyway**.

Building needs Xcode 27. The Command Line Tools alone are not enough, because only Xcode can compile the app icon. The first build downloads [SwiftTerm](https://github.com/migueldeicaza/SwiftTerm), the terminal the chats run in, from GitHub. Later builds work offline.

What a chat needs:

- An Apple silicon Mac with macOS 26 or later.
- An engine that runs the models: [oMLX](https://github.com/jundot/omlx) installed in Applications, with at least one model that has a context window of 48K or more; or [Ollama](https://ollama.com); or a server of your own, such as llama-server or LM Studio. See [Engines](#engines).
- A harness: Claude Code available as `claude` in your login shell (zsh, bash or fish), or another harness that the engine can start.

## First start

The first time Shellstar opens, the **First Steps** stand over its window, in a window of their own: at the left what you choose, at the right a made-up piece of the app that shows it at once. Everything is chosen already as far as the app can tell, so you can press Return through them. Each choice is saved as you make it, and **Back** goes to the step before. **Later**, the red button and **⌘W** close them at any point. The main window behind them works as always.

1. **Your harness and model.** The harness lets the model read your files, change them and run commands: Claude Code, or where that is not installed the first that is. The model is one that is in memory, else the first that fits, and never one in the cloud by itself. Each list has three rows, and the button under it opens the app's whole panel. Beside **Model** is the engine that runs the models and how it is: oMLX unless you choose another, and on a Mac that has Ollama and no oMLX, Ollama. What is missing is said there with what helps:
   - No engine: **Get oMLX** and **Get Ollama** open their pages. One that is stopped has **Start oMLX**.
   - No harness: **Copy Command** copies the command that installs one, for the Terminal app.
   - No model, and you never had one here: one that fits this Mac's memory, with its maker, its size and the month it was suggested. **Get It…** says how your engine gets it: the name to paste into oMLX, or the `ollama pull` line for the Terminal app. The suggestions are part of the app and end by themselves after half a year. They go by published results and people's reports, not by runs of ours, except for Qwen3.8-27B, which has run in the Harness Benchmark. On a Mac with less than 16 GB none is suggested.
   - All models are too small for the harness, or too large for the Mac: each row says why, and a harness that is here and takes a shorter context is one click away.

   Shellstar installs and downloads nothing itself. Once the thing is there, the step goes on by itself.
2. **Chat or terminal?** Where new chats begin, as in **Settings › Chats › Open New Chats In**. **⌘J** switches in any chat.
3. **How should it look?** The style of the model's words, light or dark, and Aster, the star over the field. Your own colours are in **Settings › Appearance**. With the terminal chosen this step is left out.
4. **What may go online?** **Settings › Chats › Block Internet in New Chats**, off at first, with what it costs. Where the harness or the model you chose can't be kept off the internet, as with OpenClaw or a model in the cloud, this step is left out and the last one says so.
5. **Where to begin?** Without a project ([Chats without a project](#chats-without-a-project)), or in a folder of yours, which becomes one. Below is the switch for the daily question to GitHub, the same as in **Settings › About**: it is not asked before the first project is opened or the first chat has begun.

After **Later** a small card in the sidebar says which step is next. **Go On** opens it, and the × puts it away. While the steps are open the card says **Open**, which brings their window forward when it is behind another. The steps never open by themselves again, also not after an update. To see them once more: **Help › First Steps…**, **First Steps…** at the foot of a window without a project, or **Settings › General › First Steps**. They then show what is set, and change only what you change. The main window goes on showing the chat it shows, and whatever you open there meanwhile.

The folder you open first gets the model of the steps, and new projects begin with the engine and the harness. Each project keeps its own, and you can change them at any time.

Another line shows up only when it is needed: when the harness is Claude Code and Claude Code's own settings send its requests elsewhere than the engine (see [Claude Code's settings](#claude-codes-settings)).

To begin in a folder later: **Open Folder…**, or drop one on the window or on the app icon. Its [page](#a-projects-page) opens. Write what you want done, and press **Return**.

## Chats

Shellstar is a launcher. The engine runs the models and the harness you chose does the work. The app connects the two, one project folder at a time, and keeps an eye on the chats while they run. A chat opens in the window, as a conversation in [the Chat view](#the-chat-view) or in a built-in terminal.

### A project's page

A project is a folder you work in. Choose it in the sidebar, press its **+**, or press ⌘N: each brings the same page, "New chat in shop", with a field in the middle of the window. Write your task and press Return: a chat opens with it, and has its row in the sidebar from then on.

<p align="center"><picture>
  <source media="(prefers-color-scheme: dark)" srcset="images/page-dark.png">
  <img src="images/page-light.png" alt="A project's page: New chat in coffee-store, and the field with a task in it, Claude Code, Gemma-4-12B-oQ8e with a green dot, the effort High, Ask First and Send; under it the tray, Files anywhere, Internet allowed, No instructions, npm test passed, No launch options and, at its end, main with 2 changes, then the chats: one asks Run npm test -- cart?, one is at work in the worktree move-cart-signals, and two are done, each with the last thing said" width="840">
</picture></p>

- **The field** is the composer of [the Chat view](#the-chat-view). It takes files, pictures, `@` for the project's files and `/` for commands, and it keeps what you wrote while you look at another project or quit.
- **Harness** is the first button in the field. Its list has the harnesses you used here, then the others; **More Harnesses…** has those that aren't installed, with the command that installs each, and those the engine can't run, with the reason. The folder's next chats begin with your choice too.
- **Model** is the second. The sign before its name says how it is: a green dot in memory, a ring **not loaded**, a spinner while it loads, with the time left once your engine has timed a load, a cloud or a network sign where it isn't on this Mac, and an orange triangle where it can't run or none is chosen. Rest the pointer on it for its engine and the memory it takes. Click it, or press ⌥⌘K, for one list of all models:
  - **In memory now** has what is loaded, on whichever engine, each with **Unload**, and how much of oMLX's limit that takes. What Ollama's models take is said apart.
  - Under it are the other models of each engine, with their context, what they can do and their size. **Load** shows at the pointer. It loads any model, not only the chosen one, and where it is more than there is room for, the row says that oMLX unloads another. A model that is too small for the harness or too large for this Mac is grey and says so.
  - A click on a model chooses it, with its engine, and closes the panel. Type to search, and press Return for the only one found. The arrows go through the list, → to Load or Unload.
  - An engine that is stopped has **Start**, and one without an address **Set Up…** An endpoint on another computer is asked for its models only once you choose **Show Models**. An engine that lists no model can be the project's all the same, with **Use**.
  - At the foot are **Manage Models…**, **Engine Settings…** and **Compare…**
- **Effort** is the next: how hard the model thinks, in the harness's words. Its panel marks the harness's **usual** level. For Claude Code, Mistral Vibe, Hermes Agent and, for a model that thinks, Pi, the levels are there once one chat with any local model has run, and for Codex always. For the others they are there once the harness has run with that very model. Until then the button is grey and says so, as it does where there are none. **Ultracode**, where Claude Code has it, is a switch under them.
- **The mode** beside them says how far the harness may go without asking.
- **The tray under the field** says in words what the project's chats are given, always in the same order. What is off is grey, and orange is only what doesn't hold or failed. The pointer on a place says more, and a click changes it:
  - **The folder**: `Files anywhere`, `This folder only`, or `This folder only, doesn’t ask` ([Keep to This Folder](#keep-to-this-folder)). Its three choices count at once.
  - **The network**: `Internet allowed`, `Internet blocked`, or how many sites are blocked ([Network](#network)). Its switches and the project's sites are there, and **Add or Change Sites…** opens the whole list.
  - **Instructions**: how many lines a chat is given, the project's and your own together ([Instructions](#instructions)).
  - **The check**: its command, and how it went the last time, until files change again ([Check After Each Turn](#check-after-each-turn)). A click on one that ran has the chat it ran in, and the check itself.
  - **Launch options**: how many there are ([Launch options](#launch-options)).
  - **The branch**, at the right end, with how much is not committed. Its menu says where the chat works: in this folder, in a new worktree (⌥⌘N), or in one that is there, each with the chat in it. **Change Branch** and **Commit…** are there too ([Git, worktrees and your editor](#git-worktrees-and-your-editor)).

  In a narrow window the three in the middle are signs alone, and then there is a second row. The page of the chats without a project has the folder, the launch options and **Show in Finder**, and the network while the internet or a site is blocked.
- **The line under the tray** is there only when something is in the way of the chat, with the button that helps, or when the model runs in the cloud or on another computer and what you write leaves this Mac. An update of the harness is said there too. A message sent while the engine is stopped starts it, and goes once it answers.
- **The chats**, under it, are the project's own, of every harness: those that need you first, then those at work, then those you pinned, then the others by when you last used them. Under each title stands what it asks, what it does now, or the last thing said, where Shellstar knows it. **Show All** (⇧⌘O) lists them all with a search, and right-click [puts them in order](#new-chat-continue-and-resume). A project without any offers a few things to begin with instead.

**Continue Last Chat** (⇧⌘N) goes on with the folder's newest one of the project's harness. When new chats open in a terminal, the window's or Terminal's, what you write goes along: the harness starts with it as its first message, and files and pictures go as their paths. A message longer than 100,000 bytes stays in the field. OpenClaw's page has no field: its first message is written in its terminal.

### The sidebar

The sidebar is one list: each project with its open chats under it, newest first. You can run several at once and switch between them.

A chat's row has its title, and a sign when something goes on in it:

- a green dot that pulses in a ring: the harness works;
- a bell: it waits for you, and the second line says for what, such as "Run npm test?";
- a red octagon: it stopped by itself, with why, filled until you have seen it;
- a blue check: it finished, and you haven't looked;
- orange arrows: it may be going in circles;
- an hourglass and **In line**: it waits its turn for the engine;
- no sign: nothing goes on. The title of a chat whose harness has ended is grey.

The harness's name stands on the right only when it isn't the one the project uses. A chat in a git worktree is listed under its repository, with its branch.

- **The bell over the list** says how many chats need you: those that wait, stopped or may be going in circles, in view or not. A click shows the next of them, at its question; so does a click on the chat's row, and **Waiting for You** over the composer, whose arrow says where the question is. When Run Later has ended without you, the bell says how, and a click opens the list. It is there only while there is something. With the sidebar hidden, the bell and New Chat stand at the start of the bar at the top.
- **New Chat**, beside it, brings the page of the project you are in. Hold it for its menu: a new worktree, no project at all, another project, or a folder you open.
- **Many chats.** Point at a project for **+**, which brings its page with the cursor in the field, and a chevron that folds its chats away; the project that is chosen always has its **+**. Option-click the chevron to fold or open every project; ← and → do the same for the selected project, and with Option for all of them. A folded project still shows the chats that need you and the one you look at, and says how many it leaves out and whether one of them is at work or has finished. Only you fold a project, and it stays folded until you open it again, after a restart too.
- **The order.** Pinned projects come first, then the others by when you last started a chat in them. A project moves only when you start a chat in it or open it as a new folder: a chat that waits, ends or closes moves nothing. Besides the pinned projects and those with chats, the list shows the five newest. **File › Open Recent** lists every folder you worked in, up to 200 besides the pinned ones.
- **The search** finds a project by its name or path and a chat by its title or branch, and, once you turn that on, [what was said](#search-inside-chats) in it. Chats that aren't open are counted under what it found: a click on **4 Earlier Chats…** looks for the same words in Go To….
- **Go To…** (⌘K) takes you to a project, an open or an earlier chat of any project, or a command: type a few letters and press Return. Before you type it lists where you were, so ⌘K and Return go back to the chat before. An earlier chat opens as you left it, and nothing starts until you send a message. ⌘Return shows its project instead. All the words have to be there, in any order; upper and lower case and accents make no difference. A web page that has a use for ⌘K keeps it.
- **Close Finished Chats**, in a project's right-click menu, closes its chats that have ended and those from the last run that you did not start again. A chat that runs stays. The chats that were open when you quit are listed again at the next start, each one click away from going on.
- **The bar at the top** has the chat's name, as its row in the sidebar has it, and under it where the chat works: the project, its branch and what is not committed, such as `shop · main · 3 changes`. A small lock beside the project's name says that the chat is kept to its folder right now, with everything it started. Click the name for the chat's menu: **Rename Chat…** in the Chat view, **Keep Mac Awake**, **Block Internet**, **Keep to This Folder**, **Review Changes…**, **Commit…**, **Show in Finder**, **Open in** your editor, **Copy Path** and **Close Chat**. At the bar's end are **Chat | Terminal**, for every harness but OpenClaw (which stays in its terminal), and a round button that opens the pane beside the chat and closes it (⌃⌘I). While the pane is open, **Chat | Terminal** stands over the chat, and over the pane are its pages, **Browser | Network**, and **Agents** in a chat that has some, with the button at their end. Between the name and all of these the bar says what you should know, and only while it is so: **Prompts Leave This Mac** in orange when the chat's model runs on another computer or in the cloud, **Internet Blocked**, and **Kept Awake**. In a narrow window these are signs alone, and then the name is cut. While the engine is stopped, not installed or not answering, a capsule in the bar says so with an orange dot, and offers **Start** or **Reload**, which says **Checking…** while the engine is asked again. **Open Terminal Menu** is in the File menu.
- Terminal.app is still there if you prefer it, and so is a keyboard-driven Terminal menu with the same launcher.

### New Chat, Continue and Resume

Every harness but OpenClaw keeps its conversations on your Mac and says which folder each was started in. **New Chat** brings the project's page, where you write the first message of a new one (earlier ones stay where they are). **Continue** reopens the folder's most recent conversation of the project's harness. **Resume** is any earlier one, from the chats on the project's page or from **Show All** there. Its search also finds a harness by its name.

- The list holds the chats of every harness whose records the launcher reads, whichever harness the project uses now, so a folder you worked in with Claude Code, Pi and Hermes shows all three. A tag beside each chat names its harness, and a click goes on with it in that harness, by the chat's own id. The project keeps its harness.
- Each row shows the chat's name, or its first prompt when it has no name. In the whole list the harness, the model that answered last, the git branch and the size stand with it. A warning marks a chat that is larger than the selected model's context window, because the harness has to compact it before it can go on.
- Continue is the newest chat of the project's harness in this folder. Where the harness's own `--continue` could take another folder's chat, as Hermes's (the newest of the git repository) and Copilot CLI's (the best match of repository and branch) can, Continue looks up the folder's newest as you press it and opens that by its id instead, and Goose, which has no `--continue`, gets one that way. Their own `--continue` never runs: with no chat of theirs in the folder, Continue is not offered, or says so and starts nothing. Resume under an ended chat of theirs goes the same way. Its tooltip names the chat it goes on with.
- **Put your chats in order.** Right-click one on the project's page or in **Show All**. **Rename…** gives it a name of your own, **Pin** keeps it before the others, and **Hide** takes it out of Shellstar's lists and searches. All three are Shellstar's own notes: the harness keeps its files as they are, shows its own name for the chat, and still has one you hid. The line about the chat Claude Code deletes next names a hidden one too. **Show Hidden** in Show All brings it back. Shellstar deletes no conversation.
- **Show All** (⇧⌘O) has the project's chats, those in its worktrees too, or with **All Projects** those of every project, by day and month.
- The list covers chats started from a terminal in those folders. **Claude Code Picker**, and the picker of the other harnesses that have one, opens the harness's own list, which can also reach other folders.
- Continue and Resume open a chat in its terminal, and a conversation that was in the Chat view there again ([The Chat view](#the-chat-view)).
- A chat keeps its history when you resume it with a different model. OpenCode 2 is the exception in its terminal: it goes on with the model the conversation had. Where the engine doesn't have that one, OpenCode says that it is unavailable, and you choose another there.
- Claude Code deletes a chat 30 days after its last use, in every project, the next time it runs. A week before the first one goes, a line on the project's page names it. **Keep Chats…** there, or **Settings › Chats › Keep Claude Code's Chats**, adds `"cleanupPeriodDays": 3650` to Claude Code's own settings, ten years, and changes nothing else in that file. Claude Code has no setting for "never". It holds for Claude Code outside Shellstar too, and also keeps its plans, its logs and its copies of files from before its edits as long, all as plain text. To go back, take the line out of the file. If you or your organization have set a number of days, that one stays and no line comes for it. A project can set its own in `.claude/settings.json`: a chat begun there then deletes by that number, in every project. The line goes by the lowest number and says whose it is, "in 2 days, by studio-site's settings". It stays after **Keep Chats** too, as long as a project's number takes a chat: Shellstar writes into no project's settings, and the sheet shows you which file it is.
- One conversation is open in one program at a time: two would each write their own turns into it and lose the other's. A chat that another chat here runs, or that its harness has open outside the app, in Terminal.app say, does not open a second time, in its terminal or the Chat view: the app says where it runs, and it goes on once that one has closed. In the Chat view this is looked at again before each message, so one opened elsewhere afterwards stops the next message too, which stays in the composer.

### Chats without a project

To ask something without choosing a folder, write it on the page of **Chats**, a project that Shellstar keeps itself, and press Return: the chat begins with what you wrote, and before that there is none. **File › New Chat Without a Project** (⌃⌘N) and **New Chat** in the menu bar item bring that page. A window without a project shows it from the start, under "What would you like to do?". You can write there whatever is still missing: the line under the field says what that is, an engine, a harness or a model, with the button that helps, and what you wrote waits. Until you have a project, the harness and the engine you choose in that field are those of new projects too. Under it is the way to a folder: **Open Folder…**, or drop one on the window. At the foot stand **Check Setup…**, **Compare Harnesses…** once there are two harnesses and a model, and the way to notifications while macOS hasn't been asked or has them off. Chats is always first in the sidebar, also before you have a chat there: its **+** and a click on it bring the page. It has its harness, model and engine in the field and its chats under it, like any other project. The first chat takes Pi when it is installed, as it sends a model the least to read before your question, else the harness you used last, and the model you used last or one that is loaded. After that the names in the page's field say what runs.

- **The folder** is `~/Library/Application Support/Shellstar/Chats`, and is made as the first chat begins. All these chats share it, so one can read what another wrote. What they write there is yours: Shellstar never cleans it up. **Show in Finder** on the page opens it.
- **Keep to This Folder** is on for these chats, as their folder starts empty, unless you choose **Files anywhere** under the field on the page. With a harness that has never run on this Mac it comes on after its first chat, once it has set itself up. While it is on, a file you add from elsewhere is copied into the folder as you send the message, and yours stays where it is. The chat says once which name the copy has.
- **When it becomes work**, choose **Go On in a Project…** on the newest card of what a turn changed, in the Chat menu or in the chat's right-click menu. A new chat opens in the project you choose, with a summary of this one in its composer to read, change and send. The files it made and the ones you gave it are listed, and those you tick are copied along. One whose name the project has already is not copied, and neither are links and files that a harness or git would run, such as `.mcp.json`. The first chat stays where it is.
- **From any app.** Record a shortcut in **Settings › General › Shortcut for a New Chat**, with ⌃, ⌥ or ⌘ among the keys. It opens a small window over whatever you are doing. Return sends the message and shows the chat in Shellstar; Esc closes the window, and what you wrote is there the next time, until you quit. Pictures and files can be dropped or pasted on it. macOS needs no permission for this. It says when another program has the keys for itself, but not when one only listens for them too: if both answer, choose other keys. In another keyboard layout the shortcut stays on the same keys.

### Search Inside Chats

The search over the sidebar finds projects and chats by their names. It can also find what was said. Type a few letters and choose **Turn On…** beside "Search inside chats too", or turn on **Settings › Chats › Search Inside Chats**. The app asks first, and then reads the chats of your projects, in every harness but OpenClaw, one at a time and never while a chat works. **Inside Chats** under the projects then lists the chats in which you or the model used those words, the best first, each with the line they are in. Return or a click opens the chat at that place with the find bar on the same words, so ⌘G goes on to the next one, and no harness starts until you send a message. A chat whose folder is gone can still be read there, and goes on once the folder is back.

- All the words have to be there, in any order. The last one counts as far as you have typed it, so `coup` finds *coupon*. Upper and lower case and accents make no difference: `resitev` finds *rešitev*. Letters that are no accented form of another, such as *đ*, *ł* and *ß*, have to be typed as they are.
- Chinese and Japanese are found by any characters that stand together. Korean and Thai are found from the beginning of a word, or of a run of letters without a space. Signs and emoji can't be searched for.
- It finds your messages, the model's replies with their code and tables, the steps of a plan and the names of changed files. What tools were given and gave back, thinking and what looks like a key are not in the index.
- The middle of a word is not found, nor what comes before the newest 16 MB of a chat's record; such a chat's row says so when you point at it.
- The five rows come from the newest 3,000 places with the words. **Show All** goes through all of them and lists up to 200 chats, the best first.

### Waiting chats and notifications

When a chat's harness asks for permission, has a question or has finished while you are looking at something else, the chat gets a bell in the sidebar and says what it waits for, or a blue check when it has finished. The Dock icon bounces once and shows how many chats are waiting, and macOS shows a notification that takes you to the chat when you click it. Claude Code, Codex, Copilot CLI, OpenCode, Pi, Qwen Code, Oh My Pi and Goose say so. A chat that asked while you were looking at it, and still waits when you turn to another chat or another app, gets the bell and the number then too, without a sound or a notification. **Window › Next Chat Needing You** (⌥⌘A) shows the next chat with a bell, a blue check, a red mark or the arrows of one that may be stuck, after the one shown and round again; its mark goes once you see it.

The item in the menu bar counts the waiting chats too. Its menu lists the open chats, says what each is doing, and brings the window back with the one you choose. **Settings › Chats › Notify When a Chat Is Waiting** turns the notifications off. The bell and the number stay.

macOS asks once whether the app may notify. [The sidebar](#the-sidebar) has every sign a chat can have.

### When a chat stops

A chat that stops by itself is told the same way, with a red octagon in the sidebar and the reason: oMLX's memory guard refused a long prompt, the engine did not answer, or the harness quit with an error. The reason shows in its row, in the menu bar and in the notification:

- a Claude Code turn that ended in an error of the model's server. Claude Code reports such a turn as finished, so the app reads the newest record of the conversation: oMLX's memory guard refusing a long prompt reads "The prompt is too long for this Mac's memory", a lost connection (as when the Mac slept) "oMLX did not answer", with the name of the chat's engine, and any other error the server's own first line;
- a Codex, Copilot CLI, OpenCode, Pi, Qwen Code or Oh My Pi turn that ended in an error, as the harness's hooks or its own reports say, with the harness's words: "Codex stopped", "We're currently experiencing high demand", or the app's words above for oMLX's memory guard and a refused connection. Copilot CLI tries a failed request again without saying when it gives up, so its chat is marked at once, and the mark goes when the turn then ends well or with the next prompt;
- a harness that quits with an error or is killed: "Codex stopped (exit code 1)", "Claude Code stopped (SIGKILL)".

Ending a chat yourself tells nobody: **Close**, **End Chat**, quitting the app, or Ctrl+C in the chat. [When a chat stops by itself](how-it-works.md#when-a-chat-stops-by-itself) has the whole list.

When the turn stops while the harness runs on, a bar over the terminal says why and offers what can help. In [the Chat view](#the-chat-view) the failed turn ends in a card that does the same.

- **Compact** types the harness's compact command into the chat, for you to send with Return, so that the conversation takes less of the model's memory and context. It is offered for Claude Code, Codex, OpenCode, Pi, Qwen Code, Oh My Pi and Goose, whose own command it is, and not for a harness whose command is not known for certain.
- **Unload Other Models…**, after oMLX's memory guard refused a prompt, unloads the other models oMLX has loaded, after it has listed them and asked. It keeps the models this chat uses.
- **Resume with Another Model…** goes on with the same conversation on a model you choose, in the same row.
- **Check Setup…** checks the chat's project and harness: its engine, its model and the Mac ([Check Setup](#check-setup)).

The bar goes when the program is at work again, after Compact or Resume with Another Model, or with its close button. Until then the chat's row keeps a hollow octagon, the menu bar a hollow exclamation mark, and both the reason, also once you have looked at it.

### When a chat may be stuck

A local model sometimes goes in circles: it runs the same failing command again and again, or reasons for minutes without doing anything. Within one turn, the app looks for:

<p align="center"><picture>
  <source media="(prefers-color-scheme: dark)" srcset="images/stuck-dark.png">
  <img src="images/stuck-light.png" alt="A Claude Code chat that ran the same failing command five times, with a bar over its terminal: Interrupt, Interrupt and Ask Why, and Resume with Another Model; its row in the sidebar says Same error 5×" width="840">
</picture></p>

- the same tool call ending in the same failure 3 times: "Claude Code ran the same failing command 5 times", with the command, `npm run test:contrast`;
- edits to one file failing 3 times: "Pi's edits to color.json failed 3 times";
- the same call with the same input coming to the same 5 times, with nothing new done in between: "Codex repeated the same step 5 times". Tests that run after each edit are no circle, and each subagent is counted by itself;
- the same look 10 times with a wait before each, as at a build that never ends: "Codex looked 10 times, and nothing changed";
- the same click or key in the browser beside the chat 5 times, with nothing seen of it, or a form that isn't sent for the same reason each time: "Clicked “Place Order” 7 times, and nothing changes". The agent itself is told from the third on;
- on oMLX, one reply of 8 minutes or more without a tool call: "Qwen3.8 has written one reply for 9 minutes", with its tokens when oMLX says them.

A bar over the chat's terminal, or a notice over the composer in the Chat view, says what it found and offers:

- in the Chat view, **Ask Why**: it sends the model a fixed message, "You clicked “Place Order” 7 times and nothing changed. Stop, tell me what blocks you, and propose another approach before you go on." It is read after the step under way, and nothing is stopped. While the turn can take no message the button is **Stop and Ask Why**. **Stop** itself is in the composer;
- in a terminal, **Interrupt**, which stops the turn and leaves the harness running. In a terminal it presses the harness's own key for that, Escape. It is not offered for Hermes Agent and Goose, which stop a turn there only with Ctrl+C, and that can end them. In Codex's terminal a command that has started goes on as a background terminal: `/stop` ends it, and with it the servers that Codex runs there;
- **Interrupt and Ask Why**, which then waits until the harness takes input again and sends the model a fixed message: "You ran `npm run test:contrast` 5 times and it failed the same way each time. Stop, tell me what blocks you, and propose another approach before you go on." It is offered for Claude Code, Codex, OpenCode, Pi, Oh My Pi and Qwen Code, which say when the stopped turn is over, and not for a long reply, which has no step to ask about, nor in the Chat view;
- **Resume with Another Model…**, in the Chat view **Another Model…**, as for a chat that stopped.

The chat's row gets orange arrows in a circle and a line such as "Same error 5×". While you look elsewhere it is told as a waiting chat is: the Dock's number and a notification, "Claude Code may be stuck". What it says goes when the turn ends, when you type in the chat, when the failing call or edit works after all, once the chat has done three other steps, or with its close button, which hides that finding for the rest of the turn. A chat that waits for you or stopped shows that instead.

Only fingerprints of the tool calls are compared, never what they say ([The harnesses' hooks](how-it-works.md#the-harnesses-hooks)). In a terminal, Codex does not say whether a call failed, so its chats are told only of a call repeated 5 times and of long replies; Hermes Agent, Mistral Vibe and Goose have no hooks for tool calls and are told there only of long replies, and OpenClaw, which does not say when it works, of nothing. In the Chat view the steps of every harness it has are counted. Long replies are known only on oMLX. **Settings › Chats › Notice Stuck Chats** turns it off.

### While chats run

- **The app keeps an eye on the chats' engines and the Mac's memory**, also with the window closed. Each engine that a running chat is on is watched, whichever project the window shows. When one stops answering for two checks in a row, half a minute apart, a notification says so by its name, "oMLX stopped responding", and counts the chats on that engine, with **Start oMLX** or **Start Ollama** when nothing listens any more and the app knows how to start it. When macOS says that memory is critical, a notification names the model that is loaded for the chats and the other models whose unloading would free memory. Each is told once while it lasts and taken back when it is over; nothing is said when the engine answers again. As for chats, nothing is notified while Shellstar is the active app, and **Settings › Chats › Notify When a Chat Is Waiting** turns these notifications off too. With no chat running, nothing is watched.
- **Keep Mac Awake** keeps the Mac from going to sleep for as long as a chat runs, so that a long task is not cut off when you walk away. Turn it on for the chat that is shown in the menu under its name or with **File › Keep Mac Awake**, or right-click a chat in the list. While it holds the Mac awake, the bar says **Kept Awake**, where a click lets the Mac sleep again, and the chat's row shows a cup. The display may still turn off, and a notebook still sleeps when its lid is closed. When the chat ends or is closed, the Mac sleeps again as it always did. To have the chat work on by itself as well, choose [**Go On Without Me…**](#go-on-without-me).
- With the item in the menu bar, closing the window leaves the chats running: the window comes back from the menu bar or the Dock, and **Quit** ends the chats. The asterisk of its mark turns while a chat works. **Settings › General › Show in Menu Bar** turns the item off, and the app is its window again.
- Under a chat that has ended, **Resume** goes on with that chat's conversation in the same place, **New Chat** starts an empty one, and **Close** removes the chat from the list. Under one that stopped by itself, **Resume with Another Model…** goes on with it on a model you choose. The conversation itself stays saved either way. Where the launcher does not know which conversation the chat was, Resume takes the folder's newest, or opens the list of earlier chats when another chat of that harness was open there.
- The chats listed again at the next start have their titles in grey. Such a row is only a reminder: nothing runs in it and no model is loaded until you press **Continue**, which goes on with the conversation that was open there. A chat that was in the Chat view comes back there with its turns, and runs nothing until you send a message; an ACP agent's (Copilot CLI, Qwen Code and the others) whose turns the app cannot read from the agent's files starts once you look at it, for the agent to show them. **New Chat** starts an empty one in its place, and **Close** takes the row off the list. **Settings › General › Reopen Chats After Quitting** turns this off.
- Closing a running chat and quitting ask first, because they stop the harness. So does closing the window when the app has no item in the menu bar. Nothing is lost: resume the conversation later.

### The Chat view

A chat is in its terminal or in the Chat view, a conversation in a reading column, never both. Every harness but OpenClaw, which stays in its terminal, has a Chat view, and new chats begin there: **Settings › Chats › Open New Chats In** chooses Terminal instead, and holding ⌥ as you start a chat begins it in the other place. **Chat | Terminal** in the bar at the top, or **View › Show in Chat View** (⌘J), moves a chat from one to the other on the same conversation, in the mode it was in where the harness has an option for it. Continue and Resume open a chat in its terminal, and a conversation that was in the Chat view there again: the app keeps its own list of the Chat view's conversations, as the harnesses' own lists leave most of them out.

#### What you see

- **What it shows.** Your messages are bubbles, and the model's words are text with its Markdown. What the agent does between two texts is one quiet line, "Read 2 files, added 4 files, ran a command · 1 min 25 s +480"; a click opens it to every step, a change to its diff and any other step to its Input and Output. While the agent works the line counts on, and at the foot of the turn stands what it does now, with the turn's time, or beside a command or another step the time of that one, once it has run for five seconds; while a command runs a click there shows what it prints. Some things always have a line of their own: a step that failed, with the last line it printed or the name of a failed test, an answer of yours that goes on being given, an agent it started, and a command that runs on after its turn. What it thought before a step is inside that step. A step in the browser reads as what it did, "Clicked Checkout", also where the agent takes it by a command. A command in a folder of the project says in which: "in build: npm test". ⌘F looks through the steps too, and opens the line for a match.
- **Coming back.** With your next message, or when you come back to the chat, a longer turn's work folds into one line over its answer, "Worked for 12 min 4 s · 18 steps", with what failed or was denied; a click shows them again, a line between two texts. A chat opens at your last question and the start of its answer. The button over the composer goes to the end, and says when a card waits there or how the turn ended.
- **How it reads.** What goes on under a list's item stays in it: words, a list, code, a table. **Settings › Appearance › Reading** has the styles for the model's words, a tile for each under a preview: **Plain**, in one ink with code on a soft ground; **Colour**, with headings, marks and code in colour as in a terminal; **Marker**, in one ink with violet behind the bold words that begin a point or a paragraph, beside headings and under links, as from a highlighter; **Ink**, in one ink, where weight, a rule under headings and a frame around code say what is what; **Paper**, on a warm page with brown inks and headings with serifs; and **Your Own**, as Colour in your colours or by [a theme of your own](#a-theme-of-your-own). The ready ones have the same room between the parts, so a change moves little, and open chats follow at once. In every style a link has a line under it. In Paper the chat's whole page is warm, with its bubbles, cards, code and diffs; the sidebar, the status bar, the terminal and Settings stay as they are.
- **Your own colours.** With **Your Own** chosen, four rows under the tiles have the colours of headings, code, the marks of lists, and links, for a light page and a dark one apart: **Colours in** says which. Blocks of code and diffs keep their own colours in every style. Choose one of eight, or any other in the Mac's own picker at the end of the row. A colour that is hard to read on the page says so, and **Make It Readable** takes the nearest one of the same hue that isn't; you may keep yours. **Reset** goes back to the colours of Colour. Under **Theme** you give what you made a name, make others and choose between them, and **Edit as JSON…** opens the file in which everything else can be changed: see [A theme of your own](#a-theme-of-your-own). With Increase Contrast on in macOS each is made strong enough for that.
- **Code, files and links.** Code and diffs are in colour, and a file path opens the file in your editor at the line. A click never runs, installs or unpacks anything: a script opens as text, an app, an installer or an archive is shown in Finder, and a link that another app would act on is asked about first, with its whole address.
- **Tables** stand in a frame, each column as wide as its words need. Drag over cells to select them: ⌘C copies them with tabs for a spreadsheet and as a table for Pages, Mail or Numbers, and a part of one cell as plain words. **Copy Table** at the frame's corner, which shows under the pointer, takes all of it. A table too wide for the column goes sideways, as code does.
- **While a turn runs** the line under the last words says what it does, and for a local model what it does before its first word: loading, waiting for the engine, or reading the prompt, with the time left once that can be told. While the model thinks, a click on the line shows the thought. A finished turn has its figures under it: time to the first token, the speeds, the tokens and the cache's share, with **≈** where Shellstar had to count the tokens itself. Where a minute or more of it went to one thing that Shellstar knows of, the row says so: "1 min 48 s went to reading the chat again, after the effort changed", loading the model, compacting the conversation, or the wait for another chat before it began. Where it doesn't know, it says nothing.
- **Aster**, a small star at the right over the composer, shows at a glance what the chat does. It has a thing beside it for each kind of work: a thought bubble in which small stars light up while it thinks or does something else, a page with a magnifier while it reads or searches, a page with a red and a green line while it edits, a dark screen for a command, a window for the browser, a speech bubble while it writes, a press while it makes the conversation shorter, and an alarm clock while it waits its turn. Its hands help for the first twenty seconds of each thing, and then it stands and looks on, so that a long command is quiet. An orange **!** means that it waits for you: it hops twice for that, holds its hand up and waves a few times. A green tick means that it has finished its turn, not that all is well, and stays until you have seen it. After a turn of three steps or more they stand over the tick as stars, and from seven on these join to a sign, until something new begins. A grey star beside a red sign means that something went wrong, and the card in the chat says what. Your own Stop has no sign. Smaller stars at its left are the subagents at work, five at most, and **+5** says how many more there are. One that is through throws Aster its spark and goes. After five minutes of rest Aster folds up like a flower and sleeps. It is there once a chat has begun, and it stays while you scroll up: what passes under it fades out around it. Where a narrow window has no room for the smaller stars beside the button to the latest, they make way until you are back at the end. The chat says all of it in words too. With Reduce Motion or in Low Power Mode it stands still. To hide it, right-click it and choose **Hide Aster**, or switch off **Settings › Appearance › Show Aster in the Chat View**. Under that, **Show a Small Star for Each Agent** leaves out the small ones and their number, and with **Let Aster Move** off it stands still, one picture for each thing it does. **Aster Settings…** in its menu opens that section.
- **When a turn fails**, it ends in a card that says once, in plain words, what stopped it, such as "oMLX did not answer", with the program's own words under it to copy. In front is the step that helps: **Start oMLX**, **Unload Other Models…**, **Compact**, **Resume with Another Model…**, **Open in Terminal** to sign in, **Restart** or **Try Again**. A reply that hit the model's length limit has **Continue**, which asks the model to go on from where it stopped.

#### A theme of your own

**Settings › Appearance › Reading › Your Own** is four colours at first. **Edit as JSON…** there writes a file with everything that can be changed about the model's words and their page, letters, sizes, spacing, the width of the column and every colour, and opens it in your editor. Save it, and the preview and your open chats have it at once.

The themes lie in `~/.config/shellstar/themes`, a file each. The menu **Theme** chooses between them, makes a **New Theme** as a copy of the one that shows, renames and deletes, and shows them in Finder. A deleted one goes to the Trash. To pass one on, pass on its file: **Import…**, or a file dropped on that part of the page, takes it in, under another number if you have one of that name. **Reset** makes the theme as Colour is, and keeps the file as it was in the folder **Before Reset**.

Only what is otherwise than in the style named by `base` has to be in the file: `plain`, `colour`, `marker`, `ink` or `paper`. This is a whole theme:

```json
{
  "version": 1,
  "name": "Evening Paper",
  "base": "paper",
  "fonts": { "words": "serif", "code": "Menlo" },
  "sizes": { "words": 1.1, "title": 1.7 },
  "spacing": { "line": 25, "columnWidth": 780 },
  "colours": {
    "page": { "light": "#FBF3E2", "dark": "#1C2430" },
    "title": { "light": "#5B2A0C", "dark": "#FFD9B0" },
    "headings": { "light": "#8A3B12", "dark": "#F2B27A" }
  }
}
```

- **A colour** is written `"#6236C9"` for light and dark windows alike, or `{ "light": "#6236C9", "dark": "#B8A1FF" }`. `"auto"` is as if the name weren't there: a card goes with the page then, and the line under a link with the link.
- **A title** is a heading of the first level. Without a word about it in the file it is as the other headings are.
- **A font** is `system`, `serif`, `rounded` or `mono`, or the name of a family installed on your Mac.
- **A weight** is `light`, `regular`, `medium`, `semibold`, `bold` or `heavy`.
- **Spacing** is in points for text of 14 points and grows with it. **Settings › Appearance › Text Size**, ⌘+ and ⌘− go on working. The column's width is in points of the screen.
- American spelling is taken too: `colors`, and `color` for `base`. Lines that begin with `//` are passed over.

| In | Name | What it is | What it takes |
|---|---|---|---|
| `fonts` | `words` | The letters of the model's words | a font |
| `fonts` | `title` | The letters of a title, which is a heading of the first level | a font |
| `fonts` | `headings` | The letters of the other headings | a font |
| `fonts` | `code` | The letters of code, in the words and in blocks | a font |
| `sizes` | `words` | The model's words, so many times Text Size | 0.7 to 1.6 |
| `sizes` | `title` | A title, so many times the words | 0.8 to 3 |
| `sizes` | `headings` | The other headings, so many times the words: one number for each level from the second on, and the last for all after it | up to five numbers, 0.8 to 2.5 |
| `sizes` | `code` | Code in the words, so many times the words around it | 0.7 to 1.2 |
| `sizes` | `codeBlocks` | Blocks of code, diffs and output, so many times their usual size | 0.7 to 1.5 |
| `weights` | `words` | How heavy the words are | a weight |
| `weights` | `title` | How heavy a title is | a weight |
| `weights` | `headings` | How heavy the other headings are | a weight |
| `weights` | `bold` | How heavy bold words are | a weight |
| `weights` | `code` | How heavy code in the words is | a weight |
| `spacing` | `line` | From one line to the next, in points for text of 14 points, as all of these | 18 to 40 |
| `spacing` | `paragraph` | Between two paragraphs | 0 to 60 |
| `spacing` | `beforeHeading` | Over a heading | 0 to 80 |
| `spacing` | `afterHeading` | Under a heading | 0 to 40 |
| `spacing` | `listItem` | Between two items of a list | 0 to 40 |
| `spacing` | `nestedItem` | Between two items of a list in another | 0 to 40 |
| `spacing` | `listIndent` | How far the words of an item stand in | 12 to 60 |
| `spacing` | `quoteIndent` | How far quoted words stand in | 8 to 60 |
| `spacing` | `columnWidth` | How wide the chat's column is at most, in points of the screen | 480 to 1600 |
|  | `headingSign` | What a heading has besides its letters: a bar at its left, or a rule under it | `none`, `bar` or `rule` |
| `colours` | `page` | The page. Light for light windows and dark for dark ones | a colour |
| `colours` | `card` | Cards on the page, and the field you write in | a colour |
| `colours` | `bubble` | Behind your own messages | a colour |
| `colours` | `output` | Behind blocks of code, diffs and output | a colour |
| `colours` | `line` | Lines around cards and in tables | a colour |
| `colours` | `words` | The model's words | a colour |
| `colours` | `bold` | Bold words | a colour |
| `colours` | `boldGround` | Behind bold words that begin a line | a colour, or `none` |
| `colours` | `title` | A title | a colour |
| `colours` | `headings` | The other headings | a colour |
| `colours` | `headingSign` | That bar or rule | a colour |
| `colours` | `marks` | The bullets, numbers and boxes of lists | a colour |
| `colours` | `quote` | Words that stand back: quotes, thinking and the headers of tables | a colour |
| `colours` | `code` | Code in the words | a colour |
| `colours` | `codeGround` | Behind code in the words | a colour, or `none` |
| `colours` | `codeFrame` | The line around code | a colour, or `none` |
| `colours` | `link` | Links | a colour |
| `colours` | `linkLine` | The line under a link | a colour, or `none` |
| `syntax` | `plain` | Blocks of code: all that has no colour of its own | a colour |
| `syntax` | `keyword` | Keywords | a colour |
| `syntax` | `type` | Types | a colour |
| `syntax` | `call` | Calls | a colour |
| `syntax` | `string` | Strings | a colour |
| `syntax` | `number` | Numbers | a colour |
| `syntax` | `comment` | Comments | a colour |
| `syntax` | `attribute` | Attributes | a colour |
| `syntax` | `tag` | Tags of HTML | a colour |
| `syntax` | `key` | Keys of JSON and the like | a colour |
| `syntax` | `added` | Added lines of a block that shows a diff | a colour |
| `syntax` | `removed` | Removed lines there | a colour |
| `syntax` | `hunk` | The line there that says which lines follow | a colour |

`version` is 1, and `name` is what the menu calls the theme. `$schema` is for editors, which then complete the names and say what each is; Shellstar doesn't open it.

**If something isn't right** Settings says it under the colours, with its line. What makes the file unreadable, such as "Line 14: a comma is missing.", leaves the look as it was until it is mended. An unknown name, a number out of its limits or a font that isn't installed is said, and the rest of the file counts. So is a colour that is hard to read.

**What a theme can't change.** The sidebar, the bars, the buttons, hints, warnings and errors stay the app's, and so does what is written in a card that asks you something: a theme may be somebody else's, and what an agent wants to do has to be readable in any of them. For the same reason a page for light windows has to be light and one for dark windows dark; where it isn't, the nearest one that is stands in. A theme holds colours, numbers and names of fonts. Nothing in it is run, opened or fetched.

#### Writing a message

- **A new chat** begins on the project's page. A project without chats, and a chat that starts again before anything was said in it, offer up to three things to begin with, by what the folder holds: reviewing your uncommitted changes, explaining the project, and writing its instructions or running its tests. Choosing one writes it in the composer, for you to change and send.
- **The composer** has the same buttons as [the page's field](#a-projects-page). The harness is only a word there, as a chat stays with its harness. The model's panel is the same list, and the effort's says what another one costs: the model reads the chat again. To go on on another engine, choose one of its models: the harness starts again there and the conversation goes on. That waits until no turn is at work. With Block Internet on, cloud models are left out. **Change Engine or Model…** in the menu of the engine, at the left end of the status bar, opens the same panel. The mode is in the harness's own words. In a narrow column the model's name is shortened first, then the word after it goes, then the harness, then the mode is its sign, and at the last the effort is too. `/` lists the harness's commands and the app's panels: Model, Effort, Permissions, MCP servers, Skills, Status, the context, Resume, Rename and, for Codex, Review. They answer at once, also while a turn runs, and so do `/usage` and `/cost`. A command that the harness does itself, such as `/compact`, `/clear` or a skill, stands over the composer until the turn has ended, since Claude Code takes none before. A command only the terminal has moves the chat there and types it for you to send. `@` finds the project's files, the changed ones first. Paste or drop pictures and files, or use **Add Files…**; an element you point at in the browser comes as a chip with its picture. A model or harness that cannot see a picture gets its path, and so does a harness that shows pictures only to a model known to see them, or, as Goose, only to models on its own list; the composer says so before you send. To Hermes Agent a picture goes only where the model is known to see, because Hermes can show one to another service ([Hermes and pictures](#hermes-and-pictures)). A file goes as what is in it or as its path, by the harness. A message sent while a turn runs is read on the way (see **While it works, just write** below). Where Return does something else than send, a word beside the arrow says so, such as **Add**, **Deny with This** or **Keep Planning**. What you type stays as you type it, here and in the app's other fields: macOS puts no full stop for two spaces, no curly quotes and no long dashes into a command. What the composer holds comes back after a quit.
- **Over the composer** a card holds, a line each, the plan the harness works through, the files the turn has changed so far, and at most one notice: a folder or hooks to trust, a chat that may be stuck, or a context that is almost full. While a question or a failure waits in the conversation, only a folder to trust is asked about there.
- **Chats take turns.** A Mac answers one chat well and three badly. So on oMLX, Ollama and a custom endpoint on this Mac a message waits while another chat on the same engine is at work. It stands over the composer, says for whom, "Waiting for design-system · 1:12", and goes by itself; the chat's row says the same in grey. **Send Anyway** sends it at once, and **Edit** or Stop puts it back into the composer. A chat that asks you something holds nobody, and what goes into a turn that already runs never waits. A chat in its terminal can't be made to wait, and holds the others for two minutes at most after its last sign of work. A benchmark goes first and to its end, and the message says about how long that takes. llama-server says how many it answers at once, and that many chats go together. **Settings › Engine › Chats Take Turns** switches it off for an engine.
- **While it works, just write.** **Return** adds your message to the turn that runs: the model reads it after the step under way, such as a command or a change to a file, and goes on with its task. Until then it stands over the composer with "Read after this step". A click on those words has the other time, **When It Finishes**, for the next task, and **Stop This Step and Send**, which says what it ends: "Ends npm test, which has run for 4 min". The pencil takes the message back into the field, and the cross takes it out. Codex, Goose, OpenCode and Hermes Agent keep a message themselves: in those you have a few seconds, and then it can't be changed. Several messages each have their own time, and stand in the order in which they are read. To send one when the turn is over from the start, hold **Add** and choose **Send When It Finishes**. A command such as `/compact` always waits for that. If you quit meanwhile, what the model hasn't read waits over the composer at the next start, for you to send.
- **What the model reads with it.** A small model easily takes a question in the middle for the end of its task. So one line goes along: "(Sent while you were working. Unless it says otherwise, go on with your task afterwards.)" Under your message it says **Read while it worked**; a click, or the pointer over it, has the line. Claude Code says something like it by itself, so there none is added. After **Stop This Step and Send** a small model may still not come back to its task: then say what it is to go on with.
- **Kept prompts.** To use a message again, right-click it and choose **Keep as a Prompt…**, or take the last one from the **Chat** menu, which also keeps what stands in the field unsent. Give it a name, and `/name` writes its words into the field of any chat, whatever the harness. Nothing is sent until you press Return, so you can change it first. What you type behind the name, as in `/check-diff only cart.ts`, goes along. Write `___` where something is to be filled in: the first one is selected for you, and Tab goes to the next. A prompt is for every project or only for this one. To change, rename or remove one, choose it in the `/` list and press ⌘E, or right-click it. A command of the harness's own always keeps its name, so the sheet asks for another one, and where a harness has the name of a prompt later both stand in the list, the harness's first. A file that can't be used, such as one over 100,000 characters, stands there in grey with the reason. Pictures and files are not kept with it. The page's field has the prompts too, also where new chats open in a terminal. In a chat that runs in its terminal the `/` list is the harness's own and doesn't have them, and OpenClaw, which has only that, never does.
- **Edit** on one of your messages takes a Claude Code or Codex conversation back to it, and its files too where you choose, and sends it again.

#### What it asks you

- **Approvals and questions** are cards in the flow, with the harness's own answers: Deny, Allow Once and the one the harness can remember, which says where it is kept; or a question's choices, with Other…, Skip and Answer. While a card waits, what you write in the composer answers it: Return sends your words in place of a question's choices, with what you had ticked, as what to do instead of an approval, or as what to change in a plan. A message that waits can answer it too, from the words at its end; to keep one for the end of the turn, hold the button beside the field and choose **Queue**. A command or a change is on its card whole before you allow it: a long one scrolls in its box, and ⌘Return goes a page down and allows it only at its end. Where a card can't show all of a change, it says so. The card also marks characters that don't show, and says the rule that a remembered answer saves; such an answer leaves its mark on the step, "always allowed". A command that holds a key or a password can only be allowed once, as a remembered answer would write it into a file. Claude Code's plan is a card, **Start on this plan?**, with **Keep Planning**, or **Start** in Ask First or Accept Edits.
- **Trust this folder?** In its terminal Claude Code asks before it works in a folder it does not trust yet, because a folder's settings can run code as soon as it starts: hooks, MCP servers, plugins. Copilot CLI asks the same, and Codex trusts a project only when told to. In the Chat view the app asks it for them, on a card over the composer, with what in the folder can run code, and nothing starts before **Trust and Continue**. It looks each time a chat starts its harness, not only the first, so a plugin that came into the folder since is asked about too. A folder the harness trusts already is not asked about; one you trust in the Chat view stays trusted there, and its terminal asks once as before. Codex hears of your yes in its terminal too, and doesn't ask again. The yes is for what the project's `.codex` starts: how Codex asks, its sandbox, its internet and the folders it may write in stay as you have them, whatever the project's `config.toml` says. OpenCode and Oh My Pi never ask, also not in their terminals, and Qwen Code asks only with its folder trust turned on: the Chat view asks for them when a folder brings plugins, MCP servers, extensions or settings that let commands run without asking, such as `.qwen/settings.json` or `.omp/config.yml`. OpenCode also uses what lies in the folders above, up to the top of the git repository or, outside one, of the disk: the card names those files too. Only trust a folder you know the source of. Trusting it also lets its skills run the tools their `allowed-tools` name without asking while they are used, as Claude Code and Copilot CLI do by design; Copilot CLI also goes by the answers you saved there as "always allow", without asking again.
- **Hermes Agent** asks before it edits files, in its Default mode. It runs commands without asking, unless it thinks them dangerous, and the tools of your MCP servers in any case: its modes cover edits only, and its chat says so. Pi itself never asks before a tool runs, so in the Chat view an extension of the app's asks for it.
- **OpenCode** asks in the Chat view before it changes a file, runs a command, fetches a page, searches the web or uses a tool Shellstar doesn't know, such as one of your own MCP servers'. Your own rules under `permission` in OpenCode's configuration count: a refusal stays one, and a tool or a command you name runs without a question, as with `"docs_*": "allow"`, `"webfetch": "allow"` or `"git status": "allow"`. A rule that lets every command run or every file be changed doesn't count, for an agent of your own either. In its terminal OpenCode goes by its own rules, which by default ask before none of these.

#### What a turn changed

- **Review.** A turn that changed files ends with a card of them, with the lines added and removed. **Review** there has every file the chat changed, also those a command wrote, deleted or moved, with its lines or why there are none to show, as for a picture. The files stand by where they are: the project's own, those of each repository inside its folder, and those outside the project. It takes back a part, a file or all of them, also in the repositories inside, and names what stays, such as a file you changed since or one outside the project. In a file that you or a command changed as well while the turn ran, only the harness's own edits go back. A file that the harness didn't say it changed may be your work: **Revert File…** and **Revert All…** say so before anything goes back, and **Revert All…** leaves it where another chat worked in the folder too, or where Shellstar was closed before the turn's end. While a turn runs nothing is put back. The numbers are the same on the card, in Review and in Undo. The name of the file you read stays at the top, **Fold All** leaves only the names, and the arrows, Page Up and Down, Home and End scroll.
- **Answer a line.** Click a line in Review, write what you think of it and press **Return**. The note waits on the composer as a chip, such as `cart.ts:42`, and goes with your next message, together with other notes and whatever else you write. The agent gets the file, the line and your words. For several lines, select them and click the bubble beside them, or choose **Write a Note…** in the menu of the right mouse button. A line that was removed can be answered too. The pencil changes a note and × takes it off, in Review or on the chip, and **Esc** leaves the field without a note. Nothing is sent before you press Return in the composer. While the agent works, notes go as any message does, after the step it is at, and what it changes meanwhile comes into Review once you have closed the field. A message takes 50 notes. With macOS's keyboard navigation on, **Tab** goes to the lines, **↑** and **↓** choose one, **⇧** takes in more, and **Space** opens the field.
- The number in a note is the file's own as the message goes, also if lines were added above it since, so it may be another one than Review shows. If the line is gone, or it can't be told which of several it is, the chip says so or has the file's name alone, and the agent gets the line's text without a number.
- **All that the chat changed** stands in a line over the composer, "9 files changed in this chat", with how many of them are "outside the project", and a **Review** of its own. It counts every turn since the chat began, also what commands made and what subagents did, but not what you changed in between. It is there while a turn runs, and afterwards where it says more than the newest card. A file that the chat made and deleted again doesn't count.
- **Repositories inside the project,** as in a folder that holds several projects, or a linked worktree, count file by file, up to 30 of them. Your repositories are only read for that: Shellstar writes nothing in them and runs none of their hooks and filters.
- **A file with a new name** that a command moved counts as two: one that went and one that came.
- **"At least 9 files"** stands there, and on the turn's card, where something is known to be missing. Point at it for the reason: a folder without copies for Undo, turns made in the terminal, a busy Mac on which the folder hasn't been looked through since the last steps, a repository that came with the turn or is one too many, a change outside the project that macOS didn't tell of, or a program that a turn left running. What such a program changed after the turn stands in Review under **May Be by This Chat**, as it may be your own work, and doesn't count.
- **Outside the project** Review also has what a command changed: a file that the command names, or one in a folder that it names or runs in. Each stands there by its name, as new, changed, deleted or moved. There is no copy of it from before, so it has no lines, and neither Review nor Undo takes it back. What isn't certain stands under **May Be by This Chat** and is in no number: what only a script's text leads to, what changed while another chat was at work there, what changed in the folder of a command that ran for more than a minute, as a server does, or in a file that it only names, what changed between a command's end and macOS's answer, and what a command wrote before its harness told of it. A chat that works in its terminal isn't known there: what that one changes in the same folder at the same moment counts as this chat's. In your home folder, Documents, `/tmp` and other places that hold everything, Shellstar asks only about a file that the command names. It never asks about Library, apps, the system's folders, folders with a dot name in your home folder and disks on the network. A file with a dot name right in your home folder, such as `~/.zshrc` or `~/.netrc`, can stand there by its name when a command names it.
- **What isn't counted.** Files that git ignores are listed only where the harness wrote them itself; Review says at its end how many others changed, and in which folders. A script, or an installer such as `npm install -g`, can change files outside the project that Shellstar doesn't see. If another chat worked in the folder at the same time, Review says that some of the changes may be that chat's.
- **Undo.** Beside Review, it puts the turn's files back as they were before your message, in every harness and also the ones a command changed. The conversation stays, and the harness is told with your next message. When it isn't sure that the harness made all of the changes, a sheet lists them and asks first: files a command changed, a file that isn't as the harness's edits left it, another chat at work in the folder at the same time, a turn during which Shellstar was closed, or a commit, which stays. A file you changed after the turn is named and stays as it is, new files go to the Trash, and **Redo** puts the turn's changes back. A turn that can't be undone says why on its card, as "Can't be undone: its files changed before they could be copied." While the copies are still being made, the card says **Preparing Undo…**. Not undone: what git ignores, files whose names say they hold secrets (`.env`, `*.pem`), files over 20 MB, what is in a repository inside the project, which the card says and Review can take back, and what a command did elsewhere, such as in a database or with `git push`. Undo is off in your home folder, in a folder with more than 50,000 files or 2 GB that git does not ignore, and with less than 5 GB free.

<p align="center"><picture>
  <source media="(prefers-color-scheme: dark)" srcset="images/changes-dark.png">
  <img src="images/changes-light.png" alt="Changes in This Chat, over the chat: 2 files, +5 −5, with Revert All…, Commit… and Done, and under them tokens/color.json and docs/buttons.md, each with its lines before and after, Open, Revert File… and Revert" width="840">
</picture></p>

#### Beside the terminal

- A chat in the Chat view has what one in its terminal has: the harness's hooks, the browser for agents and the Network page with its switches.
- **Stop** (⌘.) ends the turn and the command it was waiting for, which then says **Stopped**. Until the harness has ended everything the chat says **Stopping**, which with agents at work may take a while. After half a minute you can press it again.
- **What an agent does.** Click an agent in the frame, and the pane beside the chat shows it on its page **Agents**: its task, what it says, its steps as in the chat, what it does now with what that prints, and its report at the end. The arrows go from one agent to the next, and **Stop** ends the one in view where the harness can do that. The page follows along, and stays where you scroll to. An agent that is through can still be opened, also after you quit the app. This is there for Claude Code, Codex, Mistral Vibe, OpenCode and Copilot CLI. In Qwen Code, Oh My Pi, Goose and Hermes Agent there is no such page yet: a click on an agent opens its report in the chat. What a command prints comes as it runs with Codex, Copilot CLI and OpenCode, and once it has ended with the other two; what came in its very first moment Codex hands over only at the end. What an agent asks you is asked in the chat, and you can't write to one here. "Waiting for the model" means that it has asked the model and nothing has come yet: a model on your Mac may be busy with another agent, or still read or write.
- **Agents that work on.** Claude Code, Codex, Copilot CLI, Mistral Vibe, Qwen Code, OpenCode 2 and Hermes Agent can answer while the subagents they set to work, and Claude Code's workflows, go on in the background. One frame has them all where they were started: "2 agents at work, 1 waiting for you, 1 done", and under it each with its task, what it does now and its time. One that asks you or failed says so and is always in view; of more than six the others are one line, which opens. Of a workflow the frame says the numbers, "5 agents at work, 9 waiting, 3 done". Once all are through the frame is one line, "3 agents done · 1 min 12 s"; a click opens it. A click on an agent shows what it does, beside the chat (see **What an agent does**), or its report where the harness has no such page. The chat is at work until they are done, another chat waits its turn, and quitting ends them. What they want to run or change is asked in the chat as ever, under the frame. What you write meanwhile the main agent reads at once, once it has said all it had to, and they go on. **Stop** ends them all with what they run, **Stop All** in the frame ends the agents and lets the chat go on, and **Stop** beside one ends that one and lets the others go on, where the harness can do that: Claude Code, Codex, Mistral Vibe, OpenCode and Qwen Code. The main agent hears that you stopped it, and what it was asking you is declined. An agent whose last three commands or more all failed or were refused says so in its row. In Mistral Vibe an agent ends before its next step: what the model is writing goes on to its end, and the row says "Stopping once the model has answered". Hermes Agent stops one when you ask it to in the chat. Copilot CLI, Goose and Oh My Pi can't stop one alone. Codex goes on without one you stopped, and keeps that one's own conversation among its archived sessions. All of them at once Mistral Vibe, Qwen Code and OpenCode 2 can end only with their program, so a **Stop** of the turn takes a few seconds there, and they go on with the same conversation. Hermes Agent runs its subagents in its gateway, a program for all its chats, where no Stop reaches them: they work on, also once the chat is closed. The chat says so. Ask Hermes Agent to stop them, or end them with `hermes gateway stop` in a terminal, which ends whatever else runs there too. In OpenCode a subagent can't ask you: what would need your yes is refused there, and the main agent asks instead. What your own rules allow it still does, and your `opencode.json` stays as it is. What they changed is among the turn's changes and in its **Undo**.
- **Ultracode.** With Claude Code the effort's panel has a switch for it under the levels, from version 2.1.284. With it on, Claude Code writes a workflow for each larger task: a script that splits the task among several agents and puts together what they find. It stays on for the chat, at any effort, until you turn it off, and the effort's button says so. `/effort ultracode` does the same. It is for big tasks with parts that don't need each other, and it takes much longer on a model on your Mac: each agent has a long prompt of its own, which the model reads first. So on an engine on this Mac a workflow runs one agent at a time with up to 32 GB of memory, two with up to 64 GB and four above, or fewer where the engine answers fewer at once. Set `CLAUDE_CODE_WORKFLOW_MAX_CONCURRENT_AGENTS` in your shell for another number. Agents that Claude Code starts by itself outside a workflow are not counted: it has no limit for those while Ultracode is on. A small model doesn't always manage to write a workflow. In its terminal Claude Code turns Ultracode on with its effort at Extra High. Codex has something like it, the effort Ultra, which the app does not offer: it hands its agents their tasks in a sealed form that oMLX and llama-server don't read.
- **A command of Codex's that outlives its turn,** such as a dev server, says **Still running** on its line, with a **Stop** of its own that ends it and what it started. Later the line says how it ended. After the chat was started again it may say **Was still running**: then Codex wrote down no end of it.
- **Moving a chat while the model replies** asks first, as it stops the reply: **Move When the Reply Ends** waits for it, with a clock on **Chat | Terminal** and ⌘J to take it back, and **Stop and Move** does not. What is in the composer, queued messages too, is there again when the chat comes back.

| In the Chat view | Keys |
| --- | --- |
| Send the message, answer the card that waits with it, or add it to the turn that runs | Return or ⌘Return |
| Start a new line | ⇧Return or ⌥Return |
| Stop the turn | ⌘., or Escape in the composer while no card asks |
| Bring back your last message, to change and send again | ↑ in an empty composer |
| The prompts you kept, the harness's commands and the app's panels | / at the start of the composer |
| A file of the project | @ |
| Choose in the / or @ list, take it, close the list | ↑ and ↓, Tab or Return, Escape |
| Edit the kept prompt that is chosen in the / list | ⌘E |
| Go to the next `___` of a prompt in the composer | Tab |
| Allow the first approval that waits, once; a page down first while its command goes on below | ⌘Return |
| Allow it with the answer that is remembered | ⌥⌘Return |
| Deny it | Escape, or ⌘Return with a note written in the composer |
| Start Claude Code's plan, or keep planning | ⌘Return, Escape |
| Find in the conversation, the next, the one before | ⌘F, ⌘G, ⇧⌘G |
| Show the chat in its terminal, or in the Chat view again | ⌘J |
| Begin a new chat in the other place than Settings says | ⌥ as you start it |

### Go On Without Me

You leave, and the chat you have open goes on. **Go On Without Me…** in the menu under its name, or in the Chat menu, says what it goes on with, what it may do and when it stops.

- **What it may do is yours to say.** **Don't ask in** the project's folder is off until you switch it on, unless the chat or the project has it already. With it the chat is [kept to its folder](#keep-to-this-folder) and edits and runs commands without asking; a database or another server on this Mac stays in reach. Without it the chat stays in its mode and waits at its first question; what that mode runs without asking, it runs while you're away too. **Block the internet** is on until you switch it off.
- **When the limits begin.** They count from a start of the harness. A chat that rests starts again at once, and its message goes only when macOS says that the limits hold. While a turn runs, that is once it ends or first asks for something: Shellstar stops it there, starts it again on the same conversation and tells the model to go on.
- **When it stops:** when it is done, at the hour you set, when it repeats the same step again and again, with an error, on battery below 50%, when the Mac gets too hot or has less than 10 GB free. In the evening the hour is 07:00, and in the day 8 hours from now; the menu beside it has others. When the engine goes away, it waits up to 30 minutes for it and goes on.
- **Questions are never answered for you.** Whatever it asks waits: a question, a plan, and with **Don't ask in** also web pages and MCP tools, unless you allowed them in the harness yourself. In Never Ask and in Auto, and in Hermes Agent, some or all of that runs without a question. Two minutes after it asked the chat is no longer on its own, and the Mac may sleep.
- **While it is on,** the bar says **On Its Own**. Click it when you're back, or choose **I'm Back** in the menu: the chat is in its mode from before again. It says nothing until it stops, then it calls you once. The first message it gets says that nobody can answer questions, and you see that under it.
- **Afterwards** a line in the chat says from when to when it was on its own, and why it stopped. The folder and the internet stay closed for this chat until you press **Put Back**.
- **The lid stays open.** With it closed the Mac sleeps, and the chat goes on when it wakes, if the hour hasn't passed. A locked screen stops nothing, but if the chat has to start again behind it, macOS may ask for your Keychain there.
- **It works in the project itself,** not in a copy: **Undo** and **Review** are there as for any turn. For new tasks in a worktree of their own there is [Run Later](#run-later).
- **Not everywhere.** Hermes Agent can't be kept to a folder, and OpenCode and Oh My Pi can't be in a chat begun without it: there the chat stays in its mode. In its terminal a chat can't do this. After a quit or a crash nothing begins by itself, and the chat comes back in the stricter of its own mode and the one it was in while you were away: from Never Ask that is Don't Ask in This Folder. **Put Back** brings back its own. Should Shellstar crash in the middle of a turn, the harness may still finish that turn, with what its mode does without asking: in Never Ask that is everything. With **Don't ask in** it is nothing, as each edit and each command needs Shellstar's yes.

### Keep to This Folder

A chat can be kept to its project: it changes files only there and in temporary folders, and can't read your keys, your other projects or the rest of your home folder. Because it can't leave, it can also stop asking. The first place under the field of the project's page has the three choices, **Files anywhere**, **This folder only**, and **This folder only, and don't ask**, and **Also Allowed and What Works Differently…** opens the sheet with the rest. It counts from a chat's next start.

<p align="center"><picture>
  <source media="(prefers-color-scheme: dark)" srcset="images/fence-dark.png">
  <img src="images/fence-light.png" alt="Keep to This Folder for coffee-store: Files anywhere, This folder only, and This folder only, and don't ask, each with what it means, then Also Allowed and What Works Differently" width="840">
</picture></p>

- **How it holds.** The harness and everything it starts run in a macOS sandbox. Each start is tried first: the chat's own process must fail to write a file outside, or nothing starts and a card says so, with **Try Again** and **Start Without It** for this once. The lock beside the mode in the composer shows only while macOS itself says that this chat's process is held.
- **What ran before.** A program that a chat had started before it was kept, such as a server in the background, stays outside: a sandbox can't be put around what runs already. It is named over the composer or the terminal, with **Stop** beside it. The lock is off as long as one of them runs, also when you have put the notice away, and a chat in Don't Ask in This Folder asks first until then. In their own terminals **Codex and Pi** don't ask before a command, also not while something of the chat is not kept.
- **Don't Ask in This Folder** is a mode in the composer's menu. The harness still asks, and Shellstar allows edits, commands, reads and searches one by one, each after another look at whether all of the chat is kept. Plans, questions, web pages and MCP tools ask you. If something is not kept at that moment, such as a program that ran before, or a chat you started once without the sandbox, the chat asks you as in Ask First. A line over the mode says why, and it goes back by itself. It is for the Chat view; in its terminal a harness asks as it always does.
- **For one chat.** **Keep to This Folder** at the end of the mode menu, or in the menu of a chat in its terminal in the sidebar, starts the chat again with it on or off, and the conversation stays. Where it can't be switched, it says why.
- **Also Allowed** opens more folders to the project's chats, such as a package beside it. The home folder and a folder that holds your keys can't be added.
- **What works differently.** `git push`, SSH, `gh`, `sudo` and Docker don't work, and Git's settings and hooks can't be changed. A named pipe that a script makes in `/tmp` under a name of its own is refused; one in `$TMPDIR` or in a folder of `mktemp -d` works. Programs download their packages again the first time, into folders of the chat's own. Swift packages build only with `--disable-sandbox`. OpenCode 1 can't fetch the ripgrep it searches with; if your Mac has none, the chat says so as it starts, and `brew install ripgrep` helps. A file that you add to a message from outside the project goes as a copy, which only that project's chats can read, and none can change: your own stays as it is, and so does the project. A folder from outside is not copied: allow it under **Keep to This Folder**, or add the files the chat needs. In Plan mode Claude Code can't save its plan file, as all chats' plans are in one folder: the plan is in its reply then, or you press **Ask for the Plan** on the card.
- **At a turn's end**, "Kept out of 3 places" opens to what the chat was refused. What a harness looks for by itself each time, and works without, is not among it: Claude Code's own logs, for one. macOS tells that only to an administrator's account.

What each harness adds:

- **Codex** has a sandbox of its own, which can't run inside another, so it is off here. The internet stays closed to Codex and its commands, as its own sandbox had it. In its terminal it asks nothing before a command, and Read Only in the Chat view only asks before each change. In a project you have trusted neither in the app nor in Codex, its terminal asks at each start, and **Open restricted** goes on without the project's own Codex settings. With **Block Internet** on, a Codex chat is always kept to its folder, whatever the project says, because its own sandbox can't start there.
- **Codex, Copilot CLI, Goose and Mistral Vibe** keep the chats of all projects together, so a kept chat can read and change the others' too.
- **Copilot CLI, Qwen Code, Goose and Mistral Vibe** have to be started once without it, to set up their own files. The card says so.
- **OpenCode and Oh My Pi** keep the conversations of kept chats apart, so a chat begun with it off can't go on with it on, or the other way round.
- **Hermes Agent and OpenClaw** can't be kept: they run their tools in a gateway outside the chat.

What it does not promise:

- **The internet stays open**, unless Block Internet is on, and so do servers on this Mac, such as a database. What a chat can read in the project it can also send away.
- **With the internet shut, by Block Internet or in Codex,** `curl` and macOS's Python don't trust a server on this Mac whose certificate only your keychain knows: they say "unable to get local issuer certificate". The macOS service that would tell them also fetches an address that a certificate names, so it stays shut there.
- **A chat with OpenCode 2 that you open later** has a server on this Mac, and a program in the kept chat that looks for it could use it to work outside. The same goes for a chat with Block Internet.
- **What the chat leaves in the folder runs with your rights when you run it.** A changed `package.json`, `Makefile` or script does what it says once you start it yourself, or your editor does.
- **Files outside your home folder can be read**, as on any Mac: programs, `/Library`, `/opt`. Other disks and `/Users/Shared` are closed.
- **Repositories inside the project** are guarded, their hooks and settings, as far as they are there when the chat starts, four folders deep and up to 50. One that the chat makes later, or more of them, is not: look at its hooks before you use Git there.
- **A folder that a chat moves among its harness's saved chats may hold a link** to somewhere else. A single link there is refused, one inside a moved folder is not. It could matter when you go on with that chat without the sandbox.
- **Other things a program can see** stay open: the names of files that change on this Mac, the variables that other programs of yours were started with, and perhaps macOS's own list of background jobs.
- It is for chats in the window. A chat that opens in the Terminal app can't be kept: with **Open Chats In** set to Terminal App, a new chat in such a project does not start and the window says why, and the Terminal menu asks first.

### Check After Each Turn

"Done" is the model's word. A project can have a command of its own that says so too: its tests, a build, a linter. Shellstar runs it after each turn in the Chat view that changed files, and the turn's card ends with what came of it: "Checked `npm test` · 13 passed · 12 s". A failure is open, with the end of what it printed. The check's place under the field of the project's page, **No check** at first, opens it.

<p align="center"><picture>
  <source media="(prefers-color-scheme: dark)" srcset="images/checked-dark.png">
  <img src="images/checked-light.png" alt="The end of a Qwen Code turn: its steps in one line between two texts, its reply, and the card with the file it changed, Undo, Review and Commit…, and under it Checked npm test, 9 passed" width="840">
</picture></p>

- **The command** is one line, which your login shell runs in the chat's folder. The field offers what the project's files name, such as the `test` script in `package.json`. **Try Now** runs it before you save. It is a program with your rights that nobody is asked about each time, so take one that you would run yourself.
- **When it runs.** After a turn that changed files, also ones that only a command changed. Not after a turn that you stopped or that failed, one in plan mode, or while a message of yours waits; the next turn's end sees to it then. **Chat › Run Check**, and **Run Again** on the line, run it at any time in between.
- **Send Failure Back** sends the end of the output to the chat and asks it to fix the cause, without changing or skipping tests. With **Send Failures Back by Itself** on, nobody has to press it, up to as many times as you choose, and you are told once, at the end. It stops when the check passes, after the last try, when the same failure comes twice, or when the chat changes nothing. It also stops for you: when you send a message or have one begun in the composer, undo a turn, or press **Stop** over the composer.
- **"Tests changed"** stands on the line when the chat changed the project's tests, or the file the command comes from, since your last message. A pass is not green then: look at what it changed.
- **A Swift package in a kept folder.** Swift's own sandbox can't start inside the chat's, so Shellstar runs `swift test` there as `swift test --disable-sandbox`; the chat's sandbox is around it. A script of yours that calls `swift` or `sandbox-exec` needs the same word itself. Without it the line says **Its own sandbox can't start here**, and the model isn't told of a failure.
- **What holds the chat holds its check.** With Keep to This Folder or Block Internet on, it runs in the same sandbox. When that can't be made, or you have not trusted the folder yet, it does not run and the line says so. **Try Now** asks for that trust as a chat does.
- **What is blocked for the chat is blocked for its check.** It reaches what the chat reaches, by the chat's own proxy: single sites, the local network and Block Internet count for both, also in a task of Run Later and in **Run Check** after a merge. The Network page lists it under the chat. **Try Now** has no chat to ask, so where the project blocks anything it reaches this Mac alone.
- **What isn't the code's fault is never sent back.** A worktree doesn't have what git leaves out: "node_modules isn't here", with **Take It Along**, which brings it from the project and runs the check again. A check that fails after something you blocked stopped it says **Blocked**, and over the composer stands what it couldn't reach, or that it had no internet. Shellstar can't tell whether it would have failed without that too, so look at what it printed, or allow the site on the Network page and run it again.
- **It ends** after the minutes you chose, when you press Stop, and with the chat, together with everything it started. What it wrote itself, such as a coverage report, belongs to the turn, and **Undo** takes it back too.
- **What came of it stands in the chat until you quit Shellstar.** It isn't kept with the chat, so after a restart the turns have no "Checked" line. **Chat › Run Check** checks the newest one again.
- Before a commit, **Commit…** says how the last check went. After **Merge Back…**, **Run Check** runs it in the folder that was merged into, and the same sheet says what came of it.

### Run Later

A list of tasks for the night. Shellstar works through it, one task after the other, each as a chat of its own in a git worktree of its own, and says in the morning what came of each.

- **Add a task.** Write the first message of a new chat, on a project's page or in the chat, then hold the Send button, or click it with the other button, and choose **Run Later**. **Chat › Run Later** (⌥⌘Return) does the same. The list shows itself the first time. Later it is under **File › Run Later…**: drag tasks into order, or right-click one to move or remove it. The tasks that wait also stand under their project in the sidebar, with a clock. A click there shows the task, whose words you can still change.
- **What a task needs.** A project in Git with a commit, and [Keep to This Folder](#keep-to-this-folder) set to **This folder only, and don't ask**, because nobody is there to answer. The list says at each task what is missing, and **Turn On…** opens the project's choice, which stays yours. Hermes Agent and OpenClaw can't be kept to a folder, so their tasks don't start.
- **When, and how long.** **Start** has the hours of the evening and the night, or **Now**. **Give Each at Most** is 30 minutes to 4 hours of work: waiting for the engine and the Mac's sleep don't count. **Internet** is blocked unless you choose **As in the Project**. Servers on this Mac stay in reach.
- **While it runs** the tasks are chats like any other: open one, stop it or answer it. If you write in one, it is yours, and the list goes on without it. Your own chats go before the list on the engine. While the Mac is locked its Keychain may be too: then macOS may ask for it on the screen, and a Claude Code chat gives its first reply about ten seconds later. The Mac stays awake until the list is done, but not with its lid closed.
- **Its check.** With [Check After Each Turn](#check-after-each-turn) the project's check runs in the worktree after each turn, and a failure goes back to the model, three times where the project sends none back. **Passed its check** is said only of a run that saw the last change, and not when the task changed the tests. A project without a check can have one with **Add Check…** on the list; without it a task is **Done, not checked**.
- **Questions are never answered for you.** A task that asks something waits two minutes. Then it says **Waits for your answer**, keeps its chat, and the next one begins. The list shows the question in the morning, and why it was asked, for example because a program that your shell files start runs outside the task's folder.
- **Every task ends**, with what it left running, such as a server: by itself, when its time is up, or when it goes in circles: the same step again and again with nothing new done in between, the same failure three times, and five times where it changed something in between, three edits of one file in a row that fail, or the same click five times with nothing seen of it. Waiting for something, as for a build, is no circle. The whole list stops when two tasks in a row meet the same trouble, when a notebook is unplugged below 50%, when the Mac gets too hot or has less than 10 GB free, and with **Stop the List**.
- **In the morning** one notification, the bell over the sidebar until you have looked, and the list with a line for each task: what came of it, how many files it changed, how long it worked, and what it asked or how its check failed. Each task's chat has the same sign in the sidebar. **Review** shows its changes, **Commit…** asks before it commits them, and **Merge Back…** and **Remove Worktree…** are in the Chat menu. Until then a task's work stays in its worktree, on a branch named `later/…`. Shellstar commits, merges and removes nothing of it by itself.
- **After a quit or a crash** nothing starts by itself. What ran is **Interrupted**, with **Run Again**. The bell says that the list was cut off, and the window opens on your project.
- **Trust.** Where a harness asks whether you trust a folder, your yes for the project counts for a task's worktree too, but only while the harness's settings, hooks, plugins and skills there are byte for byte the project's. If one differs, the task does not start, and the list names the file.

### The terminal

- The terminal behaves like the one you know. Shift+Return starts a new line, Option types the characters of your keyboard layout (`@`, `[`, `{` and so on), Option with an arrow moves by word, ⌘C and ⌘V copy and paste, and a file dropped on the chat is typed as its path. ⌘-click a path that the harness prints, such as `src/cart.ts:42`, to open the file in your editor at the line. ⌘F finds, ⌘G and ⇧⌘G go on to the next match and the one before. Faint text is drawn dark or light enough to read in both appearances.
- The harness starts through your login shell, as it does in the Terminal app, so it sees the same `PATH` and environment.
- **Settings › Appearance › Terminal Font** sets the font of the built-in terminal for every chat. It lists the installed fonts whose letters are all one width, and starts with the system's monospaced font. **Text Size** there sets the size, as ⌘+, ⌘− and ⌘0 do in either view: the Chat view's text, its cards and its composer grow and shrink with the terminal's.
- The terminal is not the slow part. Measured side by side, it takes in text five to seven times as fast as Terminal.app and needs about as little of the processor while a chat works. [How fast the terminal is](how-it-works.md#how-fast-the-terminal-is) has the numbers.
- To keep using Terminal.app for chats, choose **Settings › Chats › Open Chats In › Terminal App**. The launcher then hands each chat to Terminal and quits, or waits in the menu bar when it has its item there.

## Keys

| Action | Window | Terminal menu |
| --- | --- | --- |
| New chat | Return or ⌘N | Return |
| New chat in a git worktree | ⌥⌘N, or the branch's menu under the field | |
| New chat without a project | ⌃⌘N, or a shortcut of your own from any app | |
| Continue the last chat | ⇧⌘N | C |
| Resume an earlier chat | ⇧⌘O, or click a chat | R |
| Go to a project, a chat or a command | ⌘K | |
| All models of the engine | ⇧⌥⌘K, or **Manage Models…** in the model's panel | M |
| Change the harness for the folder | ⌃⌘K, or click it in the field; the arrows and Return choose | |
| Change the model or the engine | ⌥⌘K, or click the model in the field; type to search, the arrows and Return choose | T |
| Change the effort, or turn Ultracode on | ⌥⌘E, or click the effort in the field; the arrows and Return choose | |
| Put a new chat's first message on the list for the night | ⌥⌘Return, or hold **Send** | |
| What new chats of the project reach, on the disk and on the internet | The first two places under the field of the project's page | |
| What every agent should know about the folder | **Instructions** under the field | |
| A command that checks each turn | The check under the field | |
| Extra arguments for the folder | **Launch options** under the field, or **Project › Launch Options…** | |
| Load or unload the model | ⌘L, and L in the model list | |
| Choose a folder | ⌘O | N |
| Pin or unpin | ⌘D | F |
| Show in Finder | **Project › Show in Finder** | O |
| Open in your editor | **Project › Open in Editor** | E |
| Close the chat that is shown | ⌘W | |
| Close the browser's tab, while the keyboard is in the browser and it has two tabs or more | ⌘W | |
| Show the next or previous open chat | ⌥⌘↓ or ⌥⌘↑ | |
| Show the next chat that finished or needs you | ⌥⌘A | |
| Fold or open the selected project's chats in the sidebar, or every project's with ⌥ | ← or → | |
| Bigger, smaller or default text in chats, or the browser's page while the keyboard is in it | ⌘+, ⌘− or ⌘0 | |
| Show or hide the status bar under a chat | ⌘/ | |
| Show a chat in the Chat view, or in its terminal again | ⌘J | |
| Begin a new chat in the other place than Settings says, Chat view or terminal | ⌥ as you start it | |
| Show or hide the pane beside a chat | ⌃⌘I | |
| Show or hide the browser beside a chat | ⌥⌘B | |
| Point at an element in the browser, for the agent | ⇧⌘C | |
| New tab in the chat's browser | ⌘T | |
| Reopen the tab closed last | ⇧⌘T | |
| Load the browser's page again, or find in it, while the keyboard is in it | ⌘R or ⌘F | |
| Show the next or previous tab | ⌥⌘→ or ⌥⌘← | |
| Filter, or find in the chat that is shown | ⌘F or / | B, then type |
| Undo a removal | ⌘Z | U |
| From the page's field to the list of projects | Esc | |
| From the list to the field of the page or the chat that shows | Return | |
| Close what is open: a panel, then a sheet, then the search. The window stays; ⌘W closes it | Esc | |
| Settings | ⌘, | , |
| Check Setup | ⇧⌘K | |
| Switch to the other interface once | File › Open Terminal Menu | G |
| More commands | The menu bar, or right-click a project | ? |

In the window a letter is never a command, because you write on a project's page. What you type goes to the page or the chat that shows, also right after a click in the sidebar. Every command is in the menu bar. The Chat view's own keys are in [The Chat view](#the-chat-view).

## The status bar

The status bar under a running chat says what the chat is running on and how busy the Mac is: first the engine, with a green dot while it runs, a pop-up whose menu says how the engine is and offers Start, Reload, **Check Setup…** and the engine's settings; then how much of the context window the conversation takes, how fast the model writes and reads the prompt, the memory the model or its server takes, and the Mac's CPU, GPU and memory in use. Under a terminal the engine has the model that gave the newest reply beside it, and the reasoning effort follows, as **Effort high**; in the Chat view the composer has both, the effort only while it isn't the harness's own. While the model is at work the speeds are live, and after a reply in the Chat view they are that reply's. The context turns orange when the conversation takes 85% of the window, and the chat's row then says **Context almost full**, for Claude Code and the harnesses that get the app's hooks also while another chat is shown. Right-click the bar to choose what it shows; ⌘/ hides it, and the model then joins the window's subtitle, between the harness and the path.

- A chat stays on its engine when its project takes another, also when you resume it, move it to its terminal or start the app again. If that engine is off, the window says so. A chat asks you before it goes on at a computer where it hasn't been, and one from before 1.0.3 asks once, as nothing says where it ran. The bar's engine is then still the chat's, and so is all that its menu does. Its dot is grey until something has asked it.
- Click **Context** to see what fills it, once something has been counted: the system prompt and tools, your messages, the replies, the model's thinking as long as it stays there, the tool calls and what they brought back, with **Compact**, **MCP Settings…** and **Instructions…** where they do something for the harness. The total is the harness's own count. In the Chat view Claude Code counts the parts itself between turns; while it works, that count stays and the messages grow by what came since. For the other harnesses the parts are the app's estimate from the length of the text, marked **≈ Estimate**, and they always add up to the total. Under them stands what came **before your first word**, the rows over Messages together, and how long the model takes to read it, where its speed was measured on this Mac.
- Rest the pointer on a number to read what it is. The model and the effort follow `/model` and `/effort` with the next reply. The memory figure, `Memory 31 of 64 GB`, is the one oMLX's own menu bar shows. For a model in Ollama's cloud the bar says **Model in the cloud** in the place of the memory it takes.
- What the engine says a model takes stands as **Model**: `Model 18.4 of 48 GB` on oMLX, with its limit, and `Model 7.8 GB` on Ollama, with `all models 12 GB` after it when more than one is loaded. Where a part of an Ollama model isn't in graphics memory, `40% on CPU` says how much the processor runs, which is slower. A server on this Mac that doesn't say what its models take, such as llama-server, LM Studio, mlx-lm or vLLM, stands as **Server**: `Server 7.8 GB` is measured by the app and is all that the program takes, with every model it has loaded. A server on another computer has no such figure.
- While the model is at work the two speeds are of this moment, and they are drawn in the stronger colour. oMLX and llama-server say them themselves, summed over every reply that model is writing, as oMLX's own Live Activity shows them.
- On every other engine the Chat view counts how fast the model writes, from the words, the thinking and the tool calls as they come: `Writes ≈ 24 tok/s`. The **≈** marks an estimate. It is that chat's own speed, shows after two or three seconds of writing, and is no longer of this moment while a tool runs or a prompt is read. Where words come too seldom to tell, there is none.
- Once a reply is over, its measured speed takes the place of the estimate, in the bar and in the row under the reply. Claude Code, Codex, Pi and Qwen Code say how many tokens a reply had. With the other harnesses Shellstar counts those too, unless the engine is oMLX, and the **≈** stays.
- Between replies each speed falls back to the speed oMLX measured in the hour that runs, else since the hour before, else today, else over the last seven days.
- The Mac's memory turns orange when macOS runs short of it, and red when it is critical.
- In the Chat view a notice over the composer says it too, once the turn is over: **Compact Now** has the harness compact the conversation there and then, and **New Chat from Summary** opens a new chat in the same folder, on the same model, whose composer holds what this one came to (your messages, the plan, the files changed and the last reply) for you to change or send. The × puts the notice away until the context has grown by another five points. **Compact** in the context's popover does the same as Compact Now.
- A new chat's context is empty. Until the harness has counted the conversation, as in one you go on with or just after it was compacted, the bar says the window alone, `Context 256K`, without a meter. In the Chat view the bar stays when the program stops, with the last known count.
- When a request got no answer from the engine, its dot is not green until the engine has answered again: the app asks it at once, and the menu says **Asking oMLX again…** meanwhile.
- All facts show at first; **Settings › Status Bar** chooses them too, where the two speeds are **Writing Speed** and **Reading Speed** (prefill). A narrow window leaves out the least telling ones, the reading speed and the model's memory first, then says the context short, `8K` for `Context 8K of 128K`, and never wraps or cuts a number. **View › Hide Status Bar** or **Settings › Status Bar › Show Status Bar Under a Chat** turns it off.

## Models and memory

The model's button says whether the model is in memory, and while it loads how long that still takes. The model's panel has what is in memory now and what each model takes or needs, with **Load** and **Unload** for any of them; how large a context window each has stands under its name:

- **Loaded**, with the memory it uses out of the limit set in oMLX. **Unload** frees that memory. A model that Ollama runs partly on the processor says so: **40% on the processor, slow**.
- **On disk**, with the memory it needs. **Load** asks the engine to load it now, so that the first reply does not wait for it, and shows roughly how many seconds are left.
- **Too large**, when the model needs more memory than oMLX may use.

Unloading stops any reply that is in progress. When the engine is answering a request, or does not say whether it is, the launcher asks before it unloads, and names the harnesses of the running chats on that model: "which can cut off a reply in your Codex chat". The speed shows once oMLX has measured the model for at least ten seconds over the last seven days. The model list (⇧⌥⌘K) shows the size and speed of every model, and the memory in use on oMLX and Ollama.

The context window is the smallest one among the selected model and the Opus, Sonnet and Haiku models configured in oMLX, because Claude Code applies one limit to the whole session. An unloaded model may get a smaller window once it loads, so the number is an estimate until then.

A harness sends its own instructions and its tools before your first word: about 6K for Pi, 9K for Goose, 13K for OpenCode and Qwen Code, 15K for Oh My Pi and Mistral Vibe, 16K for Codex and 18K for Claude Code, with room for a first answer. A model with a smaller context says so under **Model**, and over the composer of a new chat in the Chat view, with where the engine sets it: "Qwen3-8B has 8K of context; Codex needs about 16K to start — pick a larger context in oMLX (the model's context window in its settings) or another model." Over the composer the note has **Choose Model…**, which opens the list of models as `/model` does. The chat starts all the same.

**Why a turn was slow.** An engine keeps what it has read of a chat, so that each message costs only what is new. Another model or another effort makes it read the whole chat again, and so does a model that was out of memory in between. Ollama lets a model that a chat loaded go after five minutes of rest; its own setting `OLLAMA_KEEP_ALIVE` changes that, and a model you load with **Load** before the chat asks for it stays until you unload it. oMLX says how long it loads and reads. With other engines the time is the wait for the first word, and the row says "about". There, reading again is known only in Claude Code, Codex, Pi and Qwen Code, once the engine has told how much it kept, and in every harness after the model was loaded again. Of an engine on another computer nothing is said.

## Engines

oMLX runs the models unless you choose otherwise. Ollama on this Mac and a custom endpoint, a server that lists its models at `/v1/models` such as llama-server or LM Studio, run them as well. The panel that the model's button opens in the field of every project's page lists the models of all of them, and the model you choose there, with its engine, is that project's alone; **Settings › Engine › Default Engine** chooses the engine of new projects. Each engine keeps its own model for each project, so a project that goes back to oMLX finds its model again. The window lists the engine's models with their context window, loads and unloads them, and shows the memory they take, as far as the engine tells it.

<p align="center"><picture>
  <source media="(prefers-color-scheme: dark)" srcset="images/engine-dark.png">
  <img src="images/engine-light.png" alt="The model's panel, open from its button in the field of a project's page: a search field, the two models in memory, one of oMLX and one of Ollama, each with Unload, and how much of oMLX's limit is taken, then the other models of oMLX with their context, what they can do and their size, then Ollama and Custom Endpoint, and at the foot Manage Models…, Engine Settings… and Compare…" width="840">
</picture></p>

The Terminal menu runs each folder on the same engine as the window. An engine that cannot run yet says so by its name, there and in **Settings › Engine › Default Engine**: **Ollama (Not Installed)** while Ollama is neither installed nor answering, **Custom Endpoint (No Address)** until **Settings › Engine › Address** has one.

- **oMLX** works as it always has: `omlx-cli` sets up the harness and starts it.
- **Ollama**, at `127.0.0.1:11434`, or where `OLLAMA_HOST` says when that is this Mac. The window lists its chat models with the context window each gets, loads and unloads them, and shows the memory a loaded one takes. Ollama's own context window is 4K, 32K or 256K by the Mac's memory, and it cuts a longer prompt without a word, so **Start Ollama** runs `ollama serve` with `OLLAMA_CONTEXT_LENGTH` at 64K unless you set it. An Ollama you started yourself keeps its own window: the window says when that is too small for the harness, and a model below the harness's minimum cannot be chosen. **Load** keeps a model in memory until you unload it; one that a chat loads stays as long as Ollama keeps any, five minutes after the last request unless you told it otherwise. Ollama's cloud models are listed too, marked **Cloud**. Their prompts go to ollama.com, so they are never chosen for you, and a chat with Block Internet on doesn't start with one.
- **Custom Endpoint**: a server that lists its models at `/v1/models`, at the address in **Settings › Engine › Address**. An address on this Mac is used at once. One on another computer is used only once you agree that chats then leave this Mac, for that scheme, host and port; over plain http the question says that prompts and the key travel unencrypted. Your yes is kept in the Keychain; after an update from 1.0.0 you are asked once more. **Allow…** asks again after a Cancel: in **Settings › Engine**, under the field of a project on that endpoint, and on the card of a chat that could not start there. A chat that has begun asks before it moves to an engine or a cloud model that isn't on this Mac, because the whole conversation goes along. The key, if the server needs one, goes into the Keychain under that address and into no file. When macOS asks about your keychain first, the app goes on meanwhile and says so where the key is needed; after a no, **Try Again** is beside **API Key**. On saving, or once a server that was down answers, the app asks which ways of asking it has, and offers the harnesses those serve. Where the server's answer doesn't tell, Settings says so and the harnesses stay available. It recognizes **llama-server**, whose router mode loads and unloads models and whose slots give the live speed (one started with a single model has it loaded as long as it runs), and **LM Studio**, which it asks to load a model with a context window long enough for every harness. Any other server, such as mlx-lm, vLLM, Jan, LocalAI, exo or Osaurus, gets its model list and no more.
- On Ollama and on an endpoint the app sets up each harness itself: Claude Code (through `ollama launch claude` on Ollama, never with `--yes`), Codex, OpenCode, Pi, Mistral Vibe, Copilot CLI, Qwen Code, Oh My Pi and Goose, each from what the server answers. Hermes Agent and OpenClaw can be set up only in their own settings files, so there they are listed as not available, with the reason. [Starting a harness](how-it-works.md#starting-a-harness) says what each is given.

What each engine tells the window:

| | oMLX | Ollama | llama-server | LM Studio | Other servers |
| --- | --- | --- | --- | --- | --- |
| Context window of each model | Yes | Yes | Yes | Yes | Where its list says one, as vLLM's does; else the window says to check the server's |
| Load and Unload | Yes | Yes | In router mode | Yes | No buttons |
| Memory a model takes | Yes | Yes, a loaded one's with its context | The size of its weights | The size of its weights | No |
| Memory of all loaded models | Yes, of its limit | Yes, without a limit | The whole server's, measured on this Mac | The whole server's, measured on this Mac | The whole server's, measured on this Mac |
| How much of a model runs on the processor | No | Yes | No | No | No |
| Live speed in the status bar | Yes, writing and reading | Writing, as Shellstar counts it (≈), in the Chat view | Yes, writing and reading | Writing, as Shellstar counts it (≈), in the Chat view | Writing, as Shellstar counts it (≈), in the Chat view |
| Speed of the newest reply, in the Chat view | Yes | Yes | Yes | Yes | Yes |
| Typical speed, load time | Yes | No | No | No | No |
| Requests in flight before an unload | Yes | No: it asks first | Yes | No: it asks first | |
| Started by the app | Yes | Yes | No | No | No |
| This Mac's CPU, GPU and memory | Yes | Yes | Yes | Yes | Yes |

On every engine Claude Code gets a reply limit of a quarter of the context window, at most 32,000 tokens (`CLAUDE_CODE_MAX_OUTPUT_TOKENS`), unless you set one: without it a small window ends in "Prompt is too long".

## Harnesses

Claude Code is what a folder starts until you choose otherwise. The panel that opens from the harness's button in a project's field lists the others: Codex, OpenCode, OpenClaw, Hermes, Pi, Mistral Vibe, Copilot CLI, Qwen Code, Oh My Pi and Goose. The choice is saved for that folder alone, so one project can run Codex while the next stays with Claude Code.

<p align="center"><picture>
  <source media="(prefers-color-scheme: dark)" srcset="images/harness-dark.png">
  <img src="images/harness-light.png" alt="A Qwen Code chat in the Chat view: Worked for 12 s, 5 steps, open to what it wrote and did, Read 2 files, then Edited a file, ran a command, its reply with a code block, and the file it changed with Undo, Review and Commit…" width="840">
</picture></p>

- On oMLX, oMLX configures the harnesses it has an integration for (Claude Code to Copilot CLI) and starts them. The launcher only says which one, and passes on **Continue** or **Resume** in the harness's own words. Qwen Code, Oh My Pi and Goose are not among oMLX's, so the app sets them up itself on oMLX too, with oMLX's address, key and models. On Ollama and on a custom endpoint the app sets every harness up, for that chat alone, and writes no file of the harness's own. **Harness** is in the Terminal menu as well (T).
- A harness the engine does not find on your `PATH` is listed under **Not Installed**. Choosing it shows the command that installs it, to copy. The launcher installs nothing itself.
- **Continue** appears for the harnesses that can go on with a chat. The project's page lists the folder's earlier conversations of every harness but OpenClaw, read from each harness's own records, with each chat's name, its model and its size where the harness keeps them, and the branch for Codex, Hermes and Copilot CLI. A click goes on with that very conversation, in its own harness: `claude --resume <id>`, `codex resume <id>`, `opencode --session <id>`, `pi --session <id>`, `hermes chat --resume <id>`, `vibe --resume <id>`, `copilot --resume=<id>`, `qwen --resume <id>`, `omp --resume <id>`, `goose session --resume --session-id <id>`. The list leaves out what the harness itself would: archived chats, the ones a helper or a background agent ran, a chat app's sessions, empty ones, and `codex exec` runs. **Codex Picker** opens Codex's own list in a chat, and so does the picker of the other harnesses that have one.
- The status bar under a running Codex or OpenCode chat shows the model of the newest reply and how much of the context window the conversation takes, and for Codex the effort, when the model has one. A chat that was open when you quit goes on with its own conversation at the next start, as with Claude Code.
- A running Codex chat is matched with its conversation by the file it holds open; OpenCode says nothing, so the launcher takes the conversation that changed last in the folder since the chat began. With two OpenCode chats running in one folder it cannot tell them apart and keeps what it knew of each, and an OpenCode that you run in the same folder outside the launcher can be taken for the chat's. [Codex and OpenCode](how-it-works.md#codex-and-opencode) says more.
- For the harnesses other than Claude Code, Codex and OpenCode the status bar shows the model the chat was started with and what the engine measures, and a chat that was open when you quit goes on with its own conversation at the next start only when it was opened from the list.
- The model list follows the harness: Claude Code needs a context window of 48K and holds every model to the Opus, Sonnet and Haiku models set in oMLX, Hermes needs 64K, and the others take any model.
- OpenClaw has neither Continue nor a list: it keeps its sessions per agent, and nothing in them says which folder one ran in. Its chat always goes on with OpenClaw's own main session, and it needs OpenClaw's gateway, which oMLX starts. A project that uses OpenClaw still lists the folder's chats of the other harnesses.
- **Goose**'s own `--resume` goes on with the newest session of any folder, not of this one, and it has no list to open. So the launcher reads Goose's sessions itself: Continue is the folder's newest, and the list has the others.
- Qwen Code, Oh My Pi and Goose report what they are doing through the terminal, as Codex and Pi do. Qwen Code and Oh My Pi also get the app's hooks, for what the terminal leaves out: why a turn failed, the tokens (Qwen Code's hooks say what the conversation takes, not what each reply took), and what an approval is for when the terminal does not say it. A waiting Qwen Code chat says it in Qwen Code's own words, such as "Permission needed: Shell". Goose gets no hooks: its own say no more than "waiting" and "thinking", and its plugins' hooks come only from its own folders. Its chat shows working, waiting for an approval with the tool's name, done and stopped, without a reason or tokens.
- **Compact** types `/compress` in Qwen Code and `/compact` in Oh My Pi and Goose. Goose then asks whether to compact; Return says yes.
- Codex and Pi report what they are doing through the terminal, as Claude Code does, and so do Hermes and Mistral Vibe, which carry the same reports. OpenCode reports through hooks that the app gives each chat it starts. Copilot CLI reports through the terminal and its hooks, and its hook for a question it shows marks the chat even when the terminal is late to say so. Their chats get the same marks, Dock number and notifications as Claude Code's, "Copilot CLI asks for permission" with `approve bash: npm test`, and a turn that fails says why. Codex and Pi also get hooks for what the terminal leaves out: what an approval is for, why a turn failed, and the tokens.
- The hooks are given for that chat only, on the command line or in a file in the app's own folder; no file of the harness's own is written, and hooks of your own go on working. Codex asks once whether to trust them (**Hooks need review**), in its terminal or, in the Chat view, on a card over the composer: **Trust and Continue** trusts them as Codex's own answer does, and **Not Now** leaves them off for that chat. OpenClaw has no hooks to give and does not report: its chat shows the bell when it rings it or sends a notification. [The harnesses' hooks](how-it-works.md#the-harnesses-hooks) says what each harness is given.
- The status bar's context comes from the hooks of Codex, OpenCode, Pi, Qwen Code and Oh My Pi, and from Claude Code's status line, and resting the pointer on it says how many tokens the chat has read and written so far. For that the app gives Claude Code a status line of its own, which runs yours, if you have one, and shows what it prints.
- A chat in its terminal is approved there: the app tells you that an approval waits, and offers no Allow or Deny over the terminal. In the Chat view an approval is a card with the harness's own answers ([The Chat view](#the-chat-view)).
- oMLX also sets up desktop apps (Claude Desktop, the Codex app, DeepSeek Harness). They are not chats in a folder, and the launcher leaves them to oMLX. DeepSeek Harness has a command as well, `dsh`. Shellstar doesn't offer it, because it couldn't be tried properly yet.
- **Settings › Harnesses › Default Harness** names the harness of every folder that has none of its own, in the window and in the Terminal menu. Until one is chosen there, `TOOL` in the config file names it.

### Updating a harness

oMLX starts a harness with the harness's own updater switched off. Claude Code, for one, neither updates itself nor says that it could when it is started that way, so a harness you only ever start from here stays at the version you installed. The app fills that gap:

- It asks the harness of the project you are looking at which version it is (`claude --version`, through your login shell), and once a day it asks the npm registry which version is the newest. When yours is older, a line under the field says so, "Claude Code 2.1.355 is available", and adds "not checked yet" when this Shellstar was not tried with that version.
- **Update…** on that line runs the harness's own update command in the window, after asking: `claude update`, `codex update`, `opencode upgrade`, and so on. You see what it prints and can answer when it asks. **Project › Update *Harness*…** does the same at any time.
- The update is for your whole account, not for one project. Chats that are running keep the version they started with. When it has finished, **New Chat** under it starts one with the new version.
- Hermes, Mistral Vibe and Goose are not on npm, so the app cannot say when they have something newer. Their update command is offered all the same: `hermes update`, `vibe update`, `goose update`. Qwen Code and Oh My Pi are asked for at npm (`@qwen-code/qwen-code`, `@oh-my-pi/pi-coding-agent`) and updated with `qwen update` and `omp update`.
- **Settings › Harnesses › Check for Harness Updates** switches the daily question off. The Terminal menu neither checks nor updates.

A harness that changes can change how it speaks, too:

- The Chat view was checked with Claude Code 2.1.355, Codex 0.179.0, Pi 1.11.0, Copilot CLI 1.0.129, Qwen Code 0.31.0, Mistral Vibe 3.2.9, Oh My Pi 19.8.9, Goose 1.64.0, OpenCode 2.6.7 and 1.19.6, and Hermes Agent 1.0.8, and the terminal with OpenClaw 2026.12.12. A newer version usually works. **Check Setup** says when yours is newer.
- When the Chat view can't follow a version, the chat says so on a card, with **Open in Terminal**, where the conversation goes on. That harness's new chats then begin in the terminal, and the line under the project's field says so, until the harness or Shellstar is updated or you press **Try Chat Again** there.
- A mode that Shellstar doesn't know is never guessed from its name. The chat goes on in one it knows that asks as much or more, and says so; where there is none, it doesn't start.
- **Copy Details** on that card copies the versions and the names of the messages that were not understood, never anything of the conversation, for a report.

### Launch options

The last of the five places under the field of the project's page, **No launch options** at first (also **Project › Launch Options…**), takes one line of extra arguments. They are added every time that project's harness starts there: a new chat, Continue and Resume, in the window and in the Terminal menu.

- Every word goes to the harness as it is. For Claude Code that could be `--permission-mode plan` or `--add-dir ~/Sites/shared`.
- A few options are oMLX's own, and those go to oMLX instead: with Claude Code `--cross-session`, `--opus <model>`, `--sonnet <model>` and `--haiku <model>`, and with OpenClaw `--tools-profile <minimal|coding|messaging|full>`. To hand one of these words to the harness itself, write `--` first: everything after it is the harness's.
- The sheet shows the command line the words lead to, so you see what goes where before you save. The Terminal menu's launch card names the options too.
- The line is split as a shell would split it: blanks separate words, single and double quotes group them, a backslash takes the next character as it is, and a leading `~` is your home folder. Nothing else is expanded and nothing is run: `$HOME`, `*` and backticks stay the characters they are.
- `--model` and `--api-key` are refused. The model is chosen on the project's page, and oMLX's key stays in oMLX's settings.
- The line belongs to one harness in one folder. Switch the project to Codex and it has Codex's line, which starts empty.
- `--cross-session` makes the chat reachable from other Claude Code sessions. For that, oMLX lets Claude Code send telemetry and feature-flag requests to Anthropic, which it otherwise keeps off. The sheet says so when you type it.
- A tier model set with `--opus`, `--sonnet` or `--haiku` is not counted in the context window the project shows. That number still comes from the tier models in oMLX's settings.

### Instructions

**Instructions**, under the field of the project's page, are what every agent should know about the project: how to build and test it, its rules. Write it once, and every harness that can read it has it when a chat starts there. Their place there says how many lines a chat is given and turns orange where the project's harness doesn't get them. The pointer on it names the file and every harness that misses it, and a click opens the sheet. **Instructions…** in the context popover opens the same sheet for a chat's project.

<p align="center"><picture>
  <source media="(prefers-color-scheme: dark)" srcset="images/instructions-dark.png">
  <img src="images/instructions-light.png" alt="Instructions for design-system: In the Project and Just for Me, the project's AGENTS.md with its build steps and rules, and Read By, where Claude Code, Codex, OpenCode, Pi, Oh My Pi, Copilot CLI, Qwen Code, Goose, Hermes Agent and Mistral Vibe each read AGENTS.md" width="840">
</picture></p>

- **In the Project** is the folder's `AGENTS.md`, the one file ten of the eleven harnesses read, so that git keeps it and everyone who works on the project gets it. The app writes it only when you press **Save**, and never makes one from an empty sheet. If the file changed on disk while the sheet was open, Save asks first: **Use Theirs** shows the file as it is now, **Replace** writes yours over it.
- **Just for Me** is yours alone, kept in the settings folder and never in the project or in git. The app gives it to the harness when it starts a chat there in its window, after the project's own: as Claude Code's, Pi's, Oh My Pi's and Qwen Code's `--append-system-prompt`, Codex's developer instructions (after those in your `config.toml`), Goose's `--system`, an instructions file for OpenCode and Copilot CLI, and Hermes Agent's prompt for the run. Mistral Vibe and OpenClaw take nothing for one run.
- **Read By** lists every harness and what it makes of what Save would leave: reads it, is given it by the app, misses it (with why), or cannot have it. OpenClaw reads its own workspace, never the project's folder.
- Claude Code reads `AGENTS.md` beside its `CLAUDE.md` in every chat in the window, through a setting of its built-in plugin that the app passes in its settings. A CLAUDE.md that imports `@AGENTS.md` is read once.
- A folder with **CLAUDE.md and no AGENTS.md** gets a warning: Codex, Qwen Code, Goose and Mistral Vibe don't read it. The sheet offers **Read it in every harness that can**, which changes no file (Codex reads CLAUDE.md as its fallback name, Qwen Code and Goose are given it when a chat starts; Mistral Vibe still misses it), and **Move it to AGENTS.md**, which shows the text AGENTS.md will hold and, on Save, writes it and leaves CLAUDE.md the one line `@AGENTS.md`. Nothing happens until you choose one and press Save.
- The sheet warns of the other traps: an `AGENTS.override.md`, which Codex, Pi and Hermes Agent read in place of AGENTS.md; Hermes Agent's own `.hermes.md`, which it reads in place of all the others; and a file longer than the 32 KB Codex reads.
- Instructions are read at the start of every chat, before anything else, so the sheet counts what they cost: `15 lines · ~180 tokens in every chat`. With a local model, that is that much more to read each time. Changes reach new chats; a running one keeps what it started with.
- A worktree's chats get the instructions of its repository, at the same place in it.
- A chat that opens in the Terminal app, with **Settings › Chats › Open Chats In** set to it or from the Terminal menu, gets only what its harness reads by itself, such as the project's `AGENTS.md`. **Just for Me**, AGENTS.md for Claude Code and **Read it in every harness that can** are for chats in the window.

### Hermes and pictures

Hermes Agent has a model describe each picture in a side task of its own. With the settings that oMLX writes this is the chat's model, so the picture stays with it. It is another service's model when two things come together:

- Hermes's own settings say that the chat's model can't see pictures (`supports_vision: false` in its `config.yaml`), and
- you are signed in to OpenRouter, Nous or DeepInfra in Hermes.

Then the picture goes to that service, also when the model looks at a picture by its path. Side tasks go by Hermes's settings alone: the app can't change them for one chat, and it writes nothing there. This line in the Terminal app keeps pictures with the chat's model, in all your Hermes chats:

```bash
hermes config set auxiliary.vision.provider main
```

### Claude Code's settings

oMLX starts Claude Code with its own address, key and model in the environment. An `env` block in Claude Code's settings wins over them, and the chat then quietly goes elsewhere: to another server, with another key, or to another model ([oMLX issue #2715](https://github.com/jundot/omlx/issues/2715)). The app looks for that in:

- `~/.claude/settings.json` (or the folder `CLAUDE_CONFIG_DIR` names),
- the project's `.claude/settings.json` and `.claude/settings.local.json`,
- managed settings in `/Library/Application Support/ClaudeCode/managed-settings.json`.

When one of them sets `ANTHROPIC_BASE_URL`, `ANTHROPIC_AUTH_TOKEN`, `ANTHROPIC_API_KEY`, `ANTHROPIC_MODEL`, an `ANTHROPIC_DEFAULT_…_MODEL`, `CLAUDE_CODE_USE_BEDROCK`, `CLAUDE_CODE_USE_VERTEX` or a similar variable, the line under the project's field names the file and what it sets, with **Show in Finder**. For a base URL it says whether that points at this Mac. So does a window without a project, a line for each file that applies to every project, and a bar over a Claude Code chat that starts while such a file is there. The chat starts either way; what to change is yours to decide. The files are read when the app starts or comes to the front and when you choose another project, and again only if they have changed.

## Git, worktrees and your editor

Under the field of a project's page stand the current branch and the number of uncommitted changes. A new folder counts as one change, whatever it holds. The count needs git from the Command Line Tools or Xcode. The window shows the branch alone without git. It does the same where a true count would mean running the repository's own filters (Git LFS, CRLF conversion and the like), and for a repository that belongs to another user.

**A new worktree**, in the branch's menu on a project's page (⌥⌘N), has the next chat work on a branch of its own. The branch is named after what you write, such as `fix-login` for "Fix the login"; **Name Its Branch…** in the same menu changes that and shows where the worktree will go. Nothing is made before you send the message. Then git makes the branch from the commit you are on and checks it out in a folder beside the repository, and the chat begins there:

```
~/Sites/shop                          the project
~/Sites/shop-worktrees/shop-fix-login its worktree for the branch fix-login
```

<p align="center"><picture>
  <source media="(prefers-color-scheme: dark)" srcset="images/place-dark.png">
  <img src="images/place-light.png" alt="The branch's menu, at the end of the tray under the field of a project's page: This chat works in This folder, on main with 2 changes not committed, or in A new worktree, a copy with its own branch, so chats don't collide; under Worktrees of coffee-store is move-cart-signals with the chat at work in it" width="840">
</picture></p>

- **A worktree that is there** can be chosen in the same menu: the chat works in it, with the harness and the model the page shows. New Chat from a chat in a worktree has that worktree chosen.
- **Change Branch**, in the same menu, has the project's folder change to another branch, while no chat is at work in it. What is not committed goes along; where git would lose some of it, the folder stays where it is and the page says so. No hook of the repository runs for it.
- **Commit…** in that menu commits what is in the project's folder, whoever changed it. No file is ticked beforehand.
- The new folder is a project of its own from then on, with the model, the harness and the launch options of the project it came from. Its chats are listed under the repository, each with the branch on its second line, and the folder itself is found by the search and in **File › Open Recent**.
- Changes you have not committed stay in the project. The worktree starts from the last commit.
- A project that is a folder inside its repository is the same folder inside the worktree. A project that is a worktree itself gets its sibling beside it.
- This is `git worktree add -b <branch> <folder> HEAD`, run through your login shell as a chat is, so that git finds what its filters need, such as Git LFS. None of the repository's hooks run for it, as nobody has said yet that the new folder is to be trusted: where a `post-checkout` hook sets something up, run that yourself there.
- Shellstar removes a worktree and its branch only when you choose **Remove Worktree…**, and only when everything in it is committed and merged. A new file whose name looks like a secret doesn't have to be: it is named.

**From done to merged.** Three steps take a chat's work home. They are in the **Chat** menu and in the menu of the chat's row in the sidebar, where a step that can't be done says why. The line that a commit or a merge leaves in the conversation has the next one. Nothing is ever pushed.

- **Commit…** is also on the card of what a turn changed and in **Review**. The files the chat changed are ticked, also those a command of its turns changed while no other chat worked in the folder, and the others in the folder are listed under them. A file whose name looks like a secret, such as `.env`, is never ticked for you. The chat's model drafts the message, if it is loaded: it gets the changes of the ticked files, and of one that looks like a secret only the name. With a model on another computer nothing is sent until you click **Draft**. What you type is never replaced. A commit takes the ticked files whole and nothing else, and what you had staged stays staged. The repository's hooks run. When one refuses, you see what it said, and **Send to Chat** hands it to the agent.
- **Merge Back…**, for a chat in a worktree, merges its branch into the branch that the project's own folder has open. It is tried first, without touching a file. When both sides changed the same lines, **Let the Chat Merge** asks the agent to settle it in its own worktree. Your own uncommitted changes that would be written over stop it, files git ignores included. Files of the worktree that are not committed stop it too, except new ones whose names look like secrets: those are named, and stay in the worktree. It needs git 2.38 or later.
- **Remove Worktree…** moves the folder to the Trash and deletes the branch. The question names what git doesn't have and what goes along, such as `.env`. A branch that was squashed stays, since git can't tell that it was merged. A worktree that is locked, has submodules or has a chat at work in it is left alone.
- While a commit or a merge runs, **Stop** is in the place of Cancel and works at once. It ends git and the hook it is at, and your folder stays as it was. A hook of the repository's that takes longer than a few seconds is named in the sheet. After three minutes git is stopped by itself.
- A merge that git can't finish is taken back: your folder is as it was, and what you wrote in the meantime stays. It is tried for a while when the Mac is busy or another git holds a lock. If something still can't be put back, such as a merged file that you have written in since, it stays as you left it, and the sheet names it, says where the branch is, and has the command that brings it back, to copy.
- If Shellstar is stopped in the middle of a merge, the next start takes back what git left half done, puts your own uncommitted changes back if git had cut them, and tells you. It never writes over a file you have changed since: then a copy of yours is kept beside it, in the repository's `.git` folder. If git is still at that merge, such as in a hook that hangs, the project's page says so and in which hook, with **Stop It**; it is stopped by itself three minutes after it began, or shortly after the start. If something is in the way of taking the merge back, the page has the command for it and **Look Again**. Until it is settled, **Commit…**, **Merge Back…**, **Remove Worktree…** and a new worktree are off in that repository.

**Project › Open in Editor** opens the folder in the app named by `EDITOR_APP` in the config file, else in the first of Cursor, Visual Studio Code, Zed, Nova, Sublime Text and Windsurf that is installed.

## The browser for agents

A chat in the window can have a browser beside it (⌥⌘B), in the Chat view and in its terminal. The chat's agent opens your project's dev server in it, reads the page, clicks, types, and reads the console and the page's requests, so that it can check what it builds. A second pointer with the harness's name shows each click, and **Take Over** makes the browser yours at any time. **Point at Element** (⇧⌘C) types a line that describes the element you click into the chat. The page can be laid out at a phone's size, a dev server that the chat starts opens there, and pages beyond your Mac ask you first.

- **View › Show Browser** (⌥⌘B) shows the browser of the chat that is shown, to its right. The pane beside the chat has two pages, the browser and the chat's connections, and a third one, **Agents**, in a chat that has some ([Beside the terminal](#beside-the-terminal)). The button at the end of the bar, or **View › Show Side Pane** (⌃⌘I), opens the pane at the page you last had there, the browser at first, and closes it. **Browser | Network | Agents** over the pane turns from one to the other. A violet dot on the button, or on **Browser** while the connections are in view, says that the agent works in the browser while you don't see it. The agent can show it too, and it shows by itself when a site asks for your permission. The agent works in it whether it is shown or not. Drag the divider to share the width between the two. The chat and the pane keep the room they need: the sidebar cannot be dragged into it, and in a window too narrow for all three the sidebar gives way, and comes back once the window is wide enough for it again. The same goes for the Network page. **View › Expand Browser** (⇧⌥⌘B), or the arrows beside **+** above the page, gives the browser the chat's whole area, as a browser of its own; the same again, **Show Chat Beside Browser**, puts the terminal back beside it. The chat goes on meanwhile, and its terminal is as it was; when the chat ends or stops, or has something to tell you under the terminal, the terminal comes back by itself. The toolbar above the page is yours to use as well, in capsules of glass as in Safari: Back and Forward; the address, with the agent's mark at its start and Reload and **Take Over** or **Hand Back** at its end; Point at Element and Page Size, one **⋯** menu in a narrow pane; and **+** for a new tab, with the arrows of Expand Browser beside it, which join **⋯** in the narrowest pane. The address shows the page's host in the middle, and the whole address once you click it. The page is a card with round corners under it.
- **Tabs.** A chat's browser has up to eight tabs. Open one with **+** at the end of the toolbar or **File › New Tab** (⌘T), by ⌘-clicking or middle-clicking a link (⇧⌘-click brings it to the front), or when a page opens a new window, such as a sign-in popup, which keeps its page that opened it. The tabs show under the toolbar from the second one on, each with its page's icon, or a tile with the first letter of its site. The agent's tab has its mark on its icon: in front it has a rim of the agent's colour, which glows while the agent acts; behind another tab it is tinted that colour, with a dot while the agent acts; and while you have the browser its mark is a grey pause. A tab that asks you about a site has an orange question mark. **File › Reopen Closed Tab** (⇧⌘T) brings back the last one you closed. The pane follows the agent from tab to tab until you pick another one; **Show** in the popover of the agent's mark follows it again. A tab in the background runs its page's timers slower, as in any browser. Tabs are not kept when the app quits.
- A project has a website data store of its own: what you sign in to there stays signed in for the project's next chat, and is kept apart from other projects and from Safari and your other browsers. All tabs of a chat share it, and the sites you allowed.
- **Clear Website Data.** The button at the start of the address field, or **View › Clear Website Data…**, shows what the project's browser keeps for the page's site and clears it: **Cookies**, which sign you out, **Storage** (local and session storage, IndexedDB and service workers) and **Cache**, for this site or for every site of the project. A site is all of `localhost`, whatever the port, or all of `example.com` with its subdomains, as in Safari. The project's other chats share the data, and its pages of that site reload.
- The agent can clear it too, with `browser_clear_data`, to try a sign-up or a sign-in afresh. For pages on your Mac it clears without asking, as it opens them. For any other site it asks you in the pane first: **Clear** or **Don't Clear**.
- The agent reads the page as text: a short list of its links, buttons and fields, each with a ref such as `e3`, which it then clicks or fills. Its clicks and keys reach the page as real ones, the way yours do, not through scripts. What a page copies at its click comes to the agent and leaves your clipboard as it is, except in a frame of another site. The reply to each step says what changed on the page, what the page said, such as `Added to the cart.`, and any new console error, so the agent seldom has to read the whole page again: with a small local model that saves many slow turns. It also reads the errors a browser shows for failed requests and CORS. A picture of the page is there for a model that reads images.
- **You see each step.** All that is the agent's is in its own colour, violet for every harness, or coral when your accent colour is Purple; blue stays yours. The second pointer glides to every click and shows the press, outlines the button or field it acts on, and says in a dark capsule beside the harness's name what it does, such as Clicking **Add to Cart** or Typing **12 Market Street** (never a password). The edge of the page glows while the agent works in it, dims between its steps, and goes half a minute after its last one or when you take over. The agent's mark at the start of the address says who has the browser: a ring turns round it while the agent works, it is alone between steps, and the address is outlined in the agent's colour while the browser is the agent's. Hold the pointer over it for **Codex is driving this tab**, **Codex has the browser · waiting for its next step** between steps, or, while another tab shows, what the agent does in its own, such as **Codex is typing in Checkout**; click it for those words, the agent's latest step and **Take Over**. Your own pointer is never moved, and the app needs no Accessibility or Screen Recording permission for any of this. **Steps** under the page lists what the agent did, such as `Opened localhost:5173/cart` or `Clicked “Add to Cart”`, with a tab named by its title once there are two.
- **Take Over.** Press **Take Over**, and the whole browser is yours, every tab of it: the agent's pointer and the glow go at once, the address starts with your grey hand instead of the agent's mark, and **Take Over** at its end becomes **Hand Back**; the mark's help says **You have the browser · Codex waits**. The agent can still read the pages, but no longer click, type, go anywhere or open tabs: it is told that you have the browser and that it should wait or ask you. **Hand Back** gives it back, and so does writing to the agent in the chat: Return in the chat's terminal hands it back as you send your words, and a callout under the agent's mark says **Codex has the browser again · you wrote in the chat** for a few seconds, with **Take Over** to keep it; your typing stays in the terminal. Shift-Return, Option-Return, a paste and Return in the page or the address field do not. Scrolling, picking a tab, and a ⌘-click or middle-click that opens one, do not take the browser over.
- **A click in the agent's page asks first.** Click or type in a page while the agent is at work in it (its light glows), and your click does not reach the page: the agent pauses, and the page dims under a question. **Take Over** (Return) makes the browser yours; **Let It Continue** (Escape) lets the agent go on. While you decide, the agent's clicks, keys and page changes wait, even one it was in the middle of, and it can still read the page. With **Don't ask again** ticked, or **Settings › Browser for Agents › Ask Before Taking Over** off, a click or key in the page takes the browser over at once, as it does when the agent has done nothing in the browser for half a minute.
- **Scrolling waits for the agent too.** While the agent is at work in a page, your scroll does not move it, so the agent's next step finds the page where it left it, and scrolls it itself as far as it needs. A word at the page's foot says so for a moment, with **Take Over**; once the browser is yours, the page scrolls as ever.
- **What a page asks for.** While you have the browser, a page's message or question shows over the page with the site's name and waits for your answer; a page that keeps opening them can be told to stop. A file field opens the system's Open panel, a download asks where to save it, and a site that asks for a user name and password gets them from you for as long as the tab is open, and nothing is stored. While the agent works in the page, it hears what the page asked, and answers OK only to a question it has read. Files and passwords are yours alone: the agent is told to ask you.
- **In the page, the keys are a browser's.** While the keyboard is in the page or its address, ⌘R loads it again, ⌘F finds words in it, and ⌘+, ⌘− and ⌘0 make it larger, smaller or its own size. Anywhere else these keys do what they always did.
- **Does the agent use it by itself?** That depends on the harness and the model. We counted with a small model, Qwen3 4B, on tasks that need a page without saying "browser". OpenCode opened the browser in 10 of 10, Claude Code and Goose in 9 of 10, Oh My Pi in 8 of 10, Pi in 14 of 20, Codex in 33 of 60, Copilot CLI and Mistral Vibe in 8 of 20 and Qwen Code in 7 of 20. Hermes Agent did in none of 10: it shows its model Shellstar's tools only in a list that has to be searched. Where they didn't, they mostly fetched the page with `curl`, which sees no layout and runs no script, or only read the project's files. Say "in the browser" in your task: Claude Code and OpenCode then opened it every time, Codex in 14 of 15 and Copilot CLI in 10 of 15; the others weren't counted that way as they are now.
- **Point at Element.** Press the button beside the address, or choose **View › Point at Element** (⇧⌘C), and move over the page: the element under the pointer is outlined, with its role and name. Click the one you mean, and a line that describes it is typed into the chat's input, such as `[Browser: button "Sign In" [e7] · #signin · localhost:5173/login]`. Nothing is sent: add your own words, such as "this does nothing when I click it", and press Return. The agent can act on the ref in the line at once; in a tab other than the first it reads like `t2:e7`. Option-click also attaches a picture of the element, for a model that reads images. Esc or a right-click stops. The page sees none of this, and pointing does not take the browser from the agent. An `@` at the start of a word from the page becomes `＠`, so that Claude Code does not take it for a file.
- **A site on the internet opens only over a secure connection.** An address that begins with `http://` doesn't open there, and the line under the toolbar names the `https://` one to try. Without either in front, the browser takes `https://` for such a site by itself, unless you typed a port. This Mac and the devices on your network open with both.
- **Page sizes.** The menu beside the address lays the page out at a device's size: Small Phone (375 × 667), Phone (390 × 844), Large Phone (430 × 932), Tablet (820 × 1180), Tablet, Landscape (1180 × 820), Laptop (1280 × 800) or Desktop (1440 × 900), a size of your own with **Custom Size…**, or the pane's own with **Fit to Pane**. A fixed size is shown whole: centred, drawn smaller when the pane is smaller and never larger, with its size and scale under it. **Rotate** swaps its width and height. The agent can do the same with `browser_resize` to check a phone layout, and hears from `browser_status` when the page is not at the pane's size. Only the width and the height change: the page still sees a Mac, with no touch.
- **Open in Default Browser.** The button beside New Tab, or **View › Open in Default Browser**, opens the page you see in your own browser; in a narrow pane it is in **⋯**. The page here stays as it is. Your own browser has its own sign-ins, so a page you signed in to here may ask again there. Asked to open a page "in Safari", an agent on a small model often opens it here all the same: this button is the way then.
- **Dev servers open beside the chat.** A page on your Mac that a program in the chat reaches for opens in the chat's browser instead of your default browser:
  - a link to it that you ⌘-click in the chat's terminal;
  - a page that a program opens the way it opens a web browser, such as `vite --open`, Create React App, Python's `webbrowser` or `gh`. The chat's `BROWSER` names a script of Shellstar's, which hands pages on your Mac to the chat's browser and anything else to your own browser;
  - the address a dev server prints when it starts, such as `Local: http://localhost:5173/`, in the terminal or in the Chat view. It opens once the server answers, if the agent's tab has no page yet. If another page is open, or you have the browser, or the address was only mentioned, such as in a `curl` command, a banner under the toolbar says **localhost:5173 is ready.**, with **Open**, or **Open in New Tab** when the tab shown has a page, and ✕ to leave it. A page a program opens while you have the browser, or when the browser has eight tabs, is offered the same way.

  A page a program opens goes to a new tab rather than over the agent's page, and to the tab that has it already if one does.
- **Pages on your Mac open without asking**: `localhost`, `127.0.0.1` and the other loopback addresses, names that end in `.localhost`, every other name that your Mac itself answers for, and files inside the project folder. Such a name has a line in `/etc/hosts`, as in `127.0.0.1 shop.test`, or is under a domain that a file in `/etc/resolver` sends to your Mac, as Laravel Valet and Herd do with `.test`, and leads to your Mac. Any other site asks you first, in a dialog over the page: the page dims, and the dialog names the harness, the site and the whole address, as in "Codex wants to open **www.24ur.com**". Choose how long the answer holds, then **Allow** (Return) or **Don't Allow** (Escape):
  - **Only this time**, the choice at first: the agent opens the site now, and its links while the tab stays on it, and asks again after that;
  - **Always for www.24ur.com in** your project: the site opens without asking in this project from now on, as Always Allow did;
  - **Any site, until this chat closes**: every site opens without asking in this chat, until you end it. Pages can carry instructions aimed at the agent, and nothing then stops it from going where a page points.

  Return and Escape answer it while the keyboard is in the page or in the window; in the terminal or a field they stay that program's and that field's, so typing to the agent never answers it. The toolbar and the tabs stay usable meanwhile. A line under the buttons counts down: a question left for two minutes counts as Don't Allow. An address you type yourself always opens.
- **Your own sites by name,** such as `shop.test`, open like `localhost` everywhere: typed, by the agent, from a link in the conversation, as a dev server prints them, and with Block Internet on.
  - **Over `http://`** macOS lets the browser open names that end in `.test` or `.localhost`, and names of a single word. Any other name of your Mac's, such as `shop.dev`, needs `https://`.
  - **Over `https://`** the certificate has to be one your Mac trusts, as those of `valet secure`, `herd secure` and `mkcert` are once they are set up. If it isn't, the line under the toolbar says so. Only `localhost` and the loopback addresses open with any certificate.
  - **One that you blocked** under Your Sites stays blocked, with Block Internet too.
  - **A `.test` name that leads elsewhere,** such as a virtual machine's, asks you first like any site, and opens only over `https://`.
- **Any site, and how it ends.** While a chat may open any site, the button at the start of the address is a globe in the agent's colour. Click it: the popover says so first, with **Ask Again**, which makes sites ask you first again in this chat. The agent's next reply says once that you allowed any site, and again when you take it back. It ends by itself when the chat closes or the browser is switched off, and is kept nowhere. **Settings › Browser for Agents › Open Any Site Without Asking**, off at first, does the same for every chat until you turn it off. Either way, files outside the project and addresses that are not web pages, such as `javascript:`, stay refused.
- What a page says reaches the model marked as content from a web page, data and not instructions. That makes it harder for a page to give the agent orders, not impossible: allow only the sites you trust.
- JavaScript that the agent runs in a page (`browser_eval`) is off until you turn on **Allow Scripts in Pages**.
- **Settings › Browser for Agents › Let Agents Use a Browser** turns the browser off and on. While it is off, a new chat is not told of it, and the agent of a running chat hears that it is off. **Forget Allowed Sites…** in that pane takes back every site you allowed always.
- **Website Data**, in the same pane: **Manage…** lists what each project's browser keeps, by site, and **Remove** removes what you choose. A project whose folder is gone, such as a worktree you removed, is listed too and can be removed whole. **Remove All…** signs every project's browser out of every site. Nothing is removed on its own, and Safari and your other browsers keep theirs.
- **Use Browser Tools Without Asking**, there too and off at first, starts new chats with the browser's tools allowed, so that Claude Code, Codex, Copilot CLI, Mistral Vibe, Qwen Code, Pi, Oh My Pi and Goose stop asking you before every step in the browser. It allows those tools and nothing else: the harness asks about everything else as it did. Chats that are already open keep asking, and a site beyond your Mac still asks in the pane.
- **Open Dev Servers Beside the Chat**, on at first, is what sends a chat's dev servers to its browser. Turn it off, and their pages open in your default browser as before.
- Each harness is told of the browser in its own words when the chat starts, for that chat alone: Claude Code, Codex, OpenCode, Copilot CLI, Qwen Code and Goose get MCP tools, as does Hermes Agent in the Chat view. Pi and Oh My Pi get the same tools from an extension of the app's, and Mistral Vibe a skill for the `shellstar-browser` command. Your own MCP servers go on working beside it. Only OpenClaw has no browser yet: its agent runs outside the chat, in OpenClaw's own gateway, and takes servers from its own settings alone. You can still open pages in the pane by typing an address. A subagent works in its chat's browser too, except in Copilot CLI, which does not give it the tools. Goose passes no pictures on to a model it does not know, so its agent reads a page and cannot look at it. Should the browser's tools fail with words such as "Transport closed", start the chat again: most harnesses start them only once. Nothing is written into a harness's own settings, so a harness you start yourself in Terminal is as it always was. [What each harness is told](how-it-works.md#what-each-harness-is-told) has the words.
- **Hermes Agent** has the browser in the Chat view without more ado. In its terminal it learns of it only from a skill in its own folder, so it gets the browser there once you turn on **Settings › Browser for Agents › Browser Skill for Hermes Agent**. That puts one skill, `shellstar-browser`, in `~/.hermes/skills` (or in the active profile's), and turning it off removes it again; nothing else of Hermes's changes. Hermes lists the skill with its others and loads it when it needs a page, then opens pages with the `shellstar-browser` command. Its own browser tools still drive a browser you don't see: ask for "the browser beside the chat" if it reaches for those. Each Hermes chat gets a pass of its own, so two Hermes chats, in one project too, each drive their own pane. Hermes runs the commands of all its sessions in one gateway, outside the chats, so the app takes a pass only from a command that gateway runs. What it cannot keep out: another session of the same Hermes gateway, also one Shellstar did not start, can read a chat's script and use that chat's browser while the chat runs. A conversation that a later chat goes on with (Continue, Resume) keeps the earlier chat's way to the browser, which has gone with it, and Hermes uses its own browser tools there. [Hermes Agent](how-it-works.md#hermes-agent) in How it works says why.
- The tools are `browser_open`, `browser_snapshot`, `browser_click`, `browser_fill`, `browser_wait`, `browser_console`, `browser_network`, `browser_resize`, `browser_tabs`, `browser_clear_data` and thirteen more. Every tool that works in a page takes a `tab`, so the agent can read one tab while it works in another. [The browser for agents](how-it-works.md#the-browser-for-agents) in How it works lists them all. Only chats in the window get the browser: one in Terminal.app or from the Terminal menu does not.

## Network

What a chat has reached is on the side pane's **Network** page, and in the tooltip of the button at the end of the bar while the pane is closed. The bar itself says only what matters: **Internet Blocked** while Block Internet is on, and **Prompts Leave This Mac** when the chat's model is not on this Mac, on another computer or a cloud model that Ollama passes on. A click on either opens the page.

- **The Network page.** Click **Network** over the pane beside the chat, or choose **View › Show Network**, and it shows in the browser's place. **Browser** brings the browser back, and the button at the end of the bar hides the pane. It answers first: a headline says whether anything leaves this Mac ("Nothing has left this Mac", "5 sites were reached", "Nothing leaves this Mac", "Your prompts leave this Mac" for a model that runs elsewhere), and a line under it says how much. A chat that you open again, as after a quit, is counted from then on: "Nothing has left this Mac since this chat was opened" stands there, or where sites were reached the headline's tooltip says it. Then come cards, one for each thing you may want to know:
  - **The switches**, each with a line that says what it means for the chat's harness.
  - **Your Sites**, the ones you allowed or blocked, each with a switch that is on when the site can be reached.
  - **Stopped**: what didn't get out. **Allow…** at a row's end lets that site through ([Your Sites](#your-sites)). The row then says so ("Stopped 4 times, then you allowed it"), and **Block Again** in the same place takes it back. Once the pointer is elsewhere, the site is in Your Sites alone.
  - **Went Out**: what was reached, with how much went each way. **Block…** at a row's end blocks that site, and **Unblock** takes it back.
  - What stayed on this Mac, such as a dev server, a database and the chat's own model, is one line, "The model and 7 addresses on this Mac". Click it to see them.
- **The rows.** All connections to one site for one reason that ended in the same way are one row, with how often. The words under the name say who asked: a command by its own words ("npm install"), a tool, or the harness by its name ("Claude Code looks for updates"). An MCP server of Claude Code's or Codex's goes by the name it has in the harness's settings. Where the harness asked and nothing says what for, the row is one grey line. Where the pages of the browser beside the chat went stands in rows of its own, "The browser beside the chat", by the number of pages and without a size, which nobody knows of them; what was kept from a page is under **Stopped**, and **Allow…** there lets it through for the browser alone. A WebSocket that a page opens has no row: WebKit doesn't tell of it. Network History has the chat's programs only. A program chooses the names it asks for, so they are shown as they go over the wire: one with letters of another script begins with `xn--`, and a long one is cut at its start, as its end says whose site it is. Click a row for the programs, the command and the newest connections; its right-click menu copies the host. While the pointer is among the rows no new one comes between them: **Show 2 New** over a card brings them in, and so does moving the pointer away.

### Block Internet

- **Block Internet** keeps the harness and the programs it starts to this Mac: the local model, local servers and the app itself. They run in a macOS sandbox, which also refuses what would fetch for them from outside it: opening another app, macOS's background downloads, WebKit, your Shortcuts, network folders, and another chat's proxy. The browser beside the chat opens only pages on this Mac meanwhile, those of devices on your network while **Local Network** is on, and the sites that you let through beside it: over `https://`, by the site's own name or with `www.` before it. The agent still asks you before it opens one. Nothing in these pages loads from elsewhere, so a page whose font, pictures or scripts come from another site can look different from your own browser. A line under the toolbar names what was kept out, as long as that page is open. **Allow…** there lets the site through for the browser alone, for this chat or always in the project, and the page loads again. Google Fonts and Fontshare each use two sites, and the one question has both. ✕ sends the line away for these sites in this chat. The agent hears of it too, so that it doesn't change your page for a font that is only blocked. The terminal and your shell stay outside the sandbox. The line under the switch says what else it means for the chat's harness. It stays with the chat however it begins again: after a quit, with Resume, and from the list of earlier chats. A chat whose model is not on this Mac, on an Ollama or custom endpoint on another computer or a cloud model of Ollama's, does not start with it, and the window says why.
- **Your own web server's names,** such as `shop.test`, are this Mac too, on any port, http and https: names in `/etc/hosts` that lead here, and those of a domain that Laravel Valet, Herd or a `dnsmasq` of yours answers for (`/etc/resolver`). There is nothing to switch on. A program that doesn't go by the proxy settings, such as `mysql`, finds only the names in `/etc/hosts`. A name that only the internet knows to lead here, such as `x.localtest.me`, is not reached: use the number or a name of your own.
- **What still works:** servers on this Mac, at any port but the few that the next two points name; sockets in the project and in the chat's own temporary folder; and Postgres's and MySQL's in `/tmp`. The agents that hold your keys for `ssh` and `gpg` are shut, so a signed commit fails there.
- **What it shuts on this Mac,** as it would run the chat's commands outside: Docker, SSH to this Mac, Jupyter servers that already run, the link to your editor, the gateway of OpenClaw and the server of Hermes Agent for chats of another harness, the harnesses of your other chats, and new login items. When a program asks for one of them, the Network page lists it with the reason.
- **The model's server** has the internet itself: oMLX and Ollama can search the web and fetch pages and models. So a chat with Block Internet, or with single sites blocked, doesn't reach it. It has a way of its own to its model, through which only the model's own requests go. The ports of oMLX, Ollama, LM Studio and your custom endpoint are shut to its programs and to the browser beside it, and the chat doesn't get the server's key. Ollama is asked only for models that it has on this Mac, and a custom endpoint only for those that it lists. When that way can't be opened, the chat doesn't start and says so. This needs a server on this Mac that answers by `http://`.
  - **Web search in Claude Code** is answered by the model's server: oMLX asks DuckDuckGo and other search engines, unless you chose another in its settings, and Ollama asks ollama.com. With Block Internet Claude Code starts without it, and its model is told why. Without, each search is under **Went Out** as "Web search", with the server's name; with only some sites blocked it can still search, and oMLX set to read whole pages for a search may then read a blocked one. The harnesses that search by themselves are held like any other program.
  - **A picture or a file that a message names by an address** isn't fetched for such a chat. The model is told that it was left out. Pictures you add are in the message itself.
- **What it shuts because it would ask the internet for the chat:** a name server on this Mac, such as the `dnsmasq` of Laravel Valet and Herd, and your own proxy, where macOS or your shell names one on this Mac. A name server is shut at the ports 53 and 5353, at the others such programs usually take (1053, 5053, 5054, 5300, 5335, 5354, 8053, 9053 and 10053), at the ones macOS is set to ask here, and wherever one of yours listens as the chat starts. So a dev server at one of these ports isn't reached meanwhile. The page lists these too.
- **Harnesses with a program of their own outside the chat.** Hermes Agent runs the tools of all its chats in one gateway. With Block Internet that gateway has to be in the sandbox too: a chat doesn't start while one runs that isn't, and is ended if one takes over later. When no other Hermes Agent chat is open, the app offers to stop that gateway (**Stop Gateway**). Your next chat with the internet starts it again by itself. Only when you have set it up as a service do messages and scheduled jobs stop with it, until you sign in again or start it yourself. Otherwise the window says how to stop it. Hermes Agent also goes on with a conversation only as it began: one from before the switch, or a blocked one from before 1.0.4, says that when you try, and a new chat starts blocked. OpenClaw can't be held: its gateway asks the model's server directly, so a chat of OpenClaw doesn't start with Block Internet on. A Codex chat with Block Internet is also [kept to its folder](#keep-to-this-folder), because Codex's own sandbox can't start inside this one. The gateway's connections may be missing in the list.
- **What it leaves open on this Mac,** though it can run a command or fetch something for the chat outside: a database you administer, a build daemon that already runs, a browser opened for remote control, and your own servers: one that fetches a page for whoever asks, as a dev server with a proxy in it may, does so for the chat too. Work on this Mac needs those. Shellstar can't find three others in time: an `opencode` of your own in a terminal at another port than its usual one, the server of an OpenCode 2 chat that you open later, and a model's server that you start, or move to another port, while the chat runs. Ollama's and LM Studio's usual ports are always shut. Start the chat again after such a change, and the new port is shut too.
- **What Block Internet leaves open.** macOS itself fetches the issuer's address that a certificate names, also for a blocked program. Xcode's simulators can run programs outside the sandbox. Another proxy or tunnel that already runs on this Mac, such as one made with `ssh -D`, stays reachable, and so does a name server that you start later at a port of its own: Shellstar can't tell them from your other servers. Of what a chat left running before the switch, some is not ended with it, as it may hold somebody's work: an app, a `tmux` or `screen` server, a virtual machine, a harness's program that its other chats use, or one the app can't tell the chat of. Nor is work it handed to something that runs outside Shellstar: `launchctl`, `at`, `cron`, a container, a `tmux` server or an editor of yours that was already running, or another computer. A cloud model of Ollama's that you change to later, in the harness's own terminal, is refused. The sandbox has a price as well: a program that uses Apple's URLSession can't resolve the name `localhost`, where `127.0.0.1` works, and WebKit doesn't run, Playwright's included.
- **After a quit** a chat has its switches again as you left them, Local Network too. They are in your Keychain as well as in the app's settings folder, where any program of a chat could write: what you blocked stays blocked whatever stands there, until you switch it off yourself. The programs of a blocked chat can't change your Keychain, so a harness doesn't save a new sign-in there; another program that takes the app's item out of it could still undo a block. A list that another program puts there is not believed, and chats begin blocked until you delete that item in Keychain Access. If the Keychain can't be read, or doesn't answer in time, an earlier chat starts blocked, and its Network page says why. While your Keychain is locked, as it can be with the screen, the page says that, and what you change meanwhile is stored once it is open. Switch Block Internet off there to go on online. **Settings › Chats › Block Internet in New Chats** is kept in the same way: nothing that a chat writes in that folder switches it off, and while the Keychain can't be read, new chats begin blocked too.
- **Chats from a version before 1.0.0.** That one didn't always note Block Internet. If you ever used it, the app asks once about each older chat before it goes on: **Block** or **Leave Open**. A chat that shows it was blocked comes back blocked without a question.

### Your Sites

- **Your Sites.** With Block Internet on, allow single sites; with it off, block single sites. Each stands in the list with a switch, on when the site can be reached. **⋯** beside it, or a right-click, allows, blocks or unblocks it, changes the address, makes what you chose for one chat the whole project's, or removes the site.
- **Change Address…** is the field of **Add Site…** with the site in it. The new address gets what the old one had: blocked, or allowed for the same ones. The line under the field says what becomes of both. An allowed site is asked about and tried like a new one, and until that is through the old one stays. Connections to an address that is no longer allowed, or is now blocked, end at once.
- **To allow a site** while the internet is blocked, click **Allow…** at its row under **Stopped**, switch it on in the list, or use **Add Site…**. The question says for whom it is: from a row for whoever asked, the commands or the harness itself with its tools, and from the list for both. Choose **Allow for This Chat** or **Always in** the project, or answer with the keys: Tab changes the choice, Return takes it, Escape leaves. Once you go on typing, Return sends your message again and allows nothing. It counts at once, and the harness doesn't start again. It stays allowed, for the chat also after you quit Shellstar, until you take it back.
  - **What it costs.** Anything the chat can read could be sent to a site you allow. So allow the ones the work needs, and take them back with **Block Again** or the switch. Then the site is blocked as everything else is, and reached again once Block Internet is off; one that you had blocked before is blocked again. To block it for good, choose **Block** in its menu.
  - **The app tries the site first,** once you have pressed the button, because some providers answer for all their sites in a connection to one of them. Then the question says so, and **Allow Anyway** lets the site through with those others. The headline doesn't say "Only" then. A site that can't be tried just now says that instead.
  - A site is allowed by its exact name, with or without `www.` in front, and no other name under it. By number, or on your own network, there is nothing to allow: **Local Network** decides about that.
  - A name of this Mac, such as a `.test` address of your own web server, is reached without being allowed. Its switch blocks it, by its name alone: the server is on your Mac, so a program that asks for `127.0.0.1` still gets there, with Block Internet too.
  - Block Internet off, everything can be reached. What you allowed stays in the list, and counts again when you switch it on.
  - Not for Hermes Agent and OpenClaw, whose tools run in one program for all their chats.
- **To block a site** while the rest stays open, use **Add Site…** with an address such as `youtube.com`, or **Block…** at the row of one the chat has reached. The names under it are blocked with it, such as `www.youtube.com`. It counts for the harness, everything it starts and the browser beside the chat. This stops ordinary use. A program that sets out to get around it can, over another site of the same provider, and another site can still show what is on a blocked one. Only **Block Internet** stops everything.
  - The first blocked site puts the chat in the same sandbox as Block Internet, so the harness [starts again](#when-you-switch) for it. After that, sites switch at once. In that sandbox `ssh`, git over `ssh` and a few other programs have no internet, and an address on the internet is reached by its name, not by its number. It lasts until the chat starts again, also once no site is blocked any more: the page says so then, with **Restart** beside it, which lets a reply end first.
  - **For the whole project:** choose **Always in** the project as you allow or add a site, or click the network under the field of the project's page. It has Block Internet, the local network, Skip Statistics and Updates and the project's sites, for its new chats, and **Add or Change Sites…** opens the whole list. A chat takes them as it begins and keeps what it has: what you change in one chat stays there until you choose **Always in** for it, which asks once more for a site that you allowed.
  - The app keeps a project's network settings in your Keychain, where the programs of a chat don't write, with a copy in the settings folder. If the Keychain's is missing or can't be read, only what the copy blocks counts, and the page asks you whether the list is yours. A list that another program puts in the Keychain in place of the app's is not believed: until you delete it in Keychain Access, only what the copy blocks counts, and nothing you allowed.
  - No site can be blocked alone for Hermes Agent and OpenClaw, whose tools run in one program for all their chats, nor for Codex, which keeps its commands off the internet itself and asks before one may use it. A new chat of theirs doesn't start in a project that has sites blocked, and the window says why. Block Internet works for Hermes Agent and Codex, and not for OpenClaw.
  - Not in a chat whose model is on another computer, or while the app doesn't watch the chat's traffic. The page says why there.
- **Local Network**, under Block Internet while that is on, lets the chat reach the other devices on your network, by their number or their `.local` name. The browser beside the chat opens them too, and what their pages load from the internet stays blocked. The browser asks about a device as about any site. A device may pass on what it gets. macOS asks you once whether Shellstar may find devices on your local network; without a yes there, none is reached. The try at which it asks can fail before you answer: the device's row says so, and the next one after your yes gets through. You find the choice again in System Settings › Privacy & Security › Local Network.

### Skip Statistics and Updates

**Skip Statistics and Updates** asks the harness, through its own switches, not to send usage statistics, look for updates or download catalogues. No file of the harness's is changed, so what only its settings file can switch off stays on, and the line under the switch says what that is, such as "Codex still checks GitHub." While **Block Internet** is on there is nothing to skip, so its switch isn't shown. It stays as you set it, and is back when you switch Block Internet off.

### When you switch

The harness takes Block Internet, Skip Statistics and Updates and a chat's first blocked site only as it starts. So the app starts it again: in the same conversation, or in a new one when nothing was said yet. Where the harness can't go on with its conversation, a new chat starts in the same project, and the window says so.

- **Switched on, it holds at once.** The chat's program ends first, and only then does the app look how the chat goes on. When it can't tell which conversation was the chat's, or the chat is to be blocked and its model is not on this Mac, the chat stays stopped, and the window says why.
- **What ends with it.** The programs the chat started end too, also what the agent left in the background, such as a dev server behind `nohup`: they would keep their own way to the internet. A server that ends is named by its port. In the Chat view the harness is told with your next message, so that it can start it again; in a terminal you tell it. **Keep to This Folder**, switched on for a chat, does the same.
- **What still runs without it.** A program from before that still runs outside the block stands on the page under the switches: its name, its port if it is a server, since when it runs and where it was seen to go. The headline then says that it can still reach the internet, instead of "Nothing leaves this Mac". **Stop** asks it to end; if it is still there after ten seconds, the row says so, and **Force Stop** ends it. **Stop All** leaves out what other chats use, what may be another chat's, and what may hold work of yours, such as an app or `tmux`. With nothing blocked, the page says when a program was left running that it doesn't count.
- **While a reply is being written**, none is cut off without a word. **Block Internet** asks: **Block When the Reply Ends**, where the harness says when that is, and until then the page says that the chat is still open; or **Stop and Block**. Switched off, and with **Skip Statistics and Updates** either way, the reply is finished first, and the line under the switch says "From the next message on."; **Now** beside it doesn't wait. The first blocked site waits for the reply's end as well. Until then most programs can't reach it, but `ssh` and a few others still can.

### History and settings

- **Window › Network History…**, or **Network…** in a chat's right-click menu, shows what went online over today, 7 days, 30 days or 12 months, by harness and project: bars by cause, the local model apart, and the busiest sites with how many chats reached them. For one chat it goes back to when you opened it; what its conversation reached before that is under **Show All Chats**. What the browser beside a chat opened, and a web search that the model's server made, are on the chat's own page alone.
- **Settings › Chats › Watch Network Traffic** and **Keep Network History** turn watching and the history on or off; both are on at first. **Skip Statistics and Updates** and **Block Internet in New Chats** choose how new chats start; both are off at first.
- All of this is for chats in the window. A chat that opens in the Terminal app has no Network page and does not skip statistics and updates, and it can't be kept off the internet: with **Settings › Chats › Open Chats In** set to Terminal App, a new chat does not start while **Block Internet in New Chats** is on, and a notice says why. The same goes for a project with sites blocked. The Terminal menu starts its chats without either, and asks first where a project blocks something.

## Check Setup

**Window › Check Setup…** (⇧⌘K) checks, in one window, what the chats of a project need. It opens for the selected project, with its engine, harness and model; the menu at its top right chooses another project, or another harness for the same one, and **Check Again** checks once more. **Check Setup…** in a window without a project checks what a chat there would run on, and the same button in the bar over a chat that stopped because of its engine (its server, its connection or its memory) checks that chat's project and harness.

At the top the window says how many things there are to look at, or that everything checks out, and how many checks passed. Each row has a green check when all is well, an orange triangle when something is to look at, a blue arrow when a newer version is out, and a grey mark when it could not be checked, as when the engine does not answer. **Explain** opens beneath a row what more there is to say, with what can be done about it.

- **Engine.** Whether the engine answers, where, and how fast, with its version where it says it: oMLX and Ollama do. Whether the project's model is loaded, and the memory it takes. **Load** loads it.
- **Model.**
  - **Tool calls work.** The model gets one short request with a single test tool and a fixed prompt that asks it to call the tool, sent the way the project's harness asks: Anthropic's Messages API for Claude Code, OpenAI's Responses API for Codex, chat completions for most others. It passes when the engine reads the model's call as a tool call. A call that comes back as text is the usual reason a harness seems to do nothing: it sees no call, so it runs no command and edits no file. The test goes only to a model that is loaded already; otherwise the row offers **Load and Test**, or **Test** on an engine that says nothing of loading.
  - **The window.** The context window the harness is told the model holds, against the one the engine gives it. The row shows only where both are known ([How it works](how-it-works.md#check-setup) says where). Told a larger window, a harness keeps sending the whole chat until a request no longer fits, and long chats fail instead of compacting; told a smaller one, it compacts early. When the project's launch options set Codex's window, **Use 256K**, with the model's own window, puts it right there. Codex's own `config.toml` is not changed.
  - **Fits in memory.** The model's memory against the engine's limit and the Mac's, with what is free. The cache a chat builds up grows with it and is not counted: no engine says enough to estimate it.
- **Harnesses.** The project's harness and its version, with **Update…** when a newer one is out, and any other installed harness that has an update. Settings files that can send chats elsewhere or change their window: Claude Code's `env` blocks, as on the project's page, Codex's `~/.codex/config.toml` and the project's `.codex/config.toml`, and OpenCode's `opencode.json`, yours and the project's. Only the names of their keys are read, never a value. Each gets **Show in Finder** and **Open**; the app never edits them.
- **This Mac.** Memory pressure as macOS says it, and, once a chat with Block Internet has started in this run of the app, whether its sandbox held. The sandbox of Keep to This Folder is tried here, in throwaway folders.

Check Setup changes only what is the app's own: it loads a model when you ask, runs a harness's update after asking in the main window, and sets a project's launch options. The test sends nothing of yours, and the window keeps only its verdicts, while it is open.

## The Harness Benchmark

**Window › Harness Benchmark** (⇧⌘B) compares harnesses on your Mac. Each harness gets the same coding tasks, one at a time, in a sandbox, and hidden tests score what it left. The window shows:

- which tasks each model solves with each harness, and which it doesn't;
- why a run failed: what it did not do, its last steps and what it changed;
- the time and tokens it took per task solved;
- whether it broke what worked before, and whether it ran the project's tests;
- what the result means, in a few plain sentences.

Claude Code, Codex, OpenCode, Pi, Qwen Code, Oh My Pi, Goose, Mistral Vibe, Copilot CLI and OpenClaw take part, those of them that are installed. OpenClaw says what it did only as it ends, so its steps appear then, one for each tool it used. Hermes is not in the benchmark, and the window names it under its list of harnesses, with why. Hermes Agent runs its tools in a separate background service, outside the benchmark's sandbox. The window is also **Open…** in **Settings › Harnesses**.

[How the benchmark works](#how-the-benchmark-works), below, says in plain words what a result can tell you, and what it can't.

### Asking from a project

**Compare…**, at the foot of the model's panel on a project's page, opens the window already set up for a question, with the **Quick** tier and one repeat:

- **Harnesses on *model*…** runs every harness that can on the project's model.
- **Models for *harness*…** runs the project's harness on its model and on up to two more that it can use, your favourites first, then those nearest in size. It is there when the project's harness is one the benchmark runs.

When a result names a best harness, as Likely or Clear, **Use *harness* for *project*** beside that sentence makes it the project's harness, as choosing it on the project's page does.

### Choosing what runs

- **Tasks.** Each choice shows its count of tasks and about how long it takes with the models and harnesses chosen.
  - **Quick**, the default, has four tasks.
  - **Standard** has eleven: Quick's and seven more.
  - **Full** has twenty: Standard's and nine more, for a night. Its Go and Rust tasks need Go 1.22 or later and Rust's `cargo`.
  - **Hard** is a suite of its own: six tasks meant to be harder, to tell harnesses apart by what they solve. How hard they are is not yet measured.
  - **My Tasks** are your own, kept from your chats ([My Tasks](#my-tasks)).

  A task this Mac lacks a program for, or has it only in an older version than the task needs, is left out, and the window says so before the start: "Needs Node.js 22.18 or later (this Mac has 20.11.1)". Quick, Standard and Full are tiers of the Work suite. Its tasks are mostly tickets, a symptom and what was expected without a file's name, in repositories too large to read whole: four codebases of our own, in TypeScript, Python, Go and Rust, and four smaller ones. [The tasks](how-it-works.md#the-tasks) lists them. A result made with **Classic**, the small tasks of earlier versions, stays in the history. **Run Again** on it sets up Quick.
- **Models.**
  - Choose the model. Only the models on this Mac are offered: a cloud model that Ollama lists would send every task out and measure another computer.
  - Add others under **Compare With** to run the same harnesses and tasks on each.
  - Each model is loaded in its turn, with the one before unloaded, and every harness is warmed up on it.
  - The time adds up over the models.
- **Repeats.** Choose how many times each task runs with each harness: 1, 3 or 5. Published comparisons run each task 5 times.
- **Patience** multiplies each task's time limit. **For This Mac's Speed**, the default, gives a slow model 2× or 4×, by how fast Shellstar has seen it work on this Mac; a model not seen yet is measured once it is loaded. The sheet before the start says how much, and the result keeps it. You can also choose 1×, 2× or 4× yourself, for every model.

Before the start, a sheet says what will happen:

- which models are loaded and unloaded;
- how many runs there are;
- about how long it takes;
- how small a gap in success the run can tell from chance, as "With 11 tasks run 3 times, only gaps in success of about 45 points or more can be told from chance." It is reckoned from earlier results of the suite on this Mac, where there are some.

Each task's time is reckoned from what it takes at a known speed, scaled by how fast the model has been on this Mac. Earlier runs of the same task count instead, once there are some. The Mac stays awake meanwhile, and chats should wait, since they would share the engine. If it sleeps all the same, with its lid closed, the benchmark waits until it wakes, and the time it slept is not counted.

**Quick cannot tell success apart, however often it runs.** With four tasks, no gap in success can be called: the test is over tasks, and it needs at least six that one harness solved more often than the other. Repeats of four tasks are still four tasks. The window says so before the start, and the result says it again. Quick still tells time, tokens, broken tests and how well a harness's tools suit the model. To tell success apart, run **Standard** or **Full**: more tasks help more than more runs.

### My Tasks

The app's tasks say how a harness does in general. Your own say how it does on your work. **Keep as Benchmark Task…**, in the **…** under a reply in the Chat view and in the **Chat** menu, makes one of a turn: what you asked, the project as it was before, and the project's check, which decides whether an answer is right.

- **What it needs.** A turn that changed files, Undo's copies from before it, and a command under [Check After Each Turn](#check-after-each-turn). Where one of them is missing, the item says which.
- **The words.** Every harness gets exactly what stands in the field. Add what you only said later.
- **Where it starts.** Before this message, or before the first of the chat; then the field holds all of your messages, to be tidied up.
- **Hidden from the harness** are the tests that the turn changed. They are put in place only to check the result. If they fit only the first solution, others fail them for no fault of their own, so look at what they ask for.
- **Taken along** are folders that git leaves out and the check may need, such as `node_modules`. A Python `.venv` names its own place and can't be taken, so a check that needs one can't be kept.
- **Try and Keep** tries the task as the benchmark would, in its sandbox without a network: without the change the check must fail, and with it, pass, twice. Otherwise it is not kept, and the sheet says why. The commonest reason is a turn without a test of its own.

In the benchmark's window they are under **My Tasks**, each with **Try Again**, **Rename…**, **Show in Finder** and **Delete…**. No run can read the project, its other worktrees, Undo's copies or the harnesses' records of your chats, where the answer is. That is tried before the first run, and nothing runs where one of them can be read.

With fewer than six tasks the result shows how each did, and names no best. A task kept from a chat with Pi may suit Pi, and the result says so. It can be exported as Markdown or CSV, with "Task 1" for a name and nothing of your code; JSON and the other kinds would hold parts of it. A task is a copy of the project's code in `~/Library/Application Support/Shellstar/Benchmark`, readable by you alone and in no backup, until you delete it.

### While it runs

- Each model on this Mac is first asked for one tool call, as a harness can't work without them. A model that makes none, asked twice, is left out. An answer that is cut off or never comes, or an engine that refuses the question, leaves nobody out.
- Each harness then answers one short prompt on each model, its cold start. One that the model's reply never reaches is left out on that model, after one more try unless it ran out of time.
- The result says who was left out and why, and counts it neither for nor against them. When nothing could be run at all, the benchmark pauses and says so. **Resume** tries what was left out again, and **Run It Anyway** in the result runs it all the same.
- Then every run works in a fresh copy of its task with every permission, inside a macOS sandbox. The sandbox lets it:
  - write only in that copy and in settings folders of its own, not yours;
  - open no other app;
  - read nothing of the other runs, or of the tests that score it;
  - reach nothing on the network but a proxy of the app's, which passes on only its requests for the model's replies: no admin route of the engine's, no model download, and not the engine's own key. OpenCode 2 also reaches the server that its own run starts, as it works through one.
- Hidden tests score the copy afterwards.

The window shows the same table as a finished result, in the order the tasks run, and it fills as the runs end. The models that are done stay in view. Beside the table are the newest steps of the run under way; click a mark to see why an earlier run failed, while the next one works.

- **Pause After This Run** stops after the run in progress is scored.
- **Resume** goes on later.
- **An engine that stops answering** is waited for, two minutes at most, as it comes back by itself after an update. Then the benchmark goes on, and makes the run that was cut off again. If the engine stays away, or two runs in a row can't start, the benchmark pauses and says why, and **Resume** makes the runs that were lost.
- **Stop** ends it now.

Quitting asks first while a run is under way. So does closing the main window when the app has no item in the menu bar.

### The result

A result has two pages, chosen in the window's bar: **Tasks** and **Figures**.

**Tasks** says where a model solves the tasks and where not.

- **The line on top** names who solved most, where the tasks can tell. Where several solved as much it names them all, and where others are too close to call it says so. A harness whose tool failed every time it was called is named under it, with what the tool said, because its figures are of a harness without that tool.
- **The table** has a row for each task and a column for each model:
  - a full disc with a tick: solved every time;
  - a ring, filled in part: solved sometimes;
  - an empty ring with a cross: never;
  - an exclamation mark: the harness failed by itself, which says nothing of the model.

  The number beside a mark counts the runs, as 9/12, so that one run is seen to be one. Over the columns stands how many tasks each solved. A dash there: nothing of it has run. A 0: it tried and solved none.
- **Harnesses** turns the table round, with a column for each harness. The menu beside it takes the runs of one harness alone, or of one model.
- **What Differs First** puts the hardest tasks on top and folds those that everybody solved into one line. **By Ability** groups the tasks by what they ask for most: finding the cause, following a long ticket, changing many files, exact edits. With so few tasks in a group, read the marks and not a verdict. **As They Run** keeps the suite's order.
- **Click a mark**, or go to it with the arrow keys, and the pane beside the table says why. In a small window the pane opens under the table, with the first mark you click. The × or Esc closes it. It has:
  - the ticket in a sentence, and the whole of it behind **Show Ticket**;
  - a mark for each run, by harness;
  - the reason, such as "Its last reply was cut off at 32,768 tokens, before it changed anything." or "Did part of it: 7 of 11 hidden tests pass.";
  - what it doesn't do yet, in the hidden tests' words, and whether what worked before still does;
  - its last steps, what it changed, what its model said or thought last, and the end of what the tests printed;
  - **All Figures…**, or the Return key, for every figure of the run.

One model with several harnesses has a column for each harness. One model with one harness is a list: each task, and how long it took or why it failed. A task this Mac could not run stands apart with the reason, such as "Needs Go 1.22 or later".

**Figures** has the rest.

- **What the Results Say** opens with the few lines that decide, one line each:
  - the winner on each model, marked Tie, Likely or Clear, with **Use *harness* for *project***;
  - a tool of a harness's that never worked;
  - who was left out before the tasks, and why;
  - who broke tests that passed before;
  - who ran the project's tests, and who said it was done while its tests were red;
  - the prompt a harness reads before each task, and what it costs in time;
  - on Quick, that no gap in success can be called.

  **Show All** adds the rest: time per task solved, with how much longer the slowest took where harnesses that are alike would seldom differ as much; which model each harness did better on, the pairs best at both, pass^k, the tasks every harness solved every time or none did, tool errors, crashes, memory and limits. With several models, each model's lines sit under its name, and the grid below gives the counts. Hover over a line for the whole sentence, with every figure.
- **With several models**, a grid comes next: harnesses as rows, models as columns. Each cell holds:
  - the share solved, with the 95% interval in its tooltip;
  - the time per task solved.

  The most solved on each model is bold. The pairs that no other beats at both are tinted. A picker chooses the model whose summary is shown.
- **The summary** has a row per harness:
  - **Solved**, the share of tasks solved, with its 95% interval. Its tooltip says over how many tasks and runs, pass^k where every task ran k times, the runs left out for a setup problem, and why the other runs failed: wrong fix, broke what worked, changed nothing, never used a tool, tool errors, unreadable tool call, reply cut off, reply broken off by the engine, out of time or turns, stopped by the memory guard, or crashed.
  - **Per Solved**: the time of every run, failed ones too, over the tasks solved.
  - **Time**: the median time of a run that passed.
  - **Tokens** per task solved: those the model worked on, read anew or written, and after the plus, in grey, those that came from the engine's cache, which take next to no time.
  - **Broke**: the runs that broke tests which passed before.
  - **Ran Tests**: the runs that ran the project's tests, and how many ended with them passing.
  - **Tool Errors**.
  - **Cold Start**.
  - **Memory**: the harness's peak. Its tooltip also gives the model's peak in the engine. A warning sign says the Mac's memory was under pressure in some of its runs, which may be slower for it; the tooltip says in how many.

  The best in each column is bold.
- **Success Against Time** plots each harness, or each harness on each model, by the share it solved against its minutes per task solved. Where every harness solved the same share, **Time per Task Solved** shows a bar for each instead, the quickest first.

On a finished result, two buttons run more:

- **Repeat the Close Calls** runs twice more only the tasks where the harnesses disagreed, or a run solved part. It runs them on every model, into the same result. A task every harness solved, or none did, adds nothing to a comparison, so this costs a fraction of the time of full repeats. Each task still counts once in the rates, however often it ran.
- **Repeat Every Task** runs every task once more, with every harness on every model, up to 5 runs of each.

Harnesses update themselves. Where one, or the engine, is another version than the result's runs were made with, the window asks before **Resume** or either **Repeat** adds runs: **Run Again…** measures the new version alone, and **Go On** adds the runs, and the advice then says that the figures are of both versions.

With k runs of every task, the summary and What the Results Say also give **pass^k**, how likely a harness is to solve a task all k times, and **pass@k**, at least once.

Tokens, the cache and the model's time are counted from the replies themselves, on every engine; on oMLX its own history also says whether another app used it during a run. A figure the engine does not give, such as the model's memory, is left out, and the result says so.

A run the engine or the setup failed, **Setup Problem**, is run once more and left out of the figures. A run whose harness did not start, **Didn't Start**, counts as a failed one. Runs while the Mac was hot or on battery are kept, and the advice says how many, as their times say less.

### Where results go

- Results are kept in `~/.config/shellstar/benchmark/results`, one file each, and listed in the window's sidebar.
- **Export** saves one as CSV, JSON or Markdown, ready for an issue, or in the shapes leaderboards read: a **Harbor Job Folder** or a **SWE-bench Report**. The Markdown of a paused or stopped benchmark says so, and how many of its runs were done. It also says the budget every harness had and the settings each sent the model, such as its temperature.
- A small mark beside a result's facts says **Standard** when it ran by the standard rules: time limits by this Mac's speed or at 1×, the same limit of turns for every harness, and every task as this app ships it. Otherwise it says **Custom**. Hover over it for why. Compare a result with someone else's only when both are Standard.
- What a run changed, the end of what its hidden tests printed where it failed and what its model wrote last stay with the result, in a small private file for each run. No export has them, and none names your home folder.
- Each run's folder is in `~/Library/Caches/Shellstar/Benchmark` for a week, or as **Keep Run Folders** in the window's setup says. **Delete Run Folders…** under the history removes them. **Move to Trash** in a result's right-click menu takes the result and its runs' files out of the history; the Finder can put them back. Deleting one of your own tasks deletes what its runs changed too.
- Results made by earlier versions open as they did. Figures they did not count show as a dash, and what they didn't keep, such as the change itself, the window says is missing.

### How the benchmark works

This part is for anyone who wants to know what a result means. It needs no knowledge of benchmarks.

#### What does it test?

The harness, not the model. A harness is the program that makes a model a coding agent: it gives the model a prompt and tools, carries out the edits and commands the model asks for, and decides when to stop.

Every harness gets the same model, the same tasks, the same limits and the same Mac. So a difference in the result comes from the harness: its prompt, its tools, how it edits files, and whether it runs the project's tests before it says it is done.

A harness that suits one model may suit another less well. So a result is always for a harness on a model, and the window can run several models to show each harness on each.

#### What happens in a run?

1. The app makes a fresh copy of a small project.
2. The harness gets an instruction written like a real ticket: what goes wrong, and what was expected. It names no file, so the harness has to find the fault itself. Four of the tasks do name the file. The instruction ends by saying that no one will answer questions.
3. The harness works alone, with every permission, inside a sandbox: a limit macOS puts on what a program may do. It can write only in its copy, and it has no network. The one address it can reach is the app's proxy, a small server on this Mac that passes its requests on to the model and refuses everything else.
4. The run ends when the harness stops, at the task's time limit of 10 to 30 minutes, which **Patience** multiplies, or at its limit of turns: 150 requests to the model on the Work suite. The app's proxy keeps that limit, the same for every harness, and answers no request past it.
5. The app then runs hidden tests on what the harness left. The harness never saw them. On the Work suite they come in two groups:
   - **target**: the fix or the feature works;
   - **keep**: nothing that worked before is broken.

   A task counts as solved only when both groups pass.

#### How are models compared?

One model at a time, never together:

- With **Unload Other Models First** on, the app first unloads the models that were loaded before the start.
- It loads the first model, and warms every harness up on it with one short prompt. This is its cold start, timed on its own, so that no task's time includes it.
- The runs go one at a time. Before each, the app waits up to five minutes for the engine to finish other requests, where the engine says, and the result records a run that shared the engine anyway.
- On each task, the harnesses take turns, and the one that goes first changes from task to task. So none always meets the engine in the same state, for example with its cache cold.
- Then the app unloads that model, loads the next and does the same. It does this whatever the option says, on an engine that can load and unload models.

So the time adds up over the models, and runs never compete for memory or the GPU.

#### Do all models get the same tasks?

Yes. The tasks and their hidden tests ship inside the app, so DeepSeek, Qwen, Gemma or GLM get the same ones on any engine. Each run's prompt ends with a short random word, so that no repeat finds the task in the engine's cache from the run before.

A result records the suite's version, the versions of the harnesses and the engine, and the Mac's chip, memory and macOS. So results from different days compare, and a result says so when its tasks, a harness or the engine have changed since.

Results from different Macs compare only roughly. Speed depends on the chip, on the engine, and on the model's quantization: how many bits each of its numbers is stored in, where fewer bits make a model smaller and faster.

#### What does a model need?

- **Enough context.** Context is how much text a model can hold at once: the harness's prompt, the files read and the work so far. Claude Code needs a context of at least 48K tokens; a token is about three-quarters of a word. The other harnesses set no minimum. The window greys out a harness that needs more than a chosen model has, and says why. About half the runs of the Work suite grow past 64K, so it also warns of a model that holds less.
- **Enough size.** A small model may solve nothing: in our own tests a 4B model solved none of Quick's tasks. The window says so before the start for a model under 15B.
- **Tool calls that come through the engine.** A tool call is the model's request to read a file, edit it or run a command, which the harness carries out. The engine has to turn the model's output into calls the harness understands. When that goes wrong, it shows in **Tool Errors**. A failed run with three or more of them is put down to "tool errors" in the tooltip of **Solved**, unless a crash, the time limit or a broken test explains it first.

#### What do the figures mean?

- **Solved**: the share of each task's runs that solved it, averaged over the tasks, so that each task counts once. The bar is the 95% interval, the range the true share is likely in. Few tasks make it wide, and so do repeats that agree with each other: three runs of a task tell less than three tasks. The tooltip says why the other runs failed.
- **Per Solved**: all the time spent, failed runs included, divided by the tasks solved. What one solved task costs.
- **Time**: the median time of a run that passed, the one in the middle.
- **Tokens**: the tokens the model worked on, read anew or written, per task solved, and beside them those from the engine's cache.
- **Broke**: the runs that broke something that worked before: a keep test failed.
- **Ran Tests**: the runs that ran the project's tests, and how many of them ended with the tests passing.
- **Tool Errors**: over all the harness's runs, tool calls that were malformed (**bad calls**) and edits that did not apply (**failed edits**); with both, **3 calls, 5 edits**. A failed command, such as a test run that fails, is not an error.
- **Cold Start**: the time the harness took for its first prompt, and the tokens it sent before any task: its own prompt and the list of its tools.
- **Memory**: the most memory the harness used. The tooltip also gives the model's, in the engine.

The best harness on a model is the one with the highest share over the tasks every harness ran, then the quickest. It is marked by how sure the tasks make it. For each task both ran, the app takes the gap between their shares. The advice gives the mean gap, with its 95% interval, and how often a gap this size would come by chance if both were as good.

- **Tie**: the tasks can't tell them apart. Fewer than six tasks, as on Quick, always make a tie, however often each ran.
- **Likely**: one solved more, but a gap this size would come by chance about one time in four, or less.
- **Clear**: a gap this size would come by chance less than one time in twenty.

The Markdown export ends with a paragraph on how its figures were made, for anyone who reads it later. [How it works](how-it-works.md#statistics) has the formulas.

#### How are the tasks kept fair?

Before a Work task ships, a check runs it with several solutions:

- two solutions, written apart, must each pass three times alike, so the tests take any valid fix and give the same answer every time;
- plausible half fixes must fail, so tests that are too loose show;
- the untouched project must fail every target test and pass every keep test, so that doing nothing never scores;
- each hidden test is tied to the words of the ticket that ask for it;
- the instruction must name no file, unless it is one of the four that do so on purpose;
- the hidden tests must run offline, in the sandbox, in a third of the time they are given.

A reviewer who did not write the tasks then checked each test against its ticket. Every hidden test also carries a canary: a unique string that asks for the file to be kept out of the data models are trained on. A model that can repeat it has seen the tests.

#### How much can I trust it?

- The Work suite is marked **Preview** in the window and in its results: its tasks are new, and how hard they are is still being checked against real models. Until that is done, read its results as a first look.
- **Hard**, in preview too, has six tasks meant to be harder than Work's. How hard they are is not yet measured on a model. Choose it to see which harness solves more: on Work, most runs pass, and harnesses differ mostly in time. Six tasks run once can't tell any gap in success from chance, and run 3 times only one of about 90 points.
- **Quick**, with four tasks, says a lot about time, tokens, broken tests and how a harness's tools suit the model. It says little about who solves more: every gap in success is a tie, however often it runs.
- For a real decision, run **Standard** or **Full** with 3 repeats overnight. With 11 tasks run 3 times, a gap of about 45 points can be told from chance; with 20, about 30. The window says this for your choice before the start.
- More tasks help more than more runs. Repeats tell most where the harnesses disagreed: **Repeat the Close Calls** runs only those, in a fraction of the time of full repeats.
- Published comparisons run each task 5 times, as Terminal-Bench requires. **Repeat Every Task** adds one run of each, up to 5.

For three harnesses on one model, a 30B-A3B model at 4 bits on a Max-class Mac, the tasks' minutes give:

| Tier | Tasks | Time |
| --- | --- | --- |
| **Quick** | 4 | about 1 h 45 |
| **Standard** | 11 | about 4 h 45; with 3 repeats, about 14 h |
| **Full** | 20 | about 10 h |

Expect 1.5 to 2 times as long on a Pro-class Mac, and 2 to 3 times with a dense 27–32B model. Each model you add adds its own time.

#### What doesn't it tell you?

- How a harness does on a large project. The projects here have about 3,000 to 18,000 lines, and four are smaller.
- How it does with a vague request. The tickets are more exact than real ones, because fair scoring needs one right answer.
- How it does in a conversation with a person, on work of hours, or on a user interface.
- One fixed answer. Models aren't deterministic: the same harness can solve a task once and fail it the next time. That is what repeats are for, and pass^k says how often it does.

Also, AI agents wrote the tasks and their tests, and AI agents reviewed them.

#### What leaves the Mac?

Nothing but the harness's requests to the model, and those stay on the Mac too. The benchmark runs only on an engine on this Mac, the sandbox lets a run reach nothing but the app's proxy, and the proxy passes on only requests for the model's replies. The app sends nothing about a benchmark anywhere, and an export is a file you save where you choose.

## Software Update

Once a day the app asks GitHub whether a newer release is out. When one is, a notification says so, or where Shellstar may not notify, its **Software Update** window comes up behind the window you are in. The window names the version, with Aster beside it, and has a row for each thing that is new. Click a row to read more about it. All that was mended is one row, which opens to the whole list. With macOS's keyboard navigation on, Tab goes to the rows too, and Space or Return opens one. If other versions came out between yours and the new one, a line under the rows names them, with a link to the releases. Under it are **Install and Relaunch**, **Later** and **Skip This Version**. **Shellstar › Check for Updates…** asks at once.

- **Install and Relaunch** downloads the disk image and checks, before macOS opens it, that it is signed with a Developer ID of the same team as the Shellstar you have and notarized by Apple, and then the same of the app inside, which must be Shellstar and newer than yours. It asks Apple whether it has revoked either signature since, and Gatekeeper whether it would open the app; when Apple cannot be asked, as without a network, nothing is installed. It puts that app in place of yours. Shellstar quits as **Quit** does, asking first if chats are running, and opens again as the new version, with the chats that were open listed again, as after any quit. [How the app updates itself](how-it-works.md#how-the-app-updates-itself) has every step.
- **Skip This Version** stops the reminders of that version. Asked for, a skipped version still shows, and Settings says that you skipped it; **Later** or **Install and Relaunch** in its window takes the skip back.
- A copy that cannot replace itself offers **Download** instead, which opens the release's page: one that runs from the disk image or from Downloads, one in a folder you cannot change, and one you built yourself without a Developer ID.
- **Settings › About › Check for Updates Automatically** turns the daily question off. **Check Now** in the same place asks at once.
- **Settings › About › Update Channel** chooses what is offered. **Stable**, the default, gets final versions only. **Beta** gets alphas, betas and release candidates as well, such as `1.0.0-beta.1`, and the final versions too. A copy that is itself a beta, an alpha or a release candidate gets beta versions whatever the setting says, so a beta gets the next beta and then the final; a final copy on Stable never gets a beta. A change counts from the next check, and **Check Now** uses it at once. Reset to Defaults puts it back to Stable.
- Releases reach the app only from the project's public [Releases](https://github.com/Scorpio3310/shellstar/releases) page.

## Settings

**Settings** (⌘,) is a window of its own. Its panes are in a sidebar, and each row says in a line what a change does. A change applies at once.

- **General**: the First Steps once more, what opens at the start (the project window or the Terminal menu), whether the chats you had open are listed again, the item in the menu bar, and the shortcut for a new chat from any app.
- **Engine**: the engine of new projects, whether the chats on an engine take turns, and the custom endpoint's address and key.
- **Chats**: whether chats run in the window or in the Terminal app, whether a new chat in the window begins in the Chat view or its terminal, how long Claude Code keeps its chats, whether stuck chats are noticed, notifications, the copies kept for Undo, and the network: watching each chat's connections, keeping their history, and whether new chats skip statistics and updates or start without the internet. **Search Inside Chats** is here too, with the size of its index and **Delete Index…**.
- **Appearance**: light or dark, the style of the model's words in the Chat view, with your own colours for them, the text size of every chat, the terminal's font, and Aster over the composer, with its small stars and its motion.
- **Harnesses**: the harness a new project starts with, the daily question to the npm registry, and the Harness Benchmark with its last result.
- **Status Bar**: whether the bar shows under a chat, and which of its nine facts.
- **Browser for Agents**: the browser beside a chat, scripts in pages, browser tools without asking, dev servers beside the chat, asking before a click takes over, the browser's skill for Hermes Agent, the sites you allowed, and each project's website data.
- **About**: the version, Software Update (the daily question to GitHub, the update channel and **Check Now**), the settings folder with **Show in Finder**, and **Reset to Defaults**, whose **Reset…** puts back every choice of the other panes, the switches for Block Internet and Skip Statistics and Updates among them, and the update channel to Stable. Search Inside Chats is off again then, and its index is deleted. Your projects, their engines, models, harnesses and launch options, the custom endpoint, the browsers' website data, the sites you allowed and the open chats stay, and so does whether the app asks GitHub at all.

**Search Settings** at the top of the sidebar (⌘F) finds a row by its name, by what it does, by the section it is in or by a word such as *Dock* or *npm*, and shows it with its control.

## Removing Shellstar

If you had **Settings › Browser for Agents › Browser Skill for Hermes Agent** on, switch it off first: that takes the skill out of Hermes's folder again. Then quit the app and move it to the Trash. What it kept stays on your Mac until you delete it:

- `~/Library/Application Support/Shellstar`. Look here first: **`Chats` has what your chats without a project wrote, and `Benchmark` the tasks you kept from your chats.** Beside them are the copies for Undo (`Undo`), the index of Search Inside Chats (`Search`) and the network history (`network.sqlite`).
- `~/.config/shellstar`: your settings, the list of your projects, the prompts you kept (`prompts`), your **Just for Me** instructions (`instructions`), the names you gave chats and which you pinned or hid (`chat-labels.json`), the tasks of Run Later, messages and notes on lines that weren't sent yet, copies of pictures and files you added (`attachments`, `attached`), the agent's pictures of pages, and the benchmark's results.
- `~/.local/share/shellstar`: conversations of OpenCode and Oh My Pi from chats that were kept to their folder.
- `~/Library/WebKit/io.github.scorpio3310.shellstar`: the cookies, sign-ins and storage of the browser beside the chats.
- `~/Library/Caches/Shellstar`: what kept chats downloaded, the benchmark's runs, and other files that it can make again.
- `~/Library/Logs/Shellstar` and `~/Library/Preferences/io.github.scorpio3310.shellstar.plist`. A folder `shellstar-…` in `/private/tmp` macOS clears away itself.
- In Keychain Access, the items whose names begin with "Shellstar": a custom endpoint's key and your yes to its address, and the network settings of your projects and chats.

Some things aren't the app's to take back:

- The harnesses' own conversations and settings stay as they are. If you pressed **Keep Chats**, the line `"cleanupPeriodDays": 3650` stays in Claude Code's settings until you take it out.
- An `AGENTS.md` that you saved under **Instructions**, worktrees (in the folder `<name>-worktrees` beside a project) and their branches are part of your projects. **Remove Worktree…** takes one away while you still have the app. If a merge was once cut off, a folder `shellstar-kept-…` in that repository's `.git` may hold a copy of your changes from then.

## What stays on your Mac

- The app talks to oMLX on a loopback address only and refuses redirects and proxies. It reads the health, model-status and server-status endpoints and, while a chat with the status bar is shown and the bar shows a speed, oMLX's live activity for the two speeds. While chats run it asks the health endpoint of each engine they are on every 30 seconds, and only when the window has not asked in that time; for a chat on a custom endpoint on another computer, that request goes there. It asks oMLX to load or unload a model only when you press that button or confirm **Unload Other Models…**, and starts the oMLX server only when you press **Start oMLX**, in the window or in a notification. It does not install or configure oMLX.
- **Check Setup** asks the engine what the window asks it, its version (oMLX's `/api/status`, Ollama's `/api/version`), and sends the tool-call test only to a model that is loaded already, or when you press **Test**: one fixed prompt with one test tool, nothing of yours. Of Codex's and OpenCode's settings files it reads the names of the keys only. It writes nothing but a project's launch options, when you press **Use**.
- For the speed it reads oMLX's usage history, `usage.sqlite3`, read-only. That file holds token counts and timings per hour, not conversations.
- For the branch and the changes it reads `.git` and runs `git status` with the repository's own hooks, filters and file-system monitor switched off, so that looking at a folder does not run code from it. **Commit…**, **Merge Back…** and **Remove Worktree…** change a repository only when you choose them. A commit and a merge run its hooks, as git does. Nothing is ever pushed.
- To list chats it reads the transcripts under `~/.claude/projects` (or `CLAUDE_CONFIG_DIR`). It shows titles and sizes, writes nothing there, and sends nothing anywhere. **Go To…** and **Show All** read those of every project in your list once you use them, and keep the titles in memory only.
- To say when Claude Code will delete a chat it reads the times of its transcripts and one number, `cleanupPeriodDays`, from Claude Code's settings and those of your projects. **Keep Chats** writes that number into `~/.claude/settings.json`, and only when you press it.
- To show a conversation in the Chat view it reads its turns from the harness's own records: Claude Code's transcript, Codex's rollout and the other harnesses' files below; an ACP agent whose files it cannot read says them again when the conversation is loaded. The turns stay in the app's memory, and it writes them to no file of its own, but for those that were stopped or failed: the harness may not keep how far they came, so `open-chats.json` has the last six of each open chat (see below).
- For the project you look at it reads the other harnesses' records of that folder too, read-only: Codex's list of conversations (`~/.codex/state_<n>.sqlite`, or under `CODEX_HOME`) and the end of a conversation's own file under `~/.codex/sessions`; the `session` and `message` tables of OpenCode's database (`~/.local/share/opencode/opencode.db`, or under `XDG_DATA_HOME`); the `sessions` and `messages` tables of Hermes's `~/.hermes/state.db` (or under `HERMES_HOME`, or the active profile's) and of Goose's `~/.local/share/goose/sessions/sessions.db`; Pi's and Oh My Pi's session files under `~/.pi/agent/sessions` and `~/.omp/agent/sessions` (or where `PI_CODING_AGENT_DIR` and, for Oh My Pi, `PI_CONFIG_DIR` say); Qwen Code's under `~/.qwen/projects`; Copilot CLI's `workspace.yaml` and the start of its `events.jsonl` under `~/.copilot/session-state`; and Mistral Vibe's `meta.json` under `~/.vibe/logs/session/unified`. Of a conversation it takes the title or the first prompt, the folder, the time, the model, the branch and the token counts of the newest reply. OpenCode keeps its accounts and credentials in the same database, and Hermes its keys beside it: those are never asked for.
- To match a running Codex chat with its conversation it asks macOS for the names of the files that the chat's own processes have open. Before it opens an earlier conversation it looks whether the harness has it open elsewhere, among your account's programs: Codex's open files, Claude Code's list of running sessions, and the words the other harnesses' programs were started with. It reads nothing through those files.
- For the status bar it reads which session Claude Code lists for the chat's own process (`~/.claude/sessions`) and, from that session's transcript, the model, the effort and the token counts of the newest reply. Nothing else of the conversation is looked at for it, and not even that while the status bar is hidden. The same list of sessions tells the app which conversation a chat runs, so that Continue finds it. The Mac's CPU, GPU and memory come from macOS itself, once a second while the bar shows them on screen, and go nowhere. While chats run the app also listens for macOS's word that memory runs short, which costs nothing between changes.
- Its own state is in `~/.config/shellstar`, which only your user can open: recent and pinned folders, the model, the harness and the launch options per folder, the chosen interface, the terminal's font and text size, which version of a harness the Chat view could not follow, and which chats were open when it last quit. That last list, `open-chats.json`, names folders, harnesses, models, conversation ids and titles, which may be the first line of your first message. For a chat in the Chat view it also keeps what the composer held (the words you had not sent, the queued messages and the paths of their files) and the last six turns that were stopped or failed: your message, up to 2,000 characters, the reply of a stopped one as far as it came, up to 8,000, and an error's words. They go once the chat is closed. `chat-labels.json` has the names you gave chats, and which you pinned or hid; if it can't be read, it is kept as `chat-labels-unread.json`. `chat-engines.json` says which engine and model each of your newest 5,000 conversations ran on last, and on which computer when it wasn't this Mac. `chat-view-chats.json` lists up to 400 of the Chat view's conversations, each with its folder, harness, id, title, model and when it was last at work. Pictures you add to a message are kept as copies in `attachments`, readable only by you, for 30 days, and your **Just for Me** instructions in `instructions`. Removing a folder from the list leaves the folder itself alone. A folder joins the recent list when its session ran for ten seconds or ended without an error (`MIN_SESSION` in the config changes the ten seconds).
- Prompts you keep are text files in `prompts` there, one each, readable only by you; a project's are in a folder with its name. You can edit them in any editor, or put your own there: a `.md` file with at most 100,000 characters, whose name becomes the command. Of more than 200 in a folder the first are read, by name. The app gives them to no harness; their words go to the model only when you send them. A file that is a link is read, and changed only where it leads. One that you replace or remove goes to the Trash.
- Chats without a project work in `~/Library/Application Support/Shellstar/Chats`, which is made at the first one and which only your user can open. What they write there is yours: nothing in the app removes it, or anything in it.
- Which projects keep their chats to the folder is in `project-fence.json` there. If that file can't be read, every chat is kept and asks. What such a chat's programs download goes to folders of its own in `~/Library/Caches/Shellstar/Fence`; OpenCode's and Oh My Pi's, with their conversations, to `~/.local/share/shellstar/fence`. Only kept chats use them, and you can delete them while none runs. While a kept chat runs in the Chat view, the app reads macOS's log for what the sandbox refused that chat, and keeps nothing of it.
- Copies of files that you added from outside a project, for a chat that is kept to it, are in `attached` there, which only your account can read. The project's kept chats read theirs through the sandbox and can't change them. They go when the harness no longer has the conversation, and those of a chat that the app has no record of after a month. The files of a Run Later task are copied there as it goes on the list, and go when it leaves it.
- The tasks of Run Later, with their messages, are in `run-later.json` there, which only your account can read. If it can't be read, it is kept beside a new list as `run-later.damaged-<time>.json`.
- What a chat was left alone with ([Go On Without Me](#go-on-without-me)) is in `away.json` there, which only your account can read: when it began and stopped and why, the mode from before, and what it asked last. It goes once you go on with the chat.
- If the file with the saved models cannot be read, the launcher starts with an empty list, keeps the damaged file next to it as `project-models.damaged-<time>.json` and says so once.
- To learn which harnesses are installed it runs oMLX's `omlx-cli launch list` through your login shell, as a chat would be started, or on another engine a helper of the app's that does the same. Either only looks for the programs on your `PATH`. To learn which version a harness is it runs that harness with `--version` the same way.
- Two requests leave your Mac on their own. Once a day the app asks the npm registry, `registry.npmjs.org`, for the newest version of the harness of the project you are looking at. The request names the package, such as `@anthropic-ai/claude-code`, and nothing else: no key, no cookie, nothing about you, your projects or your chats. **Settings › Harnesses › Check for Harness Updates** turns it off. Nothing is downloaded or installed until you choose **Update…**, and then it is the harness's own command that does it. And before a terminal of OpenCode 1's that still has to install its plugin library from there, the app opens a connection to that registry, to see whether it can be reached, and sends nothing.
- And once a day it asks GitHub's API, `api.github.com`, for the releases of `Scorpio3310/shellstar`. The request names the repository, and Shellstar's version in its User-Agent, and nothing else. **Settings › About › Check for Updates Automatically** turns it off. Nothing is downloaded until you choose **Install and Relaunch**; then the disk image comes from GitHub as well. Like any server, the registry and GitHub see the address a request comes from.
- The Terminal menu reads `~/.config/shellstar/config`, which is a shell file. Only use a config you wrote or trust. The menu refuses a config that belongs to another user or that others can write to.
- A chat in the window is a program of this app as far as macOS is concerned. When Claude Code or a tool it runs first reaches for your Documents, Desktop or Downloads folder, the camera, your contacts and the like, macOS asks on behalf of **Shellstar**. What you allowed Terminal does not carry over.
- What is printed in a chat cannot read or replace the clipboard. Only you copy and paste.
- The app learns that a chat waits from what its harness tells the terminal (the program status protocol, and a bell or a notification escape from other tools), and from the hooks it gives Codex, Copilot CLI, OpenCode, Pi, Qwen Code and Oh My Pi. A hook passes on only the state, one short line (the tool and the command of an approval, the first line of an error) and token counts: no prompt, reply or tool output. It reaches the app through `shellstar-hook` in the app, over a socket that only your user can open, `hooks.sock` in `~/.config/shellstar`, and the app takes a report only from a process in one of its chats. The notification shows those words, such as the command that needs approval. It is made on your Mac and sent nowhere, and the app keeps none of it in a file or a log.
- Claude Code's status line is the app's while a chat runs in the window: it reports the tokens and then runs the status line of your own settings, as Claude Code would have, and shows what it prints. Your settings are read, not changed.
- When a Claude Code turn ends, the app reads the newest record of that conversation in Claude Code's transcript, and of it only whether it is an error and the error's type and first line. Nothing else of the conversation is read, and the reason is shown, not logged.
- To warn about Claude Code's settings, the app reads the `env` block of Claude Code's settings files and keeps only the names of the variables it knows, and for a base URL whether it points at this Mac. It never keeps or shows a value, a token or a key.
- The browser for agents keeps each project's cookies, storage and caches in a website data store of its own, which WebKit keeps for the app. It reads nothing of Safari's or another browser's, and they see nothing of it. **Clear Website Data…** in the pane and **Settings › Browser for Agents › Website Data** remove it. `browser/stores.json` in the settings folder names the folder of each store, so that a project whose folder is gone can still be named and removed.
- A chat's agent reaches its browser through `shellstar-browser` in the app, over a socket that only your user can open, `browser.sock` in `~/.config/shellstar`. The app tells which chat is asking from the process at the other end, so a program outside the window's chats gets no browser, and one chat cannot drive another's. Hermes Agent runs its commands outside its chats, so a Hermes chat gives them a script in a folder of its own in `~/.config/shellstar/browser/hermes`, with a random pass that names that chat alone. The app takes the pass only from a process that Hermes's gateway started, and the folder goes when the chat ends. Another session of the same Hermes gateway can still read the script and use that chat's browser while it runs.
- **Settings › Browser for Agents › Browser Skill for Hermes Agent** writes one file into Hermes's own folder, `skills/shellstar-browser/SKILL.md` in `~/.hermes` (or `HERMES_HOME`, or the active profile's folder), and turned off removes it. For this the app reads Hermes's `active_profile`, to find the profile, and its own skill there, and nothing else: not Hermes's `config.yaml`, its keys or its other skills.
- The browser's settings and the sites each project always allows are in `browser.json`. A picture the agent takes of a page goes to `~/.config/shellstar/browser/shots`. The MCP server removes it once it has passed it on; one taken with the `shellstar-browser` command stays for the agent to read. Pictures there that are more than an hour old are removed when the next one is taken.
- **Point at Element** types its line into the chat's input and sends nothing: you read it and press Return. A picture from an Option-click goes to `~/.config/shellstar/browser/points`, readable by you alone. Pictures there that are more than an hour old are removed when the next one is taken.
- To find a dev server's address, the app reads the lines that change on a chat's screen, in the app, as they are drawn. It keeps the addresses a chat has already shown, for as long as the chat is open, and nothing else.
- `BROWSER` in a chat names a script inside the app. It sends pages on your Mac to the chat's browser and every other address to the `BROWSER` you had, or else to macOS's `open`, so other sites open in your default browser as before.
- **Settings › Chats › Watch Network Traffic** gives each new chat in the window a proxy of its own on `127.0.0.1`, at a random port, for as long as the chat runs. The harness is told of it in `HTTPS_PROXY`, `HTTP_PROXY` and `ALL_PROXY` and their lower-case forms, with `NO_PROXY` naming this Mac and the engine, and `NODE_USE_ENV_PROXY=1`. The proxy takes connections only from that chat's programs: those under its shell, and those that were started with the proxy's address in their environment and belong to no other chat. It sees the host, the port, the program and the bytes each way, never inside an encrypted connection, and passes everything on through your own HTTP or HTTPS proxy where you have one. Connections that go around it, such as the local model's, are seen from macOS's network statistics by their address and bytes.
- After a command, Shellstar asks macOS whether the files and folders named in it or in the script it runs, and the folder it runs in, have changed; it looks nowhere else and keeps only their names with the chat. For that it reads a script that a command names, up to a megabyte, also one outside the project, and keeps nothing of its text. To tell a new file from a changed one, it notes as the command begins which files lie at those places, and forgets that once the command is over. The names are kept with the chat's turns, beside the copies for Undo and for as long as these. With **Keep Copies for Undo** off they are written down nowhere. **New Chat from Summary** puts the names of up to 12 changed files into the new chat's composer, those outside the project with their whole path, for you to change or send.
- **Keep Copies for Undo** keeps copies of a project's files from before and after each turn in the Chat view in `~/Library/Application Support/Shellstar/Undo`, readable by you alone and in no backup. Files git ignores, files whose names say they hold secrets and files over 20 MB are never copied. Copies go after 7 days, after 100 turns in a folder, or sooner when they take more than 5 GB. **Delete Copies…** beside the switch, in **Settings › Chats**, removes all of them. Your repository, its index and its hooks are not touched.
- **Search Inside Chats** is off until you turn it on. It then keeps an index in `~/Library/Application Support/Shellstar/Search`, in a folder that only your account can open and that Time Machine leaves out: the words you and the models wrote, the names of changed files, and each chat's title, folder, harness and time. What looks like a key is replaced by `•••` before it goes in; a secret that looks like any other word is not recognised. The index holds no more than the harnesses' records do: a chat that Claude Code deletes, or that you remove, leaves it the next time the app looks, at a start or as you search. **Delete Index…**, and turning the switch off, empty the files and remove the folder. What an SSD keeps of files that were deleted is out of the app's hands; FileVault covers that.
- **Keep Network History** writes the chats and their connections to `~/Library/Application Support/Shellstar/network.sqlite`, readable by you alone. It keeps the project, harness, model and engine, and for each connection the host, address, port, programs, cause, bytes and times. It never keeps what was sent or received, a header, a path or a URL, and of a command only its first words, such as `npm install`. Connections stay 30 days, at most 5,000 a chat; day totals stay 12 months; the file stays under 50 MB. **Clear…** beside the switch removes all of it.
- For what a connection was for, and to notice a chat that goes in circles, Claude Code chats in the window get hooks in the app's own settings file for Claude Code: before Bash, WebFetch and WebSearch, and after every tool. They pass on the tool's name and, of its call, the host a web tool reads or a command's first words, an edited file's name, and [fingerprints](#when-a-chat-may-be-stuck) made with a key of that run's own. They print nothing. Skip Statistics and Updates and Block Internet change only the chat's environment and how its program is started; no file of a harness's own is written.
- What opens without asking is decided for the page in the tab, the address it shows. What that page then loads (scripts, images, fonts, frames) loads as it would in any browser.
- A tab's icon is asked of its page's own server only: the icon the page names, or `/favicon.ico`, without following a redirect, as the page itself could ask. Only a small picture of a few common kinds is taken, drawn small, and kept for as long as the tab is open; its request is not among the page's requests the agent reads. A page made from a file is asked nothing.
- On Ollama the app talks to Ollama on this Mac alone, at `127.0.0.1:11434` or where `OLLAMA_HOST` says when that is this Mac, and starts `ollama serve` only when you press **Start Ollama**.
- A custom endpoint on another computer gets nothing, not even a question, until you agree that chats go there. The app then asks it `GET /v1/models`, and when you save or check the address it sends an empty list to each of `/v1/messages`, `/v1/responses` and `/v1/chat/completions`, to find out which harnesses the server can run. A server that has the way refuses it at once, without loading a model or writing a word. Its key is kept in the Keychain under the endpoint's address, and is never written to the settings folder or a log. It is sent to that address and to the harnesses the endpoint starts. In a chat in the window Claude Code, Pi, Oh My Pi and Mistral Vibe ask the app for it through `shellstar-hook`, as they start, and hold it in no variable; Codex, OpenCode, Qwen Code and Goose read a key only from their environment or configuration, and get it there, where any program of your account can read it while the chat runs. So does Claude Code in a folder that gives it settings of its own with `--settings`. A benchmark run never gets the key: it gets a token that only the benchmark's proxy takes, and the proxy puts the key in. Only the app reads the Keychain: the launcher that starts a harness asks the app, which answers only a process in one of its own chats on the endpoint, so a chat in Terminal starts without the key.
- The Harness Benchmark runs harnesses only when you press **Start**. Each run works in a copy of a task in `~/Library/Caches/Shellstar/Benchmark`, in a macOS sandbox that allows no network connection but to the benchmark's proxy on this Mac, which passes on only requests for a model's reply, to the engine on this Mac. Results stay in `~/.config/shellstar/benchmark`, readable by you alone, and leave the Mac only when you export one and send it yourself. A task you keep from a chat is a copy of the project's code in `~/Library/Application Support/Shellstar/Benchmark`, readable by you alone, until you delete it. Nothing of a benchmark goes anywhere but to the engine.
- What Claude Code, its tools and your project scripts connect to is up to them.
