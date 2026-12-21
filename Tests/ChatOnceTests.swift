import Foundation
import Synchronization

// What a chat must do once and with everything it was given: an approval is answered once, whatever is clicked while
// the answer is on its way, a queued message goes with its files, and the window a chat is measured by is its own
// model's. Each of these was found to be missed by the other checks when it was broken on purpose.
extension Tests {
    static func chatOnce(_ temp: URL) async throws {
        try await chatOnceCodex()
        try await chatOncePi()
        try await chatOnceQueued(temp)
        try await chatOnceWindow()
    }

    /// Answers an approval twice, and says whether the second answer was refused as one to nothing.
    private static func answeredTwice(_ engine: any ChatEngine, _ id: String) async throws -> Bool {
        try await engine.respond(to: id, with: .once)
        do { try await engine.respond(to: id, with: .deny) } catch { return error as? ChatEngineError == .unknown(id) }
        return false
    }

    private static func chatOnceCodex() async throws {
        // The whole recorded session: the second answer comes while the server has not said anything to the first.
        let script = CodexScript(try CodexScript.handshake() + CodexScript.steps("approvals.jsonl"))
        let engine = CodexAppServerEngine(messages: "message") { _, _ in script.connection }
        let watch = CodexWatch(engine, model: "Qwen4-35B-A3B")
        try await engine.start(ChatStart(folder: "/Users/person/project", model: "Qwen4-35B-A3B", permission: .auto, resume: nil))
        try await engine.send(ChatUserMessage(text: "Run the contrast check"))
        _ = await watch.wait { $0.pendingApproval != nil }
        let refused = try await answeredTwice(engine, "approval:call_1")
        await engine.stop()
        // The session goes on after the first answer: the next approval in it may have come by now, and Stop answers that one.
        let answers = script.written.compactMap { $0 }.filter { $0["result"]?["decision"] != nil }.map { "\($0["id"] ?? .null)" }
        let first = answers.first ?? ""
        check(refused && answers.count { $0 == first } == 1 && Set(answers).count == answers.count,
              "Codex: an approval is answered once, and a second answer to it is refused: \(answers) answered")
    }

    private static func chatOncePi() async throws {
        let state = #"{"id":"once-req-1","type":"response","command":"get_state","success":true,"data":{"model":{"id":"demo","provider":"shellstar","input":["text"],"contextWindow":1000},"thinkingLevel":"off","sessionId":"0190a1b2-c3d4-7e5f-8a9b-0c1d2e3f4a5b","isStreaming":false}}"#
        let script = PiScript([
            .app(#"{"id":"once-req-1","type":"get_state"}"#), .pi(state),
            .app(#"{"id":"once-req-2","type":"get_available_thinking_levels"}"#),
            .pi(#"{"id":"once-req-2","type":"response","command":"get_available_thinking_levels","success":true,"data":{"levels":["off"]}}"#),
            .app(#"{"id":"once-req-3","type":"get_available_models"}"#),
            .pi(#"{"id":"once-req-3","type":"response","command":"get_available_models","success":true,"data":{"models":[{"provider":"shellstar","id":"demo","name":"Demo"}]}}"#),
            .app(#"{"id":"once-req-4","type":"get_commands"}"#), .pi(#"{"id":"once-req-4","type":"response","command":"get_commands","success":true,"data":{"commands":[{"name":"shellstar-mode","source":"extension"}]}}"#),
            .app(#"{"id":"once-req-5","message":"Go","type":"prompt"}"#),
            .pi(#"{"id":"once-req-5","type":"response","command":"prompt","success":true,"data":{"disposition":"started"}}"#),
            .pi(#"{"type":"agent_start"}"#),
            .pi(#"{"type":"tool_execution_start","toolCallId":"c1","toolName":"bash","args":{"command":"make test"}}"#),
            .pi(#"{"type":"extension_ui_request","id":"d1","method":"select","title":"shellstar-approval {\"id\":\"c1\",\"tool\":\"bash\"}","options":["allow_once","allow_always","reject_once"]}"#),
            .app(#"{"id":"d1","type":"extension_ui_response","value":"allow_once"}"#),
            .end(0),
        ])
        let engine = PiRpcEngine(messages: "once", extensionFile: "/x/pi-chat.js", grace: .milliseconds(150)) { _, _ in script.connection }
        let watch = PiWatch(engine, folder: "/Users/person/project")
        try await engine.start(ChatStart(folder: "/Users/person/project", model: "demo", permission: .ask))
        try await engine.send(ChatUserMessage(text: "Go"))
        let chat = await watch.wait(.seconds(5)) { $0.pendingApproval != nil }
        guard let asked = chat.pendingApproval else { return check(false, "pi: the approval waits: \(script.mismatches)") }
        let refused = try await answeredTwice(engine, asked.id)
        await engine.stop()
        let answers = script.log.filter { $0.contains("extension_ui_response") }
        check(refused && answers.count == 1, "pi: an approval is answered once, and a second answer to it is refused: \(answers)")
    }

    private static func chatOnceQueued(_ temp: URL) async throws {
        let picture = temp.appendingPathComponent("once-picture.png"), notes = temp.appendingPathComponent("once-notes.txt")
        try Data([0x89, 0x50, 0x4E, 0x47]).write(to: picture)
        try Data("notes".utf8).write(to: notes)
        let fake = FakeChatEngine()
        let conversation = ChatSessionController(harness: "claude", folder: "/Users/person/once-project", model: "m") { _ in fake }
        func users() -> [ChatUserMessage] { conversation.transcript.turns.flatMap(\.items).compactMap { if case .user(let message) = $0.content { message } else { nil } } }
        try await conversation.send("Start")
        _ = await commandSoon { conversation.status == .working }
        for (words, file) in [("What is in this picture?", ChatAttachment(path: picture.path, kind: .image)), ("And in the notes?", ChatAttachment(path: notes.path, kind: .file))] {
            conversation.draft = words
            conversation.attachments = [file]
            conversation.queue()
        }
        check(conversation.queued.map(\.attachments.count) == [1, 1] && conversation.attachments.isEmpty, "A queued message takes its files out of the composer")
        await fake.say(.turnEnded(.endTurn, usage: nil))
        let sent = await commandSoon { users().count > 1 && conversation.queued.isEmpty }
        let went = users().dropFirst().flatMap(\.attachments)
        check(sent && went.map(\.path) == [picture.path, notes.path] && went.map(\.kind) == [.image, .file],
              "Queued messages go at the end of the turn with the files that were given with them: \(went.map(\.title))")
        await conversation.end()
    }

    private static func chatOnceWindow() async throws {
        // Claude Code's result names every model of the turn. A small one that wrote a title may have a larger window
        // than the chat's own, and the chat is measured by its own.
        let (output, continuation) = AsyncStream.makeStream(of: ChatPipe.Output.self)
        let engine = ClaudeStreamEngine(patience: .seconds(5), grace: .seconds(5)) { _, _ in
            ClaudeStreamLink(output: output, send: { _ in true }, interrupt: { true }, stop: { continuation.yield(.ended(0)); continuation.finish() })
        }
        let ended = Task {
            for await event in engine.events { if case .turnEnded(_, let usage) = event { return usage } }
            return nil
        }
        try await engine.start(ChatStart(folder: "/Users/person/project", model: "qwen3-q8:0.6b", permission: .ask))
        for line in try String(contentsOfFile: "Tests/Fixtures/claude-stream/plain.jsonl", encoding: .utf8).split(separator: "\n") {
            continuation.yield(.line(Data(line.replacingOccurrences(of: #""modelUsage":{"#,
                                                                    with: #""modelUsage":{"title-model":{"inputTokens":90,"outputTokens":5,"contextWindow":1048576},"#).utf8)))
        }
        let usage = await ended.value
        await engine.stop()
        check(usage?.window == 49152, "The window a chat is measured by is its own model's, not the largest of a turn's: \(usage?.window ?? -1)")
    }
}
