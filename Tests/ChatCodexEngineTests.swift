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
    }
    private let state: Mutex<State>
    /// The exit status the program ends with once every step has been played, or nil to run until it is stopped.
    private let end: Int32?
    let output: AsyncStream<ChatPipe.Output>
    private let continuation: AsyncStream<ChatPipe.Output>.Continuation

    init(_ steps: [Step], end: Int32? = nil) {
        state = Mutex(State(steps: steps))
        self.end = end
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
            state.log.append(line)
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
    [#"{"id":1,"method":"initialize","params":{"clientInfo":{"name":"shellstar","title":"\#(appName)","version":"\#(version)"},"capabilities":{"experimentalApi":false}}}"#,
     #"{"method":"initialized"}"#,
     #"{"id":2,"method":"thread/start","params":{"model":"\#(codexModel)","cwd":"\#(codexProject)","approvalPolicy":"on-request","sandbox":"workspace-write"}}"#]
        .map(codexValue)
}
private func codexTurn(_ id: Int, _ text: String, more: String = "", message: Int = 1) -> CodexAppServer.JSON? {
    codexValue(#"{"id":\#(id),"method":"turn/start","params":{"threadId":"\#(codexThread)","input":[{"type":"text","text":"\#(text)"}],\#(more)"clientUserMessageId":"message-\#(message)"}}"#)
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
        check(first?.usage == ChatUsage(input: 1850, cachedInput: 16384, output: 412, context: 18646, window: 262144) && chat.usage == first?.usage,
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
                                                                options: [.once, .session, .always, .deny])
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
                codexValue(#"{"id":2,"error":{"code":-32601,"message":"\#(appName) does not answer mcpServer/elicitation/request."}}"#)]
              && script.mismatches.isEmpty && script.done,
              "Codex: Once is accept and Deny decline, under the server's ids, and a request the engine does not know is refused at once")
        let ran = codexTool(chat, "call_1"), turned = codexTool(chat, "call_2")
        check(ran?.status == .failed && ran?.output == "> test:contrast\nbutton-secondary on dark: 3.9:1\n" && ran?.title == "npm run test:contrast"
              && ran?.arguments?["command"] as? String == "npm run test:contrast" && turned?.status == .failed && turned?.output == "",
              "Codex: the command that ran ends with its output and its exit status, and the one turned down did not run")
        check(codexApproval(chat, "approval:call_1")?.resolution == .chosen(.once) && codexApproval(chat, "approval:call_2")?.resolution == .chosen(.deny)
              && chat.turns.first?.items.map(\.id) == ["message-1", "call_1", "approval:call_1", "call_2", "approval:call_2", "item-agent-2"]
              && chat.turns.first?.stop == .endTurn,
              "Codex: each approval keeps its answer, and the refused request leaves nothing in the transcript")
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
                codexValue(#"{"id":4,"method":"turn/interrupt","params":{"threadId":"\#(codexThread)","turnId":"019b3c2e-9000-7000-8000-000000000004"}}"#)]
              && script.mismatches.isEmpty && script.done,
              "Codex: the permission set since goes with the next turn as a policy and a sandbox, and Stop is turn/interrupt for the turn")
        check(chat.turns.first?.stop == .cancelled && codexTool(chat, "call_5")?.status == .failed
              && codexTool(chat, "call_5")?.output == "ready on http://localhost:5173\n" && chat.session.status == .ended(error: nil),
              "Codex: a stopped turn ends cancelled, with what its command printed")
    }

    // MARK: Resume

    static func chatCodexEngineResume() async throws {
        // resume.jsonl without its two resumes that fail.
        let steps = try CodexScript.steps("resume.jsonl").filter { step in
            switch step {
            case .app(let line), .server(let line), .error(let line): !line.hasPrefix(#"{"id":3,"#) && !line.hasPrefix(#"{"id":4,"#)
            }
        }
        let script = CodexScript(steps)
        let (engine, _) = codexEngine(script)
        let watch = CodexWatch(engine, model: "other-model")
        try await engine.start(ChatStart(folder: codexProject, model: "other-model", permission: .auto, resume: codexThread))
        var chat = await watch.wait { $0.turns.first?.stop != nil }
        check(chat.session.id == codexThread && chat.session.model == codexModel && chat.session.status == .idle
              && chat.turns.map(\.id) == ["019b3c2e-9000-7000-8000-000000000001"] && chat.turns.first?.stop == .endTurn
              && chat.turns.first?.items.map(\.id) == ["item-user-1", "item-agent-1"]
              && chat.item("item-user-1")?.content == .user(ChatUserMessage(text: "Why does the contrast check fail?")),
              "Codex: a resumed thread keeps its model and shows the turns it had")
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
    }
}
