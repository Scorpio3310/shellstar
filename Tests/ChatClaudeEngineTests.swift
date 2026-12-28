import Foundation
import Synchronization

/// The project the fixtures were written in.
private let project = "/Users/person/project"
private let small = "qwen3-q8:0.6b"

/// The lines of a fixture as Claude Code writes them, the ones that are not JSON too.
private func lines(_ name: String, in folder: String = "Tests/Fixtures/claude-stream") throws -> [String] {
    try String(contentsOfFile: "\(folder)/\(name).jsonl", encoding: .utf8)
        .split(separator: "\n", omittingEmptySubsequences: false).map(String.init).filter { !$0.isEmpty }
}

/// Claude Code as the checks play it: the lines they give it, when they give them, and all that the engine writes.
private final class ClaudeScript: Sendable {
    let output: AsyncStream<ChatPipe.Output>
    private let continuation: AsyncStream<ChatPipe.Output>.Continuation
    private let state = Mutex(State())
    private struct State {
        var written: [Data] = []
        var words: [String] = []
        var starts: [ChatStart] = []
        var signals = 0
        var ended = false
    }

    init() { (output, continuation) = AsyncStream.makeStream(of: ChatPipe.Output.self) }

    /// What the engine starts: this script, as if it were the program.
    func connect(_ start: ChatStart, _ words: [String]) -> ClaudeStreamLink {
        state.withLock { $0.starts.append(start); $0.words = words }
        return ClaudeStreamLink(
            output: output,
            send: { [self] message in
                state.withLock { state in
                    guard !state.ended else { return false }
                    state.written.append(message)
                    return true
                }
            },
            interrupt: { [self] in
                state.withLock { state in
                    guard !state.ended else { return false }
                    state.signals += 1
                    return true
                }
            },
            stop: { [self] in end(128 + SIGHUP) })
    }

    func play(_ lines: some Sequence<String>) {
        for line in lines where !line.isEmpty { continuation.yield(.line(Data(line.utf8))) }
    }
    func complain(_ lines: [String]) { for line in lines { continuation.yield(.errorLine(line)) } }
    func overlong(_ length: Int) { continuation.yield(.overlong(length)) }
    func end(_ status: Int32) {
        let first = state.withLock { state in
            defer { state.ended = true }
            return !state.ended
        }
        guard first else { return }
        continuation.yield(.ended(status))
        continuation.finish()
    }

    var raw: [Data] { state.withLock { $0.written } }
    var written: [ClaudeStreamJSON] { raw.compactMap { ClaudeStreamJSON.parse(String(decoding: $0, as: UTF8.self)) } }
    var words: [String] { state.withLock { $0.words } }
    var starts: [ChatStart] { state.withLock { $0.starts } }
    var signals: Int { state.withLock { $0.signals } }

    /// The newest control request of the engine's with this subtype: its id and the request.
    func request(_ subtype: String) -> (id: String, request: ClaudeStreamJSON)? {
        written.last { $0["type"]?.string == "control_request" && $0["request"]?["subtype"]?.string == subtype }
            .map { ($0["request_id"]?.string ?? "", $0["request"] ?? .null) }
    }
    /// The ids of all of them, in the order they came.
    func ids(_ subtype: String) -> [String] {
        written.filter { $0["type"]?.string == "control_request" && $0["request"]?["subtype"]?.string == subtype }.compactMap { $0["request_id"]?.string }
    }
    /// The engine's answer to Claude Code's request of this id: its `response`.
    func answer(to id: String) -> ClaudeStreamJSON? {
        written.last { $0["type"]?.string == "control_response" && $0["response"]?["request_id"]?.string == id }?["response"]
    }
    /// Answers a request of the engine's as Claude Code does.
    func respond(_ id: String, error: String? = nil, with answer: String = "{}") {
        if let error {
            play([#"{"type":"control_response","response":{"subtype":"error","request_id":"\#(id)","error":"\#(error)"}}"#])
        } else {
            play([#"{"type":"control_response","response":{"subtype":"success","request_id":"\#(id)","response":\#(answer)}}"#])
        }
    }
    /// Waits until the engine has written what `enough` asks for, or `limit` has passed.
    @discardableResult func wait(_ limit: Duration = .seconds(5), until enough: @Sendable ([ClaudeStreamJSON]) -> Bool) async -> Bool {
        let clock = ContinuousClock(), end = clock.now + limit
        while clock.now < end {
            if enough(written) { return true }
            try? await Task.sleep(for: .milliseconds(2))
        }
        return enough(written)
    }
}

/// What an engine says, as it comes, and the transcript it adds up to, for the checks to wait on.
private final class ClaudeEngineLog: Sendable {
    private struct State {
        var chat: ChatTranscript
        var events: [ChatEvent] = []
        var done = false
    }
    private let state: Mutex<State>

    init(_ engine: some ChatEngine, folder: String = project) {
        state = Mutex(State(chat: ChatTranscript(session: ChatSession(harness: engine.harness, folder: folder, model: "", permission: .ask))))
        Task.detached { [self] in
            for await event in engine.events {
                state.withLock { state in
                    state.chat.apply(event)
                    state.events.append(event)
                }
            }
            state.withLock { $0.done = true }
        }
    }

    var chat: ChatTranscript { state.withLock { $0.chat } }
    var events: [ChatEvent] { state.withLock { $0.events } }
    var done: Bool { state.withLock { $0.done } }

    /// Waits until `enough` holds of the transcript, the events have ended, or `limit` has passed. Whether it holds.
    @discardableResult func wait(_ limit: Duration = .seconds(5), until enough: @Sendable (ChatTranscript) -> Bool) async -> Bool {
        let clock = ContinuousClock(), end = clock.now + limit
        while clock.now < end {
            if enough(chat) { return true }
            if done { return enough(chat) }
            try? await Task.sleep(for: .milliseconds(2))
        }
        return enough(chat)
    }
    /// The transcript once the engine's events have ended.
    func finished(_ limit: Duration = .seconds(10)) async -> ChatTranscript {
        _ = await wait(limit) { _ in false }
        return chat
    }

    func deltas(_ id: String) -> [String] {
        events.compactMap { if case .textDelta(id, let text) = $0 { text } else { nil } }
    }
    /// The titles a tool call had, in order.
    func titles(_ id: String) -> [String] {
        events.compactMap { event in
            switch event {
            case .toolStarted(id, _, _, let title): title
            case .toolUpdated(id, let update): update.title
            default: nil
            }
        }
    }
    func statuses(_ id: String) -> [ChatToolCall.Status] {
        events.compactMap { if case .toolUpdated(id, let update) = $0 { update.status } else { nil } }
    }
}

private extension ChatTranscript {
    var items: [ChatItem] { turns.flatMap(\.items) }
    func tool(_ id: String) -> ChatToolCall? { if case .tool(let call)? = item(id)?.content { call } else { nil } }
    var texts: [String] { items.compactMap { if case .assistant(let text) = $0.content { text.text } else { nil } } }
    var thoughts: [ChatThinking] { items.compactMap { if case .thinking(let thought) = $0.content { thought } else { nil } } }
    var notices: [ChatNote] { items.compactMap { if case .notice(let note) = $0.content { note } else { nil } } }
    var users: [ChatUserMessage] { items.compactMap { if case .user(let message) = $0.content { message } else { nil } } }
    var calls: [ChatToolCall] { items.compactMap { if case .tool(let call) = $0.content { call } else { nil } } }
}

/// An engine on a script of Claude Code, started for a chat in the fixtures' project, with the log of what it says.
private func scripted(_ permission: ChatPermission = .ask, model: String = small, resume: String? = nil,
                      patience: Duration = .seconds(5), grace: Duration = .seconds(5)) async throws -> (ClaudeStreamEngine, ClaudeScript, ClaudeEngineLog) {
    let script = ClaudeScript()
    let engine = ClaudeStreamEngine(patience: patience, grace: grace) { start, words in script.connect(start, words) }
    let log = ClaudeEngineLog(engine)
    try await engine.start(ChatStart(folder: project, model: model, permission: permission, resume: resume))
    return (engine, script, log)
}

/// A can_use_tool request of Claude Code's.
private func asking(_ id: String, tool: String, input: String, call: String, suggestions: String = "[]") -> String {
    #"{"type":"control_request","request_id":"\#(id)","request":{"subtype":"can_use_tool","tool_name":"\#(tool)","input":\#(input),"permission_suggestions":\#(suggestions),"tool_use_id":"\#(call)"}}"#
}

extension Tests {
    static func chatClaudeEngine() async throws {
        chatClaudeTools()
        try await chatClaudeStarts()
        try await chatClaudeReplays()
        try await chatClaudeRecordings()
        try await chatClaudeApprovals()
        try await chatClaudeQuestions()
        try await chatClaudeSending()
        try await chatClaudeInterrupts()
        try await chatClaudeControls()
        try await chatClaudeUltracode()
        try await chatClaudeOdd()
        try await chatClaudeLaunch()
        try await chatClaudePlansAndRewinds()
        try await chatClaudeHalves()
        try await chatClaudeStops()
        try await chatClaudeWrites()
        try await chatClaudeSlowRewind()
        try await chatClaudeLeftWaiting()
        try chatClaudeAllowed()
    }

    /// Claude Code's first line in a session, with what it can do.
    private static func begins(_ capabilities: String...) -> String {
        #"{"type":"system","subtype":"init","cwd":"/Users/person/project","session_id":"s","tools":[],"model":"x","permissionMode":"default","capabilities":[\#(capabilities.map { "\"\($0)\"" }.joined(separator: ","))]}"#
    }

    /// The card of a file that is written says whether it is new: Claude Code asks with the same words for one that is there.
    static func chatClaudeWrites() async throws {
        let folder = fm.temporaryDirectory.appendingPathComponent("claude-writes-" + UUID().uuidString)
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: folder) }
        try "before\n".write(to: folder.appendingPathComponent("there.txt"), atomically: true, encoding: .utf8)
        try fm.createSymbolicLink(atPath: folder.path + "/leads-nowhere.txt", withDestinationPath: folder.path + "/gone/x.txt")
        let (engine, script, log) = try await scripted()
        for (index, file) in ["new.txt", "there.txt", "leads-nowhere.txt"].enumerated() {
            let input = #"{"file_path":"\#(folder.path)/\#(file)","content":"one\ntwo\n"}"#
            script.play([#"{"type":"assistant","message":{"id":"m\#(index)","role":"assistant","content":[{"type":"tool_use","id":"w\#(index)","name":"Write","input":\#(input)}]}}"#,
                         asking("r\(index)", tool: "Write", input: input, call: "w\(index)")])
        }
        check(await log.wait { $0.items.count { if case .approval = $0.content { true } else { false } } == 3 }, "Claude Code asks about each")
        let calls = (0 ..< 3).map { log.chat.tool("w\($0)") }, notes = calls.map { ChatToolWords.circumstances($0, harness: "claude", folder: folder.path) }
        check(calls.map { $0?.diffs.first?.created } == [true, false, false] && notes == [nil, "Writes the whole file, over what it holds now.", "Writes the whole file, over what it holds now."]
              && calls[0].map(ChatToolWords.verb) == "Add" && calls[1].map(ChatToolWords.verb) == "Edit", "Only a file that was not there is new, and nothing is said to be written over: \(notes)")
        await engine.stop()
    }

    /// Stop is for all the person sent, and holds when Claude Code says yes to it and goes on.
    static func chatClaudeStops() async throws {
        let (engine, script, log) = try await scripted()
        script.play([begins("interrupt_receipt_v1", "interrupt_cancel_queued_v1")])
        check(await log.wait { $0.session.model == "x" }, "Claude Code says what it can do")
        try await engine.send(ChatUserMessage(text: "Build it"))
        let first = script.written.last?["uuid"]?.string ?? ""
        script.play([#"{"type":"user","message":{"role":"user","content":"Build it"},"parent_tool_use_id":null,"uuid":"\#(first)","isReplay":true}"#, calling("t1", "make")])
        check(await log.wait { $0.tool("t1") != nil }, "A turn runs")
        check(try await engine.steer(ChatUserMessage(text: "And deploy it")), "A message goes into it")
        let second = script.written.last?["uuid"]?.string ?? ""
        await engine.interrupt()
        let request = script.request("interrupt")
        check(request?.request == .object(["subtype": .string("interrupt"), "cancel_queued": .bool(true)]),
              "Stop takes back the messages Claude Code has not read, where it can: \(String(describing: request?.request))")
        script.play([#"{"type":"control_response","response":{"subtype":"success","request_id":"\#(request?.id ?? "")","response":{"still_queued":[],"cancelled":["\#(second)"]}}}"#,
                     #"{"type":"result","subtype":"error_during_execution","is_error":true,"session_id":"s","uuid":"r1"}"#])
        check(await log.wait { $0.turns.last?.stop == .cancelled }
              && log.chat.notices.map(\.text) == ["Stopped before Claude Code read “And deploy it”. Send it again if you still want it."]
              && log.chat.turns.count == 1,
              "The person reads which message did not arrive: \(log.chat.notices.map(\.text))")
        await engine.stop()

        // Said yes, and the turn runs on: Ctrl+C. A turn that ends in time gets none.
        for ends in [false, true] {
            let (engine, script, log) = try await scripted(grace: .milliseconds(100))
            script.play([begins()])
            try await engine.send(ChatUserMessage(text: "Go"))
            check(await log.wait { $0.openTurn != nil }, "A turn runs")
            await engine.interrupt()
            script.respond(script.request("interrupt")?.id ?? "")
            if ends {
                script.play([#"{"type":"result","subtype":"error_during_execution","is_error":true,"session_id":"s","uuid":"r1"}"#])
                _ = await log.wait { $0.turns.last?.stop == .cancelled }
                try await engine.send(ChatUserMessage(text: "Something else"))
                try? await Task.sleep(for: .milliseconds(600))
                check(script.signals == 0, "A turn that ended after Stop gets no Ctrl+C, nor does the next one")
            } else {
                check(await script.wait { _ in script.signals == 1 }, "A turn that runs on after Claude Code took the interrupt is stopped with Ctrl+C")
            }
            await engine.stop()
        }
    }

    /// Putting many files back can take long: it is waited for longer than any other request, and without an answer the
    /// person reads that nobody knows whether the files went back.
    static func chatClaudeSlowRewind() async throws {
        let (engine, script, _) = try await scripted(patience: .milliseconds(150))
        let clock = ContinuousClock(), began = clock.now
        let slow = Task { try await engine.rewind(before: "u-1", turn: "t-1", files: true) }
        check(await script.wait { _ in script.request("rewind_files") != nil }, "The files are asked back")
        do { try await slow.value; check(false, "Files that nobody said went back are an error") } catch {
            check(error as? ChatEngineError == .refused("Claude Code did not say whether the files went back. Look at them before you go on.")
                  && clock.now - began >= .milliseconds(1000) && script.request("rewind_conversation") == nil,
                  "Files that nobody said went back are said so, after a longer wait, and the conversation stays")
        }
        await engine.stop()
    }

    /// What waits for the person as a turn ends: a call of the turn's own is answered with no, and a subagent that works on
    /// in the background asks again.
    static func chatClaudeLeftWaiting() async throws {
        let (engine, script, log) = try await scripted()
        script.play([begins()])
        try await engine.send(ChatUserMessage(text: "Go"))
        script.play([calling("t1", "make"), asking("own", tool: "Bash", input: #"{"command":"make"}"#, call: "t1"), calling("t2", "touch a", parent: #""task1""#),
                     asking("child", tool: "Bash", input: #"{"command":"touch a"}"#, call: "t2"), resulted])
        check(await log.wait { $0.turns.count == 2 && $0.pendingApproval != nil } && log.chat.turns.first?.stop == .endTurn
              && log.chat.pendingApproval?.approval.summary == "Run touch a",
              "A subagent's question is asked again when the turn it was asked in ends")
        check(await script.wait { _ in script.answer(to: "own") != nil }
              && script.answer(to: "own")?["response"]?["behavior"]?.string == "deny" && script.answer(to: "own")?["response"]?["interrupt"] == nil
              && script.answer(to: "child") == nil,
              "A call of the turn's own is answered, as Claude Code waits for it")
        try await engine.respond(to: log.chat.pendingApproval?.id ?? "", with: .once)
        check(script.answer(to: "child")?["response"]?["behavior"]?.string == "allow", "The answer goes to the request Claude Code made")
        await engine.stop()
    }

    /// The project's allow rules, which Claude Code's `-p` leaves out until its own record trusts the folder, go along in a
    /// folder the person trusts, and in no other.
    static func chatClaudeAllowed() throws {
        let root = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("shellstar-chatclaude-\(UUID().uuidString)")
        scratch.append(root)
        defer { try? FileManager.default.removeItem(at: root) }
        let settings = root.appendingPathComponent(".claude")
        try FileManager.default.createDirectory(at: settings, withIntermediateDirectories: true)
        try Data(#"{"permissions":{"allow":["Bash(npm run test:*)","Read"," ","--model evil","Bash(a\nb)",7],"deny":["Bash(rm:*)"],"ask":["WebFetch"]}}"#.utf8)
            .write(to: settings.appendingPathComponent("settings.json"))
        try Data(#"{"permissions":{"allow":["Read","mcp__github__list_issues"]}}"#.utf8).write(to: settings.appendingPathComponent("settings.local.json"))
        let rules = ["--allowedTools=Bash(npm run test:*)", "--allowedTools=Read", "--allowedTools=mcp__github__list_issues"]
        var start = ChatStart(folder: root.path, model: small, permission: .ask)
        let untrusted = ClaudeStreamEngine.words(start)
        start.trusted = true
        let trusted = ClaudeStreamEngine.words(start)
        check(!untrusted.contains { $0.contains("allowedTools") }, "In a folder that is not trusted the project's allow rules are not passed on")
        check(trusted.filter { $0.hasPrefix("--allowedTools") } == rules && trusted.filter { !$0.hasPrefix("--allowedTools") } == untrusted,
              "In a trusted one they are, each a word of its own, and nothing else in the file is taken for a rule: \(trusted)")
        try FileManager.default.removeItem(at: settings)
        check(ClaudeStreamEngine.words(start) == untrusted, "A project without settings starts as before")
        check(Darwin.mkdir(settings.path, 0o755) == 0 && mkfifo(settings.appendingPathComponent("settings.json").path, 0o600) == 0
              && ClaudeStreamEngine.words(start) == untrusted, "A pipe in the settings' place is not waited on")
    }

    /// Half an emoji in what Claude Code says, as its own cutting of a long output leaves it.
    static func chatClaudeHalves() async throws {
        let (engine, script, log) = try await scripted()
        try await engine.send(ChatUserMessage(text: "List it"))
        script.play([calling("t1", "cat big.txt"),
                     #"{"type":"user","message":{"role":"user","content":[{"type":"tool_result","tool_use_id":"t1","content":"abc \ud83d"}]},"parent_tool_use_id":null,"session_id":"s","uuid":"u2"}"#])
        check(await log.wait { $0.tool("t1")?.status == .done } && log.chat.tool("t1")?.output == "abc \u{FFFD}",
              "A tool's output that ends in half an emoji is shown, not empty")
        script.play([asking("ask1", tool: "Bash", input: #"{"command":"echo \ud83d"}"#, call: "t2")])
        check(await log.wait { $0.pendingApproval != nil } && script.answer(to: "ask1") == nil
              && log.chat.pendingApproval?.approval.summary == "Run echo \u{FFFD}",
              "A command with half an emoji is asked about, not refused unasked")
        await engine.stop()
    }

    /// A Bash call of the main conversation, whole.
    private static func calling(_ call: String, _ command: String, parent: String = "null") -> String {
        #"{"type":"assistant","message":{"id":"m-\#(call)","role":"assistant","model":"x","content":[{"type":"tool_use","id":"\#(call)","name":"Bash","input":{"command":"\#(command)"}}],"stop_reason":"tool_use"},"parent_tool_use_id":\#(parent),"session_id":"s","uuid":"u-\#(call)"}"#
    }
    /// The end of a turn.
    private static let resulted = #"{"type":"result","subtype":"success","is_error":false,"stop_reason":"end_turn","result":"ok","session_id":"s","uuid":"r1","usage":{"input_tokens":1,"output_tokens":1}}"#

    // MARK: Tools in the app's words

    static func chatClaudeTools() {
        check(["Read", "Edit", "MultiEdit", "Write", "Bash", "Glob", "Grep", "WebFetch", "WebSearch", "Task", "Skill", "mcp__shellstar-browser__navigate"]
                .map(ClaudeStreamTools.kind) == [.read, .edit, .edit, .edit, .execute, .search, .search, .fetch, .fetch, .other, .other, .other],
              "Claude Code's tools are sorted into the Chat view's kinds")
        let input = ClaudeStreamJSON.parse(#"{"file_path":"/Users/person/project/Sources/App.swift","pattern":"TODO","path":"/Users/person/project/Sources","command":"npm test\n  --watch","url":"https://example.com","skill":"dataviz"}"#)
        check(["Read", "Grep", "Bash", "WebFetch", "Skill", "mcp__shellstar-browser__navigate", "Mystery"]
                .map { ClaudeStreamTools.title($0, input: input, within: [project]) }
                == ["Sources/App.swift", "TODO in Sources", "npm test --watch", "https://example.com", "dataviz", "navigate (shellstar-browser)", "Mystery"]
              && ClaudeStreamTools.title("Read", input: .object(["file_path": .string("/etc/hosts")]), within: [project]) == "/etc/hosts"
              && ClaudeStreamTools.title("Bash", input: nil, within: []) == "Bash",
              "A call's title is its command, file or pattern on one line, a path said from the project, and else the tool's name")

        let multi = ClaudeStreamTools.diffs("MultiEdit", input: .object([
            "file_path": .string("/p/a.txt"),
            "edits": .array([.object(["old_string": .string("one"), "new_string": .string("1")]),
                             .object(["old_string": .string("two\nthree"), "new_string": .string("2\n3")])]),
        ]))
        let write = ClaudeStreamTools.diffs("Write", input: .object(["file_path": .string("/p/b.txt"), "content": .string("x\ny\n")]))
        check(multi.count == 1 && multi.first?.hunks.count == 2 && multi.first?.added == 3 && multi.first?.removed == 3 && multi.first?.numbered == false
              && write.first.map { $0.added == 2 && $0.removed == 0 && !$0.created && $0.path == "/p/b.txt" } == true
              && ClaudeStreamTools.diffs("Bash", input: .object(["command": .string("ls")])).isEmpty,
              "Before the result an edit's diff comes from its input, and a written file is not said to be new")
        let created = ClaudeStreamFilePatch(.object(["type": .string("create"), "filePath": .string("/p/new.md"), "content": .string("# New\n"),
                                                     "structuredPatch": .array([])]))!
        let made = ClaudeStreamTools.diffs(created, result: .object(["content": .string("# New\n")]))
        let changed = ClaudeStreamTools.diffs(ClaudeStreamFilePatch(.object(["filePath": .string("/p/c.txt"), "structuredPatch": .array([.object([
            "oldStart": .number(4), "oldLines": .number(2), "newStart": .number(4), "newLines": .number(2),
            "lines": .array([.string(" a"), .string("-b"), .string("+B"), .string("\\ No newline at end of file")]),
        ])])]))!, result: nil)
        check(made == [DiffModel.writing("# New\n", path: "/p/new.md")] && made.first?.created == true && made.first?.added == 1
              && changed == [DiffModel(path: "/p/c.txt", hunks: [DiffModel.Hunk(oldStart: 4, newStart: 4, lines: [
                  DiffModel.Line(kind: .context, text: "a"), DiffModel.Line(kind: .removed, text: "b"), DiffModel.Line(kind: .added, text: "B")])])],
              "A structured patch becomes the diff, and a file Write made new is made from what it wrote")

        let todos = ClaudeStreamTools.todos(.object(["todos": .array([
            .object(["content": .string("One"), "status": .string("completed")]), .object(["content": .string("Two"), "status": .string("in_progress")]),
            .object(["content": .string("Three"), "status": .string("pending")]), .object(["status": .string("pending")]),
        ])]))
        check(todos == [ChatTodo(text: "One", status: .done), ChatTodo(text: "Two", status: .active), ChatTodo(text: "Three", status: .pending)],
              "TodoWrite's list is the plan, its steps done, active and pending")

        // The task tools, from their results where the stream has them, else from their text.
        var tasks = ClaudeStreamTasks()
        let added = tasks.take("TaskCreate", input: .object(["subject": .string("Read the notes")]), result: nil, text: "Task #7 created successfully: Read the notes")
        _ = tasks.take("TaskCreate", input: .object(["subject": .string("Write it")]),
                       result: .object(["task": .object(["id": .string("8"), "subject": .string("Write it")])]), text: "")
        _ = tasks.take("TaskUpdate", input: .object(["taskId": .number(7), "status": .string("in_progress")]), result: nil, text: "Updated task #7 status")
        let unknown = tasks.take("TaskUpdate", input: .object(["taskId": .string("3"), "status": .string("completed")]), result: nil, text: "")
        check(added && !unknown && tasks.todos == [ChatTodo(text: "Read the notes", status: .active), ChatTodo(text: "Write it", status: .pending)],
              "TaskCreate adds a task by its number, TaskUpdate changes it, and one of an earlier run waits until its subject is known")
        _ = tasks.take("TaskUpdate", input: .object(["taskId": .string("3"), "subject": .string("Earlier"), "status": .string("completed")]), result: nil, text: "")
        _ = tasks.take("TaskUpdate", input: .object(["taskId": .string("8"), "status": .string("deleted")]), result: nil, text: "")
        check(tasks.todos == [ChatTodo(text: "Read the notes", status: .active), ChatTodo(text: "Earlier", status: .done)],
              "An update that names the subject shows that task, and a deleted one goes")
        let listed = tasks.take("TaskList", input: nil, result: nil, text: "#1 [completed] Read the notes\n#2 [in_progress] Write the summary\n#3 [pending] Check it")
        check(listed && tasks.todos == [ChatTodo(text: "Read the notes", status: .done), ChatTodo(text: "Write the summary", status: .active),
                                        ChatTodo(text: "Check it", status: .pending)],
              "TaskList is the whole list, in Claude Code's order")
        check(!tasks.take("TaskList", input: nil, result: nil, text: "No tasks found") && tasks.todos.count == 3
              && !tasks.take("TaskGet", input: .object(["taskId": .string("2")]), result: nil, text: "Task #2: Write the summary"),
              "Words it cannot read change nothing")
        check(ClaudeStreamTools.hidden.isSuperset(of: ["TaskCreate", "TaskUpdate", "TaskList", "TaskGet"]) && !ClaudeStreamTools.hidden.contains("TaskStop"),
              "The task tools are the plan, not tool calls; stopping a background task is a call")

        let suggestion = ClaudeStreamJSON.object(["type": .string("addRules"), "behavior": .string("allow"), "destination": .string("session"),
                                                  "rules": .array([.object(["toolName": .string("Bash")])])])
        check(ClaudeStreamTools.remembered([suggestion], always: false).first?["destination"] == .string("session")
              && ClaudeStreamTools.remembered([suggestion], always: true).first?["destination"] == .string("localSettings")
              && ClaudeStreamTools.remembered([suggestion.object!.merging(["destination": .string("userSettings")]) { $1 }].map { .object($0) }, always: true)
                .first?["destination"] == .string("userSettings"),
              "Rules remembered for the session go to the session, and from now on to where Claude Code says or the project's own settings")

        let plan = ClaudeStreamMessage.decode(line: asking("p1", tool: "ExitPlanMode", input: #"{"plan":"1. Test\n2. Ship"}"#, call: "t1"))
        if case .controlRequest(let request)? = plan, case .canUseTool(let permission) = request.request {
            let said = ClaudeStreamTools.describe(permission, within: [project])
            check(said.summary == "Start on the plan" && said.detail == "1. Test\n2. Ship", "Leaving plan mode is asked with the plan")
        } else {
            check(false, "Leaving plan mode is asked with the plan")
        }
        // As Claude Code 2.1.353 asked for a command that writes a file in the project (recorded, permission.jsonl).
        func blocked(_ path: String) -> String? {
            let line = #"{"type":"control_request","request_id":"b1","request":{"subtype":"can_use_tool","tool_name":"Bash","display_name":"Bash","input":{"command":"echo hello > bash-out.txt","description":"Write a greeting to a file"},"description":"Write a greeting to a file","permission_suggestions":[],"blocked_path":"\#(path)","tool_use_id":"t2"}}"#
            guard case .controlRequest(let request)? = ClaudeStreamMessage.decode(line: line), case .canUseTool(let permission) = request.request else { return "?" }
            return ClaudeStreamTools.describe(permission, within: [project]).detail
        }
        check(blocked(project + "/bash-out.txt") == "Write a greeting to a file" && blocked(project) == "Write a greeting to a file",
              "A path Claude Code names in the project is not said to be outside it")
        check(blocked("/Users/person/project-two/out.txt") == "Write a greeting to a file\n\nIt is outside the project: /Users/person/project-two/out.txt"
              && blocked("/tmp/out.txt")?.hasSuffix("It is outside the project: /tmp/out.txt") == true,
              "One outside the project's folder is, even when its name begins as the folder's does")
        check(ClaudeStreamTools.plain("\u{1B}[31mError:\u{1B}[0m \u{1B}]0;title\u{07}bad\u{0}thing  ") == "Error: badthing"
              && ClaudeStreamTools.plain(String(repeating: "x", count: 900)).count == 500,
              "A line of standard error loses a terminal's escapes and control characters, and is cut when it is long")
        check(ClaudeStreamTools.ending(1) == "Claude Code stopped (exit code 1)." && ClaudeStreamTools.ending(128 + 9) == "Claude Code stopped (SIGKILL)."
              && ClaudeStreamTools.ending(78) == "Claude Code could not be started.",
              "How the program ended is said in words")

        let modes: [ChatPermission] = [.ask, .acceptEdits, .plan, .auto, .bypass, ChatPermission(rawValue: "dontAsk")]
        check(modes.map { ClaudeStreamPermissionMode($0).rawValue } == ["default", "acceptEdits", "plan", "auto", "bypassPermissions", "dontAsk"]
              && modes.map { ClaudeStreamPermissionMode($0).permission } == modes && ClaudeStreamPermissionMode(rawValue: "manual").permission == .ask,
              "The chat's permission modes are Claude Code's, both ways, and one the app has no name for stays as it is")
        check(ClaudeStreamEngine.prompt("Look", mentioning: ["/p/a.txt", "/p/My notes.md"]) == "Look\n\n@/p/a.txt @\"/p/My notes.md\""
              && ClaudeStreamEngine.prompt("", mentioning: ["/p/a.txt"]) == "@/p/a.txt" && ClaudeStreamEngine.prompt("Hi", mentioning: []) == "Hi",
              "Files sent with a message are mentioned after its text, a path with a space in quotes")
    }

    // MARK: Starting

    static func chatClaudeStarts() async throws {
        let (engine, script, log) = try await scripted(.acceptEdits, resume: "5d0c2b8e-3f4a-4c1e-9a7b-2e6f1d8c4a90")
        check(script.words == ["-p", "--input-format", "stream-json", "--output-format", "stream-json", "--verbose", "--include-partial-messages",
                               "--replay-user-messages", "--permission-prompt-tool", "stdio", "--permission-mode", "acceptEdits"]
              && script.starts == [ChatStart(folder: project, model: small, permission: .acceptEdits, resume: "5d0c2b8e-3f4a-4c1e-9a7b-2e6f1d8c4a90")]
              && ClaudeStreamEngine.words(ChatStart(folder: project, model: small, permission: .bypass)).suffix(3)
                == ["--permission-mode", "bypassPermissions", "--allow-dangerously-skip-permissions"],
              "Claude Code is started with stream-json both ways, its partial messages, the app's permission prompts and the chat's mode")
        let first = script.written.first
        check(first?["type"]?.string == "control_request" && first?["request"]?["subtype"]?.string == "initialize" && script.raw.count == 1
              && log.chat.session.status == .starting,
              "The engine's first line is initialize, and the chat is starting until Claude Code answers")
        script.respond(first?["request_id"]?.string ?? "", with: #"{"commands":[]}"#)
        check(await log.wait { $0.session.status == .idle && $0.session.id == "5d0c2b8e-3f4a-4c1e-9a7b-2e6f1d8c4a90" },
              "Claude Code's answer to initialize makes the chat ready, with the id of the conversation it resumes")
        do { try await engine.start(ChatStart(folder: project, model: small, permission: .ask)); check(false, "A chat that runs is not started again") }
        catch { check(error as? ChatEngineError == .unsupported("start a chat that runs already"), "A chat that runs is not started again") }
        await engine.stop()
        let stopped = await log.finished()
        check(log.done && stopped.session.status == .ended(error: nil) && log.events.last == .ended(error: nil),
              "Stopping it ends the program and the engine's events, without an error")
        do { try await engine.start(ChatStart(folder: project, model: small, permission: .ask)); check(false, "A chat that has ended is not started again") }
        catch { check(error as? ChatEngineError == .notRunning, "A chat that has ended is not started again") }

        let idle = ClaudeStreamEngine { _, _ in throw LauncherError.invalid }
        do { try await idle.send(ChatUserMessage(text: "Hi")); check(false, "A message before the start is refused") }
        catch { check(error as? ChatEngineError == .notRunning, "A message before the start is refused") }
        do { try await idle.start(ChatStart(folder: project, model: small, permission: .ask)); check(false, "A launch that cannot be made is the start's error") }
        catch { check(error as? LauncherError == .invalid, "A launch that cannot be made is the start's error") }
        let idleLog = ClaudeEngineLog(idle)
        await idle.stop()
        check(await idleLog.finished().session.ended && idleLog.done, "A chat stopped before it ran ends too")
    }

    // MARK: The fixtures, through the engine and the reducer

    static func chatClaudeReplays() async throws {
        func replay(_ name: String, _ permission: ChatPermission = .ask) async throws -> (ClaudeEngineLog, ClaudeScript) {
            let (_, script, log) = try await scripted(permission)
            script.play(try lines(name))
            script.end(0)
            _ = await log.finished()
            return (log, script)
        }

        let (plain, _) = try await replay("plain")
        let said = plain.chat
        check(said.session.id == "5d0c2b8e-3f4a-4c1e-9a7b-2e6f1d8c4a90" && said.session.model == small && said.session.permission == .ask
              && said.session.status == .ended(error: nil) && said.turns.count == 1 && said.turns.first?.stop == .endTurn
              && said.turns.first?.id == "5d0c2b8e-0001-4000-8000-000000000001"
              && said.items.map(\.content) == [.user(ChatUserMessage(text: "Say hello.")), .assistant(ChatText(text: "Hello! How can I help today?", streaming: false))]
              && said.item("msg_01plain#0") != nil,
              "A plain answer: the session from init, the person's message from its echo, and the reply whole once it is done")
        check(plain.deltas("msg_01plain#0") == ["Hello", "! How can I help", " today?"] && !said.notices.contains { $0.text.contains("Launching") },
              "The reply streams piece by piece, and the launcher's line that is not JSON is passed over")
        check(said.usage == ChatUsage(input: 5210, cachedInput: 11008, output: 9, context: 5210 + 11008 + 9, window: 49152, cost: 0.0412)
              && said.turns.first?.usage == said.usage,
              "The turn's usage has its tokens, what the context holds, the model's window and the cost")

        let (thinking, _) = try await replay("thinking")
        check(thinking.chat.thoughts == [ChatThinking(text: "7 × 153 = 1071, so it divides evenly.", streaming: false)]
              && thinking.chat.texts == ["Yes: 1071 = 7 × 153."]
              && thinking.events.contains(.thinkingDelta(id: "msg_01think#0", "7 × 153 = 1071, so")),
              "Thinking streams and is whole before the answer, which is a block of its own")

        let (bash, _) = try await replay("bash", .bypass)
        let ran = bash.chat.tool("toolu_01bash")
        let described = ran?.arguments?["description"] as? String
        check(ran?.name == "Bash" && ran?.kind == .execute && ran?.title == "ls Sources/*.swift | wc -l" && ran?.inputState == .whole
              && ran?.status == .done && ran?.output == "     124" && described == "Count Swift files"
              && bash.chat.texts == ["I'll count them.", "There are 124 Swift files in Sources."] && bash.chat.session.permission == .bypass,
              "A Bash call has its kind, its command as its title, its whole input and its output")
        check(bash.titles("toolu_01bash") == ["Bash", "ls Sources/*.swift", "ls Sources/*.swift | wc -l"]
              && bash.statuses("toolu_01bash") == [.running]
              && bash.events.contains(.toolInputDelta(id: "toolu_01bash", #"{"command": "ls Sources/*.swift"#)),
              "While the call is written its input streams and its title follows it, and it runs once the reply is done")
        check(bash.chat.usage?.context == 5390 + 11008 + 11 && bash.chat.usage?.input == 10710 && bash.chat.usage?.cachedInput == 22016,
              "The context is what the last request took, and the tokens are the whole turn's")

        let (edit, _) = try await replay("edit", .acceptEdits)
        let file = "/Users/person/project/Sources/Greeting.swift"
        let edited = edit.chat.tool("toolu_01edit")
        let changed: [DiffModel.Line] = [
            DiffModel.Line(kind: .context, text: "import Foundation"), DiffModel.Line(kind: .context, text: ""),
            DiffModel.Line(kind: .removed, text: #"let greeting = "Hello""#), DiffModel.Line(kind: .added, text: #"let greeting = "Hi""#),
            DiffModel.Line(kind: .context, text: "print(greeting)"),
        ]
        let patched = [DiffModel(path: file, hunks: [DiffModel.Hunk(oldStart: 1, newStart: 1, lines: changed)])]
        check(edited?.kind == .edit && edited?.title == "Sources/Greeting.swift" && edited?.status == .done
              && edited?.output == "The file \(file) has been updated successfully."
              && edited?.locations == [ChatLocation(path: file, line: 1)] && edited?.diffs == patched,
              "An Edit's diff is the structured patch of its result, with the file's own line numbers")
        check(edit.events.contains(.toolUpdated(id: "toolu_01edit", ChatToolUpdate(
                  diffs: [DiffModel.replacing(#"let greeting = "Hello""#, with: #"let greeting = "Hi""#, path: file)],
                  locations: [ChatLocation(path: file)])))
              && edit.titles("toolu_01edit") == ["Edit", "Sources/Greeting.swift"],
              "Before its result an Edit's diff comes from its input")

        let (stopped, _) = try await replay("interrupt", .acceptEdits)
        let write = stopped.chat.tool("toolu_01int")
        check(stopped.chat.turns.first?.stop == .cancelled && write?.status == .cancelled && write?.inputState == .incomplete
              && write?.title == "CHANGELOG.md" && write?.input.hasPrefix(#"{"file_path": "/Users/person/project/CHANGELOG.md""#) == true
              && stopped.chat.texts == ["Writing it now."] && !stopped.chat.users.contains { $0.text.contains("interrupted") },
              "An interrupted turn is cancelled, and the Write it cut off is an incomplete call with what came of it")

        let (lost, _) = try await replay("api-error")
        let retry = lost.chat.notices.first
        check(lost.chat.notices.count == 1 && retry?.level == .warning && retry?.text == "The model's server can't be reached."
              && retry?.retry == ChatNote.Retry(attempt: 2, attempts: 10, delay: 1.15)
              && lost.chat.turns.first?.stop == .error("API Error: Connection refused — a firewall or proxy may be blocking it (ECONNREFUSED)")
              && lost.chat.texts.isEmpty,
              "Retries are one note that says the newest attempt, and Claude Code's own message for the failure is why the turn ended")
        check(lost.events.contains { if case .notice(_, let note) = $0 { note.retry?.attempt == 1 } else { false } }
              && lost.events.filter { if case .notice = $0 { true } else { false } }.count == 2,
              "Each retry replaced the one before")

        // Claude Code with no sign-in ends the turn in its words, which make the card a sign-in's.
        let (unsigned, _) = try await replay("not-signed-in")
        let stop = unsigned.chat.turns.first?.stop
        check(stop == .error("Not logged in · Please run /login") && unsigned.chat.notices.isEmpty && unsigned.chat.texts.isEmpty
              && ChatBlock.of(unsigned.chat.turns).last == .problem(turn: unsigned.chat.turns.first?.id ?? "", .signIn("Not logged in · Please run /login")),
              "A turn Claude Code could not send for want of a sign-in has the sign-in card, in place of its note: \(stop.map { "\($0)" } ?? "-")")

        let (planned, plannedScript) = try await replay("plan")
        let chat = planned.chat
        check(chat.plan == [ChatTodo(text: "Check the changelog", status: .active), ChatTodo(text: "Ask which version", status: .pending)]
              && chat.item("toolu_01todo").map { if case .plan = $0.content { true } else { false } } == true
              && !chat.calls.contains { $0.name == "TodoWrite" || $0.name == "AskUserQuestion" },
              "TodoWrite is the chat's plan, and neither it nor AskUserQuestion is shown as a tool call")
        let agent = chat.tool("toolu_01task"), read = chat.item("toolu_sub1")
        check(agent.map { $0.kind == .other && $0.title == "Check the changelog" && $0.status == .done && $0.output == "The newest version is 1.0." } == true
              && read?.parent == "toolu_01task" && chat.tool("toolu_sub1").map { $0.kind == .read && $0.title == "CHANGELOG.md" && $0.status == .done } == true
              && chat.items.contains { $0.parent == "toolu_01task" && $0.content == .assistant(ChatText(text: "The newest version is 1.0.", streaming: false)) },
              "A subagent's calls and words belong to the agent's call")
        check(chat.items.compactMap { if case .compaction(let made) = $0.content { made } else { nil } }
                == [ChatCompaction(automatic: true, before: 46210, done: true)],
              "A compaction is one item, begun when Claude Code compacts and done at its boundary")
        let question = chat.items.first { if case .question = $0.content { true } else { false } }
        check(question?.id == "5b8e2d71-0c4f-4a96-b3d2-8f1e6a7c9b40" && question?.content == .question(ChatQuestion(parts: [ChatQuestion.Part(
                header: "Version", text: "Which version comes next?",
                choices: [ChatQuestion.Choice(label: "1.1", detail: "New features"), ChatQuestion.Choice(label: "2.0", detail: "Breaking changes")])],
                resolution: .cancelled))
              && chat.texts.last == "Version 1.1 it is." && chat.turns.count == 1 && chat.turns.first?.stop == .endTurn
              && plannedScript.answer(to: "5b8e2d71-0c4f-4a96-b3d2-8f1e6a7c9b40") == nil,
              "AskUserQuestion is a question with its choices, which nobody answered in a replay, and the turn goes on to its end")

        // Recorded from Claude Code 2.1.353 with CLAUDE_CODE_ENABLE_TODO_TOOLS: the task tools in two turns.
        let (tasked, _) = try await replay("tasks")
        let board = tasked.chat
        func plans(_ turn: ChatTurn) -> [[ChatTodo]] { turn.items.compactMap { if case .plan(let todos) = $0.content { todos } else { nil } } }
        check(board.turns.count == 2 && board.turns.map(plans) == [
                [[ChatTodo(text: "Read the notes", status: .done), ChatTodo(text: "Write the summary", status: .active)]],
                [[ChatTodo(text: "Read the notes", status: .done)]]]
              && board.plan == [ChatTodo(text: "Read the notes", status: .done)],
              "Each turn has one plan, the task list as its calls left it, and the newest is the chat's: \(board.turns.map(plans))")
        check(!board.calls.contains { $0.name.hasPrefix("Task") } && board.calls.map(\.name) == ["ToolSearch"]
              && board.turns.allSatisfy { $0.stop == .endTurn } && board.texts == ["The tasks are set.", "One task is left."],
              "The task tools are not shown as calls; the tool search that loaded them is")
    }

    /// Claude Code 2.1.346's own lines, recorded for the benchmark without partial messages, with what it said on
    /// standard error and how it ended.
    static func chatClaudeRecordings() async throws {
        func replay(_ name: String) async throws -> ClaudeEngineLog {
            let meta = try JSONSerialization.jsonObject(with: Data(contentsOf: URL(fileURLWithPath: "Tests/BenchFixtures/\(name).meta.json"))) as? [String: Any]
            let (_, script, log) = try await scripted(.bypass, model: meta?["model"] as? String ?? small)
            script.play(try lines(name, in: "Tests/BenchFixtures"))
            script.complain((meta?["stderrTail"] as? String ?? "").split(separator: "\n").map(String.init))
            script.end(Int32(meta?["exit"] as? Int ?? 0))
            _ = await log.finished()
            return log
        }
        let ok = try await replay("claude-ok").chat
        check(ok.session.permission == .bypass && ok.turns.count == 1 && ok.turns.first?.stop == .endTurn && ok.texts == ["OK."]
              && ok.thoughts.count == 1 && ok.thoughts.first?.text.hasPrefix("Okay, let's see.") == true && ok.notices.isEmpty
              && ok.session.status == .ended(error: nil) && ok.usage?.window == 49152 && ok.usage?.input == 10917,
              "A recorded answer: its thinking and its text as whole messages, and standard error not shown for a good end")

        let task = try await replay("claude-task").chat
        let skills = task.calls
        check(skills.count == 2 && skills.allSatisfy { $0.name == "Skill" && $0.kind == .other && $0.title == "dataviz" && $0.status == .done
                                                       && $0.output == "Launching skill: dataviz" && $0.inputState == .whole }
              && task.texts.last?.hasPrefix("The dataviz skill has already been loaded.") == true && task.thoughts.count == 3
              && task.users.isEmpty && task.turns.count == 1 && task.turns.first?.stop == .endTurn,
              "A recorded task: its calls with their results, Claude Code's own added text left out, in one turn")

        let fail = try await replay("claude-fail").chat
        check(fail.turns.first?.stop == .error("There's an issue with the selected model (no-such-model:1b). It may not exist or you may not have access to it. Run --model to pick a different model.")
              && fail.session.status == .ended(error: "Claude Code stopped (exit code 1).")
              && fail.notices == [ChatNote(level: .error, text: #"[claude-code:unrecognized_model] {"model":"no-such-model:1b","query_source":"sdk"}"#)]
              && fail.texts.isEmpty,
              "A model the engine does not have ends the turn with Claude Code's words, and the program's error end shows standard error")

        let lost = try await replay("claude-engine-lost").chat
        check(lost.notices.first?.retry?.attempt == 10 && lost.notices.first?.retry?.attempts == 10 && lost.notices.count == 2
              && lost.turns.first?.stop == .error("API Error: Connection refused — a firewall or proxy may be blocking it (ECONNREFUSED)")
              && lost.session.status == .ended(error: "Claude Code stopped (exit code 1)."),
              "An engine that is gone: ten retries in one note, and the turn ends with why")
    }

    // MARK: Approvals

    static func chatClaudeApprovals() async throws {
        let fixture = try lines("permission")
        let cut = fixture.firstIndex { $0.contains(#""type":"control_request""#) }! + 1
        let id = "0f3c9a52-6e1d-4b7a-9c28-d4e5f6a7b8c9"
        /// An engine at the request, and Claude Code's answer to the person's choice.
        func asked(_ option: ChatApproval.Option) async throws -> (ClaudeEngineLog, ClaudeScript, ClaudeStreamEngine) {
            let (engine, script, log) = try await scripted()
            script.play(fixture[..<cut])
            check(await log.wait { $0.pendingApproval != nil }, "Claude Code's request is an approval that waits")
            try await engine.respond(to: id, with: option)
            return (log, script, engine)
        }

        let (denied, deniedScript, deniedEngine) = try await asked(.deny)
        let waiting = denied.events.compactMap { if case .approval(let found, let approval) = $0 { (found, approval) } else { nil } }.first
        check(waiting?.0 == id && waiting?.1 == ChatApproval(tool: "toolu_01perm", kind: .execute, summary: "Run rm -rf build",
                                                           detail: "Remove the build folder", options: [.once, .session, .always, .deny],
                                                           rules: ["Bash(rm -rf build)"])
              && denied.statuses("toolu_01perm") == [.running, .pending],
              "An approval says what the call would do, and offers to remember it because Claude Code suggests a rule")
        check(deniedScript.answer(to: id) == .object(["subtype": .string("success"), "request_id": .string(id), "response": .object([
                  "behavior": .string("deny"), "message": .string("Permission to use Bash has been denied.")])]),
              "Denying it answers Claude Code's request with deny")
        deniedScript.play(fixture[cut...])
        deniedScript.end(0)
        let after = await denied.finished()
        check(after.item(id)?.content == .approval(ChatApproval(tool: "toolu_01perm", kind: .execute, summary: "Run rm -rf build", detail: "Remove the build folder",
                                                                options: [.once, .session, .always, .deny], resolution: .chosen(.deny),
                                                                rules: ["Bash(rm -rf build)"]))
              && after.tool("toolu_01perm").map { $0.status == .failed && $0.output == "Keep the build folder." } == true
              && after.texts == ["Understood: the build folder stays."] && after.turns.first?.stop == .endTurn,
              "The refused call fails with Claude Code's words, and the turn goes on to its end")
        do { try await deniedEngine.respond(to: id, with: .once); check(false, "An approval is answered once") }
        catch { check(error as? ChatEngineError == .notRunning, "An approval is answered once") }

        let (once, onceScript, onceEngine) = try await asked(.once)
        let ran = await once.wait { _ in once.statuses("toolu_01perm") == [.running, .pending, .running] }
        check(ran && onceScript.answer(to: id)?["response"] == .object(["behavior": .string("allow"), "updatedInput": .object([
                  "command": .string("rm -rf build"), "description": .string("Remove the build folder")])])
              && once.chat.tool("toolu_01perm")?.status == .running,
              "Allowing it once sends the call's own input back, and the call runs")
        do { try await onceEngine.respond(to: id, with: .once); check(false, "An approval that was answered is not answered again") }
        catch { check(error as? ChatEngineError == .unknown(id), "An approval that was answered is not answered again") }

        let (_, sessionScript, _) = try await asked(.session)
        let (_, alwaysScript, _) = try await asked(.always)
        check(sessionScript.answer(to: id)?["response"]?["updatedPermissions"]?.array?.first?["destination"] == .string("session")
              && alwaysScript.answer(to: id)?["response"]?["updatedPermissions"]?.array?.first?["destination"] == .string("localSettings")
              && alwaysScript.answer(to: id)?["response"]?["updatedPermissions"]?.array?.first?["rules"]
                == .array([.object(["toolName": .string("Bash"), "ruleContent": .string("rm -rf build")])]),
              "Allowing it for the session or always sends Claude Code's own rule back, for the session or the project's settings")

        // A request that suggests no rule offers nothing to remember.
        let (bare, bareScript, bareLog) = try await scripted()
        bareScript.play([asking("r2", tool: "WebFetch", input: #"{"url":"https://example.com","prompt":"Read it"}"#, call: "toolu_fetch")])
        check(await bareLog.wait { $0.pendingApproval?.approval == ChatApproval(tool: "toolu_fetch", kind: .fetch, summary: "Fetch https://example.com", options: [.once, .deny]) },
              "Without a suggested rule an approval is once or not at all")
        do { try await bare.respond(to: "r2", with: .always); check(false, "A choice that was not offered is refused") }
        catch { check(error as? ChatEngineError == .unsupported("remember this approval") && bareScript.answer(to: "r2") == nil, "A choice that was not offered is refused") }
        do { try await bare.answer("r2", with: [["Yes"]]); check(false, "An approval is not answered as a question") }
        catch { check(error as? ChatEngineError == .unknown("r2"), "An approval is not answered as a question") }
        // Claude Code no longer waits.
        bareScript.play([#"{"type":"control_cancel_request","request_id":"r2"}"#])
        check(await bareLog.wait { $0.item("r2")?.content == .approval(ChatApproval(tool: "toolu_fetch", kind: .fetch, summary: "Fetch https://example.com",
                                                                                  options: [.once, .deny], resolution: .cancelled)) },
              "A request Claude Code takes back is cancelled")
        await bare.stop()
    }

    // MARK: Questions

    static func chatClaudeQuestions() async throws {
        let fixture = try lines("plan")
        let cut = fixture.firstIndex { $0.contains(#""type":"control_request""#) }! + 1
        let id = "5b8e2d71-0c4f-4a96-b3d2-8f1e6a7c9b40"
        let (engine, script, log) = try await scripted()
        script.play(fixture[..<cut])
        check(await log.wait { $0.pendingQuestion?.id == id && $0.session.status == .waitingQuestion }, "AskUserQuestion waits for the person's answer")
        do { try await engine.respond(to: id, with: .once); check(false, "A question is not answered as an approval") }
        catch { check(error as? ChatEngineError == .unknown(id), "A question is not answered as an approval") }
        try await engine.answer(id, with: [["1.1"]])
        let questions = ClaudeStreamJSON.parse(#"[{"question":"Which version comes next?","header":"Version","options":[{"label":"1.1","description":"New features"},{"label":"2.0","description":"Breaking changes"}],"multiSelect":false}]"#)!
        check(script.answer(to: id)?["response"] == .object(["behavior": .string("allow"), "updatedInput": .object([
                  "questions": questions, "answers": .object(["Which version comes next?": .string("1.1")])])]),
              "The answer goes back as AskUserQuestion's input with the answers under each question")
        script.play(fixture[cut...])
        script.end(0)
        let chat = await log.finished()
        check(chat.item(id)?.content == .question(ChatQuestion(parts: [ChatQuestion.Part(header: "Version", text: "Which version comes next?", choices: [
                  ChatQuestion.Choice(label: "1.1", detail: "New features"), ChatQuestion.Choice(label: "2.0", detail: "Breaking changes")])],
                  resolution: .answered([["1.1"]])))
              && chat.notices.isEmpty && chat.texts.last == "Version 1.1 it is.",
              "The question is answered, and its tool's result is not shown")

        // A question Claude Code could not ask.
        let (_, lone, loneLog) = try await scripted()
        lone.play([
            #"{"type":"assistant","message":{"id":"m9","content":[{"type":"tool_use","id":"toolu_q9","name":"AskUserQuestion","input":{"questions":[]}}]}}"#,
            #"{"type":"user","message":{"role":"user","content":[{"type":"tool_result","tool_use_id":"toolu_q9","content":"No one can answer here.","is_error":true}]}}"#,
        ])
        check(await loneLog.wait { $0.notices == [ChatNote(level: .warning, text: "No one can answer here.")] && $0.calls.isEmpty },
              "AskUserQuestion that never reached the person says why")
    }

    // MARK: Messages

    static func chatClaudeSending() async throws {
        let folder = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("shellstar-chatclaude-\(UUID().uuidString)")
        scratch.append(folder)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let picture = folder.appendingPathComponent("shot.png"), notes = folder.appendingPathComponent("Read me.txt")
        let bytes = Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, 0, 0, 0, 13])
        try bytes.write(to: picture)
        try Data("notes".utf8).write(to: notes)

        let (engine, script, log) = try await scripted()
        let message = ChatUserMessage(text: "What is in this picture?", attachments: [
            ChatAttachment(path: picture.path, kind: .image), ChatAttachment(path: notes.path, kind: .image)])
        try await engine.send(message)
        let line = script.written.last
        let uuid = line?["uuid"]?.string ?? ""
        check(line?["type"]?.string == "user" && line?["parent_tool_use_id"] == .null && !uuid.isEmpty
              && line?["message"] == .object(["role": .string("user"), "content": .array([
                  .object(["type": .string("text"), "text": .string("What is in this picture?\n\n@\"\(notes.path)\"")]),
                  .object(["type": .string("image"), "source": .object(["type": .string("base64"), "media_type": .string("image/png"),
                                                                        "data": .string(bytes.base64EncodedString())])]),
              ])]),
              "A message goes as a user line with its text, its picture in base64 and a file that is no picture as a mention")
        check(await log.wait { $0.openTurn?.id == uuid && $0.items.map(\.id) == [uuid] && $0.users == [message] && $0.session.status == .working },
              "The message is said back at once, with its attachments, and begins a turn of its own")
        // Claude Code's echo of it, its answer and the end of the turn.
        script.play([
            #"{"type":"user","message":{"role":"user","content":[{"type":"text","text":"What is in this picture?"}]},"parent_tool_use_id":null,"uuid":"\#(uuid)","isReplay":true}"#,
            #"{"type":"assistant","message":{"id":"m1","model":"qwen3-q8:0.6b","content":[{"type":"text","text":"A diagram."}]}}"#,
            #"{"type":"result","subtype":"success","is_error":false,"stop_reason":"end_turn","num_turns":1}"#,
        ])
        check(await log.wait { $0.openTurn == nil && $0.turns.count == 1 } && log.chat.users == [message] && log.chat.texts == ["A diagram."],
              "Claude Code's echo of the message is not shown twice")

        try await engine.send(ChatUserMessage(text: "Next"))
        try await engine.send(ChatUserMessage(text: "And one more"))
        check(await log.wait { $0.turns.count == 2 && $0.turns.last?.items.count == 2 },
              "A message sent while a turn runs goes into that turn")
        check(script.written.filter { $0["type"]?.string == "user" }.compactMap { $0["message"]?["content"]?.string } == ["Next", "And one more"],
              "A message without attachments is its text alone")
        do { try await engine.send(ChatUserMessage(text: "  \n")); check(false, "A message with nothing in it is refused") }
        catch { check(error as? ChatEngineError == .refused("A message needs words or something attached."), "A message with nothing in it is refused") }
        do { try await engine.send(ChatUserMessage(text: "Look", attachments: [ChatAttachment(path: folder.appendingPathComponent("gone.png").path, kind: .image)])); check(false, "A picture that cannot be read is refused") }
        catch { check(error as? ChatEngineError == .refused("Can't read gone.png."), "A picture that cannot be read is refused") }
        await engine.stop()
        do { try await engine.send(ChatUserMessage(text: "Late")); check(false, "A message after the stop is refused") }
        catch { check(error as? ChatEngineError == .notRunning, "A message after the stop is refused") }
        let ended = await log.finished()
        check(ended.turns.last?.stop == .cancelled && ended.session.status == .ended(error: nil),
              "Stopping a chat in the middle of a turn cancels the turn")
    }

    // MARK: Interrupts

    static func chatClaudeInterrupts() async throws {
        let fixture = try lines("interrupt")
        let cut = fixture.firstIndex { $0.contains(#""type":"control_response""#) }!
        let (engine, script, log) = try await scripted(.acceptEdits)
        script.play(fixture[..<cut])
        check(await log.wait { $0.tool("toolu_01int")?.input.contains("First rel") == true }, "The Write streams")
        await engine.interrupt()
        let request = script.request("interrupt")
        check(request?.request == .object(["subtype": .string("interrupt")]) && script.signals == 0,
              "An interrupt is Claude Code's control request")
        script.respond(request?.id ?? "")
        script.play(fixture[(cut + 1)...])
        script.end(0)
        let chat = await log.finished()
        check(chat.turns.first?.stop == .cancelled && chat.tool("toolu_01int")?.status == .cancelled && script.signals == 0,
              "The turn it stopped is cancelled, and no Ctrl+C was needed")

        // Refused, or not answered in time: Ctrl+C.
        let plain = try lines("plain")
        let opened = plain.firstIndex { $0.contains("content_block_start") }!
        let (refusing, refused, refusedLog) = try await scripted()
        refused.play(plain[..<opened])
        check(await refusedLog.wait { $0.openTurn != nil }, "A turn runs")
        await refusing.interrupt()
        refused.respond(refused.request("interrupt")?.id ?? "", error: "Not now")
        check(await refused.wait { _ in refused.signals == 1 }, "An interrupt Claude Code refuses is Ctrl+C")
        await refusing.stop()
        let (slow, silent, silentLog) = try await scripted(grace: .milliseconds(30))
        silent.play(plain[..<opened])
        check(await silentLog.wait { $0.openTurn != nil }, "A turn runs")
        await slow.interrupt()
        check(await silent.wait { _ in silent.signals == 1 } && silent.request("interrupt") != nil,
              "An interrupt without an answer is Ctrl+C once its grace has passed")
        // Ctrl+C ends the program, which is no error then.
        silent.end(128 + SIGINT)
        check(await silentLog.finished().session.status == .ended(error: nil) && silentLog.chat.turns.first?.stop == .cancelled,
              "A program that Ctrl+C ended has not failed, and its turn is cancelled")

        let (idle, idleScript, _) = try await scripted()
        await idle.interrupt()
        check(idleScript.request("interrupt") == nil && idleScript.signals == 0, "With no turn running there is nothing to interrupt")
        await idle.stop()

        // An approval that waits is refused first, and so ends the turn.
        let asked = try lines("permission")
        let at = asked.firstIndex { $0.contains(#""type":"control_request""#) }! + 1
        let (waiting, waitingScript, waitingLog) = try await scripted()
        waitingScript.play(asked[..<at])
        check(await waitingLog.wait { $0.pendingApproval != nil }, "An approval waits")
        await waiting.interrupt()
        let cancelled = await waitingLog.wait { chat in
            guard case .approval(let approval)? = chat.item("0f3c9a52-6e1d-4b7a-9c28-d4e5f6a7b8c9")?.content else { return false }
            return approval.resolution == .cancelled
        }
        check(waitingScript.answer(to: "0f3c9a52-6e1d-4b7a-9c28-d4e5f6a7b8c9")?["response"] == .object([
                  "behavior": .string("deny"), "message": .string("The person stopped the turn."), "interrupt": .bool(true)])
              && waitingScript.request("interrupt") != nil
              && cancelled,
              "Stopping a turn refuses what waits for the person, and the approval is cancelled")
        await waiting.stop()
    }

    // MARK: Model and mode

    static func chatClaudeControls() async throws {
        let (engine, script, log) = try await scripted(patience: .milliseconds(300))
        let switching = Task { try await engine.setModel("qwen3-q8:4b") }
        check(await script.wait { _ in script.request("set_model") != nil }, "A model is set with a control request")
        check(script.request("set_model")?.request == .object(["subtype": .string("set_model"), "model": .string("qwen3-q8:4b")]),
              "set_model names the model")
        script.respond(script.request("set_model")?.id ?? "")
        try await switching.value
        check(await log.wait { $0.session.model == "qwen3-q8:4b" }, "Once Claude Code has taken it, the chat's model is the new one")

        let refusing = Task { try await engine.setModel("nothing:1b") }
        check(await script.wait { _ in script.request("set_model")?.request["model"]?.string == "nothing:1b" }, "Another model is asked for")
        script.respond(script.request("set_model")?.id ?? "", error: "No such model")
        do { try await refusing.value; check(false, "A model Claude Code refuses is the command's error") }
        catch { check(error as? ChatEngineError == .refused("No such model") && log.chat.session.model == "qwen3-q8:4b", "A model Claude Code refuses is the command's error") }

        let moving = Task { try await engine.setPermission(.plan) }
        check(await script.wait { _ in script.request("set_permission_mode") != nil }
              && script.request("set_permission_mode")?.request == .object(["subtype": .string("set_permission_mode"), "mode": .string("plan")]),
              "A permission mode is set with Claude Code's own word for it")
        script.respond(script.request("set_permission_mode")?.id ?? "")
        try await moving.value
        check(await log.wait { $0.session.permission == .plan }, "Once Claude Code has taken it, the chat's mode is the new one")

        do { try await engine.setPermission(.bypass); check(false, "A request Claude Code does not answer gives up") }
        catch {
            check(error as? ChatEngineError == .refused("Claude Code did not answer.") && script.request("set_permission_mode")?.request["mode"]?.string == "bypassPermissions",
                  "A request Claude Code does not answer gives up")
        }
        // Claude Code says by itself that the mode changed, as when a plan is accepted.
        script.play([#"{"type":"system","subtype":"status","status":null,"permissionMode":"acceptEdits"}"#])
        check(await log.wait { $0.session.permission == .acceptEdits }, "A mode Claude Code says it is in is the chat's")

        let waiting = Task { try await engine.setModel("qwen3-q8:8b") }
        check(await script.wait { _ in script.request("set_model")?.request["model"]?.string == "qwen3-q8:8b" }, "A model is asked for")
        await engine.stop()
        do { try await waiting.value; check(false, "What waits when the chat stops is cancelled") }
        catch { check(error as? ChatEngineError == .notRunning, "What waits when the chat stops is cancelled") }
        do { try await engine.setModel("qwen3-q8:4b"); check(false, "A model is not set for a chat that has ended") }
        catch { check(error as? ChatEngineError == .notRunning, "A model is not set for a chat that has ended") }
    }

    /// A level alone turns ultracode off in Claude Code, however it was turned on: another effort says it again.
    static func chatClaudeUltracode() async throws {
        /// The settings the engine sends for the effort "low", where Claude Code answers `get_settings` with `applied`. Nil: it
        /// says nothing.
        func sent(_ applied: String?) async throws -> ClaudeStreamJSON? {
            let (engine, script, _) = try await scripted(patience: .milliseconds(applied == nil ? 100 : 5000))
            script.respond(script.request("initialize")?.id ?? "", with: #"{"models":[{"value":"default","supportsEffort":true,"supportedEffortLevels":["low","high"]}]}"#)
            let clock = ContinuousClock(), end = clock.now + .seconds(5)
            while engine.efforts.isEmpty, clock.now < end { try? await Task.sleep(for: .milliseconds(2)) }
            let choosing = Task { try await engine.setEffort("low") }
            var answered: Set<String> = []
            while script.request("apply_flag_settings") == nil, clock.now < end {
                for id in script.ids("get_settings") where answered.insert(id).inserted {
                    if let applied { script.respond(id, with: #"{"effective":{},"applied":\#(applied)}"#) }
                }
                try? await Task.sleep(for: .milliseconds(2))
            }
            script.respond(script.request("apply_flag_settings")?.id ?? "")
            try? await choosing.value
            await engine.stop()
            return script.request("apply_flag_settings")?.request["settings"]
        }
        let level = ClaudeStreamJSON.object(["effortLevel": .string("low")])
        let on = try await sent(#"{"model":"x","effort":"high","ultracode":true,"ultracodeAvailable":true}"#)
        check(on == .object(["effortLevel": .string("low"), "ultracode": .bool(true)]), "Another effort leaves ultracode on: \(on?.text ?? "nothing sent")")
        let off = try await sent(#"{"model":"x","effort":"high","ultracode":false,"ultracodeAvailable":true}"#)
        // Before 2.1.284 ultracode was a level of its own, and Claude Code says nothing of whether it is to be had.
        let old = try await sent(#"{"model":"x","effort":"xhigh","ultracode":true}"#), silent = try await sent(nil)
        check(off == level && old == level && silent == level,
              "The level goes alone where ultracode is off, is a level itself, or Claude Code doesn't say: \([off, old, silent].map { $0?.text ?? "nothing sent" })")

        // The switch itself. A chat that has it on starts with it, before its first message, and follows what the person types.
        let script = ClaudeScript(), engine = ClaudeStreamEngine(patience: .seconds(5)) { start, words in script.connect(start, words) }
        try await engine.start(ChatStart(folder: project, model: small, permission: .ask, resume: "s", ultracode: true))
        try await engine.send(ChatUserMessage(text: "Go"))
        let order = script.written.map { $0["request"]?["settings"]?.text ?? $0["request"]?["subtype"]?.string ?? $0["type"]?.string ?? "" }
        check(order == ["initialize", #"{"ultracode":true}"#, "user"], "A chat that has it on begins with it, before the message: \(order)")
        /// Answers every question about the settings there is and will be for a while.
        func settings(_ applied: String, until done: () -> Bool) async -> Bool {
            var answered: Set<String> = []
            let clock = ContinuousClock(), end = clock.now + .seconds(5)
            while !done(), clock.now < end {
                for id in script.ids("get_settings") where answered.insert(id).inserted { script.respond(id, with: #"{"applied":\#(applied)}"#) }
                for id in script.ids("apply_flag_settings") where answered.insert(id).inserted { script.respond(id) }
                try? await Task.sleep(for: .milliseconds(2))
            }
            return done()
        }
        check(engine.ultracode == nil, "Until Claude Code has said that it has it, there is no switch")
        script.respond(script.request("initialize")?.id ?? "", with: #"{"models":[{"value":"default","supportsEffort":true,"supportedEffortLevels":["low","high"]}]}"#)
        check(await settings(#"{"effort":"high","ultracode":true,"ultracodeAvailable":true}"#) { engine.ultracode == true }, "Then it is as Claude Code says it")
        script.play([#"{"type":"result","subtype":"success","num_turns":1,"stop_reason":"end_turn"}"#])
        try await engine.send(ChatUserMessage(text: "/effort ultracode off"))
        script.play([#"{"type":"result","subtype":"success","num_turns":0}"#])
        check(await settings(#"{"effort":"high","ultracode":false,"ultracodeAvailable":true}"#) { engine.ultracode == false }, "After the person's own /effort Claude Code is asked again")
        let turning = Task { try await engine.setUltracode(true) }
        check(await settings(#"{"effort":"high","ultracode":true,"ultracodeAvailable":true}"#) { engine.ultracode == true }
              && script.request("apply_flag_settings")?.request["settings"] == .object(["ultracode": .bool(true)]), "The switch sets ultracode and leaves the effort")
        try await turning.value
        await engine.stop()
    }

    // MARK: What does not fit

    static func chatClaudeOdd() async throws {
        let (engine, script, log) = try await scripted()
        script.play([
            "Welcome back, person!",
            #"{"prompt":"from a shell file"}"#,
            #"{"type":"control_request","request_id":"h1","request":{"subtype":"hook_callback","callback_id":"c1"}}"#,
            #"{"type":"assistant","message":{"id":"m1","content":[{"type":"tool_use","id":"toolu_long","name":"Bash","input":{"command":"sleep 60"}}]}}"#,
        ])
        check(await script.wait { _ in script.answer(to: "h1") != nil }, "A request the app does not handle is answered")
        check(script.answer(to: "h1") == .object(["subtype": .string("error"), "request_id": .string("h1"), "error": .string("Shellstar does not handle hook_callback.")]),
              "A request the app does not handle gets an error, so that Claude Code does not wait for it")
        script.play([#"{"type":"tool_progress","tool_use_id":"toolu_long","tool_name":"Bash","elapsed_time_seconds":3}"#])
        check(await log.wait { _ in log.statuses("toolu_long") == [.running, .running] } && log.chat.tool("toolu_long")?.status == .running,
              "A tool that says it is still at work runs")
        script.complain(["\u{1B}[33mwarning:\u{1B}[0m something", ""])
        script.play([String(repeating: " ", count: 3)])
        script.end(1)
        let chat = await log.finished()
        check(chat.session.status == .ended(error: "Claude Code stopped (exit code 1).") && chat.notices == [ChatNote(level: .error, text: "warning: something")]
              && chat.turns.count == 1 && chat.turns.first?.stop == .error("Claude Code stopped (exit code 1).")
              && chat.tool("toolu_long")?.status == .cancelled && chat.users.isEmpty,
              "Lines that are not Claude Code's are passed over, and a program that fails says what it wrote on standard error")
        await engine.stop()

        let (long, script2, longLog) = try await scripted()
        script2.play([#"{"type":"system","subtype":"init","session_id":"s1","model":"m","cwd":"/p","tools":[]}"#])
        check(await longLog.wait { $0.session.id == "s1" && $0.session.status == .idle }, "The init line makes the chat ready")
        script2.overlong(12 << 20)
        check(await longLog.wait { $0.notices == [ChatNote(level: .warning, text: "Claude Code sent a line of 12 MB, too long to read. It was passed over.")] },
              "A line too long to read is passed over with a note")
        await long.stop()
    }

    // MARK: Through the pipes

    /// The engine on a real pipe, started as a terminal chat is, through a stand-in for the launcher script that says
    /// what it was given and then plays a fixture. No harness runs.
    static func chatClaudeLaunch() async throws {
        let root = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("shellstar-chatclaude-\(UUID().uuidString)")
        scratch.append(root)
        defer { try? FileManager.default.removeItem(at: root) }
        let folder = root.appendingPathComponent("Črna mapa")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let fixture = FileManager.default.currentDirectoryPath + "/Tests/Fixtures/claude-stream/plain.jsonl"
        let told = root.appendingPathComponent("told.txt"), script = root.appendingPathComponent("Shellstar.command")
        try """
            #!/bin/sh
            { printf '%s\\n' "$@"; printf -- '-- words\\n%s\\n-- embedded\\n%s\\n-- tasks\\n%s\\n' "$SHELLSTAR_PIPE_WORDS" "$SHELLSTAR_EMBEDDED" "$CLAUDE_CODE_ENABLE_TODO_TOOLS"; } > '\(told.path)'
            echo 'the script says this' >&2
            printf '\\nshellstar-ready %s\\n' "$SHELLSTAR_PIPE_READY"
            cat '\(fixture)'
            exec cat > /dev/null
            """.write(to: script, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: script.path)
        var setup = ChatSetup()
        setup.script = { script.path }
        setup.shell = ChatShell(path: "/bin/sh", flags: [])
        setup.environment = ["HOME": root.path, "PATH": "/usr/bin:/bin"]
        setup.browser = { nil }
        setup.hooks = { nil }
        setup.network = { nil }
        let made = setup
        let id = "5d0c2b8e-3f4a-4c1e-9a7b-2e6f1d8c4a90"
        let fresh = try ClaudeStreamEngine.launch(ChatStart(folder: folder.path, model: small, permission: .ask), setup: made)
        check(fresh.arguments.suffix(5) == ["--native", "new", folder.path, small, "claude"],
              "A new chat of Claude Code's is launched as a terminal chat is")

        let start = ChatStart(folder: folder.path, model: small, permission: .plan, resume: id)
        let engine = ClaudeStreamEngine { start in try ClaudeStreamEngine.launch(start, setup: made) }
        let log = ClaudeEngineLog(engine, folder: folder.path)
        try await engine.start(start)
        check(await log.wait(.seconds(10)) { $0.turns.first?.stop == .endTurn }, "The program's lines come through the pipe")
        let said = (try? String(contentsOf: told, encoding: .utf8)) ?? ""
        check(said == (["--native", "resume", folder.path, small, "claude", id, "-- words"] + ClaudeStreamEngine.words(start)
                       + ["-- embedded", "pipes", "-- tasks", "1"]).joined(separator: "\n") + "\n",
              "A resumed chat goes through the launcher script with its id, the stream-json words and the pipes, as a terminal chat would, with Claude Code's task list")
        check(log.chat.texts == ["Hello! How can I help today?"] && log.chat.session.id == id && log.chat.notices.isEmpty,
              "What Claude Code says on the pipe becomes the chat, and standard error is not shown while all is well")
        await engine.stop()
        check(await log.finished().session.status == .ended(error: nil) && log.done, "Stopping the chat ends the program on the pipe")
    }
}

extension Tests {
    // MARK: Plans and going back

    static func chatClaudePlansAndRewinds() async throws {
        let plan = "# Plan\\n\\n1. Test\\n2. Ship"
        func planned(_ option: ChatApproval.Option, saying words: String = "", input: String? = nil) async throws -> (ClaudeScript, ClaudeEngineLog) {
            let (engine, script, log) = try await scripted(.plan)
            script.play([asking("p1", tool: "ExitPlanMode", input: input ?? #"{"plan":"\#(plan)","planFilePath":"/tmp/plan.md"}"#, call: "toolu_plan")])
            check(await log.wait { $0.pendingApproval != nil }, "A plan waits for its answer")
            try await engine.respond(to: "p1", with: option, saying: words)
            return (script, log)
        }
        let (accepting, acceptingLog) = try await planned(.session)
        let asked = acceptingLog.events.compactMap { if case .approval(_, let approval) = $0 { approval } else { nil } }.first
        check(asked?.plan == "# Plan\n\n1. Test\n2. Ship" && asked?.options == [.session, .once, .deny] && asked?.detail == nil,
              "A plan's approval has the plan in Markdown, and starts on it accepting edits, asking before them, or plans on")
        check(accepting.answer(to: "p1")?["response"]?["updatedPermissions"] == .array([.object([
                  "type": .string("setMode"), "mode": .string("acceptEdits"), "destination": .string("session")])]),
              "Accepting edits puts the session in acceptEdits, as Claude Code's own answer does")
        let (cautious, _) = try await planned(.once)
        check(cautious.answer(to: "p1")?["response"]?["updatedPermissions"]?.array?.first?["mode"] == .string("default"),
              "Asking before edits puts the session in the mode that asks")
        let (keeping, _) = try await planned(.deny, saying: "Add a step for the docs")
        check(keeping.answer(to: "p1")?["response"] == .object(["behavior": .string("deny"), "message": .string(
                  "The person did not accept the plan and wants to keep planning. They said: Add a step for the docs")]),
              "Keep planning refuses the plan with what the person wrote, and does not stop the turn")
        let (silent, _) = try await planned(.deny)
        check(silent.answer(to: "p1")?["response"]?["message"]?.string?.hasPrefix("The person did not accept the plan yet") == true
              && silent.answer(to: "p1")?["response"]?["interrupt"] == nil,
              "Keep planning without words asks the model to ask what to change")
        // Claude Code sends no plan where its file was not written (Keep to This Folder) or can't be read.
        for (input, words) in [("{}", ""), (#"{"plan":" \n","planFilePath":"/tmp/plan.md"}"#, "Two steps")] {
            let (bare, log) = try await planned(.deny, saying: words, input: input)
            let asked = log.events.compactMap { if case .approval(_, let approval) = $0 { approval } else { nil } }.first
            let told = bare.answer(to: "p1")?["response"]?["message"]?.string ?? ""
            check(asked?.planless == true && asked?.summary == "Start without a plan" && asked?.options == [.session, .once, .deny], "no plan: the approval knows that none came: \(String(describing: asked))")
            check(told.hasPrefix("The person was shown no plan") && told.hasSuffix("then call this tool again.") && told.contains("They said: Two steps") == !words.isEmpty, "no plan: the model is asked for it: \(told)")
        }

        // Going back to before a message: the files first, then the conversation.
        let (engine, script, _) = try await scripted(patience: .milliseconds(800))
        check(engine.rewinding == [.conversation, .files], "Claude Code goes back to a message, and puts the files back")
        let previewing = Task { try await engine.rewindPreview(before: "u-1") }
        check(await script.wait { _ in script.request("rewind_files") != nil }
              && script.request("rewind_files")?.request == .object(["subtype": .string("rewind_files"), "user_message_id": .string("u-1"), "dry_run": .bool(true)]),
              "What putting the files back would do is asked with dry_run")
        let previewID = script.request("rewind_files")?.id ?? ""
        script.play([#"{"type":"control_response","response":{"subtype":"success","request_id":"\#(previewID)","response":{"canRewind":true,"filesChanged":["/Users/person/project/a.swift"],"insertions":4,"deletions":2}}}"#])
        check(try await previewing.value == ChatRewindPreview(files: ["/Users/person/project/a.swift"], added: 4, removed: 2, possible: true),
              "The preview names the files and counts the lines")
        let refused = Task { try await engine.rewindPreview(before: "u-0") }
        check(await script.wait { _ in script.request("rewind_files")?.request["user_message_id"]?.string == "u-0" }, "Another preview is asked")
        script.respond(script.request("rewind_files")?.id ?? "", error: "No file checkpoint found for this message.")
        check(try await refused.value == ChatRewindPreview(), "A message without a copy of the files cannot put them back")

        let rewinding = Task { try await engine.rewind(before: "u-1", turn: "t-1", files: true) }
        check(await script.wait { written in written.contains { $0["request"]?["subtype"]?.string == "rewind_files" && $0["request"]?["dry_run"] == .bool(false) } },
              "Going back with the files puts them back first")
        let filesID = script.request("rewind_files")?.id ?? ""
        script.play([#"{"type":"control_response","response":{"subtype":"success","request_id":"\#(filesID)","response":{"canRewind":true}}}"#])
        check(await script.wait { _ in script.request("rewind_conversation") != nil }
              && script.request("rewind_conversation")?.request == .object(["subtype": .string("rewind_conversation"), "target_message_uuid": .string("u-1")]),
              "Then the conversation goes back to before the message")
        let conversationID = script.request("rewind_conversation")?.id ?? ""
        script.play([#"{"type":"control_response","response":{"subtype":"success","request_id":"\#(conversationID)","response":{"rewound":true,"prefillText":"Fix it"}}}"#])
        try await rewinding.value
        let failing = Task { try await engine.rewind(before: "u-2", turn: "t-2", files: false) }
        check(await script.wait { _ in script.request("rewind_conversation")?.request["target_message_uuid"]?.string == "u-2" }, "A conversation alone goes back")
        let failingID = script.request("rewind_conversation")?.id ?? ""
        script.play([#"{"type":"control_response","response":{"subtype":"success","request_id":"\#(failingID)","response":{"rewound":false}}}"#])
        do { try await failing.value; check(false, "A conversation that did not go back is an error") }
        catch { check(error as? ChatEngineError == .refused("Claude Code did not go back to that message."), "A conversation that did not go back is an error") }
        let halfway = Task { try await engine.rewind(before: "u-3", turn: "t-3", files: true) }
        check(await script.wait { _ in script.request("rewind_files")?.request["user_message_id"]?.string == "u-3" }, "Files and conversation go back once more")
        let halfFilesID = script.request("rewind_files")?.id ?? ""
        script.play([#"{"type":"control_response","response":{"subtype":"success","request_id":"\#(halfFilesID)","response":{"canRewind":true}}}"#])
        check(await script.wait { _ in script.request("rewind_conversation")?.request["target_message_uuid"]?.string == "u-3" }, "the files first")
        let halfID = script.request("rewind_conversation")?.id ?? ""
        script.play([#"{"type":"control_response","response":{"subtype":"success","request_id":"\#(halfID)","response":{"rewound":false,"error":"No such message."}}}"#])
        do { try await halfway.value; check(false, "Files that went back without the conversation are told of") }
        catch {
            check(error as? ChatEngineError == .refused(ClaudeStreamEngine.halfway("No such message.")),
                  "Files that went back without the conversation are told of: the person knows the files went back")
        }
        await engine.stop()

        check(ClaudeStreamEngine.environment["CLAUDE_CODE_ENABLE_SDK_FILE_CHECKPOINTING"] == "true",
              "A chat on pipes has Claude Code keep copies of the files it changes")
    }
}
