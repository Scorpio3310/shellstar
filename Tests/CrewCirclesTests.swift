import Foundation

// Five agents that each look at the same folder once are no circle, in a chat with any harness that has agents; one that looks five
// times is. The lines are cut from what each said with a made-up model (28 December 2026): Mistral Vibe 3.2.9, Copilot CLI, Goose,
// Hermes Agent, OpenCode, Qwen Code and Oh My Pi. SHELLSTAR_TEST_ONLY=stuck.
extension Tests {
    private struct Crew {
        let harness: String
        /// The harness says whose a step is, in the chat or in its records.
        var names = false
        /// The agent `n` begins, asked to do the same as the others.
        var begins: @Sendable (Int) -> [String] = { _ in [] }
        /// It looks at the folder, for the time `t`. With `asks` it is asked about first.
        var looks: @Sendable (_ n: Int, _ t: Int) -> [String] = { _, _ in [] }
        /// Its end, as the conversation has it.
        var ends: @Sendable (Int) -> [String] = { _ in [] }
        /// The main conversation's own look, for the time `t`.
        var own: @Sendable (Int) -> [String]
    }
    private nonisolated static func acpUpdate(_ body: String) -> String { #"{"jsonrpc":"2.0","method":"session/update","params":{"sessionId":"2d1c2b3a-4f5e-4a6b-8c7d-9e0f1a2b3c4d","update":"# + body + "}}" }
    private nonisolated static func acpAsk(_ id: String, _ call: String) -> String {
        #"{"jsonrpc":"2.0","id":"\#(id)","method":"session/request_permission","params":{"sessionId":"2d1c2b3a-4f5e-4a6b-8c7d-9e0f1a2b3c4d","toolCall":"# + call
            + #","options":[{"optionId":"allow_once","name":"Allow","kind":"allow_once"},{"optionId":"reject_once","name":"Deny","kind":"reject_once"}]}}"#
    }
    private nonisolated static func acpEnd(_ id: String, _ text: String, _ more: String = "") -> String {
        acpUpdate(#"{"sessionUpdate":"tool_call_update","toolCallId":"\#(id)","status":"completed","content":[{"type":"content","content":{"type":"text","text":"\#(text)"}}]\#(more)}"#)
    }
    private nonisolated static func acpLook(_ id: String, _ more: String = "", as title: String = "ls src") -> [String] {
        [acpUpdate(#"{"sessionUpdate":"tool_call","toolCallId":"\#(id)","title":"\#(title)","kind":"execute","status":"pending","rawInput":{"command":"ls src"}\#(more)}"#), acpEnd(id, "cart.js", more)]
    }

    private static let crews: [Crew] = [
        // The end of an agent's is in its records alone.
        Crew(harness: "vibe", names: true, begins: { n in
            let about = #""_meta":{"tool_name":"agents.spawn","effect_kind":"subagent","agent":"generic","task":"Look around""#
            return [acpUpdate(#"{"sessionUpdate":"tool_call","toolCallId":"spawn-\#(n)","title":"Starting one","kind":"think","status":"in_progress","rawInput":{"agent":"generic","task":"Look around"},\#(about)}}"#),
                    acpUpdate(#"{"sessionUpdate":"tool_call_update","toolCallId":"spawn-\#(n)","status":"completed","title":"Starting one","kind":"think","rawInput":{"agent":"generic","task":"Look around"},\#(about),"child_session_id":"child-\#(n)"}}"#)]
        }, looks: { n, t in [acpAsk("ask-\(n)-\(t)", #"{"toolCallId":"effect-\#(n)x\#(t)","title":"bash: ls src","kind":"execute","rawInput":{"command":"ls src"},"_meta":{"tool_name":"bash","effect_kind":"shell"}}"#)] },
        own: { acpLook("own-\($0)", #","_meta":{"tool_name":"bash","effect_kind":"shell"}"#, as: "bash: ls src") }),
        Crew(harness: "copilot", names: true, begins: { n in
            [acpUpdate(#"{"sessionUpdate":"tool_call","toolCallId":"task-\#(n)","title":"Look around","kind":"other","status":"pending","rawInput":{"description":"Look around","prompt":"Look around","agent_type":"general-purpose","name":"one","mode":"background"}}"#),
             acpEnd("task-\(n)", "Agent started in background with agent_id: agent-\(n). You'll be notified when it completes.")]
        }, looks: { n, t in acpLook("look-\(n)-\(t)", #","_meta":{"github.com/copilot":{"agentId":"agent-\#(n)"}}"#) }, own: { acpLook("own-\($0)") }),
        // It asks for its agents as if the main conversation asked, about a call that nobody said, and says no more of it.
        Crew(harness: "goose", begins: { n in
            [acpUpdate(#"{"sessionUpdate":"tool_call","toolCallId":"delegate-\#(n)","title":"delegate","rawInput":{"instructions":"Look around"},"_meta":{"goose":{"toolCall":{"toolName":"delegate","extensionName":"summon"}}}}"#)]
        }, looks: { n, t in [acpAsk("ask-\(n)-\(t)", #"{"toolCallId":"7f3dd69e-\#(n)-\#(t)","kind":"other","status":"pending","title":"shell · ls src","rawInput":{"command":"ls src"}}"#)] },
        ends: { [acpEnd("delegate-\($0)", "One file: cart.js")] }, own: { acpLook("own-\($0)", #","_meta":{"goose":{"toolCall":{"toolName":"shell","extensionName":"developer"}}}"#, as: "shell · ls src") }),
        // No input is said, and of the agents' steps only one agent's.
        Crew(harness: "hermes", begins: { n in
            [acpUpdate(#"{"sessionUpdate":"tool_call","toolCallId":"delegate-\#(n)","title":"delegate_task: Look around","kind":"execute","locations":[],"content":[{"type":"content","content":{"type":"text","text":"Delegating task:\nLook around"}}]}"#),
             acpEnd("delegate-\(n)", #"{\"status\": \"dispatched\", \"mode\": \"background\", \"delegation_id\": \"deleg_\#(n)\"}"#, #","kind":"execute""#)]
        }, own: { t in
            [acpUpdate(#"{"sessionUpdate":"tool_call","toolCallId":"own-\#(t)","title":"terminal: ls src","kind":"execute","locations":[],"content":[{"type":"content","content":{"type":"text","text":"$ ls src"}}]}"#),
             acpEnd("own-\(t)", #"terminal result\n- **output:** cart.js\n- **exit_code:** 0"#, #","kind":"execute""#)]
        }),
        // The rest say nothing of what their agents do.
        Crew(harness: "opencode", begins: { n in
            [acpUpdate(#"{"sessionUpdate":"tool_call","toolCallId":"task-\#(n)","title":"task","kind":"think","status":"pending","rawInput":{}}"#),
             acpUpdate(#"{"sessionUpdate":"tool_call_update","toolCallId":"task-\#(n)","title":"Look around","kind":"think","status":"in_progress","rawInput":{"description":"Look around","prompt":"Look around","subagent_type":"general"}}"#)]
        }, ends: { [acpEnd("task-\($0)", "One file: cart.js")] }, own: { acpLook("own-\($0)") }),
        Crew(harness: "qwen", begins: { n in
            [acpUpdate(#"{"sessionUpdate":"tool_call","toolCallId":"task-\#(n)","status":"pending","title":"ToolCall","content":[],"locations":[],"kind":"other","rawInput":{},"_meta":{"toolName":"tool_call"}}"#),
             acpUpdate(#"{"sessionUpdate":"tool_call_update","toolCallId":"task-\#(n)","status":"in_progress","title":"Agent: Look around","content":[],"locations":[],"kind":"other","rawInput":{"description":"Look around","prompt":"Look around","subagent_type":"general-purpose"},"_meta":{"toolName":"agent"}}"#)]
        }, ends: { [acpEnd("task-\($0)", "Background agent launched successfully.", #","_meta":{"toolName":"agent"}"#)] }, own: { acpLook("own-\($0)", #","_meta":{"toolName":"run_shell_command"}"#, as: "Shell: ls src") }),
        // One call for all of them, which ends and goes on.
        Crew(harness: "omp", begins: { n in
            n > 1 ? [] : [acpUpdate(#"{"sessionUpdate":"tool_call","toolCallId":"task","name":"task","title":"task","kind":"other","status":"pending","rawInput":{"context":"-","tasks":[{"name":"One","agent":"task","task":"Look around"},{"name":"Two","agent":"task","task":"Look around"}]}}"#)]
        }, ends: { n in
            [acpUpdate(#"{"sessionUpdate":"tool_call_update","toolCallId":"task","status":"completed","rawOutput":{"content":[{"type":"text","text":"Background task complete."}]}}"#),
             acpUpdate(#"{"sessionUpdate":"tool_call_update","toolCallId":"task","status":"in_progress","rawOutput":{"content":[{"type":"text","text":"Running"}]}}"#)]
        }, own: { acpLook("own-\($0)", #","name":"bash""#) }),
    ]

    static func crewCircles(_ root: URL) async throws {
        for crew in crews {
            let records = VibeRecords(), chats = OpenChats()
            defer { records.gone() }
            let program = MadeProgram.acp(AcpScript.asking(crew.harness)) { _, method, _ in method == "session/prompt" }
            let engine = AcpEngine(harness: crew.harness, vibe: records.root) { _, _ in program.agent }
            chats.effects = ChatEffects(active: { false }, bounce: {}, badge: { _ in }, bell: { _ in }, notify: { _ in }, withdraw: { _ in })
            chats.chatMode.recorded = { _, _, _ in true }
            chats.chatMode.engine = { _, _ in engine }
            chats.chatMode.history = { _, _, _ in nil }
            chats.chatMode.retire = { _ in }
            let folder = root.appendingPathComponent("crew-" + crew.harness)
            try fm.createDirectory(at: folder, withIntermediateDirectories: true)
            let chat = OpenChat.still(folder: folder.path, model: "demo-model", tool: crew.harness, mode: .resume, phase: .running, activity: .idle)
            chat.note(session: "2d1c2b3a-4f5e-4a6b-8c7d-9e0f1a2b3c4d")
            chats.add(chat)
            _ = await chat.switchToChat()
            guard let conversation = chat.conversation else { check(false, "\(crew.harness): the chat moves to the Chat view"); continue }
            func until(_ limit: Duration = .seconds(8), _ done: () -> Bool) async -> Bool {
                let clock = ContinuousClock(), end = clock.now + limit
                while !done() { if clock.now >= end { return false }; try? await Task.sleep(for: .milliseconds(5)) }
                return true
            }
            func calls() -> [ChatToolCall] { conversation.transcript.turns.flatMap(\.items).compactMap { if case .tool(let call) = $0.content { call } else { nil } } }
            func ran() -> Int { calls().count { $0.title.hasSuffix("ls src") && $0.status == .done } }
            /// Says it, and lets what it asks about run.
            func look(_ lines: [String], _ count: Int) async -> Bool {
                for line in lines { program.say(line) }
                return await until {
                    if let id = conversation.pendingApproval?.id { Task { try? await conversation.approve(id) } }
                    return ran() >= count
                }
            }
            _ = await until { conversation.phase == .running }
            try await conversation.send("Set five agents to work")
            _ = await until { chat.activity == .working }

            for n in 1 ... 5 { for line in crew.begins(n) { program.say(line) } }
            if crew.harness == "vibe" { for n in 1 ... 5 { for t in 1 ... 6 { records.write("child-\(n)", VibeRecords.call("\(n)x\(t)", "ls src"), VibeRecords.running) } } }
            var count = 0, all = true
            for n in 1 ... 5 where !crew.looks(n, 1).isEmpty { count += 1; all = await look(crew.looks(n, 1), count) && all }
            check(all && chat.circles == nil && chat.stuck == nil, "\(crew.harness): five agents that look once each are no circle: \(ran()) looks, \(String(describing: chat.circles))")
            if crew.names {
                for t in 2 ... 5 { count += 1; _ = await look(crew.looks(1, t), count) }
                check(chat.circles?.kind == .repeating && chat.circles?.count == 5, "\(crew.harness): one that looks five times is: \(ran()) looks, \(String(describing: chat.circles))")
            }
            // What they come back with is the same, and they were all at work at once.
            if crew.harness == "vibe" { for n in 1 ... 5 { records.write("child-\(n)", VibeRecords.says("One file: cart.js"), VibeRecords.done) } }
            for n in 1 ... 5 { for line in crew.ends(n) { program.say(line) } }
            if crew.harness == "vibe" { _ = await until { calls().count { $0.name == "agents.spawn" && $0.status == .done } == 5 } }
            // Something else, so that a circle of before has gone, and nothing more is on its way.
            for t in 1 ... 20 { for line in acpOther(t, crew.harness) { program.say(line) } }
            let went = await until { calls().contains { $0.title.hasSuffix("cat other-20.js") && $0.status == .done } }
            check(went && chat.circles == nil, "\(crew.harness): five set to the same work, that come back with the same, are none: \(String(describing: chat.circles))")
            for t in 1 ... 5 { count += 1; _ = await look(crew.own(t), count) }
            check(await until(.seconds(2)) { chat.circles != nil } && chat.circles?.kind == .repeating && chat.circles?.count == 5 && chat.circles?.command == "ls",
                  "\(crew.harness): the chat's own five looks are one all the same: \(ran()) looks, \(String(describing: chat.circles))")
            /// Four other steps, and what was found before is gone.
            var others = 20
            func clear() async {
                for t in others + 1 ... others + 4 { for line in acpOther(t, crew.harness) { program.say(line) } }
                others += 4
                _ = await until { calls().contains { $0.title.hasSuffix("cat other-\(others).js") && $0.status == .done } }
            }
            if crew.harness == "copilot" {
                // A command that ends with an error is done, as Copilot CLI says it, with the code in its text.
                for t in 1 ... 3 { for line in [acpLook("test-\(t)", as: "npm test")[0], acpEnd("test-\(t)", #"1 failed\n<shellId: 3 completed with exit code 1>"#)] { program.say(line) } }
                check(await until(.seconds(2)) { chat.circles?.kind == .failing } && chat.circles?.count == 3, "copilot: three tests that fail the same are told as failures: \(String(describing: chat.circles))")
            }
            if crew.harness == "copilot" {
                // To ask how an agent gets on is to wait for it.
                await clear()
                func asked() -> Int { calls().count { $0.title == "read_agent" && $0.status == .done } }
                for t in 1 ... 6 {
                    for line in [acpUpdate(#"{"sessionUpdate":"tool_call","toolCallId":"poll-\#(t)","title":"read_agent","kind":"read","status":"pending","rawInput":{"agent_id":"agent-1"}}"#),
                                 acpEnd("poll-\(t)", "Agent is running. agent_id: agent-1, agent_type: general-purpose, status: running, description: Look around, elapsed: \(t * 30)s")] { program.say(line) }
                }
                check(await until { asked() == 6 } && chat.circles == nil && chat.stuck == nil, "copilot: six times asked how an agent gets on is no circle: \(asked()), \(String(describing: chat.circles))")
            }
            if crew.harness == "hermes" {
                // Of an edit that it makes without asking it says only the file, and the same words each time.
                await clear()
                func patches() -> [ChatToolCall] { calls().filter { $0.title.contains("notes.txt") && [.done, .failed].contains($0.status) } }
                func patch(_ t: Int, _ works: Bool) async -> Bool {
                    program.say(acpUpdate(#"{"sessionUpdate":"tool_call","toolCallId":"patch-\#(t)","title":"patch: /p/notes.txt","kind":"edit","locations":[{"path":"/p/notes.txt"}],"content":[{"type":"content","content":{"type":"text","text":"Preparing replace edit for /p/notes.txt. Approval prompt shows the diff."}}]}"#))
                    program.say(works ? acpEnd("patch-\(t)", #"\u2705 patch completed for `/p/notes.txt`\nFiles: `/p/notes.txt`"#, #","kind":"edit""#) : acpFailed("patch-\(t)", "patch failed for /p/notes.txt: no match for old_string"))
                    return await until { patches().count == t }
                }
                var went = true
                for t in 1 ... 6 { went = await patch(t, true) && went }
                check(went && chat.circles == nil && chat.stuck == nil, "hermes: six edits of one file are six edits: \(patches().count), \(String(describing: chat.circles))")
                for (t, works) in [(7, false), (8, false), (9, true), (10, false), (11, false)] { went = await patch(t, works) && went }
                check(went && chat.circles == nil, "hermes: one that works takes back those that failed before: \(String(describing: chat.circles))")
                went = await patch(12, false) && went
                check(went && chat.circles?.kind == .editing && chat.circles?.count == 3 && chat.circles?.file == "notes.txt", "hermes: three that fail in a row are told by the file: \(String(describing: chat.circles))")
            }
            if crew.harness == "qwen" {
                // Three edits of one file in one message, that are all refused, are one try. Three such messages are a circle.
                await clear()
                func failed() -> Int { calls().count { $0.kind == .edit && $0.status == .failed } }
                func refused(_ t: Int) async -> Bool {
                    for line in (1 ... 3).flatMap({ acpEdit("edit-\(t)-\($0)", "\(t) \($0)") }) + (1 ... 3).map({ acpFailed("edit-\(t)-\($0)", "cart.js has been modified since it was read.") }) { program.say(line) }
                    return await until { failed() == t * 3 }
                }
                check(await refused(1) && chat.circles == nil && chat.stuck == nil, "qwen: three edits of one file at once that are refused are one try: \(failed()), \(String(describing: chat.circles))")
                let second = await refused(2), third = await refused(3)
                check(second && third && chat.circles?.kind == .editing && chat.circles?.count == 3 && chat.circles?.file == "cart.js",
                      "qwen: three times such a message is a circle: \(failed()), \(String(describing: chat.circles))")
            }
            chats.close(chat)
            _ = await until { !chats.busy }
        }
    }
    private nonisolated static func acpEdit(_ id: String, _ words: String) -> [String] {
        [acpUpdate(#"{"sessionUpdate":"tool_call","toolCallId":"\#(id)","status":"pending","title":"Edit: cart.js","content":[],"locations":[],"kind":"edit","rawInput":{"file_path":"/p/cart.js","old_string":"old \#(words)","new_string":"new \#(words)"},"_meta":{"toolName":"edit"}}"#)]
    }
    private nonisolated static func acpFailed(_ id: String, _ text: String) -> String {
        acpUpdate(#"{"sessionUpdate":"tool_call_update","toolCallId":"\#(id)","kind":"edit","status":"failed","content":[{"type":"content","content":{"type":"text","text":"\#(text)"}}]}"#)
    }
    /// A step that is another each time, though it comes to the same: also where only its line says what it was.
    private nonisolated static func acpOther(_ t: Int, _ harness: String) -> [String] {
        let input = harness == "hermes" ? "" : #","rawInput":{"command":"cat other-\#(t).js"}"#
        return [acpUpdate(#"{"sessionUpdate":"tool_call","toolCallId":"other-\#(t)","title":"\#(harness == "hermes" ? "terminal: " : "")cat other-\#(t).js","kind":"execute"\#(input)}"#), acpEnd("other-\(t)", "empty")]
    }
}
