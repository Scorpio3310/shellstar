import AppKit
import SwiftUI
import Synchronization

// The first message of a chat stands in the conversation from Return on, in one row, while its harness starts (ChatWay.swift). Part of
// SHELLSTAR_TEST_ONLY=underway. SHELLSTAR_WAY_PICTURES=<folder> has the window drawn there at each step, light and dark.

extension Tests {
    /// Opens once, for all that wait at it.
    @MainActor final class WayGate {
        private var open = false, waiting: [CheckedContinuation<Void, Never>] = []
        func wait() async { if !open { await withCheckedContinuation { waiting.append($0) } } }
        func go() { open = true; waiting.forEach { $0.resume() }; waiting = [] }
    }
    private static func soon(_ limit: Duration = .seconds(20), _ done: () async -> Bool) async -> Bool {
        let clock = ContinuousClock(), end = clock.now + limit
        while await !done() {
            if clock.now >= end { return false }
            try? await Task.sleep(for: .milliseconds(5))
        }
        return true
    }
    private static func words(_ turns: [ChatTurn]) -> [String] {
        turns.flatMap(\.items).compactMap { if case .user(let message) = $0.content { message.text } else { nil } }
    }
    private static func sent(_ engine: FakeChatEngine?) async -> [String] { await engine?.asked.filter { $0.hasPrefix("send ") } ?? [] }
    /// A chat whose harness starts once the gate is open, or not, for the words that `why` has by then.
    @MainActor private final class Starts {
        var gate = WayGate(), why: String?
        let talk: ChatSessionController
        init(_ harness: String, saysLate: Bool = false, waits: Bool = false, session: String? = nil) {
            let box = Shared<[FakeChatEngine]>([])
            made = box
            talk = ChatSessionController(harness: harness, folder: "/tmp", model: "m", session: session) { _ in
                let engine = FakeChatEngine(harness: harness, saysLate: saysLate, waits: waits)
                box.update { $0.append(engine) }
                return engine
            }
            talk.recorded = false
            talk.load(nil)
            talk.startRefusal = { [weak self] in
                guard let self else { return nil }
                await gate.wait()
                return why
            }
        }
        private let made: Shared<[FakeChatEngine]>
        var last: FakeChatEngine? { made.get().last }
        var count: Int { made.get().count }
        func send(_ words: String, _ files: [ChatAttachment] = []) {
            talk.draft = words
            talk.attachments = files
            Task.immediate { await talk.asked { try await talk.enter() } }
        }
        /// The column's last block of the person's: its row, and its words.
        var bubble: (row: String, words: String)? {
            for entry in ChatBlock.placed(talk.said).reversed() {
                if case .user(let item, let message) = entry.block { return (talk.rows.row(of: item.id), message.text) }
            }
            return nil
        }
        var line: String {
            guard let way = talk.way else { return talk.busy ? "turn" : "" }
            return way.failed.map { "failed: " + $0 } ?? ChatPhaseLine.before(way, talk, loads: false, at: way.began).now.text
        }
    }

    static func chatWays(_ root: URL) async throws {
        let listens = ChatSpoken.listens, says = ChatSpoken.says
        defer { (ChatSpoken.listens, ChatSpoken.says) = (listens, says) }
        try await wayRows()
        try await wayFails()
        try await wayTakenBack()
        try await wayOthers(root)
        try await wayQuit(root)
        try await wayDrawn(root)
        try await wayPictures(root)
    }

    /// From Return to the turn's end, in every harness.
    private static func wayRows() async throws {
        for harness in Harness.known.filter({ ChatSurface.begins($0.id) }) {
            let start = Starts(harness.id, saysLate: true, waits: harness.id == "codex"), talk = start.talk
            var rows: Set<String> = [], lines: [String] = [], hints: Set<String> = [], over = 0, lost = 0, idle = 0, rests = 0, moments = 0
            func look() {
                moments += 1
                if let bubble = start.bubble, bubble.words == "Which beans?" { rows.insert(bubble.row) } else { lost += 1 }
                if lines.last != start.line { lines.append(start.line) }
                hints.insert(talk.hint(harness.name))
                over += talk.waitingRows.count
                if !talk.onItsWay, !talk.busy { idle += 1 }
                if talk.stopRests { rests += 1 }
            }
            start.send("Which beans?")
            for _ in 0 ..< 40 { look(); await Task.yield() }
            check(lost == 0 && lines == ["Starting " + harness.name] && talk.status == .starting && talk.draft.isEmpty,
                  "\(harness.name): from Return on the message stands in the conversation, and the line says that it starts: \(lines), \(lost)")
            start.gate.go()
            while await !(start.last?.asked.contains("send Which beans?") ?? false), moments < 200_000 { look(); await Task.yield() }
            for _ in 0 ..< 40 { look(); await Task.yield() }
            await start.last?.says()
            while talk.turns.first?.items.isEmpty != false, moments < 400_000 { look(); await Task.yield() }
            look()
            await start.last?.say(.textDelta(id: "a", "Good beans."))
            _ = await soon { look(); return talk.turns.first?.items.count == 2 }
            check(rows.count == 1 && lost == 0 && over == 0 && idle == 0 && rests == 0,
                  "\(harness.name): one row from Return to the first word, never over the composer, and Stop is there at every moment: rows \(rows), lost \(lost), over \(over), idle \(idle) of \(moments)")
            check(hints.count == 1 && lines == ["Starting " + harness.name, "Working", "turn"], "\(harness.name): one hint in the field, and the line goes on in its place: \(hints), \(lines)")
            check(talk.way == nil && talk.said == talk.turns && words(talk.turns) == ["Which beans?"] && talk.queued.isEmpty, "\(harness.name): then it is the turn's own, once")
            await start.last?.say(.turnEnded(.endTurn, usage: nil))
            _ = await soon { !talk.busy }
            check(start.bubble.map { rows == [$0.row] } == true, "\(harness.name): and stands in the same row when the turn is over")
            await talk.end()
        }

        // The time counts from Return.
        let start = Starts("vibe"), talk = start.talk
        start.send("Which beans?")
        guard let began = talk.way?.began, let way = talk.way else { return check(false, "A message is on its way") }
        let early = ChatPhaseLine.before(way, talk, loads: false, at: began + 3), late = ChatPhaseLine.before(way, talk, loads: false, at: began + 21)
        check(early.now.text == "Starting Mistral Vibe" && early.time == "0:03" && late.now.text == "Starting Mistral Vibe takes longer than usual" && late.time == "0:21",
              "The line has the time since Return, and says when a start takes longer than usual: \(early.now.text) \(early.time ?? ""), \(late.now.text)")
        check(ChatPhaseLine.before(way, talk, loads: true, at: began + 3).now.text == "Loading model" && ChatPhaseLine.before(way, talk, loads: false, engine: "oMLX", at: began + 3).now.text == "Starting oMLX",
              "and what is known to hold the start up")
        talk.shell(slow: true)
        check(ChatPhaseLine.before(way, talk, loads: false, at: began).now.text == "Waiting for your shell’s startup files" && talk.waitWords == ChatSessionController.shellSlow,
              "as the person's shell, which no bar over the composer says too")
        talk.shell(slow: false)
        start.gate.go()
        _ = await soon { talk.turnBegan != nil }
        check(talk.turnBegan == began && talk.seen["user-1"] == way.sent, "The turn's line counts on from there, and the bubble says when it was sent")
        await talk.end()

        // What the app says of Hermes Agent under a first message has its place from Return on, and a note that comes as the program starts doesn't
        // push the message down.
        let hermes = Starts("hermes", saysLate: true), chat = hermes.talk, caveat = AcpHarness.caveat("hermes") ?? ""
        func column() -> [String] { ChatBlock.placed(chat.said).map { chat.rows.row(of: $0.id) } }
        hermes.send("Which beans?")
        let before = column()
        hermes.gate.go()
        _ = await soon { await hermes.last?.asked.contains("send Which beans?") == true }
        await hermes.last?.say(.notice(id: nil, ChatNote(level: .info, text: caveat)), .notice(id: "odd", ChatNote(level: .warning, text: "Another model runs.")))
        for _ in 0 ..< 100 { await Task.yield() }
        let during = column()
        await hermes.last?.says()
        _ = await soon { chat.way == nil && chat.turns.first?.items.count == 3 }
        check(before == ["sent-1", "sent-1-note"] && during == before && column() == before + ["odd"] && chat.turns.count == 1, "What is said as the harness starts stands under the message, each in its row: \(before), \(during), \(column())")
        await chat.end()
        // With no message it stands alone, as before.
        let idle = Starts("hermes"), quiet = idle.talk
        idle.gate.go()
        quiet.begin()
        _ = await soon { quiet.running }
        await idle.last?.say(.notice(id: nil, ChatNote(level: .info, text: caveat)))
        _ = await soon { quiet.turns.count == 1 }
        check(quiet.turns.first?.items.count == 1 && quiet.early.isEmpty, "In a chat without a message such a note comes as it did")
        await quiet.end()
    }

    /// Each way a start can fail: the message stays, once, under it stands why, and Try Again sends it once.
    private static func wayFails() async throws {
        func ends(_ talk: ChatSessionController) -> ChatProblem? {
            if case .problem(_, let problem)? = ChatBlock.ending(ChatBlock.placed(talk.said), phase: talk.phase, setup: talk.setup, unfollowed: talk.unfollowed, stands: talk.way?.why).last?.block { problem } else { nil }
        }
        let refused = "API Error: Connection error."
        for (harness, why) in [("claude", refused), ("codex", "The model server is out of memory"), ("pi", "The program ended at once"), ("vibe", "Authentication required"), ("opencode", refused)] {
            let start = Starts(harness), talk = start.talk, name = Harness.named(harness).name
            start.why = why
            start.send("Which beans?")
            let row = start.bubble?.row
            talk.draft = "Written meanwhile"
            start.gate.go()
            _ = await soon { talk.way?.failed != nil }
            for _ in 0 ..< 50 { await Task.yield() }
            check(words(talk.said) == ["Which beans?"] && start.bubble?.row == row && talk.draft == "Written meanwhile" && talk.queued.count == 1 && talk.waitingRows.isEmpty && !talk.onItsWay && talk.refusal == nil,
                  "\(name) that doesn't start: the message stays where it is and is nowhere else, and what is written stays too: \(words(talk.said)), \(talk.draft), \(talk.queued.count)")
            let problem = ends(talk)
            check(problem == (why.hasPrefix("Auth") ? .signIn(why) : .unstarted(why)) && problem?.words == why && ChatDockNotice.Moment.of(talk) == .failed
                  && problem?.title("X", engine: "oMLX") == (why == refused ? "oMLX did not answer" : problem?.title("X", engine: "oMLX")), "and under it stands why: \(String(describing: problem)), \(problem?.title(name, engine: "oMLX") ?? "")")
            check(await sent(start.last) == [], "Nothing was sent")
            // Pressed twice.
            start.why = nil
            talk.tryAgain()
            talk.tryAgain()
            check(start.line == "Starting " + name && start.bubble?.row == row && ends(talk) == nil, "Try Again has the line in the card's place at once: \(start.line)")
            _ = await soon { talk.turns.count == 1 }
            for _ in 0 ..< 50 { await Task.yield() }
            check(await sent(start.last) == ["send Which beans?"] && start.count == 2 && words(talk.said) == ["Which beans?"] && start.bubble?.row == row && talk.draft == "Written meanwhile",
                  "and sends the same message once, however often it is pressed, in the same row: \(await start.last?.asked ?? [])")
            await talk.end()
        }

        // It fails again, and its words go back into the field, before what is written there.
        let twice = Starts("goose"), talk = twice.talk
        twice.why = refused
        twice.gate.go()
        twice.send("Which beans?", [ChatAttachment(path: "/tmp/notes.md", kind: .file)])
        _ = await soon { talk.way?.failed != nil }
        talk.tryAgain()
        _ = await soon { talk.way?.failed != nil }
        check(words(talk.said) == ["Which beans?"] && talk.queued.count == 1 && talk.way?.message.attachments.count == 1, "One that fails again stands there once: \(talk.queued.count)")
        talk.draft = "And water?"
        talk.changeFailed()
        check(talk.draft == "Which beans?\n\nAnd water?" && talk.attachments.map(\.path) == ["/tmp/notes.md"] && talk.said.isEmpty && talk.queued.isEmpty && talk.phase == .resting && ends(talk) == nil && ChatDock.opens(talk, empty: true),
              "Edit puts the words and the file back into the field, and takes the bubble and the card away: \(talk.draft), \(talk.phase)")
        await talk.end()

        // A program that takes the message and goes before a word of an answer, as Claude Code's does whose settings are wrong.
        let gone = Starts("claude", session: "5c0d8e2a-1b3f-4c6d-8e9f-0a1b2c3d4e75"), chat = gone.talk
        gone.gate.go()
        gone.send("Which beans?")
        _ = await soon { chat.unanswered != nil && chat.turns.count == 1 }
        let place = gone.bubble?.row
        await gone.last?.say(.ended(error: "Claude Code stopped (exit code 1)."))
        _ = await soon { chat.way?.failed != nil }
        check(chat.turns.isEmpty && words(chat.said) == ["Which beans?"] && gone.bubble?.row == place && chat.draft.isEmpty && ends(chat) == .unstarted("Claude Code stopped (exit code 1)."),
              "One that goes before the first word of a new conversation leaves the message where it stood, and not in the field too: \(words(chat.said)), \(chat.draft)")
        chat.tryAgain()
        _ = await soon { chat.turns.count == 1 }
        let starts = await gone.last?.starts ?? []
        check(starts.last?.resume == nil && starts.last?.named != nil && starts.last?.named != "5c0d8e2a-1b3f-4c6d-8e9f-0a1b2c3d4e75" && gone.bubble?.row == place, "It goes again into a conversation of its own: \(starts.map { [$0.resume, $0.named] })")
        await chat.end()

        // A turn that failed before a word, while the program runs: the engine doesn't answer.
        let turn = Starts("codex"), failed = turn.talk
        turn.gate.go()
        turn.send("Which beans?")
        _ = await soon { failed.turns.first?.items.count == 1 && failed.unanswered != nil }
        let spot = turn.bubble?.row
        await turn.last?.say(.turnEnded(.error(refused), usage: nil))
        _ = await soon { !failed.busy }
        let id = failed.turns.last?.id ?? ""
        check(failed.canGoAgain(id) && failed.draft.isEmpty, "A turn that nothing came of can go again")
        try await failed.again(id)
        check(turn.bubble?.row == spot && words(failed.said) == ["Which beans?"], "Its message stays in its row: \(words(failed.said))")
        _ = await soon { failed.turns.first?.items.count == 1 && failed.busy }
        check(await sent(turn.last) == ["send Which beans?", "send Which beans?"] && turn.bubble?.row == spot && failed.turns.count == 1, "and goes once more, once: \(await turn.last?.asked ?? [])")
        await turn.last?.say(.turnEnded(.error(refused), usage: nil))
        _ = await soon { !failed.busy }
        failed.change(failed.turns.last?.id ?? "")
        check(failed.draft == "Which beans?" && failed.said.isEmpty, "Edit takes it back into the field")
        // One with a word of an answer stays as it is.
        failed.draft = ""
        turn.send("And water?")
        _ = await soon { failed.turns.first?.items.count == 1 }
        await turn.last?.say(.textDelta(id: "b", "Soft"), .turnEnded(.error(refused), usage: nil))
        _ = await soon { !failed.busy }
        check(!failed.canGoAgain(failed.turns.last?.id ?? ""), "One that the model had begun to answer stays")
        await failed.end()
    }

    /// Stop and Escape while it starts, and while it is on its way.
    private static func wayTakenBack() async throws {
        let start = Starts("vibe"), talk = start.talk
        start.send("Which beans?")
        start.send("And water?")
        check(words(talk.said) == ["Which beans?"] && talk.waitingRows.map(\.message.text) == ["And water?"], "Of two messages the first stands in the conversation, and only the second over the composer: \(talk.waitingRows.map(\.message.text))")
        check(talk.time(of: talk.waitingRows[0].message)?.words == "Sent when Mistral Vibe finishes" && talk.sending == nil && talk.escape == .stop, "which says already what it waits for: \(talk.time(of: talk.waitingRows[0].message)?.words ?? "")")
        await talk.stop()
        check(talk.draft == "Which beans?\n\nAnd water?" && talk.said.isEmpty && talk.queued.isEmpty && !talk.onItsWay, "Stop puts the words back into the field, and the bubble goes: \(talk.draft)")
        start.gate.go()
        _ = await soon { talk.running }
        for _ in 0 ..< 50 { await Task.yield() }
        check(await sent(start.last) == [] && talk.turns.isEmpty && talk.refusal == nil, "Nothing of it goes, and the harness is there for the next one")
        talk.draft = ""
        start.send("Good morning")
        _ = await soon { talk.turns.count == 1 }
        check(await sent(start.last) == ["send Good morning"], "which goes")
        await talk.end()

        // Stopped after it left the queue: Codex has it, and hasn't named the turn.
        let codex = Starts("codex", saysLate: true, waits: true), said = codex.talk
        codex.gate.go()
        codex.send("Which beans?")
        _ = await soon { await codex.last?.asked.contains("send Which beans?") == true }
        await said.stop()
        check(said.stopRests && ChatPhaseLine.before(said.way!, said, loads: false, at: Date()).now.text == "Stopping", "Stopped on its way, the line says so")
        await codex.last?.says()
        _ = await soon { await codex.last?.asked.contains("interrupt") == true && !said.busy }
        check(said.turns.count == 1 && said.turns.first?.stop == .cancelled, "and its turn is stopped as it begins: \(String(describing: said.turns.first?.stop))")
        await said.end()
    }

    /// Two messages, one with a picture, and one that waits for another chat's reply.
    private static func wayOthers(_ root: URL) async throws {
        let start = Starts("pi"), talk = start.talk, file = root.appendingPathComponent("way.txt")
        try Data("beans".utf8).write(to: file)
        start.send("Which beans?", [ChatAttachment(path: file.path, kind: .file)])
        start.send("And water?")
        check(talk.way?.message.attachments.map(\.path) == [file.path], "What was added stands with the message")
        start.gate.go()
        _ = await soon { talk.turns.count == 1 }
        check(words(talk.said) == ["Which beans?"] && talk.waitingRows.map(\.message.text) == ["And water?"], "The second waits for the first one's turn: \(talk.waitingRows.map(\.message.text))")
        await start.last?.say(.textDelta(id: "a", "These."), .turnEnded(.endTurn, usage: nil))
        _ = await soon { talk.turns.count == 2 }
        check(await sent(start.last) == ["send Which beans?", "send And water?"], "and goes then: \(await start.last?.asked ?? [])")
        await talk.end()

        // A command is a first message too, and one that begins no turn leaves nothing behind.
        let command = Starts("claude"), told = command.talk, made = ChatCommand(name: "init", description: "", kind: .prompt)
        told.commandLull = .milliseconds(50)
        Task.immediate { await told.asked { try await told.give(made, arguments: "") } }
        check(words(told.said) == ["/init"] && command.line == "Starting Claude Code", "A command that begins a chat stands in the conversation: \(words(told.said)), \(command.line)")
        command.gate.go()
        _ = await soon { await command.last?.asked.contains { $0.contains("init") } == true }
        _ = await soon { told.way == nil }
        check(told.way == nil && told.queued.isEmpty, "and goes as before: \(await command.last?.asked ?? [])")
        await told.end()

        // The engine is another chat's as this one's harness is ready.
        let turns = ChatTurns(), other = UUID(), me = UUID(), busy = Shared(true), engine = FakeEngine(kind: .omlx, answer: { _ in Catalog(state: .ready) })
        turns.facts = { [ChatTurns.Fact(id: other, name: "design-system", folder: "/a", engine: engine, state: busy.get() ? .working : .resting), ChatTurns.Fact(id: me, name: "coffee", folder: "/b", engine: engine)] }
        turns.step = .milliseconds(20)
        let waits = Starts("claude"), held = waits.talk
        held.line = ChatLinePlace(turns: turns, chat: me)
        waits.gate.go()
        waits.send("Which beans?")
        let row = waits.bubble?.row
        _ = await soon { held.held != nil }
        check(waits.line == "Waiting for design-system" && waits.bubble?.row == row && words(held.said) == ["Which beans?"] && held.waitingRows.isEmpty && held.queued.count == 1,
              "One that waits for another chat's reply stays where it is, and the line says for whom: \(waits.line), \(held.queued.count)")
        busy.set(false)
        _ = await soon { held.turns.count == 1 }
        check(await sent(waits.last) == ["send Which beans?"] && waits.bubble?.row == row, "and goes by itself, in its row")
        await held.end()
    }

    /// A quit keeps it: while the harness starts, and after it failed, with why.
    private static func wayQuit(_ root: URL) async throws {
        let start = Starts("codex"), talk = start.talk
        start.send("Which beans?")
        let between = KeptComposer(talk)
        check(between?.queued.map(\.text) == ["Which beans?"] && between?.queued.first?.failed == nil, "A quit while the harness starts keeps the message")
        start.why = "Codex stopped (exit code 1)."
        start.gate.go()
        _ = await soon { talk.way?.failed != nil }
        guard let kept = KeptComposer(talk) else { return check(false, "A quit keeps the message that stands there") }
        let read = try JSONDecoder().decode(KeptComposer.self, from: JSONEncoder().encode(kept))
        check(read == kept && read.sound && read.queued.map(\.failed) == ["Codex stopped (exit code 1)."], "and one after it failed keeps why: \(read.queued)")
        let row = KeptChat(folder: "/tmp", harness: "codex", model: "m", session: nil, surface: .chat, composer: read)
        check(row.sound && !KeptChat(folder: "/tmp", harness: "codex", model: "m", session: nil, surface: .chat).sound, "Its chat is kept for it, though the harness hadn't begun the conversation")
        let state = PickerState(store: Store(root.appendingPathComponent("way-kept")), handoff: { _ in }, chats: { _ in [] }, fetch: { _, _ in Catalog(state: .offline) }, services: inert)
        let engines = Shared<[FakeChatEngine]>([])
        state.terminals.chatMode.engine = { chat, _ in let made = FakeChatEngine(harness: chat.tool); engines.update { $0.append(made) }; return made }
        state.terminals.chatMode.startRefusal = nil
        state.terminals.chatMode.trust = nil
        state.terminals.restore([row])
        guard let chat = state.terminals.chats.last, let back = chat.conversation else { return check(false, "It comes back in the Chat view") }
        for _ in 0 ..< 50 { await Task.yield() }
        check(words(back.said) == ["Which beans?"] && back.way?.failed == "Codex stopped (exit code 1)." && back.phase == .resting && engines.get().isEmpty && back.waitingRows.isEmpty && !back.onItsWay,
              "After the next start it stands there with its card, and isn't sent by itself: \(words(back.said)), \(back.phase)")
        check(SidebarWords.title(chat) == "Which beans?", "Its row has its words for a name: \(SidebarWords.title(chat))")
        back.tryAgain()
        _ = await soon { back.turns.count == 1 }
        check(await sent(engines.get().last) == ["send Which beans?"], "Try Again sends it")
        await back.end()
        await talk.end()
    }

    // MARK: What is drawn

    /// The page and the chat as the window has them.
    private struct WayWindow: View {
        let state: PickerState
        var body: some View {
            Group { if let chat = state.terminals.shown { ChatDetail(state: state, chat: chat).id(chat.id) } else { ProjectDetail(state: state) } }
                .background(Color(nsColor: .windowBackgroundColor))
        }
    }
    @MainActor private static func wayWindow(_ state: PickerState, dark: Bool = false) -> NSWindow {
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 900, height: 700), styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        window.contentView = NSHostingView(rootView: WayWindow(state: state))
        return window
    }

    /// Every state that is drawn between the page and the first word: there are two layouts, the page's and the conversation's.
    private static func wayDrawn(_ root: URL) async throws {
        for harness in ["claude", "vibe", "codex", "pi"] {
            let mac = try await PageMac(root, "way-" + harness, projects: ["shop"]), state = mac.state, gate = WayGate(), name = Harness.named(harness).name
            state.terminals.chatMode.trust = nil
            state.terminals.chatMode.startRefusal = { _ in await gate.wait(); return nil }
            mac.open("shop")
            if harness != "claude" { state.pickHarness(harness); await state.settled(); state.settleDraft() }
            // Where its words are, which is what is seen: the element around them reaches as far as the time beside them, which shows under the
            // pointer alone.
            let asked = "Which beans are in the shop?"
            mac.words = asked
            let window = wayWindow(state)
            enhancedAccessibility(true)
            defer { enhancedAccessibility(false); window.contentView = nil; window.close() }
            try await settle(window)
            var said: [String] = []
            ChatSpoken.listens = { true }
            ChatSpoken.says = { words, _ in said.append(words) }
            /// What of the window is where: all but the words of the line and its time.
            func layout() -> String {
                window.contentView?.layoutSubtreeIfNeeded()
                guard let chat = state.terminals.shown else { return "page" }
                let all = elements(window)
                func place(_ text: (String) -> Bool) -> String {
                    all.first { text($0.text) && $0.frame.height > 0 }.map { "\(Int($0.frame.minX)),\(Int($0.frame.minY.rounded())),\(Int($0.frame.height.rounded()))" } ?? "none"
                }
                let line = place { text in ["Starting ", "Working", "Reading your message", "Loading model"].contains { text.hasPrefix($0) } }
                return "title \(SidebarWords.title(chat)) | field \(place { $0 == "Message to " + name }) | bubble \(place { $0 == asked }) | line \(line.split(separator: ",").dropFirst().joined(separator: ",")) | stop \(place { $0 == "Stop" })"
                    + " | hint \(chat.conversation?.hint(name) ?? "")" + (all.contains { $0.text.contains("queued") || $0.text.hasPrefix("New chat") } ? " | queued or new" : "")
            }
            var layouts: [String] = []
            func look() { let now = layout(); if layouts.last != now { layouts.append(now) } }
            look()
            if let draft = state.draft { state.begin(draft) }
            _ = await soon(.seconds(20)) { look(); return state.terminals.shown != nil }
            for _ in 0 ..< 60 { look(); await Task.yield() }
            try? await Task.sleep(for: .milliseconds(200))
            look()
            gate.go()
            _ = await soon { look(); return state.terminals.shown?.conversation?.busy == true }
            for _ in 0 ..< 20 { look(); try? await Task.sleep(for: .milliseconds(10)) }
            check(layouts.count == 2 && layouts.first == "page" && layouts.last?.contains("none") == false, "\(name): between the page and the first word the window has two layouts: \(layouts.count)\n  " + layouts.joined(separator: "\n  "))
            // At midnight that time gets its date, and is longer: the words stay where they are.
            func whole() -> Int { window.contentView?.layoutSubtreeIfNeeded(); return elements(window).first { $0.text == "Your message" && $0.frame.height > 0 }.map { Int($0.frame.minX) } ?? 0 }
            let before = (whole(), layout())
            if let talk = state.terminals.shown?.conversation, let id = talk.said.first?.items.first?.id { talk.seen[id] = Date(timeIntervalSinceNow: -86_400) }
            _ = await soon { whole() < before.0 }
            check(whole() < before.0 && layout() == before.1, "\(name): and past midnight it doesn't move either: \(before.0) \(whole())\n  \(before.1)\n  \(layout())")
            check(said.filter { $0.hasPrefix("Sent") } == ["Sent. Starting " + name], "\(name): VoiceOver hears once that it was sent: \(said)")
            await state.terminals.shown?.conversation?.end()
        }
    }

    /// The window just before Return, the first time it is drawn after it, 0.1, 2 and 12 seconds later, and at the first word; and the card
    /// of a start that failed, and a start that takes long.
    private static func wayPictures(_ root: URL) async throws {
        guard let place = ProcessInfo.processInfo.environment["SHELLSTAR_WAY_PICTURES"], !place.isEmpty else { return }
        try fm.createDirectory(atPath: place, withIntermediateDirectories: true)
        for dark in [false, true] {
            let mac = try await PageMac(root, "way-pictures-\(dark)", projects: ["coffee-store"]), state = mac.state, gate = WayGate()
            var why: String?
            state.terminals.chatMode.trust = nil
            state.terminals.chatMode.startRefusal = { _ in await gate.wait(); return why }
            mac.open("coffee-store")
            state.pickHarness("vibe")
            await state.settled()
            state.settleDraft()
            mac.words = "Which beans are in the shop, and which of them are sold out?\nSay it in a table."
            let window = wayWindow(state, dark: dark)
            defer { window.contentView = nil; window.close() }
            func draw(_ step: String) throws {
                guard let view = window.contentView else { return }
                view.layoutSubtreeIfNeeded()
                guard let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return }
                view.cacheDisplay(in: view.bounds, to: rep)
                try rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: place + "/\(step)-\(dark ? "dark" : "light").png"))
            }
            try await settle(window)
            try draw("0-page")
            if let draft = state.draft { state.begin(draft) }
            _ = await soon { state.terminals.shown != nil }
            try draw("1-next")
            try await Task.sleep(for: .milliseconds(100))
            try draw("2-tenth")
            try await Task.sleep(for: .milliseconds(1_900))
            try draw("3-two-seconds")
            guard let talk = state.terminals.shown?.conversation else { return }
            try await Task.sleep(for: .seconds(10))
            try draw("4-twelve-seconds")
            talk.way?.began -= 11
            try await Task.sleep(for: .milliseconds(1_100))
            try draw("5-long")
            gate.go()
            _ = await soon { talk.busy }
            try await Task.sleep(for: .milliseconds(300))
            try draw("6-turn")
            await mac.engines.last?.say(.textDelta(id: "a", "There are six kinds of beans in the shop, and two of them are sold out."))
            try await Task.sleep(for: .milliseconds(400))
            try draw("7-first-word")
            await talk.end()

            why = "Error: could not read the configuration file\n  unexpected token at line 12 of /Users/you/.vibe/config.toml"
            for (step, words) in [("8-failed", why!), ("9-engine", "API Error: Connection error."), ("a-sign-in", "Authentication required")] {
                why = words
                mac.open("coffee-store")
                state.terminals.show(nil)
                state.settleDraft()
                mac.words = "Which beans are in the shop?"
                if let draft = state.draft { state.begin(draft) }
                _ = await soon { state.terminals.shown?.conversation?.way?.failed != nil }
                try await Task.sleep(for: .milliseconds(300))
                try draw(step)
            }
        }
    }
}
