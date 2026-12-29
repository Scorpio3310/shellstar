import AppKit
import SwiftUI
import Foundation

/// An engine that says what a check tells it to, for a task's chat in the window.
private actor LaterEngine: ChatEngine {
    nonisolated let harness = "claude"
    nonisolated let events: AsyncStream<ChatEvent>
    private let continuation: AsyncStream<ChatEvent>.Continuation
    private(set) var sent: [String] = []
    init() { (events, continuation) = AsyncStream.makeStream(of: ChatEvent.self) }
    func start(_ start: ChatStart) async throws { continuation.yield(.session(id: "later-1", model: start.model, permission: start.permission)) }
    func send(_ message: ChatUserMessage) async throws { sent.append(message.text) }
    func interrupt() async { continuation.yield(.turnEnded(.cancelled, usage: nil)) }
    func respond(to approval: String, with option: ChatApproval.Option) async throws {}
    func answer(_ question: String, with answers: [[String]]) async throws {}
    func setModel(_ model: String) async throws {}
    func setPermission(_ permission: ChatPermission) async throws {}
    func stop() async { say(.ended(error: nil)); continuation.finish() }
    func say(_ event: ChatEvent) { continuation.yield(event) }
    func die(_ why: String?) { say(.ended(error: why)); continuation.finish() }
}

/// Run Later in the window: how a task gets on the list, how its chat looks to it, who goes first on the engine, and a quit.
/// The harness is a stand-in, and nothing of the person's is read.
extension Tests {
    static func laterWindow(_ root: URL) async throws {
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        laterLine()
        let bench = try TerminalBench(root), picker = bench.picker, terminals = bench.terminals
        var awake: [Bool] = [], notices: [ChatNotice] = []
        picker.laterHold = { if awake.last != $0 { awake.append($0) } }
        terminals.effects.notify = { notices.append($0) }
        let folder = try bench.project("shop", "")
        var engine = LaterEngine()
        terminals.chatMode.engine = { _, _ in engine }

        // From a new chat's composer to the list.
        picker.choose(folder.path)
        picker.pickModel(large)
        await picker.settled()
        func open(_ quietly: Bool) -> OpenChat {
            engine = LaterEngine()
            return picker.openInChat(in: folder.path, model: large, tool: "claude", engine: picker.engine, switches: NetSwitches(), fence: Fence.Setting(.keepUnasked), quietly: quietly)
        }
        let new = open(false)
        guard let composer = new.conversation else { return check(false, "Run Later: a new chat has a composer") }
        check(!picker.canRunLater(new), "Run Later: with nothing written there is nothing to put on the list")
        composer.draft = "  Fix the sum \n"
        check(picker.canRunLater(new) && picker.enabled(.runLater), "A new chat's first message can go on it")
        picker.runLater(new)
        let task = picker.later.list.tasks.first
        check(task?.message == "Fix the sum" && task?.folder == folder.path && task?.model == large && task?.harness == "claude" && task?.engine == picker.engine.identity && composer.draft.isEmpty,
              "It is on the list with its project, harness, model and engine, and the composer is empty")
        check(picker.screen == .later, "The list shows itself the first time")
        check(LaterFile.read(bench.store.file(LaterFile.name)).list == picker.later.list, "and it is written down")
        picker.show(.projects)
        composer.draft = "And tidy up"
        picker.show(new)
        check(picker.enabled(.sendLater) && Command.sendLater.shortcut?.modifiers == [.command, .option], "Chat › Run Later (⌥⌘Return) does the same")
        picker.perform(.sendLater)
        check(picker.screen == .projects && picker.notice == "Added to Run Later, 2nd in the list.", "The next one says its place: \(picker.notice)")
        composer.draft = "Hello"
        try await composer.enter()
        await engine.say(.turnStarted(id: "t1"))
        _ = await until { composer.busy }
        composer.draft = "More"
        check(!picker.canRunLater(new), "A chat at work does not go on the list")
        await engine.say(.turnEnded(.endTurn, usage: nil))
        _ = await until { !composer.busy }
        check(!composer.busy && composer.draft == "More" && !picker.canRunLater(new) && !picker.enabled(.sendLater), "Nor does one that has begun, once it rests")
        picker.perform(.runLater)
        check(picker.screen == .later, "File › Run Later… shows it")
        picker.show(.projects)
        terminals.close(new)

        // A task's chat, as the list sees it.
        notices = []
        let chat = open(true), window = LaterWindowChat(picker, chat)
        check(terminals.shown !== chat && terminals.chats.contains { $0 === chat } && chat.unattended, "A task's chat is in the sidebar and not shown")
        check(chat.conversation?.permission == .inFolder, "It is in Don't Ask in This Folder: \(String(describing: chat.conversation?.permission))")
        _ = await until { chat.conversation?.running == true }
        check(window.sight().proof == .nothing && window.sight().doing == .resting(.init()), "Before its harness is proved to be kept nothing is, and no turn has begun: \(window.sight())")
        var kept = false
        let run = FenceRun(project: folder.path, also: [], harness: "claude")
        chat.fence = ChatFence(run, leader: { 2 }, keeps: { _, _ in kept })
        check(window.sight().proof == .nothing, "nor while its shell starts")
        _ = run.ask()
        kept = true
        check(window.sight().proof == .holds && window.sight().blocked, "It is once macOS says so for this run")
        kept = false
        check(window.sight().proof != .holds, "asked each time, and not remembered")
        kept = true
        check(await window.send("Fix the sum", []), "Its message goes")
        await engine.say(.turnStarted(id: "t1"))
        check(await until { window.sight().doing == .working } && !window.sight().person, "It works, and nobody wrote in it")
        await engine.say(.approval(id: "a1", ChatApproval(kind: .fetch, summary: "Fetch a page", options: [.once, .deny])))
        check(await until { window.sight().doing == .asking }, "A card that nobody has answered is a question: \(window.sight().doing)")
        check(notices.isEmpty && !chat.attention, "It calls nobody in the night: \(notices.map(\.body))")
        let told = await picker.tell(.server(picker.engine.identity))
        check(!told && notices.isEmpty, "nor does an engine that goes away under it")
        await engine.say(.turnEnded(.endTurn, usage: nil))
        let ended = await until { if case .resting(let rest) = window.sight().doing { rest.turn != nil && rest.stop == .endTurn } else { false } }
        check(ended, "A turn that ended is at rest: \(window.sight().doing)")
        check(window.session == "later-1", "The list knows its conversation")
        // One more try, as the app's word and not the person's.
        await engine.say(.turnStarted(id: "t2"))
        await engine.say(.text(id: "w1", "<tool_call>{\"name\": \"Bash\", \"arguments\": {\"command\": \"npm test\"}}</tool_call>"))
        await engine.say(.turnEnded(.endTurn, usage: nil))
        check(await until { if case .resting(let rest) = window.sight().doing { rest.unrun } else { false } }, "A call that stands in its reply as text is seen: \(window.sight().doing)")
        check(await window.tell(AloneSlip.unrunLine), "It is told")
        let sent = await engine.sent
        check(sent.last == AloneSlip.told(AloneSlip.unrunLine) && !window.sight().person && { if case .resting(let rest) = window.sight().doing { rest.turn == nil } else { true } }(), "in the app's words, and it waits for that turn: \(sent), \(window.sight())")
        await engine.say(.turnStarted(id: "t3"))
        await engine.say(.user(id: "u3", ChatUserMessage(text: sent.last ?? "")))
        check(await until { window.sight().told == [.unrun] && window.sight().doing == .working }, "The list sees that the model has it: \(window.sight().told)")
        await engine.say(.turnEnded(.endTurn, usage: nil))
        _ = await until { if case .resting(let rest) = window.sight().doing { rest.turn != nil } else { false } }
        chat.conversation?.sends += 1
        check(window.sight().person, "What the person sends makes it theirs")
        chat.conversation?.passes += 1
        check(!window.sight().person, "and Send Anyway does not")
        check(await window.end() && chat.conversation?.active == false && terminals.chats.contains { $0 === chat } && !chat.unattended, "Its program is ended, and the chat stays")
        terminals.close(chat)
        check(window.sight().doing == .gone, "One that was closed is gone")

        // A harness that goes by itself, with and without a turn.
        for (turn, why) in [(true, "the model runner has stopped"), (true, nil), (false, "the model runner has stopped")] as [(Bool, String?)] {
            let lost = open(true), seen = LaterWindowChat(picker, lost)
            _ = await until { lost.conversation?.running == true }
            _ = await seen.send("Go", [])
            if turn { await engine.say(.turnStarted(id: "t1")); _ = await until { seen.sight().doing == .working } }
            await engine.die(why)
            let failed = await until { if case .resting(let rest) = seen.sight().doing, case .error = rest.stop { rest.turn != nil } else { false } }
            check(failed, "A harness that went away \(turn ? "in its turn" : "before one")\(why == nil ? ", without a word," : "") is an error, and nothing the person stopped: \(seen.sight().doing)")
            terminals.close(lost)
        }

        // From the project's page, whose field holds a chat that is in no list yet.
        picker.select(Project(path: folder.path))
        picker.settleDraft()
        guard let page = picker.draft, let field = page.conversation else { return check(false, "The project's page has a field") }
        check(!picker.enabled(.sendLater), "With nothing written on the page there is nothing for the list")
        field.draft = "Write the changelog"
        check(picker.enabled(.sendLater), "What is written there can go on the list")
        picker.perform(.sendLater)
        check(picker.later.list.tasks.last?.message == "Write the changelog" && picker.later.list.tasks.last?.folder == folder.path && field.draft.isEmpty
              && picker.draft === page && !terminals.chats.contains { $0 === page }, "It does, the field is empty again, and no chat began")
        if let last = picker.later.list.tasks.last { picker.later.remove(last.id) }

        // The list is of every project, so it opens with none selected, and asks for no folder.
        picker.show(.projects)
        terminals.show(nil)
        let chosen = picker.path
        picker.path = ""
        let asked = ScreenGuard.noting { picker.perform(.runLater) }
        check(asked.isEmpty && picker.screen == .later, "File › Run Later… opens the list also with no project selected: \(asked)")
        picker.show(.projects)
        picker.path = chosen

        // The rows of the tasks that wait.
        func rows() -> [String] { picker.sidebarRows.filter { $0.group.project.path == folder.path }.map { $0.task?.name ?? ($0.chat == nil ? "project" : "chat") } }
        check(rows() == ["project", "Fix the sum", "And tidy up"], "The tasks stand under their project, in the list's order: \(rows())")
        let second = picker.later.list.tasks[1]
        picker.show(second)
        check(picker.laterTask?.id == second.id && picker.sidebarSelection == SidebarRow.tag(later: second.id) && terminals.shown == nil, "A click on one shows its card, and its row is the one selected")
        picker.move(-1)
        check(picker.laterTask?.name == "Fix the sum", "The arrows go through them: \(picker.laterTask?.name ?? "-")")
        picker.fold(folder.path, true, every: false)
        check(rows() == ["project"] && picker.sidebar.first { $0.project.path == folder.path }?.hidden == 2, "Folded, the project says how many it hides: \(rows())")
        picker.fold(folder.path, false, every: false)
        picker.select(Project(path: folder.path))
        check(picker.laterTask == nil && picker.sidebarSelection == folder.path, "The project's own row shows its page again")
        picker.search = "tidy"
        check(rows() == ["project", "And tidy up"], "A search finds a task by its name: \(rows())")
        picker.search = ""

        // However many tasks there are, the sheet is no taller than its window, and its buttons stay in view.
        let few = NSHostingView(rootView: RunLaterSheet(later: picker.later)).fittingSize.height, more = (0 ..< 12).map { laterTask("Task \($0)", folder.path) }
        check(NSHostingView(rootView: RunLaterSheet(later: picker.later, room: few + 50)).fittingSize.height == few, "With room the sheet is as tall as its list: \(few)")
        for task in more { _ = picker.later.add(task) }
        let whole = NSHostingView(rootView: RunLaterSheet(later: picker.later)).fittingSize.height, held = NSHostingView(rootView: RunLaterSheet(later: picker.later, room: 560)).fittingSize.height
        check(whole > 700 && held <= 560, "and with many it stops at the window: \(whole), \(held)")
        for task in more { picker.later.remove(task.id) }

        // A quit, and one that did not come to it.
        picker.look(later: 2)
        _ = await until { picker.later.starting == 2 }
        check(picker.quitQuestion == nil, "A list that only waits is no reason to ask: \(picker.quitQuestion ?? "-")")
        picker.later.start(at: Date() + 3_600)
        check(picker.quitQuestion?.contains("only while \(appName) is open") == true && awake.last == true, "One that is set for a time is: \(picker.quitQuestion ?? "-")")
        picker.freeze()
        check(picker.later.armed == nil && awake.last == false && picker.later.list.word != nil, "A quit takes it back")
        let stopped = picker.later.list
        picker.thaw()
        check(picker.later.add(laterTask("Three", folder.path)) && picker.later.list.tasks.count == stopped.tasks.count + 1, "Where the app stays after all, the list goes on being one")
        await terminals.closeAll()
        try await laterThrough(root.appendingPathComponent("through"))
    }

    /// One list from Start to the notification, through the window's own port: a real repository and its worktree, a chat as
    /// the window opens one, and a stand-in for the harness, whose fence is said to hold.
    private static func laterThrough(_ root: URL) async throws {
        guard let tool = Git.tool() else { return print("SKIP  Run Later through the window: this Mac has no git") }
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        let bench = try TerminalBench(root), picker = bench.picker, terminals = bench.terminals
        let values = ["HOME": root.path, "GIT_CONFIG_NOSYSTEM": "1", "GIT_CONFIG_GLOBAL": "/dev/null", "PATH": "/usr/bin:/bin"]
        var awake: [Bool] = [], notices: [ChatNotice] = []
        picker.laterHold = { if awake.last != $0 { awake.append($0) } }
        picker.laterMac = { _ in LaterMac() }
        // Two minutes without an answer pass at once.
        var ahead: TimeInterval = 0
        picker.laterMoment = {
            var now = LaterMoment.now()
            now.date += ahead; now.awake += ahead; now.clock += ahead
            return now
        }
        picker.laterGround = LaterGround(tool: tool, shell: ChatShell(path: "/bin/sh", flags: []), environment: values)
        terminals.effects.notify = { notices.append($0) }
        let shop = try bench.project("shop", "one")
        for words in [["init", "-q"], ["add", "."], ["commit", "-q", "-m", "one"]] {
            let said = await BenchProcess.run([tool, "-C", shop.path, "-c", "user.name=Test", "-c", "user.email=test@example.invalid", "-c", "commit.gpgsign=false"] + words, environment: values)
            if said?.ending.status != 0 { fatalError("FAILED: git \(words): \(said?.errors ?? "")") }
        }
        try bench.store.setFence(shop.path, Fence.Setting(.keepUnasked))
        var engine = LaterEngine()
        var holds = true, started: [String] = []
        // The project's check as the window runs it, with a fence that makes no folders on this Mac.
        terminals.chatMode.checker = { chat, conversation in
            // The app's own answers of the folders that are trusted are not there in the checks, and without one no check runs.
            chat.chatMode.trust = ChatFolderGate(ask: { _, _ in nil }, keep: { _ in })
            var port = picker.checkPort(for: chat, conversation)
            port.fence = { .open }
            return ChatChecker(port: port, runner: CheckRunner(shell: ChatShell(path: "/bin/sh", flags: []), environment: values))
        }
        terminals.chatMode.engine = { chat, start in
            let run = FenceRun(project: chat.folder, harness: chat.tool)
            chat.fence = ChatFence(run, leader: { 2 }, keeps: { _, _ in holds })
            _ = run.ask()
            started.append(start.folder + " " + start.permission.rawValue)
            return engine
        }
        // Pi: it needs nothing of the home folder, and is not asked about trust.
        let task = LaterTask(folder: shop.path, message: "Write two", harness: "pi", model: large, engine: picker.engine.identity, engineName: picker.engine.name)
        picker.later.set(LaterSettings(hour: nil, minutes: 30, blocked: false))
        check(picker.later.add(task), "Run Later through the window: a task is added")
        let known = await until { picker.later.ready[task.id] != nil }, ready = picker.later.ready[task.id]
        guard known, ready?.starts == true else { return check(false, "Its project has what it needs: \(String(describing: ready))") }
        check(ready?.words == "Will run, but not be checked: this project has no check.", "and the list says that nothing will be checked")
        picker.later.start()
        check(picker.later.running && picker.quitQuestion?.hasPrefix("Quit and stop Run Later?") == true, "It runs, and a quit asks about it")
        let went = await until(.seconds(30)) { picker.later.list.tasks[0].work?.used == true && picker.later.live?.doing != nil }
        let sent = await engine.sent
        check(went && sent == ["Write two\n\n" + LaterTask.alone], "The harness has the message once its fence holds: \(sent)")
        await engine.say(.turnStarted(id: "t1"))
        let work = picker.later.list.tasks[0].work
        check(work.map { fm.fileExists(atPath: $0.folder + "/plan") && $0.folder != shop.path && $0.used } == true && started == ["\(work?.folder ?? "-") ask"], "in a worktree of its own, kept to it, and asking: \(started)")
        try "two".write(toFile: (work?.folder ?? root.path) + "/two.txt", atomically: true, encoding: .utf8)
        await engine.say(.turnEnded(.endTurn, usage: nil))
        check(await until(.seconds(40)) { !picker.later.running }, "It is over once its turn is")
        let result = picker.later.list.tasks[0].result
        check(result?.kind == .unchecked(nil) && result?.files == 1, "and says what came of it: \(result?.words() ?? "-")")
        check(notices.map { $0.project + "|" + $0.body } == ["Run Later is done|0 of 1 passed its check"] && notices[0].id == PickerState.laterNotice && awake == [true, false],
              "One notification, and the Mac may sleep again: \(notices.map(\.body)), \(awake)")
        check(!fm.fileExists(atPath: shop.path + "/two.txt") && LaterFile.read(bench.store.file(LaterFile.name)).list == picker.later.list, "The project has nothing of it, and the file has the result")
        guard let work, let chat = picker.laterChat(of: work) else { return check(false, "Its chat is in the sidebar") }
        check(!chat.unattended && chat.conversation?.active == false && SidebarWords.title(chat) == "Write two", "Its chat is in the sidebar under its name, with nothing running: \(SidebarWords.title(chat))")
        // The window says so by itself, until the list has been looked at.
        let news = "Run Later is done: 0 of 1 passed its check"
        check(picker.later.list.news == news && picker.callers == 1 && SidebarBell.words(1, news: news) == news && SidebarBell.words(3, news: news) == news + ". 2 chats need you", "The bell says how it ended: \(picker.later.list.news ?? "-"), \(picker.callers)")
        check(picker.laterResults[chat.id]?.tone == .plain && picker.laterResults.count == 1, "and its row has the list's own sign")
        picker.answerBell()
        check(picker.screen == .later && picker.later.list.news == nil && picker.callers == 0, "A click opens the list, and the bell goes")
        picker.show(.projects)
        // The project is in the window's list, as the task was written on its page.
        picker.choose(shop.path)
        await picker.settled()
        let night = Project(path: work.folder), mine = Project(path: shop.path), other = Project(path: root.appendingPathComponent("other").path)
        check(picker.opening([night, other, mine]) == other.path && picker.opening([mine, night]) == shop.path && picker.opening([night]) == shop.path && picker.opening([]) == "",
              "After a restart the window opens where the person was last, not in a task's worktree: \(picker.opening([night, other, mine])), \(picker.opening([night]))")
        picker.laterActions().show(picker.later.list.tasks[0])
        check(terminals.shown === chat, "and Open shows it")
        picker.show(.later)
        picker.laterActions().act(picker.later.list.tasks[0], .review)
        check(await until { picker.reviewed == chat.id } && picker.screen == .projects, "Review opens its changes, once the list has closed")
        picker.reviewed = nil
        picker.laterActions().act(picker.later.list.tasks[0], .commit)
        check(await until { picker.git.sheet != nil }, "and Commit… the sheet that asks before anything is committed")
        picker.git.sheet = nil
        check(picker.laterActions().offers(picker.later.list.tasks[0], .commit), "It is offered while there is something to commit")
        for words in [["add", "."], ["commit", "-q", "-m", "two"]] {
            _ = await BenchProcess.run([tool, "-C", work.folder, "-c", "user.name=Test", "-c", "user.email=test@example.invalid", "-c", "commit.gpgsign=false"] + words, environment: values)
        }
        await picker.git.look(picker.gitChat(chat))
        check(!picker.laterActions().offers(picker.later.list.tasks[0], .commit) && picker.laterActions().offers(picker.later.list.tasks[0], .review), "and no more once it is committed")

        // With the project's check. A failure goes back by itself, also in a project that sends none back, and only the run
        // that saw the last change counts. The command names no file of the task's: one that did would be a test it changed. Nor
        // is its word in the task's: the worktree is named after those.
        try bench.store.assign(shop.path, check: ProjectCheck(command: "grep -rq plum .", tries: 0))
        engine = LaterEngine()
        let sure = LaterTask(folder: shop.path, message: "Make it right", harness: "pi", model: large, engine: picker.engine.identity, engineName: picker.engine.name)
        _ = picker.later.add(sure)
        check(await until { picker.later.ready[sure.id]?.level == .ready }, "With a check the task will be checked: \(String(describing: picker.later.ready[sure.id]))")
        picker.later.start()
        _ = await until(.seconds(30)) { picker.later.list[sure.id]?.work?.used == true && picker.later.live?.doing != nil }
        var place = picker.later.list[sure.id]?.work?.folder ?? root.path
        func turn(_ id: String, _ text: String) async throws {
            await engine.say(.turnStarted(id: id))
            try text.write(toFile: place + "/two.txt", atomically: true, encoding: .utf8)
            await engine.say(.toolStarted(id: id + "-edit", name: "Write", kind: .edit, title: "two.txt"))
            await engine.say(.toolUpdated(id: id + "-edit", ChatToolUpdate(diffs: [DiffModel.writing(text, path: "two.txt")])))
            await engine.say(.toolFinished(id: id + "-edit", output: nil, failed: false))
            await engine.say(.turnEnded(.endTurn, usage: nil))
        }
        try await turn("t1", "wrong\n")
        var back = await engine.sent
        for _ in 0 ..< 400 where back.count < 2 { try? await Task.sleep(for: .milliseconds(25)); back = await engine.sent }
        check(back.count == 2 && CheckMessage.isOne(back.last ?? "") && picker.later.running && picker.later.list[sure.id]?.result == nil,
              "Its failure goes back to the model, and the task goes on: \(back.count), \(String(describing: picker.laterChat(of: picker.later.list[sure.id]?.work ?? work)?.conversation?.checker?.last))")
        try await turn("t2", "plum\n")
        check(await until(.seconds(40)) { !picker.later.running }, "It is over once its check has passed")
        check(picker.later.list[sure.id]?.result?.kind == .passed && notices.last?.body == "1 of 1 passed its check", "and says so: \(picker.later.list[sure.id]?.result?.words() ?? "-"), \(notices.last?.body ?? "-")")

        // A check that is at work as the list stops ends with the task: it would run on beside the next one.
        let mark = root.appendingPathComponent("check-pid")
        try bench.store.assign(shop.path, check: ProjectCheck(command: "echo $$ > \(mark.path); sleep 300", tries: 0))
        engine = LaterEngine()
        let long = LaterTask(folder: shop.path, message: "Take long", harness: "pi", model: large, engine: picker.engine.identity, engineName: picker.engine.name)
        _ = picker.later.add(long)
        _ = await until { picker.later.ready[long.id]?.level == .ready }
        picker.later.start()
        _ = await until(.seconds(30)) { picker.later.list[long.id]?.work?.used == true && picker.later.live?.doing != nil }
        place = picker.later.list[long.id]?.work?.folder ?? root.path
        try await turn("t1", "long\n")
        func shell() -> pid_t? { (try? String(contentsOf: mark, encoding: .utf8)).flatMap { pid_t($0.trimmingCharacters(in: .whitespacesAndNewlines)) } }
        check(await until(.seconds(40)) { picker.later.live?.doing == .checking && shell() != nil }, "While the check runs the task is at work: \(String(describing: picker.later.live?.doing))")
        let running = shell() ?? 0
        picker.later.stop()
        let over = await until(.seconds(40)) { !picker.later.running }
        check(picker.later.list.news == nil && picker.callers == 0, "Whoever stops the list is there, and is told nothing")
        check(over && running > 0 && kill(running, 0) != 0 && picker.laterChat(of: picker.later.list[long.id]?.work ?? work)?.conversation?.checker?.running == false,
              "and ends with it: \(picker.later.list[long.id]?.result?.words() ?? "-")")

        // The project's setting is taken away before the next one: nothing of it starts.
        let next = LaterTask(folder: shop.path, message: "Write three", harness: "pi", model: large, engine: picker.engine.identity, engineName: picker.engine.name)
        _ = picker.later.add(next)
        _ = await until { picker.later.ready[next.id]?.starts == true }
        holds = false
        try bench.store.setFence(shop.path, Fence.Setting(.keep))
        picker.later.start()
        check(await until(.seconds(30)) { !picker.later.running } && picker.later.list[next.id]?.result?.words().hasPrefix("Not started: needs “This folder only, and don’t ask”") == true && started.count == 3,
              "Without the project's word no harness starts: \(picker.later.list[next.id]?.result?.words() ?? "-")")
        // A program outside the fence, as the person's shell files start one: Don't Ask in This Folder answers nothing by
        // itself then, and nobody is there. The next task begins all the same. What a task leaves running ends with it.
        holds = true
        try bench.store.setFence(shop.path, Fence.Setting(.keepUnasked))
        try bench.store.assign(shop.path, check: nil)
        ProcessKin.shared.start()
        defer { ProcessKin.shared.stop() }
        let notes = root.appendingPathComponent("left")
        try fm.createDirectory(at: notes, withIntermediateDirectories: true)
        /// A program of the chat's that has left its tree. It ends by itself after two minutes, whatever becomes of the check.
        func leave(_ name: String, _ chat: OpenChat, sandbox: String = "") async throws -> ProcessEntry? {
            let script = "sleep 0.3\n\(sandbox) nohup /bin/sh -c 'echo $$ > \"$PIDS/\(name)\"; i=0; while [ $i -lt 400 ]; do sleep 0.3; i=$((i+1)); done' >/dev/null 2>&1 &\nsleep 1"
            let pipe = try ChatPipe.start(["/bin/sh", "-c", script], environment: ChatEnvironment.list(["PATH": "/usr/bin:/bin", "PIDS": notes.path]), directory: chat.folder)
            if let leader = pipe.leader { ProcessKin.shared.follow(leader, chat: chat.id, folder: chat.folder) }
            for await output in pipe.output { if case .ended = output { break } }
            let file = notes.appendingPathComponent(name)
            _ = await until(.seconds(20)) { (try? String(contentsOf: file, encoding: .utf8))?.hasSuffix("\n") == true }
            return (try? String(contentsOf: file, encoding: .utf8)).flatMap { pid_t($0.dropLast()) }.flatMap { ProcessTree.entry($0) }
        }
        engine = LaterEngine()
        let asker = LaterTask(folder: shop.path, message: "Ask first", harness: "pi", model: large, engine: picker.engine.identity, engineName: picker.engine.name)
        let after = LaterTask(folder: shop.path, message: "Go on", harness: "pi", model: large, engine: picker.engine.identity, engineName: picker.engine.name)
        for task in [asker, after] { _ = picker.later.add(task) }
        _ = await until { [asker, after].allSatisfy { picker.later.ready[$0.id]?.starts == true } }
        picker.later.start()
        _ = await until(.seconds(40)) { picker.later.list[asker.id]?.work?.used == true && picker.later.live?.doing != nil }
        guard let one = picker.later.list[asker.id]?.work.flatMap(picker.laterChat(of:)), let outside = try await leave("outside", one) else { return check(false, "A program runs outside the first task's fence") }
        defer { if ProcessTree.alive(outside) { kill(outside.pid, SIGKILL) } }
        await engine.say(.turnStarted(id: "t1"))
        await engine.say(.toolStarted(id: "c1", name: "Bash", kind: .execute, title: "npm test"))
        await engine.say(.approval(id: "a1", ChatApproval(tool: "c1", kind: .execute, summary: "Run npm test", options: [.once, .deny])))
        check(await until(.seconds(40)) { picker.later.live?.doing == .asking }, "With a program outside its fence a task has to ask: \(String(describing: picker.later.live?.doing))")
        engine = LaterEngine()
        ahead += 130
        check(await until(.seconds(60)) { picker.later.list[after.id]?.work?.used == true && picker.later.live?.id == after.id && picker.later.live?.doing != nil }, "Nobody answers for two minutes: the next task begins")
        let asked = picker.later.list[asker.id]?.result
        check(asked?.kind == .asks && asked?.note == "Run npm test" && asked?.because?.hasSuffix(" runs outside its folder, so it had to ask.") == true && one.conversation?.pendingApproval != nil && !one.unattended,
              "The first says what it asks and why, and keeps its card: \(asked?.words() ?? "-"), \(asked?.note ?? "-"), \(asked?.because ?? "-")")
        guard let two = picker.later.list[after.id]?.work.flatMap(picker.laterChat(of:)), let own = try await leave("own", two, sandbox: "\(Fence.sandbox) -p '(version 1)(allow default)'"),
              let shell = try await leave("shell", two) else { return check(false, "Two programs outlive the second task's") }
        defer { for left in [own, shell] where ProcessTree.alive(left) { kill(left.pid, SIGKILL) } }
        check(ProcessTree.alive(own) && ProcessTree.alive(shell), "Both run while the task does")
        place = picker.later.list[after.id]?.work?.folder ?? root.path
        try await turn("t1", "on\n")
        check(await until(.seconds(60)) { !picker.later.running }, "The list comes to its end")
        check(!ProcessTree.alive(own) && ProcessTree.alive(shell), "What the task left running in its fence ends with it; a program that began outside, as the person's shell files start one, stays")
        check(picker.later.list[after.id]?.result?.kind == .unchecked(nil) && picker.later.list.news == "Run Later is done: 0 of 2 passed their check", "and the second is done: \(picker.later.list[after.id]?.result?.words() ?? "-"), \(picker.later.list.news ?? "-")")
        let kept = picker.later.list.recovered()[asker.id]?.result
        check(kept?.kind == .unanswered && kept?.because == asked?.because && kept?.note == "Run npm test", "After a restart the question and its reason can still be read")
        await terminals.closeAll()
    }

    /// Who goes first on an engine.
    private static func laterLine() {
        func waiter(_ number: Int, passed: Int = 0, later: Bool = false) -> ChatWaiter {
            var waiter = ChatWaiter(id: UUID(), number: number, since: Date(), later: later)
            waiter.passed = passed
            return waiter
        }
        let task = waiter(1, passed: 9, later: true), mine = waiter(2), old = waiter(3, passed: 2)
        check(ChatWaiter.order([task, mine, old], shown: task.id).map(\.number) == [3, 2, 1], "Run Later: the person's own chats go before a task, however long it has waited")
    }
}

private extension PickerState {
    /// The list's tasks as they are once each could start: what a project needs is checked elsewhere.
    func look(later count: Int) { later.pretend(later.list, ready: Dictionary(uniqueKeysWithValues: later.list.tasks.map { ($0.id, LaterReadiness(.ready)) })) }
}
