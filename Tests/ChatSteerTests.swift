import Foundation

extension Tests {
    /// Send Now while a turn runs: Codex takes the message with `turn/steer`, Claude Code from its standard input as it
    /// does in stream-json (into the turn with the next tool result, or as the turn right after it), and a harness that
    /// takes none mid-turn has the turn stopped first. Part of SHELLSTAR_TEST_ONLY=chatcommands.
    static func chatSteer() async throws {
        try await chatSteerCodex()
        try await chatSteerClaude()
        try await chatSteerController()
    }

    /// The shapes are Codex 0.179.0's, as `codex app-server` answered them in the VM: the response names the turn, the
    /// message comes back as a user message item with the app's id, before the response, and a turn that is not the one
    /// that runs is refused with -32600.
    static func chatSteerCodex() async throws {
        let thread = "019b3c2e-8f41-7a52-9d0e-3c5a1f2b7e10"
        func turn(_ id: String, _ status: String) -> String {
            #"{"id":"\#(id)","items":[],"status":"\#(status)","error":null,"startedAt":1797300010,"completedAt":null,"durationMs":null,"rootTurnId":null,"clientTurnId":null}"#
        }
        func userItem(_ method: String, _ client: String, _ text: String) -> CodexScript.Step {
            .server(#"{"method":"\#(method)","params":{"threadId":"\#(thread)","turnId":"t-1","item":{"type":"userMessage","id":"u-\#(client)","clientId":"\#(client)","content":[{"type":"text","text":"\#(text)","text_elements":[]}]}}}"#)
        }
        let steps: [CodexScript.Step] = try CodexScript.handshake() + [
            .app(#"{"id":3,"method":"turn/start","params":{}}"#),
            .server(#"{"id":3,"result":{"turn":\#(turn("t-1", "inProgress"))}}"#),
            .server(#"{"method":"turn/started","params":{"threadId":"\#(thread)","turn":\#(turn("t-1", "inProgress"))}}"#),
            userItem("item/started", "message-1", "Fix the cart"),
            userItem("item/completed", "message-1", "Fix the cart"),
            .app(#"{"id":4,"method":"turn/steer","params":{}}"#),
            userItem("item/started", "message-2", "Also run the tests"),
            userItem("item/completed", "message-2", "Also run the tests"),
            .server(#"{"id":4,"result":{"turnId":"t-1"}}"#),
            .app(#"{"id":5,"method":"turn/steer","params":{}}"#),
            .server(#"{"id":5,"error":{"code":-32600,"message":"cannot steer a review turn"}}"#),
            .server(#"{"method":"turn/completed","params":{"threadId":"\#(thread)","turn":\#(turn("t-1", "completed"))}}"#),
        ]
        let script = CodexScript(steps)
        let engine = CodexAppServerEngine(messages: "message", patience: .seconds(2)) { _, _ in script.connection }
        let events = EventLog(engine.events)
        try await engine.start(ChatStart(folder: "/Users/person/project", model: "Qwen4-35B-A3B", permission: .auto))
        let idle = try await engine.steer(ChatUserMessage(text: "Nothing runs"))
        check(!idle && script.log.allSatisfy { !$0.contains("turn/steer") }, "Codex: with no turn running, steer leaves the message to be sent as a turn of its own")
        try await engine.send(ChatUserMessage(text: "Fix the cart"))
        _ = await events.wait { $0.contains { if case .turnStarted(id: "t-1") = $0 { true } else { false } } }
        let steered = try await engine.steer(ChatUserMessage(text: "Also run the tests"))
        func wrote(_ method: String) -> CodexAppServer.JSON? {
            script.log.compactMap { try? JSONDecoder().decode(CodexAppServer.JSON.self, from: Data($0.utf8)) }.last { $0["method"]?.string == method }?["params"]
        }
        check(steered && wrote("turn/steer") == codexJSON(#"{"threadId":"\#(thread)","expectedTurnId":"t-1","input":[{"type":"text","text":"Also run the tests"}],"clientUserMessageId":"message-2"}"#),
              "Codex: Send Now in a running turn is turn/steer, with the turn that runs and the app's id for the message: \(String(describing: wrote("turn/steer")))")
        let users = events.all.compactMap { if case .user(let id, let message) = $0 { "\(id) \(message.text)" } else { nil } }
        check(users == ["message-1 Fix the cart", "message-2 Also run the tests"],
              "Codex: the steered message shows once, in the turn, though the server says it back first: \(users)")
        let refused = try await engine.steer(ChatUserMessage(text: "Once more"))
        check(!refused, "Codex: a steer the server refuses is left to be sent another way")
        _ = await events.wait { $0.contains { if case .turnEnded = $0 { true } else { false } } }
        let ended = events.all.filter { if case .turnStarted = $0 { true } else { false } }.count
        check(ended == 1 && !events.all.contains { if case .user(_, let message) = $0 { message.text == "Once more" } else { false } },
              "Codex: the steered turn stays one turn, and the refused message is not shown")
        check(script.mismatches.isEmpty && script.done, "Codex: the requests came in the session's order: \(script.mismatches.prefix(2))")
        await engine.stop()
    }

    /// Claude Code 2.1.353 in stream-json reads a user message while a turn runs and puts it into the turn ("The user
    /// sent a new message while you were working"), or runs it right after: the engine writes it, and the turn goes on.
    static func chatSteerClaude() async throws {
        let link = CommandLink()
        let engine = ClaudeStreamEngine(patience: .seconds(2)) { _, _ in link.claude }
        let events = EventLog(engine.events)
        try await engine.start(ChatStart(folder: "/Users/person/project", model: "m", permission: .ask))
        if let initialize = await link.request("initialize") {
            link.play(#"{"type":"control_response","response":{"subtype":"success","request_id":"\#(initialize)","response":{"commands":[]}}}"#)
        }
        let idle = try await engine.steer(ChatUserMessage(text: "Nothing runs"))
        check(!idle, "Claude Code: with no turn running, steer leaves the message to be sent as a turn of its own")
        try await engine.send(ChatUserMessage(text: "Run the tests"))
        let steered = try await engine.steer(ChatUserMessage(text: "And then the linter"))
        let lines = link.written.filter { $0["type"]?.string == "user" }.compactMap { $0["message"]?["content"]?.array?.first?["text"]?.string ?? $0["message"]?["content"]?.string }
        let starts = events.all.filter { if case .turnStarted = $0 { true } else { false } }.count
        check(steered && lines == ["Run the tests", "And then the linter"] && starts == 1,
              "Claude Code: Send Now in a running turn writes the message at once, and the turn goes on: \(lines), \(starts) turns")
        link.play(#"{"type":"result","subtype":"success","is_error":false,"stop_reason":"end_turn","num_turns":2}"#)
        _ = await events.wait { $0.contains { if case .turnEnded = $0 { true } else { false } } }
        let after = try await engine.steer(ChatUserMessage(text: "Later"))
        check(!after, "Claude Code: once the turn has ended, steer is a message of its own again")
        await engine.stop()
    }

    /// The controller: Send Now goes into the turn where the engine takes it, and stops nothing; where it does not, the
    /// turn is stopped and the message sent after it.
    static func chatSteerController() async throws {
        let fake = FakeChatEngine(steers: true)
        let conversation = ChatSessionController(harness: "codex", folder: "/Users/person/steer-project", model: "m") { _ in fake }
        try await conversation.send("Start")
        _ = await commandSoon { conversation.status == .working }
        conversation.draft = "Steer this"
        conversation.queue()
        conversation.draft = "Wait for the end"
        conversation.queue()
        try await conversation.sendNow(conversation.queued[0].id)
        let asked = await fake.asked
        check(asked.suffix(2) == ["send Start", "steer Steer this"] && conversation.status == .working
              && conversation.queued.map(\.text) == ["Wait for the end"],
              "Send Now goes into the running turn where the harness takes it, and stops nothing: \(asked)")
        await fake.say(.turnEnded(.endTurn, usage: nil))
        let rest = await commandSoon { await fake.asked.last == "send Wait for the end" }
        check(rest && conversation.queued.isEmpty, "What waits still goes at the end of the turn")
        await fake.say(.turnEnded(.endTurn, usage: nil))
        await conversation.end()
    }
}
