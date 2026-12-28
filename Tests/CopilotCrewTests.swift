import Foundation

// Copilot CLI's subagents: what they think, say and run stands under the call that started each, never among the main
// conversation's words, and how each ended comes from the conversation's own record. The lines are cut from sessions of Copilot CLI
// 1.0.129 with a canned model (28 December 2026).

/// A folder of Copilot's sessions, with the events of one that grow.
private final class CopilotRecords: Sendable {
    static let session = "4da6e661-1ba7-41a6-8463-4b4c102a448e"
    static let one = "9ba74b13-a5ac-4805-a82d-c02e29278003", two = "d3b7af1e-e57c-4f19-9a6f-1574fab835bb"
    let root = fm.temporaryDirectory.appendingPathComponent("copilot-crew-" + UUID().uuidString, isDirectory: true)

    init() { try? fm.createDirectory(at: root.appendingPathComponent(Self.session), withIntermediateDirectories: true); add(#"{"type":"session.start","data":{}}"#) }
    var file: URL { root.appendingPathComponent(Self.session + "/events.jsonl") }
    func add(_ lines: String...) {
        let data = Data((lines.joined(separator: "\n") + "\n").utf8)
        guard let handle = try? FileHandle(forWritingTo: file) else { return try! data.write(to: file) }
        defer { try? handle.close() }
        _ = try? handle.seekToEnd()
        try? handle.write(contentsOf: data)
    }
    static func event(_ type: String, _ agent: String?, _ data: String, at time: String = "2026-12-27T23:20:58.669Z") -> String {
        #"{"type":"\#(type)","data":{\#(data)},"id":"e","timestamp":"\#(time)""# + (agent.map { #","agentId":"\#($0)"}"# } ?? "}")
    }
    static func started(_ agent: String, _ call: String) -> String { event("subagent.started", agent, #""toolCallId":"\#(call)","agentName":"general-purpose","agentDisplayName":"cart""#, at: "2026-12-27T23:20:44.168Z") }
    static func over(_ agent: String, _ call: String, _ more: String = "") -> String { event("subagent.completed", agent, #""toolCallId":"\#(call)","totalToolCalls":2"# + more) }
    static func failed(_ agent: String, _ call: String) -> String { event("subagent.failed", agent, #""toolCallId":"\#(call)","error":"Failed to get response from the AI model""#) }
    static func said(_ agent: String, _ words: String) -> String { event("assistant.message", agent, #""messageId":"m","content":"\#(words)""#) }
    func gone() { try? fm.removeItem(at: root) }
}

private extension MadeProgram {
    /// Copilot's, in the conversation that `CopilotRecords` has the record of.
    static func copilot(_ other: @escaping @Sendable (MadeProgram, String, AcpJSON) -> Bool) -> MadeProgram {
        MadeProgram { program, line in
            guard let said = AcpJSON.parse(line) else { return }
            switch said["method"]?.string {
            case "initialize"?: program.reply(said, #"{"protocolVersion":1,"agentCapabilities":{"loadSession":true}}"#)
            case "session/new"?: program.reply(said, #"{"sessionId":"\#(CopilotRecords.session)",\#(AcpScript.asking("copilot"))}"#)
            case let method: if !other(program, method ?? "", said), method != nil, method != "session/prompt", said["id"] != nil { program.reply(said, "{}") }
            }
        }
    }
    func of(_ agent: String?, _ body: String) { say(#"{"jsonrpc":"2.0","method":"session/update","params":{"sessionId":"\#(CopilotRecords.session)","update":{"# + body + (agent.map { #","_meta":{"github.com/copilot":{"agentId":"\#($0)"}}}"# } ?? "}") + "}}") }
    func says(_ agent: String?, _ words: String, thought: Bool = false) { of(agent, #""sessionUpdate":"\#(thought ? "agent_thought_chunk" : "agent_message_chunk")","content":{"type":"text","text":"\#(words)"}"#) }
    func starts(_ call: String, _ task: String) {
        of(nil, #""sessionUpdate":"tool_call","toolCallId":"\#(call)","title":"\#(task)","kind":"other","status":"pending","rawInput":{"description":"\#(task)","prompt":"You are a reviewer. \#(task), please.","agent_type":"general-purpose","name":"cart","mode":"background"}"#)
    }
    func away(_ call: String, _ agent: String) {
        of(nil, #""sessionUpdate":"tool_call_update","toolCallId":"\#(call)","status":"completed","content":[{"type":"content","content":{"type":"text","text":"Agent started in background with agent_id: \#(agent). You'll be notified when it completes."}}]"#)
    }
    func runs(_ agent: String, _ call: String, _ command: String) { of(agent, #""sessionUpdate":"tool_call","toolCallId":"\#(call)","title":"\#(command)","kind":"execute","status":"pending","rawInput":{"command":"\#(command)"}"#) }
    func prints(_ agent: String, _ call: String, _ text: String, over: Bool = false) {
        of(agent, #""sessionUpdate":"tool_call_update","toolCallId":"\#(call)"\#(over ? #","status":"completed""# : ""),"content":[{"type":"content","content":{"type":"text","text":"\#(text)"}}]"#)
    }
}

extension Tests {
    /// SHELLSTAR_TEST_ONLY=acp runs these with the other agents'.
    static func copilotCrew() async throws {
        copilotRecord()
        try await copilotRecorded()
        try await copilotCrewWorks()
        try await copilotCrewWaited()
        try await copilotCrewAsksAtOnce()
        try await copilotCrewStops()
        try await copilotCrewFails()
        try copilotCrewBefore()
    }

    /// Two in the background with Copilot CLI 1.0.129, as it was recorded: the chat says what the main conversation said, and each agent
    /// has its own words, steps and report.
    static func copilotRecorded() async throws {
        let run = try await acpReplayed("copilot", "copilot-agents"), chat = run.chat
        check(texts(chat, of: nil) == ["I look at it from 2 sides at once.", "They are on it. I put it together once they are back.", "All of them are back. The cart rounds twice.", "All of them are back. The cart rounds twice."],
              "copilot: recorded: what its agents say is not said by the chat: \(texts(chat, of: nil))")
        for (call, word) in [("call0001a", "one"), ("call0001b", "two")] {
            let own = texts(chat, of: call)
            check(own.first == "(The person wants the sums checked. First I run the tests.)" && own.contains("I run the rounding tests first, step 1.") && own.last?.hasPrefix("## What I found, \(word)") == true, "copilot: recorded: agent \(word) has its own words: \(own)")
        }
        check(chat.agents.all.map(\.state) == [.done, .done] && chat.agents.all.allSatisfy { $0.says?.hasPrefix("## What I found") == true } && chat.turns.count == 1, "copilot: recorded: both are through, each with its report: \(chat.agents.all.map { "\($0.state) \($0.says ?? "-")" })")
        await run.engine.stop()
    }

    static func copilotRecord() {
        let records = CopilotRecords(), one = CopilotRecords.one
        defer { records.gone() }
        var tail = RecordTail(records.file.path)
        check(tail.more().count == 1 && tail.more().isEmpty, "Records: a file is read once")
        let whole = CopilotRecords.started(one, "call-1") + "\n" + CopilotRecords.over(one, "call-1") + "\n", cut = whole.index(whole.endIndex, offsetBy: -20)
        guard let handle = try? FileHandle(forWritingTo: records.file) else { return check(false, "The record is there") }
        _ = try? handle.seekToEnd()
        try? handle.write(contentsOf: Data(whole[..<cut].utf8))
        var words = CopilotCrew.words(tail.more())
        check(words.map(\.kind) == [.started] && words.first?.call == "call-1" && words.first?.agent == one, "Records: a line that is still being written waits: \(words)")
        try? handle.write(contentsOf: Data(whole[cut...].utf8))
        try? handle.close()
        words = CopilotCrew.words(tail.more())
        check(words.map(\.kind) == [.done] && words.first?.at == Date(timeIntervalSince1970: 1_798_413_658.669), "Records: and is read once it is whole: \(words)")
        try? fm.removeItem(at: records.file)
        try? Data((CopilotRecords.failed(one, "call-1") + "\n").utf8).write(to: records.file)
        check(CopilotCrew.words(tail.more()).map(\.kind) == [.failed("Failed to get response from the AI model")], "Records: a file in its place is read from its start")
        let pipe = records.root.appendingPathComponent("pipe").path, link = records.root.appendingPathComponent("link").path
        mkfifo(pipe, 0o600)
        try? fm.createSymbolicLink(atPath: link, withDestinationPath: records.file.path)
        var (piped, linked) = (RecordTail(pipe), RecordTail(link))
        check(piped.more().isEmpty && linked.more().isEmpty, "Records: a pipe and a link are none")
        var ends = RecordTail(records.file.path, back: 20)
        check(ends.more().isEmpty, "Records: of a line that is cut off nothing is read")
    }

    nonisolated private static func copilotRow(_ chat: ChatTranscript, _ call: String) -> ChatToolCall? { if case .tool(let found)? = chat.item(call)?.content { found } else { nil } }
    nonisolated private static func texts(_ chat: ChatTranscript, of call: String?) -> [String] {
        chat.turns.flatMap(\.items).filter { $0.parent == call }.compactMap { if case .assistant(let text) = $0.content { text.text } else if case .thinking(let thought) = $0.content { "(" + thought.text + ")" } else { nil } }
    }

    /// Two in the background. The second speaks first, and both write while the main conversation does.
    static func copilotCrewWorks() async throws {
        let records = CopilotRecords(), (one, two) = (CopilotRecords.one, CopilotRecords.two), prompts = CopilotLog()
        defer { records.gone() }
        let program = MadeProgram.copilot { _, method, said in
            if method == "session/prompt" { prompts.add(said) }
            return false
        }
        let engine = AcpEngine(harness: "copilot", sessions: records.root) { _, _ in program.agent }, watch = AcpWatch(engine)
        try await engine.start(ChatStart(folder: "/p", model: "demo-model", permission: .ask))
        try await engine.send(ChatUserMessage(text: "Go"))
        await watch.wait { _ in !prompts.all.isEmpty }
        program.says(nil, "I look at it from two sides.")
        program.starts("call-1", "Check the cart, part one")
        program.starts("call-2", "Check the cart, part two")
        var chat = await watch.wait { $0.agents.all.count == 2 }
        check(chat.agents.all.map(\.task) == ["Check the cart, part one", "Check the cart, part two"] && chat.agents.all.allSatisfy { ChatAgentWords.under($0) == "Waiting for the model" } && copilotRow(chat, "call-1").map(ChatToolWords.delegated) == true,
              "acp: Copilot's agents are agents of the chat, and wait for the model at first: \(chat.agents.all.map { "\($0.task): \(ChatAgentWords.under($0))" })")
        // It isn't known yet whose words these are.
        program.says(two, "The sums first.", thought: true)
        program.says(nil, "They are ")
        program.says(two, "I run ")
        program.says(nil, "on it.")
        program.says(two, "the tests.")
        try await Task.sleep(for: .milliseconds(250))
        check(texts(watch.chat, of: nil).joined() == "I look at it from two sides.They are on it.", "acp: what an agent of Copilot's says is not said by the chat, also before it is known which one it is: \(texts(watch.chat, of: nil))")
        func writes(_ chat: ChatTranscript) -> Bool { chat.turns.last?.items.contains { if case .assistant(let text) = $0.content { $0.parent == nil && text.streaming } else { false } } == true }
        check(writes(watch.chat), "acp: Copilot doesn't say that its reply is whole")
        records.add(CopilotRecords.event("assistant.message", nil, #""messageId":"m","content":"They are on it.""#))
        records.add(CopilotRecords.started(one, "call-1"), CopilotRecords.started(two, "call-2"))
        chat = await watch.wait { texts($0, of: "call-2").count == 2 }
        check(texts(chat, of: "call-2") == ["(The sums first.)", "I run the tests."] && texts(chat, of: "call-1").isEmpty && chat.agents.all.map { ChatAgentWords.under($0) } == ["Waiting for the model", "Writing"],
              "acp: the record says whose they are, and they stand under its call: \(texts(chat, of: "call-2")) \(chat.agents.all.map { ChatAgentWords.under($0) })")
        check(!writes(chat) && ChatNow.of(chat.openTurn)?.words == "Waiting for its agents", "acp: with the record's word that the reply is whole the chat waits for its agents: \(ChatNow.of(chat.openTurn)?.words ?? "-")")
        program.away("call-1", one)
        program.away("call-2", two)
        program.runs(two, "run-2", "npm test")
        program.say(#"{"jsonrpc":"2.0","id":77,"method":"session/request_permission","params":{"sessionId":"\#(CopilotRecords.session)","toolCall":{"toolCallId":"run-2","title":"npm test","kind":"execute","status":"pending","rawInput":{"command":"npm test","commands":["npm"]}},"options":[{"optionId":"allow_once","kind":"allow_once","name":"Allow once"},{"optionId":"reject_once","kind":"reject_once","name":"Deny"}]}}"#)
        chat = await watch.wait { $0.pendingApproval != nil && $0.agents.all.last?.asks == true }
        check(chat.pendingApproval.flatMap { chat.item($0.id)?.parent } == "call-2" && chat.agents.all.map(\.asks) == [false, true] && copilotRow(chat, "call-2")?.status != .done, "acp: what one asks is asked for it, and its call is not over though Copilot says so: \(chat.agents.all.map(\.asks))")
        if let id = chat.pendingApproval?.id { try await engine.respond(to: id, with: .once) }
        program.prints(two, "run-2", "first\\n")
        program.prints(two, "run-2", "first\\nsecond\\n")
        chat = await watch.wait { copilotRow($0, "run-2")?.output == "first\nsecond\n" }
        check(copilotRow(chat, "run-2")?.output == "first\nsecond\n" && chat.agents.all.last.map { ChatAgentWords.under($0) } == "Running npm test" && chat.item("run-2")?.parent == "call-2", "acp: its command's output comes as it runs: \(copilotRow(chat, "run-2")?.output ?? "-")")
        program.prints(two, "run-2", "first\\nsecond\\nthird\\n<shellId: 0 completed with exit code 0>", over: true)
        chat = await watch.wait { copilotRow($0, "run-2")?.status == .done }
        check(chat.agents.all.last.map { ChatAgentWords.under($0) } == "Waiting for the model", "acp: and with its result it asks the model again: \(chat.agents.all.last.map { ChatAgentWords.under($0) } ?? "-")")
        program.says(two, "Two places round.")
        records.add(CopilotRecords.over(two, "call-2"), CopilotRecords.failed(one, "call-1"))
        chat = await watch.wait(.seconds(4)) { !$0.agents.all.contains(where: \.live) }
        check(chat.agents.all.map(\.state) == [.failed, .done] && chat.agents.all.map(\.says) == ["Failed to get response from the AI model", "Two places round."] && copilotRow(chat, "call-2")?.output == "Two places round." && copilotRow(chat, "call-1")?.status == .failed && chat.openTurn != nil,
              "acp: each has its end and its report from the record: \(chat.agents.all.map { "\($0.state) \($0.says ?? "-")" })")
        program.says(nil, " All are back.")
        if let asked = prompts.all.first { program.reply(asked, #"{"stopReason":"end_turn"}"#) }
        chat = await watch.wait { $0.openTurn == nil }
        check(texts(chat, of: nil).joined() == "I look at it from two sides.They are on it. All are back." && chat.turns.count == 1, "acp: the chat's own words are its own to the end: \(texts(chat, of: nil))")
        await engine.stop()
    }

    /// Three ask at the same moment, before the record says whose any of them is: each question comes once that is known, under its own
    /// agent's call. Stopped before that, none comes, and none is allowed.
    static func copilotCrewAsksAtOnce() async throws {
        let agents = [("call-1", CopilotRecords.one, "sleep 9"), ("call-2", CopilotRecords.two, "sleep 6"), ("call-3", "11111111-2222-3333-4444-555555555555", "ls")]
        @Sendable nonisolated func asks(_ program: MadeProgram) {
            for (call, _, _) in agents { program.starts(call, "Part " + call.suffix(1)) }
            for (index, agent) in agents.enumerated() {
                program.runs(agent.1, "run-\(index)", agent.2)
                program.say(#"{"jsonrpc":"2.0","id":\#(80 + index),"method":"session/request_permission","params":{"sessionId":"\#(CopilotRecords.session)","toolCall":{"toolCallId":"run-\#(index)","title":"\#(agent.2)","kind":"execute","status":"pending","rawInput":{"command":"\#(agent.2)"}},"options":[{"optionId":"allow_once","kind":"allow_once","name":"Allow once"},{"optionId":"reject_once","kind":"reject_once","name":"Deny"}]}}"#)
            }
        }
        @Sendable nonisolated func pending(_ chat: ChatTranscript) -> [ChatItem] {
            chat.turns.flatMap(\.items).filter { if case .approval(let approval) = $0.content { approval.pending } else { false } }
        }
        @Sendable nonisolated func own(_ chat: ChatTranscript) -> [String] {
            chat.turns.flatMap(\.items).compactMap { if case .tool = $0.content, $0.parent == nil { $0.id } else { nil } }
        }
        for stops in [false, true] {
            let records = CopilotRecords(), prompts = CopilotLog(), answers = CopilotLog()
            defer { records.gone() }
            let program = MadeProgram.copilot { program, method, said in
                switch method {
                case "session/prompt": prompts.add(said); asks(program)
                case "session/cancel": if let asked = prompts.all.first { program.reply(asked, #"{"stopReason":"cancelled"}"#) }
                case "": answers.add(said)
                default: return false
                }
                return true
            }
            let engine = AcpEngine(harness: "copilot", sessions: records.root) { _, _ in program.agent }, watch = AcpWatch(engine)
            try await engine.start(ChatStart(folder: "/p", model: "demo-model", permission: .ask))
            try await engine.send(ChatUserMessage(text: "Go"))
            await watch.wait { $0.agents.all.count == 3 }
            try await Task.sleep(for: .milliseconds(300))
            check(pending(watch.chat).isEmpty && own(watch.chat) == agents.map(\.0), "acp: a question of Copilot's waits until it is known which agent asks: \(own(watch.chat))")
            guard !stops else {
                await engine.interrupt()
                await watch.wait { $0.openTurn == nil }
                try await Task.sleep(for: .milliseconds(200))
                let outcomes = answers.all.compactMap { $0["result"]?["outcome"]?["outcome"]?.string }
                check(outcomes == ["cancelled", "cancelled", "cancelled"] && pending(watch.chat).isEmpty && watch.chat.turns.count == 1, "acp: stopped before that, none is asked and none allowed: \(outcomes) \(watch.chat.turns.count)")
                await engine.stop()
                continue
            }
            records.add(CopilotRecords.started(agents[0].1, "call-1"), CopilotRecords.started(agents[1].1, "call-2"), CopilotRecords.started(agents[2].1, "call-3"))
            let chat = await watch.wait { pending($0).count == 3 }
            var whose: [String: String] = [:]
            for item in pending(chat) { if case .approval(let approval) = item.content { whose[approval.detail ?? approval.summary] = item.parent ?? "nobody" } }
            check(whose == ["sleep 9": "call-1", "sleep 6": "call-2", "ls": "call-3"], "acp: each of three questions at once is its own agent's: \(whose)")
            check(own(chat) == agents.map(\.0) && chat.agents.all.allSatisfy(\.asks), "acp: and none of their steps is the chat's: \(own(chat))")
            await engine.stop()
        }
    }

    /// One that its call waits for, without a record: the only one there is.
    static func copilotCrewWaited() async throws {
        let program = MadeProgram.copilot { program, method, said in
            guard method == "session/prompt" else { return false }
            program.starts("call-1", "Check the cart")
            program.says(CopilotRecords.one, "I read.")
            program.of(nil, #""sessionUpdate":"tool_call_update","toolCallId":"call-1","status":"completed","content":[{"type":"content","content":{"type":"text","text":"Two places round."}}]"#)
            program.says(nil, "It is back.")
            program.reply(said, #"{"stopReason":"end_turn"}"#)
            return true
        }
        let engine = AcpEngine(harness: "copilot", sessions: fm.temporaryDirectory) { _, _ in program.agent }, watch = AcpWatch(engine)
        try await engine.start(ChatStart(folder: "/p", model: "demo-model", permission: .ask))
        try await engine.send(ChatUserMessage(text: "Go"))
        let chat = await watch.wait { $0.turns.first?.stop != nil }
        check(texts(chat, of: nil) == ["It is back."] && texts(chat, of: "call-1") == ["I read."] && chat.agents.all.map(\.state) == [.done] && chat.agents.all.first?.says == "Two places round." && copilotRow(chat, "call-1")?.output == "Two places round.",
              "acp: an agent of Copilot's that the chat waits for comes back with its call: \(texts(chat, of: nil)) \(chat.agents.all.map { "\($0.state) \($0.says ?? "-")" })")
        await engine.stop()
    }

    static func copilotCrewStops() async throws {
        let prompts = CopilotLog()
        let program = MadeProgram.copilot { program, method, said in
            switch method {
            case "session/prompt":
                prompts.add(said)
                program.starts("call-1", "Check the cart")
                program.away("call-1", CopilotRecords.one)
                program.says(CopilotRecords.one, "I read")
                return true
            case "session/cancel":
                if let asked = prompts.all.first { program.reply(asked, #"{"stopReason":"cancelled"}"#) }
                program.says(CopilotRecords.one, " on.")
                return true
            default: return false
            }
        }
        let engine = AcpEngine(harness: "copilot", sessions: fm.temporaryDirectory) { _, _ in program.agent }, watch = AcpWatch(engine)
        try await engine.start(ChatStart(folder: "/p", model: "demo-model", permission: .ask))
        try await engine.send(ChatUserMessage(text: "Go"))
        await watch.wait { $0.agents.all.first?.step == "Writing" }
        await engine.interrupt()
        await watch.wait { $0.openTurn == nil }
        await watch.quiet()
        let chat = watch.chat
        check(chat.turns.map(\.stop) == [.cancelled] && chat.agents.all.map(\.state) == [.stopped] && copilotRow(chat, "call-1")?.status == .cancelled && texts(chat, of: nil).isEmpty && texts(chat, of: "call-1") == ["I read"],
              "acp: Stop ends Copilot's agents with the turn, and a late word opens none: \(chat.turns.map(\.stop)) \(chat.agents.all.map(\.state)) \(texts(chat, of: "call-1"))")
        await engine.stop()
    }

    /// The turn ends in an error with one at work: it isn't done, and nobody knows how it goes on.
    static func copilotCrewFails() async throws {
        let program = MadeProgram.copilot { program, method, said in
            guard method == "session/prompt" else { return false }
            program.starts("call-1", "Check the cart")
            program.away("call-1", CopilotRecords.one)
            program.says(CopilotRecords.one, "I read")
            program.refuse(said, "The model refuses this.")
            return true
        }
        let engine = AcpEngine(harness: "copilot", sessions: fm.temporaryDirectory) { _, _ in program.agent }, watch = AcpWatch(engine)
        try await engine.start(ChatStart(folder: "/p", model: "demo-model", permission: .ask))
        try await engine.send(ChatUserMessage(text: "Go"))
        let chat = await watch.wait { $0.turns.first?.stop != nil }, failed = if case .error? = chat.turns.first?.stop { true } else { false }
        check(failed && chat.agents.all.map(\.state) == [.left] && copilotRow(chat, "call-1")?.status == .ranOn && chat.agents.all.map { ChatAgentWords.under($0) } == ["Was still at work"],
              "acp: a turn of Copilot's that ends in an error doesn't call its agents done: \(chat.agents.all.map(\.state)) \(copilotRow(chat, "call-1").map { "\($0.status)" } ?? "-")")
        await engine.stop()
    }

    /// From the records: each has its end and its report, and nothing of what it said is the chat's.
    static func copilotCrewBefore() throws {
        let records = CopilotRecords(), (one, two) = (CopilotRecords.one, CopilotRecords.two)
        defer { records.gone() }
        func start(_ call: String, _ task: String, _ agent: String) -> [String] {
            [CopilotRecords.event("tool.execution_start", nil, #""toolCallId":"\#(call)","toolName":"task","arguments":{"description":"\#(task)","prompt":"\#(task)","agent_type":"general-purpose"}"#),
             CopilotRecords.event("tool.execution_complete", nil, #""toolCallId":"\#(call)","success":true,"result":{"content":"Agent started in background with agent_id: \#(agent). You'll be notified when it completes."}"#), CopilotRecords.started(agent, call)]
        }
        let three = "11111111-2222-3333-4444-555555555555", four = "11111111-2222-3333-4444-666666666666"
        for line in [CopilotRecords.event("user.message", nil, #""content":"Check the shop""#)] + start("c1", "Part one", one) + start("c2", "Part two", two) + start("c3", "Part three", three) + start("c4", "Part four", four)
            + [CopilotRecords.said(one, "I look."), CopilotRecords.said(one, "Two places round."), CopilotRecords.over(one, "c1"), CopilotRecords.failed(two, "c2"), CopilotRecords.over(three, "c3", #","cancelled":true"#),
               CopilotRecords.event("assistant.message", nil, #""content":"They are back.""#)] { records.add(line) }
        var places = AcpHistory.Places()
        places.copilot = records.root
        let turns = AcpHistory.read(harness: "copilot", session: CopilotRecords.session, places: places)?.turns ?? [], agents = ChatAgents.of(turns.first, told: ChatAgents(), folder: "/p")
        check(turns.count == 1 && agents.map(\.state) == [.done, .failed, .stopped, .left] && agents.map(\.says) == ["Two places round.", "Failed to get response from the AI model", nil, nil] && agents.map(\.task) == ["Part one", "Part two", "Part three", "Part four"],
              "copilot: its agents from the records, each as it ended: \(agents.map { "\($0.task) \($0.state) \($0.says ?? "-")" })")
    }
}

private final class CopilotLog: @unchecked Sendable {
    private let lock = NSLock()
    private var held: [AcpJSON] = []
    var all: [AcpJSON] { lock.withLock { held } }
    func add(_ one: AcpJSON) { lock.withLock { held.append(one) } }
}
