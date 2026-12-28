import AppKit
import SwiftUI

extension Tests {
    /// A command while the chat is at work, while a question waits, and from the queue: what the app can do happens at once and
    /// says so, what the harness does itself waits and says that, and none goes to the model as words or answers a question.
    /// SHELLSTAR_TEST_ONLY=commandways, and part of chatcommands.
    static func chatCommandWays(_ root: URL) async throws {
        commandChoice()
        commandLists()
        try await commandAtWork(root)
        await commandTyped(root)
        try await commandCost()
    }

    /// What Return runs in the `/` menu.
    private static func commandChoice() {
        let here = CGPoint(x: 300, y: 200), there = CGPoint(x: 300, y: 220)
        var choice = ChatMenuChoice()
        choice.point(at: 1, for: "s", pointer: here)
        choice.choose(0, for: "status", pointer: here)
        choice.point(at: 1, for: "status", pointer: here)
        check(choice.row(for: "status") == 0, "A pointer at rest where the menu comes up chooses no row of it: Return runs what was typed")
        choice.point(at: 1, for: "status", pointer: there)
        check(choice.row(for: "status") == 1, "One that moves over a row chooses it")
        choice.choose(2, for: "status", pointer: there)
        choice.point(at: 1, for: "status", pointer: there)
        check(choice.row(for: "status") == 2, "and the arrows go on from there, also as the rows move under it")
        choice.begin(for: "stat", pointer: there)
        check(choice.row(for: "stat", first: 3) == 3 && choice.row(for: "stat", first: -1) == -1, "A list that has just come up has the row it chose by itself, or none")
        choice.point(at: 1, for: "stat", pointer: there)
        check(choice.row(for: "stat", first: -1) == -1, "also under a pointer at rest")
        check([(-1, 1), (-1, -1), (0, -1), (4, 1)].map { ChatComposerKeys.moved($0.0, by: $0.1, count: 5) } == [0, 4, 4, 0], "From none the arrows go to the first and to the last")
        check(choice.row(for: "statusl") == 0 && choice.row(for: nil) == 0, "A row chosen in one list is not the next one's: a fast Return comes before the list")
    }

    private static func commandLists() {
        let listed = [ChatCommand(name: "usage-report", description: "", kind: .skill, source: .user), ChatCommand(name: "memory-care", description: "", kind: .skill, source: .user),
                      ChatCommand(name: "usage", description: "", aliases: ["cost", "stats"], kind: .engine), ChatCommand(name: "cost-plan", description: "", kind: .skill, source: .project),
                      ChatCommand(name: "effort", description: "", argumentHint: "<low|medium|high>", kind: .engine)]
        let claude = ChatCommand.menu(engine: listed, harness: "claude"), codex = ChatCommand.menu(engine: ChatCommand.codex, harness: "codex")
        func first(_ word: String, _ list: [ChatCommand]) -> String? { ChatSlashMenu(commands: list, query: word).rows.first?.command.name }
        check(["usage", "cost", "memory", "status", "help"].map { first($0, claude) } == ["usage", "usage", "memory", "status", "help"],
              "A name typed in full is the first match, also one that only the terminal has: \(["usage", "cost", "memory", "status", "help"].map { first($0, claude) ?? "-" })")
        func kind(_ word: String, _ list: [ChatCommand]) -> ChatCommand.Kind? { list.first { $0.named(word) }?.kind }
        check(kind("effort", claude) == .app(.effort) && kind("effort", codex) == .app(.effort) && kind("cost", claude) == .engine && kind("context", claude) == .app(.usage)
              && kind("cost", codex) == .app(.usage) && kind("usage", codex) == .app(.usage) && kind("help", claude) == .terminal,
              "/effort is the app's in every harness, /usage and /cost where the harness has none, and /help is the terminal's")
    }

    @MainActor private static func commandAtWork(_ root: URL) async throws {
        let engine = FakeEngine(kind: .omlx, answer: { _ in Catalog(state: .timeout) })
        let state = PickerState(store: Store(root.appendingPathComponent("command-ways")), handoff: { _ in }, chats: { _ in [] },
                                fetch: { _, _ in Catalog(state: .timeout) }, services: inert, engines: { _, _ in engine })
        let folder = root.appendingPathComponent("command-ways-project").path, key = "claude\u{0}" + folder
        ChatSessionController.remembered[key] = [
            ChatCommand(name: "compact", description: "", argumentHint: "<optional custom summarization instructions>", kind: .engine),
            ChatCommand(name: "clear", description: "", kind: .engine), ChatCommand(name: "config", description: "", argumentHint: "key=value", kind: .engine),
            ChatCommand(name: "usage", description: "", aliases: ["cost", "stats"], kind: .engine), ChatCommand(name: "tidy", description: "", kind: .skill, source: .project),
        ]
        defer { ChatSessionController.remembered[key] = nil }
        let fake = FakeChatEngine(efforts: ["low", "medium", "high"], standing: .init(now: "medium", own: "medium", returns: true), steers: true, takesWords: true)
        let conversation = ChatSessionController(harness: "claude", folder: folder, model: large, session: nil) { _ in fake }
        let chat = OpenChat.still(folder: folder, model: large, tool: "claude", mode: .new, phase: .running, activity: .idle)
        chat.enterChat(conversation, resting: true)
        state.terminals.add(chat)
        /// What Return does with `words` in the composer.
        func give(_ words: String) async {
            conversation.draft = words
            ChatComposer.send(state: state, chat: chat)
            try? await Task.sleep(for: .milliseconds(60))
        }
        /// What reached the harness since the last time.
        var heard = 0
        func said() async -> [String] {
            let all = await fake.asked
            defer { heard = all.count }
            return Array(all[heard...])
        }
        func notes() -> [String] {
            conversation.transcript.turns.flatMap(\.items).compactMap { if case .notice(let note) = $0.content { note.text } else { nil } }
        }
        func queue() -> [String] { conversation.queued.map(\.text) }
        func panel() -> ChatPanel? { defer { conversation.requestedPanel = nil }; return conversation.requestedPanel }
        func ends(_ stop: ChatTurn.Stop = .endTurn) async { await fake.say(.turnEnded(stop, usage: nil)); try? await Task.sleep(for: .milliseconds(120)) }

        try await conversation.send("Start")
        _ = await commandSoon { conversation.status == .working }
        _ = await said()
        await fake.costs("Estimated cost: $0.01\nUsage by model: 4k")
        // In the middle of a turn, and while its question waits, the app's own answer at once.
        for waits in [false, true] {
            if waits {
                await fake.say(.question(id: "q", ChatQuestion(parts: [.init(text: "Which?", choices: [.init(label: "This")])])))
                _ = await commandSoon { conversation.question == "q" }
            }
            let place = waits ? "while a question waits" : "in the middle of a turn"
            var opened: [ChatPanel?] = []
            for word in ["/status", "/context", "/model", "/effort", "/permissions", "/mcp", "/resume"] { await give(word); opened.append(panel()) }
            check(opened == [.status, .usage, .model, .effort, .permissions, .mcp, .resume] && queue().isEmpty, "\(place): the app's panels open at once: \(opened)")
            let before = notes().count
            await give("/cost")
            await give("/effort Low")
            await give("/model other-model")
            let told = Array(notes().dropFirst(before)), asked = await said()
            check(asked == ["cost", "effort low", "model other-model"] && told == ["Estimated cost: $0.01\nUsage by model: 4k", "Effort: Low.", "Model: other-model, from the next message on."],
                  "\(place): /cost, /effort and /model do what they say, and a line says so: \(asked), \(told)")
            await give("/effort enormous")
            check(conversation.refusal?.contains("Low, Medium, and High") == true && conversation.draft == "/effort enormous", "\(place): an effort there is not says which there are: \(conversation.refusal ?? "-")")
            conversation.draft = ""
            for word in ["/compact", "/clear", "/config a=b", "/tidy"] { await give(word) }
            check(queue() == ["/compact", "/clear", "/config a=b", "/tidy"] && conversation.draft.isEmpty, "\(place): what the harness does itself waits in the queue: \(queue())")
            await give("/memory")
            check(conversation.refusal?.contains("terminal") == true && conversation.draft == "/memory", "\(place): what only the terminal has says so, and stays in the field")
            conversation.draft = ""
            let reached = await said()
            check(reached.isEmpty && (!waits || conversation.question == "q"), "\(place): none of these reaches the harness, or answers the question: \(reached)")
            if !waits { conversation.queued = [] }
        }
        // A harness that doesn't know the question about the cost gets the command after the turn.
        await fake.costs(nil)
        conversation.queued = []
        await give("/usage")
        check(queue() == ["/usage"], "A harness that can't be asked what it cost gets the command once the turn has ended")

        // Send Now: the turn is stopped for a command, with a question in it too, and it is never words or an answer.
        conversation.queued = []
        for words in ["Later", "/clear"] { conversation.draft = words; conversation.queue() }
        try await conversation.sendNow(conversation.queued[1].id)
        _ = await commandSoon { await fake.asked.last == "send /clear" }
        var asked = await said()
        check(asked == ["interrupt", "send /clear"] && queue() == ["Later"], "Send Now on a command stops the turn and runs it: \(asked), \(queue())")
        // At the turn's end each command goes alone, and words together; one the app doesn't know goes alone too.
        conversation.queued = []
        for words in ["One", "Two", "/tidy", "/nosuch thing", "Three"] { conversation.draft = words; conversation.queue() }
        for _ in 1 ... 4 { await ends(); _ = await commandSoon { conversation.status == .working } }
        asked = await said()
        check(asked == ["send One\n\nTwo", "send /tidy", "send /nosuch thing", "send Three"], "At the end of the turn a command goes alone: \(asked)")
        // Stop: a command alone comes back into the field; among words it stays, for the person to send.
        await give("/compact")
        await conversation.stop()
        _ = await commandSoon { conversation.status == .idle }
        check(conversation.draft == "/compact" && queue().isEmpty, "Stop gives a command back: \(conversation.draft.debugDescription)")
        conversation.draft = ""
        try await conversation.send("Again")
        _ = await commandSoon { conversation.status == .working }
        for words in ["/clear", "Then this"] { conversation.draft = words; conversation.queue() }
        await conversation.stop()
        _ = await commandSoon { conversation.status == .idle }
        check(conversation.draft == "Then this" && queue() == ["/clear"] && conversation.resting, "Among words it stays, and is not lost in them: \(conversation.draft.debugDescription), \(queue())")
        conversation.queued = []
        conversation.draft = ""
        _ = await said()
        // At rest a command of the harness's goes at once.
        await give("/tidy up")
        asked = await said()
        check(asked == ["send /tidy up"] && queue().isEmpty, "At rest it goes at once: \(asked)")
        await conversation.end()
        state.terminals.close(chat)
    }

    /// Typed so fast, or on a Mac so busy, that SwiftUI draws nothing between the first letter and Return.
    @MainActor private static func commandTyped(_ root: URL) async {
        let engine = FakeEngine(kind: .omlx, answer: { _ in Catalog(state: .timeout) })
        let state = PickerState(store: Store(root.appendingPathComponent("command-typed")), handoff: { _ in }, chats: { _ in [] },
                                fetch: { _, _ in Catalog(state: .timeout) }, services: inert, engines: { _, _ in engine })
        let folder = root.appendingPathComponent("command-typed-project").path, fake = FakeChatEngine(efforts: ["low", "high"])
        ChatSessionController.remembered["claude\u{0}" + folder] = [
            ChatCommand(name: "compact", description: "", argumentHint: "<optional custom summarization instructions>", kind: .engine)]
        defer { ChatSessionController.remembered["claude\u{0}" + folder] = nil }
        let conversation = ChatSessionController(harness: "claude", folder: folder, model: large, session: nil) { _ in fake }
        let chat = OpenChat.still(folder: folder, model: large, tool: "claude", mode: .new, phase: .running, activity: .idle)
        chat.enterChat(conversation, resting: true)
        state.terminals.add(chat)
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 720, height: 400), styleMask: [.titled], backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        let composer = NSHostingView(rootView: ChatComposer(state: state, chat: chat, conversation: conversation))
        window.contentView = composer
        let writing = ChatComposerKeys.writing
        ChatComposerKeys.writing = { window.firstResponder as? NSTextView }
        defer { ChatComposerKeys.writing = writing; window.contentView = nil; window.close(); state.terminals.close(chat) }
        func field() -> NSView? {
            func find(_ view: NSView) -> NSView? {
                if let field = view as? NSTextField, field.isEditable { return field }
                if let text = view as? NSTextView, text.isEditable { return text }
                return view.subviews.lazy.compactMap(find).first
            }
            return find(composer)
        }
        _ = await commandSoon { composer.layoutSubtreeIfNeeded(); return field() != nil }
        window.makeFirstResponder(field())
        try? await Task.sleep(for: .milliseconds(200))
        func shown() -> String { (window.firstResponder as? NSTextView)?.string ?? "no text has the keys" }
        /// All of it in one go, with nothing drawn between.
        func type(_ words: String) {
            for letter in words {
                window.sendEvent(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil,
                                                  characters: String(letter), charactersIgnoringModifiers: String(letter), isARepeat: false, keyCode: letter == "\r" ? 36 : 0)!)
            }
        }
        func notes() -> [String] { conversation.transcript.turns.flatMap(\.items).compactMap { if case .notice(let note) = $0.content { note.text } else { nil } } }
        var after: [String] = []
        for level in ["Low", "High"] {
            type("/effort \(level)\r")
            _ = await commandSoon { notes().last == "Effort: \(level)." }
            try? await Task.sleep(for: .milliseconds(150))
            after.append(shown())
        }
        check(notes() == ["Effort: Low.", "Effort: High."] && after == ["", ""] && conversation.draft.isEmpty,
              "A command typed and run at once leaves the field, and the next one runs too: \(notes()), \(after), \(conversation.refusal ?? "-")")
        // The first Return runs /compact and opens /effort: they once wrote themselves into the field again, with a space.
        type("/compact\r")
        _ = await commandSoon { await fake.asked.last == "send /compact" }
        try? await Task.sleep(for: .milliseconds(150))
        let compact = (await fake.asked.last, shown(), conversation.draft)
        await fake.say(.turnEnded(.endTurn, usage: nil))
        _ = await commandSoon { conversation.status == .idle }
        let before = await fake.asked.count
        type("/effort\r")
        try? await Task.sleep(for: .milliseconds(250))
        let bare = (await fake.asked.count - before, shown(), conversation.draft)
        check(compact == ("send /compact", "", "") && bare == (0, "", "") && conversation.refusal == nil, "/compact and /effort alone do what they do at the first Return: \(compact), \(bare)")
        // A message as well, and what is typed right behind its Return stays.
        type("Say hello\rAnd th")
        _ = await commandSoon { await fake.asked.last == "send Say hello" }
        try? await Task.sleep(for: .milliseconds(150))
        let message = shown()
        check(await fake.asked.last == "send Say hello" && message == "And th" && conversation.draft == "And th", "So does a message, and what is typed behind it stays: \(message.debugDescription), \(conversation.draft.debugDescription)")
        await conversation.end()
    }

    /// Claude Code is asked for the cost beside the turn, and only once more in the old way where it doesn't know that.
    @MainActor private static func commandCost() async throws {
        let link = CommandLink(), engine = ClaudeStreamEngine(patience: .seconds(2)) { _, _ in link.claude }
        async let started: Void = engine.start(ChatStart(folder: "/Users/person/cost-project", model: "m", permission: .ask))
        if let id = await link.request("initialize") { link.play(#"{"type":"control_response","response":{"subtype":"success","request_id":"\#(id)","response":{"commands":[]}}}"#) }
        try await started
        async let cost = engine.cost()
        guard let id = await link.request("get_session_cost") else { return check(false, "Claude Code is asked what the conversation cost") }
        link.play(#"{"type":"control_response","response":{"subtype":"success","request_id":"\#(id)","response":{"text":"Estimated cost:  $0.02\nUsage by model:"}}}"#)
        let words = try await cost
        check(words == "Estimated cost:  $0.02\nUsage by model:", "Claude Code says what the conversation cost while a turn runs: \(words ?? "-")")
        await engine.stop()
    }
}
