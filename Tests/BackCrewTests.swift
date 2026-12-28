import Foundation
import SQLite3
import Synchronization

/// Stop for one agent, and agents that work on in the background (`VibeStop`, `BackCrew`).
extension Tests {
    static func oneAgentStops() async throws {
        try vibeStopAsks()
        backCrewReads()
        agentsInTrouble()
        try await qwenBehind()
        try await qwenStopsAll()
        try await openCodeBehind()
        try await hermesBehind()
        try await openCodeStopsOne()
    }

    /// The hook that Vibe runs before each step: it ends the session that is to end, and no other, whatever else is in the line.
    static func vibeStopAsks() throws {
        let files = FileManager.default, root = files.temporaryDirectory.appendingPathComponent("vibe stop's \(UUID().uuidString.prefix(8))", isDirectory: true)
        defer {
            try? files.setAttributes([.posixPermissions: 0o700], ofItemAtPath: root.path + "/.vibe")
            try? files.removeItem(at: root)
        }
        guard let stop = VibeStop(in: root) else { return check(false, "Vibe's stop: its folder is written") }
        /// As Vibe runs it: by the shell, with the command from the file and the line on its input.
        func answer(_ line: String, after: Bool = true) throws -> String {
            guard after else { return "not asked" }
            let list = try String(contentsOf: root.appendingPathComponent(".vibe/hooks.toml"), encoding: .utf8)
            guard let said = list.split(separator: "\n").first(where: { $0.hasPrefix("command = ") }), let command = try JSONSerialization.jsonObject(with: Data(said.dropFirst(10).utf8), options: .fragmentsAllowed) as? String else { return "no command" }
            let shell = Process(), given = Pipe(), told = Pipe()
            shell.executableURL = URL(fileURLWithPath: "/bin/sh")
            shell.arguments = ["-c", command]
            (shell.standardInput, shell.standardOutput) = (given, told)
            try shell.run()
            try given.fileHandleForWriting.write(contentsOf: Data(line.utf8))
            try given.fileHandleForWriting.close()
            let words = told.fileHandleForReading.readDataToEndOfFile()
            shell.waitUntilExit()
            return String(decoding: words, as: UTF8.self) + (shell.terminationStatus == 0 ? "" : " exit \(shell.terminationStatus)")
        }
        func line(_ session: String, parent: String = "main-1", more: String = "") -> String { #"{"session_id": "\#(session)", "transcript_path": "/x", "cwd": "/p", "parent_session_id": "\#(parent)", "hook_event_name": "pre_llm"\#(more)}"# }
        let before = try answer(line("child-a"))
        check(stop.stop("child-a") && !stop.stop("../child-b") && !stop.stop(""), "Vibe's stop: a session is asked to end, and what is no session's name is refused")
        let denied = try answer(line("child-a")), said = AcpJSON.parse(denied)
        check(before.isEmpty && said?["decision"]?.string == "deny" && said?["reason"]?.string == VibeStop.reason, "Vibe's stop: that one ends, and reads why: \(denied)")
        let others = try [line("child-b"), line("child-ab"), line("main-1"), line("child-b", parent: "child-a"), line("child-b", more: #", "tool_input": {"session_id": "child-a"}"#), "{}", "", #"{"session_id": "../stopped/child-a"}"#].map { try answer($0) }
        check(others.allSatisfy(\.isEmpty), "Vibe's stop: no other session ends, nor one that a tool only names: \(others)")
        stop.forget("child-a")
        check(try answer(line("child-a")).isEmpty, "Vibe's stop: once it has ended it may be sent on again")
        let mode = { (path: String) in ((try? files.attributesOfItem(atPath: root.path + path))?[.posixPermissions] as? Int) ?? 0 }
        check(mode("/.vibe") == 0o500 && mode("/.vibe/hooks.toml") == 0o400 && mode("/stop.sh") == 0o500, "Vibe's stop: what an agent might edit there is closed")
        let again = try answer(line("child-c"), after: VibeStop(in: root)?.stop("child-c") == true)
        check(again.contains("deny"), "Vibe's stop: the next chat finds the folder and leaves it as it is")
    }

    /// An agent whose commands fail one after another says so on its row, by Vibe's journal and by the steps that a chat has itself.
    static func agentsInTrouble() {
        func effect(_ id: Int, _ tool: String, _ state: String) -> String {
            #"{"op":"replace_entry","entry":{"id":"effect-\#(id)","type":"effect","createdAt":1798360262859,"detail":{"toolName":"\#(tool)","input":{"command":"git log"}},"state":\#(state)}}"#
        }
        let went = #"{"decision":"execute","display":{"success":true},"status":"completed"}"#, refused = #"{"decision":"skip","display":{"success":false}}"#, fell = #"{"status":"failed"}"#, runs = #"{"outputText":"","status":"running"}"#
        func fails(_ steps: [String]) -> Int { VibeCrew.read(Data(VibeRecords.record(steps).utf8)).fails }
        let bash = "file_system.bash", read = "file_system.read_file"
        check(fails([effect(1, bash, refused), effect(2, read, went), effect(3, "process.start", fell), effect(4, bash, runs), effect(4, bash, refused), effect(5, bash, runs)]) == 3
              && fails([effect(1, bash, refused), effect(2, bash, refused), effect(3, bash, went), effect(4, bash, fell)]) == 1 && fails([effect(1, read, fell), effect(2, read, fell)]) == 0,
              "Agents in trouble: Vibe's commands that were refused or failed count up to the newest, and files read in between don't end that")
        func call(_ status: ChatToolCall.Status, _ kind: ChatToolCall.Kind = .execute) -> ChatToolCall { var call = ChatToolCall(name: "Bash", kind: kind, title: "git log"); call.status = status; return call }
        check(ChatAgents.fails([call(.done), call(.failed), call(.done, .read), call(.failed), call(.failed), call(.running)]) == 3 && ChatAgents.fails([call(.failed), call(.done)]) == 0 && ChatAgents.fails([]) == 0,
              "Agents in trouble: so do those that a chat has as steps")
        func words(_ fails: Int, _ state: ChatAgent.State = .working, halts: Bool = false) -> String? { ChatAgentWords.trouble(ChatAgent(id: "a", call: "a", task: "Look", state: state, halts: halts, fails: fails)) }
        check(words(2) == nil && words(4) == "its last 4 commands failed" && words(4, .done) == nil && words(4, halts: true) == nil, "Agents in trouble: from the third on, while it is at it")
    }

    static func backCrewReads() {
        func id(_ harness: String, _ update: String, _ text: String? = nil) -> String? { AcpJSON.parse(update).flatMap { BackCrew.id(harness, $0, call: "c1", text: text) } }
        check(id("qwen", #"{"_meta":{"toolName":"agent"},"rawOutput":{"type":"task_execution","status":"background"}}"#, "Background agent launched successfully.\ntask_id: general-purpose-c1 (internal ID)") == "general-purpose-c1"
              && id("qwen", #"{"_meta":{"toolName":"agent"},"rawOutput":{"status":"completed"}}"#, "Done") == nil && id("qwen", #"{"_meta":{"toolName":"run_shell_command"},"rawOutput":{"status":"background"}}"#, "task_id: x") == nil,
              "Agents behind: Qwen Code says of one that it goes on, and a command that does is none")
        func sets(_ title: String) -> String? { AcpHarness.delegated(.object(["title": .string(title)]), "hermes") }
        check(sets("delegate_task: 2 tasks: Look | Test") == "2 tasks: Look | Test" && sets("delegate_task: stop the clock in cart.ts") == "stop the clock in cart.ts" && sets("delegate_task: stop sa-0-a2db8145") == nil && sets("delegate_task: list") == nil && sets("terminal: ls") == nil,
              "Agents behind: Hermes Agent's tool that starts agents also stops and lists them, which starts none")
        check(id("opencode", #"{"rawOutput":{"metadata":{"sessionID":"ses_d42634cadffet13YoF1PLK4hOq","status":"running"}}}"#) == "ses_d42634cadffet13YoF1PLK4hOq" && id("opencode", #"{"rawOutput":{"metadata":{"sessionID":"ses_d42634cadffet13YoF1PLK4hOq","status":"completed"}}}"#) == nil,
              "Agents behind: OpenCode 2 says the session of one that goes on")
        check(id("hermes", "{}", #"{"status": "dispatched", "mode": "background", "count": 2, "delegation_id": "deleg_1f2aeda1"}"#) == "deleg_1f2aeda1" && id("hermes", "{}", #"{"status": "completed"}"#) == nil && id("hermes", "{}", "Done") == nil && id("goose", "{}", #"{"status": "dispatched", "mode": "background", "delegation_id": "d"}"#) == nil,
              "Agents behind: Hermes Agent says the delegation")
        let list = #"{"tasks":[{"kind":"agent","id":"g-c1","toolUseId":"c1","status":"running","recentActivities":[{"name":"read_file","description":"cart.ts"},{"name":"run_shell_command","description":"npm test"}]},{"kind":"shell","id":"s","toolUseId":"c2","status":"running"},{"kind":"agent","id":"g-c3","toolUseId":"c3","status":"cancelled"},{"kind":"agent","id":"g-c4","toolUseId":"c4","status":"what"}]}"#
        let tasks = AcpJSON.parse(list).map(BackCrew.tasks) ?? []
        check(tasks.map(\.call) == ["c1", "c3"] && tasks.map(\.word) == [.init(id: "g-c1", state: .working, step: .init(name: "run_shell_command", title: "npm test")), .init(id: "g-c3", state: .stopped)],
              "Agents behind: of Qwen Code's list the agents count, each with its newest step: \(tasks)")
        var crew = BackCrew()
        _ = crew.began("c1", as: "one", task: "Look")
        check(crew.began("c1", as: "one", task: "Look") == nil && crew.halt("c1")?.halts == true && crew.ended("c1", .failed)?.state == .stopped && crew.ended("c1", .done) == nil && crew.working.isEmpty,
              "Agents behind: one that the person stopped reads Stopped, however it ends")
    }

    private static func makeDatabase(_ url: URL, _ statement: String) throws {
        var database: OpaquePointer?
        defer { sqlite3_close(database) }
        guard sqlite3_open(url.path, &database) == SQLITE_OK, sqlite3_exec(database, statement, nil, nil, nil) == SQLITE_OK else { throw ChatEngineError.refused(String(cString: sqlite3_errmsg(database))) }
    }
    nonisolated private static func agents(_ chat: ChatTranscript) -> [String] { chat.agents.all.map { "\($0.task) \($0.state)\($0.halts ? " halts" : "")\($0.stops ? " stops" : "") \($0.step ?? "-")" } }
    nonisolated private static func statuses(_ chat: ChatTranscript) -> [String] { chat.turns.flatMap(\.items).compactMap { if case .tool(let call) = $0.content, $0.parent == nil { "\(call.status)" } else { nil } } }

    /// Two agents of Qwen Code's in the background: the turn waits for them, each has what it does and a Stop of its own, one is stopped, and the
    /// reply that goes on from the other ends the turn.
    static func qwenBehind() async throws {
        let state = Mutex(["c1": "running", "c2": "running"])
        let program = MadeProgram.acp(AcpScript.asking("qwen")) { program, method, said in
            switch method {
            case "session/prompt":
                for call in ["c1", "c2"] {
                    program.update(#"{"sessionUpdate":"tool_call","toolCallId":"\#(call)","title":"Agent: Look at \#(call)","kind":"other","status":"in_progress","rawInput":{"description":"Look at \#(call)","prompt":"Look","subagent_type":"general-purpose"},"_meta":{"toolName":"agent"}}"#)
                    program.update(#"{"sessionUpdate":"tool_call_update","toolCallId":"\#(call)","status":"completed","content":[{"type":"content","content":{"type":"text","text":"Background agent launched successfully.\ntask_id: g-\#(call) (internal)"}}],"rawOutput":{"status":"background"},"_meta":{"toolName":"agent"}}"#)
                }
                program.words("They are at it.")
                program.reply(said, #"{"stopReason":"end_turn"}"#)
            case "qwen/status/session/tasks":
                let tasks = state.withLock { $0 }.sorted { $0.key < $1.key }.map { #"{"kind":"agent","id":"g-\#($0.key)","toolUseId":"\#($0.key)","status":"\#($0.value)","recentActivities":[{"name":"read_file","description":"\#($0.key).ts"}]}"# }
                program.reply(said, #"{"tasks":[\#(tasks.joined(separator: ","))]}"#)
            case "qwen/control/session/task/cancel":
                if said["params"]?["taskKind"]?.string == "agent", let id = said["params"]?["taskId"]?.string { state.withLock { $0[String(id.dropFirst(2))] = "cancelled" } }
                program.reply(said, #"{"cancelled":true,"status":"cancelled"}"#)
            default: return false
            }
            return true
        }
        let engine = AcpEngine(harness: "qwen") { _, _ in program.agent }, watch = AcpWatch(engine)
        try await engine.start(ChatStart(folder: "/p", model: "demo-model", permission: .ask))
        try await engine.send(ChatUserMessage(text: "Use agents"))
        let works = await watch.wait { agents($0).count(where: { $0.contains("Reading") }) == 2 }
        check(works.turns.count == 1 && works.turns.last?.stop == nil && works.session.status == .working && works.crew?.words == "2 agents at work" && agents(works) == ["Look at c1 working stops Reading c1.ts", "Look at c2 working stops Reading c2.ts"],
              "Agents behind: Qwen Code's two work on, and the turn with them: \(agents(works)) \(works.crew?.words ?? "-")")
        let gone = await engine.end(command: "c1")
        let one = await watch.wait { agents($0).first?.contains("stopped") == true }
        check(gone && one.turns.last?.stop == nil && one.crew?.words == "1 agent at work" && statuses(one) == ["cancelled", "running"] && agents(one).last == "Look at c2 working stops Reading c2.ts",
              "Agents behind: one is stopped, and the other works on: \(agents(one)) \(statuses(one))")
        // The other is through, and Qwen Code goes on from what it said.
        state.withLock { $0["c2"] = "completed" }
        program.update(#"{"sessionUpdate":"agent_message_chunk","content":{"type":"text","text":"Background agent \"Look at c2\" completed."},"_meta":{"source":"background_task_completed","backgroundTask":{"taskId":"g-c2","status":"completed","kind":"agent","toolUseId":"c2"}}}"#)
        program.say(#"{"jsonrpc":"2.0","id":5,"method":"_qwencode/start_turn","params":{"sessionId":"ses_1","source":"background_notification","turnId":"t2"}}"#)
        try await Task.sleep(for: .milliseconds(2600))
        let reads = watch.chat
        program.words("The cart is fine.")
        program.say(#"{"jsonrpc":"2.0","method":"_qwencode/end_turn","params":{"sessionId":"ses_1","reason":"end_turn","turnId":"t2"}}"#)
        let over = await watch.wait { $0.turns.last?.stop != nil }
        check(reads.turns.last?.stop == nil && over.turns.count == 1 && over.turns.last?.stop == .endTurn && statuses(over) == ["cancelled", "done"] && over.acpNotices.isEmpty,
              "Agents behind: the model reads for long, and the turn ends once it has gone on: \(over.turns.map(\.stop)) \(statuses(over)) \(over.acpNotices.map(\.text))")
        await engine.stop()
    }

    /// Stop while agents are in the background: Qwen Code would go on with them, so its program is started again on the conversation.
    static func qwenStopsAll() async throws {
        let made = Mutex<[MadeProgram]>([])
        @Sendable func program() -> MadeProgram {
            let one = MadeProgram.acp(AcpScript.asking("qwen")) { program, method, said in
                guard method == "session/prompt" else {
                    if method == "qwen/status/session/tasks" { program.reply(said, #"{"tasks":[{"kind":"agent","id":"g-c1","toolUseId":"c1","status":"running"}]}"#); return true }
                    return false
                }
                program.update(#"{"sessionUpdate":"tool_call","toolCallId":"c1","title":"Agent: Look","kind":"other","status":"in_progress","rawInput":{"description":"Look","prompt":"Look","subagent_type":"general-purpose"},"_meta":{"toolName":"agent"}}"#)
                program.update(#"{"sessionUpdate":"tool_call_update","toolCallId":"c1","status":"completed","rawOutput":{"status":"background"},"_meta":{"toolName":"agent"}}"#)
                program.reply(said, #"{"stopReason":"end_turn"}"#)
                return true
            }
            made.withLock { $0.append(one) }
            return one
        }
        let engine = AcpEngine(harness: "qwen", grace: .milliseconds(400)) { _, _ in program().agent }, watch = AcpWatch(engine)
        try await engine.start(ChatStart(folder: "/p", model: "demo-model", permission: .ask))
        try await engine.send(ChatUserMessage(text: "Use an agent"))
        await watch.wait { $0.crew != nil }
        await engine.interrupt()
        let over = await watch.wait { $0.turns.last?.stop != nil }, programs = made.withLock { $0 }
        check(over.turns.last?.stop == .cancelled && programs.count == 2 && programs[0].stops == 1 && programs[1].methods.contains("session/load") && agents(over) == ["Look stopped -"] && statuses(over) == ["cancelled"],
              "Agents behind: Stop ends them with their program, which starts again: \(over.turns.map(\.stop)) \(programs.map(\.methods)) \(agents(over))")
        await engine.stop()
    }

    /// Hermes Agent's agents work on in its gateway: they have a row, the turn waits for them, and a Stop says that they go on.
    static func hermesBehind() async throws {
        let program = MadeProgram.acp(AcpScript.asking("hermes")) { program, method, said in
            guard method == "session/prompt" else { return false }
            program.update(#"{"sessionUpdate":"tool_call","toolCallId":"c1","kind":"execute","title":"delegate_task: 2 tasks: Look at the cart | Run the tests","locations":[],"content":[{"type":"content","content":{"type":"text","text":"Delegating 2 tasks"}}]}"#)
            program.update(#"{"sessionUpdate":"tool_call_update","toolCallId":"c1","kind":"execute","status":"completed","content":[{"type":"content","content":{"type":"text","text":"{\"status\": \"dispatched\", \"mode\": \"background\", \"delegation_id\": \"deleg_41d5ac28\"}"}}]}"#)
            program.reply(said, #"{"stopReason":"end_turn"}"#)
            return true
        }
        let engine = AcpEngine(harness: "hermes", databases: { [] }) { _, _ in program.agent }, watch = AcpWatch(engine)
        try await engine.start(ChatStart(folder: "/p", model: "demo-model", permission: .ask))
        try await engine.send(ChatUserMessage(text: "Use agents"))
        let works = await watch.wait { $0.crew != nil }
        check(works.turns.last?.stop == nil && agents(works) == ["2 tasks: Look at the cart | Run the tests working -"] && works.turns.flatMap(\.items).contains(where: ChatAgentWords.starts), "Agents behind: Hermes Agent's have a row, and no Stop of their own: \(agents(works)) \(works.crew?.words ?? "-")")
        await engine.interrupt()
        let over = await watch.wait { $0.turns.last?.stop != nil }
        let says = over.turns.flatMap(\.items).contains { if case .notice(let note) = $0.content { note.text == BackCrew.hermesStays } else { false } }
        check(over.turns.last?.stop == .cancelled && agents(over) == ["2 tasks: Look at the cart | Run the tests left -"] && says && program.stops == 0, "Agents behind: a Stop there says that they work on, and leaves the program: \(agents(over)) \(says)")
        await engine.stop()
    }

    /// An agent of OpenCode 2's: what it does goes under its row, its record says when it is through, and Stop closes its session.
    static func openCodeBehind() async throws {
        let child = "ses_d42634cadffet13YoF1PLK4hOq", url = FileManager.default.temporaryDirectory.appendingPathComponent("behind-\(UUID().uuidString).db")
        defer { try? FileManager.default.removeItem(at: url) }
        try makeDatabase(url, "CREATE TABLE session_message (id TEXT, session_id TEXT, type TEXT, seq INTEGER, time_created INTEGER, time_updated INTEGER, data TEXT);")
        func row(_ session: String, _ seq: Int, _ type: String, _ data: String) throws { try makeDatabase(url, "INSERT INTO session_message VALUES ('m\(seq)', '\(session)', '\(type)', \(seq), 1, 1, '\(data)');") }
        let main = "ses_d42634d1dffezRM74dfRgeW1fE"
        let program = MadeProgram { program, line in
            guard let said = AcpJSON.parse(line) else { return }
            switch said["method"]?.string {
            case "initialize"?: program.reply(said, #"{"protocolVersion":1,"agentCapabilities":{"loadSession":true}}"#)
            case "session/new"?: program.reply(said, #"{"sessionId":"\#(main)",\#(AcpScript.asking("opencode"))}"#)
            case "session/prompt"?:
                program.update(#"{"sessionUpdate":"tool_call","toolCallId":"c1","name":"subagent","title":"subagent","kind":"think","status":"in_progress","rawInput":{"agent":"general","description":"Look at the cart","prompt":"Look"}}"#, in: main)
                program.update(#"{"sessionUpdate":"tool_call_update","toolCallId":"c1","status":"completed","content":[{"type":"content","content":{"type":"text","text":"The subagent is working in the background"}}],"rawOutput":{"metadata":{"sessionID":"\#(child)","status":"running"}}}"#, in: main)
                program.update(#"{"sessionUpdate":"tool_call","toolCallId":"\#(child):c2","name":"shell","title":"Look at the cart: npm test","kind":"execute","status":"in_progress","rawInput":{"command":"npm test"},"_meta":{"opencode/child-session":{"id":"\#(child)","parentID":"\#(main)","depth":1,"title":"Look at the cart"}}}"#, in: main)
                program.reply(said, #"{"stopReason":"end_turn"}"#)
            default: if said["id"] != nil, said["method"] != nil { program.reply(said, "{}") }
            }
        }
        let engine = AcpEngine(harness: "opencode", databases: { [url] }) { _, _ in program.agent }, watch = AcpWatch(engine)
        try await engine.start(ChatStart(folder: "/p", model: "demo-model", permission: .ask))
        try await engine.send(ChatUserMessage(text: "Use an agent"))
        let works = await watch.wait { agents($0).first?.contains("npm test") == true }
        let nested = works.turns.flatMap(\.items).first { if case .tool(let call) = $0.content { call.title == "npm test" } else { false } }
        check(works.turns.last?.stop == nil && works.crew?.words == "1 agent at work" && agents(works) == ["Look at the cart working stops Running npm test"] && nested?.parent == "c1",
              "Agents behind: OpenCode 2's works on, with its steps under it: \(agents(works)) \(nested?.parent ?? "-")")
        let stopping = Task { await engine.end(command: "c1") }
        await watch.wait { agents($0).first?.contains("halts") == true }
        _ = await stopping.isCancelled
        try await Task.sleep(for: .milliseconds(300))
        let asked = program.log.compactMap { AcpJSON.parse($0) }.filter { ["session/resume", "session/cancel", "session/close"].contains($0["method"]?.string ?? "") }.map { ($0["method"]?.string ?? "") + " " + ($0["params"]?["sessionId"]?.string ?? "") }
        try row(main, 28, "synthetic", #"{"metadata":{"source":"subagent","childID":"\#(child)","state":"cancelled"}}"#)
        try row(main, 35, "idle", #"{"outcome":"succeeded"}"#)
        let gone = await stopping.value, over = await watch.wait { $0.turns.last?.stop != nil }
        check(gone && asked == ["session/close " + child] && over.turns.last?.stop == .endTurn && agents(over) == ["Look at the cart stopped -"],
              "Agents behind: Stop closes its session alone, and the turn ends: \(asked) \(agents(over)) \(over.turns.map(\.stop))")
        await engine.stop()
    }

    /// OpenCode 1 waits for its agents by their calls: one that the person stopped comes back as one that failed, and reads Stopped.
    static func openCodeStopsOne() async throws {
        let main = "ses_d42634d1dffezRM74dfRgeW1fE"
        let program = MadeProgram { program, line in
            guard let said = AcpJSON.parse(line) else { return }
            switch said["method"]?.string {
            case "initialize"?: program.reply(said, #"{"protocolVersion":1,"agentCapabilities":{"loadSession":true}}"#)
            case "session/new"?: program.reply(said, #"{"sessionId":"\#(main)",\#(AcpScript.asking("opencode"))}"#)
            case "session/prompt"?:
                for call in ["c1", "c2"] { program.update(#"{"sessionUpdate":"tool_call","toolCallId":"\#(call)","name":"task","title":"task","kind":"think","status":"in_progress","rawInput":{"description":"Look at \#(call)","prompt":"Look","subagent_type":"general"}}"#, in: main) }
            default: if said["id"] != nil, said["method"] != nil { program.reply(said, "{}") }
            }
        }
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("one-\(UUID().uuidString).db")
        defer { try? FileManager.default.removeItem(at: url) }
        try makeDatabase(url, "CREATE TABLE part (id TEXT, session_id TEXT, time_created INTEGER, time_updated INTEGER, data TEXT);")
        for (call, child) in [("c1", "ses_d42634cadffet13YoF1PLK4hOq"), ("c2", "ses_d42634cbbffet13YoF1PLK4hOr")] {
            try makeDatabase(url, #"INSERT INTO part VALUES ('p\#(call)', '\#(main)', 1, 1, '{"type":"tool","callID":"\#(call)","tool":"task","state":{"status":"running","metadata":{"sessionId":"\#(child)"}}}');"#)
        }
        let engine = AcpEngine(harness: "opencode", databases: { [url] }) { _, _ in program.agent }, watch = AcpWatch(engine)
        try await engine.start(ChatStart(folder: "/p", model: "demo-model", permission: .ask))
        try await engine.send(ChatUserMessage(text: "Use agents"))
        await watch.wait { agents($0).count(where: { $0.contains(" stops") }) == 2 }
        let stopping = Task { await engine.end(command: "c1") }
        await watch.wait { agents($0).first?.contains("halts") == true }
        try await Task.sleep(for: .milliseconds(200))
        program.update(#"{"sessionUpdate":"tool_call_update","toolCallId":"c1","status":"failed","title":"task","content":[{"type":"content","content":{"type":"text","text":"Task cancelled"}}],"rawOutput":{"error":"Task cancelled"}}"#, in: main)
        let gone = await stopping.value, one = await watch.wait { agents($0).first?.contains("stopped") == true }
        check(gone && program.methods.filter { $0 == "session/cancel" }.count == 1 && statuses(one) == ["cancelled", "running"] && one.turns.last?.stop == nil && agents(one).last?.contains("working stops") == true,
              "One agent: OpenCode 1's ends by its session, and the other works on: \(agents(one)) \(statuses(one))")
        await engine.stop()
    }
}
