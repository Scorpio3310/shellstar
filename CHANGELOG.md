# Changelog

## 1.0.4

### New

- **An agent reads a long page as it scrolls.** The reply to a scroll has the text that came into view, each part once, so the agent need not look at the page again after every screen. It can also go on to the end of a page, or until some words show, in one step: screen by screen before your eyes, with what the page loads on the way, and **Take Over** stops it at once.
- **The agent waits less for its own pointer.** Where nobody can see the page, as behind another window or on another desktop, the pointer is there at once, and from field to field in a form it takes half the time. While you watch, it glides to each click as before.
- **The Software Update window shows at a glance what is new.** Each change is a row that opens with a click, all that was mended is one, and Aster greets every version in its own way. Versions that came out between yours and the new one are named too.
- **Tables in the Chat view are easier to read.** Each has a frame, its header small and grey, and a line between rows; columns are as wide as their words need, a cell of several lines has more room round it, and code looks as in the text. Select across cells and copy them into a spreadsheet or a letter as a table, or take the whole one with **Copy Table** at its corner. ⌘F finds words in tables too, and a table that is too wide goes sideways.
- **An agent can point, double-click and right-click in a page.** What shows only under the pointer, as a menu or a row's buttons, was out of its reach. A right click opens the page's own menu and none of macOS's.
- **An agent fills in more of a form in one step:** lists the page draws itself, radio buttons, lists where several may be chosen, and a field that waits for another, as a region does for its country. A date goes in as people write it, or the agent is told which form the field wants. At the end each field is looked at once more: one that keeps only its own suggestions gets the one with the same text, also when it is the last or filled alone, and of any that did not keep what it was given the agent is told.
- **One button for the pane beside the chat.** The globe and the arrows are gone from the bar. A button at its end, as the sidebar has one, opens the pane where you left it (⌃⌘I), and **Browser | Network | Agents** stand over the pane itself, the last in a chat that has agents.
- **See what an agent does.** Click an agent in the frame, and it opens beside the chat on a page of its own: its task, what it says, its steps, the running command with its output, and its report. Go from one to the next with the arrows, and end the one in view with **Stop** where the harness can. Agents that are through can be opened too, also after a quit. For Claude Code, Codex, Mistral Vibe, OpenCode and Copilot CLI.
- **An agent hears what its step really did in a page.** A button that turns the page dark or sends an order changes no text, so the agent was told that nothing had changed. Now it hears what looks different, what was sent and why a form wasn't, and after the third click that changes nothing it is told to stop and look for the reason.
- **A chat that goes in circles says so once,** over the composer: what repeats, how often, and **Ask Why**, which the model reads after the step under way. The note goes by itself once the model has moved on.
- **Claude Code's chats no longer go unnoticed.** Claude Code deletes a chat 30 days after its last use. A week before the first one goes, the project's page says which and when, also where one project's settings delete sooner in all of them, and **Keep Chats…** shows the one line it adds to Claude Code's own settings to keep them for ten years. Nothing is written before you press it. **Settings › Chats** has it too.
- **Say something while it works, and it is read on the way.** While a turn runs, **Return** adds your message to it: the model reads it after the step under way and goes on with its task. Until now it waited until everything was finished, on a local model for half an hour. The message says when it is read, "Read after this step", and a click there has the other time, **When It Finishes**, and **Stop This Step and Send**, which says what it ends. In every harness, and the engine doesn't read the conversation again for it. For the model a line goes along, so that a small one doesn't take a question for the end of its task: it is under your message, at "Read while it worked".
- **What fills the context, in every harness, also while it works.** Click **Context** in the status bar: the system prompt and tools, your messages, the replies, the model's thinking, the tool calls and what they brought back. It was there for Claude Code and Codex alone, and in the Chat view it was gone during a turn. Claude Code's own count now stays while the turn works, and the messages grow by what comes. Codex has the parts its records say. For the other harnesses they are the app's estimate, marked **≈ Estimate**, and always add up to the harness's own total.
- **A slow turn says why, where Shellstar knows.** "1 min 48 s went to reading the chat again, after the effort changed" stands beside the turn's time, or that the model was loaded, the conversation compacted, or that it waited for another chat. Only from a minute on, and never as a guess.
- **What a chat costs before your first word.** The context popover says how much the harness, your instructions and Shellstar send first, and how long the model takes to read it.
- **The line over the composer counts files in repositories inside the project too,** as in a folder that holds several of your projects, or in a worktree: "6 files changed in this chat", and beside it "2 outside the project". Until now such a repository was one word, "not copied", however much a command had changed there. Your repositories are only read for it.
- **Review shows the files by where they are:** the project's own, each repository's, and those outside. It takes back files in the repositories as well. What Undo leaves, the turn's card says.
- **What a command changed outside the project counts too,** by its name, in every harness: a file that the command names, or one in a folder that it names or runs in. What may as well be another program's work stands apart, under **May Be by This Chat**, and in no number. Shellstar looks nowhere else: the guide says what it asks macOS.
- **Answer a line in Review.** Click it, write what you think, and the note goes with your next message: the agent gets the file, the line and your words. As many notes as you like, also on several lines at once and on lines that were removed. If the file changes before the message goes, the note has the line’s new number, or none where it isn’t sure.
- **"At least 6 files"** stands there where something is known to be missing, such as while a program that a turn started still runs, or when macOS didn't tell of every change outside the project. Point at it for the reason. "edits only" and "not copied" are gone.
- **A new Mac without a model gets a suggestion.** The welcome page names one that fits its memory, with its maker, its size and the month it was suggested, and **Get It…** says how oMLX or Ollama gets it. Nothing is downloaded until you start it there.
- **⌘K takes you anywhere.** Type a few letters of a project, a chat or a command and press Return. It finds earlier chats of all your projects too, and with nothing typed it brings you back to where you were. The model list is now at ⇧⌥⌘K, and ⌥⌘K still opens the model's panel.
- **Order among old chats.** Right-click an earlier chat to rename it, pin it or hide it. The harness's own files stay as they are. **Show All** can list every project, by day and month.
- **Change a site in Your Sites without removing it.** Click ⋯ beside it, or right-click it: block or allow it, give it another address, or make it the whole project's. Names of your own Mac, such as `shop.test`, can be in the list too.
- **Keep a good message and use it again.** Right-click it, choose **Keep as a Prompt…** and give it a name. `/name` then writes its words into the field of any chat, whatever the harness, for you to change and send: nothing goes by itself. Write `___` where something is to be filled in. Each one is a text file of yours.
- **Go On Without Me…** lets the chat you have open work on while you're away. One sheet says what it goes on with, whether it may work in its folder without asking, and when it stops. The Mac stays awake, it waits for an engine that goes away, questions wait for you, and a line in the chat says afterwards how long it was on its own and why it stopped.

### Mended

- **Full screen no longer takes a whole processor core.** With a chat in front, the bar over it was laid out again without end, on macOS 26 and 27, for as long as the window was in full screen.
- **In full screen on macOS 26 the bar takes the first click.** After a click into the chat, Chat | Terminal and the buttons beside it needed two.
- **What an agent presses in the browser stays in the page.** A key of its could reach Shellstar itself: it could turn down a question in your name, or stop the agent for two minutes. Now its keys end in the page, and only yours reach the app.
- **Steps an agent takes in one go are done in the order it wrote them.** Sent together they could reach the page in any order, the button before the fields. Now one waits for the other, and after one that fails the rest of them stays undone, and the agent is told. Claude Code, Codex, Mistral Vibe and Qwen Code send them one at a time: there the app goes by how soon the next one follows, and when in doubt it is done. Copilot CLI mixes such steps itself before it sends them: there their order is not certain, and none is held back.
- **An agent no longer opens a menu over your windows.** A list to choose from in a page is a menu of macOS's, which stayed open until you closed it. Now the agent is told how to choose in it without one.
- **Stop ends Mistral Vibe's subagents on a slow model too.** When an agent waited for the model's first answer for more than about five seconds, as it often does with a model on your Mac, the chat took it for finished: it said done while the agents worked on, **Stop** left them running with their commands, and their changes were missing in **Undo**. Now the chat is at work until they are through, and Stop ends them. An agent that waits says "Waiting for the model", and for how long, where it said "Starting" or "How it gets on is not known here".
- **A Mistral Vibe agent that asks you says so.** Its row went on saying "Running" while it waited for your answer. Now it says "Waiting for you", and the question says which agent asks.
- **An agent finds what a list in a page has scrolled past.** Where a part of the page scrolls by itself, all above its edge was gone for the agent, and a scroll there jumped over rows. Now it finds them, scrolls by what is in view and knows when it is at the end. A frame with a scrollbar of its own is such a part too.
- **Words you can't see on a page are marked for the agent.** A page can speak to a model behind your back, in text that is see-through, cut away or moved off the page. The agent read it like any other. Now it is told that such text isn't visible.
- **The app could fall over on macOS 26 when a browser tab was closed while its page was still moving.** Now the page comes to rest first.
- **What an agent types stands in the page as it wrote it.** macOS made curly quotes and long dashes of it, which breaks code. And text added to a field goes to its end, no longer into the middle. Your own typing is as before.
- **A click of the agent's meets what it is for, also when the page moves.** A row that is taller under the pointer, as one that shows its buttons there, gives way when the pointer leaves it. The next click, on something below, could go past it, and the agent was told that it had clicked. Where a click can't reach it, nothing is clicked in its place, and the agent hears that.
- **A page's Copy button leaves your clipboard alone when the agent presses it.** The agent reads the text in place of that. Only in a frame of another site does the page still copy as ever.
- **A click that opens a new tab tells the agent what is there,** and an address with a port no browser opens, such as 6000, says so and no longer shows an empty page, also when a link leads there.
- **Pi asks about a step in the browser as every other harness does.** Over a click stood "Fetch this page?". Now it is "Allow this?", with what the step does under it.
- **In Copilot CLI you see what a command prints while it runs.** Until now it came once the command had ended.
- **A Mistral Vibe chat that you open again has the model's thoughts,** as it had them live.
- **What Copilot CLI's agents say is no longer mixed into the chat.** Their words, thoughts and commands stood among the main reply's as if it had said them. Now each agent has its row in the frame, with what it does and its report, and a question says which agent asks.
- **An agent's words are no longer taken for the reply.** When an agent wrote the same words again and again, the chat said "The reply is repeating itself. Stop the turn", though the reply was fine.
- **Agents are named by what they do.** An agent whose prompt began with "You are a careful reviewer" was named by that. Now its row has the sentence that says what to do, and with Mistral Vibe also the name the model gave the agent.
- **Run Later no longer ends a task that runs its tests after each edit.** It took them for a circle.
- **A to-do list a harness doesn't take is one quiet line in plain words,** and the plan shows it all the same.
- **A message sent now no longer ends Mistral Vibe's subagents.** With **Send Now** while they worked they were all stopped, and Vibe was started again. Now Vibe reads the message beside them.
- **A message sent now no longer costs the step that runs,** without a word. In all harnesses but Claude Code and Codex the turn was stopped for it, and a small model then often forgot what it was doing.
- **A Copilot chat that is opened again has no empty messages.** In Autopilot Copilot tells itself to go on, and each time stood there as an empty message of yours after a new start.
- **Compact is one line in the chat, in every harness of the Chat view that has it.** Mistral Vibe, Qwen Code, Oh My Pi, Goose, Copilot CLI and Pi showed the command as if you had written it, and some a tool that seemed to have stopped. The figure from before goes with it, and the popover says that it is counted again with your next message.
- **What subagents edited stays in the lists.** Files outside the project, in a repository inside it or ignored by git were gone from them after a visit to the terminal or a quit.
- **`.env` and files over 20 MB count as changed files,** by their names. Their lines aren't shown, and nothing of them is copied.
- **What a program changes after its turn is over is no longer lost.** Review names it apart, as it may be your own work.
- **In a large folder your own changes no longer count as the chat's** when a message went before the folder was looked through.
- A repository inside the project with more than 20,000 files isn't said to have changed when nothing in it did.
- Review says how many files that git ignores changed, and in which folders.
- A large file that an agent rewrites at every step no longer fills the disk with copies for Undo while the turn runs.
- **Stop says at once that it was heard.** While a harness ended what ran, above all its agents, the chat went on as if nothing had been pressed, with its clocks running, for up to half a minute. Now it says **Stopping**, and its times stand still.
- **A command in OpenCode keeps its line.** One described as "Open the ledger" was shown as "Read" once it had ended.
- **The time beside a running command is its own.** It was the turn's, and counted how long you took to allow the command.
- **A command you never allowed no longer reads as one that ran.** After a quit with its question open the chat said "Ran … Stopped". Now it says "Not run".
- **A step that Stop ended reads "Stopped",** not "Failed" in red, also where its harness says so only after the turn is over, and after a new start. So does a command that ran in Claude Code when you quit Shellstar.
- **A Codex turn that took in a message stays one turn after a new start.** It read "Stopped" before each such message, though nothing was stopped, with the wrong time, and sometimes had its reply twice.
- **Out of full screen the window is as wide as before.** One that had grown for the browser beside a chat came back narrow, with the sidebar hidden.
- **The folded line of a turn counts the steps that failed as the rows under it do.** Five of six failed in the browser, and it said one. There a step now counts as put right only by the same one on the same element, and a command only by a later one of the same program: `npm test` by `npm test`, not by an `ls`.
- **Under "3 steps failed" stands why,** also in the browser: it was the last line of the page's list.
- **The match chosen with ⌘F can be seen where text was selected.** The selection hid it.
- A bar in a table's cell, as in `a \| b`, no longer cuts the cell in two, `<br>` breaks its line, and `:-:` sets a column to the middle.
- A name you gave a chat with `/rename` stays when it is closed, in every harness.
- How long ago a chat was used goes on while the project's page is open. It stood still until something else changed.
- **Show All** no longer says "Running" of an open chat that rests. The project's page, Show All and Go To… have the same words for what a chat does and for how long ago it was used.
- Shellstar remembers 200 folders, no longer 15, and **Show All** has the chats in a project's worktrees too.
- **With Block Internet on, only the model's own requests reach the model's server.** Until now a chat could reach the internet through it, as oMLX and Ollama have the internet themselves: Claude Code's web search did, and a command could. If you use Block Internet, please update. In a blocked chat that search is off now, and its agent is told why. In any other chat each search is a row on the Network page. OpenClaw can't be held like that: Block Internet can't be switched on there any more, and a chat of it that had it on starts only once you turn it off.
- **The Network page says what is so.** "Nothing has left this Mac" stood there while the browser beside the chat was on the internet: now its sites are rows of their own, with **Block…**. An allowed site that you switched off in a Codex chat could still be reached, and now it can't. And switching an allowed site off, in any chat, takes only the permission back. Sites that this blocked before 1.0.4 stay blocked until you allow or remove them.
- **The Network page keeps to who it was.** What a harness fetched by itself, such as Codex its plugins from github.com, could be put down to a command that ran a minute later. Now a row keeps the name it has from its own processes, and a site reached for two reasons has two rows. **Block** at a row that begins with www. blocks the whole site, as it does when you type it. After **Unblock** the row says that the site is let through, and a site blocked with the one above it says so. The headline no longer counts a site that the list under it doesn’t show yet.
- **A copy of Shellstar that you built yourself no longer has macOS ask about the Keychain at every start of a chat.** The menu in Terminal and the app's helper now ask nothing. What another copy wrote there they leave alone, and the menu says that it can't be read.
- **The cache's share and the reading speed under a reply were wrong at times:** the share on oMLX in harnesses that don't count it themselves, where it could say 150%, and the speed after the model had to load or the conversation was compacted.
- **A right-click on the words of your message opens its menu,** with Copy Message and Edit Message above macOS's own items. Until now it was macOS's alone.
- **Return on a `/` name that no command has ran another one,** if that had the same letters somewhere in its name. Now it takes only a command that begins with what you typed. The arrows choose any other.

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
