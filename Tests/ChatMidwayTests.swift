import AppKit
import SQLite3
import SwiftUI
import Synchronization

// A message while a turn runs (ChatMidway.swift): each engine's way with it, and the queue's. What the made-up agents say is cut
// from what the real ones said in the VM on 27 December 2026.

/// A value that programs and checks share.
private final class MidwayBox<Value: Sendable>: Sendable {
    private let state: Mutex<Value>
    init(_ value: Value) { state = Mutex(value) }
    var value: Value { state.withLock { $0 } }
    func set(_ value: Value) { state.withLock { $0 = value } }
}

/// An ACP agent that does what a check says, and writes down the prompts and cancels it had.
private final class StepAgent: Sendable {
    let program: MadeProgram
    private struct Had { var prompts: [AcpJSON] = [], open: [AcpJSON] = [], cancels = 0 }
    private let had = Mutex(Had())
    var prompts: [AcpJSON] { had.withLock { $0.prompts } }
    var cancels: Int { had.withLock { $0.cancels } }
    var words: [String] { prompts.map { ($0["params"]?["prompt"]?.array ?? []).compactMap { $0["text"]?.string }.joined(separator: " | ") } }

    /// `cancelled`: which cancel it hears. `takes`: what it does with a prompt after the first.
    init(_ harness: String, cancelled: Int = 1, takes: @escaping @Sendable (StepAgent, AcpJSON) -> Void = { _, _ in }, other: @escaping @Sendable (MadeProgram, String, AcpJSON) -> Bool = { _, _, _ in false }) {
        let owner = MidwayBox<StepAgent?>(nil)
        program = MadeProgram.acp(AcpScript.asking(harness)) { program, method, said in
            guard let agent = owner.value else { return false }
            switch method {
            case "session/prompt":
                let count = agent.had.withLock { $0.prompts.append(said); $0.open.append(said); return $0.prompts.count }
                if count > 1 { takes(agent, said) }
                return true
            case "session/cancel":
                let open = agent.had.withLock { had -> [AcpJSON] in
                    had.cancels += 1
                    guard had.cancels == cancelled else { return [] }
                    defer { had.open = [] }
                    return had.open
                }
                for prompt in open { program.reply(prompt, #"{"stopReason":"cancelled"}"#) }
                return true
            default: return other(program, method, said)
            }
        }
        owner.set(self)
    }

    func begin(_ id: String) { program.update(#"{"sessionUpdate":"tool_call","toolCallId":"\#(id)","title":"npm test","kind":"execute","status":"in_progress","rawInput":{"command":"npm test"}}"#) }
    func end(_ id: String, _ status: String = "completed") { program.update(#"{"sessionUpdate":"tool_call_update","toolCallId":"\#(id)","status":"\#(status)","content":[{"type":"content","content":{"type":"text","text":"ok"}}]}"#) }
    func says(_ text: String, _ message: String) { program.update(#"{"sessionUpdate":"agent_message_chunk","messageId":"\#(message)","content":{"type":"text","text":"\#(text)"}}"#) }
    private func answered(_ prompt: AcpJSON) { had.withLock { $0.open.removeAll { $0["id"] == prompt["id"] } } }
    func over(_ prompt: AcpJSON) { answered(prompt); program.reply(prompt, #"{"stopReason":"end_turn"}"#) }
    func over(_ prompt: Int) { over(prompts[prompt]) }
    func refuse(_ prompt: AcpJSON, _ words: String) { answered(prompt); program.refuse(prompt, words) }
}

extension Tests {
    /// Part of SHELLSTAR_TEST_ONLY=chatcommands, and alone SHELLSTAR_TEST_ONLY=midway.
    static func chatMidway() async throws {
        chatMidwayLine()
        chatMidwayTogether()
        try chatMidwayRecords()
        try await chatMidwayBetween()
        try await chatMidwayBetweenTurns()
        try await chatMidwayOwnWays()
        try await chatMidwayFell()
        try await chatMidwayDied()
        try await chatMidwayFellAtOnce()
        try await chatMidwayHermesStopped()
        try await chatMidwayAgain()
        try await chatMidwayPi()
        try await chatMidwayCodex()
        try await chatMidwayClaude()
        try await chatMidwayQueue()
        try await chatMidwayQueueEnds()
        try await chatMidwayAfterStop()
        try await chatMidwayUnsure()
        try await chatMidwayLate()
        try await chatMidwayBetweenPlaces()
        try await chatMidwayClaudeStopped()
        try await chatMidwayOrder()
        try await chatMidwayField()
        try await chatMidwayQuit()
        try await chatStopSaid()
        await chatMidwayWords()
    }

    nonisolated private static func users(_ chat: ChatTranscript) -> [String] {
        chat.turns.flatMap(\.items).compactMap { item in
            switch item.content {
            case .user(let message): ChatUndo.parted(message.text).text
            case .tool: item.id
            case .assistant(let text): "“" + text.text + "”"
            default: nil
            }
        }
    }
    private static func message(_ text: String) -> ChatUserMessage { ChatUserMessage(text: ChatMidway.told(text)) }

    static func chatMidwayLine() {
        let told = ChatMidway.told("How far are you?"), parted = ChatUndo.parted(told)
        check(told == "How far are you?\n\n" + ChatMidway.line && parted == .init(text: "How far are you?", notes: [], midway: ChatMidway.line) && ChatMidway.isOne(told),
              "A message for the turn that runs goes with a line for the model, which the bubble has apart: \(parted)")
        check(ChatMidway.told("", stopping: true) == ChatMidway.stopped && ChatUndo.parted(ChatMidway.stopped) == .init(text: "", notes: [], midway: ChatMidway.stopped),
              "One of files alone has the line alone, and one a step was stopped for says that")
        check(!ChatMidway.isOne("Go on") && !ChatMidway.isOne(ChatMidway.line + "\nand more") && ChatUndo.parted("(Sent while you were away.)").midway == nil, "Words that only look like it stay the person's")
        check(ChatMidway.caption(ChatMidway.line[...]) == "Read while it worked" && ChatMidway.caption(ChatMidway.stopped[...]) == "Its step was stopped for this", "What the bubble says of each")
    }

    /// An agent without a way of its own: the prompt is cancelled once a step is over, and the message goes in its place, in the same turn.
    /// Several that were read after one step, which a harness keeps as one message.
    static func chatMidwayTogether() {
        let one = ChatMidway.told("Also the tax"), two = ChatMidway.told("At the end\n\nsay the sum"), stopped = ChatMidway.told("Not that one", stopping: true), bare = ChatMidway.told("")
        let note = ChatLineNote(path: "/p/cart.ts", lines: [.init(text: "let a = 1")], place: .lines(3, 3), words: "Why?"), noted = ChatMidway.told(ChatLineNote.told([note], "The rest is fine", folder: "/p"))
        let read = ChatFileWords.section("/p/a.txt", "beans\n\n" + ChatMidway.line), filed = one + "\n[Image: /p/x.png]\n\n" + read + "\n" + ChatFileWords.section("/p/b.txt", nil)
        for gap in ["\n\n", "\n"] {
            for all in [[one, two], [two, stopped, one], [bare, one], [noted, one, noted], [filed, one, filed], [filed, bare]] {
                let got = ChatMidway.apart(all.joined(separator: gap))
                check(got == all, "Several read after one step are each a message of its own: \(got)")
            }
        }
        // Whatever the person writes stays one message.
        for text in ["Go", one, filed, noted, "What is this?\n\n" + ChatMidway.line + "\n\nIt stood in my chat.", "It said:\n" + ChatMidway.line + "\nWhy?\n\n" + ChatMidway.line,
                     "Is \u{201C}" + ChatMidway.line + "\u{201D} yours?\n\n" + ChatMidway.line, one + "\n\nAnd more"] {
            check(ChatMidway.apart(text) == [text], "What only has the line in it is one message: \(ChatMidway.apart(text))")
        }
        check(ChatMidway.isOne(filed) && ChatMidway.isOne(one + "\n\n" + two) && !ChatMidway.isOne(one + "\n\nAnd more") && !ChatMidway.isOne(stopped) && ChatMidway.isOne(stopped, orStopped: true),
              "One with files behind the line was read within its turn as well")
        // From the records, and from there in everything that has the words.
        for gap in ["\n\n", "\n"] {
            var built = AcpHistory.Builder("vibe"), chat = ChatTranscript(session: ChatSession(harness: "vibe", folder: "/p", model: "m", permission: .ask))
            built.prompt("Go")
            built.call("a", name: "bash", input: ["command": "npm test"])
            built.result("a", output: "ok", failed: false)
            built.prompt([noted, two].joined(separator: gap))
            built.text("Done.")
            built.prompt("Next")
            for event in built.end() { chat.apply(event) }
            let messages: [String] = chat.turns[0].items.compactMap { if case .user(let message) = $0.content { message.text } else { nil } }
            let parts = messages.map { ChatUndo.parted($0) }, told = parts.map { $0.midway != nil }
            check(chat.turns.count == 2 && parts.map(\.text) == ["Go", "The rest is fine", "At the end\n\nsay the sum"] && parts.map(\.onLines.count) == [0, 1, 0] && parts[1].onLines.first?.words == "Why?" && told == [false, true, true],
                  "Two in one record are two bubbles of the turn, each with its notes: \(chat.turns.count) \(parts)")
            var texts: [String] = ChatBlock.of(chat.turns).flatMap { ChatFinding.texts($0) }
            texts += parts.map(\.whole)
            texts += messages.compactMap { KeptPrompt.words(of: $0) }
            texts.append(ChatCopy.conversation(chat.turns))
            check(!texts.contains { $0.contains("Sent while") } && texts.contains("At the end\n\nsay the sum"), "The app's line is in no find, no copy and no kept prompt: \(texts)")
        }
    }

    /// The records of Qwen Code and Codex have each such message by itself, in a way of their own.
    static func chatMidwayRecords() throws {
        let home = fm.temporaryDirectory.appendingPathComponent("midway-records-" + UUID().uuidString), id = "0199a6f2-1111-7222-8333-444455556666"
        defer { try? fm.removeItem(at: home) }
        func write(_ path: String, _ lines: [String]) throws {
            let file = home.appendingPathComponent(path)
            try fm.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data(lines.joined(separator: "\n").utf8).write(to: file)
        }
        func json(_ text: String) -> String { AcpJSON.string(text).text }
        func shown(_ turns: [ChatTurn]?) -> [[String]] {
            (turns ?? []).map { turn in turn.items.compactMap { if case .user(let message) = $0.content { ChatUndo.parted(message.text).text } else { nil } } }
        }
        let first = ChatMidway.told("Also the tax"), second = ChatMidway.told("And the notes"), right = [["Go", "Also the tax", "And the notes"], ["Next"]]
        func codex(_ text: String) -> [String] {
            [#"{"type":"event_msg","payload":{"type":"user_message","message":\#(json(text))}}"#,
             #"{"type":"event_msg","payload":{"type":"item_completed","item":{"type":"UserMessage","id":"i","content":[{"type":"text","text":\#(json(text))}]}}}"#]
        }
        let reply = #"{"type":"response_item","payload":{"type":"message","role":"assistant","id":"m","content":[{"type":"output_text","text":"Yes."}]}}"#
        func turn(_ word: String, _ id: String) -> String { #"{"type":"event_msg","payload":{"type":"\#(word)","turn_id":"\#(id)"}}"# }
        try write("codex/sessions/2026/12/28/rollout-2026-12-28T10-00-00-\(id).jsonl", [#"{"type":"session_meta","payload":{"id":"\#(id)","cwd":"/p"}}"#, turn("task_started", "t1")] + codex("Go") + [reply] + codex(first) + codex(second)
                  + [reply, turn("task_complete", "t1"), turn("task_started", "t2")] + codex("Next") + [reply, turn("task_complete", "t2")])
        let rollout = shown(ChatHistory.read(harness: "codex", folder: "/p", session: id, codex: home.appendingPathComponent("codex"))?.turns)
        check(rollout == right, "What Codex read within a turn is in that one, in its records too: \(rollout)")
        func qwen(_ text: String, midway: Bool = false) -> String {
            midway ? #"{"type":"user","provenance":"real_user","subtype":"mid_turn_user_message","message":{"role":"user","parts":[{"text":\#(json("\n[User message received during tool execution]: " + text))}]},"systemPayload":{"displayText":\#(json(text))}}"#
                : #"{"type":"user","provenance":"real_user","message":{"role":"user","parts":[{"text":\#(json(text))}]}}"#
        }
        let answer = #"{"type":"assistant","model":"m","message":{"role":"model","parts":[{"text":"Yes."}]}}"#
        try write("qwen/projects/-p/chats/\(id).jsonl", [qwen("Go"), answer, qwen(first, midway: true), qwen("And the notes", midway: true), answer, qwen("Next"), answer])
        var places = AcpHistory.Places()
        places.qwen = home.appendingPathComponent("qwen")
        let chat = shown(AcpHistory.read(harness: "qwen", session: id, folder: "/p", places: places)?.turns)
        check(chat == right, "and so is what Qwen Code did, also one that was written in its terminal: \(chat)")
    }

    static func chatMidwayBetween() async throws {
        for harness in ["vibe", "copilot", "omp"] {
            let agent = StepAgent(harness), engine = AcpEngine(harness: harness, grace: .milliseconds(600)) { _, _ in agent.program.agent }, watch = AcpWatch(engine)
            try await engine.start(ChatStart(folder: "/p", model: "demo-model", permission: .ask))
            let idle = try await engine.add(message("Nothing runs"), stopping: false)
            check(idle == .refused && agent.prompts.isEmpty, "\(harness): with no turn running a message is left to be sent as one of its own")
            try await engine.send(ChatUserMessage(text: "Go"))
            agent.begin("a")
            agent.begin("b")
            await watch.wait { $0.item("b") != nil }
            let became = try await engine.add(message("Also the tax"), stopping: false)
            agent.end("a")
            try await Task.sleep(for: AcpEngine.pause + .milliseconds(120))
            check(agent.cancels == 0 && users(watch.chat) == ["Go", "a", "b"], "\(harness): while a call of the step is under way the message waits: \(became) \(agent.cancels) \(users(watch.chat))")
            // The next call of a program that the model wrote begins as the one before ends.
            agent.end("b")
            agent.begin("c")
            try await Task.sleep(for: AcpEngine.pause + .milliseconds(120))
            check(agent.cancels == 0, "\(harness): a call that begins as the last one ends is of the same step")
            agent.end("c")
            var chat = await watch.wait { users($0).last == "Also the tax" }
            check(agent.cancels == 1 && agent.words == ["Go", ChatMidway.told("Also the tax")] && chat.turns.count == 1 && chat.openTurn != nil && users(chat) == ["Go", "a", "b", "c", "Also the tax"],
                  "\(harness): then the prompt is cancelled and the message goes in its place, in the same turn: \(agent.cancels) \(agent.words) \(users(chat))")
            check(["a", "b", "c"].allSatisfy { id in if case .tool(let call)? = chat.item(id)?.content { call.status == .done } else { false } }, "\(harness): and what the step did stays done")
            agent.program.words("Both are done.")
            agent.over(1)
            chat = await watch.wait { $0.openTurn == nil }
            check(chat.turns.map(\.stop) == [.endTurn] && users(chat).last == "“Both are done.”" && chat.acpNotices.isEmpty, "\(harness): the turn goes on with it and ends once: \(chat.turns.map(\.stop)) \(users(chat))")
            await engine.stop()
        }
    }

    /// What can come between: it is taken back, the turn is stopped or ends, the cancel isn't heard at once, a step is stopped for it, and
    /// Mistral Vibe's subagents work beside it.
    static func chatMidwayBetweenTurns() async throws {
        func begun(_ agent: StepAgent, _ harness: String = "vibe") async throws -> (AcpEngine, AcpWatch) {
            let engine = AcpEngine(harness: harness, grace: .milliseconds(600)) { _, _ in agent.program.agent }, watch = AcpWatch(engine)
            try await engine.start(ChatStart(folder: "/p", model: "demo-model", permission: .ask))
            try await engine.send(ChatUserMessage(text: "Go"))
            agent.begin("a")
            await watch.wait { $0.item("a") != nil }
            return (engine, watch)
        }
        func id(_ added: ChatAdded) -> String { if case .waits(let id, _) = added { id } else { "" } }

        var agent = StepAgent("vibe"), (engine, watch) = try await begun(agent)
        let first = try await engine.add(message("One"), stopping: false), second = try await engine.add(message("Two"), stopping: false)
        let back = await engine.takeBack(id(first)), again = await engine.takeBack(id(first))
        _ = try await engine.add(message("Three"), stopping: false)
        agent.end("a")
        var chat = await watch.wait { users($0).last == "Three" }
        check(back && !again && agent.prompts.count == 2 && agent.words.last == ["Two", "Three"].map { ChatMidway.told($0) }.joined(separator: " | ") && users(chat) == ["Go", "a", "Two", "Three"],
              "One that waits can be taken back, and the others go together, in their order: \(agent.words) \(users(chat))")
        let late = await engine.takeBack(id(second))
        check(!late, "and not once the model has it")
        // The turn ends before the step after it: nothing is cancelled, and the chat has the message.
        _ = try await engine.add(message("Four"), stopping: false)
        agent.over(1)
        chat = await watch.wait { $0.openTurn == nil }
        try await Task.sleep(for: AcpEngine.pause + .milliseconds(100))
        check(agent.cancels == 1 && agent.prompts.count == 2 && chat.turns.count == 1 && !users(chat).contains("Four"), "A turn that ends first leaves it to the chat: \(agent.cancels) \(users(chat))")
        await engine.stop()

        // Stop while it waits, and while the prompt is on its way out for it.
        for passing in [false, true] {
            agent = StepAgent("vibe", cancelled: passing ? 2 : 1)
            (engine, watch) = try await begun(agent)
            _ = try await engine.add(message("Later"), stopping: false)
            if passing { agent.end("a"); _ = await commandSoon { agent.cancels == 1 } }
            await engine.interrupt()
            chat = await watch.wait { $0.openTurn == nil }
            try await Task.sleep(for: AcpEngine.pause + .milliseconds(100))
            check(chat.turns.map(\.stop) == [.cancelled] && agent.prompts.count == 1 && !users(chat).contains("Later"), "Stop ends the turn, and nothing goes after it (\(passing ? "with" : "without") a cancel under way): \(chat.turns.map(\.stop)) \(agent.words)")
            await engine.stop()
        }

        // The first cancel fell between two requests, and nobody heard it.
        agent = StepAgent("vibe", cancelled: 2)
        (engine, watch) = try await begun(agent)
        let waits = try await engine.add(message("Heard?"), stopping: false)
        agent.end("a")
        _ = await commandSoon { agent.cancels == 1 }
        let kept = await engine.takeBack(id(waits))
        chat = await watch.wait { users($0).last == "Heard?" }
        check(!kept && agent.cancels == 2 && agent.prompts.count == 2 && chat.turns.count == 1, "A cancel that isn't heard is said again, and until then the message stays with the engine: \(agent.cancels) \(users(chat))")
        await engine.stop()

        // The step is stopped for it, and nothing else.
        agent = StepAgent("goose")
        (engine, watch) = try await begun(agent, "goose")
        let now = try await engine.add(ChatUserMessage(text: ChatMidway.told("Not that one", stopping: true)), stopping: true)
        chat = await watch.wait { users($0).last == "Not that one" }
        check(now != .refused && agent.cancels == 1 && chat.turns.count == 1 && chat.openTurn != nil, "Stop This Step and Send cancels at once, and the turn goes on: \(agent.cancels) \(users(chat))")
        func status(_ chat: ChatTranscript) -> ChatToolCall.Status? { if case .tool(let call)? = chat.item("a")?.content { call.status } else { nil } }
        let unsaid = status(chat)
        agent.end("a", "failed")
        agent.begin("b")
        await watch.wait { $0.item("b") != nil }
        let next = try await engine.add(message("And the total"), stopping: false)
        agent.end("b")
        chat = await watch.wait { users($0).last == "And the total" }
        check(unsaid == .cancelled && status(chat) == .cancelled && next != .refused, "The call it ended reads as stopped, whether the agent says nothing of it or that it failed, and the next step is over in its time: \(String(describing: unsaid)) \(String(describing: status(chat))) \(users(chat))")
        await engine.stop()

        // A quick model's next call begins as the cancel is on its way: it was stopped and didn't fail, and the model is told to run it again.
        for ends in ["failed", "completed", ""] {
            agent = StepAgent("vibe", cancelled: 2)
            (engine, watch) = try await begun(agent)
            _ = try await engine.add(message("Also the tax"), stopping: false)
            agent.end("a")
            _ = await commandSoon { agent.cancels == 1 }
            agent.begin("b")
            await watch.wait { $0.item("b") != nil }
            if !ends.isEmpty { agent.end("b", ends) }
            chat = await watch.wait { users($0).last == "Also the tax" }
            let row = if case .tool(let call)? = chat.item("b")?.content { "\(call.status)" } else { "none" }, over = ends == "completed"
            check(row == (over ? "done" : "cancelled") && agent.words.last == ChatMidway.told("Also the tax", stopping: !over) && chat.turns.count == 1 && chat.turns[0].stop == nil,
                  "One that the cancel ends reads as stopped, and the message says that it was (\(ends)): \(row) \(agent.words.last ?? "-")")
            await engine.stop()
        }

        // The next call asks first, before there was a gap: the message goes in before it, nobody is asked, and the model takes it again.
        for harness in ["opencode", "omp", "copilot", "vibe"] {
            agent = StepAgent(harness, takes: { agent, said in if harness == "opencode", agent.prompts.count == 2 { agent.refuse(said, "Session already has an active ACP prompt") } })
            (engine, watch) = try await begun(agent, harness)
            _ = try await engine.add(message("Also the tax"), stopping: false)
            if harness == "opencode" { _ = await commandSoon { agent.prompts.count == 2 } }
            agent.end("a")
            agent.begin("b")
            await watch.wait { $0.item("b") != nil }
            // Within the first tenth of a second Vibe's next call counts as one of the same program.
            if harness == "vibe" { try await Task.sleep(for: AcpEngine.pause + .milliseconds(30)) }
            let quiet = agent.cancels == 0
            agent.program.ask(9, "b")
            chat = await watch.wait { users($0).last == "Also the tax" }
            let row = if case .tool(let call)? = chat.item("b")?.content { "\(call.status) \(call.unanswered)" } else { "none" }
            check(quiet && row == "cancelled true" && agent.program.answer(to: 9)?["result"]?["outcome"]?["outcome"]?.string == "cancelled" && chat.acpApprovals.isEmpty
                  && agent.words.last == ChatMidway.told("Also the tax", stopping: true) && agent.cancels == 1 && chat.turns.count == 1,
                  "\(harness): a call that asks before there was a gap makes room for the message: \(row) \(agent.program.answer(to: 9)?.text ?? "-") \(agent.words.last ?? "-")")
            await engine.stop()
        }

        // A turn that failed is over: its message is no answer to what waited.
        agent = StepAgent("vibe", cancelled: 9)
        (engine, watch) = try await begun(agent)
        _ = try await engine.add(message("Still there?"), stopping: false)
        agent.end("a")
        _ = await commandSoon { agent.cancels == 1 }
        agent.refuse(agent.prompts[0], "The model's server is gone")
        chat = await watch.wait { $0.openTurn == nil }
        check(agent.prompts.count == 1 && chat.turns.count == 1 && chat.turns[0].stop != .cancelled, "A prompt that failed ends its turn, and the message stays with the chat: \(chat.turns.map(\.stop))")
        await engine.stop()
    }

    /// The agents with a way of their own.
    static func chatMidwayOwnWays() async throws {
        func begun(_ agent: StepAgent, _ harness: String) async throws -> (AcpEngine, AcpWatch) {
            let engine = AcpEngine(harness: harness, grace: .milliseconds(600)) { _, _ in agent.program.agent }, watch = AcpWatch(engine)
            try await engine.start(ChatStart(folder: "/p", model: "demo-model", permission: .ask))
            try await engine.send(ChatUserMessage(text: "Go"))
            return (engine, watch)
        }
        // OpenCode 1 takes a second prompt into the turn.
        var agent = StepAgent("opencode"), (engine, watch) = try await begun(agent, "opencode")
        agent.says("I look.", "m1")
        agent.begin("a")
        await watch.wait { $0.item("a") != nil }
        _ = try await engine.add(message("Also the tax"), stopping: false)
        try await Task.sleep(for: .milliseconds(80))
        let before = users(watch.chat)
        agent.end("a")
        var chat = await watch.wait { users($0).last == "Also the tax" }
        check(agent.prompts.count == 2 && agent.cancels == 0 && before == ["Go", "“I look.”", "a"], "opencode: the message goes as a second prompt, and shows once the step is over: \(agent.words) \(before) \(users(chat))")
        agent.says("One.", "m2")
        await watch.wait { users($0).last == "“One.”" }
        _ = try await engine.add(message("And the total"), stopping: false)
        agent.says(" More.", "m2")
        agent.says("Two.", "m3")
        chat = await watch.wait { users($0).last == "“Two.”" }
        check(users(chat).suffix(3) == ["“One. More.”", "And the total", "“Two.”"], "opencode: one that came while it wrote stands before what it writes next: \(users(chat))")
        agent.over(0); agent.over(1)
        try await Task.sleep(for: .milliseconds(60))
        let open = watch.chat.openTurn != nil
        agent.over(2)
        chat = await watch.wait { $0.openTurn == nil }
        check(open && chat.turns.map(\.stop) == [.endTurn], "opencode: the turn is over once all its prompts are: \(open) \(chat.turns.map(\.stop))")
        await engine.stop()
        // OpenCode 2 has no such way, and says its version as it starts: the app keeps the message, and has it at once.
        for (version, takes) in [("1.19.6", ChatTakes.given), ("2.6.7", .kept)] {
            agent = StepAgent("opencode", other: { program, method, said in
                guard method == "initialize" else { return false }
                program.reply(said, #"{"protocolVersion":1,"agentInfo":{"name":"OpenCode","version":"\#(version)"},"agentCapabilities":{}}"#)
                return true
            })
            (engine, watch) = try await begun(agent, "opencode")
            check(engine.capabilities.adding == takes, "opencode \(version): what the chat may do with a message until it is read: \(engine.capabilities.adding)")
            await engine.stop()
        }
        // One whose version isn't known refuses it. The turn goes on, and the message waits for the end of the step.
        agent = StepAgent("opencode", takes: { agent, said in if agent.prompts.count == 2 { agent.refuse(said, "Session already has an active ACP prompt") } })
        (engine, watch) = try await begun(agent, "opencode")
        agent.begin("a")
        await watch.wait { $0.item("a") != nil }
        _ = try await engine.add(message("Also the tax"), stopping: false)
        try await Task.sleep(for: .milliseconds(80))
        let stands = watch.chat.openTurn != nil && watch.chat.acpNotices.isEmpty
        agent.end("a")
        chat = await watch.wait { users($0).last == "Also the tax" }
        check(stands && agent.cancels == 1 && agent.prompts.count == 3 && chat.turns.count == 1, "opencode 2: a prompt that is refused leaves the turn as it is, and goes after the step: \(agent.cancels) \(agent.words) \(users(chat))")
        await engine.stop()

        // Goose has a request for it, with its run's id, and says the message back as the model reads it.
        for refuses in [false, true] {
            let box = MidwayBox<AcpJSON?>(nil)
            agent = StepAgent("goose", other: { program, method, said in
                guard method == "_goose/unstable/session/steer" else { return false }
                box.set(said["params"])
                if refuses { program.refuse(said, "Invalid params") } else { program.reply(said, #"{"runId":"run_1","messageId":"steer_1"}"#) }
                return true
            })
            (engine, watch) = try await begun(agent, "goose")
            agent.program.update(#"{"sessionUpdate":"session_info_update","_meta":{"goose":{"activeRunId":"run_1"}}}"#)
            agent.begin("a")
            await watch.wait { $0.item("a") != nil }
            _ = try await engine.add(message("Also the tax"), stopping: false)
            agent.end("a")
            if !refuses {
                try await Task.sleep(for: AcpEngine.pause + .milliseconds(100))
                let quiet = users(watch.chat)
                agent.program.update(#"{"sessionUpdate":"user_message_chunk","content":{"type":"text","text":"Also the tax"},"messageId":"steer_1","_meta":{"goose":{"messageId":"steer_1","steer":true}}}"#)
                chat = await watch.wait { users($0).last == "Also the tax" }
                check(box.value?["expectedRunId"]?.string == "run_1" && box.value?["prompt"]?.array?.first?["text"]?.string == ChatMidway.told("Also the tax") && quiet == ["Go", "a"] && agent.cancels == 0 && agent.prompts.count == 1,
                      "goose: the message goes by its own request, and shows once Goose says it back: \(box.value?.text ?? "-") \(quiet)")
            } else {
                chat = await watch.wait { users($0).last == "Also the tax" }
                check(agent.cancels == 1 && agent.prompts.count == 2 && chat.turns.count == 1, "goose: refused, it waits for the end of the step as with any other: \(agent.cancels) \(users(chat))")
            }
            await engine.stop()
        }

        // Hermes Agent has a command for it, which it answers at once.
        agent = StepAgent("hermes", takes: { agent, said in
            agent.program.words("\u{23E9} Steer queued for the active turn: Also the tax")
            agent.over(said)
        })
        (engine, watch) = try await begun(agent, "hermes")
        agent.program.words("I look.")
        await watch.wait { users($0).last == "“I look.”" }
        let early = try await engine.add(message("Also the tax"), stopping: false)
        try await Task.sleep(for: .milliseconds(60))
        let held = agent.prompts.count
        agent.begin("a")
        _ = await commandSoon { agent.prompts.count == 2 }
        agent.end("a")
        chat = await watch.wait { users($0).last == "Also the tax" }
        check(early != .refused && held == 1 && agent.words.last == "/steer " + ChatMidway.told("Also the tax") && users(chat) == ["Go", "“I look.”", "a", "Also the tax"] && chat.openTurn != nil,
              "hermes: the message goes as /steer once a call is under way, and what Hermes says of it isn't shown: \(held) \(agent.words) \(users(chat))")
        await engine.stop()
        // One that Hermes hasn't answered by the step's end isn't said to be read: a Stop gives it back, and the turn's end doesn't.
        for stops in [false, true] {
            let slow = MidwayBox<AcpJSON?>(nil)
            agent = StepAgent("hermes", takes: { _, said in slow.set(said) })
            (engine, watch) = try await begun(agent, "hermes")
            agent.begin("a")
            await watch.wait { $0.item("a") != nil }
            _ = try await engine.add(message("Also the tax"), stopping: false)
            _ = await commandSoon { slow.value != nil }
            agent.end("a")
            try await Task.sleep(for: AcpEngine.pause + .milliseconds(80))
            let quiet = users(watch.chat)
            if stops {
                agent.program.words("Your /steer was not sent because the turn was stopped: Also the tax")
                await engine.interrupt()
            } else {
                if let said = slow.value { agent.over(said) }
                agent.over(0)
            }
            chat = await watch.wait { $0.openTurn == nil }
            check(quiet == ["Go", "a"] && users(chat) == ["Go", "a"] + (stops ? [] : ["Also the tax"]), "hermes: one it hasn't answered yet isn't read, \(stops ? "and a Stop leaves it to the chat" : "and is by the turn's end"): \(quiet) \(users(chat))")
            await engine.stop()
        }

        // Qwen Code asks for it.
        agent = StepAgent("qwen")
        (engine, watch) = try await begun(agent, "qwen")
        func drain(_ id: Int, _ more: String = "") { agent.program.say(#"{"jsonrpc":"2.0","id":\#(id),"method":"craft/drainMidTurnQueue","params":{"sessionId":"ses_1"\#(more)}}"#) }
        drain(70)
        _ = await commandSoon { agent.program.answer(to: 70) != nil }
        agent.begin("a")
        await watch.wait { $0.item("a") != nil }
        _ = try await engine.add(message("Also the tax"), stopping: false)
        agent.end("a")
        try await Task.sleep(for: AcpEngine.pause + .milliseconds(100))
        drain(71); drain(72); drain(73, #","waitForUserInput":true"#)
        _ = await commandSoon { agent.program.answer(to: 73) != nil }
        chat = await watch.wait { users($0).last == "Also the tax" }
        check(agent.program.answer(to: 70)?["result"]?["messages"] == .array([]) && agent.program.answer(to: 71)?["result"]?["messages"] == .array([.string(ChatMidway.told("Also the tax"))]) && agent.program.answer(to: 72)?["result"]?["messages"] == .array([])
              && agent.program.answer(to: 73)?["error"] != nil && agent.cancels == 0 && agent.prompts.count == 1 && chat.acpNotices.isEmpty,
              "qwen: it is asked for what waits after each step, is told of nothing too, and has each message once: \(agent.program.answer(to: 70)?.text ?? "-") \(agent.program.answer(to: 71)?.text ?? "-")")
        await engine.stop()
    }

    /// A conversation that the agent says again: a message read within a turn stays in it, by its line, and what Copilot in its Autopilot
    /// told itself, in messages that say nothing, is no message.
    /// OpenCode 1 answers a message's own request with an error now and then, before the step is over or long after. The message is where
    /// the model read it, or it waits: never both, and never neither.
    static func chatMidwayFell() async throws {
        let folder = fm.temporaryDirectory.appendingPathComponent("midway-fell-" + UUID().uuidString, isDirectory: true)
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: folder) }
        let error = "Internal error: OpenCode service failure", told = ChatMidway.told("Also the tax")
        enum When: CaseIterable { case before, at, after, atEnd, twice, twiceAtEnd, there, unread, shapeless, forbidden, refused, stopped, metThere, metNot, metUnread }
        func row(_ id: String, _ session: String, _ text: String) -> String {
            "INSERT INTO part VALUES ('\(id)', 'm', '\(session)', \(Int(Date().timeIntervalSince1970 * 1000)), 0, '{\"type\":\"text\",\"text\":\"\(text.replacingOccurrences(of: "\n", with: "\\n"))\"}')"
        }
        for when in When.allCases {
            let agent = StepAgent("opencode"), database = folder.appendingPathComponent("\(when).db")
            let engine = AcpEngine(harness: "opencode", grace: .milliseconds(600), databases: { [database] }) { _, _ in agent.program.agent }
            let chat = ChatSessionController(harness: "opencode", folder: "/p", model: "demo-model") { _ in engine }
            let was = ChatSessionController.graceful
            defer { ChatSessionController.graceful = was }
            ChatSessionController.graceful = .milliseconds(30)
            // The session is there, and the message isn't, unless the case says otherwise. Another session has the same words.
            let table = "CREATE TABLE part (id TEXT, message_id TEXT, session_id TEXT, time_created INTEGER, time_updated INTEGER, data TEXT)"
            if when == .shapeless { _ = Self.database(database, ["CREATE TABLE part (id TEXT, session TEXT)"]) }
            else if ![.unread, .metUnread].contains(when) { _ = Self.database(database, [table, row("1", "ses_1", "Go"), row("2", "ses_2", told)] + ([.there, .metThere].contains(when) ? [row("3", "ses_1", told)] : [])) }
            func users() -> [String] { Self.users(chat.transcript).filter { !$0.hasPrefix("“") } }
            /// The message stands in the chat, or it waits.
            func once() -> Bool { users().count { $0 == "Also the tax" } + chat.queued.count { $0.text == "Also the tax" } == 1 }
            try await chat.send("Go")
            agent.begin("a")
            _ = await commandSoon { chat.transcript.item("a") != nil }
            chat.draft = "Also the tax"
            try await chat.enter()
            _ = await commandSoon { agent.prompts.count == 2 && chat.queued.first?.given?.isEmpty == false }
            var ones = [once()]
            func read() async { _ = await commandSoon { users().last == "Also the tax" }; ones.append(once()) }
            func waits(_ kept: Bool) async { _ = await commandSoon { chat.queued.first?.kept == kept && users().last != "Also the tax" }; ones.append(once()) }
            func over() async { _ = await commandSoon { chat.status == .idle }; ones.append(once()) }
            var well = false, how = ""
            switch when {
            case .before, .at:
                if when == .at { agent.end("a") }
                agent.refuse(agent.prompts[1], error)
                if when == .before { try await Task.sleep(for: .milliseconds(60)); ones.append(once()); agent.end("a") }
                // It goes in after the step then, in place of the prompt.
                _ = await commandSoon { agent.prompts.count == 3 }
                await read()
                agent.over(2)
                await over()
                well = agent.words.last == told && agent.cancels == 1 && users() == ["Go", "a", "Also the tax"]
            case .after:
                agent.end("a")
                await read()
                agent.begin("b")
                _ = await commandSoon { chat.transcript.item("b") != nil }
                agent.refuse(agent.prompts[1], error)
                await waits(false)
                how = "\(users())"
                agent.end("b")
                await read()
                agent.over(2)
                await over()
                well = how == "\(["Go", "a", "b"])" && agent.words.last == told && users() == ["Go", "a", "b", "Also the tax"]
            case .atEnd, .twiceAtEnd:
                agent.end("a")
                await read()
                agent.over(0)
                try await Task.sleep(for: .milliseconds(60))
                agent.refuse(agent.prompts[1], error)
                // Nothing else is open in the turn: it goes at once.
                _ = await commandSoon { agent.prompts.count == 3 }
                ones.append(once())
                if when == .atEnd { agent.over(2) } else { agent.refuse(agent.prompts[2], error) }
                await over()
                well = agent.words.last == told && agent.cancels == 0 && chat.turns.last?.stop == .endTurn && (when == .atEnd ? users().last == "Also the tax" && chat.queued.isEmpty : chat.queued.map(\.kept) == [true] && chat.resting)
            case .twice:
                agent.refuse(agent.prompts[1], error)
                agent.end("a")
                _ = await commandSoon { agent.prompts.count == 3 }
                await read()
                agent.refuse(agent.prompts[2], error)
                await waits(true)
                await over()
                try await Task.sleep(for: .milliseconds(80))
                well = agent.prompts.count == 3 && chat.queued.map(\.kept) == [true] && chat.resting && ChatQueuedRow.resting(1, doubted: chat.queued.count(where: \.doubted)) == "Not sent yet" && users() == ["Go", "a"]
            case .there:
                // OpenCode has written it down all the same: it isn't given twice.
                agent.refuse(agent.prompts[1], error)
                await read()
                agent.end("a")
                agent.over(0)
                await over()
                well = agent.prompts.count == 2 && users() == ["Go", "a", "Also the tax"] && chat.queued.isEmpty && chat.turns.last?.stop == .endTurn
            case .unread, .shapeless, .forbidden:
                // Nothing says whether it arrived: it isn't given on a guess, and waits for the person with the reason.
                if when == .forbidden { try fm.setAttributes([.posixPermissions: 0], ofItemAtPath: database.path) }
                agent.end("a")
                await read()
                agent.refuse(agent.prompts[1], error)
                _ = await commandSoon { chat.queued.first?.kept == true }
                ones.append(once())
                how = "\(chat.queued.first?.why ?? "-")"
                agent.over(0)
                await over()
                try await Task.sleep(for: .milliseconds(80))
                well = how == "OpenCode answered with an error" && agent.prompts.count == 2 && agent.cancels == 0 && users() == ["Go", "a"] && chat.queued.map(\.kept) == [true] && chat.resting
                    && ChatQueuedRow.resting(1, doubted: 0) == "Not sent yet" && chat.turns.last?.stop == .endTurn && KeptComposer(chat)?.queued.first?.left?.given == true
                // The person's Send gives it.
                chat.sendResting()
                _ = await commandSoon { agent.prompts.count == 3 }
                await read()
                well = well && agent.words.last == "Also the tax" && chat.queued.isEmpty
            case .refused:
                // An answer that turns the request down is no riddle, whatever the database says.
                try fm.removeItem(at: database)
                agent.refuse(agent.prompts[1], "Session already has an active ACP prompt")
                agent.end("a")
                await read()
                agent.over(2)
                await over()
                well = agent.words.last == told && agent.cancels == 1 && users() == ["Go", "a", "Also the tax"]
            case .stopped:
                agent.end("a")
                await read()
                await chat.stop()
                agent.refuse(agent.prompts[1], error)
                _ = await commandSoon { chat.status == .idle }
                well = agent.prompts.count == 2
            case .metThere, .metNot, .metUnread:
                // Stop before the model has read it. OpenCode's database says whether it has it, and reads it with the next then.
                await chat.stop()
                await over()
                try await Task.sleep(for: .milliseconds(80))
                ones.removeLast()
                let row = chat.queued.first
                switch when {
                case .metThere:
                    let id = chat.turns.last?.items.last?.id ?? "-"
                    well = users().last == "Also the tax" && chat.queued.isEmpty && chat.draft.isEmpty && !chat.wentOn(after: id) && ChatMidway.caption(ChatMidway.line[...], read: false) == "Sent while it worked"
                case .metNot: well = users() == ["Go", "a"] && chat.queued.isEmpty && chat.draft == "Also the tax"
                default: well = users() == ["Go", "a"] && chat.draft.isEmpty && row?.kept == true && row?.why == "OpenCode may have it already"
                }
                well = well && agent.prompts.count == 2 && chat.turns.last?.stop == .cancelled
            }
            how += " \(agent.words.count) prompts, \(agent.cancels) cancels, \(users()), waits \(chat.queued.map { "\($0.text) \($0.kept)" }), \(String(describing: chat.turns.last?.stop))"
            check(well && (when == .stopped || ones.allSatisfy { $0 }), "opencode: an error for the message's own request, \(when): \(ones) \(how)")
            await chat.end()
        }
    }

    /// A row that an agent writes down while the app looks.
    nonisolated private static func written(_ row: String, into database: URL) {
        var handle: OpaquePointer?
        guard sqlite3_open(database.path, &handle) == SQLITE_OK else { return }
        sqlite3_exec(handle, row, nil, nil, nil)
        sqlite3_close(handle)
    }
    /// Hermes Agent takes one that a Stop met into its conversation as the command it ended is over, and says nothing of it. Its database does.
    static func chatMidwayHermesStopped() async throws {
        let folder = fm.temporaryDirectory.appendingPathComponent("midway-hermes-" + UUID().uuidString, isDirectory: true)
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: folder) }
        let was = ChatSessionController.graceful
        defer { ChatSessionController.graceful = was }
        ChatSessionController.graceful = .milliseconds(30)
        let told = ChatMidway.told("Also the tax")
        // "late": it is written down a moment after the Stop has its answer, between the app's first look and its second.
        for has in ["there", "in the next session", "late", "before", "not"] {
            let agent = StepAgent("hermes", takes: { agent, said in agent.over(said) }), database = folder.appendingPathComponent(has + ".db")
            let looks = Mutex(0), late = Mutex<String?>(nil)
            let engine = AcpEngine(harness: "hermes", grace: .milliseconds(600), databases: {
                if looks.withLock({ $0 += 1; return $0 }) == 2, let row = late.withLock({ $0 }) { Self.written(row, into: database) }
                return [database]
            }) { _, _ in agent.program.agent }
            let chat = ChatSessionController(harness: "hermes", folder: "/p", model: "demo-model") { _ in engine }
            func row(_ session: String, _ text: String, _ at: Double) -> String {
                "INSERT INTO messages VALUES ('\(session)', 'user', '[OUT-OF-BAND USER MESSAGE]\n\(text)\n[/OUT-OF-BAND USER MESSAGE]', \(Date().timeIntervalSince1970 + at))"
            }
            _ = Self.database(database, ["CREATE TABLE messages (session_id TEXT, role TEXT, content TEXT, timestamp REAL)", "CREATE TABLE sessions (id TEXT, parent_session_id TEXT)",
                                         "INSERT INTO sessions VALUES ('ses_1', NULL), ('ses_2', 'ses_1'), ('ses_3', NULL)", row("ses_1", "Go", 0)])
            try await chat.send("Go")
            agent.begin("a")
            _ = await commandSoon { chat.transcript.item("a") != nil }
            chat.draft = "Also the tax"
            try await chat.enter()
            _ = await commandSoon { agent.prompts.count == 2 && chat.queued.first?.given?.isEmpty == false }
            // What Hermes writes down is of now, however long the chat took to get here.
            _ = Self.database(database, [row("ses_3", told, 0)] + (has == "there" ? [row("ses_1", told, 0)] : has == "before" ? [row("ses_1", told, -600)] : has == "in the next session" ? [row("ses_2", told, 0)] : []))
            if has == "late" { late.withLock { $0 = row("ses_1", told, 0) } }
            await chat.stop()
            _ = await commandSoon { chat.status == .idle }
            try await Task.sleep(for: .milliseconds(80))
            let shown = users(chat.transcript), took = has == "there" || has == "in the next session" || has == "late"
            check(shown == ["Go", "a"] + (took ? ["Also the tax"] : []) && chat.queued.isEmpty && chat.draft == (took ? "" : "Also the tax"), "hermes: after Stop a message is in the chat where Hermes has it, and else in the field again (\(has)): \(shown) \(chat.draft)")
            await chat.end()
        }
    }

    /// A program that ends by itself with a message that it keeps itself: its records say, as it goes on, whether it had it.
    static func chatMidwayDied() async throws {
        for had in [false, true] {
            let fake = FakeChatEngine(harness: "codex", adding: .given), chat = ChatSessionController(harness: "codex", folder: "/Users/person/midway", model: "m") { _ in fake }
            let was = ChatSessionController.graceful
            defer { ChatSessionController.graceful = was }
            ChatSessionController.graceful = .milliseconds(30)
            try await chat.send("Go")
            _ = await commandSoon { chat.status == .working }
            chat.draft = "Also the tax"
            try await chat.enter()
            _ = await commandSoon { chat.queued.first?.given?.isEmpty == false }
            // It was at work. One that falls before a word leaves the first message where it stands, and gives the other back.
            await fake.say(.textDelta(id: "a", "One"), .ended(error: "It fell"))
            _ = await commandSoon { !chat.active }
            let waits = chat.queued.map(\.doubted), draft = chat.draft, kept = KeptComposer(chat)
            check(waits == [true] && !draft.contains("Also the tax"), "One that the harness had as it fell waits over the composer, and says that it may have been read: \(waits) \(draft)")
            let next = ChatSessionController(harness: "codex", folder: "/Users/person/midway", model: "m", session: "s") { _ in FakeChatEngine(harness: "codex") }
            kept?.restore(into: next)
            next.load(ChatHistory(turns: [ChatTurn(id: "t", items: ["Go"].map { ChatItem(id: "u", content: .user(ChatUserMessage(text: $0))) } + (had ? [ChatItem(id: "v", content: .user(ChatUserMessage(text: ChatMidway.told("Also the tax"))))] : []), stop: .cancelled, began: Date(timeIntervalSinceNow: -5))]))
            check(next.queued.map(\.text) == (had ? [] : ["Also the tax"]) && !next.queued.contains(where: \.doubted), "and the records tell: \(had) \(next.queued.map(\.text))")
            await chat.end()
        }
    }

    static func chatMidwayFellAtOnce() async throws {
        let fake = FakeChatEngine(harness: "codex", adding: .given), chat = ChatSessionController(harness: "codex", folder: "/Users/person/midway", model: "m") { _ in fake }
        let was = ChatSessionController.graceful
        defer { ChatSessionController.graceful = was }
        ChatSessionController.graceful = .milliseconds(30)
        chat.recorded = false
        try await chat.send("Go")
        _ = await commandSoon { chat.status == .working && chat.unanswered != nil }
        chat.draft = "Also the tax"
        try await chat.enter()
        _ = await commandSoon { chat.queued.first?.given?.isEmpty == false }
        await fake.say(.ended(error: "It fell"))
        _ = await commandSoon { chat.way?.failed != nil }
        let stands = chat.said.flatMap(\.items).compactMap { if case .user(let message) = $0.content { message.text } else { nil } }
        check(stands == ["Go"] && chat.draft == "Also the tax" && chat.queued.count == 1 && !chat.queued.contains(where: \.doubted),
              "One that falls before a word of an answer: the first message stands there, what was written behind it is in the field, and the next conversation begins with both unread: \(stands), \(chat.draft)")
        await chat.end()
    }

    static func chatMidwayAgain() async throws {
        let agent = StepAgent("copilot", other: { program, method, said in
            guard method == "session/load" else { return false }
            func user(_ text: String) { program.update(#"{"sessionUpdate":"user_message_chunk","content":{"type":"text","text":\#(AcpJSON.string(text).text)}}"#) }
            user("Go"); program.words("One."); user(""); program.words(" Two."); user(""); user(ChatMidway.told("Also the tax")); program.words("Three."); user("Then the notes"); program.words("Four.")
            return false
        })
        let engine = AcpEngine(harness: "copilot", grace: .milliseconds(600)) { _, _ in agent.program.agent }, watch = AcpWatch(engine)
        try await engine.start(ChatStart(folder: "/p", model: "demo-model", permission: .ask, resume: "ses_1"))
        let chat = await watch.wait { users($0).last == "“Four.”" }
        check(chat.turns.count == 2 && !users(chat).contains("") && users(chat).filter { !$0.hasPrefix("“") } == ["Go", "Also the tax", "Then the notes"] && chat.turns[0].items.contains { if case .user(let message) = $0.content { ChatMidway.isOne(message.text) } else { false } },
              "Said again, it stands in the turn it was read in, and empty messages are none: \(chat.turns.count) \(users(chat))")
        await engine.stop()
        // Several read after one step: in one text, as Mistral Vibe says them, or each a piece of the same message.
        for whole in [true, false] {
            let agent = StepAgent("vibe", other: { program, method, _ in
                guard method == "session/load" else { return false }
                func user(_ id: String, _ text: String) { program.update(#"{"sessionUpdate":"user_message_chunk","messageId":"\#(id)","content":{"type":"text","text":\#(AcpJSON.string(text).text)}}"#) }
                user("1", "Go"); program.words("One.")
                if whole { user("2", ChatMidway.told("Also the tax") + "\n\n" + ChatMidway.told("And the notes")) } else { user("2", ChatMidway.told("Also the tax")); user("2", ChatMidway.told("And the notes")) }
                program.words("Two."); user("3", "Then "); user("3", "the sum"); program.words("Three.")
                return false
            })
            let engine = AcpEngine(harness: "vibe", grace: .milliseconds(600)) { _, _ in agent.program.agent }, watch = AcpWatch(engine)
            try await engine.start(ChatStart(folder: "/p", model: "demo-model", permission: .ask, resume: "ses_1"))
            let chat = await watch.wait { users($0).last == "“Three.”" }
            check(chat.turns.count == 2 && users(chat).filter { !$0.hasPrefix("“") } == ["Go", "Also the tax", "And the notes", "Then the sum"], "Said again, each stands in the turn by itself, \(whole ? "from one text" : "from two pieces"): \(chat.turns.count) \(users(chat))")
            await engine.stop()
        }
    }

    /// Pi's `steer`, and `clear_queue`, which gives back what waits.
    static func chatMidwayPi() async throws {
        let box = MidwayBox<[String]>([])
        let program = MadeProgram.pi { program, type, said in
            switch type {
            case "steer": box.set(box.value + [said["message"]?.string ?? ""]); program.done(said, #"{"disposition":"queued"}"#); return true
            case "clear_queue":
                let all = box.value
                box.set([])
                program.done(said, #"{"steering":[\#(all.map { PiJSON.string($0).text }.joined(separator: ","))],"followUp":[]}"#)
                return true
            default: return false
            }
        }
        let engine = PiRpcEngine(extensionFile: "/x/pi-chat.js", grace: .seconds(20)) { _, _ in program.program }, events = EventLog(engine.events)
        try await engine.start(ChatStart(folder: "/p", model: "demo-model", permission: .bypass))
        try await engine.send(ChatUserMessage(text: "Go"))
        program.say(#"{"type":"agent_start"}"#)
        program.say(#"{"type":"message_end","message":{"role":"user","content":[{"type":"text","text":"Go"}]}}"#)
        _ = await commandSoon { (try? await engine.add(message("First"), stopping: false)) != .refused }
        guard case .waits(let second, _) = try await engine.add(message("Second"), stopping: false), case .waits = try await engine.add(message("Third"), stopping: false) else { return check(false, "pi: it takes them") }
        let back = await engine.takeBack(second)
        check(back && box.value == ["First", "Third"].map { ChatMidway.told($0) }, "pi: one is taken back, and the others go in again in their order: \(box.value)")
        func shown() -> [String] { events.all.compactMap { if case .user(_, let message) = $0 { ChatUndo.parted(message.text).text } else { nil } } }
        let quiet = shown()
        program.say(#"{"type":"message_end","message":{"role":"user","content":[{"type":"text","text":\#(PiJSON.string(ChatMidway.told("First")).text)}]}}"#)
        let read = await commandSoon { shown() == ["Go", "First"] }
        program.say(#"{"type":"agent_settled"}"#)
        let over = await events.wait { $0.contains { if case .turnEnded(.endTurn, _) = $0 { true } else { false } } }, cleared = await commandSoon { box.value.isEmpty }
        check(quiet == ["Go"] && read && over && cleared && shown() == ["Go", "First"], "pi: a message shows as the model reads it, and one that it hasn't read by the run's end is Pi's no more: \(shown()) \(over) \(cleared)")
        await engine.stop()
    }
    /// Codex says the message back as the model reads it.
    static func chatMidwayCodex() async throws {
        let thread = "019b3c2e-8f41-7a52-9d0e-3c5a1f2b7e10"
        func turn(_ status: String) -> String { #"{"id":"t-1","items":[],"status":"\#(status)","error":null,"startedAt":1797300010,"completedAt":null,"durationMs":null,"rootTurnId":null,"clientTurnId":null}"# }
        func item(_ client: String, _ text: String) -> CodexScript.Step {
            .server(#"{"method":"item/completed","params":{"threadId":"\#(thread)","turnId":"t-1","item":{"type":"userMessage","id":"u-\#(client)","clientId":"\#(client)","content":[{"type":"text","text":"\#(text)","text_elements":[]}]}}}"#)
        }
        let script = CodexScript(try CodexScript.handshake() + [
            .app(#"{"id":3,"method":"turn/start","params":{}}"#), .server(#"{"id":3,"result":{"turn":\#(turn("inProgress"))}}"#),
            .server(#"{"method":"turn/started","params":{"threadId":"\#(thread)","turn":\#(turn("inProgress"))}}"#), item("message-1", "Go"),
            .app(#"{"id":4,"method":"turn/steer","params":{}}"#), .server(#"{"id":4,"result":{"turnId":"t-1"}}"#),
            .app(#"{"id":5,"method":"turn/steer","params":{}}"#), .server(#"{"id":5,"error":{"code":-32600,"message":"cannot steer a review turn"}}"#),
            .app(#"{"id":6,"method":"turn/steer","params":{}}"#), item("message-4", "And the total"), .server(#"{"id":6,"result":{"turnId":"t-1"}}"#), item("message-2", "Also the tax"),
        ])
        let engine = CodexAppServerEngine(messages: "message", patience: .seconds(2)) { _, _ in script.connection }, events = EventLog(engine.events)
        try await engine.start(ChatStart(folder: "/p", model: "m", permission: .auto))
        try await engine.send(ChatUserMessage(text: "Go"))
        _ = await events.wait { $0.contains { if case .turnStarted = $0 { true } else { false } } }
        func shown() -> [String] { events.all.compactMap { if case .user(let id, let message) = $0 { id + " " + message.text } else { nil } } }
        let first = try await engine.add(ChatUserMessage(text: "Also the tax"), stopping: false), quiet = shown()
        let refused = try await engine.add(ChatUserMessage(text: "Not in a review"), stopping: false), taken = await engine.takeBack("message-2")
        let third = try await engine.add(ChatUserMessage(text: "And the total"), stopping: false)
        _ = await commandSoon { shown().count == 3 }
        check(first == .waits(id: "message-2") && quiet == ["message-1 Go"] && refused == .refused && !taken && third == .waits(id: "message-4") && shown() == ["message-1 Go", "message-4 And the total", "message-2 Also the tax"],
              "codex: a message shows once Codex says it back, and one it refuses is left to the chat: \(first) \(quiet) \(refused) \(third) \(shown())")
        await engine.stop()
    }

    /// Claude Code echoes the message as the model reads it, gives it back when asked in time, and begins the next turn with one that the
    /// turn left.
    static func chatMidwayClaude() async throws {
        let link = CommandLink(), engine = ClaudeStreamEngine(patience: .seconds(2)) { _, _ in link.claude }, watch = EventLog(engine.events)
        try await engine.start(ChatStart(folder: "/p", model: "m", permission: .ask))
        if let id = await link.request("initialize") { link.play(#"{"type":"control_response","response":{"subtype":"success","request_id":"\#(id)","response":{"commands":[]}}}"#) }
        link.play(#"{"type":"system","subtype":"init","session_id":"7d1c2b3a-4f5e-4a6b-8c7d-9e0f1a2b3c4d","model":"m","permissionMode":"default","tools":[],"capabilities":["interrupt_cancel_queued_v1"]}"#)
        _ = await watch.wait { $0.contains { if case .session(_, "m", _) = $0 { true } else { false } } }
        try await engine.send(ChatUserMessage(text: "Go"))
        func shown() -> [String] { watch.all.compactMap { if case .user(_, let message) = $0 { message.text } else { nil } } }
        func echo(_ id: String, _ text: String) { link.play(#"{"type":"user","message":{"role":"user","content":[{"type":"text","text":"\#(text)"}]},"parent_tool_use_id":null,"uuid":"\#(id)","isReplay":true}"#) }
        guard case .waits(let first, true) = try await engine.add(ChatUserMessage(text: "Also the tax"), stopping: false), case .waits(let second, _) = try await engine.add(ChatUserMessage(text: "And the total"), stopping: false) else { return check(false, "claude: it takes them, and keeps them past the turn") }
        async let back = engine.takeBack(second)
        if let id = await link.request("cancel_async_message") { link.play(#"{"type":"control_response","response":{"subtype":"success","request_id":"\#(id)","response":{"cancelled":true}}}"#) }
        let given = await back, quiet = shown(), named = link.written.last { $0["request"]?["subtype"]?.string == "cancel_async_message" }?["request"]?["message_uuid"]?.string
        echo(first, "Also the tax")
        let read = await commandSoon { shown() == ["Go", "Also the tax"] }
        check(given && named == second && quiet == ["Go"] && read, "claude: a message shows as Claude Code echoes it, and one is taken back by its id: \(given) \(named == second) \(quiet) \(shown())")
        guard case .waits(let third, _) = try await engine.add(ChatUserMessage(text: "Then deploy"), stopping: false) else { return check(false, "claude: it takes another") }
        link.play(#"{"type":"result","subtype":"success","is_error":false,"stop_reason":"end_turn","num_turns":2}"#)
        _ = await watch.wait { $0.contains { if case .turnEnded = $0 { true } else { false } } }
        echo(third, "Then deploy")
        _ = await commandSoon { shown().last == "Then deploy" }
        let starts = watch.all.compactMap { if case .turnStarted(let id) = $0 { id } else { nil } }
        check(starts.count == 2 && starts.last == third && shown().last == "Then deploy", "claude: one the turn left begins the next: \(starts.count) \(shown())")
        await engine.stop()
    }

    /// Behind a Stop Claude Code takes nothing more: it would be the next turn, which begins as this one stops. One that it gives back as
    /// the turn ended by itself waits for the person.
    static func chatMidwayClaudeStopped() async throws {
        let link = CommandLink(), engine = ClaudeStreamEngine(patience: .seconds(2)) { _, _ in link.claude }, watch = EventLog(engine.events)
        try await engine.start(ChatStart(folder: "/p", model: "m", permission: .ask))
        if let id = await link.request("initialize") { link.play(#"{"type":"control_response","response":{"subtype":"success","request_id":"\#(id)","response":{"commands":[]}}}"#) }
        link.play(#"{"type":"system","subtype":"init","session_id":"7d1c2b3a-4f5e-4a6b-8c7d-9e0f1a2b3c4d","model":"m","permissionMode":"default","tools":[],"capabilities":["interrupt_cancel_queued_v1"]}"#)
        _ = await watch.wait { $0.contains { if case .session(_, "m", _) = $0 { true } else { false } } }
        func given() -> Int { link.written.count { $0["type"]?.string == "user" } }
        func ends() -> Int { watch.all.count { if case .turnEnded = $0 { true } else { false } } }
        func back() -> [String] { watch.all.compactMap { if case .unsaid(let id, true, nil) = $0 { id } else { nil } } }
        for late in [false, true] {
            let before = given(), over = ends()
            try await engine.send(ChatUserMessage(text: "Go"))
            guard case .waits(let one, true) = try await engine.add(ChatUserMessage(text: "Also the tax"), stopping: false) else { return check(false, "claude: it takes one") }
            await engine.interrupt()
            let refused = try await engine.add(ChatUserMessage(text: "No, the other one"), stopping: false)
            check(refused == .refused && given() == before + 2, "claude: after Stop nothing more goes into the turn: \(refused) \(given() - before)")
            guard let id = link.written.last(where: { $0["request"]?["subtype"]?.string == "interrupt" })?["request_id"]?.string else { return check(false, "claude: it hears the Stop") }
            let answer = #"{"type":"control_response","response":{"subtype":"success","request_id":"\#(id)","response":{"cancelled":["\#(one)"]}}}"#
            if !late { link.play(answer) }
            link.play(#"{"type":"result","subtype":"success","is_error":false,"stop_reason":"end_turn","num_turns":2}"#)
            _ = await commandSoon { ends() == over + 1 }
            if late { link.play(answer) }
            let said = await commandSoon { back().last == one }
            check(said, "claude: one that it gives back as the turn ended by itself is said to wait (\(late ? "after" : "before") the end): \(back()) \(one)")
        }
        await engine.stop()
    }

    // MARK: The queue

    /// One that the model may have goes again only by a Send of its own: not with another message, not at a turn's end, and a Stop leaves it.
    static func chatMidwayUnsure() async throws {
        func chat(_ fake: FakeChatEngine) -> ChatSessionController { ChatSessionController(harness: "vibe", folder: "/Users/person/midway", model: "m") { _ in fake } }
        func sent(_ fake: FakeChatEngine) async -> [String] { await fake.asked.filter { $0.hasPrefix("send") } }
        func rows(_ chat: ChatSessionController) -> [String] { chat.queued.map { $0.text + ($0.kept ? " kept" : "") + ($0.doubted ? "?" : "") } }
        // After a start: one that may have been read, one that wasn't, and a new one.
        var fake = FakeChatEngine(harness: "vibe", adding: .kept), one = chat(fake)
        let left = KeptComposer.Message.Left(written: Date(), step: true, given: true)
        one.queued = [ChatQueuedMessage(text: "Also the tax", kept: true, left: left, doubted: true), ChatQueuedMessage(text: "And the notes", kept: true)]
        one.draft = "Now the export"
        try await one.enter()
        _ = await commandSoon { one.status == .working && one.queued.count == 1 }
        var went = await sent(fake)
        check(went == ["send And the notes\n\nNow the export"] && rows(one) == ["Also the tax kept?"], "Return on a new message sends what surely waits, and not what may have been read: \(went) \(rows(one))")
        await fake.say(.turnEnded(.endTurn, usage: nil))
        _ = await commandSoon { one.status == .idle }
        try await one.sendNow(one.queued[0].id)
        _ = await commandSoon { one.status == .working }
        went = await sent(fake)
        check(went.last == "send Also the tax" && one.queued.isEmpty, "Its own Send gives it: \(went)")
        await one.end()
        // In a turn: the harness can't say whether it has the first, and the second waits for the turn's end.
        for stops in [false, true] {
            fake = FakeChatEngine(harness: "vibe", adding: .kept)
            one = chat(fake)
            try await one.send("Go")
            _ = await commandSoon { one.status == .working }
            one.draft = "Also the tax"
            try await one.enter()
            _ = await commandSoon { one.queued.first?.given?.isEmpty == false }
            await fake.say(.unsaid(id: "added-1", kept: true, why: "It answered with an error"))
            one.draft = "Then the notes"
            one.queue()
            _ = await commandSoon { one.queued.contains(where: \.unsure) }
            if stops { await one.stop() } else { await fake.say(.turnEnded(.endTurn, usage: nil)) }
            _ = await commandSoon { one.queued.count == 1 }
            try await Task.sleep(for: .milliseconds(80))
            went = await sent(fake)
            check(went == ["send Go"] + (stops ? [] : ["send Then the notes"]) && rows(one) == ["Also the tax kept"] && one.draft == (stops ? "Then the notes" : ""),
                  "At the turn's end \(stops ? "by Stop the other comes back into the field" : "the other goes alone"), and that one waits on: \(went) \(rows(one)) \(one.draft)")
            await one.end()
            check(rows(one) == ["Also the tax kept"], "also as the program ends: \(rows(one))")
        }
    }

    /// One that the harness had as the turn ended, and of which it says nothing for long: given back it goes, and else it waits for the person,
    /// until the harness says it after all.
    static func chatMidwayLate() async throws {
        let was = ChatSessionController.patient
        defer { ChatSessionController.patient = was }
        ChatSessionController.patient = .milliseconds(150)
        // The turn came to its end by itself as the person pressed Stop: given back, it waits for them.
        let late = FakeChatEngine(harness: "claude", adding: .kept, stays: true), stopped = ChatSessionController(harness: "claude", folder: "/Users/person/midway", model: "m") { _ in late }
        await late.stopsLate()
        try await stopped.send("Go")
        _ = await commandSoon { stopped.status == .working }
        stopped.draft = "Also the tax"
        try await stopped.enter()
        _ = await commandSoon { stopped.queued.first?.given?.isEmpty == false }
        await stopped.stop()
        await late.say(.turnEnded(.endTurn, usage: nil))
        _ = await commandSoon { stopped.queued.first?.given == nil }
        try await Task.sleep(for: .milliseconds(80))
        let gone = await late.asked.filter { $0.hasPrefix("send") }
        check(gone == ["send Go"] && stopped.queued.map(\.kept) == [true] && stopped.resting, "After Stop one that the harness gives back late isn't sent by itself: \(gone) \(stopped.queued.map(\.text))")
        await stopped.end()
        for clings in [false, true] {
            let fake = FakeChatEngine(harness: "claude", adding: .kept, stays: true), chat = ChatSessionController(harness: "claude", folder: "/Users/person/midway", model: "m") { _ in fake }
            try await chat.send("Go")
            _ = await commandSoon { chat.status == .working }
            chat.draft = "Also the tax"
            try await chat.enter()
            _ = await commandSoon { chat.queued.first?.given?.isEmpty == false }
            if clings { await fake.cling() }
            await fake.say(.turnEnded(.endTurn, usage: nil))
            _ = await commandSoon { clings ? chat.queued.first?.kept == true : chat.queued.isEmpty }
            try await Task.sleep(for: .milliseconds(80))
            let sent = await fake.asked.filter { $0.hasPrefix("send") }, waits = chat.queued.map(\.doubted)
            check(sent == ["send Go"] + (clings ? [] : ["send Also the tax"]) && waits == (clings ? [true] : []), "One the harness \(clings ? "doesn't give back isn't sent twice, and waits" : "gives back goes as the next"): \(sent) \(waits)")
            if clings {
                await fake.read()
                let read = await commandSoon { chat.queued.isEmpty && users(chat.transcript).last == "Also the tax" }
                check(read, "Said after all, it waits no more: \(chat.queued.map(\.text)) \(users(chat.transcript))")
            }
            await chat.end()
        }
    }

    /// A quit while a message has left its place and isn't at the harness yet keeps it: one written again, while the conversation goes back,
    /// and one sent with Send Now, while the harness takes it.
    static func chatMidwayBetweenPlaces() async throws {
        let fake = FakeChatEngine(harness: "claude", steers: true), chat = ChatSessionController(harness: "claude", folder: "/Users/person/midway", model: "m") { _ in fake }
        try await chat.send("Go")
        // The model is at work: a message that it hasn't said a word to yet is kept with the others.
        await fake.say(.textDelta(id: "a", "On it"))
        _ = await commandSoon { chat.status == .working && chat.turns.last?.items.count == 2 }
        chat.queued = [ChatQueuedMessage(text: "Also the tax", kept: true)]
        await fake.dawdles()
        let sends = Task { try await chat.sendNow(chat.queued[0].id) }
        _ = await commandSoon { chat.queued.isEmpty }
        let now = KeptComposer(chat)?.queued.map(\.text)
        await fake.dawdles(false)
        try await sends.value
        _ = await commandSoon { users(chat.transcript).last == "Also the tax" }
        check(now == ["Also the tax"] && KeptComposer(chat)?.queued.isEmpty != false, "A quit while Send Now is under way keeps the message, and after it there is nothing to keep: \(now ?? [])")
        await fake.say(.turnEnded(.endTurn, usage: nil))
        _ = await commandSoon { chat.status == .idle }
        guard let first = chat.messages.first?.item.id else { return check(false, "The first message is there") }
        chat.edit(first)
        chat.draft = "Go slower"
        await fake.dawdles()
        let goes = Task { try await chat.submit() }
        _ = await commandSoon { chat.draft.isEmpty }
        let then = KeptComposer(chat)?.queued.map(\.text)
        await fake.dawdles(false)
        try await goes.value
        _ = await commandSoon { users(chat.transcript).contains("Go slower") }
        await fake.say(.textDelta(id: "b", "Slower"))
        _ = await commandSoon { chat.underway == nil && chat.wordless == nil && chat.turns.last?.items.count == 2 }
        check(then == ["Go slower"] && KeptComposer(chat)?.queued.isEmpty != false, "The same for a message that is written again, while the conversation goes back: \(then ?? [])")
        await chat.end()
    }

    /// After the person's Stop nothing goes by itself, also what is written while the harness still stops, and however the turn ends then.
    static func chatMidwayAfterStop() async throws {
        for (harness, stays, end) in [("claude", true, ChatTurn.Stop.cancelled), ("claude", true, .endTurn), ("claude", true, .error("Interrupted")), ("vibe", false, .cancelled), ("vibe", false, .endTurn), ("vibe", false, .error(nil))] {
            let fake = FakeChatEngine(harness: harness, adding: .kept, stays: stays), chat = ChatSessionController(harness: harness, folder: "/Users/person/midway", model: "m") { _ in fake }
            await fake.stopsLate()
            try await chat.send("Go")
            _ = await commandSoon { chat.status == .working }
            chat.draft = "Also the tax"
            try await chat.enter()
            _ = await commandSoon { chat.queued.first?.given?.isEmpty == false }
            await chat.stop()
            let sending = { chat.draft = "No, the other one"; return chat.sending }()
            try await chat.enter()
            try await Task.sleep(for: .milliseconds(60))
            let asked = await fake.asked.filter { $0.hasPrefix("add") }.count, rows = chat.queued.map { chat.time(of: $0)?.words }
            check(asked == 1 && sending == .queue && rows == ["Not sent after Stop", "Not sent after Stop"], "\(harness), \(end): what is written after Stop isn't given to the turn, and says so: \(asked) \(String(describing: sending)) \(rows)")
            await fake.say(.turnEnded(end, usage: nil))
            _ = await commandSoon { chat.status == .idle }
            // Claude Code may begin the next turn with one it had, unless it says that it gave it back.
            if stays, end != .cancelled {
                check(chat.queued.map(\.text) == ["Also the tax"] && chat.draft == "No, the other one", "\(harness), \(end): one that the harness may go on with stays in sight: \(chat.queued.map(\.text)) \(chat.draft)")
                await fake.say(.unsaid(id: "added-1", kept: true, why: nil))
                _ = await commandSoon { chat.queued.first?.kept == true }
            }
            try await Task.sleep(for: .milliseconds(80))
            let sent = await fake.asked.filter { $0.hasPrefix("send") }, whole = chat.queued.map(\.text) + [chat.draft]
            check(sent == ["send Go"] && whole == (stays && end != .cancelled ? ["Also the tax", "No, the other one"] : ["Also the tax\n\nNo, the other one"]) && (chat.queued.isEmpty || chat.resting),
                  "\(harness), \(end): nothing goes by itself after Stop, and every message is in one place: \(sent) \(whole)")
            await chat.end()
        }
        // Stop This Step and Send, and another written while the step still stops: that one goes once, after the first.
        let fake = FakeChatEngine(harness: "claude", adding: .kept, stays: true), chat = ChatSessionController(harness: "claude", folder: "/Users/person/midway", model: "m") { _ in fake }
        await fake.stopsLate()
        try await chat.send("Go")
        _ = await commandSoon { chat.status == .working }
        chat.draft = "Not that one"
        try await chat.enter()
        _ = await commandSoon { chat.queued.first?.given?.isEmpty == false }
        try await chat.stopStep(chat.queued[0].id)
        chat.draft = "And the total"
        try await chat.enter()
        try await Task.sleep(for: .milliseconds(60))
        let rows = chat.queued.map { chat.time(of: $0)?.words }
        await fake.say(.turnEnded(.cancelled, usage: nil))
        _ = await commandSoon { await fake.asked.last?.hasPrefix("send Not that one") == true }
        try await Task.sleep(for: .milliseconds(60))
        let next = await fake.asked.filter { $0.hasPrefix("send") || $0.hasPrefix("add") }
        await fake.say(.turnEnded(.endTurn, usage: nil))
        _ = await commandSoon { chat.queued.isEmpty && chat.status == .working }
        let all = await fake.asked.filter { $0.hasPrefix("send") || $0.hasPrefix("add") }
        check(rows == ["Sent when Claude Code finishes"] && next == ["send Go", "add Not that one", "send " + ChatMidway.told("Not that one", stopping: true)] && all == next + ["send And the total"] && chat.queued.isEmpty && chat.draft.isEmpty,
              "One written while a step is stopped for another goes once, after it: \(rows) \(all)")
        await chat.end()
    }

    /// Return while a turn runs, and what the person does with the message until it is read.
    static func chatMidwayQueue() async throws {
        let was = ChatSessionController.graceful
        defer { ChatSessionController.graceful = was }
        ChatSessionController.graceful = .milliseconds(150)
        for takes in [ChatTakes.kept, .given] {
            let fake = FakeChatEngine(harness: "vibe", adding: takes), chat = ChatSessionController(harness: "vibe", folder: "/Users/person/midway", model: "m") { _ in fake }
            try await chat.send("Go")
            _ = await commandSoon { chat.status == .working }
            check(chat.adds && chat.hint("Mistral Vibe") == "Add a message for Mistral Vibe…", "While a turn runs the field says that a message is added to it")
            chat.draft = "Also the tax"
            check(chat.sending == .add && ChatComposerSend.add.word == "Add", "and the button that it adds: \(String(describing: chat.sending))")
            try await chat.enter()
            let at = await fake.asked
            check(chat.queued.map(\.when) == [.step] && chat.draft.isEmpty && (takes == .kept || at.last == "send Go"), "Return leaves it over the composer until it is read, and a harness that keeps it has it a moment later: \(at)")
            _ = await commandSoon { chat.queued.first?.given?.isEmpty == false }
            let asked = await fake.asked, time = chat.time(of: chat.queued[0])
            check(asked.last == "add " + ChatMidway.told("Also the tax") && chat.status == .working && time?.words == "Read after this step" && time?.fixed == (takes == .given), "The engine has it for the end of the step: \(asked) \(String(describing: time))")
            if takes == .kept {
                await chat.setWhen(chat.queued[0].id, .end)
                check(chat.queued.map(\.when) == [.end] && chat.queued[0].given == nil && chat.time(of: chat.queued[0])?.words == "Sent when Mistral Vibe finishes", "The other time takes it back from the engine")
                await chat.setWhen(chat.queued[0].id, .step)
                _ = await commandSoon { chat.queued.first?.given?.isEmpty == false }
                await chat.takeToField(chat.queued[0].id)
                check(chat.queued.isEmpty && chat.draft == "Also the tax", "Edit takes it back into the field")
                try await chat.enter()
                chat.draft = "And the total"
                try await chat.enter()
                _ = await commandSoon { chat.queued.allSatisfy { $0.given?.isEmpty == false } }
                await chat.takeOut(chat.queued[1].id)
                let left = await fake.toBeRead
                check(chat.queued.map(\.text) == ["Also the tax"] && left == [ChatMidway.told("Also the tax")], "Remove takes one out, of the engine too: \(left)")
            } else {
                await chat.takeToField(chat.queued[0].id)
                await chat.setWhen(chat.queued[0].id, .end)
                check(chat.queued.map(\.when) == [.step] && chat.draft.isEmpty, "One the harness keeps can't be changed once it has it")
            }
            await fake.read()
            let read = await commandSoon { chat.queued.isEmpty }
            check(read && chat.turns.count == 1 && users(chat.transcript).last == "Also the tax" && chat.status == .working, "Read, it stands in the turn and waits no more: \(users(chat.transcript))")
            await fake.say(.turnEnded(.endTurn, usage: nil))
            _ = await commandSoon { chat.status == .idle }
            let went = await fake.asked.filter { $0.hasPrefix("send") }
            check(went == ["send Go"], "and it isn't sent again as the turn ends")
            await chat.end()
        }
    }

    /// The turn's end, for what it left: messages for its step, ones for its end, commands, and one the harness goes on with itself.
    static func chatMidwayQueueEnds() async throws {
        func begun(_ takes: ChatTakes, stays: Bool = false, harness: String = "vibe", stopsStep: Bool = false) async throws -> (FakeChatEngine, ChatSessionController) {
            let fake = FakeChatEngine(harness: harness, adding: takes, stays: stays, stopsStep: stopsStep), chat = ChatSessionController(harness: harness, folder: "/Users/person/midway", model: "m") { _ in fake }
            try await chat.send("Go")
            _ = await commandSoon { chat.status == .working }
            return (fake, chat)
        }
        func write(_ chat: ChatSessionController, _ text: String, _ when: ChatWhen = .step) async throws {
            chat.draft = text
            if when == .step { try await chat.enter() } else { chat.queue() }
            if when == .step, chat.command(in: ChatQueuedMessage(text: text)) == nil { _ = await commandSoon { chat.queued.last?.given?.isEmpty == false || chat.queued.last?.when == .end } }
        }
        func sent(_ fake: FakeChatEngine) async -> [String] { await fake.asked.filter { $0.hasPrefix("send ") || $0.hasPrefix("run ") || $0 == "interrupt" } }

        // Not read by the turn's end: it goes as the next message, with what waited for that.
        var (fake, chat) = try await begun(.kept)
        try await write(chat, "Also the tax")
        try await write(chat, "Then the notes", .end)
        await fake.say(.turnEnded(.endTurn, usage: nil))
        _ = await commandSoon { chat.queued.isEmpty }
        var went = await sent(fake)
        check(went == ["send Go", "send Also the tax\n\nThen the notes"], "What the model hasn't read goes as the turn ends, as the person wrote it: \(went)")
        await chat.end()

        // Stopped: both are in the composer again.
        (fake, chat) = try await begun(.kept)
        try await write(chat, "Also the tax")
        try await write(chat, "Then the notes", .end)
        await chat.stop()
        _ = await commandSoon { chat.queued.isEmpty }
        went = await sent(fake)
        check(chat.draft == "Also the tax\n\nThen the notes" && went == ["send Go", "interrupt"], "Stop gives them back to the composer: \(chat.draft.debugDescription)")
        await chat.end()

        // The harness begins the next turn with it: it isn't sent twice, and what waits goes after that turn.
        (fake, chat) = try await begun(.kept, stays: true, harness: "claude")
        try await write(chat, "Also the tax")
        try await write(chat, "Then the notes", .end)
        await fake.say(.turnEnded(.endTurn, usage: nil))
        try await Task.sleep(for: .milliseconds(80))
        let still = chat.queued.map(\.text), quiet = await sent(fake)
        await fake.say(.turnStarted(id: "next"))
        await fake.read()
        _ = await commandSoon { chat.queued.count == 1 }
        await fake.say(.turnEnded(.endTurn, usage: nil))
        _ = await commandSoon { chat.queued.isEmpty }
        went = await sent(fake)
        check(still == ["Also the tax", "Then the notes"] && quiet == ["send Go"] && went == ["send Go", "send Then the notes"], "One the harness goes on with isn't sent twice: \(still) \(quiet) \(went)")
        await chat.end()

        // A harness that takes none now, as Codex in a review: it waits for the end, and says so.
        (fake, chat) = try await begun(.kept)
        await fake.refuse()
        try await write(chat, "Also the tax")
        check(chat.queued.map(\.when) == [.end] && chat.time(of: chat.queued[0])?.words == "Sent when Mistral Vibe finishes" && chat.status == .working, "One the harness doesn't take now is sent when it finishes, and says so")
        await fake.refuse(false)
        // A command of the harness's own waits for the end, with no choice.
        await fake.say(.commands([ChatCommand(name: "compact", description: "", kind: .engine)]))
        _ = await commandSoon { chat.command(in: ChatQueuedMessage(text: "/compact")) != nil }
        chat.draft = "/compact"
        chat.queue(.step)
        let command = chat.time(of: chat.queued[1])
        check(chat.queued[1].when == .end && command?.words == "Runs when Mistral Vibe finishes" && command?.steps == false, "A command waits for the turn's end, and has no other time: \(String(describing: command))")
        await chat.end()

        // Not at all while the harness has no way that was tried.
        (fake, chat) = try await begun(.none)
        chat.draft = "Also the tax"
        check(chat.sending == .queue && chat.hint("X") == "Queue a message for X…", "A harness that was tried and has no way queues, as before")
        try await chat.enter()
        check(chat.queued.map(\.when) == [.end] && chat.time(of: chat.queued[0])?.steps == false, "and offers no other time")
        await chat.end()

        // Stop This Step and Send: by the engine where it can, else the turn stops and the message begins the next.
        (fake, chat) = try await begun(.kept, stopsStep: true)
        try await write(chat, "Not that one")
        try await chat.stopStep(chat.queued[0].id)
        let all = await fake.asked
        check(all.suffix(2) == ["back " + ChatMidway.told("Not that one"), "add! " + ChatMidway.told("Not that one", stopping: true)] && chat.queued.count == 1, "The engine stops the step alone: \(all)")
        await chat.end()
        (fake, chat) = try await begun(.kept)
        try await write(chat, "Not that one")
        try await chat.stopStep(chat.queued[0].id)
        _ = await commandSoon { await sent(fake).count == 3 }
        went = await sent(fake)
        check(went == ["send Go", "interrupt", "send " + ChatMidway.told("Not that one", stopping: true)], "Elsewhere the turn stops for it: \(went)")
        check(chat.stopsStep, "Without agents at work it can be chosen")
        await fake.say(.agent(ChatAgent(id: "one", call: "one", task: "Check the shop", state: .working, began: Date())))
        _ = await commandSoon { !chat.agents.all.isEmpty }
        check(!chat.stopsStep && chat.time(of: ChatQueuedMessage(text: "x"))?.stop == nil, "and with agents that would stop too it can't")
        await chat.end()
    }

    /// What waits stands in the order in which it is read, whoever wrote it and whatever was changed.
    static func chatMidwayOrder() async throws {
        let was = ChatSessionController.graceful
        defer { ChatSessionController.graceful = was }
        ChatSessionController.graceful = .milliseconds(30)
        let question = "You ran “npm test” 5 times. What blocks you?"
        for takes in [ChatTakes.kept, .given] {
            let fake = FakeChatEngine(harness: takes == .kept ? "pi" : "codex", adding: takes), chat = ChatSessionController(harness: takes == .kept ? "pi" : "codex", folder: "/Users/person/midway", model: "m") { _ in fake }
            func shown() -> [String] { chat.queued.map(\.text) }
            /// What the engine has, and what is shown of the turn's, once all of it was given.
            func same() async -> Bool {
                _ = await commandSoon { chat.queued.allSatisfy { $0.when == .end || $0.given?.isEmpty == false } }
                let has = await fake.toBeRead.map(ChatMidway.plain)
                return has == chat.queued.filter { $0.when == .step }.map(\.text)
            }
            func write(_ text: String, _ when: ChatWhen = .step) async throws {
                chat.draft = text
                if when == .step { try await chat.enter() } else { chat.queue() }
                _ = await commandSoon { chat.queued.allSatisfy { $0.when == .end || $0.given?.isEmpty == false } }
            }
            try await chat.send("Go")
            _ = await commandSoon { chat.status == .working }
            try await write("Also the tax")
            await chat.sendAtOnce(question)
            var fits = await same()
            check(fits && shown() == (takes == .kept ? [question, "Also the tax"] : ["Also the tax", question]), "\(takes): Ask Why goes before what waits, and behind what the harness keeps: \(shown())")
            try await write("Then the notes", .end)
            try await write("And the total")
            fits = await same()
            check(fits && shown().suffix(2) == ["And the total", "Then the notes"], "\(takes): what is for the turn stands before what waits for its end: \(shown())")
            await chat.setWhen(chat.queued[3].id, .step)
            fits = await same()
            check(fits && shown().last == "Then the notes" && chat.queued[3].when == .step, "\(takes): one that is to be read in it after all stands where it is read: \(shown())")
            await chat.setWhen(chat.queued[0].id, .end)
            fits = await same()
            check(fits && (takes == .kept ? shown().last == question && chat.queued[3].when == .end : shown().first == "Also the tax"), "\(takes): and one that is to wait goes behind the others, where the harness gives it back: \(shown())")
            await chat.place(chat.queued[2].id, at: 0)
            fits = await same()
            check(fits, "\(takes): dragged, too: \(shown())")
            await chat.end()
        }
    }

    /// Edit on a message that waits puts it into the field at once, also where others wait on, and what is typed next goes on after it.
    static func chatMidwayField() async throws {
        let root = fm.temporaryDirectory.appendingPathComponent("midway-field-" + UUID().uuidString)
        defer { try? fm.removeItem(at: root) }
        let state = PickerState(store: Store(root), handoff: { _ in }, chats: { _ in [] }, fetch: { _, _ in Catalog(state: .timeout) }, services: inert,
                                engines: { _, _ in FakeEngine(kind: .omlx, answer: { _ in Catalog(state: .timeout) }) })
        let folder = root.appendingPathComponent("project").path, fake = FakeChatEngine(harness: "vibe", adding: .kept)
        let conversation = ChatSessionController(harness: "vibe", folder: folder, model: "m") { _ in fake }
        let chat = OpenChat.still(folder: folder, model: "m", tool: "vibe", mode: .new, phase: .running, activity: .idle)
        chat.enterChat(conversation, resting: true)
        state.terminals.add(chat)
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 720, height: 400), styleMask: [.titled], backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        let composer = NSHostingView(rootView: ChatComposer(state: state, chat: chat, conversation: conversation)), writing = ChatComposerKeys.writing
        window.contentView = composer
        ChatComposerKeys.writing = { window.firstResponder as? NSTextView }
        defer { ChatComposerKeys.writing = writing; window.contentView = nil; window.close(); state.terminals.close(chat) }
        func find(_ view: NSView) -> NSView? {
            if (view as? NSTextField)?.isEditable == true || (view as? NSTextView)?.isEditable == true { return view }
            return view.subviews.lazy.compactMap(find).first
        }
        try await conversation.send("Go")
        _ = await commandSoon { composer.layoutSubtreeIfNeeded(); return conversation.status == .working && find(composer) != nil }
        window.makeFirstResponder(find(composer))
        try await Task.sleep(for: .milliseconds(200))
        func shown() -> String { (window.firstResponder as? NSTextView)?.string ?? "no text has the keys" }
        func type(_ words: String) {
            for letter in words {
                window.sendEvent(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil,
                                                  characters: String(letter), charactersIgnoringModifiers: String(letter), isARepeat: false, keyCode: letter == "\r" ? 36 : 0)!)
            }
        }
        for words in ["The first waits", "The second waits too", "And a third"] {
            type(words + "\r")
            _ = await commandSoon { conversation.queued.last?.text == words && conversation.queued.last?.given?.isEmpty == false && shown().isEmpty }
            try await Task.sleep(for: .milliseconds(120))
        }
        let waits = conversation.queued.map(\.text)
        await conversation.takeToField(conversation.queued[0].id)
        let at = shown()
        type("!")
        let typed = (shown(), conversation.draft)
        try await Task.sleep(for: .milliseconds(250))
        check(waits.count == 3 && at == "The first waits" && typed == ("The first waits!", "The first waits!") && shown() == conversation.draft && conversation.queued.map(\.text) == ["The second waits too", "And a third"],
              "Edit on the first of several puts it into the field at once, and a letter typed then goes behind it: \(waits) \(at.debugDescription) \(typed)")
        await conversation.takeToField(conversation.queued[0].id)
        let both = shown()
        type("?")
        check(both == "The second waits too\n\nThe first waits!" && conversation.draft == both + "?", "The next goes before what is written there: \(both.debugDescription) \(conversation.draft.debugDescription)")
        // Without the keyboard, as after a click in the sidebar's list, SwiftUI writes them there, and once.
        window.makeFirstResponder(nil)
        await conversation.takeToField(conversation.queued[0].id)
        _ = await commandSoon { composer.layoutSubtreeIfNeeded(); return (find(composer) as? NSTextField)?.stringValue == conversation.draft }
        window.makeFirstResponder(find(composer))
        try await Task.sleep(for: .milliseconds(100))
        let after = shown()
        ChatComposerKeys.toEnd()
        type(".")
        check(after == "And a third\n\n" + both + "?" && conversation.draft == after + "." && conversation.queued.isEmpty, "Also where the field gets the keyboard only then: \(after.debugDescription) \(conversation.draft.debugDescription)")
        await conversation.end()
    }

    /// What waits as the app goes, and may have reached the model by then.
    static func chatMidwayQuit() async throws {
        let written = Date(), folder = "/Users/person/midway"
        func turn(_ id: String, _ began: Date?, _ said: [String]) -> ChatTurn {
            ChatTurn(id: id, items: said.enumerated().map { ChatItem(id: "\(id)-\($0)", content: .user(ChatUserMessage(text: $1))) } + [ChatItem(id: id + "-a", content: .assistant(ChatText(text: "Fine", streaming: false)))], stop: .cancelled, began: began)
        }
        /// A chat with those words waiting that goes, and what its next start makes of them with those records. Nil: it has none that are read.
        func back(_ waiting: [(String, ChatWhen)], _ records: [ChatTurn]?, taken: Bool = true, before: [String] = [], late: Bool = false) async throws -> (ChatSessionController, KeptComposer?) {
            let fake = FakeChatEngine(harness: "vibe", adding: .kept), chat = ChatSessionController(harness: "vibe", folder: folder, model: "m") { _ in fake }
            try await chat.send("Go")
            _ = await commandSoon { chat.status == .working }
            for (at, words) in before.enumerated() { await fake.say(.user(id: "before-\(at)", message(words))) }
            _ = await commandSoon { chat.turns.last?.items.count == before.count + 1 }
            // The model is at work on them.
            await fake.say(.textDelta(id: "a", "On it"))
            _ = await commandSoon { chat.wordless == nil }
            if !taken { chat.leaving = true }
            for (words, when) in waiting {
                chat.draft = words
                if when == .step { try await chat.enter() } else { chat.queue() }
            }
            if taken { _ = await commandSoon { chat.queued.allSatisfy { $0.when == .end || $0.given?.isEmpty == false } } }
            chat.leaving = true
            let kept = KeptComposer(chat).flatMap { try? JSONDecoder().decode(KeptComposer.self, from: JSONEncoder().encode($0)) }
            await chat.end()
            let next = ChatSessionController(harness: "vibe", folder: folder, model: "m", session: "s") { _ in FakeChatEngine(harness: "vibe") }
            if late { next.load(records.map { ChatHistory(turns: $0) }) }
            kept?.restore(into: next)
            if !late { next.load(records.map { ChatHistory(turns: $0) }) }
            return (next, kept)
        }
        func waits(_ chat: ChatSessionController) -> [String] { chat.queued.map { $0.text + ($0.doubted ? "?" : "") } }
        let began = written.addingTimeInterval(-60), told = ChatMidway.told("Also the tax")
        for late in [false, true] {
            var (chat, kept) = try await back([("Also the tax", .step), ("And the total", .step)], [turn("1", began, ["Go", told])], late: late)
            check(kept?.queued.map { $0.left?.given } == [true, true] && waits(chat) == ["And the total"] && chat.resting && ChatQueuedRow.resting(1, doubted: 0) == "Not sent yet",
                  "One the model had read as the app went is in the records and isn't offered again, and one that it hadn't is: \(waits(chat)) \(late)")
            (chat, _) = try await back([("Also the tax", .step), ("And the total", .end)], nil, late: late)
            check(waits(chat) == ["Also the tax?", "And the total"], "With no records to look in, one that the harness had says that it may have been read: \(waits(chat)) \(late)")
        }
        check(ChatQueuedRow.resting(1, doubted: 1) == "May have been read already" && ChatQueuedRow.resting(2, doubted: 2) == "May have been read already" && ChatQueuedRow.resting(3, doubted: 1) == "2 not sent yet, 1 may have been read",
              "and the line over them: \(ChatQueuedRow.resting(3, doubted: 1))")
        var (chat, kept) = try await back([("Also the tax", .step)], [turn("1", began, ["Go", told])], before: ["Also the tax"])
        check(kept?.queued.first?.left?.said == 1 && waits(chat) == ["Also the tax"], "The same words read before are not this one: \(waits(chat))")
        (chat, _) = try await back([("Also the tax", .step)], [turn("0", began.addingTimeInterval(-900), ["Do it", told]), turn("1", began, ["Go"])])
        check(waits(chat) == ["Also the tax"], "nor those of an earlier turn: \(waits(chat))")
        (chat, _) = try await back([("Yes", .step), ("Yes", .step)], [turn("1", began, ["Go", ChatMidway.told("Yes")])])
        check(waits(chat) == ["Yes"], "Of two with the same words the one that was read is gone: \(waits(chat))")
        (chat, _) = try await back([("Also the tax", .step), ("And the total", .step)], [turn("1", began, ["Go", told + "\n\n" + ChatMidway.told("And the total")])])
        check(waits(chat).isEmpty, "Two that went in together are both read: \(waits(chat))")
        (chat, _) = try await back([("Also the tax", .step)], [turn("1", nil, ["Go", told])])
        check(waits(chat) == ["Also the tax?"], "Records without times leave it in doubt: \(waits(chat))")
        // For the turn's end: it went as the next message after the list was written last, as before a crash.
        (chat, _) = try await back([("Continue", .end), ("Then the notes", .end)], [turn("0", began, ["Continue"]), turn("1", written.addingTimeInterval(2), ["Continue\n\nThen the notes"])])
        check(waits(chat).isEmpty, "What had gone as the next message is in the records too: \(waits(chat))")
        (chat, _) = try await back([("Continue", .end)], [turn("0", began, ["Continue"])])
        check(waits(chat) == ["Continue"], "and an earlier turn with the same words is not it: \(waits(chat))")
        (chat, kept) = try await back([("Also the tax", .step)], [turn("1", began, ["Go"])], taken: false)
        check(kept?.queued.first?.left?.given == false && waits(chat) == ["Also the tax"], "Once the app has begun to go nothing more is given: \(waits(chat))")

        // On the way out the turn may end: what is written down as waiting isn't sent any more.
        let fake = FakeChatEngine(harness: "vibe", adding: .kept), going = ChatSessionController(harness: "vibe", folder: folder, model: "m") { _ in fake }
        try await going.send("Go")
        await fake.say(.textDelta(id: "a", "On it"))
        _ = await commandSoon { going.status == .working && going.underway == nil && going.wordless == nil }
        going.draft = "Then the notes"
        going.queue()
        going.jumping = ChatQueuedMessage(text: "Not that one")
        let list = KeptComposer(going)?.queued.map(\.text)
        going.jumping = nil
        going.leaving = true
        await fake.say(.turnEnded(.endTurn, usage: nil))
        _ = await commandSoon { going.status == .idle }
        try await Task.sleep(for: .milliseconds(80))
        let asked = await fake.asked.filter { $0.hasPrefix("send") }
        check(list == ["Not that one", "Then the notes"] && asked == ["send Go"] && going.queued.map(\.text) == ["Then the notes"], "One a turn is being stopped for is kept too, and nothing goes on the way out: \(list ?? []) \(asked)")
        await going.end()
        // Nor by the engine, whose prompt is cancelled as it stops.
        let agent = StepAgent("vibe"), engine = AcpEngine(harness: "vibe", grace: .milliseconds(600)) { _, _ in agent.program.agent }, watch = AcpWatch(engine)
        try await engine.start(ChatStart(folder: "/p", model: "demo-model", permission: .ask))
        try await engine.send(ChatUserMessage(text: "Go"))
        agent.begin("a")
        await watch.wait { $0.item("a") != nil }
        _ = try await engine.add(message("Also the tax"), stopping: false)
        await engine.stop()
        check(agent.prompts.count == 1, "The engine gives the agent nothing more as it stops: \(agent.words)")
    }

    /// Stop is said from the press on, however long the harness takes to end what runs.
    static func chatStopSaid() async throws {
        let was = ChatSessionController.haltPatience
        defer { ChatSessionController.haltPatience = was }
        ChatSessionController.haltPatience = .milliseconds(400)
        for harness in ["vibe", "claude", "codex", "pi"] {
            let fake = FakeChatEngine(harness: harness), conversation = ChatSessionController(harness: harness, folder: "/Users/person/midway", model: "m") { _ in fake }
            let chat = OpenChat.still(folder: "/Users/person/midway", model: "m", tool: harness, mode: .new, phase: .running, activity: .idle)
            chat.enterChat(conversation, resting: true)
            await fake.stopsLate()
            try await conversation.send("Go")
            await fake.say(.toolStarted(id: "a", name: "bash", kind: .execute, title: "sleep 305"))
            await fake.say(.toolUpdated(id: "a", ChatToolUpdate(status: .running)))
            _ = await commandSoon { ChatNow.of(conversation.transcript.openTurn) != nil && conversation.turnBegan != nil }
            let before = conversation.halted == nil && !conversation.stopRests
            chat.interrupt()
            _ = await commandSoon { await fake.asked.last == "interrupt" }
            let halted = conversation.halted, rests = conversation.stopRests
            let said = halted.map { ChatPhaseLine.stopping(at: $0, began: $0.addingTimeInterval(-81)) }
            // What the harness says meanwhile changes nothing of that, and a second press goes nowhere.
            await fake.say(.toolOutputDelta(id: "a", "still here"))
            chat.interrupt()
            try await Task.sleep(for: .milliseconds(80))
            let asked = await fake.asked.count { $0 == "interrupt" }
            check(before && halted != nil && rests && conversation.status == .working && said?.now.text == "Stopping" && said?.time == "1:21" && conversation.halted == halted && asked == 1,
                  "\(harness): from the press on the chat says that it stops, its clock stands, and Stop is off: \(said?.now.text ?? "-") \(said?.time ?? "-") \(rests) \(asked)")
            let again = await commandSoon { !conversation.stopRests }
            chat.interrupt()
            _ = await commandSoon { await fake.asked.count { $0 == "interrupt" } == 2 }
            check(again && conversation.halted == halted && conversation.stopRests, "\(harness): where that takes long it can be pressed again")
            await fake.say(.turnEnded(.cancelled, usage: nil))
            _ = await commandSoon { conversation.status == .idle }
            check(conversation.halted == nil && !conversation.stopRests && conversation.turns.last?.stop == .cancelled, "\(harness): and once the turn has ended nothing of it is left")
            await conversation.end()
        }
        let now = Date(), agents = [ChatAgent(id: "1", call: "1", task: "One", state: .working, began: now), ChatAgent(id: "2", call: "2", task: "Two", state: .done, began: now)]
        check(ChatAgentWords.stopping(agents) == "Stopping 1 agent" && ChatAgentWords.stopping([agents[0], agents[0]]) == "Stopping 2 agents", "The agents' frame says so too: \(ChatAgentWords.stopping(agents))")
    }

    static func chatMidwayWords() async {
        let kept = "[OUT-OF-BAND USER MESSAGE \u{2014} a direct message from the user]\n" + ChatMidway.told("Also the tax") + "\n[/OUT-OF-BAND USER MESSAGE]"
        check(ChatMidway.bare(kept) == ChatMidway.told("Also the tax") && ChatMidway.bare("[OUT-OF-BAND USER MESSAGE]") == "[OUT-OF-BAND USER MESSAGE]", "Hermes Agent's own lines around it are left off: \(ChatMidway.bare(kept).debugDescription)")
        // Read again from the records it stands in its turn, and the next message begins one.
        var records = AcpHistory.Builder("vibe")
        for text in ["Go", ChatMidway.told("Also the tax"), "Then the notes"] { records.prompt(text); records.text("Fine") }
        var again = ChatTranscript(session: ChatSession(harness: "vibe", folder: "/p", model: "m", permission: .ask))
        for event in records.events { again.apply(event) }
        check(again.turns.map { $0.items.count } == [4, 2] && users(again) == ["Go", "“Fine”", "Also the tax", "“Fine”", "Then the notes", "“Fine”"], "The records' turns have it where it was read: \(users(again))")
        var pi = PiReplay(tag: "p", folder: "/p", window: nil)
        for text in ["Go", ChatMidway.told("Also the tax"), "Then the notes"] {
            if let said = PiJSON.parse(#"{"role":"user","content":[{"type":"text","text":\#(PiJSON.string(text).text)}]}"#) { pi.take(said) }
        }
        check(pi.end().count { if case .turnStarted = $0 { true } else { false } } == 2, "and Pi's too")
        var chat = ChatTranscript(session: ChatSession(harness: "vibe", folder: "/p", model: "m", permission: .ask))
        let now = Date()
        chat.apply(.turnStarted(id: "t"))
        check(ChatSessionController.stopping(chat.openTurn, folder: "/p", began: { _ in nil }) == ChatStopping(ends: "Cuts the reply off here"), "Stop This Step and Send says what it ends: the reply")
        chat.apply(.toolStarted(id: "a", name: "bash", kind: .execute, title: "npm test"))
        chat.apply(.toolUpdated(id: "a", ChatToolUpdate(status: .running)))
        check(ChatSessionController.stopping(chat.openTurn, folder: "/p", began: { _ in now.addingTimeInterval(-30) }).words(at: now) == "Ends npm test"
              && ChatSessionController.stopping(chat.openTurn, folder: "/p", began: { _ in now.addingTimeInterval(-250) }).words(at: now) == "Ends npm test, which has run for 4 min", "a command, and for how long it has run")
        chat.apply(.toolStarted(id: "b", name: "read_file", kind: .read, title: "a.ts"))
        chat.apply(.toolUpdated(id: "b", ChatToolUpdate(status: .running)))
        check(ChatSessionController.stopping(chat.openTurn, folder: "/p", began: { _ in nil }) == ChatStopping(ends: "Ends what it does now"), "or several things")
        let takes = ["claude", "codex", "pi", "copilot", "qwen", "vibe", "omp", "goose", "opencode", "hermes", "openclaw"].map { ChatCapabilities.standard($0).adding }
        check(takes == [.kept, .given, .kept, .kept, .kept, .kept, .kept, .given, .given, .given, .none], "Which harness gives a message back until it is read: \(takes)")
        check(AcpHarness.adding("opencode", version: "1.19.6") == .joins && AcpHarness.adding("opencode", version: "2.6.7") == .between, "OpenCode 2 takes no second prompt")
    }
}
