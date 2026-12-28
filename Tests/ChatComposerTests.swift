import SwiftUI
import AppKit

// The composer in the Chat view and what stands over it: the button for its words, the room its foot has, the one notice
// at a time, and what a new chat offers to begin with. Its pictures: SHELLSTAR_RENDER_ONLY=composer.

extension Tests {
    /// SHELLSTAR_TEST_ONLY=composer runs these alone.
    static func composerChecks(_ temp: URL) async throws {
        composerWords()
        composerRoom()
        composerNotices()
        try composerStarters(temp)
        try await composerInChat(temp)
        try await composerInWindow(temp)
        try await typedStays(temp)              // AsTypedTests.swift
    }

    private static func soon(_ done: () async -> Bool) async -> Bool {
        let clock = ContinuousClock(), end = clock.now + .seconds(10)
        while clock.now < end {
            if await done() { return true }
            try? await Task.sleep(for: .milliseconds(10))
        }
        return await done()
    }

    private static func composerWords() {
        let approval = ChatApproval(tool: nil, kind: .execute, summary: "Run it", options: [.once, .deny])
        var plans = approval
        plans.plan = "1. Do it"
        check(ChatComposerSend.of(.idle, draft: " \n") == nil && ChatComposerSend.of(.working, draft: "") == nil
              && ChatComposerSend.of(.idle, draft: "Fix it") == .send && ChatComposerSend.of(.working, draft: "More") == .queue
              && ChatComposerSend.of(.working, draft: "", attachments: 1) == .queue && ChatComposerSend.of(.waitingQuestion, draft: "More") == .queue
              && ChatComposerSend.of(.waitingApproval, draft: "Not that", card: approval) == .deny
              && ChatComposerSend.of(.waitingApproval, draft: "Not that", attachments: 1, card: approval) == .deny
              && ChatComposerSend.of(.waitingQuestion, draft: "More", question: true) == .answer && ChatComposerSend.of(.waitingQuestion, draft: "", attachments: 1, question: true) == .answer
              && ChatComposerSend.of(.waitingApproval, draft: "Smaller steps", card: plans) == .revise,
              "The button beside the composer's words does what Return does with them: sends, queues, denies, plans on or answers")
        check(ChatComposerSend.send.word == nil && ChatComposerSend.queue.word == "Queue" && ChatComposerSend.deny.word == "Deny with This"
              && ChatComposerSend.revise.word == "Keep Planning",
              "and says so where that is not sending")
        check(ChatMainButton.leads(enabled: true, sending: nil) && !ChatMainButton.leads(enabled: false, sending: nil)
              && !ChatMainButton.leads(enabled: true, sending: .send),
              "A notice's button is blue only while it can be pressed and the composer has nothing to send")
    }

    /// The narrowest column beside the browser is 360 points, 291 of them the foot's.
    private static func composerRoom() {
        typealias Label = ChatMenuLabel
        let name = "Qwen4-35B-A3B-oQ6e-mtp"
        /// The parts of a chat's foot, and of a page's (`page`), as `ChatChoices.parts` has them.
        func parts(_ mode: String = "Ask First", _ mark: String? = nil, effort: String = "High", least: String? = nil, says: ModelWord = ModelWord(sign: .asleep, word: "not loaded"), page: Bool = false) -> ChatChoicesRoom.Parts {
            .init(name: Label.wide(name), model: ModelLabel.around(says.sign, badges: 0), state: says.width > 0 ? says.width + 5 : 0, mode: Label.width(mode, mark: mark) + 2, symbol: Label.width(nil, mark: mark) + 2,
                  harness: Label.width("Claude Code", opens: page) + 2, sign: page ? Label.width(nil) + 2 : 0, effort: Label.width(effort) + 2, level: Label.width(least ?? effort) + 2, gauge: Label.width(nil) + 2, words: !page)
        }
        func room(_ width: CGFloat, _ parts: ChatChoicesRoom.Parts) -> ChatChoicesRoom { .of(width, parts) }
        func steps(_ parts: ChatChoicesRoom.Parts) -> [ChatChoicesRoom] {
            stride(from: 900, through: 200, by: -1).reduce(into: []) { found, width in let now = room(CGFloat(width), parts); if found.last != now { found.append(now) } }
        }
        check(room(900, parts()) == ChatChoicesRoom(), "With room for all of them the buttons have all their words")
        // What gives way, from wide to narrow: after the model's name, the word that its sign says too, then the harness, the mode's
        // name, all but one word of the effort, the word at the end, and the effort's level last.
        let narrow = ChatChoicesRoom(state: false, mode: false, harness: false)
        func after(_ effort: ChatChoicesRoom.Effort, _ word: Bool = true) -> ChatChoicesRoom { var room = narrow; (room.effort, room.word) = (effort, word); return room }
        let both = parts(effort: "Max · Ultracode", least: "Max")
        check(steps(both) == [.init(), .init(state: false), .init(state: false, harness: false), narrow, after(.least), after(.least, false), after(.sign, false)],
              "In a narrow column the word after the model goes first, then the harness, the mode's name, Ultracode, the word at the end, and the level last: \(steps(both))")
        // The model's name is cut before any of that: whole it would take more than there is.
        let one = parts(), first = (240 ... 900).first { room(CGFloat($0), one).state } ?? 0
        let left = CGFloat(first) - ChatChoicesRoom.adding - ChatChoicesRoom.ending - one.model - one.state - one.mode - one.harness - one.effort
        check(left >= ChatChoicesRoom.cut && left < Label.wide(name), "The model's name gives way before the word after it does: \(left)")
        check(room(291, parts()).word == false && !room(291, parts("Don't Ask in This Folder", "lock.fill")).mode, "The narrowest column beside the browser has all that must stay")
        check((200 ... 900).allSatisfy { room(CGFloat($0), parts()).effort != .whole || CGFloat($0) >= ChatChoicesRoom.adding + ChatChoicesRoom.least + ModelLabel.around(.asleep, badges: 0) + parts().effort + parts().symbol }, "The effort is said only where there is room for it")
        // What counts down keeps the room of the longest it says.
        let loads = ModelWord(sign: .busy, loads: .init(since: Date(), usual: 40)), began = Date(timeIntervalSince1970: 1_000), load = ModelWord.Loads(since: began, usual: 40)
        check([0, 12, 30, 39, 45].allSatisfy { Label.wide(load.words(at: began + $0)) <= loads.width }, "Nothing moves while a load counts down: \(loads.width)")
        check([0, 27, 45].map { load.words(at: began + $0) } == ["loading, about 40 s left", "loading, about 15 s left", "loading, longer than usual"] && ModelWord.Loads().words() == "loading", "It says how long is left, and nothing where nobody knows")
        check(room(700, parts()) == room(700 - parts().state, { var bare = parts(); bare.state = 0; return bare }()), "A model with nothing to say takes no room for it")
        // A page has no word at the end, and its harness stays as its symbol, which opens the panel.
        check(steps(parts(effort: "Max · Ultracode", least: "Max", page: true)) == [.init(), .init(state: false), .init(state: false, mode: false), narrow, after(.least), after(.sign)], "On a page the mode's name goes before the harness's: \(steps(parts(effort: "Max · Ultracode", least: "Max", page: true)))")
        // In the smallest window, whose field is 487 points wide, 459 of them for the row.
        let smallest = room(459, parts(page: true))
        check(smallest.effort == .whole && !smallest.state, "In the smallest window a page still says the effort: \(smallest)")
        // And beside the sidebar of a window 1000 points wide all of it but the quiet word.
        check(room(650, parts(says: ModelWord(sign: .ready))) == .init(), "In a chat beside the sidebar everything is said: \(room(650, parts(says: ModelWord(sign: .ready))))")
        let words = [ChatComposerSend.queue, .add, .deny, .revise, .answer].compactMap(\.word)
        let longest = words.map { ($0 as NSString).size(withAttributes: [.font: NSFont.systemFont(ofSize: ChatMenuLabel.size)]).width }.max() ?? 0
        check(26 + 8 + longest + 7 + 26 <= ChatChoicesRoom.ending && 26 + 8 + 26 + 8 <= ChatChoicesRoom.least, "The room kept for Stop and Send holds the longest word: \(longest)")
    }

    private static func composerNotices() {
        func first(_ moment: ChatDockNotice.Moment, _ says: ChatDockNotice...) -> ChatDockNotice? { .first(at: moment) { says.contains($0) } }
        check(ChatDockNotice.allCases == [.folder, .edit, .unkept, .stuck, .check, .hooks, .context, .note, .undo]
              && first(.resting, .note, .context, .hooks, .folder) == .folder && first(.running, .note, .hooks, .check, .stuck) == .stuck && first(.running, .hooks, .check) == .check && first(.running, .note, .hooks) == .hooks
              && first(.running, .context, .note, .check, .stuck) == .stuck && first(.running, .context, .note, .check) == .check && first(.resting, .note, .context) == .context && first(.resting) == nil,
              "One notice at a time stands over the composer: trust in the folder, then a stuck chat, then the check with its Stop, then hooks, then the context, then the rest")
        check(first(.running, .context) == nil && first(.running, .context, .note) == .note && first(.resting, .context) == .context,
              "A context that fills waits for the turn's end")
        for moment in [ChatDockNotice.Moment.asking, .failed] {
            check(first(moment, .hooks, .stuck, .context, .note) == nil && first(moment, .folder, .note) == .folder && first(moment, .edit) == .edit,
                  "Beside a question or a failure there is none, but for a folder nothing starts in before the answer and the edit the person began: \(moment)")
        }
    }

    private static func composerStarters(_ temp: URL) throws {
        let files = FileManager.default, root = temp.appendingPathComponent("starters", isDirectory: true)
        func project(_ name: String, _ made: [String: String]) throws -> ChatProject {
            let folder = root.appendingPathComponent(name, isDirectory: true)
            try files.createDirectory(at: folder, withIntermediateDirectories: true)
            for (path, text) in made {
                let file = folder.appendingPathComponent(path)
                try files.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
                try text.write(to: file, atomically: true, encoding: .utf8)
            }
            return ChatProject.read(folder.path)
        }
        let bare = try project("bare", [".gitignore": "build"]), plain = try project("plain", ["main.py": "print(1)"])
        let node = try project("node", ["package.json": #"{"scripts":{"test":"vitest run"}}"#, "AGENTS.md": "Use pnpm."])
        let none = try project("none", ["package.json": #"{"scripts":{"test":"echo \"Error: no test specified\" && exit 1"}}"#])
        let qwen = try project("qwen", ["QWEN.md": "Use uv.", "tests/test_total.py": "pass"])
        let copilot = try project("copilot", [".github/copilot-instructions.md": "Use uv.", "main.py": ""])
        check(bare == ChatProject() && plain == ChatProject(holds: true) && node == ChatProject(holds: true, instructed: true, tested: true)
              && none == ChatProject(holds: true) && qwen == ChatProject(holds: true, instructed: true, tested: true)
              && copilot == ChatProject(holds: true, instructed: true),
              "A new chat finds what its folder holds: something to explain, a harness's instructions, tests")
        let changed = Repository(branch: "main", changes: 3), clean = Repository(branch: "main", changes: 0)
        func titles(_ project: ChatProject, _ repository: Repository?, _ file: String?) -> [String] {
            ChatStarter.all(project, repository: repository, file: file).map(\.title)
        }
        check(titles(plain, changed, "CLAUDE.md") == ["Review my changes", "Explain this project", "Write CLAUDE.md"]
              && titles(plain, clean, "QWEN.md") == ["Explain this project", "Write QWEN.md"] && titles(plain, nil, nil) == ["Explain this project"]
              && titles(node, Repository(branch: "main"), "CLAUDE.md") == ["Explain this project", "Run the tests"]
              && titles(copilot, nil, "copilot-instructions.md") == ["Explain this project"] && titles(bare, nil, "CLAUDE.md").isEmpty,
              "It offers only what is there: no review without changes, no file that is written already, no tests where there are none")
        check(ChatStarter.all(plain, repository: changed, file: nil).first?.detail == "3 changes on main"
              && ChatStarter.all(plain, repository: Repository(branch: "main", changes: 1), file: nil).first?.detail == "1 change on main",
              "The changes are counted, with the branch")
        let all = ChatStarter.all(plain, repository: changed, file: "CLAUDE.md")
        check(ChatStarter.written(all[1], over: " ", of: all) == all[1].draft && ChatStarter.written(all[1], over: all[0].draft, of: all) == all[1].draft
              && ChatStarter.written(all[1], over: "In German.", of: all) == "In German.\n" + all[1].draft
              && ChatStarter.written(all[2], over: "Keep it short", of: all) == "/init Keep it short",
              "What the person wrote stays when one is chosen; another starter's words give way")
    }

    /// What the conversation makes of it: the words in the field, trust, a new chat and one from before, and the plan.
    private static func composerInChat(_ temp: URL) async throws {
        let folder = temp.path
        let engine = FakeChatEngine(), chat = ChatSessionController(harness: "claude", folder: folder, model: "m") { _ in engine }
        final class Trust { var given = false }
        let trust = Trust()
        chat.gate = ChatFolderGate(ask: { trust.given ? nil : ChatFolderTrust(harness: $0, folder: $1, found: [".mcp.json"]) }, keep: { _ in trust.given = true })
        // As a new chat begins in the Chat view (`OpenChat.beginInChat`).
        chat.recorded = false
        chat.load(nil)
        chat.begin()
        chat.draft = "Hello"
        check(chat.folderTrust != nil && !ChatOpening.shows(chat) && !ChatOpening.begins(chat) && chat.sending == nil,
              "While a folder waits for the person's trust, a new chat offers nothing, and nothing can be sent")
        chat.putOffFolder()
        check(ChatOpening.shows(chat) && !ChatOpening.begins(chat) && chat.sending == .send, "After Not Now it still offers nothing to begin with")
        chat.begin()
        check(chat.folderTrust != nil && !ChatOpening.begins(chat), "The next start asks again")
        let went = await chat.asked { try await chat.enter() }
        check(!went && chat.refusal == "Claude Code starts here once you trust the folder." && chat.draft == "Hello", "A message sent meanwhile stays, and the chat says why: \(chat.refusal ?? "-")")
        chat.trustFolder()
        check(chat.refusal == nil, "Once the folder is trusted, that is said no longer")
        check(await soon { ChatOpening.begins(chat) }, "Once the folder is trusted, it does")
        check(chat.hint("Claude Code") == "Write a task, / for commands, @ for files", "A new chat's field says what a message can hold")
        check(chat.hint("Claude Code") { $0.count < 40 } == "Write a task…", "in fewer words where they would take a second line")
        _ = await soon { chat.phase == .running }
        chat.draft = ""
        chat.refuse("No")
        let sent = await chat.asked { try await chat.send("Go") }
        check(sent && chat.refusal == nil, "What the chat refused goes once it does what is asked next")
        _ = await soon { chat.status == .working }
        check(chat.hint("Claude Code") == "Add a message for Claude Code…", "While a turn runs the field says that a message is added to it")
        chat.draft = "More"
        check(chat.sending == .add, "and so does the button")
        chat.draft = ""

        // The plan: closed until the person opens it, open until they close it, also once it is done.
        let todos = [ChatTodo(text: "Total", status: .done), ChatTodo(text: "Tests", status: .active)]
        await engine.say(.plan(id: "todo", todos))
        _ = await soon { chat.pinnedPlan != nil }
        check(!ChatPlanStrip.open(chat), "The plan over the composer is one line until the person opens it")
        chat.folds.flip(ChatPlanStrip.fold)
        await engine.say(.plan(id: "todo", todos.map { ChatTodo(text: $0.text, status: .done) }))
        await engine.say(.turnEnded(.endTurn, usage: nil))
        _ = await soon { chat.status == .idle }
        check(chat.pinnedPlan?.todos.allSatisfy { $0.status == .done } == true && ChatPlanStrip.open(chat),
              "Open, it stays as the turn ends and the last step is done")
        chat.folds.flip(ChatPlanStrip.fold)
        check(chat.pinnedPlan == nil, "Closed, a plan that is done goes back into the column")
        try await chat.send("Next")
        _ = await soon { chat.status == .working }
        check(chat.pinnedPlan == nil, "and does not come back over the composer with the next turn")
        check(ChatDockNotice.Moment.of(chat) == .running, "A turn runs")
        await engine.say(.approval(id: "ask", ChatApproval(tool: nil, kind: .execute, summary: "Run it", options: [.once, .deny])))
        _ = await soon { chat.pendingApproval != nil }
        chat.draft = "Not that"
        check(ChatDockNotice.Moment.of(chat) == .asking && chat.sending == .deny && chat.hint("Claude Code") == "Tell Claude Code what to do instead…",
              "While a card asks, what is written answers it, and no notice stands over the composer")
        chat.draft = ""
        try await chat.deny("ask")
        await engine.say(.turnEnded(.error("The server went away"), usage: nil))
        _ = await soon { chat.endsInFailure }
        check(ChatDockNotice.Moment.of(chat) == .failed, "nor beside the card of a failure")
        try await chat.send("Again")
        await engine.say(.turnEnded(.endTurn, usage: nil))
        _ = await soon { chat.status == .idle && !chat.endsInFailure }
        check(ChatDockNotice.Moment.of(chat) == .resting && chat.hint("Claude Code") == "Reply to Claude Code…", "A later turn that went well takes the failure's place")
        await chat.end()

        let earlier = ChatSessionController(harness: "claude", folder: folder, model: "m", session: "7d1c2b3a-4f5e-4a6b-8c7d-9e0f1a2b3c4d") { _ in FakeChatEngine() }
        check(!ChatOpening.shows(earlier) && earlier.hint("Claude Code") == "Reply to Claude Code…", "A chat from before is read first")
        earlier.load(nil)
        earlier.begin()
        check(!ChatOpening.begins(earlier), "and offers nothing to begin with")
        await earlier.end()
    }

    /// In a window: as wide as the column gives it, whatever the mode's name, and as large as the person has the text.
    private static func composerInWindow(_ temp: URL) async throws {
        let folder = temp.appendingPathComponent("composer-window").path
        try FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true)
        let engine = FakeEngine(kind: .omlx, answer: { _ in Catalog(state: .timeout) })
        let state = PickerState(store: Store(temp.appendingPathComponent("composer-state")), handoff: { _ in }, chats: { _ in [] },
                                fetch: { _, _ in Catalog(state: .timeout) }, services: inert, engines: { _, _ in engine })
        state.projects = [Project(path: folder, time: 1_700_000_000)]
        state.path = folder
        let name = "Qwen3-Coder-Next-80B-A3B-Instruct-MLX-oQ4e-mtp"
        let modes = [ChatModeOption(id: "folder", name: "Don't Ask in This Folder")]
        let chat = OpenChat.still(folder: folder, model: name, tool: "opencode", mode: .new, phase: .running, title: "New chat", engine: state.engine)
        state.terminals.add(chat)
        let fake = FakeChatEngine(harness: "opencode", modes: modes, adding: .kept)
        let conversation = ChatSessionController(harness: "opencode", folder: folder, model: name, permission: ChatPermission(rawValue: "folder")) { _ in fake }
        chat.enterChat(conversation, resting: false)
        conversation.load(nil)
        state.show(chat)
        defer { state.terminals.close(chat) }
        try await conversation.send("Go")
        _ = await soon { conversation.status == .working }
        check(conversation.permissionMode.title == "Don't Ask in This Folder", "The long mode is the chat's: \(conversation.permissionMode.title)")
        for typed in ["", "Then check it on a phone-sized window too."] {
            conversation.draft = typed
            for width in [312, 392, 672] as [CGFloat] {
                let host = NSHostingController(rootView: ChatDock(state: state, chat: chat, conversation: conversation, opens: false))
                let size = host.sizeThatFits(in: CGSize(width: width, height: 600))
                check(size.width <= width + 0.5, "The composer keeps to a column of \(Int(width)) points\(typed.isEmpty ? "" : " with words in it"): \(size.width)")
            }
        }
        conversation.draft = ""

        // A chat that goes in circles says so over the composer, and no longer over the conversation.
        func fail(_ chat: OpenChat) {
            for _ in 0 ..< 3 { chat.hookReported(HookReport(step: HookStep(name: "Bash", command: "npm test", call: "c1", failed: true, error: "e"))) }
        }
        _ = await soon { chat.activity == .working }
        check(ChatDock.notice(state, chat, conversation) == nil, "Nothing to know of, no notice")
        fail(chat)
        check(chat.stuck != nil && ChatDock.notice(state, chat, conversation) == .stuck && StuckBar.finding(chat) == nil,
              "A chat that may be stuck says so over the composer in the Chat view, not under the toolbar")
        await fake.say(.approval(id: "ask", ChatApproval(tool: nil, kind: .execute, summary: "Run it", options: [.once, .deny])))
        _ = await soon { conversation.pendingApproval != nil }
        check(ChatDock.notice(state, chat, conversation) == nil, "While a card asks, the notice waits")
        try await conversation.approve("ask")
        _ = await soon { conversation.status == .working && chat.activity == .working }
        fail(chat)
        check(ChatDock.notice(state, chat, conversation) == .stuck, "and comes back with the turn")
        chat.dismissStuck()
        check(chat.stuck == nil && ChatDock.notice(state, chat, conversation) == nil, "Put away, it is gone for the turn")
        // The question goes into the turn that runs, before what waits, and nothing is stopped for it. What is written stays.
        chat.stands(BrowserHub.Still(step: .init(at: "e5", name: "Place Order", role: "button"), tab: "t1", times: 7))
        check(chat.stuck?.kind == .clicking && ChatDock.notice(state, chat, conversation) == .stuck, "A click again and again is told by the browser itself")
        conversation.draft = "Later: the colours"
        conversation.queued = [ChatQueuedMessage(text: "And the prices")]
        chat.askWhy()
        let asked = "You clicked “Place Order” 7 times and nothing changed. Stop, tell me what blocks you, and propose another approach before you go on."
        check(await soon { conversation.queued.first?.given?.isEmpty == false }, "Ask Why gives the question to the turn at once: \(conversation.queued)")
        let given = await fake.toBeRead, all = await fake.asked
        check(given == [ChatMidway.told(asked)] && !all.contains("interrupt") && conversation.queued.map(\.text) == [asked, "And the prices"], "Only the question goes, before what waits, and nothing is stopped: \(all)")
        await fake.read()
        check(await soon { conversation.transcript.turns.flatMap(\.items).contains { if case .user(let said) = $0.content { said.text.hasPrefix(asked) } else { false } } },
              "Once it is read it stands in the chat")
        check(chat.stuck == nil && conversation.draft == "Later: the colours" && conversation.queued.map(\.text) == ["And the prices"], "The strip goes, and the composer keeps what was being written")
        (conversation.draft, conversation.queued) = ("", [])
        _ = await soon { chat.activity == .working }
        let terminal = OpenChat.still(folder: folder, model: name, tool: "codex", phase: .running, activity: .working)
        state.terminals.add(terminal)
        fail(terminal)
        check(terminal.stuck != nil && StuckBar.finding(terminal) == terminal.stuck, "Over a terminal it stays a bar")
        state.terminals.close(terminal)

        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 720, height: 560), styleMask: [.borderless], backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        let view = NSHostingView(rootView: ChatConversationView(state: state, chat: chat, conversation: conversation))
        window.contentView = view
        func field(_ view: NSView) -> NSTextField? {
            if let field = view as? NSTextField, field.isEditable { return field }
            for child in view.subviews { if let found = field(child) { return found } }
            return nil
        }
        func size() async -> CGFloat {
            try? await Task.sleep(for: .milliseconds(100))
            view.layoutSubtreeIfNeeded()
            return field(view)?.font?.pointSize ?? 0
        }
        let standard = await size()
        for _ in 0 ..< 5 { state.perform(.biggerText) }
        let bigger = await size()
        for _ in 0 ..< 8 { state.perform(.smallerText) }
        let smaller = await size()
        state.perform(.defaultText)
        let again = await size()
        check(standard == 14 && bigger == 19 && smaller == 11 && again == 14,
              "The field is as large as the bubble it becomes, and ⌘+, ⌘− and ⌘0 change it: \(standard), \(bigger), \(smaller), \(again)")
    }
}

extension Tests {
    static func renderComposer(_ state: PickerState, _ suffix: String, render: (AnyView, String, CGSize) throws -> Void) throws {
        let folder = state.projects.first { $0.path.hasSuffix("/coffee-store") }?.path ?? state.projects[0].path
        let terminals = state.terminals
        terminals.effects = ChatEffects(active: { true }, bounce: {}, badge: { _ in }, bell: { _ in })
        state.recent = [large: Speed(generation: 47, prompt: 1180)]
        let before = state.catalog.models
        defer { state.catalog.models = before }
        let long = "Qwen3-Coder-Next-80B-A3B-Instruct-MLX-oQ4e-mtp"
        for index in state.catalog.models.indices {
            state.catalog.models[index].traits = ModelTraits(vision: false, tools: true, thinking: true)
        }
        state.catalog.models.append(Model(id: long, alias: "", loaded: true, loading: false, favorite: false, limit: 262_144,
                                          reason: "", blocked: false, estimated: false, traits: ModelTraits(vision: false, tools: true, thinking: true)))
        let window = AnyView(PickerView(state: state).environment(\.terminalStandIn, AnyView(TerminalPlaceholder()))
            .environment(\.appearsActive, true))
        func spin(_ done: () -> Bool) {
            let end = Date().addingTimeInterval(5)
            while !done(), Date() < end { RunLoop.current.run(until: Date().addingTimeInterval(0.01)) }
        }
        func rest(_ seconds: Double = 0.2) { RunLoop.current.run(until: Date().addingTimeInterval(seconds)) }
        let recorded = recordedClaudeCommands()
        let commands = ChatCommand.claude(recorded.commands, skills: recorded.skills)
        var engine = FakeChatEngine(harness: "claude")
        func chat(_ message: String?, model: String? = nil, folder: String = folder, permission: ChatPermission = .acceptEdits, events: [ChatEvent] = []) -> (OpenChat, ChatSessionController) {
            engine = FakeChatEngine(harness: "claude")
            let engine = engine
            let chat = OpenChat.still(folder: folder, model: model ?? large, tool: "claude", mode: message == nil ? .new : .resume, phase: .running,
                                      title: message ?? "", engine: state.engine)
            if message != nil { chat.note(session: "7d1c2b3a-4f5e-4a6b-8c7d-9e0f1a2b3c4d") }
            terminals.add(chat)
            let conversation = ChatSessionController(harness: "claude", folder: folder, model: model ?? large, permission: permission,
                                                     session: chat.session) { _ in engine }
            chat.enterChat(conversation, resting: false)
            conversation.recorded = message != nil
            conversation.load(nil)
            if let message {
                Task { try? await conversation.send(message) }
                spin { conversation.status == .working }
            } else {
                conversation.begin()
                spin { conversation.phase == .running }
            }
            Task {
                await engine.say(.commands(commands))
                for event in events { await engine.say(event) }
            }
            spin { !conversation.commands.isEmpty && conversation.items.count >= min(1, events.count) }
            rest(0.15)
            conversation.turnBegan = message == nil ? nil : Date().addingTimeInterval(-41)
            return (chat, conversation)
        }
        /// The composer's foot as a mode that keeps to the folder would have it, at the three widths, with what it can hold.
        func folderMode(_ chat: OpenChat, _ conversation: ChatSessionController) throws {
            let mode = ChatPermissionMode(permission: ChatPermission(rawValue: "folder"), title: "Don't Ask in This Folder", symbol: "hand.raised.slash", mark: "lock.fill")
            func foot(_ width: CGFloat, _ sending: ChatComposerSend?) -> some View {
                VStack(alignment: .leading, spacing: 10) {
                    Text("Then check it on a phone.").font(.system(size: 14))
                    ChatComposerFoot(state: state, chat: chat, conversation: conversation, mode: mode, running: true, sending: sending, attach: {}, send: {})
                }
                .padding(.horizontal, 14).padding(.top, 12).padding(.bottom, 9).frame(width: width).chatLifted(radius: ChatRadius.composer)
            }
            let size = CGSize(width: 720, height: 600)
            try render(AnyView(VStack(alignment: .leading, spacing: 16) {
                foot(672, .deny)
                foot(672, nil)
                foot(392, .deny)
                foot(392, .queue)
                foot(312, .deny)
                foot(312, nil)
            }.padding(24).frame(width: size.width, height: size.height, alignment: .topLeading).background(ChatColumn.page)), "Composer-FolderMode-" + suffix, size)
        }
        /// The conversation alone, as wide as it is beside the browser.
        func alone(_ chat: OpenChat, _ conversation: ChatSessionController, _ name: String, _ size: CGSize) throws {
            try render(AnyView(ChatConversationView(state: state, chat: chat, conversation: conversation).environment(\.appearsActive, true)
                                .frame(width: size.width, height: size.height)), name + "-" + suffix, size)
        }
        let edit = DiffModel.replacing("  return subtotal + shipping(cart);\n", with: "  const total = subtotal - discount + shipping(cart);\n  return Math.round(total * 100) / 100;\n",
                                       path: folder + "/src/lib/cart.ts", line: 42)
        let editing: [ChatEvent] = [
            .text(id: "said", "`cartTotal()` works out the discount, then returns `subtotal + shipping`, so the discount never reaches the total. I’ll take it off and round to cents."),
            .toolStarted(id: "edit-1", name: "Edit", kind: .edit, title: folder + "/src/lib/cart.ts"),
            .toolInput(id: "edit-1", #"{"file_path":"\#(folder)/src/lib/cart.ts"}"#),
            .toolUpdated(id: "edit-1", ChatToolUpdate(diffs: [edit])),
            .toolFinished(id: "edit-1", output: "The file has been updated.", failed: false)]
        let testing: [ChatEvent] = [
            .toolStarted(id: "bash-2", name: "Bash", kind: .execute, title: "npm test -- cart"),
            .toolInput(id: "bash-2", #"{"command":"npm test -- cart","description":"Run the cart tests"}"#)]
        func usage(_ k: Int) -> ChatEvent { .usage(ChatUsage(input: 1200, cachedInput: 2_000, output: 310, context: k * 1024, window: 128 * 1024)) }

        let todos: [ChatTodo] = [ChatTodo(text: "Take the discount off before the shipping", status: .done), ChatTodo(text: "Round each line to the cent", status: .active),
                                 ChatTodo(text: "Add tests for WELCOME20", status: .pending), ChatTodo(text: "Write a line for the changelog", status: .pending)]
        // What a reply costs while it streams, with the composer and the strips over it: the main thread's own time.
        func measure() throws {
            guard suffix == "Light" else { return }
            for round in 1 ... 6 {
                // Odd: a usual column. Even: beside the browser, the context nearly full.
                let narrow = round.isMultiple(of: 2)
                let engine = FakeChatEngine(harness: "claude")
                let shown = OpenChat.still(folder: folder, model: large, tool: "claude", mode: .resume, phase: .running, title: "Long", engine: state.engine)
                terminals.add(shown)
                let talk = ChatSessionController(harness: "claude", folder: folder, model: large, permission: .acceptEdits, session: "s") { _ in engine }
                shown.enterChat(talk, resting: false)
                talk.load(nil)
                Task { try? await talk.send("Tell me") }
                spin { talk.status == .working }
                Task { for event in editing + [.plan(id: "todo-1", todos), usage(narrow ? 115 : 54)] { await engine.say(event) } }
                spin { talk.pinnedPlan != nil }
                let host = NSWindow(contentRect: NSRect(x: 0, y: 0, width: narrow ? 420 : 760, height: 800), styleMask: .borderless, backing: .buffered, defer: false)
                host.isReleasedWhenClosed = false
                host.contentView = NSHostingView(rootView: ChatConversationView(state: state, chat: shown, conversation: talk).environment(\.appearsActive, true))
                rest(0.5)
                func spent() -> Double { var t = timespec(); clock_gettime(CLOCK_THREAD_CPUTIME_ID, &t); return Double(t.tv_sec) + Double(t.tv_nsec) / 1e9 }
                let began = spent()
                for index in 0 ..< 300 {
                    Task { await engine.say(.textDelta(id: "long", " word\(index)")) }
                    rest(0.004)
                }
                rest(0.3)
                print(String(format: "MEASURE %@: %.0f ms of the main thread for 300 deltas", narrow ? "narrow" : "usual", (spent() - began) * 1000))
                host.contentView = nil
                host.close()
                terminals.close(shown)
            }
        }
        // What a key costs in a long chat: the main thread's own time for each, with 120 turns over the composer.
        func typing() throws {
            guard suffix == "Light" else { return }
            let (long, talk) = chat("Tell me", events: editing + [.plan(id: "todo-1", todos), .turnEnded(.endTurn, usage: nil)])
            spin { talk.status == .idle }
            for turn in 1 ... 120 {
                let engine = engine
                Task { try? await talk.send("Message \(turn)"); for event in [ChatEvent.text(id: "t\(turn)", "An answer of **two** lines, with `code` in it.\n\nAnd another."), .turnEnded(.endTurn, usage: nil)] { await engine.say(event) } }
                spin { talk.turns.count == turn + 1 && talk.status == .idle }
            }
            let host = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 760, height: 800), styleMask: .borderless, backing: .buffered, defer: false)
            host.isReleasedWhenClosed = false
            host.contentView = NSHostingView(rootView: ChatConversationView(state: state, chat: long, conversation: talk).environment(\.appearsActive, true))
            rest(1)
            func spent() -> Double { var t = timespec(); clock_gettime(CLOCK_THREAD_CPUTIME_ID, &t); return Double(t.tv_sec) + Double(t.tv_nsec) / 1e9 }
            for round in 1 ... 4 {
                talk.draft = ""
                rest(0.3)
                let began = spent()
                for index in 0 ..< 200 {
                    talk.draft += index % 6 == 5 ? " " : "a"
                    rest(0.004)
                }
                rest(0.1)
                print(String(format: "MEASURE typing %d: %.2f ms of the main thread for a key", round, (spent() - began) * 1000 / 200))
            }
            host.contentView = nil
            host.close()
            terminals.close(long)
        }
        if ProcessInfo.processInfo.environment["SHELLSTAR_MEASURE"] == "only" { try measure(); try typing(); return }
        // A new chat, with nothing in it.
        let (fresh, freshly) = chat(nil, permission: .ask)
        state.show(fresh)
        rest(0.4)
        try render(window, "ChatView-CmpEmpty-" + suffix, Self.chatViewSize)
        try alone(fresh, freshly, "Composer-EmptyNarrow", CGSize(width: 440, height: 520))
        try alone(fresh, freshly, "Composer-EmptyLeast", CGSize(width: 360, height: 520))
        // The commands over the narrowest composer, and over a usual one.
        freshly.draft = "/"
        try alone(fresh, freshly, "Composer-SlashLeast", CGSize(width: 360, height: 520))
        try alone(fresh, freshly, "Composer-Slash", CGSize(width: 720, height: 520))
        freshly.draft = ""
        // What fills the context, over the same two.
        freshly.requestedPanel = .usage
        try alone(fresh, freshly, "Composer-UsageLeast", CGSize(width: 360, height: 560))
        freshly.requestedPanel = .usage
        try alone(fresh, freshly, "Composer-Usage", CGSize(width: 720, height: 560))
        terminals.close(fresh)
        // A chat that goes in circles.
        let (circling, circles) = chat("Fix the contrast of the buttons.", events: testing)
        spin { circling.activity == .working }
        for _ in 0 ..< 5 {
            circling.hookReported(HookReport(step: HookStep(name: "Bash", command: "npm run test:contrast", call: "contrast", failed: true, error: "e")))
        }
        state.show(circling)
        rest()
        try render(window, "ChatView-CmpStuck-" + suffix, Self.chatViewSize)
        try alone(circling, circles, "Composer-StuckNarrow", CGSize(width: 440, height: 520))
        try alone(circling, circles, "Composer-StuckLeast", CGSize(width: 360, height: 520))
        terminals.close(circling)
        // A folder that waits for the person's trust.
        let asking = OpenChat.still(folder: folder, model: large, tool: "claude", phase: .starting, title: "")
        terminals.add(asking)
        let trust = ChatSessionController(harness: "claude", folder: folder, model: large) { _ in FakeChatEngine() }
        trust.gate = ChatFolderGate(ask: { ChatFolderTrust(harness: $0, folder: $1, found: [".claude/settings.json", ".mcp.json"]) }, keep: { _ in })
        asking.enterChat(trust, resting: false)
        trust.load(nil)
        trust.begin()
        try alone(asking, trust, "Composer-Trust", CGSize(width: 720, height: 420))
        try alone(asking, trust, "Composer-TrustLeast", CGSize(width: 360, height: 420))
        terminals.close(asking)
        // The same in a repository with changes.
        state.select(state.projects[0])
        let (reposed, _) = chat(nil, folder: state.projects[0].path, permission: .ask)
        state.show(reposed)
        spin { state.repository?.changes != nil }
        rest(0.4)
        try render(window, "ChatView-CmpEmptyRepo-" + suffix, Self.chatViewSize)
        terminals.close(reposed)

        // Words typed while a turn runs.
        let (running, runs) = chat("Find out why and fix it, then run the cart tests.", events: editing + testing + [usage(54)])
        state.show(running)
        rest()
        runs.draft = "Then check it on a phone-sized window too."
        rest()
        try render(window, "ChatView-CmpTyping-" + suffix, Self.chatViewSize)
        // Two of them queued.
        runs.draft = ""
        runs.queued = [ChatQueuedMessage(text: "Then check it on a phone-sized window too."), ChatQueuedMessage(text: "And write a line for the changelog.")]
        rest()
        try render(window, "ChatView-CmpQueue-" + suffix, Self.chatViewSize)
        terminals.close(running)

        // A file from outside the project, for a chat that is kept to it, and what is said of a folder.
        let (given, takes) = chat("Fix the total, then run the cart tests.", events: editing + [.turnEnded(.endTurn, usage: nil)])
        spin { takes.status == .idle }
        takes.turnBegan = nil
        let report = FileManager.default.temporaryDirectory.appendingPathComponent("Totals from accounting.csv")
        try? Data(repeating: 65, count: 18_400).write(to: report)
        takes.keptTo = { KeptFiles(readable: [folder], into: "/nowhere", tells: false, aside: true) }
        takes.attachments = [ChatAttachment(path: report.path, kind: .file)]
        takes.draft = "Use these totals."
        state.show(given)
        rest(0.3)
        try alone(given, takes, "Composer-CopyWide", CGSize(width: 720, height: 420))
        takes.attachmentNote = LooseFiles.shut("Invoices", aside: true)
        try alone(given, takes, "Composer-CopyLeast", CGSize(width: 360, height: 560))
        terminals.close(given)

        // A message that waits for the engine, while a chat in another project has it.
        let (ahead, _) = chat("Update the button docs", folder: state.projects[1].path, events: testing)
        spin { ahead.activity == .working }
        let (held, waits) = chat("Fix the total, then run the cart tests.", events: editing + [.turnEnded(.endTurn, usage: nil)])
        spin { waits.status == .idle }
        waits.turnBegan = nil
        waits.queued = [ChatQueuedMessage(text: "Then check it on a phone-sized window too.")]
        waits.held = ChatHeld(ahead: .chats("design-system", more: 0), since: Date() - 72)
        state.show(held)
        rest(0.3)
        try render(window, "ChatView-TurnsWaiting-" + suffix, Self.chatViewSize)
        try alone(held, waits, "Composer-TurnsNarrow", CGSize(width: 440, height: 520))
        try alone(held, waits, "Composer-TurnsLeast", CGSize(width: 360, height: 520))
        waits.queued.append(ChatQueuedMessage(text: "And write a line for the changelog."))
        waits.held = ChatHeld(ahead: .chats("design-system", more: 1), since: Date() - 72)
        try alone(held, waits, "Composer-TurnsTwo", CGSize(width: 720, height: 520))
        waits.queued.removeLast()
        waits.held = ChatHeld(ahead: .benchmark(about: "25 min"), since: Date() - 72)
        try alone(held, waits, "Composer-TurnsBenchmark", CGSize(width: 720, height: 520))
        try alone(held, waits, "Composer-TurnsBenchmarkLeast", CGSize(width: 360, height: 520))
        terminals.close(held)
        terminals.close(ahead)

        // Words typed while a card waits: Return refuses the card with them.
        let (refusing, asks) = chat("Find out why and fix it, then run the cart tests.", events: editing + testing + [
            .toolUpdated(id: "bash-2", ChatToolUpdate(status: .pending)),
            .approval(id: "ask-1", ChatApproval(tool: "bash-2", kind: .execute, summary: "Run npm test -- cart", detail: "Run the cart tests",
                                                options: [.once, .session, .always, .deny])), usage(54)])
        spin { asks.pendingApproval != nil }
        state.show(refusing)
        rest()
        asks.draft = "Use vitest run, not npm test."
        rest()
        try render(window, "ChatView-CmpRefuse-" + suffix, Self.chatViewSize)
        terminals.close(refusing)

        // Everything that can dock over the composer at once: a plan, the turn's changes, a context nearly full, and a queue.
        let (stacked, stack) = chat("Fix the total, then run the cart tests.", events: editing + [.plan(id: "todo-1", todos)] + testing + [usage(115)])
        spin { stack.pinnedPlan != nil }
        stack.queued = [ChatQueuedMessage(text: "Then check it on a phone-sized window too.")]
        state.show(stacked)
        rest(0.3)
        try render(window, "ChatView-CmpStack-" + suffix, Self.chatViewSize)
        try alone(stacked, stack, "Composer-StackNarrow", CGSize(width: 440, height: 700))
        try alone(stacked, stack, "Composer-StackLeast", CGSize(width: 360, height: 700))
        stack.folds.flip(ChatPlanStrip.fold)
        rest(0.4)
        try render(window, "ChatView-CmpStackOpen-" + suffix, Self.chatViewSize)
        stack.folds.flip(ChatPlanStrip.fold)
        // The turn is over: the context's notice comes, and with words to send its button is not blue.
        stack.queued = []
        let ending = engine
        Task { await ending.say(.turnEnded(.endTurn, usage: nil)) }
        spin { stack.status == .idle }
        rest(0.3)
        try render(window, "ChatView-CmpContext-" + suffix, Self.chatViewSize)
        try alone(stacked, stack, "Composer-ContextNarrow", CGSize(width: 440, height: 700))
        try alone(stacked, stack, "Composer-ContextLeast", CGSize(width: 360, height: 700))
        // With Increase Contrast.
        stack.draft = "And tell me when it is done."
        rest()
        try render(AnyView(ChatConversationView(state: state, chat: stacked, conversation: stack).environment(\.appearsActive, true)
                            .environment(\._colorSchemeContrast, .increased).frame(width: 720, height: 700)),
                   "Composer-StackContrast-" + suffix, CGSize(width: 720, height: 700))
        terminals.close(stacked)

        // Beside the browser, with a long model name.
        let (narrow, tight) = chat("Fix the total, then run the cart tests.", model: long, events: editing + testing + [usage(54)])
        tight.draft = "Then check it on a phone-sized window too."
        state.show(narrow)
        rest()
        try alone(narrow, tight, "Composer-Narrow", CGSize(width: 440, height: 520))
        try alone(narrow, tight, "Composer-Least", CGSize(width: 360, height: 520))
        try alone(narrow, tight, "Composer-Wide", CGSize(width: 1100, height: 520))
        try folderMode(narrow, tight)
        terminals.close(narrow)
        state.recent = [:]
        state.select(state.projects[0])
    }
}
