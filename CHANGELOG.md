# Changelog

## 1.0.10

### Mended

- **Mistral Vibe uses the whole context window.** With a window of a million tokens it compacted the chat at 256K, though the status bar said **1M**. Now it goes on to about 988K, and with 256K to about 202K. On oMLX a small window isn't compacted at half any more either. If you want it earlier, choose a shorter **Context Window** for the model on Splash.
- **The context popover says where Mistral Vibe compacts**, as it does for Claude Code.

## 1.0.9

### New

- **Your first message is in the chat at once.** It stands in the conversation from Return on, and the line under it says what goes on: “Starting Mistral Vibe · 0:03”. The window no longer jumps while the harness starts. If it doesn't start, your message stays, with a card that says why, **Try Again** and **Edit**.
- **Splash is an engine of its own.** It stands beside oMLX and Ollama. Choose one of its models and Shellstar starts it, switches to another when you do, and ends it when you quit. It also takes the models it knows from oMLX's folder. If the memory doesn't hold it beside what oMLX or Ollama have loaded, you are asked first. [Splash](https://github.com/incoai/splash) itself has to be installed, and needs an M3 or later.
- **Models for Splash.** **Get a Model…** has what Splash suggests for your Mac, with its size and how far the download is. A right-click deletes one, or chooses its context window: automatic, 128K, 256K or all of it.
- **Your Own can be a whole theme.** **Edit as JSON…** opens a file with everything about a chat's look: fonts, sizes and weights for title, headings, words and code, spacing, the width of the column, and every colour, for light and dark. What you save shows at once. Keep several themes, and import one that somebody sends you.
- **Settings › Status Bar says which engine tells what**, and what there is with yours.

### Mended

- **A chat on its own no longer says Done when it isn't.** If a local model's last tool call was only written as text, nothing ran, and **Go On Without Me** and **Run Later** took the task for finished. Now the model is told once and goes on. The same goes for one that goes in circles or has its reply cut off, and in the morning the chat says so.
- **A quit while a harness starts keeps your first message**, in every harness. After the next start it waits in its chat.
- **The first message after the app's start goes out sooner.** It waited about two seconds for the test of **Block Internet**, which now runs while you write.
- **A new context window reaches an open chat.** When Splash comes back with another one, the harness is started again with it before your next message. Until then the status bar shows the one the chat has.
- **Mistral Vibe compacts later in a small window**, at three quarters of it instead of half.
- **The Settings window has one width.** Only its height changes.
- **Closing a Hermes Agent chat** ends the command it was running.
- **Paper's code is easier to read in diffs**, and in right-to-left text Marker's ground and the line under links are where they belong.

## 1.0.8

### New

- **More ways to read a reply.** Beside Plain and Colour there are three more styles for the model's words: **Marker**, with violet behind the bold words that begin a point, as from a highlighter; **Ink**, where weight, lines and frames do it instead of colour; and **Paper**, a warm page with brown inks, as in a book.
- **Your own colours.** **Your Own** takes the colours you choose for headings, code, marks and links, for light and dark apart. It says when one is hard to read, and mends it if you like.
- **Settings › Appearance.** All about how it looks is on one page now: light or dark, the style with a large preview, the text size, the terminal's font and Aster. It is in the place of Terminal.
- **First Steps in a window of their own.** They stand over the main window, always the same size, and it goes on showing your chat. They offer the new styles too. **Later**, the red button and **⌘W** close them, and the card in the sidebar goes on from there.

### Mended

- **Links have a line under them**, so that they stand out from the words around them in every style.
- **Find in a chat** shows the chosen match in a link in black on yellow too. In a dark window it could hardly be read.
- **The First Steps stay open** when you open a chat or a folder meanwhile.
- **A chat back from its terminal** no longer has **Done** on the button to the latest for a reply that you have seen.

## 1.0.7

### Mended

- **A chat that comes back from its terminal stays as it was.** It was read anew each time, and with every harness but Claude Code it then ran once more before your eyes, one step after the other. Now its turns are there at once, at the place where you were, and what you wrote in the terminal stands under them. The same goes for a harness that starts again, as with another model. How full the context is stays in the status bar too.
- **Aster is larger in the First Steps**, so that you see what it does.

## 1.0.6

### New

- **First Steps.** Somebody new chooses the harness, the model, chat or terminal, how it looks and what may go online, one step at a time, and sees it at once in a piece of the app beside it. **Help › First Steps…** opens them again.
- **Write before you open a folder.** A window without a project asks what you would like to do and has the field ready. **Chats**, where the chats without a project are, stands first in the sidebar, also before there are any, with **+** for a new one.
- **A simpler start page.** Under the field it says in words what a project's chats are given: which files they may change, whether they reach the internet, the instructions, the check after each turn and the launch options. A click changes the first two at once and opens the window of the others. **Project Settings…** is gone, and all that was in it is there.
- **One list of all models.** The models of oMLX, Ollama and your own endpoint stand in one list, those in memory first, with a search and with **Load** and **Unload** at each. The model's button says whether it is in memory, not loaded or loading.
- **The effort has a button of its own.** It is there before a chat begins, with Claude Code also for a local model it hasn't run with yet, and **Ultracode** is under it. **⌥⌘E** opens it.
- **Easier to read.** Replies have more room between their parts, and **Settings › Chats › Reading** has two styles with a preview: **Plain**, and **Colour** with headings and code in colour, as in a terminal.

### Mended

- **Lists stay together.** What goes on under a list's item, such as words, code or a table, stays in it. Numbered lists inside others keep their depth, and tasks have a box.
- **Find goes to the match.** In a long reply ⌘F went to its middle, and the match could stay out of sight.
- **An opened folder stays in the sidebar.** One without a chat was gone once you opened another folder or quit.
- **A load that fails says of which model**, and where you asked for it. When Claude Code could not edit a file, the chat says why.

## 1.0.5

### New

- **Stop one agent.** When one of several gets nowhere, **Stop** beside it ends that one, and the others and the chat go on. That was there in Claude Code and Codex, and is now in Mistral Vibe, OpenCode and Qwen Code too. In Mistral Vibe it ends before its next step. One that waits for your permission ends too, and what it asked is declined. When several ask at once and Mistral Vibe does not say whose question it is, it ends once that question is answered. Hermes Agent stops one when you ask it to. Copilot CLI, Goose and Oh My Pi have no way to stop one alone.
- **An agent in trouble says so.** From the third command in a row that failed or was refused, its row says "Its last 3 commands failed", so you see which one has lost its way.

### Mended

- **Agents in the background count as at work.** In Qwen Code, OpenCode 2 and Hermes Agent the chat was done as soon as its agents had begun, and there was nothing to stop them with. Now it waits for them, each has its row, and **Stop** ends them. Hermes Agent's work on in its gateway after a Stop, and the chat says so: ask it to stop them, and it does.

## 1.0.4

### New

- **Write while it works.** Press **Return** while a turn runs: the model reads your message after the step under way and goes on with its task. As long as it waits, a click on "Read after this step" lets you send it when the turn is over, or stop the step for it. In every harness of the Chat view.
- **Let it go on without you.** **Go On Without Me…**, in the menu under a chat's name, has the chat work on while you're away. One sheet says with what, whether it may work in its folder without asking, and when it stops. Questions wait for you, and a line in the chat says afterwards why it stopped.
- **Answer a line in Review.** Click a line and write what you think of it. The note goes with your next message, and the agent gets the file, the line and your words.
- **One button for the side pane.** The globe and the arrows are gone. The button at the end of the bar (⌃⌘I) opens the pane where you left it, with **Browser | Network** over it, and **Agents** in a chat that has some.
- **A page for each agent.** Click an agent in the chat to see its task, its steps, what its commands print and its report, also once it is through. For Claude Code, Codex, Mistral Vibe, OpenCode and Copilot CLI.
- **⌘K takes you anywhere.** Type a few letters of a project, a chat or a command and press **Return**; earlier chats of all your projects are found too. On a project's page and in **Show All**, a right-click renames, pins or hides one. The list of models is at ⇧⌥⌘K now.
- **More changed files are counted.** The line over the composer and Review now have the files of repositories inside the project, and what a command changed outside it, by name. Where something is known to be missing, "At least 6 files" stands there, with the reason.
- **Keep a message as a prompt.** Right-click a good one and choose **Keep as a Prompt…** Then `/name` writes its words into the field, whatever the harness, for you to change and send.
- **Keep Claude Code's old chats.** Claude Code deletes a chat 30 days after its last use. A week before the first one goes the project's page says so, and **Keep Chats…** adds the line to Claude Code's settings that keeps them for ten years.
- **The agent does more in pages.** It points, double-clicks and right-clicks, fills in more kinds of fields in one step, and reads a long page as it scrolls. It hears what each step really changed, and after the third click that does nothing it is told to stop and look for the reason.
- **What fills the context.** Click **Context** in the status bar, now in every harness of the Chat view and also while it works: what was there before your first word, your messages, the replies, the thinking and the tool calls. What the harness doesn't count itself is marked **≈ Estimate**.
- **A slow turn says why.** "1 min 48 s went to reading the chat again, after the effort changed" stands beside the turn's time, or that the model was loaded, or that it waited for another chat. Only from a minute on, and only where Shellstar knows.
- **One notice for a stuck chat.** When a chat goes in circles, one line over the composer says what repeats and how often, with **Ask Why**, which the model reads after the step under way. It works in every harness of the Chat view, and notices a button that does nothing and a form that is refused again and again for the same reason.
- **Tables are easier to read.** Each has a frame, and columns as wide as their words. Select cells, or click **Copy Table**, and paste them into a spreadsheet or a letter as a table.

### Mended

- **With Block Internet on, a chat could still reach the internet through the model's server.** oMLX and Ollama have the internet themselves: Claude Code's web search went out that way, and a command could too. If you use Block Internet, please update. Now such a chat gets only the model's own requests through to that server, and Claude Code's web search is off in it. The same goes for the web search of a Codex chat that is kept to its folder. A Hermes Agent chat that had Block Internet on before this version can't go on with it: start a new one. OpenClaw can't be held like that, so its chats don't start with Block Internet on. The guide says what stays open, such as a proxy that already runs on your Mac.
- **The Network page misses less.** "Nothing has left this Mac" could stand there while the browser beside the chat was on the internet, after a web search by the model's server, in a chat with thousands of connections, or in one opened again after a quit. What a harness fetched by itself is no longer put down to a command that ran later. **Network History** no longer lists sites that were stopped or never answered, and **Clear…** no longer loses what open chats reach afterwards.
- **A site you switch off is off.** In a Codex chat an allowed site could still be reached after that. In any chat, switching an allowed site off now only takes the permission back, and one that this blocked before stays blocked until you allow or remove it. **⋯** beside a site changes its address or makes it the whole project's.
- **⌘Return on a plan starts it in the mode you picked.** When you had changed the mode beside **Start**, it could still start in the one that stood there first, such as Accept Edits. The button was right. And when Claude Code asks to start without having sent a plan, the card says so: it showed an empty plan with **Start**.
- **Full screen no longer takes a whole processor core.** On macOS 26 the bar also takes the first click there, and out of full screen the window is as wide as before. A very long block of code no longer holds the window up while it is written.
- **The app could crash on macOS 26** when a browser tab was closed while its page was still moving.
- **What an agent presses in the browser stays in the page.** A key of its could answer a question in your name, or stop the agent. It also opens no menu over your windows any more, and what it types gets no curly quotes. A page's Copy button leaves your clipboard alone when the agent presses it, except in a frame of another site. And the agent no longer reads a password that you made visible with the eye beside its field.
- **Stop ends Mistral Vibe's subagents on a slow model too.** When the model took more than about five seconds to begin, the chat said that it was done while they worked on, and their changes were missing in **Undo**. An agent that waits for the model or for you now says so.
- **A message you send meanwhile no longer stops the turn.** **Send Now** did that in every harness but Claude Code and Codex, and it ended Mistral Vibe's subagents too.
- **The changed files are right more often.** What subagents edited stays in the lists after a quit, and `.env` and files over 20 MB count by name. In a large folder what you changed before a message is no longer taken for the chat's. While a turn runs **Review** takes nothing back, as that counted as the turn's own change. And a large file that is written anew at every step no longer fills the disk with copies for **Undo**.
- **Steps an agent takes in one go are done in their order.** The button could be pressed before the fields were filled in. After a step that fails the rest is left undone, as far as the app can tell that they belong together. Copilot CLI mixes such steps itself: there neither is certain.
- **An agent's click meets what it is for,** also when the page moves under it or is busy, and where it can't the agent is told. When you took over the browser just as it clicked, it could believe that it hadn't, and click again. It finds what a list has scrolled past, reads prices that a page keeps from screen readers, hears what a new tab shows, and waits less for its own pointer.
- **Words you can't see on a page are marked for the agent.** A page could speak to the model behind your back in see-through or hidden text, and the agent read it like any other. Now it is told where Shellstar can tell.
- **Stop says at once that it was heard,** with **Stopping** until all has ended. A step that you stopped reads "Stopped" and no longer "Failed", and a command that you never allowed reads "Not run", also after a quit.
- **Run Later no longer ends a task that runs its tests after each edit.** Several agents that each take the same step once no longer count as going in circles either, nor do several edits refused at once, and a failing test may be tried five times when something is changed in between. **Stop the List** no longer cancels the start you set for later.
- **Copilot CLI's agents have rows of their own.** Their words, thoughts and commands were mixed into the reply. You also see what a command prints while it runs, and a chat in Autopilot has no empty messages when it is opened again.
- **Agents are named by what they do,** and not by "You are a careful reviewer". And when one of them repeats its words, the chat no longer says that the reply does.
- **A chat that you open again is as it was.** A Codex turn that took in a message read "Stopped", and sometimes had its reply twice. A Mistral Vibe chat had lost the model's thoughts.
- **Compact is one line in the chat.** Six harnesses showed the command as if you had written it.
- **The rows of steps say what is so.** The folded line counts the steps that failed as the rows under it do, and "3 steps failed" has the reason, also in the browser. A command in OpenCode keeps its line, the time beside a running command is its own, and Pi asks "Allow this?" about a click, no longer "Fetch this page?".
- **The cache's share and the reading speed under a reply were wrong at times,** such as 150% on oMLX, or a speed that counted the loading of the model. With two chats on one oMLX model they could be the other chat's.
- **Keys and clicks in the chat.** A right-click on the words of your message opens its menu. **Return** on a `/` name takes only a command that begins with it. The match of ⌘F can be seen where text is selected.
- **Lists of chats are up to date.** A name you gave with `/rename` stays in every harness, how long ago a chat was used goes on counting, and **Show All** no longer says "Running" of a chat that rests. It has the chats of a project's worktrees too, and Shellstar remembers 200 folders, no longer 15. Chats of a project on a disk that is away stay in the list, and what you had written in one and not sent is there again once the disk is. **Close Chat** asks before such words are lost.
- **A copy of Shellstar that you built yourself** no longer has macOS ask about the Keychain at every start of a chat.
- **A new Mac isn't left without a model.** The welcome page suggests one that fits its memory and says how oMLX or Ollama gets it. It is chosen by published results and people's reports, and nothing is downloaded until you start it there.
- **The Software Update window** has a row for each change, which opens with a click, and names the versions between yours and the new one.

## 1.0.3

### New

- **The agent's steps take one line,** in every harness. Between two texts all that went well is one, "Read 2 files, added 4 files, ran a command · 1 min 25 s +480", changes to files and other servers' tools too. It counts on while the agent works, and a click opens it to every step. What failed has its own row with the last line it printed, several are one row, and no output opens by itself.
- **What the agent does now is said once,** at the foot of the turn: the step's icon, its words under a soft light, and the turn's time. A click shows what a command prints as it runs.
- **Commands read as what they do.** The way into the project's folder is left out, and a step in the browser that the agent takes by a command says "Clicked Checkout". The opened step has the whole command. ⌘F finds the words of the steps too.
- **You see what each agent does.** Where Claude Code, Codex, Mistral Vibe or OpenCode set agents to work, one frame in the chat has them all: "2 agents at work, 1 waiting for you, 1 done", and each with its task, what it does now and its time. One that asks you or failed is always in view, and **Stop** ends one alone, or all of them, where the harness can. Once they are through it is one line, "3 agents done · 1 min 12 s", which opens to what each came back with.
- **Aster, a small star over the composer, shows what the chat is doing:** thinking, reading, editing, running a command, waiting for you or done, with a smaller star for each subagent at work. To hide it, right-click it and choose **Hide Aster**, or switch it off in **Settings › Chats**, under **Aster**, where you can also leave out the small ones or have it stand still.

### Mended

- **A chat goes on on its own engine.** In a project with another one, a chat went to that one when you resumed it in the terminal or switched **Chat | Terminal**, and its conversation could leave your Mac with that. Now it stays on its engine by every way, also after a quit and from the list of earlier chats. If that engine is off, the window says so, and before a chat goes on at a computer where it hasn't been, you are asked. One from an earlier version asks once, as nothing says where it ran.
- **A custom endpoint's key goes only to the address it belongs to.**
- **Stop in a Codex chat ends its subagents too.** Until now it ended only the main turn: the chat said Stopped, and the subagents went on, ran more commands and changed files. If you use Codex with subagents, please update. Now Stop ends every one of them, those they started and what they run, and the chat says Stopped only once nothing runs any more. What can't be ended is named.
- **A Codex chat is at work until its subagents are,** as with Claude Code. It said Done while they worked on. Now it says how many work, other chats wait their turn, a finished one has its report in its row, one that failed says why, **Stop** beside one ends that one, and what they changed is in the turn's changes and in **Undo**.
- **Stop in a Mistral Vibe chat ends its subagents too.** They worked on after Stop, for minutes, and their questions came up under a turn that was over. Now they end with it, which takes a few seconds, as Vibe is started again on the same conversation. The chat is at work until they are through, and each has its report.
- **What you ended in a Mistral Vibe chat stays ended.** Work that closing the chat, quitting the app or **Stop** had ended went on by itself as soon as the chat was opened again: Vibe asked the model again, its subagents too, and your new message waited behind that. Now it is ended for good before the chat opens, which takes a second or two where something was at work. In Vibe's own terminal it still goes on, as Vibe does it there: it says so, and Esc stops it.
- **What you ended in a Goose chat doesn't run again.** When you closed a chat or quit the app while Goose ran a command, Goose went on with it later: in its mode without questions it ran the command again with your next message, and else it asked the model about it as soon as the chat was opened. Now it is told to cancel first. After a crash or a power cut it still goes on.
- **Subagents in OpenCode no longer stand still for ever.** OpenCode 1 doesn't pass a subagent's question on, so one that wanted to run a command or edit a file waited until you pressed Stop. Now such a step is refused, the subagent says in its report what is left to do, and the main agent does it and asks you.
- **After Stop, Claude Code's own notes no longer look like yours.** With agents at work, the message after a Stop brought a second bubble with raw text, "<task-notification>…", as if you had written it. And a message of yours that begins with a tag, such as pasted HTML, is there after a new start too.
- **Esc on a question denies it and no more.** With the keyboard in the composer it ended the whole turn, though **Deny** has the key. And a command that waited for you as you pressed **Stop** reads "Not run", no longer "Ran".
- **The line over the composer counts everything the chat has changed.** It had only the turn that ran, and of that only the harness's own edits. Now it says "9 files changed in this chat": every turn since the chat began, with new, deleted and moved files, also those a command made, as many as Review has. It is there after a turn too, and after a new start. A file that the chat made and deleted again no longer counts, there or in Review.
- **After a visit to the terminal, the turns before keep their files and Undo.** When a harness goes on with a conversation, all but Claude Code say its turns again, and on a busy Mac or in a long chat the app stopped listening too early: the cards of the last turns had only the harness's own edits and no **Undo**, until your next message.
- **A chat you come back to still knows what its harness edited.** After a quit, all harnesses but Claude Code, Codex and Pi had such files as "By a command it ran, or by you meanwhile", and a file outside the project was missing in Review, until your next message.
- **The project's page counts every file a chat changed,** as Review does, and no longer only the harness's own edits.
- **Commit…** is there after **Stop** too. It said that everything was committed, with new changes in the folder.
- With its engine off, a chat says so and no longer "Start it now? no", a question that nobody could answer there.
- **The buttons of a question stay whole in a narrow chat.** Beside an open pane **Allow Once** could be cut to "Al…", and **Deny** stood alone under the others. Now the long answer has a line of its own, with **Deny** and **Allow Once** under it.
- **The mark of a chat at work costs the Mac much less.** For the small green dot in the sidebar macOS drew the window anew at every frame, for as long as an agent worked and also with the sidebar closed. It breathes as before, in small steps, and rests where nobody can see it and in Low Power Mode.

## 1.0.2

### Mended

- **A page beside a chat with Block Internet says what it is without,** such as a web font, for as long as it is open. Until now the line came only once in a chat. **Allow…** in the line lets the site through for the browser alone, and the page loads again with it.

## 1.0.1

### New

- **One page to begin a chat.** A click on a project, its **+** and **New Chat** all bring "New chat in" the project, with the field in the middle of the window. There are no empty chats in the sidebar any more: a chat has its row from its first message on.
- **Harness, model and mode are three buttons** in the field, the same on a project's page and in every chat. The model says which engine it runs on, and its panel has the engines, their models with what each can do in words, the effort and Ultracode. An effort you chose yourself stands on the button after the model's name.
- **A chat can go on on another engine.** Choose the engine and a model in the model's panel: the harness starts again there, and the conversation goes on.
- **Choose where a chat works, under the field.** This folder, a new worktree, or one that is there, each with the chat in it. A new worktree is named after your message and made only when you send it. **Change Branch** and **Commit…** are there too.
- **Chats that say more.** On a project's page each chat has a second line: what it asks, what it does now, or the last thing said.
- **Allow single sites with Block Internet on.** Click **Allow…** at a site the chat was kept from, or use **Add Site…**: for this chat, or always in its project. It counts at once. The app tries the site first and tells you when its provider would let other sites through with it.
- **Your own local names just work.** With Block Internet on, a chat reaches `shop.test` and the like: the names in your `/etc/hosts`, and those of Laravel Valet, Herd or your own `dnsmasq`. The browser beside the chat opens them over http too.
- **A clearer Network page.** Each part has a card of its own, a stopped site is allowed right in its row, and a row says who asked, such as Claude Code renewing its sign-in or a plugin's MCP server.
- **Answer a question in your own words.** While a card waits, what you write in the composer answers it, and **Send Now** on a queued message does too. No need to press Skip first.
- **Ultracode for Claude Code.** A switch in the model's panel has it split a big task among several agents by itself. It stays on for the chat, also when you change the effort, which turned it off before. On a Mac with one engine for all of them a workflow runs one to four agents at a time, by its memory.
- **The Harness Benchmark says what each set of tasks is for,** under its name. **Classic**, the tasks of earlier versions, is gone; results made with it stay.

### Mended

- **You decide what leaves this Mac.** A custom endpoint on another computer is used only with your own yes, which is now kept in the Keychain: you are asked once more after this update. A chat that has begun also asks before it moves to an engine that isn't on this Mac.
- **Block Internet holds in more cases.** If you use it, please update. Its record on this Mac is also safer: it is no longer lost when the app writes while the Mac is locked.
- **Slash commands answer at once,** also while a chat works: `/status`, `/context`, `/model`, `/effort`, `/usage` and `/cost`. `/compact` and `/clear`, where the harness has them in a chat, say that they wait for the end of the turn, and **Send Now** doesn't wait. All of them run at the first Return, and what you typed wins over what the pointer rests on.
- **Changes in This Chat** scrolls without stopping, and **Review** lists every file, also those a command changed, says why when it can't show one, and puts all of them back.
- **A chat is at work until its agents are.** Claude Code's subagents and workflows go on in the background after its reply, and the chat looked finished meanwhile. Now it says how many agents work and how many are done, other chats wait their turn, Stop ends them all, and Undo takes back what they changed.
- **After `/clear` a chat is idle.** Its row in the sidebar went on saying Working with nothing at work.
- **An approval stays in view** when an agent asks for many at once, and the bell and **Waiting for You** lead to it.
- **The newest chats come back.** With more than 24 open, a quit left out the newest ones instead of the oldest, and what you had written there but not sent.
- **Earlier messages are always there.** When you wrote in a long chat right after the start, they could stay out of view.
- **The browser types a text whole.** On a page that was busy, a long text typed by the chat could lose its end or go in twice, and the chat was told that all was well.
- **Undo** no longer writes over your own edit when two copies of Shellstar have the same project open.
- The context's bar fills when only the total is known, a message sent into a running Claude Code turn is there when you open the chat again, the last lines of a long chat stay above the composer when you open a pane, and the welcome page says when an engine doesn't answer.
- A program in a chat could end the app with a broken request.

## 1.0.0

Shellstar is a Mac app for coding agents on a model of your own. It starts Claude Code, Codex, OpenCode and eight more harnesses on oMLX, Ollama or your own server, and keeps every project and every chat in one native window. No API key, no bill per token, and your code is not sent to a cloud model. This is its first stable version.

### What it does

- **Any harness, any model.** Open a folder, write what you want done, and press Return. Each project remembers its engine, harness and model, and **Check Setup** (⇧⌘K) tests that they work together.
- **A chat you can read.** Steps fold into lines that say what each came to, approvals show the whole command or the edit's diff, and **Review** takes back what you don't want. ⌘J shows the same chat in its terminal.
- **Many chats at once.** The sidebar says which one works, asks you something, stopped or goes in circles, and a notification takes you there.
- **Made for local models.** You see a model load, read the prompt and write, how full its context is, how much memory it takes, and how busy the Mac is.
- **You see what goes online.** Beside each chat a page says whether anything leaves this Mac, who went where, and why. **Block Internet** keeps a harness and what it runs to this Mac.
- **A browser for the agent.** It opens your dev server beside the chat and clicks through it while you watch. You can take over at any time.
- **Which harness suits your model?** The **Harness Benchmark** (⇧⌘B) gives them the same tasks in a sandbox and compares what each solved, its time and its tokens.

### New since the last beta

- **The Chat view** for every harness but OpenClaw. New chats begin there, unless you choose the terminal in **Settings › Chats › Open New Chats In** or hold ⌥ as you start one. A Codex command that outlives its turn says **Still running**, with **Stop** beside it.
- **A project's page you write on.** The field for your next task is the first thing on it, with harness, model and engine in it.
- **A bar that says which chat this is** and where it works, and **Prompts Leave This Mac** or **Internet Blocked** while it is so. A globe and two arrows at its end open the browser and the network beside the chat.
- **Keep to This Folder.** A project's chats change files only there and can't read your keys or your other projects. Then you can let them work without asking.
- **Block single sites.** On a chat's Network page, or for every new chat of a project, with a switch for each. Not for Hermes Agent, OpenClaw and Codex. While Block Internet is on, **Local Network** lets a chat and its browser reach the devices on your network.
- **Undo a turn.** One click puts back the files a turn changed, also the ones its commands changed.
- **Check After Each Turn.** Your own command, such as `npm test`, says after each turn whether the project still works, and a failure can go back to the chat by itself.
- **Benchmark your own work.** Keep a turn as a task, and the benchmark says which harness and model solve it on your Mac.
- **Harness updates that don't break your chats.** When the Chat view can't follow a new version, the chat goes on in its terminal.
- **Commit, Merge Back and Remove Worktree** take a chat's work home, with a message the model drafts. Nothing is ever pushed.
- **Chats take turns** on one engine, as three at once are slow in all three, and **Run Later** works through a list overnight, each task in a worktree of its own.
- **Search Inside Chats** finds what was said, in the chats of every harness but OpenClaw, once you turn it on.
- **Chats without a project** (⌃⌘N), also with a shortcut from any app.
- **Instructions for a project,** once for every harness, and **what fills the context,** for Claude Code and Codex.

### Better than in the betas

- **Safer to say yes.** A command is there whole, and ⌘↩ allows a long one only at its end. A command with a key in it is never remembered. In the Chat view, nothing a project brings along runs before you trust its folder.
- **Block Internet holds in more places:** background downloads, web views, Hermes Agent's tools, OpenCode 2 in its terminal and the browser beside the chat. It stays with a chat after a quit, whatever a chat writes into the app's settings. It holds from the click on, and never stops a reply without asking. If you used it before this version, the app asks once about each older chat.
- **A browser for ten harnesses,** and quicker: a step is answered as soon as the page is ready. **Open in Default Browser** takes the page to your own.
- **Easier to read.** One quiet line for each step, one for a finished turn's work, signs in the sidebar only where something goes on, and a status bar in words.
- **Nothing gets lost.** What you write is there after a quit, Resume opens the right conversation, and moving a chat asks before it stops a reply.
- **A failure is said once,** in plain words, with the step that helps: "oMLX did not answer", and **Start oMLX**.
- **Quicker.** Long code and long conversations keep up with the model.
- **The same figures on every engine.** How fast the model writes, while it writes, with an ≈ where Shellstar counts it; what a server on this Mac really takes of its memory; and on Ollama, how much of a model runs on the CPU.
- **More engines work.** LM Studio loads a model with room enough for every harness, mlx-lm can be used, and Ollama's cloud models are never chosen for you. A project on Ollama starts while oMLX is off.
- **The benchmark** shows in a table where each model solves the tasks and where not, and says why a run failed. A slow model gets more time, and a **Hard** suite is there in preview.

### Good to know

- **Updating.** From beta 3 to beta 8, **Shellstar › Check for Updates…** installs this version. From beta 1, beta 2 or 0.6.1, download the disk image below and drag Shellstar to Applications. It takes nothing over from 0.6.1, and leaves that version's folder as it is. From now on your copy gets final versions only, unless you choose Beta in **Settings › About › Update Channel**. If you used Block Internet in a beta, the app asks about a chat from then, before it goes on, whether it was on: the betas didn't keep that.
- **Known limits.** Hermes Agent asks only before edits and commands it thinks dangerous. OpenClaw stays in its terminal and has no browser for agents, and neither of the two can be kept to a folder. A small model doesn't always take the browser by itself: say so in your task. A chat that opens in Terminal can't be kept off the internet or to its folder. [Block Internet](https://github.com/Scorpio3310/shellstar/blob/main/docs/guide.md#network) and [Keep to This Folder](https://github.com/Scorpio3310/shellstar/blob/main/docs/guide.md#keep-to-this-folder) leave some things open, and the guide says which.

[Every change since 0.6.1, in full](https://github.com/Scorpio3310/shellstar/blob/main/docs/history/1.0.0-betas.md) has the rest.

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
