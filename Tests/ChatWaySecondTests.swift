import AppKit
import SwiftUI
import Synchronization

// A second message, or a command, that comes while the first one of a chat is on its way (`ChatSessionController.proceed`): one at a time goes to
// the harness, nothing is lost and nothing goes twice. Part of SHELLSTAR_TEST_ONLY=underway, and alone with =seconds. They came from a review of
// 1.0.9, where each of them fell but the ones that say that they hold.

extension Tests {
    private static func secondSoon(_ limit: Duration = .seconds(15), _ done: () async -> Bool) async -> Bool {
        let clock = ContinuousClock(), end = clock.now + limit
        while await !done() {
            if clock.now >= end { return false }
            try? await Task.sleep(for: .milliseconds(5))
        }
        return true
    }
    private static func secondRest() async { for _ in 0 ..< 60 { await Task.yield() }; try? await Task.sleep(for: .milliseconds(60)) }
    private static func secondWords(_ turns: [ChatTurn]) -> [String] {
        turns.flatMap(\.items).compactMap { if case .user(let message) = $0.content { message.text } else { nil } }
    }
    private static func secondSent(_ engine: FakeChatEngine?) async -> [String] { await engine?.asked.filter { !$0.hasPrefix("start") } ?? [] }
    /// Where the words are: in the column, over the composer, in the field.
    private static func secondWhere(_ talk: ChatSessionController, _ words: String) -> String {
        let column = secondWords(talk.said).filter { $0.contains(words) }.count, queue = talk.waitingRows.filter { $0.message.text.contains(words) }.count
        let field = talk.draft.components(separatedBy: words).count - 1
        return "\(column) in the column, \(queue) over the composer, \(field) in the field"
    }
    private static func secondCount(_ talk: ChatSessionController, _ words: String) -> Int {
        secondWords(talk.said).filter { $0.contains(words) }.count + talk.waitingRows.filter { $0.message.text.contains(words) }.count + talk.draft.components(separatedBy: words).count - 1
    }
    @MainActor private final class SecondStart {
        var gate = WayGate(), why: String?
        let talk: ChatSessionController
        private let made: Shared<[FakeChatEngine]>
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
        var last: FakeChatEngine? { made.get().last }
        var count: Int { made.get().count }
        func send(_ words: String) {
            talk.draft = words
            Task.immediate { await talk.asked { try await talk.enter() } }
        }
        func give(_ command: ChatCommand, _ words: String = "") { Task.immediate { await talk.asked { try await talk.give(command, arguments: words) } } }
        var card: ChatProblem? {
            if case .problem(_, let problem)? = ChatBlock.ending(ChatBlock.placed(talk.said), phase: talk.phase, setup: talk.setup, unfollowed: talk.unfollowed, stands: talk.way?.why).last?.block { problem } else { nil }
        }
    }

    static func chatSeconds(_ root: URL) async throws {
        try await secondWhy()
        try await secondGreeting()
        try await secondStill()
        try await secondAtOnce()
        try await secondCommandTurn()
        try await secondCompactHeld()
        try await secondTrust(root)
        try await secondSaidAgain(root)
        try await secondOpening()
        try await secondHook()
        try await secondAfterTryAgain()
        try await secondPrompts()
        try await secondLoads()
        try await secondCommand(root)
        try await secondTerminal(root)
        try await secondUnderCard()
        try await secondAfterEnd()
        try await secondBehindCommand()
        try await secondRestarts()
        try await secondSession(root)
        try await secondQuits(root)
        try await secondInLine()
        try await secondSenders(root)
        try await secondHolds()
    }

    /// While a model loads, while the harness is begun by another way, and behind a message that a quit had kept.
    private static func secondLoads() async throws {
        // The first start of the chat, and a message that a quit had kept and the person sends with Send.
        for kept in [false, true] {
            var ways: [String: Int] = [:]
            for _ in 0 ..< 40 {
                let start = SecondStart("codex"), talk = start.talk
                if kept {
                    talk.queued = [ChatQueuedMessage(text: "Which beans?", kept: true)]
                    talk.sendResting()
                } else { start.send("Which beans?") }
                _ = await secondSoon { talk.phase == .starting }
                start.send("And water?")
                await secondRest()
                start.gate.go()
                _ = await secondSoon(.seconds(5)) { talk.turns.count >= 1 }
                await secondRest()
                ways["sent \(await secondSent(start.last)), over the composer \(talk.waitingRows.map(\.message.text))", default: 0] += 1
                await talk.end()
            }
            check(ways.count == 1 && ways.keys.first == "sent [\"send Which beans?\"], over the composer [\"And water?\"]", "\(kept ? "Send over a kept message" : "The chat's first start"), then another while it starts: \(ways)")
        }
        // A turn that nothing came of goes again while its model loads, and another message is written.
        let start = SecondStart("vibe"), talk = start.talk, loads = WayGate(), slow = Shared(false)
        let bring: @MainActor () async -> String? = { await loads.wait(); return nil }
        talk.brings = { slow.get() ? bring : nil }
        start.gate.go()
        start.send("Which beans?")
        _ = await secondSoon { talk.turns.count == 1 && talk.unanswered != nil }
        await start.last?.say(.turnEnded(.error("API Error: Connection error."), usage: nil))
        _ = await secondSoon { !talk.busy }
        slow.set(true)
        try await talk.again(talk.turns.last?.id ?? "")
        await secondRest()
        start.send("And water?")
        await secondRest()
        let stands = "\(secondWords(talk.said)), over the composer \(talk.waitingRows.map(\.message.text))"
        loads.go()
        _ = await secondSoon(.seconds(5)) { talk.busy }
        await secondRest()
        check(await secondSent(start.last) == ["send Which beans?", "send Which beans?"], "Try Again on a failed turn while the model loads, then another message: the other waits: \(await secondSent(start.last)); meanwhile \(stands)")
        await talk.end()

        // The harness starts by another way while the card stands (Stop Gateway does so).
        let other = SecondStart("hermes"), chat = other.talk
        other.why = "Its gateway runs."
        other.gate.go()
        other.send("Which beans?")
        _ = await secondSoon { chat.way?.failed != nil }
        await secondRest()
        other.why = nil
        chat.begin()
        _ = await secondSoon { chat.running }
        await secondRest()
        check(other.card == nil, "The harness runs, begun by another way: the card that says it didn't start is gone, or the message goes: card \(String(describing: other.card)), went \(await secondSent(other.last))")
        await chat.end()

        // Stop while the model loads for a message in a chat that runs.
        let running = SecondStart("vibe"), more = running.talk, load = WayGate(), heavy = Shared(false)
        let brought: @MainActor () async -> String? = { await load.wait(); return nil }
        more.brings = { heavy.get() ? brought : nil }
        running.gate.go()
        running.send("Which beans?")
        _ = await secondSoon { more.busy }
        await running.last?.say(.textDelta(id: "a", "These."), .turnEnded(.endTurn, usage: nil))
        _ = await secondSoon { !more.busy }
        heavy.set(true)
        running.send("And water?")
        await secondRest()
        await more.stop()
        await secondRest()
        check(more.draft == "And water?" && !more.onItsWay, "Stop while the model loads gives the words back at once: field “\(more.draft)”, on its way \(more.onItsWay), Stop rests \(more.stopRests)")
        load.go()
        _ = await secondSoon(.seconds(5)) { !more.onItsWay }
        await secondRest()
        check(more.draft == "And water?" && more.turns.count == 1, "and at the latest once it has loaded: “\(more.draft)”, went \(await secondSent(running.last))")
        await more.end()
    }

    /// The same with the app's own ACP engine and an agent that takes a second prompt as the real ones do (`AcpHarness.Adding.between`):
    /// Mistral Vibe refuses it, and Copilot CLI ends the turn for it.
    private static func secondPrompts() async throws {
        for (harness, again) in [("vibe", true), ("copilot", true), ("vibe", false)] {
            let had = Shared<[AcpJSON]>([]), over = Shared(false), gate = Shared(WayGate()), why = Shared<String?>(nil)
            let talk = ChatSessionController(harness: harness, folder: "/p", model: "demo-model", session: nil) { _ in
                let program = MadeProgram.acp(AcpScript.asking(harness)) { program, method, said in
                    guard method == "session/prompt" else { return false }
                    had.update { $0.append(said) }
                    let all = had.get()
                    if all.count == 1 {
                        Task {
                            try? await Task.sleep(for: .milliseconds(600))
                            if harness == "copilot", had.get().count > 1 { return }
                            over.set(true)
                            program.update(#"{"sessionUpdate":"agent_message_chunk","messageId":"m1","content":{"type":"text","text":"Answer one."}}"#)
                            program.reply(said, #"{"stopReason":"end_turn"}"#)
                        }
                    } else if !over.get(), harness == "vibe" {
                        program.refuse(said, "A prompt is already running in this session.")
                    } else {
                        if harness == "copilot", !over.get() { program.reply(all[0], #"{"stopReason":"cancelled"}"#) }
                        program.update(#"{"sessionUpdate":"agent_message_chunk","messageId":"m2","content":{"type":"text","text":"Answer two."}}"#)
                        program.reply(said, #"{"stopReason":"end_turn"}"#)
                    }
                    return true
                }
                return AcpEngine(harness: harness) { _, _ in program.agent }
            }
            talk.recorded = false
            talk.load(nil)
            talk.startRefusal = { await gate.get().wait(); return why.get() }
            func send(_ words: String) { talk.draft = words; Task.immediate { await talk.asked { try await talk.enter() } } }
            if again {
                why.set("The program ended at once")
                gate.get().go()
                send("Which beans?")
                _ = await secondSoon { talk.way?.failed != nil }
                await secondRest()
                why.set(nil)
                gate.set(WayGate())
                talk.tryAgain()
                _ = await secondSoon { talk.phase == .starting }
            } else { send("Which beans?") }
            send("And water?")
            await secondRest()
            gate.get().go()
            _ = await secondSoon(.seconds(5)) { talk.turns.count >= 1 }
            try? await Task.sleep(for: .seconds(2))
            let answers = talk.turns.flatMap(\.items).compactMap { if case .assistant(let text) = $0.content { text.text } else { nil } }
            let stops = talk.turns.map { String(describing: $0.stop) }, prompts = had.get().map { ($0["params"]?["prompt"]?.array ?? []).compactMap { $0["text"]?.string }.joined() }
            check(answers == ["Answer one.", "Answer two."], "\(harness), \(again ? "Try Again and then" : "a first start and") another message while it starts: both are answered: \(answers); prompts \(prompts); column \(secondWords(talk.said)), stops \(stops); \(secondWhere(talk, "And water?")); said \(talk.refusal ?? "nothing")")
            await talk.end()
        }
    }

    /// Two messages while it starts; the harness takes the first and goes before a word.
    private static func secondAfterEnd() async throws {
        for harness in ["claude", "codex", "pi", "vibe"] {
            for second in [false, true] {
                let start = SecondStart(harness, session: harness == "claude" ? "5c0d8e2a-1b3f-4c6d-8e9f-0a1b2c3d4e75" : nil), talk = start.talk
                start.send("Which beans?")
                if second { start.send("And water?") }
                start.gate.go()
                _ = await secondSoon { talk.unanswered != nil && talk.turns.count == 1 }
                await start.last?.say(.ended(error: "It stopped (exit code 1)."))
                _ = await secondSoon { if case .ended = talk.phase { true } else { false } }
                await secondRest()
                check(secondCount(talk, "Which beans?") == 1, "\(harness), \(second ? "two messages" : "one message"): it goes after it took the first, which is in one place: \(secondWhere(talk, "Which beans?")); the second: \(secondWhere(talk, "And water?")); card \(String(describing: start.card))")
                if second {
                    // What the person does next: Return on what stands in the field.
                    start.why = nil
                    Task.immediate { await talk.asked { try await talk.enter() } }
                    _ = await secondSoon(.seconds(5)) { await secondSent(start.last).contains { $0.hasPrefix("send") } && talk.busy }
                    await secondRest()
                    check(secondCount(talk, "Which beans?") == 1, "\(harness): and Return sends it once more beside the one that stands: \(secondWords(talk.said)), resumed \(await start.last?.starts.last?.resume ?? "nil")")
                }
                await talk.end()
            }
        }
    }

    /// A failed one stands there, and the person writes another and presses Return.
    private static func secondUnderCard() async throws {
        let start = SecondStart("vibe"), talk = start.talk
        start.why = "API Error: Connection error."
        start.gate.go()
        start.send("Which beans?")
        _ = await secondSoon { talk.way?.failed != nil }
        await secondRest()
        start.why = nil
        start.gate = WayGate()
        start.send("And water?")
        _ = await secondSoon { talk.phase == .starting }
        await secondRest()
        check(start.card == nil, "A new message over a card: while the harness starts for it the card of the last start is gone: \(String(describing: start.card)), phase \(talk.phase)")
        check(talk.onItsWay, "and the line says that it starts, with Stop: onItsWay \(talk.onItsWay), failed \(talk.way?.failed ?? "nil"), over the composer \(talk.waitingRows.map(\.message.text))")
        await talk.stop()
        await secondRest()
        check(secondCount(talk, "And water?") == 1, "Stop: \(secondWhere(talk, "Which beans?")); second \(secondWhere(talk, "And water?"))")
        let stopped = talk.draft.contains("And water?")
        start.gate.go()
        _ = await secondSoon(.seconds(5)) { talk.turns.count == 1 }
        await secondRest()
        check(stopped && talk.turns.isEmpty, "and Stop holds what was not sent: went \(await secondSent(start.last)), column \(secondWords(talk.said))")
        await talk.end()

        let again = SecondStart("vibe"), chat = again.talk
        again.why = "API Error: Connection error."
        again.gate.go()
        again.send("Which beans?")
        _ = await secondSoon { chat.way?.failed != nil }
        await secondRest()
        again.why = "The model server is out of memory"
        again.send("And water?")
        _ = await secondSoon { again.count == 2 && chat.phase != .starting && chat.phase != .resting }
        await secondRest()
        check(chat.way?.failed == "The model server is out of memory", "It fails for another reason: the card says that one: \(chat.way?.failed ?? "nil"); \(secondWhere(chat, "And water?"))")
        await chat.end()
    }

    /// Try Again, and another message while it starts.
    private static func secondAfterTryAgain() async throws {
        var ways: [String: Int] = [:]
        for _ in 0 ..< 40 {
            let start = SecondStart("codex"), talk = start.talk
            start.why = "Codex stopped (exit code 1)."
            start.gate.go()
            start.send("Which beans?")
            _ = await secondSoon { talk.way?.failed != nil }
            await secondRest()
            start.why = nil
            start.gate = WayGate()
            talk.tryAgain()
            _ = await secondSoon { talk.phase == .starting }
            start.send("And water?")
            await secondRest()
            start.gate.go()
            _ = await secondSoon(.seconds(5)) { talk.turns.count >= 1 }
            await secondRest()
            let sent = await secondSent(start.last)
            ways["sent \(sent), column \(secondWords(talk.said)), over the composer \(talk.waitingRows.map(\.message.text))", default: 0] += 1
            await talk.end()
        }
        check(ways.count == 1 && ways.keys.first?.hasPrefix("sent [\"send Which beans?\"], column [\"Which beans?\"], over the composer [\"And water?\"]") == true, "Try Again, then another message while it starts: the first goes, the other waits for its turn's end: \(ways)")
    }

    /// A command begins the chat, a message is written behind it, and the person presses Stop.
    private static func secondBehindCommand() async throws {
        let start = SecondStart("claude", session: "5c0d8e2a-1b3f-4c6d-8e9f-0a1b2c3d4e75"), talk = start.talk, made = ChatCommand(name: "init", description: "", kind: .prompt)
        talk.commandLull = .milliseconds(100)
        start.give(made)
        start.send("And water?")
        await secondRest()
        check(talk.waitingRows.map(\.message.text) == ["And water?"], "the message waits behind the command: \(talk.waitingRows.map(\.message.text))")
        await talk.stop()
        await secondRest()
        check(!talk.onItsWay && talk.draft.contains("And water?"), "Stop while it starts gives the words back at once: on its way \(talk.onItsWay), Stop rests \(talk.stopRests), \(secondWhere(talk, "And water?"))")
        start.gate.go()
        _ = await secondSoon { talk.running && talk.way == nil }
        try? await Task.sleep(for: .seconds(1))
        check(talk.queued.allSatisfy(\.kept) || talk.busy, "and nothing is left that waits for a turn that never comes: over the composer \(talk.waitingRows.map(\.message.text)), kept \(talk.queued.map(\.kept)), resting \(talk.resting), busy \(talk.busy), says \(talk.queued.first.flatMap { talk.time(of: $0)?.words } ?? "nothing"), went \(await secondSent(start.last))")
        check(talk.draft == "/init\n\nAnd water?" && talk.said.isEmpty, "Both are in the field, in their order: \(talk.draft)")
        // The next message goes, alone.
        start.send("Good morning")
        _ = await secondSoon(.seconds(5)) { talk.turns.count == 1 }
        await secondRest()
        check(await secondSent(start.last) == ["send Good morning"] && talk.queued.isEmpty, "and the harness is there for the next one: \(await secondSent(start.last))")
        await talk.end()
    }

    private static func secondState(_ root: URL, _ name: String, _ rows: [KeptChat], history: ChatHistory? = nil, _ engines: Shared<[FakeChatEngine]>, why: Shared<String?> = Shared(nil), gate: WayGate? = nil) -> PickerState {
        let state = PickerState(store: Store(root.appendingPathComponent(name)), handoff: { _ in }, chats: { _ in [] }, fetch: { _, _ in Catalog(state: .offline) }, services: inert)
        state.terminals.chatMode.engine = { chat, _ in let made = FakeChatEngine(harness: chat.tool); engines.update { $0.append(made) }; return made }
        state.terminals.chatMode.startRefusal = { _ in await gate?.wait(); return why.get() }
        state.terminals.chatMode.trust = nil
        if let history {
            state.terminals.chatMode.recorded = { _, _, _ in true }
            state.terminals.chatMode.history = { _, _, _ in history }
        }
        state.terminals.restore(rows)
        return state
    }

    /// A command with words, sent while a card stands or while the first message still starts, and the start fails.
    private static func secondCommand(_ root: URL) async throws {
        let words = "Only the shop folder, and keep it short"
        let engines = Shared<[FakeChatEngine]>([]), why = Shared<String?>("Codex stopped (exit code 1).")
        let failing = SecondStart("codex")
        failing.why = "Codex stopped (exit code 1)."
        failing.gate.go()
        failing.send("Which beans?")
        _ = await secondSoon { failing.talk.way?.failed != nil }
        await secondRest()
        let row = KeptChat(folder: "/tmp", harness: "codex", model: "m", session: nil, surface: .chat, composer: KeptComposer(failing.talk))
        let state = secondState(root, "e5", [row], engines, why: why)
        guard let chat = state.terminals.chats.last, let talk = chat.conversation else { return check(false, "a chat") }
        await secondRest()
        check(talk.way?.failed != nil && talk.commands.contains { $0.name == "init" }, "the card stands, and /init is known")
        talk.draft = "/init " + words
        ChatComposer.send(state: state, chat: chat)
        _ = await secondSoon { !engines.get().isEmpty && { if case .ended = talk.phase { true } else { false } }() }
        await secondRest()
        check(secondCount(talk, words) == 1, "A command under a card whose start fails too: its words are somewhere: \(secondWhere(talk, words)); said \(talk.refusal ?? "nothing")")
        await talk.end()

        let gate = WayGate(), others = Shared<[FakeChatEngine]>([]), second = secondState(root, "e5b", [row], others, why: why, gate: gate)
        guard let one = second.terminals.chats.last, let said = one.conversation else { return check(false, "a chat") }
        await secondRest()
        said.changeFailed()
        check(said.draft == "Which beans?" && said.way == nil, "Edit has it in the field")
        ChatComposer.send(state: second, chat: one)
        await secondRest()
        said.draft = "/init " + words
        ChatComposer.send(state: second, chat: one)
        await secondRest()
        check(secondCount(said, words) == 1, "A command behind the first message while it starts is somewhere: \(secondWhere(said, words))")
        gate.go()
        _ = await secondSoon { said.way?.failed != nil }
        await secondRest()
        check(secondCount(said, words) == 1, "and when the start fails: \(secondWhere(said, words)); the first \(secondWhere(said, "Which beans?"))")
        await said.end()
    }

    /// Codex took the message and went before a word. Which conversation does the chat belong to then, also after a quit?
    private static func secondSession(_ root: URL) async throws {
        for harness in ["codex", "vibe"] {
            let mac = try await PageMac(root, "e6-" + harness, projects: ["shop"]), state = mac.state
            state.terminals.chatMode.trust = nil
            state.terminals.chatMode.startRefusal = nil
            mac.open("shop")
            state.pickHarness(harness); await state.settled(); state.settleDraft()
            mac.words = "Which beans?"
            let began = Date()
            if let draft = state.draft { state.begin(draft) }
            _ = await secondSoon { state.terminals.shown?.conversation?.unanswered != nil && state.terminals.shown?.conversation?.turns.count == 1 }
            guard let chat = state.terminals.shown, let talk = chat.conversation else { check(false, "a chat"); continue }
            let old = chat.session
            try? await Task.sleep(for: .milliseconds(1400))
            await mac.engines.last?.say(.ended(error: "It stopped (exit code 1)."))
            _ = await secondSoon { talk.way?.failed != nil }
            await secondRest()
            check(talk.session == nil && chat.session == nil, "\(harness): the message goes again into a conversation of its own, so the chat has none now: the conversation's \(talk.session ?? "nil"), the chat's \(chat.session ?? "nil"), was \(old ?? "nil")")
            guard let row = state.keepable().first else { check(false, "it is kept"); continue }
            // After a quit: the harness had written the message down.
            let engines = Shared<[FakeChatEngine]>([])
            let history = ChatHistory(turns: [ChatTurn(id: "t-1", items: [ChatItem(id: "u-1", content: .user(ChatUserMessage(text: "Which beans?")))], stop: .cancelled, began: began)])
            let next = secondState(root, "e6-next-" + harness, [row], history: history, engines)
            guard let back = next.terminals.chats.last?.conversation else { check(false, "it comes back"); continue }
            _ = await secondSoon { back.loaded }
            await secondRest()
            check(secondCount(back, "Which beans?") == 1, "\(harness): after a quit it stands once: \(secondWhere(back, "Which beans?")), failed \(back.way?.failed ?? "nil")")
            back.tryAgain()
            _ = await secondSoon(.seconds(8)) { back.busy }
            await secondRest()
            check(await engines.get().last?.starts.count == 1, "it started")
            check(await engines.get().last?.starts.last?.resume == nil, "\(harness): and Try Again begins a conversation of its own there too: resumes \(await engines.get().last?.starts.last?.resume ?? "nil"), column \(secondWords(back.said)), sent \(await secondSent(engines.get().last)), phase \(back.phase), said \(back.refusal ?? "nothing")")
            await back.end()
        }
    }

    /// Its program starts again while it starts: a switch of the chat's, or Splash that started anew.
    private static func secondRestarts() async throws {
        for keeps in [true, false] {
            let start = SecondStart("codex"), talk = start.talk
            start.send("Which beans?")
            await secondRest()
            await talk.restart(keepsQueue: keeps)
            await secondRest()
            start.gate.go()
            _ = await secondSoon(.seconds(5)) { talk.running }
            await secondRest()
            check(secondCount(talk, "Which beans?") == 1 && start.card == nil && talk.refusal == nil,
                  "It starts again while it starts (keeps the queue: \(keeps)): the message goes or is in the field, and nothing says that the harness is not there: \(secondWhere(talk, "Which beans?")), card \(String(describing: start.card)), said \(talk.refusal ?? "nothing"), phase \(talk.phase), went \(await secondSent(start.last))")
            await talk.end()
        }
    }

    /// What a quit, or a crash, keeps at each moment before there is a turn.
    private static func secondQuits(_ root: URL) async throws {
        for harness in ["codex", "claude"] {
            func fresh(_ name: String, late: Bool = false, gate: WayGate, words: String) async throws -> (PageMac, OpenChat)? {
                let mac = try await PageMac(root, name + harness, projects: ["shop"]), state = mac.state
                state.terminals.chatMode.trust = nil
                state.terminals.chatMode.startRefusal = { _ in await gate.wait(); return nil }
                if late { state.terminals.chatMode.engine = { chat, _ in let made = FakeChatEngine(harness: chat.tool, saysLate: true, waits: true); mac.engines.append(made); return made } }
                mac.open("shop")
                if harness != "claude" { state.pickHarness(harness); await state.settled(); state.settleDraft() }
                mac.words = words
                if let draft = state.draft { state.begin(draft) }
                _ = await secondSoon { state.terminals.shown?.conversation?.onItsWay == true }
                await secondRest()
                return state.terminals.shown.map { (mac, $0) }
            }
            func kept(_ mac: PageMac) -> String { mac.state.keepable().map { "\($0.composer?.queued.map(\.text) ?? []) + “\($0.composer?.draft.text ?? "")”" }.joined(separator: "; ") }
            let shut = WayGate()
            if let (mac, _) = try await fresh("e8a", gate: shut, words: "Which beans?") { check(kept(mac).contains("Which beans?"), "\(harness): a message while it starts is kept: \(kept(mac))") }
            if let (mac, chat) = try await fresh("e8b", gate: shut, words: "/init Only the shop folder") {
                check(kept(mac).contains("Only the shop folder"), "\(harness): a command while it starts is kept: \(kept(mac)); stands \(secondWords(chat.conversation?.said ?? []))")
            }
            if let (mac, chat) = try await fresh("e8c", gate: shut, words: "Which beans?") {
                await chat.conversation?.stop()
                await secondRest()
                check(kept(mac).contains("Which beans?"), "\(harness): Stop while it starts, then a quit: the words are kept: \(kept(mac)); \(secondWhere(chat.conversation!, "Which beans?"))")
            }
            let open = WayGate()
            open.go()
            if let (mac, chat) = try await fresh("e8d", late: true, gate: open, words: "Which beans?") {
                _ = await secondSoon(.seconds(5)) { await mac.engines.last?.asked.contains("send Which beans?") == true }
                await secondRest()
                check(kept(mac).contains("Which beans?"), "\(harness): the harness has it and has not said so yet: it is kept: \(kept(mac)); on its way \(chat.conversation?.onItsWay == true), turns \(chat.conversation?.turns.count ?? 0)")
            }
        }
    }

    /// The engine is another chat's, and a command was written behind the first message while the harness started.
    private static func secondInLine() async throws {
        var ways: [String: Int] = [:]
        for _ in 0 ..< 12 {
            let turns = ChatTurns(), other = UUID(), me = UUID(), busy = Shared(true), engine = FakeEngine(kind: .omlx, answer: { _ in Catalog(state: .ready) })
            turns.facts = { [ChatTurns.Fact(id: other, name: "design-system", folder: "/a", engine: engine, state: busy.get() ? .working : .resting), ChatTurns.Fact(id: me, name: "coffee", folder: "/b", engine: engine)] }
            turns.step = .milliseconds(20)
            let start = SecondStart("claude"), talk = start.talk
            talk.line = ChatLinePlace(turns: turns, chat: me)
            start.send("Which beans?")
            start.give(ChatCommand(name: "init", description: "", kind: .prompt))
            await secondRest()
            start.gate.go()
            _ = await secondSoon(.seconds(5)) { talk.held != nil }
            await secondRest()
            let waits = talk.queued.map(\.text)
            busy.set(false)
            _ = await secondSoon(.seconds(5)) { talk.turns.count >= 1 }
            await secondRest()
            await start.last?.say(.turnEnded(.endTurn, usage: nil))
            _ = await secondSoon(.seconds(2)) { await secondSent(start.last).count > 1 }
            await secondRest()
            ways["waited \(waits), sent \(await secondSent(start.last))", default: 0] += 1
            await talk.end()
        }
        check(ways.keys.allSatisfy { $0.components(separatedBy: "Which beans?").count == 3 && $0.contains("init") }, "A command behind a first message that waits for another chat's reply: both go, once: \(ways)")
    }

    /// Open in Terminal on the card of a first message.
    private static func secondTerminal(_ root: URL) async throws {
        let mac = try await PageMac(root, "e10", projects: ["shop"]), state = mac.state
        state.terminals.chatMode.trust = nil
        state.terminals.chatMode.startRefusal = { _ in "Codex stopped (exit code 1)." }
        mac.open("shop")
        state.pickHarness("codex"); await state.settled(); state.settleDraft()
        mac.words = "Which beans?"
        if let draft = state.draft { state.begin(draft) }
        _ = await secondSoon { state.terminals.shown?.conversation?.way?.failed != nil }
        guard let chat = state.terminals.shown else { return check(false, "a chat") }
        await state.goOnInTerminal(chat)
        _ = await secondSoon(.seconds(4)) { chat.surface == .terminal }
        await secondRest()
        check(chat.surface == .terminal && chat.heldComposer?.queued.map(\.text) == ["Which beans?"] && chat.heldComposer?.queued.first?.failed == nil && state.notice == PickerState.heldBack,
              "The card's Open in Terminal opens the terminal, and the message waits here: \(chat.surface), \(chat.heldComposer?.queued.map(\.text) ?? []), the window says “\(state.notice)”")

        let lost = try await PageMac(root, "e10b", projects: ["shop"]), other = lost.state
        other.terminals.chatMode.trust = nil
        other.terminals.chatMode.startRefusal = nil
        other.terminals.chatMode.engine = { _, _ in throw ChatEngineError.unread(.refused) }
        lost.open("shop")
        other.pickHarness("codex"); await other.settled(); other.settleDraft()
        lost.words = "Which beans?"
        if let draft = other.draft { other.begin(draft) }
        _ = await secondSoon { other.terminals.shown?.conversation?.way?.failed != nil }
        guard let one = other.terminals.shown else { return check(false, "a chat") }
        await other.goOnInTerminal(one)
        _ = await secondSoon(.seconds(4)) { other.terminals.shown?.surface == .terminal }
        await secondRest()
        let kept = other.keepable().map { $0.composer?.queued.map(\.text) ?? [] }
        check(one.surface == .terminal && (one.heldComposer?.queued.contains { $0.text == "Which beans?" } == true || lost.first == "Which beans?" ), "On the card of a harness that can't be followed Open in Terminal takes the message along or keeps it: \(one.surface), held \(one.heldComposer?.queued.map(\.text) ?? []), kept \(kept), first “\(lost.first ?? "nil")”, says “\(other.notice)”")
        await lost.end()
    }

    /// Whoever else sends something while the first one waits for its program: the app's own words, the project's check, Send Anyway, Go On Without Me.
    private static func secondSenders(_ root: URL) async throws {
        let start = SecondStart("vibe"), talk = start.talk
        start.send("Which beans?")
        try await talk.send("Continue from where you stopped.")
        let checked = await talk.sendCheck("The check failed", asked: true), holds = talk.holdsCheck(stuck: false)
        do { try await talk.compact() } catch { check((error as? ChatEngineError) != nil, "Compact says that it works when the chat is idle: \(error)") }
        check(!checked && holds == .queued && talk.waitingRows.map(\.message.text) == ["Continue from where you stopped."] && secondWords(talk.said) == ["Which beans?"], "What the app sends waits behind the first, and the check sends nothing: \(talk.waitingRows.map(\.message.text))")
        start.gate.go()
        _ = await secondSoon { talk.busy }
        await secondRest()
        let during = await secondSent(start.last)
        await start.last?.say(.textDelta(id: "a", "These."), .turnEnded(.endTurn, usage: nil))
        _ = await secondSoon { talk.turns.count == 2 }
        check(during == ["send Which beans?"], "Only the first goes at first: \(during)")
        check(await secondSent(start.last) == ["send Which beans?", "send Continue from where you stopped."], "and the other at its turn's end: \(await secondSent(start.last))")
        await talk.end()

        // Sent by the app into a chat whose harness doesn't start: it is started once, not again and again.
        let once = SecondStart("pi")
        once.why = "Pi stopped (exit code 1)."
        once.gate.go()
        let refused = (try? await once.talk.send("Go on")) == nil
        await secondRest()
        check(refused && once.count == 1 && once.talk.phase == .ended(error: "Pi stopped (exit code 1)."), "A start that fails is tried once: \(once.count), \(once.talk.phase)")

        // Send Anyway lets the first go, past the other chat, and the second waits all the same.
        let turns = ChatTurns(), other = UUID(), me = UUID(), engine = FakeEngine(kind: .omlx, answer: { _ in Catalog(state: .ready) })
        turns.facts = { [ChatTurns.Fact(id: other, name: "design-system", folder: "/a", engine: engine, state: .working), ChatTurns.Fact(id: me, name: "coffee", folder: "/b", engine: engine)] }
        let held = SecondStart("copilot"), chat = held.talk
        chat.line = ChatLinePlace(turns: turns, chat: me)
        held.gate.go()
        held.send("Which beans?")
        held.send("And water?")
        _ = await secondSoon { chat.held != nil }
        let row = chat.way?.row
        chat.sendAnyway()
        held.send("And milk?")
        _ = await secondSoon { chat.busy }
        await secondRest()
        check(await secondSent(held.last) == ["send Which beans?"] && chat.waitingRows.map(\.message.text) == ["And water?", "And milk?"] && row != nil, "Send Anyway: the first goes alone: \(await secondSent(held.last)), \(chat.waitingRows.map(\.message.text))")
        await chat.end()

        // Go On Without Me under a card: the message goes, its card is gone, and one that fails again says why anew.
        let failing = SecondStart("codex"), engines = Shared<[FakeChatEngine]>([]), why = Shared<String?>("The model server is out of memory")
        failing.why = "Codex stopped (exit code 1)."
        failing.gate.go()
        failing.send("Which beans?")
        _ = await secondSoon { failing.talk.way?.failed != nil }
        let kept = KeptChat(folder: "/tmp", harness: "codex", model: "m", session: nil, surface: .chat, composer: KeptComposer(failing.talk))
        let state = secondState(root, "seconds-away", [kept], engines, why: why)
        guard let one = state.terminals.chats.last, let away = one.conversation else { return check(false, "It comes back") }
        await secondRest()
        let window = AwayWindowChat(state, one, AwayLimits(unasked: false, blocked: false))
        _ = await window.say(.begin)
        check(away.onItsWay && away.way?.failed == nil, "Go On Without Me under a card: the line is there in its place")
        _ = await secondSoon { away.way?.failed != nil }
        check(away.way?.failed == "The model server is out of memory", "and a new failure says its own reason: \(away.way?.failed ?? "-")")
        why.set(nil)
        // The app's own Go on is no message without the one it is about.
        _ = await window.say(.goOn)
        _ = await secondSoon { away.busy }
        await secondRest()
        check(await secondSent(engines.get().last) == ["send Which beans?"], "What it goes on with is the message that stands there: \(await secondSent(engines.get().last))")
        await away.end()
        await failing.talk.end()
    }

    /// A harness that goes as it starts says why in a line of its own. The card has it, and Copy Error, and what else it said stands under the message.
    private static func secondWhy() async throws {
        for harness in ["claude", "pi", "vibe", "codex"] {
            for taken in [false, true] {
                let start = SecondStart(harness, session: harness == "claude" ? "5c0d8e2a-1b3f-4c6d-8e9f-0a1b2c3d4e75" : nil), talk = start.talk, name = Harness.named(harness).name
                let line = "fatal: the settings of this harness are broken (line 3)", ends = "\(name) stopped (exit code 3)."
                if taken { start.gate.go() }
                start.send("Which beans?")
                if taken { _ = await secondSoon { talk.wordless != nil } } else { await secondRest() }
                await start.last?.say(.notice(id: nil, ChatNote(level: .warning, text: "The settings file has an unknown key.")), .notice(id: nil, ChatNote(level: .error, text: line)), .ended(error: ends))
                _ = await secondSoon { talk.way?.failed != nil }
                await secondRest()
                let when = taken ? "after it took the message" : "as it starts"
                check(start.card?.words == line + "\n" + ends && start.card?.title(name) == "\(name) didn’t start", "\(harness): the card says why it went, \(when), in its own line: \(start.card?.words ?? "nothing")")
                let notes = talk.said.flatMap(\.items).compactMap { if case .notice(let note) = $0.content { note.text } else { nil } }
                check(notes == ["The settings file has an unknown key."] && talk.said.count == 1 && secondWords(talk.said) == ["Which beans?"], "\(harness): and what else it said stands under the message, \(when): \(notes)")
                check(KeptComposer(talk)?.queued.first?.failed == line + "\n" + ends, "\(harness): a quit keeps that line too, \(when)")
                start.gate.go()
                talk.tryAgain()
                check(talk.way?.lines == [] && talk.way?.notes == [], "\(harness): Try Again begins without it, \(when)")
                _ = await secondSoon { talk.busy }
                await talk.end()
            }
        }
        // The launcher script writes a head before them, which says what the chat shows already.
        let head = "❯ coffee-store   ~/shop/coffee-store\nClaude Code  ·  m · 256K  ·  new chat\n" + String(repeating: "─", count: 60) + "\n"
        check(ChatWay.headless(head + "fatal: no\n  at line 3") == "fatal: no\n  at line 3" && ChatWay.headless(head) == "" && ChatWay.headless("fatal: no\n──────────────\nmore") == "fatal: no\n──────────────\nmore",
              "The harness's own lines are shown without the launcher's head: \(ChatWay.headless(head + "fatal: no"))")
        let silent = ChatProblem.unstarted("fatal: no\n" + ChatProblem.silence("Pi")), only = ChatProblem.unstarted(ChatProblem.silence("Pi"))
        check(silent.title("Pi") == "Pi didn’t answer" && silent.well("Pi") == "fatal: no" && only.well("Pi") == nil && only.reason(engine: "oMLX") == nil && ChatProblem.unstarted("Pi stopped.").title("Pi") == "Pi didn’t start",
              "One that said nothing is told as that, with no well that says it again: \(silent.title("Pi")), \(silent.well("Pi") ?? "-"), \(only.reason(engine: "oMLX") ?? "-")")
    }

    /// Claude Code reads its pipe only once it is up. Until it has answered it isn't given the message, so that Stop and a quit have it.
    private static func secondGreeting() async throws {
        func answer(_ link: CommandLink) async {
            let id = await link.request("initialize") ?? ""
            link.play(#"{"type":"control_response","response":{"subtype":"success","request_id":"\#(id)","response":{"commands":[],"models":[]}}}"#)
        }
        func prompts(_ link: CommandLink) -> [String] { link.written.filter { $0["type"]?.string == "user" }.map { $0["message"]?["content"]?.string ?? $0["message"]?["content"]?.array?.compactMap { $0["text"]?.string }.joined() ?? "?" } }
        func talk(_ link: CommandLink, patience: Duration = .seconds(5)) -> ChatSessionController {
            let talk = ChatSessionController(harness: "claude", folder: "/tmp", model: "m", session: "5c0d8e2a-1b3f-4c6d-8e9f-0a1b2c3d4e75") { _ in ClaudeStreamEngine(patience: patience, grace: .milliseconds(50)) { _, _ in link.claude } }
            talk.recorded = false
            talk.load(nil)
            return talk
        }
        func send(_ words: String, _ talk: ChatSessionController) { talk.draft = words; Task.immediate { await talk.asked { try await talk.enter() } } }

        let link = CommandLink(), first = talk(link)
        send("Which beans?", first)
        _ = await link.request("initialize")
        await secondRest()
        let way = first.way
        check(prompts(link).isEmpty && secondWords(first.said) == ["Which beans?"] && way.map { ChatPhaseLine.before($0, first, loads: false, at: Date()).now.words } == "Starting Claude Code",
              "Claude Code isn't given the message before it is up: \(prompts(link)), \(secondWords(first.said))")
        check(KeptComposer(first)?.queued.map(\.text) == ["Which beans?"], "A quit in that moment keeps it: \(KeptComposer(first)?.queued.map(\.text) ?? [])")
        await first.stop()
        check(first.draft == "Which beans?" && !first.onItsWay && first.said.isEmpty, "Stop has it back in the field at once: “\(first.draft)”, \(secondWords(first.said))")
        await answer(link)
        _ = await secondSoon { first.running }
        await secondRest()
        check(prompts(link).isEmpty && first.way == nil, "and nothing of it goes later: \(prompts(link))")
        send(first.draft, first)
        _ = await secondSoon { first.busy && first.way == nil }
        check(prompts(link).count == 1, "Return sends it, once: \(prompts(link))")

        // Until the model has said a word the message is only with the harness, which may not have written it down.
        let kept = KeptComposer(first)
        check(kept?.queued.map(\.text) == ["Which beans?"] && kept?.queued.first?.left?.given == true && KeptComposer(first, sent: false) == nil, "A quit before a word keeps it as well: \(kept?.queued.map(\.text) ?? [])")
        for written in [true, false] {
            let next = ChatSessionController(harness: "claude", folder: "/tmp", model: "m", session: "5c0d8e2a-1b3f-4c6d-8e9f-0a1b2c3d4e75") { _ in FakeChatEngine() }
            kept?.restore(into: next)
            next.load(ChatHistory(turns: written ? [ChatTurn(id: "t", items: [ChatItem(id: "u", content: .user(ChatUserMessage(text: "Which beans?")))], stop: .cancelled, began: Date())] : []))
            check(secondCount(next, "Which beans?") == 1 && next.queued.isEmpty == written, "After it, it is there once, whether Claude Code had written it down (\(written)) or not: \(secondWhere(next, "Which beans?"))")
        }
        link.play(#"{"type":"assistant","message":{"id":"msg_1","role":"assistant","content":[{"type":"text","text":"These."}]},"session_id":"s"}"#)
        _ = await secondSoon { first.wordless == nil }
        check(KeptComposer(first) == nil, "and with a word of an answer it is in the records: \(KeptComposer(first)?.queued.map(\.text) ?? [])")
        await first.end()

        // One that never answers.
        let mute = CommandLink(), hangs = talk(mute, patience: .milliseconds(20))
        send("Which beans?", hangs)
        _ = await secondSoon { hangs.way?.failed != nil }
        await secondRest()
        check(hangs.way?.failed == "Claude Code didn’t answer." && !hangs.onItsWay && hangs.unfollowed == nil && !hangs.active && prompts(mute).isEmpty && secondWords(hangs.said) == ["Which beans?"],
              "One that never answers: the line ends, and the card says so: \(hangs.way?.failed ?? "no card"), \(hangs.phase)")
        await hangs.end()
    }

    /// Stop while it starts, and Return in the very moment the harness is there: the message is the next one, and stands in the conversation at once.
    private static func secondAtOnce() async throws {
        for harness in ["claude", "vibe"] {
            let start = SecondStart(harness), talk = start.talk
            start.send("Which beans?")
            await talk.stop()
            var seen: [String] = []
            talk.heard = { update in
                guard update == .started else { return }
                start.send("And water?")
                seen.append(secondWhere(talk, "And water?"))
            }
            start.gate.go()
            _ = await secondSoon {
                if !seen.isEmpty { seen.append(secondWhere(talk, "And water?")) }
                return talk.busy
            }
            check(seen.count > 1 && Set(seen) == ["1 in the column, 0 over the composer, 0 in the field"], "\(harness): sent again as the harness is there, it is never over the composer: \(Set(seen))")
            await secondRest()
            check(await secondSent(start.last) == ["send And water?"] && talk.queued.isEmpty, "\(harness): and goes once: \(await secondSent(start.last))")
            await talk.end()
        }
    }

    /// What stands around the message keeps its place while the harness starts and answers: the field's mode and its level, and the bar's figures.
    private static func secondStill() async throws {
        let owns = ChatEffort.Owns(), engine = FakeChatEngine(harness: "claude", efforts: ["low", "high"], offeredAtStart: true), proved = Shared(false)
        owns.keep(levels: ["low", "high"], "claude", "m", thinks: nil)
        owns.keep("high", "claude", "m")
        let talk = ChatSessionController(harness: "claude", folder: "/tmp", model: "m", permission: .inFolder, session: "5c0d8e2a-1b3f-4c6d-8e9f-0a1b2c3d4e75", owns: owns) { _ in engine }
        talk.recorded = false
        talk.load(nil)
        // macOS says it as soon as it is asked, and the app's own look comes four times a second.
        talk.keeping = ChatKeeping(on: { true }, held: { proved.get() }, look: { proved.set(true); return true }, why: { proved.get() ? nil : FenceWords.unproved })
        var modes: [String] = [], levels: [String] = [], filled: [Bool] = []
        func look() {
            modes.append(talk.permissionMode.asks ?? talk.permissionMode.title)
            levels.append(talk.effortChoices.first(where: \.on)?.id ?? "Default")
            filled.append(talk.unfilled)
        }
        talk.heard = { _ in look() }
        look()
        talk.draft = "Which beans?"
        Task.immediate { await talk.asked { try await talk.enter() } }
        look()
        for _ in 0 ..< 200 where !talk.busy { look(); await Task.yield() }
        _ = await secondSoon { look(); return talk.busy && talk.way == nil }
        look()
        check(Set(modes) == ["Don’t Ask in This Folder"], "The field doesn't say for a moment that the chat isn't kept: \(Set(modes))")
        check(Set(levels) == ["high"], "Nor another level than before the start: \(Set(levels))")
        check(Set(filled) == [true], "and the bar has the context's little bar through the first turn: \(filled.count { $0 }) of \(filled.count)")
        await engine.say(.textDelta(id: "a", "These."), .turnEnded(.endTurn, usage: nil))
        _ = await secondSoon { !talk.busy }
        talk.draft = "And water?"
        try await talk.enter()
        _ = await secondSoon { talk.turns.count == 2 }
        check(!talk.unfilled, "A later turn that nothing has counted says that it isn't known")
        await talk.end()
    }

    /// A command in a chat that runs, whose model loads for it, and a message behind it: one at a time, and the command is seen meanwhile.
    private static func secondCommandTurn() async throws {
        for (command, words) in [(ChatCommand(name: "init", description: "", kind: .prompt), "/init"), (ChatCommand(name: "new", description: "", kind: .engine), "/new")] {
            let start = SecondStart("vibe"), talk = start.talk, loads = WayGate(), slow = Shared(false)
            let bring: @MainActor () async -> String? = { await loads.wait(); return nil }
            talk.brings = { slow.get() ? bring : nil }
            talk.commandLull = .milliseconds(200)
            start.gate.go()
            start.send("Which beans?")
            _ = await secondSoon { talk.busy }
            await start.last?.say(.textDelta(id: "a", "These."), .turnEnded(.endTurn, usage: nil))
            _ = await secondSoon { !talk.busy }
            slow.set(true)
            start.give(command)
            await secondRest()
            let shown = secondWhere(talk, words), way = talk.onItsWay
            start.send("And water?")
            await secondRest()
            loads.go()
            _ = await secondSoon(.seconds(5)) { await secondSent(start.last).count > 1 }
            let first = await secondSent(start.last)
            check(first == ["send Which beans?", "send " + words] && shown == "1 in the column, 0 over the composer, 0 in the field" && way, "\(words) while the model loads, then a message: the message waits for the command, which stands in the conversation meanwhile: \(first), \(shown)")
            _ = await secondSoon { talk.busy }
            await start.last?.say(.textDelta(id: "b", "Done."), .turnEnded(.endTurn, usage: nil))
            _ = await secondSoon { await secondSent(start.last).count > 2 }
            check(await secondSent(start.last) == ["send Which beans?", "send " + words, "send And water?"] && secondCount(talk, "And water?") == 1, "and goes once \(words) is through: \(await secondSent(start.last))")
            await talk.end()
        }
        // One that the harness does at once is no message, and doesn't come and go in the column. The stand-in says nothing back of it.
        let start = SecondStart("codex", saysLate: true), talk = start.talk
        start.gate.go()
        start.send("Which beans?")
        _ = await secondSoon { await start.last?.asked.contains("send Which beans?") == true }
        await start.last?.says()
        _ = await secondSoon { talk.busy }
        await start.last?.say(.textDelta(id: "a", "These."), .turnEnded(.endTurn, usage: nil))
        _ = await secondSoon { !talk.busy }
        start.give(ChatCommand(name: "new", description: "", kind: .engine))
        var seen = false
        _ = await secondSoon { seen = seen || secondCount(talk, "/new") > 0; return await secondSent(start.last).last == "send /new" }
        await secondRest()
        check(!seen && secondCount(talk, "/new") == 0 && !talk.nextTaken, "/new in a chat that runs goes at once and stands nowhere: \(seen), \(await secondSent(start.last))")
        await talk.end()
    }

    /// A command waits in the queue; as it is to go its harness takes a while, and another chat has the engine by then.
    private static func secondCompactHeld() async throws {
        let turns = ChatTurns(), other = UUID(), me = UUID(), busy = Shared(false), engine = FakeEngine(kind: .omlx, answer: { _ in Catalog(state: .ready) })
        turns.facts = { [ChatTurns.Fact(id: other, name: "design-system", folder: "/a", engine: engine, state: busy.get() ? .working : .resting), ChatTurns.Fact(id: me, name: "coffee", folder: "/b", engine: engine)] }
        turns.step = .milliseconds(20)
        turns.grace = 0.05
        for word in ["/compact", "/init"] {
            busy.set(false)
            let start = SecondStart("claude"), talk = start.talk, slow = Shared(false), gate = WayGate()
            talk.line = ChatLinePlace(turns: turns, chat: me)
            talk.commandLull = .milliseconds(200)
            talk.beforeNext = { if slow.get() { await gate.wait() } }
            start.gate.go()
            start.send("Which beans?")
            _ = await secondSoon { talk.busy }
            talk.queued.append(ChatQueuedMessage(text: word, command: ChatCommand(name: String(word.dropFirst()), description: "", kind: word == "/init" ? .prompt : .engine)))
            slow.set(true)
            await start.last?.say(.textDelta(id: "a", "These."), .turnEnded(.endTurn, usage: nil))
            _ = await secondSoon { !talk.busy }
            try? await Task.sleep(for: .milliseconds(200))
            busy.set(true)
            gate.go()
            _ = await secondSoon(.seconds(5)) { talk.held != nil }
            await secondRest()
            let waits = "held \(talk.held != nil), queue \(talk.queued.map(\.text)), on its way \(talk.onItsWay)"
            busy.set(false)
            let went = await secondSoon(.seconds(5)) { await start.last?.asked.contains("send " + word) == true }
            check(went, "\(word) waited for another chat's reply and goes once that is over: \(await secondSent(start.last)); while it waited: \(waits); now on its way \(talk.onItsWay)")
            await talk.end()
        }
        // Stop once it has left the queue and its harness still takes a while: it is in the field, and nothing of it goes.
        let start = SecondStart("claude"), talk = start.talk, slow = Shared(false), looks = Shared(0), gate = WayGate()
        talk.beforeNext = {
            guard slow.get() else { return }
            looks.update { $0 += 1 }
            if looks.get() == 2 { await gate.wait() }
        }
        start.gate.go()
        start.send("Which beans?")
        _ = await secondSoon { talk.busy }
        talk.queued.append(ChatQueuedMessage(text: "/compact", command: ChatCommand(name: "compact", description: "", kind: .engine)))
        slow.set(true)
        await start.last?.say(.textDelta(id: "a", "These."), .turnEnded(.endTurn, usage: nil))
        _ = await secondSoon { looks.get() == 2 }
        await talk.stop()
        gate.go()
        await secondRest()
        let asked = await secondSent(start.last)
        check(talk.draft == "/compact" && !talk.onItsWay && talk.queued.isEmpty && asked == ["send Which beans?"], "Stop has a /compact back that hasn't gone, once: “\(talk.draft)”, on its way \(talk.onItsWay), \(asked)")
        await talk.end()
    }

    /// A first command in a folder that waits for the person's trust is in the field again, once, as a message is.
    private static func secondTrust(_ root: URL) async throws {
        let engines = Shared<[FakeChatEngine]>([]), failing = SecondStart("codex")
        failing.why = "Codex stopped (exit code 1)."
        failing.gate.go()
        failing.send("Which beans?")
        _ = await secondSoon { failing.talk.way?.failed != nil }
        await secondRest()
        let state = secondState(root, "seconds-trust", [KeptChat(folder: "/tmp", harness: "codex", model: "m", session: nil, surface: .chat, composer: KeptComposer(failing.talk))], engines)
        guard let chat = state.terminals.chats.last, let talk = chat.conversation else { return check(false, "A chat") }
        await secondRest()
        talk.changeFailed()
        talk.gate = ChatFolderGate(ask: { ChatFolderTrust(harness: $0, folder: $1, found: [".mcp.json"]) }, keep: { _ in })
        for words in ["Which beans?", "/init Only the shop folder"] {
            talk.draft = words
            ChatComposer.send(state: state, chat: chat)
            _ = await secondSoon(.seconds(5)) { !talk.draft.isEmpty && talk.way == nil }
            await secondRest()
            check(talk.draft == words && talk.queued.isEmpty, "In a folder that waits for trust “\(words)” is in the field, once: “\(talk.draft)”")
        }
        await talk.end()
        await failing.talk.end()
    }

    /// A quit while the model still reads, with a harness whose turns only its own program says again, without times.
    private static func secondSaidAgain(_ root: URL) async throws {
        for (second, had) in [("And water?", true), ("Which beans?", true), ("Which beans?", false)] {
            let start = SecondStart("vibe", session: "7e6f1860-f0fe-4d6e-91ea-1822725548e1"), talk = start.talk
            start.gate.go()
            start.send("Which beans?")
            _ = await secondSoon { talk.busy }
            await start.last?.say(.textDelta(id: "a", "These."), .turnEnded(.endTurn, usage: nil))
            _ = await secondSoon { !talk.busy }
            start.send(second)
            _ = await secondSoon { talk.wordless?.text == second && talk.turns.count == 2 }
            let kept = KeptComposer(talk).flatMap { try? JSONDecoder().decode(KeptComposer.self, from: JSONEncoder().encode($0)) }
            let again = FakeChatEngine(harness: "vibe"), gate = WayGate()
            let back = ChatSessionController(harness: "vibe", folder: "/tmp", model: "m", session: "7e6f1860-f0fe-4d6e-91ea-1822725548e1") { _ in again }
            back.startRefusal = { await gate.wait(); return nil }
            back.load(nil)
            kept?.restore(into: back)
            back.begin()
            await again.say(.turnStarted(id: "r-1"), .user(id: "v-1", ChatUserMessage(text: "Which beans?")), .textDelta(id: "v-a", "These."), .turnEnded(.endTurn, usage: nil))
            if had { await again.say(.turnStarted(id: "r-2"), .user(id: "v-2", ChatUserMessage(text: second)), .turnEnded(.endTurn, usage: nil)) }
            gate.go()
            _ = await secondSoon { back.running && back.turns.count == (had ? 2 : 1) }
            _ = await secondSoon(.seconds(3)) { back.queued.isEmpty == had }
            await secondRest()
            check(kept?.queued.count == 1 && back.queued.count == (had ? 0 : 1) && secondWords(back.said).count + back.waitingRows.count == 2,
                  "After a quit “\(second)” is there once, \(had ? "where the harness has it" : "also where it doesn't and the same words went before"): \(secondWords(back.said)), over the composer \(back.waitingRows.map(\.message.text))")
            await back.end()
            await talk.end()
        }
    }

    /// That a reply is about to come (`opening`): a quit, a move and a switch of Block Internet wait for it.
    private static func secondOpening() async throws {
        let turns = ChatTurns(), other = UUID(), me = UUID(), engine = FakeEngine(kind: .omlx, answer: { _ in Catalog(state: .ready) })
        turns.facts = { [ChatTurns.Fact(id: other, name: "design-system", folder: "/a", engine: engine, state: .working), ChatTurns.Fact(id: me, name: "coffee", folder: "/b", engine: engine)] }
        turns.step = .milliseconds(20)
        let start = SecondStart("claude"), talk = start.talk
        talk.line = ChatLinePlace(turns: turns, chat: me)
        start.gate.go()
        start.send("Which beans?")
        _ = await secondSoon { talk.held != nil }
        await secondRest()
        await talk.stop()
        await secondRest()
        check(!talk.opening && talk.draft == "Which beans?", "A first message that waited for another chat, taken back with Stop: no reply is about to come: \(talk.opening), “\(talk.draft)”")
        await talk.end()
        let command = SecondStart("codex", saysLate: true), told = command.talk
        told.commandLull = .milliseconds(100)
        command.gate.go()
        command.give(ChatCommand(name: "new", description: "", kind: .engine))
        _ = await secondSoon { await command.last?.asked.contains("send /new") == true }
        _ = await secondSoon(.seconds(3)) { !told.opening && !told.onItsWay }
        check(!told.opening && !told.onItsWay && !told.nextTaken, "Nor after a first command that begins no turn: \(told.opening), on its way \(told.onItsWay)")
        await told.end()
    }

    /// A hook of the person's for a session's start comes before Claude Code's first answer, and may take minutes.
    private static func secondHook() async throws {
        func hook(_ what: String) -> String { #"{"type":"system","subtype":"hook_\#(what)","hook_id":"h1","hook_name":"SessionStart:startup","hook_event":"SessionStart","session_id":"s"}"# }
        for ends in [true, false] {
            let link = CommandLink(), limit = Duration.milliseconds(800)
            let talk = ChatSessionController(harness: "claude", folder: "/tmp", model: "m", session: "5c0d8e2a-1b3f-4c6d-8e9f-0a1b2c3d4e75") { _ in ClaudeStreamEngine(patience: limit / 8, grace: .milliseconds(50)) { _, _ in link.claude } }
            talk.recorded = false
            talk.load(nil)
            talk.draft = "Which beans?"
            Task.immediate { await talk.asked { try await talk.enter() } }
            let id = await link.request("initialize") ?? ""
            link.play(hook("started"))
            try? await Task.sleep(for: limit * 3)
            check(talk.onItsWay && talk.active && talk.way?.failed == nil, "Claude Code that runs a hook of the person's isn't silent, however long that takes: \(talk.way?.failed ?? "on its way"), \(talk.phase)")
            link.play(hook("response"))
            if ends {
                link.play(#"{"type":"control_response","response":{"subtype":"success","request_id":"\#(id)","response":{"commands":[],"models":[]}}}"#)
                _ = await secondSoon { talk.busy }
                check(talk.busy && link.written.count { $0["type"]?.string == "user" } == 1, "and once it is through the message goes: \(talk.phase)")
            } else {
                let clock = ContinuousClock(), began = clock.now
                _ = await secondSoon { talk.way?.failed != nil }
                check(talk.way?.failed == "Claude Code didn’t answer." && clock.now - began > limit / 2, "One that says nothing after its hook either has its time again, and is ended then: \(talk.way?.failed ?? "not ended"), after \(clock.now - began)")
            }
            await talk.end()
        }
    }

    /// What ought to hold, and is expected to.
    private static func secondHolds() async throws {
        // Stop, and the same words again at once, while it still starts.
        let start = SecondStart("codex"), talk = start.talk
        start.send("Which beans?")
        await talk.stop()
        let back = talk.draft
        start.send(back)
        start.gate.go()
        _ = await secondSoon { talk.turns.count == 1 }
        await secondRest()
        check(await secondSent(start.last) == ["send Which beans?"] && secondCount(talk, "Which beans?") == 1, "Stop and Return again: once: \(await secondSent(start.last)), \(secondWhere(talk, "Which beans?"))")
        await talk.end()
        // Three messages, the start fails: the first stands, the others are in the field in their order.
        let three = SecondStart("goose"), all = three.talk
        three.why = "It stopped."
        for words in ["One bean", "Two beans", "Three beans"] { three.send(words) }
        three.gate.go()
        _ = await secondSoon { all.way?.failed != nil }
        await secondRest()
        check(secondWords(all.said) == ["One bean"] && all.draft == "Two beans\n\nThree beans", "Of three the first stands, and the others are in the field: \(secondWords(all.said)), \(all.draft)")
        await all.end()
    }
}
