import Foundation

extension Tests {
    /// An agent of the person's that can be the main one too asks where OpenCode passes the question of no subagent on: once
    /// nothing at all has moved for a while the chat says so, with a Stop. SHELLSTAR_TEST_ONLY=acp.
    static func openCodeAgentWaits() async throws {
        let folder = fm.temporaryDirectory.appendingPathComponent("opencode-agent-" + UUID().uuidString, isDirectory: true)
        try fm.createDirectory(at: folder.appendingPathComponent(".git"), withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: folder) }
        try Data(#"{"agent":{"both":{"prompt":"x"},"small":{"mode":"subagent"}}}"#.utf8).write(to: folder.appendingPathComponent("opencode.json"))
        let home = ["HOME": folder.path]
        check(OpenCodeRules.asks("both", folder: folder.path, environment: home) && !OpenCodeRules.asks("small", folder: folder.path, environment: home) && !OpenCodeRules.asks("general", folder: folder.path, environment: home)
              && !OpenCodeRules.asks("unknown", folder: folder.path, environment: home), "acp: which of OpenCode's agents would ask as a subagent")
        @Sendable func start(_ id: String, _ agent: String) -> String {
            #"{"sessionUpdate":"tool_call_update","toolCallId":"\#(id)","status":"in_progress","kind":"think","title":"Look around","rawInput":{"description":"Look around","prompt":"Look","subagent_type":"\#(agent)"}}"#
        }
        for (agent, says) in [("both", true), ("small", false)] {
            let program = MadeProgram.acp(AcpScript.asking("opencode")) { program, method, said in
                guard method == "session/prompt" else { return false }
                program.update(#"{"sessionUpdate":"tool_call","toolCallId":"t1","title":"task","kind":"think","status":"pending","rawInput":{}}"#)
                program.update(start("t1", agent))
                return true
            }
            let engine = AcpEngine(harness: "opencode", grace: .milliseconds(200), lull: .milliseconds(120)) { _, _ in program.agent }, watch = AcpWatch(engine)
            try await engine.start(ChatStart(folder: folder.path, model: "demo-model", permission: .ask))
            try await engine.send(ChatUserMessage(text: "Go"))
            @Sendable func note(_ chat: ChatTranscript) -> ChatNote? { if case .notice(let note)? = chat.item("waits:t1")?.content { note } else { nil } }
            var chat = await watch.wait(.milliseconds(900)) { note($0) != nil }
            check((note(chat)?.text == "This agent may wait for an answer that OpenCode doesn’t pass on." && note(chat)?.running == "t1") == says, "acp: OpenCode's agent \(agent) stands still: \(note(chat)?.text ?? "nothing said")")
            if says {
                program.update(#"{"sessionUpdate":"tool_call_update","toolCallId":"t1","status":"completed","title":"Look around","content":[{"type":"content","content":{"type":"text","text":"Done"}}]}"#)
                chat = await watch.wait { note($0)?.running == nil }
                check(note(chat)?.running == nil && note(chat)?.level == .info, "acp: and once it moves the chat says that: \(note(chat)?.text ?? "-")")
            }
            await engine.stop()
        }
    }
}
