import Foundation
import Synchronization

/// Stands in for `codex app-server` in the checks. It plays a session's server lines to the engine and keeps what the
/// engine writes. When the engine writes the line the session has next of the app's, the server lines after it come,
/// up to the next line of the app's. The app's requests are matched by their method and numbered as the engine
/// numbered them, so that the server's responses come under the engine's ids. The engine's answers to the server's
/// own requests are matched by those ids, which stay as the session has them.
final class CodexScript: Sendable {
    enum Step: Sendable {
        /// What the engine is to write next.
        case app(String)
        /// A line of the server's standard output.
        case server(String)
        /// A line of its standard error.
        case error(String)
    }
    private struct State {
        var steps: [Step]
        var next = 0
        /// The session's ids of the app's requests, as the engine numbered them.
        var ids: [String: CodexAppServer.JSON] = [:]
        /// What the engine wrote, and "<stop>" where it stopped the program.
        var log: [String] = []
        var mismatches: [String] = []
        var ended = false
        /// The numbers of the questions about Codex's settings, which the sessions don't have.
        var aside: [Int64] = []
    }
    private let state: Mutex<State>
    /// The exit status the program ends with once every step has been played, or nil to run until it is stopped.
    private let end: Int32?
    let output: AsyncStream<ChatPipe.Output>
    private let continuation: AsyncStream<ChatPipe.Output>.Continuation

    /// The effort of the person's Codex settings.
    private let effort: String?

    init(_ steps: [Step], end: Int32? = nil, effort: String? = nil) {
        state = Mutex(State(steps: steps))
        self.end = end
        self.effort = effort
        (output, continuation) = AsyncStream.makeStream(of: ChatPipe.Output.self)
        state.withLock { play(&$0) }
    }

    /// The steps of a session in Tests/Fixtures/codex-app-server: "> " lines are the app's, "< " lines the server's,
    /// "! " lines its standard error.
    static func steps(_ name: String) throws -> [Step] {
        let text = try String(contentsOfFile: "Tests/Fixtures/codex-app-server/" + name, encoding: .utf8)
        return text.split(separator: "\n").compactMap { line in
            if line.hasPrefix("> ") { return .app(String(line.dropFirst(2))) }
            if line.hasPrefix("< ") { return .server(String(line.dropFirst(2))) }
            if line.hasPrefix("! ") { return .error(String(line.dropFirst(2))) }
            return nil
        }
    }
    /// The start of session.jsonl: the handshake and a new thread, up to its first turn.
    static func handshake() throws -> [Step] {
        let all = try steps("session.jsonl")
        let first = all.firstIndex { if case .app(let line) = $0 { return line.contains(#""method":"turn/start""#) }; return false }
        return Array(all[..<(first ?? all.endIndex)])
    }

    /// A line of the server's beyond the session.
    func say(_ line: String) { continuation.yield(.line(Data(line.utf8))) }
    var connection: CodexAppServerEngine.Connection {
        CodexAppServerEngine.Connection(output: output, send: { self.take($0) }, stop: { self.stop() })
    }
    var log: [String] { state.withLock { $0.log } }
    /// What the engine wrote, as JSON values, so that two lines compare whatever the order of their members.
    var written: [CodexAppServer.JSON?] { log.filter { $0 != "<stop>" }.map(codexValue) }
    var mismatches: [String] { state.withLock { $0.mismatches } }
    /// Every step has been played.
    var done: Bool { state.withLock { $0.next == $0.steps.count } }
    /// The line of the app's the session waits at, nil once it waits for none.
    var waiting: String? {
        state.withLock { state in
            guard !state.ended, state.next < state.steps.count, case .app(let line) = state.steps[state.next] else { return nil }
            return line
        }
    }
    /// How far the session has got, in steps.
    var position: Int { state.withLock { $0.next } }

    private func take(_ data: Data) -> Bool {
        state.withLock { state in
            guard !state.ended else { return false }
            let line = String(decoding: data, as: UTF8.self)
            // Codex's settings, asked for their effort. The question is not in the recordings, which are older.
            if let asked = codexValue(line), asked["method"]?.string == "config/read", let id = asked["id"] {
                let level = effort.map { "\"\($0)\"" } ?? "null"
                if case .int(let number) = id { state.aside.append(number) }
                continuation.yield(.line(Data(#"{"id":\#(CodexAppServerEngine.text(id)),"result":{"config":{"model_reasoning_effort":\#(level)}}}"#.utf8)))
                return true
            }
            state.log.append(Self.counted(line, without: state.aside))
            guard state.next < state.steps.count, case .app(let expected) = state.steps[state.next] else {
                state.mismatches.append("not in the session: " + line)
                return true
            }
            let wrote = codexValue(line), wanted = codexValue(expected)
            if let method = wanted?["method"] {
                if wrote?["method"] != method || (wrote?["id"] == nil) != (wanted?["id"] == nil) {
                    state.mismatches.append("wanted \(expected), got \(line)")
                }
                if let id = wanted?["id"], let given = wrote?["id"] { state.ids[CodexAppServerEngine.text(id)] = given }
            } else if wrote?["id"] != wanted?["id"] || wrote?["method"] != nil {
                state.mismatches.append("wanted \(expected), got \(line)")
            }
            state.next += 1
            play(&state)
            return true
        }
    }

    /// A request with the number it would have had without the questions the script answers by itself.
    private static func counted(_ line: String, without aside: [Int64]) -> String {
        guard !aside.isEmpty, case .object(var members)? = codexValue(line), members["method"] != nil, case .int(let id)? = members["id"] else { return line }
        members["id"] = .int(id - Int64(aside.count { $0 < id }))
        return CodexAppServerEngine.text(.object(members))
    }

    private func play(_ state: inout State) {
        while state.next < state.steps.count {
            switch state.steps[state.next] {
            case .app: return
            case .server(let line): continuation.yield(.line(Self.renumber(line, state.ids)))
            case .error(let line): continuation.yield(.errorLine(line))
            }
            state.next += 1
        }
        if let end, !state.ended {
            state.ended = true
            continuation.yield(.ended(end))
            continuation.finish()
        }
    }

    private func stop() {
        state.withLock { state in
            state.log.append("<stop>")
            guard !state.ended else { return }
            state.ended = true
            continuation.yield(.ended(128 + SIGHUP))
            continuation.finish()
        }
    }

    /// A response under the engine's id for the request the session numbered otherwise.
    private static func renumber(_ line: String, _ ids: [String: CodexAppServer.JSON]) -> Data {
        guard case .object(var members)? = codexValue(line), members["method"] == nil, let id = members["id"],
              let given = ids[CodexAppServerEngine.text(id)] else { return Data(line.utf8) }
        members["id"] = given
        return Data(CodexAppServerEngine.text(.object(members)).utf8)
    }
}

/// A `codex app-server` that answers every request at once, in whatever order they come: the ones of the handshake as
/// session.jsonl has them, any other with an empty result. For a chat's controller, which asks for more than an engine.
final class CodexAnswers: Sendable {
    let log = Mutex<[String]>([])
    private let answers: [String: CodexAppServer.JSON]
    private let output: AsyncStream<ChatPipe.Output>
    private let continuation: AsyncStream<ChatPipe.Output>.Continuation

    init() throws {
        var answers: [String: CodexAppServer.JSON] = [:], asked: [String: String] = [:]
        for step in try CodexScript.handshake() {
            switch step {
            case .app(let line): if let value = codexValue(line), let id = value["id"], let method = value["method"]?.string { asked[CodexAppServerEngine.text(id)] = method }
            case .server(let line): if let value = codexValue(line), value["method"] == nil, let id = value["id"], let method = asked[CodexAppServerEngine.text(id)] { answers[method] = value["result"] }
            case .error: break
            }
        }
        answers["thread/resume"] = answers["thread/start"]
        self.answers = answers
        (output, continuation) = AsyncStream.makeStream(of: ChatPipe.Output.self)
    }
    var connection: CodexAppServerEngine.Connection {
        CodexAppServerEngine.Connection(output: output, send: { data in
            let line = String(decoding: data, as: UTF8.self)
            self.log.withLock { $0.append(line) }
            if let value = codexValue(line), let id = value["id"], let method = value["method"]?.string {
                self.continuation.yield(.line(Data(CodexAppServerEngine.text(.object(["id": id, "result": self.answers[method] ?? .object([:])])).utf8)))
            }
            return true
        }, stop: {
            self.continuation.yield(.ended(0))
            self.continuation.finish()
        })
    }
}

/// What an engine was started with: the harness's words and the chat's start, each time.
final class CodexStarts: Sendable {
    let list = Mutex<[([String], ChatStart)]>([])
}

/// What an engine says, added up as the Chat view adds it up, for the checks to wait on.
final class CodexWatch: Sendable {
    private struct State {
        var chat: ChatTranscript
        var events: [ChatEvent] = []
        var done = false
    }
    private let state: Mutex<State>

    init(_ engine: CodexAppServerEngine, model: String, permission: ChatPermission = .auto) {
        state = Mutex(State(chat: ChatTranscript(session: ChatSession(harness: engine.harness, folder: codexProject, model: model,
                                                                      permission: permission))))
        let events = engine.events
        Task.detached { [self] in
            for await event in events { state.withLock { $0.events.append(event); $0.chat.apply(event) } }
            state.withLock { $0.done = true }
        }
    }
    var chat: ChatTranscript { state.withLock { $0.chat } }
    var events: [ChatEvent] { state.withLock { $0.events } }
    /// The stream of events has ended.
    var done: Bool { state.withLock { $0.done } }

    /// The transcript once `enough` holds of it, the events have ended, or `limit` has passed.
    @discardableResult
    func wait(_ limit: Duration = .seconds(5), until enough: @Sendable (ChatTranscript) -> Bool = { _ in false }) async -> ChatTranscript {
        let clock = ContinuousClock(), end = clock.now + limit
        while clock.now < end {
            let (chat, done) = state.withLock { ($0.chat, $0.done) }
            if enough(chat) || done { return chat }
            try? await Task.sleep(for: .milliseconds(5))
        }
        return chat
    }
}

private let codexThread = "019b3c2e-8f41-7a52-9d0e-3c5a1f2b7e10"
private let codexProject = "/Users/person/project"
private let codexModel = "Qwen4-35B-A3B"

/// A line as a JSON value.
private func codexValue(_ line: String) -> CodexAppServer.JSON? {
    try? JSONDecoder().decode(CodexAppServer.JSON.self, from: Data(line.utf8))
}
/// What the engine writes as it starts a new thread with Codex's default permission.
private func codexHello() -> [CodexAppServer.JSON?] {
    [#"{"id":1,"method":"initialize","params":{"clientInfo":{"name":"shellstar","title":"\#(appName)","version":"\#(version)"},"capabilities":{"experimentalApi":true}}}"#,
     #"{"method":"initialized"}"#,
     #"{"id":2,"method":"thread/start","params":{"model":"\#(codexModel)","cwd":"\#(codexProject)","approvalPolicy":"on-request","sandbox":"workspace-write"}}"#]
        .map(codexValue)
}
private func codexTurn(_ id: Int, _ text: String, more: String = "", message: Int = 1) -> CodexAppServer.JSON? {
    codexValue(#"{"id":\#(id),"method":"turn/start","params":{"threadId":"\#(codexThread)","input":[{"type":"text","text":"\#(text)"}],\#(more)"clientUserMessageId":"message-\#(message)"}}"#)
}

private func codexNotes(_ chat: ChatTranscript) -> [String] {
    chat.turns.flatMap(\.items).compactMap { if case .notice(let note) = $0.content { note.text } else { nil } }
}
private func codexTool(_ chat: ChatTranscript, _ id: String) -> ChatToolCall? {
    if case .tool(let call)? = chat.item(id)?.content { return call }
    return nil
}
private func codexApproval(_ chat: ChatTranscript, _ id: String) -> ChatApproval? {
    if case .approval(let approval)? = chat.item(id)?.content { return approval }
    return nil
}

extension Tests {
    /// `CodexAppServerEngine`, driven by scripts that play the sessions of Tests/Fixtures/codex-app-server.
    static func chatCodexEngine() async throws {
        try chatCodexEngineWords()
        chatCodexEngineMapping()
        try await chatCodexEngineSession()
        try await chatCodexEngineApprovals()
        try await chatCodexEngineTools()
        try await chatCodexEngineChildren()
        try await chatCodexEngineOrder()
        try await chatCodexEngineFileChange()
        try await chatCodexEngineInterrupt()
        try await chatCodexEngineResume()
        try await chatCodexEngineCancel()
        try await chatCodexEngineEnds()
        try await chatCodexEngineHung()
        try await chatCodexEngineHooks()
    }

    // MARK: Hooks that wait for trust

    /// hooks/list and config/batchWrite as recorded/hooks-trust.jsonl has them: the run's hooks wait for trust, Trust and
    /// Continue has Codex write their hashes as its terminal's review does, and none waits after it.
    static func chatCodexEngineHooks() async throws {
        let recorded = try CodexScript.steps("recorded/hooks-trust.jsonl")
        let script = CodexScript(try CodexScript.handshake() + recorded)
        let (engine, _) = codexEngine(script)
        try await engine.start(ChatStart(folder: codexProject, model: codexModel, permission: .auto, resume: nil))
        check(script.written.count == 3, "Codex: nothing is asked of the hooks until the chat asks")
        let waiting = await engine.hooksToReview()
        check(waiting.map(\.event) == ["postToolUse", "userPromptSubmit", "stop"] && waiting.allSatisfy { $0.source == "sessionFlags" && !$0.changed }
              && waiting.first?.key == "/<session-flags>/config.toml:post_tool_use:0:0"
              && waiting.first?.hash == "sha256:74da5d62148226224341904b03395f0aacebd52a6723ff0493f31a4fbed89658"
              && waiting.last?.command == "printf '%s ' Stop >> $HOOKLOG; echo >> $HOOKLOG",
              "Codex: the thread's hooks that wait for trust, as hooks/list says them")
        try await engine.trustHooks(waiting)
        let after = await engine.hooksToReview()
        await engine.stop()
        let wanted = recorded.compactMap { step -> CodexAppServer.JSON? in
            if case .app(let line) = step { return codexValue(line) }
            return nil
        }
        check(after.isEmpty && Array(script.written.suffix(3)) == wanted && script.mismatches.isEmpty && script.done,
              "Codex: Trust and Continue writes their hashes into hooks.state with config/batchWrite, and then none waits: \(script.mismatches)")

        // Which hooks wait: the ones on, not an administrator's, never trusted or changed since, each once.
        let mixed = codexValue(#"{"data":[{"cwd":"/p","hooks":[{"key":"a","currentHash":"h1","eventName":"preToolUse","command":"one","source":"user","enabled":true,"isManaged":false,"trustStatus":"modified"},{"key":"b","currentHash":"h2","eventName":"stop","source":"project","enabled":true,"isManaged":false,"trustStatus":"trusted"},{"key":"c","currentHash":"h3","eventName":"stop","source":"mdm","enabled":true,"isManaged":true,"trustStatus":"managed"},{"key":"d","currentHash":"h4","eventName":"stop","source":"user","enabled":false,"isManaged":false,"trustStatus":"untrusted"}]},{"cwd":"/q","hooks":[{"key":"a","currentHash":"h1","eventName":"preToolUse","source":"user","enabled":true,"isManaged":false,"trustStatus":"modified"},{"key":"e","currentHash":"h5","eventName":"sessionStart","handlerType":"prompt","source":"plugin","enabled":true,"isManaged":false,"trustStatus":"untrusted"}]}]}"#)
        check(mixed.map(ChatHookTrust.codex) == [ChatHookTrust.Hook(key: "a", hash: "h1", event: "preToolUse", command: "one", source: "user", changed: true),
                                                 ChatHookTrust.Hook(key: "e", hash: "h5", event: "sessionStart", command: nil, source: "plugin")],
              "Codex: a trusted hook, an administrator's, one that is off and one listed twice do not wait")
        check(ChatHookTrust.event("postToolUse") == "PostToolUse" && ChatHookTrust.place("sessionFlags") == "Allowed until this chat ends"
              && ChatHookTrust.place("user") == "Your config.toml" && ChatHookTrust.place("cloudRequirements") == "cloudRequirements",
              "Codex: a hook's event and where it is set, in words for the person")

        // Codex refuses the write: the chat says why, in its words.
        let words = "Configuration was modified since last read. Fetch latest version and retry."
        let refusing = CodexScript(try CodexScript.handshake() + [
            .app(#"{"id":3,"method":"config/batchWrite","params":{}}"#),
            .server(#"{"id":3,"error":{"code":-32600,"message":"\#(words)"}}"#),
        ])
        let (refused, _) = codexEngine(refusing)
        try await refused.start(ChatStart(folder: codexProject, model: codexModel, permission: .auto, resume: nil))
        do {
            try await refused.trustHooks(waiting)
            check(false, "Codex: a write Codex refuses fails")
        } catch {
            check(error as? ChatEngineError == .refused(words), "Codex: a write Codex refuses fails in Codex's words: \(error)")
        }
        await refused.stop()
    }

    // MARK: A server that does not answer

    /// A request with no response in time, a turn that does not end when it is stopped, and a turn Codex begins by
    /// itself.
    static func chatCodexEngineHung() async throws {
        let hello = try CodexScript.handshake()
        guard let opening = hello.firstIndex(where: { if case .app(let line) = $0 { return line.contains(#""method":"thread/start""#) }; return false }) else {
            return check(false, "Codex: the handshake has a thread/start")
        }
        // thread/start has no response: the start fails in time, and the program is ended.
        let silent = CodexScript(Array(hello[...opening]))
        let waiting = CodexAppServerEngine(messages: "message", patience: .milliseconds(300)) { _, _ in silent.connection }
        let waitingWatch = CodexWatch(waiting, model: codexModel)
        do {
            try await waiting.start(ChatStart(folder: codexProject, model: codexModel, permission: .auto))
            check(false, "Codex: a start Codex does not answer fails in time")
        } catch {
            check(error as? ChatEngineError == .refused("Codex did not answer in time."), "Codex: a start Codex does not answer fails in time: \(error)")
        }
        var chat = await waitingWatch.wait()
        check(chat.session.status == .ended(error: "Codex did not answer in time.") && silent.log.last == "<stop>" && waitingWatch.done,
              "Codex: a start that fails in time ends the program, and says why: \(chat.session.status)")

        // turn/start has no response: the message is not sent, and the chat goes on.
        let mute = CodexScript(hello + [.app(#"{"id":3,"method":"turn/start","params":{}}"#)])
        let unanswered = CodexAppServerEngine(messages: "message", patience: .milliseconds(300)) { _, _ in mute.connection }
        let muteWatch = CodexWatch(unanswered, model: codexModel)
        try await unanswered.start(ChatStart(folder: codexProject, model: codexModel, permission: .auto))
        do {
            try await unanswered.send(ChatUserMessage(text: "Hello?"))
            check(false, "Codex: a message whose turn/start has no answer is refused in time")
        } catch {
            check(error as? ChatEngineError == .refused("Codex did not answer in time."), "Codex: a message whose turn/start has no answer is refused in time")
        }
        chat = await muteWatch.wait(.milliseconds(200))
        let users = chat.turns.flatMap(\.items).filter { if case .user = $0.content { true } else { false } }
        check(users.isEmpty && !muteWatch.done, "Codex: the message is not shown, and the program runs on: \(users.map(\.id))")
        await unanswered.stop()

        // turn/interrupt that ends nothing: after the grace the program is ended, as Ctrl+C ends Claude Code's.
        let turn = "019b3c2e-9000-7000-8000-0000000000aa"
        let stuck = CodexScript(hello + [
            .app(#"{"id":3,"method":"turn/start","params":{}}"#),
            .server(#"{"id":3,"result":{"turn":{"id":"\#(turn)","items":[],"status":"inProgress"}}}"#),
            .server(#"{"method":"turn/started","params":{"threadId":"\#(codexThread)","turn":{"id":"\#(turn)","items":[],"status":"inProgress"}}}"#),
            .app(#"{"id":4,"method":"turn/interrupt","params":{}}"#),
            .server(#"{"id":4,"result":{}}"#),
        ])
        let stubborn = CodexAppServerEngine(messages: "message", grace: .milliseconds(300)) { _, _ in stuck.connection }
        let stuckWatch = CodexWatch(stubborn, model: codexModel)
        try await stubborn.start(ChatStart(folder: codexProject, model: codexModel, permission: .auto))
        try await stubborn.send(ChatUserMessage(text: "Run forever"))
        _ = await stuckWatch.wait { $0.session.status == .working }
        await stubborn.interrupt()
        chat = await stuckWatch.wait()
        check(stuckWatch.done && chat.turns.first?.stop == .cancelled && chat.session.status == .ended(error: nil) && stuck.log.last == "<stop>"
              && chat.turns.flatMap(\.items).contains { if case .notice(let note) = $0.content { note.level == .warning && note.text.hasPrefix("Codex did not stop the turn") } else { false } },
              "Codex: a turn that does not stop when asked ends with the program, and the chat says so: \(chat.session.status)")

        // A turn Codex begins by itself, whose first word is a command's output: it is the open turn, which Stop stops.
        let own = "019b3c2e-9000-7000-8000-0000000000bb"
        let begun = CodexScript(hello + [
            .server(#"{"method":"item/commandExecution/outputDelta","params":{"threadId":"\#(codexThread)","turnId":"\#(own)","itemId":"call_x","delta":"building\n"}}"#),
            .app(#"{"id":3,"method":"turn/interrupt","params":{}}"#),
            .server(#"{"id":3,"result":{}}"#),
            .server(#"{"method":"turn/completed","params":{"threadId":"\#(codexThread)","turn":{"id":"\#(own)","items":[],"status":"interrupted"}}}"#),
            .server(#"{"method":"thread/tokenUsage/updated","params":{"threadId":"\#(codexThread)","turnId":"\#(own)","tokenUsage":{"total":{"totalTokens":1,"inputTokens":1,"cachedInputTokens":0,"outputTokens":0,"reasoningOutputTokens":0},"last":{"totalTokens":1,"inputTokens":1,"cachedInputTokens":0,"outputTokens":0,"reasoningOutputTokens":0},"modelContextWindow":1000}}}"#),
        ])
        let itself = CodexAppServerEngine(messages: "message") { _, _ in begun.connection }
        let itselfWatch = CodexWatch(itself, model: codexModel)
        try await itself.start(ChatStart(folder: codexProject, model: codexModel, permission: .auto))
        _ = await itselfWatch.wait { !$0.turns.isEmpty }
        await itself.interrupt()
        chat = await itselfWatch.wait(.seconds(1)) { $0.turns.first?.stop != nil }
        check(begun.written.last == codexValue(#"{"id":3,"method":"turn/interrupt","params":{"threadId":"\#(codexThread)","turnId":"\#(own)"}}"#)
              && chat.turns.map(\.id) == [own] && chat.turns.first?.stop == .cancelled,
              "Codex: what comes of a turn Codex began by itself opens it, Stop interrupts it, and what comes after its end opens none: \(chat.turns.map(\.id))")
        await itself.stop()
    }

    /// An engine that plays `script`, and what it was started with.
    private static func codexEngine(_ script: CodexScript) -> (CodexAppServerEngine, CodexStarts) {
        let started = CodexStarts()
        let engine = CodexAppServerEngine(messages: "message") { start, words in
            started.list.withLock { $0.append((words, start)) }
            return script.connection
        }
        return (engine, started)
    }

    // MARK: How it starts

    static func chatCodexEngineWords() throws {
        // A chat on pipes starts as a terminal chat on the same engine starts, with app-server for the terminal's words.
        let target = Recipe.Target(base: "http://127.0.0.1:8080", name: "oMLX")
        func plan(_ words: [String]) throws -> EngineRun.Plan {
            try Recipe.plan(EngineRun.Launch(tool: "codex", model: codexModel, words: words), target: target, context: 262144, models: [],
                            folder: URL(fileURLWithPath: NSTemporaryDirectory()), environment: [:])
        }
        let terminal = try plan(["resume", codexThread]), chat = try plan(CodexAppServerEngine.words)
        check(CodexAppServerEngine.words == ["app-server"] && chat.program == terminal.program && chat.environment == terminal.environment
              && Array(chat.arguments.dropLast()) == Array(terminal.arguments.dropLast(2)) && chat.arguments.last == "app-server"
              && chat.arguments.contains(#"model_provider="shellstar""#) && chat.arguments.contains(#"model_providers.shellstar.wire_api="responses""#)
              && chat.arguments.contains(#"model_providers.shellstar.env_key="SHELLSTAR_ENGINE_KEY""#)
              && chat.arguments.contains("model_context_window=262144"),
              "Codex: the app server gets the very -c words of a terminal chat, its provider among them, and app-server for the resume words")
    }

    static func chatCodexEngineMapping() {
        typealias Codex = CodexAppServerEngine
        let all: [ChatPermission] = [.ask, .acceptEdits, .plan, .auto, .bypass]
        check(all.map { Codex.policy($0)?.approval.rawValue ?? "" } == ["untrusted", "on-request", "on-request", "on-request", "never"]
              && all.map { Codex.policy($0)?.sandbox.rawValue ?? "" } == ["workspace-write", "workspace-write", "read-only", "workspace-write", "danger-full-access"],
              "Codex: each permission mode is an approval policy and a sandbox, and the setting that never asks is never with full access")
        let edits = Codex.Policy(approval: .onRequest, sandbox: .workspaceWrite)
        let odd = Codex.Policy(approval: .never, sandbox: .readOnly)
        check(Codex.permission(edits, asked: .acceptEdits) == .acceptEdits && Codex.permission(edits, asked: .plan) == .auto
              && Codex.permission(edits) == .auto && Codex.permission(odd).rawValue == "never read-only"
              && Codex.policy(ChatPermission(rawValue: "never read-only")) == odd
              && Codex.policy(ChatPermission(rawValue: "sometimes read-only")) == nil && Codex.policy(ChatPermission(rawValue: "dontAsk")) == nil,
              "Codex: a policy reads back as the mode it came from, a pair the app has no name for keeps Codex's words, and other words are none")
        check(Codex.policy(approval: .string("untrusted"), sandbox: .object(["type": .string("workspaceWrite"), "networkAccess": .bool(false)]))
              == Codex.Policy(approval: .untrusted, sandbox: .workspaceWrite)
              && Codex.policy(approval: .object(["granular": .object([:])]), sandbox: .object(["type": .string("readOnly")])) == nil
              && Codex.policy(approval: .string("never"), sandbox: .object(["type": .string("externalSandbox")])) == nil,
              "Codex: a thread's policy is read from its response, and finer rules or an outside sandbox are left as they are")

        let added = Codex.diffs([CodexAppServer.FileUpdate(path: "/p/new.txt", kind: .init(type: "add"), diff: "one\ntwo\n")])
        let gone = Codex.diffs([CodexAppServer.FileUpdate(path: "/p/old.txt", kind: .init(type: "delete"), diff: "x\n")])
        let moved = Codex.diffs([CodexAppServer.FileUpdate(path: "/p/a.txt", kind: .init(type: "update", movePath: "/p/b.txt"),
                                                            diff: "@@ -1 +1 @@\n-a\n+b\n")])
        check(added.first?.created == true && added.first?.added == 2 && added.first?.removed == 0
              && gone.first?.deleted == true && gone.first?.removed == 1 && gone.first?.created == false
              && moved.first?.path == "/p/b.txt" && moved.first?.oldPath == "/p/a.txt" && moved.first?.added == 1,
              "Codex: a file it adds or deletes comes as its text, a change as a unified diff, and a move keeps where the file was")
        let reading = codexValue(#"[{"type":"read","command":"cat a.txt","name":"a.txt","path":"/p/a.txt"}]"#)
        let searching = codexValue(#"[{"type":"search","command":"rg x","query":"x","path":null},{"type":"listFiles","command":"ls","path":"src"}]"#)
        check(Codex.sort(reading) == (.read, [ChatLocation(path: "/p/a.txt")]) && Codex.sort(searching).0 == .search
              && Codex.sort(searching).1 == [ChatLocation(path: "src")] && Codex.sort(nil).0 == .execute
              && Codex.sort(codexValue(#"[{"type":"read","command":"cat a","name":"a","path":"/a"},{"type":"unknown","command":"make"}]"#)).0 == .execute,
              "Codex: a command that only reads or searches is shown as such, with its files, and any other is a command")
        let counted = Codex.attempt(in: "stream error: retrying 2/5 in 400ms…")
        check(counted?.attempt == 2 && counted?.attempts == 5 && Codex.attempt(in: "stream disconnected") == nil
              && Codex.attempt(in: "ratio 7/3") == nil,
              "Codex: a retry's words count its tries when they say them")
        let message = ChatUserMessage(text: "Look", attachments: [ChatAttachment(path: "/p/shot.png", kind: .image),
                                                                   ChatAttachment(path: "/p/notes.md", kind: .file)])
        check(Codex.input(message) == [.text("Look"), .localImage(path: "/p/shot.png"), .text("/p/notes.md")]
              && Codex.input(ChatUserMessage(text: "")) == [],
              "Codex: a picture goes with the message as itself, and another file by its path")
    }

    // MARK: A session

    static func chatCodexEngineSession() async throws {
        // session.jsonl without its model list, and a second turn the server does not say the app's id in, which fails.
        let second = "019b3c2e-9000-7000-8000-00000000000a"
        var steps = try CodexScript.steps("session.jsonl").filter { step in
            if case .app(let line) = step { return !line.contains("model/list") }
            if case .server(let line) = step { return !line.hasPrefix(#"{"id":4,"#) }
            return true
        }
        steps += [
            .app(#"{"id":4,"method":"turn/start","params":{}}"#),
            .server(#"{"id":4,"result":{"turn":{"id":"\#(second)","items":[],"status":"inProgress"}}}"#),
            .server("not json, as a program's stray words"),
            .server(#"{"method":"turn/started","params":{"threadId":"\#(codexThread)","turn":{"id":"\#(second)","items":[],"status":"inProgress"}}}"#),
            .server(#"{"method":"item/completed","params":{"threadId":"\#(codexThread)","turnId":"\#(second)","item":{"type":"userMessage","id":"item-user-2","content":[{"type":"text","text":"And the hover state?"}]}}}"#),
            .server(#"{"method":"item/completed","params":{"threadId":"another-thread","turnId":"x","item":{"type":"agentMessage","id":"other","text":"A subagent's words"}}}"#),
            .server(#"{"method":"turn/completed","params":{"threadId":"\#(codexThread)","turn":{"id":"\#(second)","items":[],"status":"failed","error":{"message":"Context window exceeded","codexErrorInfo":"contextWindowExceeded"}}}}"#),
        ]
        let script = CodexScript(steps)
        let (engine, started) = codexEngine(script)
        let watch = CodexWatch(engine, model: codexModel)
        do { try await engine.send(ChatUserMessage(text: "too early")); check(false, "Codex: a message before the start is refused") }
        catch { check(error as? ChatEngineError == .notRunning, "Codex: a message before the start is refused") }
        try await engine.start(ChatStart(folder: codexProject, model: codexModel, permission: .auto, resume: nil))
        check(started.list.withLock { $0.map(\.0) } == [["app-server"]] && started.list.withLock { $0.first?.1.folder } == codexProject,
              "Codex: the program starts once, with the words of the app server, for the chat's folder")
        let opened = await watch.wait { $0.session.id != nil }
        check(watch.events.first == .session(id: codexThread, model: codexModel, permission: .auto) && opened.session.status == .idle,
              "Codex: the engine says the thread's id, its model and its permission once the thread is open")
        try await engine.setModel("Qwen4-35B-A3B-Dflash2")
        try await engine.send(ChatUserMessage(text: "Why does the contrast check fail?"))
        var chat = await watch.wait { $0.turns.first?.stop != nil }
        try await engine.send(ChatUserMessage(text: "And the hover state?"))
        chat = await watch.wait { $0.turns.count == 2 && $0.turns[1].stop != nil }
        await engine.stop()
        chat = await watch.wait()

        check(script.written == codexHello() + [
                codexTurn(3, "Why does the contrast check fail?", more: #""model":"Qwen4-35B-A3B-Dflash2","#),
                codexTurn(4, "And the hover state?", message: 2)]
              && script.log.last == "<stop>" && script.mismatches.isEmpty && script.done,
              "Codex: the engine writes initialize, initialized and thread/start, a turn with the model set since, a turn without it, and then stops")
        let first = chat.turns.first, items = first?.items ?? []
        check(chat.session.id == codexThread && chat.session.model == "Qwen4-35B-A3B-Dflash2" && chat.session.permission == .auto
              && chat.session.status == .ended(error: nil) && watch.done,
              "Codex: the session has the thread, the model set for the next turn and the permission, and ends with the program")
        check(chat.turns.count == 2 && first?.id == "019b3c2e-9000-7000-8000-000000000001" && first?.stop == .endTurn
              && items.map(\.id) == ["message-1", "item-reasoning-1", "item-agent-1"]
              && items.first?.content == .user(ChatUserMessage(text: "Why does the contrast check fail?"))
              && items[1].content == .thinking(ChatThinking(text: "The check compares grey-500 with the dark surface.",
                                                             summary: "Looking at the contrast tokens.", streaming: false))
              && items[2].content == .assistant(ChatText(text: "The secondary button is 3.9:1 on dark, and AA asks for 4.5:1.", streaming: false)),
              "Codex: a turn has the person's message once, the reasoning with its summary, and the answer whole")
        check(first?.usage == ChatUsage(input: 1850, cachedInput: 16384, output: 412, context: 18646, prompt: 18234, window: 262144) && chat.usage == first?.usage,
              "Codex: token usage has the prompt read anew and from the cache, the reply, the context and the model's window")
        check(chat.turns[1].id == second && chat.turns[1].items.map(\.id) == ["message-2"]
              && chat.turns[1].stop == .error("Context window exceeded") && chat.item("other") == nil,
              "Codex: a message said back without the app's id is not shown twice, a turn that fails says why, and another thread's words are not shown")
        do { try await engine.send(ChatUserMessage(text: "after the end")); check(false, "Codex: a message after the stop is refused") }
        catch { check(error as? ChatEngineError == .notRunning, "Codex: a message after the stop is refused") }
    }

    // MARK: Approvals

    static func chatCodexEngineApprovals() async throws {
        let script = CodexScript(try CodexScript.handshake() + CodexScript.steps("approvals.jsonl"))
        let (engine, _) = codexEngine(script)
        let watch = CodexWatch(engine, model: codexModel)
        try await engine.start(ChatStart(folder: codexProject, model: codexModel, permission: .auto, resume: nil))
        try await engine.send(ChatUserMessage(text: "Run the contrast check"))
        var chat = await watch.wait { $0.pendingApproval != nil }
        check(chat.pendingApproval?.id == "approval:call_1" && chat.session.status == .waitingApproval
              && chat.pendingApproval?.approval == ChatApproval(tool: "call_1", kind: .execute, summary: "Run npm run test:contrast",
                                                                options: [.once, .session, .always, .deny], rules: ["npm run test:contrast"])
              && codexTool(chat, "call_1")?.status == .pending && codexTool(chat, "call_1")?.kind == .execute,
              "Codex: a command's approval waits in the transcript, with the rule Codex proposes as Always, and its command waits too")
        do { try await engine.respond(to: "approval:nothing", with: .once); check(false, "Codex: an answer to nothing is refused") }
        catch { check(error as? ChatEngineError == .unknown("approval:nothing"), "Codex: an answer to nothing is refused") }
        try await engine.respond(to: "approval:call_1", with: .once)
        chat = await watch.wait { $0.pendingApproval?.id == "approval:call_2" }
        check(chat.pendingApproval?.approval.options == [.once, .session, .deny], "Codex: without a proposed rule there is no Always")
        do { try await engine.respond(to: "approval:call_2", with: .always); check(false, "Codex: Always without a rule is refused") }
        catch { check(error as? ChatEngineError == .unsupported("allow this from now on"), "Codex: Always without a rule is refused") }
        try await engine.respond(to: "approval:call_2", with: .deny)
        chat = await watch.wait { $0.turns.first?.stop != nil }
        await engine.stop()

        check(script.written == codexHello() + [
                codexTurn(3, "Run the contrast check"),
                codexValue(#"{"id":0,"result":{"decision":"accept"}}"#),
                codexValue(#"{"id":1,"result":{"decision":"decline"}}"#),
                codexValue(#"{"id":2,"result":{"action":"decline"}}"#)]
              && script.mismatches.isEmpty && script.done,
              "Codex: Once is accept and Deny decline, under the server's ids, and an MCP server's page to sign in on is declined at once")
        let ran = codexTool(chat, "call_1"), turned = codexTool(chat, "call_2")
        check(ran?.status == .failed && ran?.output == "> test:contrast\nbutton-secondary on dark: 3.9:1\n" && ran?.title == "npm run test:contrast"
              && ran?.arguments?["command"] as? String == "npm run test:contrast" && turned?.status == .failed && turned?.output == "",
              "Codex: the command that ran ends with its output and its exit status, and the one turned down did not run")
        check(codexApproval(chat, "approval:call_1")?.resolution == .chosen(.once) && codexApproval(chat, "approval:call_2")?.resolution == .chosen(.deny)
              && chat.turns.first?.stop == .endTurn, "Codex: each approval keeps its answer")
        let notes = codexNotes(chat)
        check(chat.turns.first?.items.count == 7 && notes.count == 1 && notes.first?.hasPrefix("The MCP server docs asked for something the Chat view can’t show: “Sign in to the docs server.”") == true,
              "Codex: what was answered with no without asking is said: \(notes)")
    }

    // MARK: MCP tools

    /// Codex 0.179.0 asks whether an MCP tool may run with `mcpServer/elicitation/request`, after the call has started. The
    /// lines are written after its source at tag rust-v0.179.0.
    static func chatCodexEngineTools() async throws {
        let turn = "019b3c2e-9000-7000-8000-0000000000aa"
        func call(_ id: String, _ server: String, _ tool: String, _ arguments: String, _ status: String, _ rest: String = #""result":null,"error":null"#,
                  method: String = "item/started") -> CodexScript.Step {
            .server(#"{"method":"\#(method)","params":{"threadId":"\#(codexThread)","turnId":"\#(turn)","item":{"type":"mcpToolCall","id":"\#(id)","server":"\#(server)","tool":"\#(tool)","status":"\#(status)","arguments":\#(arguments),\#(rest)}}}"#)
        }
        func ask(_ id: Int, _ server: String, _ tool: String, _ arguments: String, persist: String) -> CodexScript.Step {
            .server(#"{"id":\#(id),"method":"mcpServer/elicitation/request","params":{"threadId":"\#(codexThread)","turnId":"\#(turn)","serverName":"\#(server)","mode":"form","_meta":{"codex_approval_kind":"mcp_tool_call","persist":\#(persist),"tool_name":"\#(tool)","tool_params":\#(arguments)},"message":"Allow the \#(server) MCP server to run tool \"\#(tool)\"?","requestedSchema":{"type":"object","properties":{}}}}"#)
        }
        let open = #"{"url":"http://127.0.0.1:5173/products"}"#, first = #"{"title":"Broken cart"}"#, second = #"{"title":"Wrong price"}"#
        let both = #"["session","always"]"#, done = #""result":{"content":[{"type":"text","text":"Done"}]},"error":null"#
        let rejected = #""result":null,"error":{"message":"user rejected MCP tool call"}"#
        let script = CodexScript(try CodexScript.handshake() + codexRunning(turn) + [
            call("call_a", "shellstar_browser", "browser_open", open, "inProgress"),
            ask(0, "shellstar_browser", "browser_open", open, persist: both),
            .app(#"{"id":0,"result":{}}"#),
            call("call_a", "shellstar_browser", "browser_open", open, "completed", done, method: "item/completed"),
            // Two calls of one tool at once: the question is matched to the one with its arguments.
            call("call_b", "github", "create_issue", first, "inProgress"),
            call("call_c", "github", "create_issue", second, "inProgress"),
            ask(1, "github", "create_issue", second, persist: both),
            .app(#"{"id":1,"result":{}}"#),
            call("call_c", "github", "create_issue", second, "completed", done, method: "item/completed"),
            ask(2, "github", "create_issue", first, persist: "null"),
            .app(#"{"id":2,"result":{}}"#),
            call("call_b", "github", "create_issue", first, "failed", rejected, method: "item/completed"),
            .server(#"{"id":4,"method":"item/commandExecution/requestApproval","params":{"threadId":"\#(codexThread)","turnId":"\#(turn)","itemId":"call_d","approvalId":"stdin-1","kind":"writeStdin","command":"npm init","cwd":"/Users/person/project","startedAtMs":1}}"#),
            .app(#"{"id":4,"result":{}}"#),
            ask(3, "github", "list_issues", "{}", persist: #""session""#),
        ])
        let (engine, _) = codexEngine(script)
        let watch = CodexWatch(engine, model: codexModel)
        try await engine.start(ChatStart(folder: codexProject, model: codexModel, permission: .auto))
        try await engine.send(ChatUserMessage(text: "Go"))

        var chat = await watch.wait { $0.pendingApproval != nil }
        check(chat.pendingApproval?.approval == ChatApproval(tool: "call_a", kind: .other, summary: "Open 127.0.0.1:5173/products in the browser",
                                                             options: [.once, .session, .deny])
              && codexTool(chat, "call_a")?.status == .pending && chat.session.status == .waitingApproval,
              "Codex: whether an MCP tool may run is asked of the person, on the call it is about; the app's own browser is never saved in Codex's settings: \(String(describing: chat.pendingApproval))")
        try await engine.respond(to: chat.pendingApproval?.id ?? "", with: .session)

        chat = await watch.wait { $0.pendingApproval?.approval.tool == "call_c" }
        check(chat.pendingApproval?.approval == ChatApproval(tool: "call_c", kind: .other, summary: "Use create_issue (github)", detail: #"{"title":"Wrong price"}"#,
                                                             options: [.once, .session, .always, .deny]),
              "Codex: another server's tool says its name, its server and what it is given, and may be remembered as Codex offers: \(String(describing: chat.pendingApproval))")
        try await engine.respond(to: chat.pendingApproval?.id ?? "", with: .always)
        chat = await watch.wait { $0.pendingApproval?.approval.tool == "call_b" }
        check(chat.pendingApproval?.approval.options == [.once, .deny], "Codex: an answer Codex does not remember is not offered as one")
        try await engine.respond(to: chat.pendingApproval?.id ?? "", with: .deny)
        chat = await watch.wait { $0.pendingApproval?.approval.tool == "call_d" }
        check(chat.pendingApproval?.approval.summary == "Send input to npm init"
              && chat.pendingApproval?.approval.detail == "The command runs already. Codex does not say here what the input is.",
              "Codex: input for a command that runs says that the input is not known")
        try await engine.respond(to: chat.pendingApproval?.id ?? "", with: .once)
        chat = await watch.wait { $0.pendingApproval?.approval.summary == "Use list_issues (github)" }
        check(chat.pendingApproval?.approval.tool == nil && codexTool(chat, "call_a")?.status == .done && codexTool(chat, "call_c")?.output == "Done"
              && codexTool(chat, "call_b")?.denied == true,
              "Codex: a tool that was allowed runs, one the person said no to is denied, and a question about a call Codex did not say is asked too")
        await engine.interrupt()
        await watch.wait { $0.pendingApproval == nil }
        check(Array(script.written.dropFirst(4).prefix(5)) == [
                codexValue(#"{"id":0,"result":{"action":"accept","content":{},"_meta":{"persist":"session"}}}"#),
                codexValue(#"{"id":1,"result":{"action":"accept","content":{},"_meta":{"persist":"always"}}}"#),
                codexValue(#"{"id":2,"result":{"action":"decline"}}"#),
                codexValue(#"{"id":4,"result":{"decision":"accept"}}"#),
                codexValue(#"{"id":3,"result":{"action":"cancel"}}"#)],
              "Codex: a tool's answers go out as the elicitation's accept, decline and cancel, with how long they are remembered: \(script.log.dropFirst(4))")
        await engine.stop()

        // The rows, the same as Claude Code's and as the records give them.
        func row(_ id: String) -> [String] { codexTool(chat, id).map { [ChatToolWords.verb($0), ChatToolWords.title($0, folder: codexProject)] } ?? [] }
        check(row("call_a") == ["Opened", "127.0.0.1:5173/products"] && row("call_c") == ["create_issue", "github · Wrong price"],
              "Codex: an MCP tool's row says what it did in the browser, or its name once with its server and what it is about: \(row("call_a")) \(row("call_c"))")
        let records = [#"{"type":"session_meta","payload":{"id":"x","cwd":"/p"}}"#, #"{"type":"event_msg","payload":{"type":"task_started","turn_id":"t"}}"#,
                       #"{"type":"event_msg","payload":{"type":"user_message","message":"Go"}}"#,
                       #"{"type":"response_item","payload":{"type":"function_call","name":"create_issue","namespace":"mcp__github__","arguments":"{\"title\":\"Wrong price\"}","call_id":"h1"}}"#,
                       #"{"type":"response_item","payload":{"type":"function_call_output","call_id":"h1","output":"Done"}}"#,
                       #"{"type":"event_msg","payload":{"type":"item_completed","item":{"type":"McpToolCall","id":"h2","server":"shellstar_browser","tool":"browser_click","arguments":{"ref":"e12"},"status":"completed","result":{"content":[{"type":"text","text":"Clicked: button \"Add Mug to Cart\" [e12]"}]}}}}"#,
                       #"{"type":"response_item","payload":{"type":"function_call","name":"spawn_agent","arguments":"{\"message\":\"Check the prices\"}","call_id":"h3"}}"#]
        var past = ChatTranscript(session: ChatSession(harness: "codex", folder: "/p", model: "", permission: .ask))
        for event in CodexHistory.events(records.map { Substring($0) }) { past.apply(event) }
        let rows = ["h1", "h2", "h3"].map { id in codexTool(past, id).map { ChatToolWords.verb($0) + " | " + ChatToolWords.title($0, folder: "/p") } ?? "" }
        check(rows[0] == "create_issue | github · Wrong price" && rows[1] == "Clicked | Add Mug to Cart" && rows[2].hasSuffix("| Check the prices"),
              "Codex: the records' MCP tools and subagents read as they did live: \(rows)")
    }

    /// A turn of the app's that has begun.
    private static func codexRunning(_ turn: String) -> [CodexScript.Step] {
        [.app(#"{"id":3,"method":"turn/start","params":{}}"#),
         .server(#"{"id":3,"result":{"turn":{"id":"\#(turn)","items":[],"status":"inProgress"}}}"#),
         .server(#"{"method":"turn/started","params":{"threadId":"\#(codexThread)","turn":{"id":"\#(turn)","items":[],"status":"inProgress"}}}"#)]
    }
    private static func codexEnded(_ turn: String, thread: String = codexThread) -> CodexScript.Step {
        .server(#"{"method":"turn/completed","params":{"threadId":"\#(thread)","turn":{"id":"\#(turn)","items":[],"status":"completed"}}}"#)
    }

    // MARK: Subagents

    /// A subagent works in a thread of its own and asks from there, also after the main turn has ended.
    static func chatCodexEngineChildren() async throws {
        let turn = "019b3c2e-9000-7000-8000-0000000000aa", child = "019c0000-0000-7000-8000-00000000c41d", childTurn = "019c0000-0000-7000-8000-0000000c1aa1"
        func change(_ method: String, _ status: String) -> CodexScript.Step {
            .server(#"{"method":"\#(method)","params":{"threadId":"\#(child)","turnId":"\#(childTurn)","item":{"type":"fileChange","id":"call_child","changes":[{"path":"/Users/person/project/a.txt","kind":{"type":"add"},"diff":"x\n"}],"status":"\#(status)"}}}"#)
        }
        let spawns = #"{"type":"collabAgentToolCall","id":"call_spawn","tool":"spawnAgent","status":"completed","senderThreadId":"\#(codexThread)","receiverThreadIds":["\#(child)"],"prompt":"Write a.txt","agentsStates":{}}"#
        let spawned: CodexScript.Step = .server(#"{"method":"item/completed","params":{"threadId":"\#(codexThread)","turnId":"\#(turn)","item":\#(spawns)}}"#)
        let begins: [CodexScript.Step] = [
            .server(#"{"method":"turn/started","params":{"threadId":"\#(child)","turn":{"id":"\#(childTurn)","items":[],"status":"inProgress"}}}"#), change("item/started", "inProgress")]
        let asks: CodexScript.Step = .server(#"{"id":0,"method":"item/fileChange/requestApproval","params":{"threadId":"\#(child)","turnId":"\#(childTurn)","itemId":"call_child","startedAtMs":1,"reason":"It is a new file.","grantRoot":"/Users/person/project/docs"}}"#)
        let answer: CodexScript.Step = .app(#"{"id":0,"result":{}}"#)
        let finishes = [change("item/completed", "completed"), codexEnded(childTurn, thread: child)]
        func started(_ steps: [CodexScript.Step]) async throws -> (CodexAppServerEngine, CodexScript, CodexWatch) {
            let script = CodexScript(try CodexScript.handshake() + codexRunning(turn) + steps)
            let (engine, _) = codexEngine(script)
            let watch = CodexWatch(engine, model: codexModel)
            try await engine.start(ChatStart(folder: codexProject, model: codexModel, permission: .ask))
            try await engine.send(ChatUserMessage(text: "Use a subagent"))
            return (engine, script, watch)
        }

        // A command of a subagent's that Codex told nothing of before it asks: the card has the command and its folder.
        do {
            let (engine, script, watch) = try await started([spawned, begins[0],
                .server(#"{"id":0,"method":"item/commandExecution/requestApproval","params":{"threadId":"\#(child)","turnId":"\#(childTurn)","itemId":"call_run","command":"make","cwd":"/Users/person/elsewhere","startedAtMs":1}}"#), answer])
            let chat = await watch.wait { $0.pendingApproval != nil && script.waiting != nil }
            check(ChatToolWords.circumstances(codexTool(chat, "call_run"), harness: "codex", folder: codexProject) == "Runs in /Users/person/elsewhere."
                  && codexTool(chat, "call_run")?.title == "make",
                  "Codex: a subagent's command says the other folder it runs in: \(String(describing: codexTool(chat, "call_run")))")
            await engine.stop()
        }

        // The main turn ends while the subagent waits: it stays open until the person has answered and the change is made.
        do {
            let (engine, script, watch) = try await started([spawned] + begins + [asks, codexEnded(turn), answer] + finishes)
            let chat = await watch.wait { $0.pendingApproval != nil && script.waiting != nil }
            let approval = chat.pendingApproval?.approval
            check(approval?.summary == "Edit a.txt" && approval?.tool == "call_child"
                  && approval?.detail == "A subagent asks.\nIt is a new file.\nIt asks to write in docs for the rest of the chat.",
                  "Codex: what a subagent asks about says so, with the files, the reason and the folder it asks for: \(String(describing: approval))")
            check(chat.item("call_child")?.parent == "call_spawn" && codexTool(chat, "call_child")?.diffs.count == 1
                  && codexTool(chat, "call_spawn").map { ChatToolWords.verb($0) + " " + $0.title } == "Delegated Write a.txt",
                  "Codex: the subagent's change belongs to the call that started it")
            try? await Task.sleep(for: .milliseconds(50))
            check(watch.chat.turns.count == 1 && watch.chat.turns.first?.stop == nil && watch.chat.pendingApproval != nil,
                  "Codex: a turn whose subagent still waits for the person does not end over the card")
            try await engine.respond(to: chat.pendingApproval?.id ?? "", with: .once)
            let after = await watch.wait { $0.turns.first?.stop != nil }
            check(script.written.last == codexValue(#"{"id":0,"result":{"decision":"accept"}}"#) && codexTool(after, "call_child")?.status == .done
                  && after.turns.first?.stop == .endTurn && after.turns.count == 1 && after.session.status == .idle,
                  "Codex: once it is answered and done, the turn ends as it had")
            await engine.stop()
        }
        // The subagent asks once the reply is over: it works, so the turn is open still, and Stop ends both.
        do {
            let (engine, script, watch) = try await started([spawned, codexEnded(turn)] + begins + [asks, answer, .app(#"{"id":4,"method":"turn/interrupt","params":{}}"#), .server(#"{"id":4,"result":{}}"#),
                .server(#"{"method":"turn/completed","params":{"threadId":"\#(child)","turn":{"id":"\#(childTurn)","items":[],"status":"interrupted"}}}"#),
                .app(#"{"id":5,"method":"thread/backgroundTerminals/clean","params":{}}"#), .server(#"{"id":5,"result":{}}"#)])
            let chat = await watch.wait { $0.pendingApproval != nil }
            check(chat.turns.count == 1 && chat.session.status == .waitingApproval && chat.item("call_child")?.parent == "call_spawn", "Codex: a subagent that asks once the reply is over does so in the same turn")
            await engine.interrupt()
            let after = await watch.wait { $0.turns.last?.stop != nil }
            check(after.turns.map(\.stop) == [.cancelled] && script.log.contains { $0.contains(#""decision":"cancel""#) } && script.mismatches.isEmpty,
                  "Codex: Stop refuses it and ends the subagent, and with it the turn: \(script.mismatches)")
            await engine.stop()
        }
        // One that Codex never said who started asks when no turn runs: a turn of its own holds the card, and Stop ends it.
        do {
            let (engine, script, watch) = try await started([codexEnded(turn)] + begins + [asks, answer, .app(#"{"id":4,"method":"turn/interrupt","params":{}}"#)])
            let chat = await watch.wait { $0.pendingApproval != nil }
            check(chat.turns.count == 2 && chat.turns.first?.stop == .endTurn && chat.session.status == .waitingApproval
                  && chat.turns.last?.items.first?.id == "call_child", "Codex: a subagent that asks between turns is heard")
            await engine.interrupt()
            let after = await watch.wait { $0.turns.last?.stop != nil }
            check(after.turns.last?.stop == .cancelled && after.session.status == .idle && script.log.contains { $0.contains(#""decision":"cancel""#) }
                  && script.log.contains { $0.contains("turn/interrupt") && $0.contains(childTurn) && $0.contains(child) },
                  "Codex: Stop refuses it, stops the subagent's turn and ends the one that was open for it")
            await engine.stop()
        }
        // Codex goes on by itself while the subagent waits: the card comes along.
        do {
            let next = "019b3c2e-9000-7000-8000-0000000000bb"
            let (engine, script, watch) = try await started(begins + [asks, codexEnded(turn),
                .server(#"{"method":"turn/started","params":{"threadId":"\#(codexThread)","turn":{"id":"\#(next)","items":[],"status":"inProgress"}}}"#), answer]
                + finishes + [codexEnded(next)])
            let chat = await watch.wait { $0.turns.count == 2 && $0.pendingApproval != nil }
            check(chat.turns.first?.stop == .endTurn && chat.turns.last?.items.contains { $0.id == chat.pendingApproval?.id } == true,
                  "Codex: a turn that begins meanwhile has the subagent's question asked again")
            try await engine.respond(to: chat.pendingApproval?.id ?? "", with: .once)
            let after = await watch.wait { $0.turns.last?.stop != nil && $0.turns.count == 2 }
            check(script.done && script.mismatches.isEmpty && after.session.status == .idle && codexTool(after, "call_child")?.status == .done,
                  "Codex: and answered there")
            await engine.stop()
        }
        // What a subagent does without asking stays its own.
        do {
            let (engine, _, watch) = try await started(begins + finishes + [codexEnded(turn)])
            let chat = await watch.wait { $0.turns.first?.stop != nil }
            check(chat.item("call_child") == nil && chat.turns.count == 1, "Codex: a subagent's work that asks nothing is not shown")
            await engine.stop()
        }
    }

    // MARK: Steering, modes and long lines

    static func chatCodexEngineOrder() async throws {
        let turn = "019b3c2e-9000-7000-8000-0000000000aa", hello = try CodexScript.handshake()
        // The turn's end right behind the answer to a steered message.
        var left = 0
        for _ in 0 ..< 20 {
            let script = CodexScript(hello + codexRunning(turn) + [.app(#"{"id":4,"method":"turn/steer","params":{}}"#),
                                                                   .server(#"{"id":4,"result":{"turnId":"\#(turn)"}}"#), codexEnded(turn)])
            let (engine, _) = codexEngine(script)
            let watch = CodexWatch(engine, model: codexModel)
            try await engine.start(ChatStart(folder: codexProject, model: codexModel, permission: .ask))
            try await engine.send(ChatUserMessage(text: "One"))
            await watch.wait { $0.session.status == .working }
            let joined = try await engine.steer(ChatUserMessage(text: "Two"))
            await engine.stop()
            let chat = await watch.wait()
            let said = chat.turns.first?.items.compactMap { if case .user(let message) = $0.content { message.text } else { nil } }
            if !joined || chat.turns.count != 1 || said != ["One", "Two"] { left += 1 }
        }
        check(left == 0, "Codex: a message put into a turn that ends right after is in that turn, and begins none: \(left) of 20 did")

        // A mode chosen while a turn runs, and a review after one was chosen.
        do {
            let script = CodexScript(hello + codexRunning(turn))
            let (engine, _) = codexEngine(script)
            let watch = CodexWatch(engine, model: codexModel)
            try await engine.start(ChatStart(folder: codexProject, model: codexModel, permission: .auto))
            check(await !engine.waitsForTurn, "Codex: a new thread has the chat's mode")
            try await engine.send(ChatUserMessage(text: "One"))
            await watch.wait { $0.session.status == .working }
            try await engine.setPermission(.plan)
            let chat = await watch.wait { !codexNotes($0).isEmpty }
            check(codexNotes(chat) == ["Read Only counts from your next message. The turn that runs keeps the mode it began in."],
                  "Codex: a mode chosen while a turn runs says when it counts: \(codexNotes(chat))")
            check(await engine.waitsForTurn, "Codex: a review after the mode changed would run in the old one, and the chat is told")
            try await engine.setPermission(.auto)
            check(await !engine.waitsForTurn, "Codex: and not once the mode is back as it was")
            await engine.stop()
        }
        // So the chat starts Codex again in the new mode before a review.
        do {
            let servers = [try CodexAnswers(), try CodexAnswers()]
            var made = 0
            let conversation = ChatSessionController(harness: "codex", folder: codexProject, model: codexModel, permission: .bypass) { _ in
                made += 1
                let connection = servers[min(made, 2) - 1].connection
                return CodexAppServerEngine(messages: "message") { _, _ in connection }
            }
            conversation.begin()
            _ = await until { conversation.running }
            try await conversation.setPermission(.plan)
            try await conversation.setModel("another")
            try await conversation.review(.object(["type": .string("uncommittedChanges")]))
            let wrote = servers.map { server in server.log.withLock { $0 }.filter { $0.contains("thread/start") || $0.contains("thread/resume") || $0.contains("review/start") } }
            check(made == 2 && wrote[0].count == 1 && wrote[0][0].contains("danger-full-access")
                  && wrote[1].count == 2 && wrote[1][0].contains("thread/resume") && wrote[1][0].contains(#""read-only""#) && wrote[1][1].contains("review/start"),
                  "Codex: a review after Read Only was chosen runs in Read Only: \(wrote)")
            check(await (conversation.runningEngine as? CodexAppServerEngine)?.chosenModel == "another", "Codex: a model chosen for the next message stays chosen")
            await conversation.end()
        }
        // A line that is too long is passed over, and said.
        do {
            let (output, more) = AsyncStream.makeStream(of: ChatPipe.Output.self)
            let engine = CodexAppServerEngine(messages: "message", patience: .milliseconds(200)) { _, _ in
                CodexAppServerEngine.Connection(output: output, send: { _ in true }, stop: { more.yield(.ended(0)); more.finish() })
            }
            let watch = CodexWatch(engine, model: codexModel)
            more.yield(.overlong(70 << 20))
            try? await engine.start(ChatStart(folder: codexProject, model: codexModel, permission: .ask))
            let chat = await watch.wait { !codexNotes($0).isEmpty }
            check(codexNotes(chat).first == "Codex sent a line of 70 MB, too long to read. It was passed over.", "Codex: a line too long to read is said: \(codexNotes(chat))")
            await engine.stop()
        }
    }

    // MARK: A file change

    static func chatCodexEngineFileChange() async throws {
        let script = CodexScript(try CodexScript.handshake() + CodexScript.steps("file-change.jsonl"))
        let (engine, _) = codexEngine(script)
        let watch = CodexWatch(engine, model: codexModel)
        try await engine.start(ChatStart(folder: codexProject, model: codexModel, permission: .auto, resume: nil))
        try await engine.send(ChatUserMessage(text: "Use grey-600 for it"))
        var chat = await watch.wait { $0.pendingApproval != nil }
        check(chat.pendingApproval?.id == "approval:call_4"
              && chat.pendingApproval?.approval == ChatApproval(tool: "call_4", kind: .edit, summary: "Edit tokens/color.json", options: [.once, .session, .deny]),
              "Codex: a file change's approval names the file in the project")
        try await engine.respond(to: "approval:call_4", with: .session)
        chat = await watch.wait { $0.turns.first?.stop != nil }
        await engine.stop()

        check(script.written == codexHello() + [codexTurn(3, "Use grey-600 for it"), codexValue(#"{"id":3,"result":{"decision":"acceptForSession"}}"#)]
              && script.mismatches.isEmpty && script.done,
              "Codex: For This Chat is acceptForSession")
        let edit = codexTool(chat, "call_4"), turn = chat.turns.first
        check(edit?.kind == .edit && edit?.status == .done && edit?.title == "tokens/color.json"
              && edit?.diffs.map(\.path) == ["/Users/person/project/tokens/color.json"] && edit?.diffs.first?.added == 1 && edit?.diffs.first?.removed == 1
              && edit?.locations == [ChatLocation(path: "/Users/person/project/tokens/color.json")],
              "Codex: a file change is an edit with the file's diff")
        check(chat.plan == [ChatTodo(text: "Change the token", status: .active), ChatTodo(text: "Run the check again", status: .pending)]
              && turn?.diffs.map(\.path) == ["tokens/color.json"] && turn?.diffs.first?.added == 1 && turn?.stop == .endTurn,
              "Codex: the turn's plan has its steps, and the turn's diff its files")
    }

    // MARK: An interrupt

    static func chatCodexEngineInterrupt() async throws {
        let script = CodexScript(try CodexScript.handshake() + CodexScript.steps("interrupt.jsonl"))
        let (engine, _) = codexEngine(script)
        let watch = CodexWatch(engine, model: codexModel)
        try await engine.start(ChatStart(folder: codexProject, model: codexModel, permission: .auto, resume: nil))
        do { try await engine.setPermission(ChatPermission(rawValue: "dontAsk")); check(false, "Codex: a mode it has no words for is refused") }
        catch { check(error as? ChatEngineError == .unsupported("run in the permission mode “dontAsk”"), "Codex: a mode it has no words for is refused") }
        try await engine.setPermission(.bypass)
        try await engine.send(ChatUserMessage(text: "Start the dev server"))
        var chat = await watch.wait { codexTool($0, "call_5")?.output.isEmpty == false }
        let retried = chat.turns.first?.items.compactMap { item -> ChatNote? in if case .notice(let note) = item.content { return note }; return nil }
        check(retried == [ChatNote(level: .warning, text: "stream disconnected before completion", retry: .init(attempt: 1))]
              && chat.session.status == .working && chat.session.permission == .bypass,
              "Codex: an error the server tries again after is a notice of the retry, and the turn works on")
        await engine.interrupt()
        chat = await watch.wait { $0.turns.first?.stop != nil }
        await engine.stop()
        chat = await watch.wait()

        check(script.written == codexHello() + [
                codexTurn(3, "Start the dev server", more: #""approvalPolicy":"never","sandboxPolicy":{"type":"dangerFullAccess"},"#),
                codexValue(#"{"id":4,"method":"turn/interrupt","params":{"threadId":"\#(codexThread)","turnId":"019b3c2e-9000-7000-8000-000000000004"}}"#),
                codexValue(#"{"id":5,"method":"thread/backgroundTerminals/list","params":{"threadId":"\#(codexThread)"}}"#)]
              && script.mismatches.isEmpty && script.done,
              "Codex: the permission set since goes with the next turn as a policy and a sandbox, and Stop is turn/interrupt for the turn")
        check(chat.turns.first?.stop == .cancelled && codexTool(chat, "call_5")?.status == .cancelled
              && codexTool(chat, "call_5")?.output == "ready on http://localhost:5173\n" && chat.session.status == .ended(error: nil),
              "Codex: a stopped turn ends cancelled, with what its command printed")
        try await chatCodexEngineOutlived()
    }

    /// A Codex without the list of its background terminals: the app ends the command's processes, and only where that
    /// fails the chat says that it still runs, with a Stop of its own.
    static func chatCodexEngineOutlived() async throws {
        let all = try CodexScript.steps("interrupt.jsonl"), turn = "019b3c2e-9000-7000-8000-000000000004"
        guard let list = all.firstIndex(where: { if case .app(let line) = $0 { line.contains("backgroundTerminals/list") } else { false } }) else { return check(false, "Codex: the list is asked for") }
        let stopped = [CodexScript.Step.server(#"{"id":9,"error":{"code":-32600,"message":"Invalid request: unknown variant `thread/backgroundTerminals/list`"}}"#),
                       .server(#"{"id":8,"result":{}}"#),
                       .server(#"{"method":"turn/completed","params":{"threadId":"\#(codexThread)","turn":{"id":"\#(turn)","items":[],"status":"interrupted"}}}"#)]
        for ends in [true, false] {
            let script = CodexScript(try CodexScript.handshake() + all[...list] + stopped), asked = Shared<[String]>([]), ending = Shared(ends)
            let engine = CodexAppServerEngine(messages: "message", patience: .seconds(1)) { _, _ in
                var connection = script.connection
                connection.end = { command in asked.set(asked.get() + [command]); return ending.get() }
                return connection
            }
            let watch = CodexWatch(engine, model: codexModel)
            try await engine.start(ChatStart(folder: codexProject, model: codexModel, permission: .bypass, resume: nil))
            try await engine.send(ChatUserMessage(text: "Start the dev server"))
            _ = await watch.wait { codexTool($0, "call_5")?.output.isEmpty == false }
            await engine.interrupt()
            @Sendable func note(_ chat: ChatTranscript) -> ChatNote? { chat.turns.flatMap(\.items).lazy.compactMap { if case .notice(let note) = $0.content, $0.id == "runs:call_5" { note } else { nil } }.last }
            if ends {
                _ = await watch.wait { _ in !asked.get().isEmpty }
                try await Task.sleep(for: .milliseconds(60))
                check(asked.get() == ["npm run dev"] && note(watch.chat) == nil && codexTool(watch.chat, "call_5")?.status == .cancelled,
                      "Codex: without its list the app ends the command by its processes, and it reads Stopped: \(asked.get())")
            } else {
                let chat = await watch.wait { note($0) != nil }
                check(note(chat) == ChatNote(level: .warning, text: "Codex ended the turn, but this command still runs: npm run dev", running: "call_5"),
                      "Codex: a command that nothing ends is named, with a Stop: \(note(chat)?.text ?? "none")")
                check(await !engine.end(command: "call_5") && note(watch.chat)?.running == "call_5", "Codex: that Stop leaves the note while it still runs")
                ending.set(true)
                let ended = await engine.end(command: "call_5"), after = await watch.wait { note($0)?.running == nil }
                check(ended && note(after) == ChatNote(level: .info, text: "Stopped: npm run dev"), "Codex: and says so once it has ended: \(note(after)?.text ?? "none")")
            }
            await engine.stop()
        }

        // A server that runs on when its turn has ended: its line says so until Codex says how it ended, and has a Stop.
        let handed = all[..<(all.firstIndex { if case .app(let line) = $0 { line.contains("turn/interrupt") } else { false } } ?? all.endIndex)]
        let done = CodexScript.Step.server(#"{"method":"turn/completed","params":{"threadId":"\#(codexThread)","turn":{"id":"\#(turn)","items":[],"status":"completed"}}}"#)
        func over(_ status: String, _ exit: Int) -> CodexScript.Step {
            .server(#"{"method":"item/completed","params":{"threadId":"\#(codexThread)","turnId":"\#(turn)","item":{"type":"commandExecution","id":"call_5","command":"npm run dev","status":"\#(status)","exitCode":\#(exit)}}}"#)
        }
        let listed = [CodexScript.Step.app(#"{"id":9,"method":"thread/backgroundTerminals/list","params":{"threadId":"\#(codexThread)"}}"#),
                      .server(#"{"id":9,"result":{"data":[{"itemId":"call_5","processId":"77","command":"npm run dev","cwd":"/p"}],"nextCursor":null}}"#),
                      .app(#"{"id":10,"method":"thread/backgroundTerminals/terminate","params":{"threadId":"\#(codexThread)","processId":"77"}}"#), .server(#"{"id":10,"result":{"terminated":true}}"#), over("failed", -1)]
        // Codex's two words on a Stop, in either order, and its end even before the list; and a server that ends cleanly then.
        let turned = Array(listed[..<3]) + [over("failed", -1), listed[3]], early = [listed[0], over("failed", -1), listed[1]], clean = Array(listed[..<4]) + [over("completed", 0)]
        for (more, stops, status) in [([over("completed", 0)], false, ChatToolCall.Status.done), ([over("failed", 1)], false, .failed), ([over("failed", 143)], false, .cancelled),
                                      (listed, true, .cancelled), (turned, true, .cancelled), (early, true, .cancelled), (clean, true, .cancelled)] {
            let script = CodexScript(try CodexScript.handshake() + handed + [done] + (stops ? more : []))
            let engine = CodexAppServerEngine(messages: "message", patience: .seconds(2)) { _, _ in script.connection }
            let watch = CodexWatch(engine, model: codexModel)
            try await engine.start(ChatStart(folder: codexProject, model: codexModel, permission: .bypass, resume: nil))
            try await engine.send(ChatUserMessage(text: "Start the dev server"))
            let chat = await watch.wait { $0.turns.first?.stop != nil }
            check(chat.turns.first?.stop == .endTurn && codexTool(chat, "call_5")?.status == .runsOn, "Codex: a command that outlives its turn still runs: \(codexTool(chat, "call_5").map { "\($0.status)" } ?? "none")")
            if stops {
                let ended = await engine.end(command: "call_5")
                check(ended && script.mismatches.isEmpty && script.done, "Codex: Stop on its line has Codex end it: \(script.mismatches.prefix(1))")
            } else { for case .server(let line) in more { script.say(line) } }
            let after = await watch.wait { codexTool($0, "call_5")?.status != .runsOn }
            check(codexTool(after, "call_5")?.status == status && !after.turns.flatMap(\.items).contains { if case .notice(let note) = $0.content { note.running != nil } else { false } },
                  "Codex: and says what came of it: \(codexTool(after, "call_5").map { "\($0.status)" } ?? "none") for \(status)")
            // One word for it from the first moment on, and nothing else in between.
            var passing = ChatTranscript(session: after.session), seen: [ChatToolCall.Status] = []
            for event in watch.events {
                passing.apply(event)
                if let now = codexTool(passing, "call_5")?.status, now != seen.last { seen.append(now) }
            }
            check(seen.suffix(2) == [.runsOn, status], "Codex: from still running to that at once: \(seen.map { "\($0)" }.joined(separator: ", "))")
            await engine.stop()
        }

        // When a command began, by Codex's own clock: the word of it may come long after.
        let clocked = CodexScript(try CodexScript.handshake() + codexRunning(turn) + [
            .server(#"{"method":"item/started","params":{"threadId":"\#(codexThread)","turnId":"\#(turn)","startedAtMs":1700000000250,"item":{"type":"commandExecution","id":"call_t","command":"make","status":"inProgress"}}}"#), done])
        let clock = CodexAppServerEngine(messages: "message", patience: .seconds(2)) { _, _ in clocked.connection }, heard = CodexWatch(clock, model: codexModel)
        try await clock.start(ChatStart(folder: codexProject, model: codexModel, permission: .auto))
        try await clock.send(ChatUserMessage(text: "Go"))
        _ = await heard.wait { $0.turns.first?.stop != nil }
        let began = heard.events.lazy.compactMap { if case .toolUpdated("call_t", let update) = $0 { update.began } else { nil } }.first
        check(began == Date(timeIntervalSince1970: 1_700_000_000.25), "Codex: when a command began is known by its own clock: \(began.map { "\($0.timeIntervalSince1970)" } ?? "none")")
        await clock.stop()

        // By its shell, which has the command as its last word, below Codex's program and nowhere else.
        let table = ProcessTree.table()
        if let own = table.first(where: { $0.pid == getpid() }), let above = table.first(where: { $0.pid == own.parent }) {
            let words: (pid_t) -> [String] = { $0 == own.pid ? ["/bin/zsh", "-lc", "npm run dev"] : ["other"] }
            check(CodexCommands.shells(of: "npm run dev", below: above.pid, in: table, words: words) == [own]
                  && CodexCommands.shells(of: "npm run", below: above.pid, in: table, words: words).isEmpty
                  && CodexCommands.shells(of: "npm run dev", below: own.pid, in: table, words: words).isEmpty, "Codex: a command's shell is known by its last word, below Codex")
        }
        let shell = Process(), project = fm.temporaryDirectory
        shell.executableURL = URL(fileURLWithPath: "/bin/zsh")
        shell.arguments = ["-lc", "sleep 41; true"]
        shell.currentDirectoryURL = project
        try shell.run()
        let gone = await CodexCommands.end("sleep 41; true", below: getpid())
        check(gone && !shell.isRunning || { shell.waitUntilExit(); return gone }(), "Codex: and it ends with what it started")
    }

    // MARK: Resume

    static func chatCodexEngineResume() async throws {
        // resume.jsonl without its two resumes that fail.
        let steps = try CodexScript.steps("resume.jsonl").filter { step in
            switch step {
            case .app(let line), .server(let line), .error(let line): !line.hasPrefix(#"{"id":3,"#) && !line.hasPrefix(#"{"id":4,"#)
            }
        }
        let script = CodexScript(steps, effort: "high")
        let (engine, _) = codexEngine(script)
        let watch = CodexWatch(engine, model: "other-model")
        try await engine.start(ChatStart(folder: codexProject, model: "other-model", permission: .auto, resume: codexThread))
        var chat = await watch.wait { $0.turns.first?.stop != nil }
        check(chat.session.id == codexThread && chat.session.model == codexModel && chat.session.status == .idle
              && chat.turns.map(\.id) == ["019b3c2e-9000-7000-8000-000000000001"] && chat.turns.first?.stop == .endTurn
              && chat.turns.first?.items.map(\.id) == ["item-user-1", "item-agent-1"]
              && chat.item("item-user-1")?.content == .user(ChatUserMessage(text: "Why does the contrast check fail?")),
              "Codex: a resumed thread keeps its model and shows the turns it had")
        let clock = ContinuousClock(), end = clock.now + .seconds(5)
        while engine.effortStanding.own == nil, clock.now < end { try await Task.sleep(for: .milliseconds(5)) }
        check(engine.effortStanding == .init(now: nil, own: "high", returns: true),
              "Codex: a thread gone on with says the effort it was left at, here none, and Codex's settings say its own: \(engine.effortStanding)")
        try await engine.send(ChatUserMessage(text: "And on light?"))
        chat = await watch.wait { $0.turns.count == 2 && $0.turns[1].stop != nil }
        await engine.stop()
        check(script.written == [codexHello()[0], codexHello()[1],
                                 codexValue(#"{"id":2,"method":"thread/resume","params":{"threadId":"\#(codexThread)","approvalPolicy":"on-request","sandbox":"workspace-write"}}"#),
                                 codexTurn(3, "And on light?")]
              && script.mismatches.isEmpty && script.done,
              "Codex: a thread is resumed by its id with the chat's permission, and goes on with a turn")
        check(chat.turns[1].items.map(\.id) == ["message-1", "item-agent-5"] && chat.turns[1].stop == .endTurn
              && chat.usage?.context == 19110 && chat.usage?.window == 262144,
              "Codex: the resumed thread's new turn comes after the earlier ones")

        // A thread whose provider is no longer set up does not open, and the chat ends with Codex's reason.
        let all = try CodexScript.steps("resume.jsonl")
        let failing = CodexScript(Array(all[0 ..< 3]) + all.filter { step in
            if case .app(let line) = step { return line.hasPrefix(#"{"id":3,"#) }
            if case .server(let line) = step { return line.hasPrefix(#"{"id":3,"#) }
            return false
        })
        let (lost, _) = codexEngine(failing)
        let lostWatch = CodexWatch(lost, model: codexModel)
        let words = "This chat uses model provider “omlx”, which is no longer configured. Restore this provider’s configuration to continue."
        do {
            try await lost.start(ChatStart(folder: codexProject, model: codexModel, permission: .auto, resume: "019a1111-2222-7333-8444-555566667777"))
            check(false, "Codex: a thread that cannot be resumed does not start")
        } catch {
            check(error as? ChatEngineError == .refused(words), "Codex: a thread that cannot be resumed does not start, in Codex's words")
        }
        let gone = await lostWatch.wait()
        check(gone.session.status == .ended(error: words) && lostWatch.done && failing.log.last == "<stop>" && failing.mismatches.isEmpty,
              "Codex: the chat whose thread did not open ends with why, and its program is stopped")
    }

    // MARK: What waits when the turn stops

    static func chatCodexEngineCancel() async throws {
        // approvals.jsonl up to its first approval, which the person stops the turn over, and then the chat.
        let asked = try CodexScript.handshake() + Array(CodexScript.steps("approvals.jsonl").prefix(6))
        let turn = "019b3c2e-9000-7000-8000-000000000002"
        let stopping = CodexScript(asked + [
            .app(#"{"id":0,"result":{"decision":"cancel"}}"#),
            .app(#"{"id":4,"method":"turn/interrupt","params":{}}"#),
            .server(#"{"id":4,"result":{}}"#),
            .server(#"{"method":"serverRequest/resolved","params":{"threadId":"\#(codexThread)","requestId":0}}"#),
            .server(#"{"method":"turn/completed","params":{"threadId":"\#(codexThread)","turn":{"id":"\#(turn)","items":[],"status":"interrupted"}}}"#),
        ])
        let (engine, _) = codexEngine(stopping)
        let watch = CodexWatch(engine, model: codexModel)
        try await engine.start(ChatStart(folder: codexProject, model: codexModel, permission: .auto, resume: nil))
        try await engine.send(ChatUserMessage(text: "Run the contrast check"))
        await watch.wait { $0.pendingApproval != nil }
        await engine.interrupt()
        var chat = await watch.wait { $0.turns.first?.stop != nil }
        await engine.stop()
        check(Array(stopping.written.suffix(2)) == [codexValue(#"{"id":0,"result":{"decision":"cancel"}}"#),
                                             codexValue(#"{"id":4,"method":"turn/interrupt","params":{"threadId":"\#(codexThread)","turnId":"\#(turn)"}}"#)]
              && stopping.log.last == "<stop>" && stopping.mismatches.isEmpty && stopping.done,
              "Codex: Stop cancels the approval that waits before it interrupts the turn")
        check(codexApproval(chat, "approval:call_1")?.resolution == .cancelled && chat.turns.first?.stop == .cancelled
              && codexTool(chat, "call_1")?.status == .cancelled,
              "Codex: the cancelled approval and its command end with the turn")

        // The chat closed while an approval waits: it is cancelled, and nothing is left waiting.
        let closing = CodexScript(asked + [.app(#"{"id":0,"result":{"decision":"cancel"}}"#)])
        let (closed, _) = codexEngine(closing)
        let closedWatch = CodexWatch(closed, model: codexModel)
        try await closed.start(ChatStart(folder: codexProject, model: codexModel, permission: .auto, resume: nil))
        try await closed.send(ChatUserMessage(text: "Run the contrast check"))
        await closedWatch.wait { $0.pendingApproval != nil }
        await closed.stop()
        chat = await closedWatch.wait()
        check(Array(closing.log.suffix(2)) == [#"{"id":0,"result":{"decision":"cancel"}}"#, "<stop>"] && closing.mismatches.isEmpty && closing.done
              && codexApproval(chat, "approval:call_1")?.resolution == .cancelled && chat.session.status == .ended(error: nil) && closedWatch.done,
              "Codex: closing the chat answers the approval that waits with cancel, then ends the program")
        do { try await closed.respond(to: "approval:call_1", with: .once); check(false, "Codex: an approval of a closed chat takes no answer") }
        catch { check(error as? ChatEngineError == .unknown("approval:call_1"), "Codex: an approval of a closed chat takes no answer") }
    }

    // MARK: How the program ends

    static func chatCodexEngineEnds() async throws {
        // It fails as it starts: what it said on standard error becomes a notice, and the chat ends with its exit status.
        let crashing = CodexScript([
            .app(#"{"id":1,"method":"initialize","params":{}}"#),
            .server("Loading the model…"),
            .error("thread 'main' panicked at app-server/src/lib.rs:12:5:"),
            .error("note: run with `RUST_BACKTRACE=1` to display a backtrace"),
        ], end: 101)
        let (engine, _) = codexEngine(crashing)
        let watch = CodexWatch(engine, model: codexModel)
        do {
            try await engine.start(ChatStart(folder: codexProject, model: codexModel, permission: .auto, resume: nil))
            check(false, "Codex: a program that ends as it starts does not start")
        } catch {
            check(error as? ChatEngineError == .refused("Codex stopped (exit code 101)."), "Codex: a program that ends as it starts says how it ended")
        }
        let chat = await watch.wait()
        let notes = chat.turns.flatMap(\.items).compactMap { item -> ChatNote? in if case .notice(let note) = item.content { return note }; return nil }
        check(notes == [ChatNote(level: .error, text: "thread 'main' panicked at app-server/src/lib.rs:12:5:\nnote: run with `RUST_BACKTRACE=1` to display a backtrace")]
              && chat.session.status == .ended(error: "Codex stopped (exit code 101).") && watch.done,
              "Codex: standard error is a notice of a program that ended in an error, and stray lines on its output are passed over")

        // It ends well: what it said on standard error stays out of the chat.
        let quiet = CodexScript(try CodexScript.handshake() + [
            .app(#"{"id":3,"method":"turn/start","params":{}}"#),
            .server(#"{"id":3,"result":{"turn":{"id":"last","items":[],"status":"inProgress"}}}"#),
            .error("WARN codex_core: a warning nobody needs"),
        ], end: 0)
        let (calm, _) = codexEngine(quiet)
        let calmWatch = CodexWatch(calm, model: codexModel)
        try await calm.start(ChatStart(folder: codexProject, model: codexModel, permission: .auto, resume: nil))
        try? await calm.send(ChatUserMessage(text: "Bye"))
        let after = await calmWatch.wait()
        check(after.session.status == .ended(error: nil) && after.turns.flatMap(\.items).map(\.id) == ["message-1"]
              && after.turns.first?.stop == .cancelled && calmWatch.done,
              "Codex: a program that ends well leaves no notice, and the turn it left ends cancelled")
        do { try await calm.setModel("x"); check(false, "Codex: an engine whose program has gone takes no model") }
        catch { check(error as? ChatEngineError == .notRunning, "Codex: an engine whose program has gone takes no model") }

        // A Codex with no sign-in and no key on OpenAI's own provider, as 0.179.0 ends its turn after its retries (VM,
        // 2026-12-21): the turn's error is OpenAI's 401, and the card for it is a sign-in's.
        let refused = "unexpected status 401 Unauthorized: Missing bearer or basic authentication in header, url: https://api.openai.com/v1/responses"
        let unsigned = CodexScript(try CodexScript.handshake() + [
            .app(#"{"id":3,"method":"turn/start","params":{}}"#),
            .server(#"{"id":3,"result":{"turn":{"id":"unsigned","items":[],"status":"inProgress"}}}"#),
            .server(#"{"method":"turn/started","params":{"threadId":"\#(codexThread)","turn":{"id":"unsigned","items":[],"status":"inProgress"}}}"#),
            .server(#"{"method":"error","params":{"error":{"message":"\#(refused)","codexErrorInfo":{"httpConnectionFailed":{"httpStatusCode":401}}},"willRetry":false,"threadId":"\#(codexThread)","turnId":"unsigned"}}"#),
            .server(#"{"method":"turn/completed","params":{"threadId":"\#(codexThread)","turn":{"id":"unsigned","items":[],"status":"failed","error":{"message":"\#(refused)","codexErrorInfo":{"httpConnectionFailed":{"httpStatusCode":401}}}}}}"#),
        ])
        let (signIn, _) = codexEngine(unsigned)
        let signInWatch = CodexWatch(signIn, model: codexModel)
        try await signIn.start(ChatStart(folder: codexProject, model: codexModel, permission: .auto, resume: nil))
        try await signIn.send(ChatUserMessage(text: "Say hello"))
        let failed = await signInWatch.wait { $0.turns.first?.stop != nil }
        let blocks = ChatBlock.of(failed.turns)
        check(failed.turns.first?.stop == .error(refused) && blocks.last == .problem(turn: failed.turns.first?.id ?? "", .signIn(refused))
              && !blocks.contains { if case .notice(_, let note) = $0 { note.level == .error } else { false } },
              "Codex: a turn OpenAI refused for want of a sign-in has the sign-in card, in place of the error's note: \(blocks)")
        await signIn.stop()

        // A reply that reached the longest it may be, as 0.179.0 tells of an engine's `response.incomplete` (VM, 2026-12-22): the card with Continue, and
        // no note beside it. Its records say it too.
        let sentence = "Incomplete response returned, reason: max_output_tokens"
        let short = CodexScript(try CodexScript.handshake() + [
            .app(#"{"id":3,"method":"turn/start","params":{}}"#),
            .server(#"{"id":3,"result":{"turn":{"id":"cut","items":[],"status":"inProgress"}}}"#),
            .server(#"{"method":"turn/started","params":{"threadId":"\#(codexThread)","turn":{"id":"cut","items":[],"status":"inProgress"}}}"#),
            .server(#"{"method":"item/started","params":{"threadId":"\#(codexThread)","turnId":"cut","item":{"type":"agentMessage","id":"half","text":""}}}"#),
            .server(#"{"method":"item/agentMessage/delta","params":{"threadId":"\#(codexThread)","turnId":"cut","itemId":"half","delta":"The first half"}}"#),
            .server(#"{"method":"error","params":{"error":{"message":"\#(sentence)","codexErrorInfo":"other"},"willRetry":false,"threadId":"\#(codexThread)","turnId":"cut"}}"#),
            .server(#"{"method":"turn/completed","params":{"threadId":"\#(codexThread)","turn":{"id":"cut","items":[],"status":"failed","error":{"message":"\#(sentence)","codexErrorInfo":"other"}}}}"#),
        ])
        let (limited, _) = codexEngine(short)
        let limitedWatch = CodexWatch(limited, model: codexModel)
        try await limited.start(ChatStart(folder: codexProject, model: codexModel, permission: .auto, resume: nil))
        try await limited.send(ChatUserMessage(text: "Write a book"))
        let half = ChatBlock.of(await limitedWatch.wait { $0.turns.first?.stop != nil }.turns)
        check(half.last.map { if case .problem(_, .cut) = $0 { true } else { false } } == true && half.contains { if case .text(_, let text) = $0 { text.text == "The first half" } else { false } }
              && !half.contains { if case .notice = $0 { true } else { false } }, "Codex: a reply that was cut at its longest has the card for it, and no note: \(half)")
        await limited.stop()
        for (error, stop) in [(#","error":{"message":"\#(sentence)","codex_error_info":"other"}"#, ChatTurn.Stop.maxTokens), ("", .endTurn),
                              (#","error":{"message":"stream disconnected before completion","codex_error_info":"other"}"#, .error("stream disconnected before completion"))] {
            var past = ChatTranscript(session: ChatSession(harness: "codex", folder: codexProject, model: codexModel, permission: .auto))
            for event in CodexHistory.events([
                #"{"timestamp":"2026-12-22T09:03:11.400Z","type":"event_msg","payload":{"type":"task_started","turn_id":"cut"}}"#,
                #"{"timestamp":"2026-12-22T09:03:11.489Z","type":"event_msg","payload":{"type":"item_completed","turn_id":"cut","item":{"type":"UserMessage","id":"u","content":[{"type":"text","text":"Write a book"}]}}}"#,
                #"{"timestamp":"2026-12-22T09:03:11.536Z","type":"event_msg","payload":{"type":"item_completed","turn_id":"cut","item":{"type":"AgentMessage","id":"half","content":[{"type":"Text","text":"The first half"}]}}}"#,
                #"{"timestamp":"2026-12-22T09:03:11.545Z","type":"event_msg","payload":{"type":"task_complete","turn_id":"cut","last_agent_message":null\#(error)}}"#,
            ].map { Substring($0) }) { past.apply(event) }
            check(past.turns.last?.stop == stop, "Codex: and so after the app has been quit, and one that failed reads as failed: \(String(describing: past.turns.last?.stop))")
        }
        codexTakesIn()
    }

    /// Messages that a turn took in while it ran, read back from its records: 0.179.0 writes each into the turn, which it ends once (VM, 2026-12-28).
    @MainActor private static func codexTakesIn() {
        func line(_ second: Int, _ type: String, _ payload: [String: Any]) -> Substring {
            Substring(String(decoding: try! JSONSerialization.data(withJSONObject: ["timestamp": String(format: "2026-12-28T09:00:%02d.000Z", second), "type": type, "payload": payload]), as: UTF8.self))
        }
        func begins(_ second: Int, _ turn: String) -> Substring { line(second, "event_msg", ["type": "task_started", "turn_id": turn]) }
        func ends(_ second: Int, _ turn: String) -> Substring { line(second, "event_msg", ["type": "task_complete", "turn_id": turn]) }
        func asks(_ second: Int, _ turn: String, _ text: String) -> Substring {
            line(second, "event_msg", ["type": "item_completed", "turn_id": turn, "item": ["type": "UserMessage", "id": "u\(second)", "content": [["type": "text", "text": text]]]])
        }
        func says(_ second: Int, _ text: String) -> Substring { line(second, "response_item", ["type": "message", "role": "assistant", "id": "m\(second)", "content": [["type": "output_text", "text": text]]]) }
        func runs(_ second: Int, _ command: String) -> [Substring] {
            [line(second, "response_item", ["type": "function_call", "name": "exec_command", "call_id": "c\(second)", "arguments": #"{"cmd":"\#(command)"}"#]),
             line(second, "response_item", ["type": "function_call_output", "call_id": "c\(second)", "output": "Chunk ID: 1\nWall time: 1.0 seconds\nProcess exited with code 0\nOutput:\n"])]
        }
        func read(_ lines: [Substring]) -> [ChatTurn] {
            var past = ChatTranscript(session: ChatSession(harness: "codex", folder: codexProject, model: codexModel, permission: .auto))
            for event in CodexHistory.events(lines) { past.apply(event) }
            return past.turns
        }
        func shape(_ turns: [ChatTurn]) -> [[String]] {
            turns.map { turn in turn.items.map { item in
                switch item.content {
                case .user(let message): "> " + message.text
                case .assistant(let text): text.text
                case .tool(let call): "$ " + call.title
                default: "?"
                }
            } + [turn.stop == .endTurn ? "whole" : turn.stop == .cancelled ? "stopped" : "\(String(describing: turn.stop))"] }
        }
        let whole = [begins(0, "t"), asks(0, "t", "Wait")] + runs(5, "sleep 5") + [asks(6, "t", "And then?")] + runs(9, "sleep 3") + [asks(10, "t", "Go on"), asks(11, "t", "Go on"), says(17, "Both."), ends(17, "t")]
        let turns = read(whole), got = shape(turns)
        check(got == [["> Wait", "$ sleep 5", "> And then?", "$ sleep 3", "> Go on", "> Go on", "Both.", "whole"]], "Codex: a turn that took messages in is one after the app has been quit, and was not stopped: \(got)")
        let took = turns.first.flatMap { turn in turn.began.flatMap { began in turn.ended?.timeIntervalSince(began) } }
        check(took == 17, "And its time is all of it: \(String(describing: took))")
        // What a version before kept of such a turn, as one that was stopped, with the reply.
        let kept = KeptTurn.turns([KeptTurn(prompt: "Wait", reply: "Both.", stop: "cancelled")]), again = shape(ChatSessionController.carried(kept, into: turns).turns)
        check(again.count == 1 && again.joined().count { $0 == "Both." } == 1, "The reply stands once: \(again)")
        let cut = shape(read([begins(0, "t"), asks(0, "t", "Wait")] + runs(5, "sleep 5") + [asks(6, "t", "And then?"), begins(20, "next"), asks(20, "next", "Again"), says(21, "Here."), ends(21, "next")]))
        check(cut == [["> Wait", "$ sleep 5", "> And then?", "stopped"], ["> Again", "Here.", "whole"]], "One whose end Codex never wrote down was stopped, and the next begins with its own words: \(cut)")
        let twice = shape(read([begins(0, "t"), line(0, "event_msg", ["type": "user_message", "message": "Wait"]), asks(0, "t", "Wait"), says(1, "Yes."),
                                line(2, "event_msg", ["type": "user_message", "message": "More"]), asks(2, "t", "More"), says(3, "Done."), ends(3, "t")]))
        check(twice == [["> Wait", "Yes.", "> More", "Done.", "whole"]], "Words that are written down as an event and as an item stand once: \(twice)")
    }
}
