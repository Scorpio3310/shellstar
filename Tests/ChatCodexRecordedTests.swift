import Foundation

// The Codex engine on sessions recorded from the real `codex app-server` (codex-cli 0.179.0) in the VM, against a
// canned Responses API server: Tests/Fixtures/codex-app-server/recorded (see its README). The engine is driven the way
// the Chat view drives it, and has to write what the recording's app wrote, line for line.

private let recordedCodexProject = "/Users/someone/project"

private func recordedValue(_ line: String) -> CodexAppServer.JSON? {
    try? JSONDecoder().decode(CodexAppServer.JSON.self, from: Data(line.utf8))
}

/// A recorded session played to an engine, and what came of it.
private struct CodexReplay {
    var script: CodexScript
    var watch: CodexWatch
    var engine: CodexAppServerEngine
    /// What the app wrote in the recording, but for the requests the engine has no call for.
    var expected: [CodexAppServer.JSON?]
    var chat: ChatTranscript { watch.chat }
    /// The engine wrote what the app wrote, and every step was played.
    var faithful: Bool { script.mismatches.isEmpty && script.done && script.written == expected }
    var problems: String {
        let written = script.written
        let first = Array(zip(written, expected)).firstIndex { $0.0 != $0.1 } ?? min(written.count, expected.count)
        let got = first < written.count ? written[first].map(CodexAppServerEngine.text) ?? "nil" : "nothing"
        let wanted = first < expected.count ? expected[first].map(CodexAppServerEngine.text) ?? "nil" : "nothing"
        return "\(script.mismatches.prefix(2)) at line \(first) of the app's: wanted \(wanted), got \(got)"
    }
}

/// Plays a recording to an engine and does at each line of the app's what the person did then: sends the message,
/// answers the approval, stops the turn. The model and thread lists the recordings ask for are left out: the engine
/// has no call for them.
private func codexReplayed(_ name: String, permission: ChatPermission, resume: String? = nil, effort: String? = nil) async throws -> CodexReplay {
    var steps = try CodexScript.steps("recorded/" + name)
    let lists = steps.compactMap { step -> CodexAppServer.JSON? in
        guard case .app(let line) = step, let value = recordedValue(line),
              ["model/list", "thread/list"].contains(value["method"]?.string ?? "") else { return nil }
        return value["id"]
    }
    steps = steps.filter { step in
        switch step {
        case .app(let line), .server(let line):
            guard let value = recordedValue(line), let id = value["id"], lists.contains(id) else { return true }
            return false
        case .error: return true
        }
    }
    // The recordings' app said its version as 1.0; this one says its own.
    let expected = steps.compactMap { step -> CodexAppServer.JSON?? in
        guard case .app(let line) = step else { return nil }
        return recordedValue(line.replacingOccurrences(of: #""version":"1.0""#, with: #""version":"\#(version)""#))
    }
    let script = CodexScript(steps)
    let engine = CodexAppServerEngine(messages: "message") { _, _ in script.connection }
    let watch = CodexWatch(engine, model: "demo-model", permission: permission)
    try await engine.start(ChatStart(folder: recordedCodexProject, model: "demo-model", permission: permission, resume: resume, effort: effort))
    // The server's questions, by their ids, for the ids of their parts.
    let asked = steps.compactMap { step -> (CodexAppServer.JSON, [String])? in
        guard case .server(let line) = step, let value = recordedValue(line), value["method"]?.string == "item/tool/requestUserInput",
              let id = value["id"] else { return nil }
        return (id, value["params"]?["questions"]?.array?.compactMap { $0["id"]?.string } ?? [])
    }
    var rounds = 0
    while let line = script.waiting, rounds < 200 {
        rounds += 1
        await quiet(watch)
        let before = script.position
        let value = recordedValue(line)
        if value?["method"]?.string == "turn/start" {
            let text = value?["params"]?["input"]?.array?.first?["text"]?.string ?? ""
            if let effort = value?["params"]?["effort"]?.string { try await engine.setEffort(effort) }
            try await engine.send(ChatUserMessage(text: text))
        } else if value?["method"]?.string == "turn/interrupt" {
            await engine.interrupt()
        } else if value?["method"]?.string?.hasPrefix("thread/backgroundTerminals/") == true {
            // The engine writes these by itself after the interrupt.
        } else if let answers = value?["result"]?["answers"] {
            // As the question card answers: what was said to each part, nothing to a part skipped.
            guard let question = watch.chat.pendingQuestion?.id else { throw ChatEngineError.refused("no question waits for \(line)") }
            let ids = asked.first { $0.0 == value?["id"] }?.1 ?? []
            try await engine.answer(question, with: ids.map { id -> [String] in
                guard case .array(let said)? = answers[id]?["answers"] else { return [] }
                return said.compactMap { $0.string }
            })
        } else if let decision = value?["result"]?["decision"] {
            guard let asked = watch.chat.pendingApproval?.id else { throw ChatEngineError.refused("no approval waits for \(line)") }
            switch decision.string {
            case "accept": try await engine.respond(to: asked, with: .once)
            case "acceptForSession": try await engine.respond(to: asked, with: .session)
            case "decline": try await engine.respond(to: asked, with: .deny)
            // The engine answers cancel when the person stops the turn, and interrupts it.
            case "cancel": await engine.interrupt()
            default: try await engine.respond(to: asked, with: .always)
            }
        } else if let action = value?["result"]?["action"]?.string {
            // An MCP server's tool: the answer to Codex's elicitation, and what it is remembered for.
            guard let asked = watch.chat.pendingApproval?.id else { throw ChatEngineError.refused("no approval waits for \(line)") }
            let kept = value?["result"]?["_meta"]?["persist"]?.string
            try await engine.respond(to: asked, with: action != "accept" ? .deny : kept == "session" ? .session : kept == "always" ? .always : .once)
        } else {
            throw ChatEngineError.unsupported("replay \(line)")
        }
        let clock = ContinuousClock(), end = clock.now + .seconds(5)
        while script.position == before, script.waiting != nil {
            guard clock.now < end else { throw ChatEngineError.refused("the engine did not write \(line)") }
            try await Task.sleep(for: .milliseconds(2))
        }
    }
    await quiet(watch)
    await engine.stop()
    await watch.wait()
    return CodexReplay(script: script, watch: watch, engine: engine, expected: expected)
}

/// Waits until no event has come for a moment: the engine has taken what it was given.
private func quiet(_ watch: CodexWatch, _ still: Duration = .milliseconds(40), limit: Duration = .seconds(3)) async {
    let clock = ContinuousClock(), end = clock.now + limit
    var count = watch.events.count, since = clock.now
    while clock.now < end, !watch.done {
        try? await Task.sleep(for: .milliseconds(5))
        let now = watch.events.count
        if now != count { count = now; since = clock.now } else if clock.now - since >= still { return }
    }
}

private extension ChatTranscript {
    var codexItems: [ChatItem] { turns.flatMap(\.items) }
    var codexUsers: [String] { codexItems.compactMap { if case .user(let message) = $0.content { message.text } else { nil } } }
    var codexCalls: [ChatToolCall] { codexItems.compactMap { if case .tool(let call) = $0.content { call } else { nil } } }
    var codexApprovals: [ChatApproval] { codexItems.compactMap { if case .approval(let approval) = $0.content { approval } else { nil } } }
    var codexNotices: [ChatNote] { codexItems.compactMap { if case .notice(let note) = $0.content { note } else { nil } } }
}

extension Tests {
    static func chatCodexReal() async throws {
        try await chatCodexRecordedSession()
        try await chatCodexRecordedInterrupt()
        try await chatCodexRecordedResume()
        try await chatCodexRecordedAuto()
        try await chatCodexRecordedQuestions()
        try await chatCodexRecordedEffort()
        try await chatCodexRecordedBusy()
        try await chatCodexRecordedTools()
    }

    /// An MCP server's tool and a subagent, as the real Codex asks about them (Tests/live/run.sh codex installed more).
    static func chatCodexRecordedTools() async throws {
        let tools = try await codexReplayed("mcp.jsonl", permission: .ask)
        let calls = tools.chat.codexCalls, asked = tools.chat.codexApprovals
        check(tools.faithful, "Codex: the answers to an MCP tool's approval go as they went to the real one: \(tools.problems)")
        check(asked.compactMap(\.resolution) == [.chosen(.once), .chosen(.deny), .chosen(.session)] && asked.allSatisfy { $0.summary == "Use note (canned)" && $0.options == [.once, .session, .always, .deny] },
              "Codex: the tool is asked about three times, and not once it is allowed for the chat: \(asked.map(\.summary))")
        check(calls.map(\.status) == [.done, .failed, .done, .done] && calls.map { $0.output.contains("noted: ") } == [true, false, true, true]
              && ChatMCPTool.words(calls[0]).map { $0.verb + " " + $0.title } == "note canned · one", "Codex: what was allowed ran, and what was denied did not: \(calls.map { "\($0.status) \(ChatMCPTool.words($0).map { $0.verb + " " + $0.title } ?? "-")" })")

        let child = try await codexReplayed("subagent.jsonl", permission: .ask)
        let spawn = child.chat.codexItems.first { if case .tool(let call) = $0.content { call.name == "collabAgentToolCall" || call.title.contains("touch child.txt") } else { false } }
        let ran = child.chat.codexItems.first { if case .tool(let call) = $0.content { call.kind == .execute } else { false } }
        check(child.faithful, "Codex: a subagent's approval is answered as it was: \(child.problems)")
        check(child.chat.codexApprovals.map(\.detail) == ["A subagent asks."] && ran?.parent == spawn?.id && ran.map { if case .tool(let call) = $0.content { call.status == .done } else { false } } == true,
              "Codex: its command belongs to the call that started it, and is seen to its end: \(child.chat.codexApprovals.map(\.summary)) \(ran?.parent ?? "-")")
        let events = child.watch.events, done = events.firstIndex { if case .child(_, .toolFinished) = $0 { true } else { false } }, end = events.firstIndex { if case .turnEnded = $0 { true } else { false } }
        check(child.chat.turns.count == 1 && child.chat.turns.last?.stop == .endTurn && (done ?? .max) < (end ?? 0),
              "Codex: the main turn, which had ended before, stays open until the subagent's command has: \(done ?? -1) \(end ?? -1)")

        // Stop while two of them work, one started by the other's neighbour, and the reply is over.
        let halted = try await codexReplayed("subagents-stopped.jsonl", permission: .auto)
        let rows = halted.chat.codexItems.compactMap { if case .tool(let call) = $0.content, ChatToolWords.delegated(call) { call.status } else { nil } }
        check(halted.faithful, "Codex: Stop ends every subagent as it ended the real ones: \(halted.problems)")
        check(halted.chat.turns.map(\.stop) == [.cancelled, .endTurn] && rows == [.done, .cancelled] && halted.chat.codexItems.allSatisfy { $0.parent == nil },
              "Codex: the turn is stopped with them, and the chat goes on: \(halted.chat.turns.map { "\($0.stop.map { "\($0)" } ?? "open")" }) \(rows)")
    }

    /// Messages close together: two sent before either's turn/start is answered, and one while a turn runs. Codex puts
    /// them all in the turn that runs or is about to, and so does the chat, in the order they were sent.
    static func chatCodexRecordedBusy() async throws {
        let script = CodexScript(try CodexScript.steps("recorded/busy.jsonl"))
        let engine = CodexAppServerEngine(messages: "message") { _, _ in script.connection }
        let watch = CodexWatch(engine, model: "demo-model", permission: .auto)
        try await engine.start(ChatStart(folder: recordedCodexProject, model: "demo-model", permission: .auto))
        let first = Task { try await engine.send(ChatUserMessage(text: "First of two at once")) }
        while !script.log.contains(where: { $0.contains("First of two") }) { try await Task.sleep(for: .milliseconds(2)) }
        let second = Task { try await engine.send(ChatUserMessage(text: "Second of two at once")) }
        try await first.value
        try await second.value
        var chat = await watch.wait { $0.turns.first?.stop != nil }
        check(chat.turns.count == 1 && chat.codexUsers == ["First of two at once", "Second of two at once"] && chat.turns.first?.stop == .endTurn,
              "Codex: two messages sent at once are both in the one turn Codex runs them in, in their order: \(chat.codexUsers)")
        try await engine.send(ChatUserMessage(text: "[slow]"))
        _ = await watch.wait { $0.turns.count == 2 }
        try await engine.send(ChatUserMessage(text: "While the slow one runs"))
        chat = await watch.wait { $0.turns.count == 2 && $0.turns[1].stop != nil }
        check(chat.turns.count == 2 && chat.turns[1].items.compactMap { if case .user(let message) = $0.content { message.text } else { nil } }
                == ["[slow]", "While the slow one runs"] && chat.turns[1].stop == .endTurn,
              "Codex: a message sent while a turn runs goes into that turn, as Codex puts it there: \(chat.codexUsers)")
        check(script.mismatches.isEmpty && script.done, "Codex: the engine writes what the app wrote: \(script.mismatches.prefix(2))")
        await engine.stop()
    }

    /// request_user_input, which Codex sends in the default mode with the feature under development that allows it:
    /// a choice, words of the person's own, a skip, one question of two skipped, and one the person stops the turn at.
    static func chatCodexRecordedQuestions() async throws {
        let replay = try await codexReplayed("ask.jsonl", permission: .auto)
        let chat = replay.chat
        check(replay.faithful, "Codex: the engine answers questions as the app did in the recording: \(replay.problems)")
        let questions = chat.codexItems.compactMap { if case .question(let question) = $0.content { question } else { nil } }
        check(questions.map(\.resolution) == [.answered([["Violet"]]), .answered([["Teal, with a darker border"]]), .answered([[]]),
                                               .answered([["Coral"], []]), .cancelled],
              "Codex: each question is resolved as it was answered, and the one the turn stopped at is cancelled: \(questions.map(\.resolution))")
        check(questions.first?.parts == [ChatQuestion.Part(header: "Colour", text: "Which colour should the button be?",
                                                           choices: [.init(label: "Violet", detail: "The agent colour"), .init(label: "Coral", detail: "The fallback")])]
              && questions[3].parts.map(\.header) == ["Colour", "Size"],
              "Codex: a question has its header, its words and its choices, and two asked together are two parts: \(questions.first?.parts ?? [])")
        let stops = chat.turns.map(\.stop)
        check(stops.count == 6 && stops[4] == .cancelled && stops.enumerated().allSatisfy { $0.offset == 4 || $0.element == .endTurn },
              "Codex: the turn stopped at its question is cancelled, and every other ends: \(stops)")
        let recorded = try String(contentsOfFile: "Tests/Fixtures/codex-app-server/recorded/ask.jsonl", encoding: .utf8)
        check(recorded.contains(#"# the model was sent for call_fake0033: "{\"answers\":{}}""#)
              && recorded.contains(#"# the model was sent for call_fake0035: "{\"answers\":{\"colour\":{\"answers\":[\"Coral\"]}}}""#),
              "Codex: the model reads the answer as it is, with nothing for a question skipped")
        let plain = try await codexReplayed("ask-default.jsonl", permission: .auto)
        check(plain.faithful && !plain.chat.codexItems.contains { if case .question = $0.content { true } else { false } },
              "Codex: without the feature nothing is asked, and the model is told the tool is not there: \(plain.problems)")
    }

    /// The effort on turn/start, which Codex keeps for the turns after and sends to the provider as reasoning.effort.
    static func chatCodexRecordedEffort() async throws {
        let replay = try await codexReplayed("effort.jsonl", permission: .auto)
        check(replay.faithful, "Codex: the engine sends the effort on the next turn/start, once, as the app did: \(replay.problems)")
        check(replay.engine.efforts == ["low", "medium", "high"], "Codex: the engine offers the efforts every Responses server knows")
        let recorded = try String(contentsOfFile: "Tests/Fixtures/codex-app-server/recorded/effort.jsonl", encoding: .utf8)
        check(recorded.contains(#"# no effort after low: the request carried reasoning {"effort":"low","summary":"auto"}"#),
              "Codex: Codex keeps the effort for the turns after the one that set it")
        do {
            try await replay.engine.setEffort("max")
            check(false, "Codex: an effort the engine does not offer is refused")
        } catch {
            check(error as? ChatEngineError == .notRunning || error as? ChatEngineError == .unsupported("think at “max”"),
                  "Codex: an effort the engine does not offer is refused")
        }
        // An effort the chat began with goes on its first turn.
        let script = CodexScript(try CodexScript.handshake())
        let engine = CodexAppServerEngine(messages: "message") { _, _ in script.connection }
        try await engine.start(ChatStart(folder: recordedCodexProject, model: "demo-model", permission: .ask, effort: "medium"))
        let sending = Task { try await engine.send(ChatUserMessage(text: "Hello")) }
        let clock = ContinuousClock(), end = clock.now + .seconds(3)
        while !script.log.contains(where: { $0.contains(#""method":"turn/start""#) }), clock.now < end { try await Task.sleep(for: .milliseconds(5)) }
        let first = script.log.first { $0.contains(#""method":"turn/start""#) }.flatMap(recordedValue)
        check(first?["params"]?["effort"]?.string == "medium", "Codex: the effort a chat began with goes on its first turn/start: \(script.log.last ?? "")")
        sending.cancel()
        await engine.stop()
        // Codex says the effort of the person's settings, or none. Back to its own goes as the thread's mode without one, as an
        // effort left out or null changes nothing.
        for own in [nil, "high"] as [String?] {
            let steps = try CodexScript.handshake().map { step -> CodexScript.Step in
                guard case .server(let line) = step, let own else { return step }
                return .server(line.replacingOccurrences(of: #""reasoningEffort":null"#, with: #""reasoningEffort":"\#(own)""#))
            }
            let script = CodexScript(steps), engine = CodexAppServerEngine(messages: "message") { _, _ in script.connection }
            try await engine.start(ChatStart(folder: recordedCodexProject, model: "demo-model", permission: .ask))
            check(engine.effortStanding == .init(now: own, own: own, returns: true), "Codex: a new thread is at Codex's own effort, \(own ?? "which it doesn't say"): \(engine.effortStanding)")
            try await engine.setEffort("low")
            check(engine.effortStanding == .init(now: "low", own: own, returns: true), "Codex: then at the one chosen")
            try await engine.setEffort(nil)
            check(engine.effortStanding == .init(now: own, own: own, returns: true), "Codex: and at its own again")
            let sending = Task { try await engine.send(ChatUserMessage(text: "Hello")) }
            let end = clock.now + .seconds(3)
            while !script.log.contains(where: { $0.contains(#""method":"turn/start""#) }), clock.now < end { try await Task.sleep(for: .milliseconds(5)) }
            let sent = script.log.first { $0.contains(#""method":"turn/start""#) }.flatMap(recordedValue)?["params"], settings = sent?["collaborationMode"]?["settings"]
            check(own == nil ? sent?["effort"] == nil && sent?["collaborationMode"]?["mode"]?.string == "default" && settings?["reasoning_effort"] == .null && settings?["model"]?.string == "demo-model"
                  : sent?["effort"]?.string == own && sent?["collaborationMode"] == nil, "Codex: the next turn goes with its own: \(script.log.last ?? "")")
            sending.cancel()
            await engine.stop()
        }
    }

    /// A session in Ask (untrusted, workspace-write): commands and patches answered every way the person can.
    static func chatCodexRecordedSession() async throws {
        let replay = try await codexReplayed("session.jsonl", permission: .ask)
        let chat = replay.chat
        check(replay.faithful, "Codex: the engine writes what the app wrote in the recorded session: \(replay.problems)")
        let approvals = chat.codexApprovals
        check(approvals.map(\.resolution) == [.chosen(.once), .chosen(.deny), .chosen(.session), .chosen(.deny), .chosen(.always), .cancelled,
                                              .chosen(.once), .chosen(.deny), .chosen(.session), .chosen(.deny)],
              "Codex: each approval is resolved as it was answered, and a command allowed for the chat is not asked again: \(approvals.map(\.resolution))")
        check(approvals.first?.options == [.once, .session, .always, .deny] && approvals.first?.kind == .execute
              && approvals[6].options == [.once, .session, .deny] && approvals[6].kind == .edit,
              "Codex: a command can be allowed always by the rule Codex proposes, a patch for the chat at most")
        let stops = chat.turns.map(\.stop)
        check(chat.turns.count == 14 && stops[8] == .cancelled && stops.enumerated().allSatisfy { $0.offset == 8 || $0.element == .endTurn },
              "Codex: the turn stopped while it asked is cancelled, and every other ends: \(stops)")
        let first = chat.turns.first?.items.map { item -> String in
            switch item.content {
            case .user: "user"
            case .notice: "notice"
            default: "other"
            }
        } ?? []
        check(chat.codexNotices.filter { $0.level == .warning }.count == 1 && Array(first.prefix(2)) == ["user", "notice"],
              "Codex: the warning it says with every turn, that it does not know the model, is shown once, after the first message: \(first) \(chat.codexNotices)")
        check(chat.codexApprovals.first?.summary == "Run touch made-by-codex.txt" && chat.codexCalls.first?.title == "touch made-by-codex.txt"
              && chat.codexCalls.first?.arguments?["command"] as? String == "/bin/zsh -lc 'touch made-by-codex.txt'",
              "Codex: a command is said as it was written, without the shell Codex runs it in, which its input keeps: \(chat.codexCalls.first?.title ?? "")")
        check(CodexAppServerEngine.shown("/bin/zsh -lc 'npm test'") == "npm test"
              && CodexAppServerEngine.shown(#"bash -c 'echo '\''hi'\'''"#) == "echo 'hi'"
              && CodexAppServerEngine.shown("/bin/zsh -lc 'a' && rm 'b'") == "/bin/zsh -lc 'a' && rm 'b'"
              && CodexAppServerEngine.shown("npm test") == "npm test" && CodexAppServerEngine.shown("python -c 'print(1)'") == "python -c 'print(1)'",
              "Codex: only a whole command in a shell's quotes is taken out of them")
        check(chat.codexUsers.count == 14 && chat.codexUsers.first == "[think] Say hi"
              && chat.codexItems.contains { if case .thinking(let thought) = $0.content { thought.summary?.isEmpty == false } else { false } },
              "Codex: each message is shown once, and the reasoning with its summary")
        let declined = chat.codexCalls.filter { $0.status == .failed }
        check(declined.count >= 3 && chat.codexCalls.contains { $0.kind == .edit && $0.status == .done },
              "Codex: commands and patches turned down did not run, and the patch allowed did: \(chat.codexCalls.map { "\($0.kind) \($0.status)" })")
        check(chat.turns[10].diffs.map(\.path) == ["added.txt"] && chat.turns[10].diffs.first?.created == true,
              "Codex: the turn's diff has the file its patch added: \(chat.turns[10].diffs.map(\.path))")
        check(chat.usage?.window == 31129 && (chat.usage?.context ?? 0) > 0,
              "Codex: usage has the window Codex leaves of model_context_window: \(String(describing: chat.usage))")

        // A new thread after it: the command allowed always is not asked about, the one allowed for that chat is.
        let next = try await codexReplayed("always.jsonl", permission: .ask)
        check(next.faithful && next.chat.codexApprovals.map(\.resolution) == [.chosen(.deny)]
              && next.chat.codexApprovals.first?.summary.contains("session-one.txt") == true,
              "Codex: Always lasts beyond the chat, For This Chat does not: \(next.problems) \(next.chat.codexApprovals.map(\.summary))")
    }

    /// turn/interrupt in the middle of a reply, and a turn after it.
    static func chatCodexRecordedInterrupt() async throws {
        let replay = try await codexReplayed("interrupt.jsonl", permission: .ask)
        check(replay.faithful, "Codex: the engine stops the turn as the app did in the recording: \(replay.problems)")
        check(replay.chat.turns.map(\.stop) == [.cancelled, .endTurn], "Codex: the interrupted turn is cancelled, and the chat goes on")

        // A command that runs as the turn is stopped: Codex ends the turn alone, and the engine has it end the command.
        let stopped = try await codexReplayed("stopped.jsonl", permission: .ask)
        check(stopped.faithful, "Codex: the command that a stopped turn waited for is ended by its number in Codex's list: \(stopped.problems)")
        check(stopped.chat.turns.map(\.stop) == [.cancelled] && stopped.chat.codexCalls.map(\.status) == [.cancelled] && stopped.chat.codexCalls.allSatisfy { !$0.denied }
              && !stopped.chat.codexNotices.contains { $0.running != nil }, "Codex: and reads Stopped, though Codex says that it failed: \(stopped.chat.codexCalls.map(\.status))")
    }

    /// thread/resume of the recorded session's thread, after a terminal went on with it, and of one a terminal began.
    static func chatCodexRecordedResume() async throws {
        let thread = "01a2938f-7348-79b3-b284-d0391dcc7fc3"
        let replay = try await codexReplayed("resume.jsonl", permission: .ask, resume: thread)
        let chat = replay.chat
        check(replay.faithful && chat.session.id == thread, "Codex: a thread is resumed as the app resumed it: \(replay.problems)")
        check(chat.codexUsers.first == "[think] Say hi" && chat.codexUsers.last == "Chat after resume" && chat.turns.last?.stop == .endTurn,
              "Codex: the resumed thread shows its turns, and the new one after them: \(chat.codexUsers)")
        let back = try await codexReplayed("resume-back.jsonl", permission: .ask, resume: thread)
        check(back.faithful && back.chat.codexUsers.contains("Terminal after the chat") && back.chat.codexUsers.last == "Back in the chat",
              "Codex: what a terminal said in the thread with codex exec resume is in the chat after it: \(back.chat.codexUsers.suffix(3))")
        let begun = try await codexReplayed("resume-terminal.jsonl", permission: .ask, resume: "01a2938f-82bb-7963-bb64-4d8b32a565e6")
        check(begun.faithful && begun.chat.codexUsers == ["Terminal first", "Chat after the terminal"],
              "Codex: a thread a terminal began goes on in a chat: \(begun.chat.codexUsers)")
    }

    /// Auto (on-request, workspace-write): a command and a patch in the project, neither asked about; and the provider's
    /// words after app-server, which Codex takes as well.
    static func chatCodexRecordedAuto() async throws {
        let replay = try await codexReplayed("auto.jsonl", permission: .auto)
        check(replay.faithful && replay.chat.codexApprovals.isEmpty && replay.chat.codexCalls.map(\.status) == [.done, .done],
              "Codex: in Auto a command and a patch in the project run without a question: \(replay.problems)")
        let after = try await codexReplayed("words-after.jsonl", permission: .auto)
        check(after.faithful && after.chat.turns.first?.stop == .endTurn, "Codex: a session started with the words after app-server goes as any")
    }
}

/// All that the engine says of a recording, for the checks of what Aster shows.
func asterCodexEvents(_ name: String) async throws -> [ChatEvent] { try await codexReplayed(name + ".jsonl", permission: .ask).watch.events }
