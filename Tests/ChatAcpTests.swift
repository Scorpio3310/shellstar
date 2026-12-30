import Foundation
import Synchronization

// The ACP engine on sessions recorded from the real harnesses in the VM, against a canned chat completions server:
// Tests/Fixtures/acp. Each recording is two programs, "= <status>" between them: a new session, then the same one
// loaded by its id in a program of its own. "> " lines are what the app wrote (a driver of the research's), "< " lines
// the agent's, "! " lines its standard error, "# " notes. The engine is driven the way the Chat view drives it, and has
// to write what the recording's app wrote, request for request. The agents' own descriptions of their commands, modes,
// settings and sign-in methods, and their plan-mode instructions, are replaced by placeholders that keep the shape
// ("Bundled command 12.", "A mode 3."); the names stay.

/// An ACP agent's side of one program of a recording, played to the engine.
final class AcpScript: Sendable {
    enum Step: Sendable, Equatable {
        /// What the engine is to write next.
        case app(String)
        /// A line of the agent's standard output.
        case agent(String)
        /// A line of its standard error.
        case error(String)
    }
    private struct State {
        var steps: [Step]
        var next = 0
        /// The recording's ids of the app's requests, for the engine's.
        var ids: [String: AcpJSON] = [:]
        var log: [String] = []
        var mismatches: [String] = []
        var ended = false
        var stops = 0
    }
    private let state: Mutex<State>
    private let end: Int32?
    let output: AsyncStream<ChatPipe.Output>
    private let continuation: AsyncStream<ChatPipe.Output>.Continuation

    init(_ steps: [Step], end: Int32? = nil) {
        state = Mutex(State(steps: steps))
        self.end = end
        (output, continuation) = AsyncStream.makeStream(of: ChatPipe.Output.self)
        state.withLock { play(&$0) }
    }

    /// The programs of a recording, each as its steps.
    static func programs(_ name: String) throws -> [[Step]] {
        let text = try String(contentsOfFile: "Tests/Fixtures/acp/" + name + ".jsonl", encoding: .utf8)
        var programs: [[Step]] = [[]]
        for line in text.split(separator: "\n") {
            if line.hasPrefix("= ") { programs.append([]); continue }
            if line.hasPrefix("> ") { programs[programs.count - 1].append(.app(String(line.dropFirst(2)))) }
            if line.hasPrefix("< ") { programs[programs.count - 1].append(.agent(String(line.dropFirst(2)))) }
            if line.hasPrefix("! ") { programs[programs.count - 1].append(.error(String(line.dropFirst(2)))) }
        }
        return programs.filter { !$0.isEmpty }
    }

    var connection: AcpEngine.Connection {
        AcpEngine.Connection(output: output, send: { self.take($0) }, stop: { self.stop() })
    }
    var log: [String] { state.withLock { $0.log } }
    var mismatches: [String] { state.withLock { $0.mismatches } }
    var done: Bool { state.withLock { $0.next == $0.steps.count } }
    var stops: Int { state.withLock { $0.stops } }
    var position: Int { state.withLock { $0.next } }

    /// A session's modes as its agent says them in the answer that opens it, in the one the app puts Ask First in, and the
    /// model it runs, by the agent's id for it. No `model`: the script says the agent's models itself.
    static func asking(_ harness: String, model: String? = "demo-model") -> String {
        let id = AcpHarness.modes(harness).first { $0.nearest == .ask }?.id ?? "default"
        return #""modes":{"currentModeId":"\#(id)","availableModes":[{"id":"\#(id)","name":"Default"}]}"# + (model.map { "," + running($0, harness) } ?? "")
    }
    /// The models of an agent that has only `model`, which it runs.
    static func running(_ model: String, _ harness: String) -> String {
        let id = switch harness {
        case "goose": model
        case "vibe": "shellstar-" + model
        case "qwen": "$runtime|openai|\(model)(openai)"
        case "hermes": "custom:" + model
        default: "shellstar/" + model
        }
        return #""models":{"currentModelId":"\#(id)","availableModels":[{"modelId":"\#(id)","name":"\#(model)"}]}"#
    }
    /// The line of the app's the session waits at, nil once it waits for none.
    var waiting: String? {
        state.withLock { state in
            guard !state.ended, state.next < state.steps.count, case .app(let line) = state.steps[state.next] else { return nil }
            return line
        }
    }

    private func take(_ data: Data) -> Bool {
        state.withLock { state in
            guard !state.ended else { return false }
            let line = String(decoding: data, as: UTF8.self)
            state.log.append(line)
            guard state.next < state.steps.count, case .app(let expected) = state.steps[state.next] else {
                state.mismatches.append("not in the session: " + line)
                return true
            }
            if let problem = Self.differs(line, from: expected) { state.mismatches.append(problem) }
            if let wanted = AcpJSON.parse(expected), wanted["method"] != nil, let id = wanted["id"],
               let given = AcpJSON.parse(line)?["id"] {
                state.ids[id.text] = given
            }
            state.next += 1
            play(&state)
            return true
        }
    }

    /// What is wrong with a line the engine wrote, for the one the app wrote: a request of another method, or with
    /// other words where they count; an answer to another request, or another answer.
    static func differs(_ line: String, from expected: String) -> String? {
        guard let wrote = AcpJSON.parse(line), let wanted = AcpJSON.parse(expected) else { return "unreadable: \(line)" }
        let problem = "wanted \(expected), got \(line)"
        if let method = wanted["method"] {
            guard wrote["method"] == method, (wrote["id"] == nil) == (wanted["id"] == nil) else { return problem }
            let have = wrote["params"], want = wanted["params"]
            switch method.string {
            case "session/prompt":
                return Acp.text(have?["prompt"]) == Acp.text(want?["prompt"]) ? nil : problem
            case "session/set_mode":
                return have?["modeId"] == want?["modeId"] ? nil : problem
            case "session/set_config_option":
                return have?["configId"] == want?["configId"] && have?["value"] == want?["value"] ? nil : problem
            case "session/new", "session/load":
                return have?["sessionId"] == want?["sessionId"] && (want?["mcpServers"] == nil || have?["mcpServers"] == want?["mcpServers"]) ? nil : problem
            case "session/cancel":
                return have?["sessionId"] == want?["sessionId"] ? nil : problem
            default:
                return nil
            }
        }
        guard wrote["method"] == nil, wrote["id"] == wanted["id"] else { return problem }
        if let outcome = wanted["result"]?["outcome"] {
            return wrote["result"]?["outcome"] == outcome ? nil : problem
        }
        return wrote["error"]?["code"] == wanted["error"]?["code"] ? nil : problem
    }

    private func play(_ state: inout State) {
        while state.next < state.steps.count {
            switch state.steps[state.next] {
            case .app: return
            case .agent(let line): continuation.yield(.line(Self.renumber(line, state.ids)))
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
            state.stops += 1
            guard !state.ended else { return }
            state.ended = true
            continuation.yield(.ended(128 + SIGHUP))
            continuation.finish()
        }
    }

    /// An answer under the engine's id for the request the recording numbered otherwise.
    private static func renumber(_ line: String, _ ids: [String: AcpJSON]) -> Data {
        guard case .object(var members)? = AcpJSON.parse(line), members["method"] == nil, let id = members["id"],
              let given = ids[id.text] else { return Data(line.utf8) }
        members["id"] = given
        return Data(AcpJSON.object(members).text.utf8)
    }
}

/// What an engine says, added up as the Chat view adds it up.
final class AcpWatch: Sendable {
    private struct State {
        var chat: ChatTranscript
        var events: [ChatEvent] = []
        var done = false
    }
    private let state: Mutex<State>

    init(_ engine: AcpEngine, folder: String = acpProject, permission: ChatPermission = .ask) {
        state = Mutex(State(chat: ChatTranscript(session: ChatSession(harness: engine.harness, folder: folder, model: "demo-model",
                                                                      permission: permission))))
        let events = engine.events
        Task.detached { [self] in
            for await event in events { state.withLock { $0.events.append(event); $0.chat.apply(event) } }
            state.withLock { $0.done = true }
        }
    }
    var chat: ChatTranscript { state.withLock { $0.chat } }
    var events: [ChatEvent] { state.withLock { $0.events } }
    var done: Bool { state.withLock { $0.done } }

    /// Waits until no event has come for a moment.
    func quiet(_ still: Duration = .milliseconds(40), limit: Duration = .seconds(3)) async {
        let clock = ContinuousClock(), end = clock.now + limit
        var count = events.count, since = clock.now
        while clock.now < end, !done {
            try? await Task.sleep(for: .milliseconds(5))
            let now = events.count
            if now != count { count = now; since = clock.now } else if clock.now - since >= still { return }
        }
    }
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

let acpProject = "/Users/someone/shellstar-check/chat-spike/harnesses/proj"

/// A program of a recording played to an engine, and what came of it.
struct AcpReplay {
    var script: AcpScript
    var watch: AcpWatch
    var engine: AcpEngine
    var chat: ChatTranscript { watch.chat }
    var faithful: Bool { script.mismatches.isEmpty && script.done }
    var problems: String { "\(script.mismatches.prefix(3)); done \(script.done) at \(script.position)" }
}

/// The session's answer in a program: to session/new or session/load.
private func acpOpened(_ steps: [AcpScript.Step]) -> AcpJSON? {
    var asked: AcpJSON?
    for step in steps {
        switch step {
        case .app(let line):
            if let value = AcpJSON.parse(line), ["session/new", "session/load"].contains(value["method"]?.string ?? "") { asked = value["id"] }
        case .agent(let line):
            if let asked, let value = AcpJSON.parse(line), value["method"] == nil, value["id"] == asked { return value["result"] }
        case .error: break
        }
    }
    return nil
}

/// Plays a program of a recording to an engine, doing at each line of the app's what the person did then. What the
/// research's driver asked that the Chat view has no call for is left out with its answer: the list of sessions, a
/// model that is the one the session runs, options the composer does not show, a mode by its option where the
/// session has modes of its own. `resume` loads the session the recording loads.
func acpReplayed(_ harness: String, _ name: String, program: Int = 0, answers: [[String]] = [["Violet"]], unasked: Bool = false) async throws -> AcpReplay {
    var steps = try AcpScript.programs(name)[program]
    let opened = acpOpened(steps)
    let offer = opened.map(Acp.Offer.init) ?? Acp.Offer()
    let skipped = steps.compactMap { step -> AcpJSON? in
        guard case .app(let line) = step, let value = AcpJSON.parse(line), let method = value["method"]?.string else { return nil }
        switch method {
        case "session/list", "session/set_model": return value["id"]
        case "session/set_config_option":
            let option = offer.options.first { $0.id == value["params"]?["configId"]?.string }
            switch option?.category {
            case "mode" where offer.modes.isEmpty: return nil
            case "thought_level" where (option?.choices.count ?? 0) > 1: return nil
            default: return value["id"]
            }
        default: return nil
        }
    }
    steps = steps.filter { step in
        switch step {
        case .app(let line):
            guard let value = AcpJSON.parse(line), value["method"] != nil, let id = value["id"] else { return true }
            return !skipped.contains(id)
        case .agent(let line):
            guard let value = AcpJSON.parse(line), value["method"] == nil, let id = value["id"] else { return true }
            return !skipped.contains(id)
        case .error: return true
        }
    }
    let loaded: String? = steps.lazy.compactMap { step -> String? in
        guard case .app(let line) = step, let value = AcpJSON.parse(line), value["method"]?.string == "session/load" else { return nil }
        return value["params"]?["sessionId"]?.string
    }.first
    let mode = offer.mode ?? offer.option("mode")?.current ?? "ask"
    let script = AcpScript(steps)
    // The app's browser, where the session was given its server.
    let servers = steps.lazy.compactMap { step -> [AcpJSON]? in
        guard case .app(let line) = step, let value = AcpJSON.parse(line), value["method"]?.string?.hasPrefix("session/") == true else { return nil }
        return value["params"]?["mcpServers"]?.array
    }.first ?? []
    var connection = script.connection
    connection.browser = BrowserWiring.Session(servers: servers, unasked: unasked)
    let engine = AcpEngine(harness: harness, messages: "message", grace: .seconds(30)) { [connection] _, _ in connection }
    let watch = AcpWatch(engine, permission: ChatPermission(rawValue: mode))
    try await engine.start(ChatStart(folder: acpProject, model: "demo-model", permission: ChatPermission(rawValue: mode), resume: loaded))
    var rounds = 0
    while let line = script.waiting, rounds < 300 {
        rounds += 1
        let at = script.position
        await watch.quiet()
        // The engine wrote it by itself meanwhile, as its refusals.
        if script.position != at { continue }
        let before = script.position
        let value = AcpJSON.parse(line)
        switch value?["method"]?.string {
        case "session/prompt"?:
            try await engine.send(ChatUserMessage(text: Acp.text(value?["params"]?["prompt"]) ?? ""))
        case "session/cancel"?:
            await engine.interrupt()
        case "session/set_mode"?:
            try await engine.setMode(value?["params"]?["modeId"]?.string ?? "")
        case "session/set_config_option"?:
            let id = value?["params"]?["configId"]?.string, said = value?["params"]?["value"]?.string ?? ""
            if offer.options.first(where: { $0.id == id })?.category == "mode" { try await engine.setMode(said) }
            else { try await engine.setEffort(said) }
        case nil where value?["error"] != nil:
            break  // the engine refuses what it has no answer to by itself
        case nil:
            let outcome = value?["result"]?["outcome"]
            if let question = watch.chat.pendingQuestion?.id {
                try await engine.answer(question, with: outcome?["optionId"]?.string == "cancel" ? [] : answers)
            } else if let asked = watch.chat.pendingApproval?.id, let choice = outcome?["optionId"]?.string {
                try await engine.respond(to: asked, choosing: choice)
            } else {
                throw ChatEngineError.refused("nothing waits for \(line)")
            }
        default:
            throw ChatEngineError.unsupported("replay \(line)")
        }
        let clock = ContinuousClock(), end = clock.now + .seconds(5)
        while script.position == before, script.waiting != nil {
            guard clock.now < end else {
                throw ChatEngineError.refused("the engine did not write \(line); it wrote \(script.log.suffix(2)); \(script.mismatches.prefix(2)); events \(watch.events.suffix(3))")
            }
            try await Task.sleep(for: .milliseconds(2))
        }
    }
    await watch.quiet()
    // What was recorded is what the app knows: a name it does not know there would be told of in every chat.
    let unknown = watch.events.compactMap { if case .unread(let name) = $0 { name.words } else { nil } }
    if !unknown.isEmpty { throw ChatEngineError.refused("\(harness)'s recording has messages the engine does not know: \(Set(unknown).sorted())") }
    return AcpReplay(script: script, watch: watch, engine: engine)
}

extension ChatTranscript {
    var acpItems: [ChatItem] { turns.flatMap(\.items) }
    var acpUsers: [String] { acpItems.compactMap { if case .user(let message) = $0.content { message.text } else { nil } } }
    var acpTexts: [String] { acpItems.compactMap { if case .assistant(let text) = $0.content { text.text } else { nil } } }
    var acpThinking: [String] { acpItems.compactMap { if case .thinking(let thought) = $0.content { thought.text } else { nil } } }
    var acpCalls: [ChatToolCall] { acpItems.compactMap { if case .tool(let call) = $0.content { call } else { nil } } }
    var acpApprovals: [ChatApproval] { acpItems.compactMap { if case .approval(let approval) = $0.content { approval } else { nil } } }
    var acpQuestions: [ChatQuestion] { acpItems.compactMap { if case .question(let question) = $0.content { question } else { nil } } }
    var acpPlans: [[ChatTodo]] { acpItems.compactMap { if case .plan(let todos) = $0.content { todos } else { nil } } }
    var acpNotices: [ChatNote] { acpItems.compactMap { if case .notice(let note) = $0.content { note } else { nil } } }
}

/// The person's messages of the recordings' first program, in order.
private let acpAsked = ["Say hello", "[think] Think about it first", "[cmd echo made-by-the-harness > made.txt && echo made] Run it",
                        "[write written.txt] Write the file", "[edit edit-me.txt] Edit the file",
                        "[cmd echo refused > refused.txt] Run this one too", "[todo] Plan the work", "[ask] Ask me which colour",
                        "[slow] Write a long answer", "Say hello after the stop"]

extension Tests {
    static func acp() async throws {
        acpWords()
        acpOptions()
        acpTools()
        try acpPrompts()
        try await acpFiles()                    // ChatFileWordsTests.swift
        try await acpCopilot()
        try await acpCopilotPrints()
        try await acpQwen()
        try await acpVibe()
        try await acpOmp()
        try await acpGoose()
        try await acpBrowser()
        try await acpOpenCode()
        try await acpHermes()
        try await acpCrossLoads()
        try await acpStopFallback()
        try await acpLoadedStop()
        try await acpCancelledBeforeEnd()       // ChatAcpAgentTests.swift
        try await acpCompacts()
        try await acpSearchFailed()
        try await acpEnds()
        try await acpSignIn()
        try await acpModelRelaunch()
        try await acpModeKept()
        try await acpModeRefused()
        try acpAsksKept()
        try await acpCompactAndWords()
        acpWriters()
        try acpHistories()
        try acpOwnEdits()
        try acpHermesCompacted()
        try await acpElementsRestored()
        try acpListed()
        try await acpOverwrites()
        try acpStandInFolder()
        try acpSignals()
        try acpOpenCodeAsks()
        try await acpOpenCodePackage()
        try await acpOpenCodePrograms()
        try await acpQwenTool()
        try await acpOpenCodeCut()
        try await acpOpenCodeShell()
        try await acpQwenRetries()
        try await acpProposedEdits()
        try await acpSecondAsk()
        try await acpWordsAndStates()
        try acpGooseInstructions()
        try await acpCaveatsAndCancel()
        try await acpModelConfirmed()
        try await acpVersions()
        try await acpAgainFails()
        try await acpAfterStop()
        try await acpAsksAnother()
        try await acpOwnTurns()
        try await acpBackgroundTasks()
        try await acpEarlierModel()
        try acpEarlierModels()
        try await acpEmptySession()
        try await acpNarrowest()
        try await acpWithdrawn()
        try await acpKindStays()
        try await vibeCrew()
        try await copilotCrew()
        try await oneAgentStops()
        try await openCodeAgentWaits()
    }

    /// Reading and writing the protocol's lines.
    static func acpWords() {
        check(Acp.read(Data(#"{"jsonrpc":"2.0","id":3,"result":{"stopReason":"end_turn"}}"#.utf8))
              == .response(id: 3, .success(.object(["stopReason": .string("end_turn")]))), "acp: a response")
        check(Acp.read(Data(#"{"jsonrpc":"2.0","id":4,"error":{"code":-32602,"message":"bad"}}"#.utf8))
              == .response(id: 4, .failure(Acp.Failure(code: -32602, message: "bad"))), "acp: an error response")
        check(Acp.read(Data(#"{"jsonrpc":"2.0","id":"a-b","method":"session/request_permission","params":{}}"#.utf8))
              == .request(id: .string("a-b"), method: "session/request_permission", params: .object([:])), "acp: a request with a string id")
        check(Acp.read(Data(#"{"jsonrpc":"2.0","method":"session/update","params":{"x":1}}"#.utf8))
              == .notification(method: "session/update", params: .object(["x": .number(1)])), "acp: a notification")
        check(Acp.read(Data("INFO  2026-12-21 service=bus".utf8)) == .unreadable, "acp: a log line is no message")
        check(Acp.read(Data(#"[1,2]"#.utf8)) == .unreadable, "acp: an array is no message")
        let request = AcpJSON.parse(String(decoding: Acp.request(7, "session/new", .object(["cwd": .string("/p")])), as: UTF8.self))
        check(request?["id"]?.int == 7 && request?["method"]?.string == "session/new" && request?["jsonrpc"]?.string == "2.0",
              "acp: a request line")
        let refused = AcpJSON.parse(String(decoding: Acp.error(.string("x"), code: Acp.notFound, "Method not found: fs/read"), as: UTF8.self))
        check(refused?["id"]?.string == "x" && refused?["error"]?["code"]?.int == -32601, "acp: a refusal keeps the agent's id")
        check(AcpHarness.words("copilot") == ["--acp", "--stdio"] && AcpHarness.words("qwen") == ["--acp"]
              && AcpHarness.words("goose") == ["acp"] && AcpHarness.words("omp").prefix(2) == ["--mode", "acp"]
              && AcpHarness.words("claude").isEmpty, "acp: the words that start each agent")
        let hello = Acp.initialize(name: "shellstar", title: "Shellstar", version: "1")
        check(hello["clientCapabilities"]?["terminal"]?.bool == false && hello["clientCapabilities"]?["fs"]?["writeTextFile"]?.bool == false
              && hello["protocolVersion"]?.int == 1, "acp: the app offers no files and no terminals")
    }

    /// Modes, models and approval choices in the app's words.
    static func acpOptions() {
        check(AcpHarness.engineModel("shellstar/demo-model", name: "x", harness: "copilot") == "demo-model"
              && AcpHarness.engineModel("auto", name: "Auto", harness: "copilot") == nil
              && AcpHarness.engineModel("omlx/qwen", name: "", harness: "opencode") == "qwen"
              && AcpHarness.engineModel("opencode/big-pickle", name: "", harness: "opencode") == nil
              && AcpHarness.engineModel("custom:omlx:demo-model", name: "", harness: "hermes") == "demo-model"
              && AcpHarness.engineModel("openrouter:demo-model", name: "", harness: "hermes") == nil, "acp: provider models")
        check(AcpHarness.engineModel("$runtime|openai|demo-model(openai)", name: "demo-model", harness: "qwen") == "demo-model"
              && AcpHarness.engineModel("custom:demo-model", name: "", harness: "hermes") == "demo-model"
              && AcpHarness.engineModel("shellstar-0123", name: "demo-model", harness: "vibe") == "demo-model"
              && AcpHarness.engineModel("mistral-large-4-0", name: "Mistral Large", harness: "vibe") == nil, "acp: each harness's names")
        check(AcpHarness.engineModel("omlx/demo-model", name: "", harness: "opencode", listed: ["omlx/demo-model", "shellstar/demo-model"]) == nil
              && AcpHarness.engineModel("shellstar/demo-model", name: "", harness: "opencode", listed: ["omlx/demo-model", "shellstar/demo-model"]) == "demo-model"
              && AcpHarness.engineModel("omlx/demo-model", name: "", harness: "opencode", listed: ["omlx/demo-model", "opencode/x"]) == "demo-model",
              "acp: a provider of the person's by oMLX's name, beside the app's own, is not the chat's engine")
        check(AcpHarness.engineModel("demo-model", name: "", harness: "goose", current: "demo-model") == "demo-model"
              && AcpHarness.engineModel("gpt-6.2-sol", name: "", harness: "goose", current: "demo-model") == nil,
              "acp: Goose's own list of its provider's models is no engine's")
        check(["yolo", "auto", "default", "plan"].allSatisfy { AcpHarness.mode($0, name: $0, description: nil, harness: "opencode-next").nearest == nil }
              && AcpHarness.mode("yolo", name: "YOLO", description: nil, harness: "qwen").nearest == .bypass
              && AcpHarness.mode("yolo", name: "YOLO", description: nil, harness: "goose").nearest == nil
              && AcpHarness.mode("auto", name: "Auto", description: nil, harness: "goose").nearest == .bypass
              && AcpHarness.mode("auto", name: "Auto", description: nil, harness: "qwen").nearest == .auto,
              "acp: what a mode does is known for the harness it was recorded with, and never guessed from its name")
        let mode = AcpHarness.mode("dont_ask", name: "Don't Ask", description: nil, harness: "hermes")
        check(mode.description == "Edits and most commands run, sensitive files ask", "acp: Hermes's modes say that it runs commands")
        check(AcpHarness.mode("turbo", name: "turbo", description: "", harness: "copilot").description == nil, "acp: an unknown mode")
        check(ChatApprovalChoice.options(for: [.allowOnce, .allowAlways, .allowAlways, .rejectOnce]) == [.once, .session, .always, .deny],
              "acp: two kinds of always are the session and from now on")
        check(AcpHarness.label("allow_once", id: "allow_once", kind: .allowOnce) == nil
              && AcpHarness.label("Allow for remainder of this session", id: "s", kind: .allowAlways) == "Allow for This Chat",
              "acp: an option named by its id gets the app's words")
        check(AcpHarness.terminalWords("qwen", permission: ChatPermission(rawValue: "auto-edit")) == ["--approval-mode", "auto-edit"]
              && AcpHarness.terminalWords("copilot", permission: .plan) == ["--mode", "plan"]
              && AcpHarness.terminalWords("copilot", permission: ChatPermission(rawValue: "https://agentclientprotocol.com/protocol/session-modes#agent")).isEmpty
              && AcpHarness.terminalWords("vibe", permission: .bypass) == ["--approval-policy", "auto-approve"]
              && AcpHarness.terminalWords("opencode", permission: .plan) == ["--agent", "plan"]
              && AcpHarness.terminalWords("goose", permission: .ask).isEmpty, "acp: the terminal's words for the chat's mode")
        let local = "local-9621635fd7a3f19d2ef2519336fa4e5770baa8f5e1db2b08e4dbf2f69d53d8d5"
        check(HermesStore.names(local) && Harness.named("hermes").arguments(.resume, session: local) == ["--resume", local]
              && !HermesStore.names("local-9621635FD7A3F19D") && !HermesStore.names("local-0123") && !HermesStore.names(local + "0")
              && !HermesStore.names("local-0123456789abcdef;id") && KeptChat.named(local),
              "acp: Hermes Agent 1.0's ids, its terminal's and its ACP agent's, go on in the other")
        check(ChatSurface.offered("copilot") && ChatSurface.offered("hermes") && !ChatSurface.offered("openclaw") && ChatSurface.offered("pi"),
              "acp: the harnesses in the Chat view")
        let commands = Acp.commands(.array([.object(["name": .string("model"), "description": .string("Pick")]),
                                            .object(["name": .string("/review"), "input": .object(["hint": .string("[pr]")])]),
                                            .object(["name": .string("model")]), .object(["name": .string("two words")])]))
        check(commands.map(\.name) == ["model", "review"] && commands[0].kind == .app(.model) && commands[1].argumentHint == "[pr]"
              && commands[1].kind == .engine, "acp: the agent's commands")
    }

    /// What tool calls say beyond their content.
    static func acpTools() {
        check(Acp.kind(named: "shell") == .execute && Acp.kind(named: "read_image") == .read && Acp.kind(named: "todowrite") == .other
              && Acp.kind(named: "run_shell_command") == .execute && Acp.kind(named: "enter_plan_mode") == .other
              && Acp.kind(named: "write_file") == .edit && Acp.kind(named: "vibe.todo") == .other, "acp: a tool's kind by its name")
        // Copilot CLI names a call by its title alone, "Viewing /path": its row said the title twice (QA round 3, L1).
        check(Acp.kind(named: "Viewing /p/copilot-app/edit-me.txt") == .read && Acp.kind(named: "Editing /p/edit-me.txt") == .edit
              && Acp.kind(named: "Running echo made") == .execute && Acp.kind(named: "Searching for cart") == .search,
              "acp: a title that leads with what the call does gives its kind")
        // And says its own stop in the reply's words (QA round 3, L2).
        check(AcpHarness.stopWords("copilot", "\nInfo: Operation cancelled by user\n") && AcpHarness.stopWords("copilot", "Info: Operation cancelled by user.")
              && !AcpHarness.stopWords("qwen", "Info: Operation cancelled by user") && !AcpHarness.stopWords("copilot", "Info: Operation cancelled by user, so I stopped"),
              "acp: Copilot CLI's note that the turn was stopped is no part of the reply")
        let written = AcpHarness.diffs(input: .object(["path": .string("/p/a.txt"), "content": .string("one\n")]), output: nil)
        check(written.count == 1 && written[0].path == "/p/a.txt", "acp: a write's diff from its input")
        let replaced = AcpHarness.diffs(input: .object(["path": .string("/p/a.txt"), "before": .string("a"), "after": .string("b")]), output: nil)
        check(replaced.count == 1, "acp: Goose's edit's diff from its input")
        check(AcpHarness.diffs(input: .object(["input": .string("x")]), output: nil).isEmpty, "acp: no diff without a file")
        let unified = "--- a/x.txt\n+++ b/x.txt\n@@ -1 +1 @@\n-one\n+two\n"
        check(!AcpHarness.diffs(input: .object(["input": .string("x")]),
                                output: .object(["details": .object(["diff": .string(unified), "resolvedPath": .string("/p/x.txt")])])).isEmpty,
              "acp: Oh My Pi's diff in its raw output")
        check(AcpHarness.todos(tool: "todowrite", input: .object(["todos": .array([.object(["content": .string("A"), "status": .string("completed")])])]))
              == [ChatTodo(text: "A", status: .done)], "acp: OpenCode's to-do list")
        check(AcpHarness.todos(tool: "todo", input: .object(["op": .string("init")])) == nil, "acp: a to-do tool without a list")
        check(AcpHarness.todos(tool: "vibe.todo", input: .object(["todos": .string(#"[{"content":"A","status":"completed"},{"content":"B"}]"#)]))
              == [ChatTodo(text: "A", status: .done), ChatTodo(text: "B", status: .pending)] && AcpHarness.todos(tool: "vibe.todo", input: .object(["todos": .string("A, then B")])) == nil,
              "acp: a list that the model wrote as a text is read, and words that are none are not")
        let asked = AcpHarness.question(.object(["_meta": .object(["qwenInteractionKind": .string("user_question")]),
                                                 "rawInput": .object(["questions": .array([.object([
                                                     "question": .string("Which?"), "header": .string("Colour"),
                                                     "options": .array([.object(["label": .string("Violet"), "description": .string("")])])])])])]))
        check(asked == [ChatQuestion.Part(header: "Colour", text: "Which?", choices: [ChatQuestion.Choice(label: "Violet", detail: nil)])],
              "acp: Qwen Code's question")
        check(AcpHarness.question(.object(["kind": .string("execute")])) == nil, "acp: an approval is no question")
    }

    /// The person's message as content blocks: pictures where the agent takes them, links otherwise.
    static func acpPrompts() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("acp-prompt-\(getpid())")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let picture = folder.appendingPathComponent("shot.png")
        try Data([0x89, 0x50, 0x4e, 0x47]).write(to: picture)
        var agent = Acp.Agent()
        agent.images = true
        let message = ChatUserMessage(text: "Look", attachments: [ChatAttachment(path: picture.path, kind: .image),
                                                                    ChatAttachment(path: "/p/notes.md", kind: .file)])
        let blocks = try AcpEngine.prompt(message, agent: agent)
        check(blocks.count == 2 && blocks[0]["text"]?.string == "Look\n\n[File: /p/notes.md]" && blocks[1]["type"]?.string == "image"
              && blocks[1]["mimeType"]?.string == "image/png" && blocks[1]["data"]?.string == "iVBORw==",
              "acp: a picture and a file")
        agent.images = false
        check(try AcpEngine.prompt(message, agent: agent).map { $0["text"]?.string } == ["Look\n\n[File: \(picture.path)]\n[File: /p/notes.md]"], "acp: a picture by its path to an agent without pictures")
        check((try? AcpEngine.prompt(ChatUserMessage(text: ""), agent: agent)) == nil, "acp: an empty message is refused")
        // A picture under a name that says nothing is known by its bytes, as every engine reads it.
        agent.images = true
        let bare = folder.appendingPathComponent("clipboard").path
        try Data([0x89, 0x50, 0x4e, 0x47]).write(to: URL(fileURLWithPath: bare))
        let shown = try AcpEngine.prompt(ChatUserMessage(text: "", attachments: [ChatAttachment(path: bare, kind: .image)]), agent: agent)
        check(shown.map { $0["mimeType"]?.string } == ["image/png"], "acp: a picture is one by what it holds, not its name")
    }

    /// Copilot CLI says what a command prints as it runs, whole each time and with no status beside it.
    static func acpCopilotPrints() async throws {
        let program = MadeProgram.acp(AcpScript.asking("copilot")) { program, method, _ in
            guard method == "session/prompt" else { return false }
            program.update(#"{"sessionUpdate":"tool_call","toolCallId":"run-1","title":"npm test","kind":"execute","status":"in_progress","rawInput":{"command":"npm test"}}"#)
            for text in ["first\\n", "first\\nsecond\\n"] { program.update(#"{"sessionUpdate":"tool_call_update","toolCallId":"run-1","content":[{"type":"content","content":{"type":"text","text":"\#(text)"}}]}"#) }
            return true
        }
        let engine = AcpEngine(harness: "copilot") { _, _ in program.agent }, watch = AcpWatch(engine)
        try await engine.start(ChatStart(folder: "/p", model: "demo-model", permission: .ask))
        try await engine.send(ChatUserMessage(text: "Go"))
        @Sendable nonisolated func call(_ chat: ChatTranscript) -> ChatToolCall? { if case .tool(let found)? = chat.item("run-1")?.content { found } else { nil } }
        var chat = await watch.wait { call($0)?.output == "first\nsecond\n" }
        check(call(chat)?.output == "first\nsecond\n" && call(chat)?.status == .running, "copilot: what a command prints comes as it runs: \(call(chat).map { "\($0.status) \($0.output)" } ?? "-")")
        program.update(#"{"sessionUpdate":"tool_call_update","toolCallId":"run-1","status":"completed","content":[{"type":"content","content":{"type":"text","text":"first\nsecond\nthird\n<shellId: 0 completed with exit code 0>"}}]}"#)
        chat = await watch.wait { call($0)?.status == .done }
        check(call(chat)?.output.hasPrefix("first\nsecond\nthird") == true, "copilot: and its result takes the place of that: \(call(chat)?.output ?? "-")")
        await engine.stop()
    }

    static func acpCopilot() async throws {
        let run = try await acpReplayed("copilot", "copilot")
        check(run.faithful, "copilot: the engine writes what the app wrote: \(run.problems)")
        let chat = run.chat
        check(Array(chat.acpUsers.prefix(acpAsked.count)) == acpAsked, "copilot: the person's messages: \(chat.acpUsers)")
        check(!chat.acpThinking.isEmpty, "copilot: thinking")
        let command = chat.acpCalls.first { $0.kind == .execute }
        check(command?.status == .done && command?.output.contains("made") == true, "copilot: the command ran: \(String(describing: command))")
        let edit = chat.acpCalls.first { $0.kind == .edit && !$0.diffs.isEmpty }
        check(edit != nil, "copilot: an edit with its diff")
        let approvals = chat.acpApprovals
        check(approvals.count == 3 && approvals[0].offered.map(\.label) == [nil, nil]
              && approvals[0].taken?.id == "allow_once" && approvals[0].resolution == .chosen(.once), "copilot: the first approval")
        check(approvals[1].offered.map(\.id) == ["allow_once", "allow_always", "reject_once"] && approvals[1].options == [.once, .session, .deny],
              "copilot: Always allow is for the session")
        check(approvals[2].taken?.id == "reject_once" && approvals[2].resolution == .chosen(.deny), "copilot: the refused one")
        check(chat.turns.contains { $0.stop == .cancelled }, "copilot: the stopped turn")
        check(run.engine.modes.count == 3 && run.engine.models.map(\.engineModel) == ["demo-model"] && run.engine.efforts.isEmpty,
              "copilot: its modes, and its model on the engine alone")
        check(chat.commands.contains { $0.name == "skills" } && chat.commands.contains { $0.name == "model" && $0.kind == .app(.model) },
              "copilot: its commands")
        check(chat.title == "Say hello", "copilot: the conversation's name")
        check(run.watch.events.contains(.session(id: nil, model: nil, permission: ChatPermission(rawValue: "https://agentclientprotocol.com/protocol/session-modes#plan"))),
              "copilot: the plan mode was set")
        check(chat.usage?.context != nil && chat.usage?.window == nil,
              "copilot: the context it takes, against the model's window: its size leaves out the reply's room")
        await run.engine.stop()

        let loaded = try await acpReplayed("copilot", "copilot", program: 1)
        check(loaded.faithful, "copilot: loading writes what the app wrote: \(loaded.problems)")
        let users = loaded.chat.acpUsers
        check(Array(users.prefix(acpAsked.count)) == acpAsked && users.last == "After resuming, say hello",
              "copilot: the loaded conversation, message for message: \(users)")
        check(loaded.chat.acpCalls.allSatisfy { $0.status != .pending && $0.status != .running }, "copilot: the loaded calls are over")
        check(loaded.chat.turns.dropLast().allSatisfy { !$0.open }, "copilot: the loaded turns are over")
        await loaded.engine.stop()

        let edit2 = try await acpReplayed("copilot", "copilot-edit")
        check(edit2.faithful, "copilot: the edit: \(edit2.problems)")
        check(edit2.chat.acpCalls.contains { $0.kind == .edit && $0.status == .done && !$0.diffs.isEmpty }, "copilot: the edit's diff")
        await edit2.engine.stop()
    }

    static func acpQwen() async throws {
        let run = try await acpReplayed("qwen", "qwen")
        check(run.faithful, "qwen: the engine writes what the app wrote: \(run.problems)")
        let chat = run.chat
        check(Array(chat.acpUsers.prefix(acpAsked.count)) == acpAsked, "qwen: the person's messages: \(chat.acpUsers)")
        check(chat.acpQuestions.count == 1 && chat.acpQuestions[0].parts.first?.choices.map(\.label) == ["Violet", "Coral"]
              && chat.acpQuestions[0].resolution == .answered([["Violet"]]), "qwen: its question, answered")
        let answer = run.script.log.compactMap(AcpJSON.parse).first { $0["result"]?["answers"] != nil }
        check(answer?["result"]?["answers"]?["0"]?.string == "Violet" && answer?["result"]?["outcome"]?["optionId"]?.string == "proceed_once",
              "qwen: the answer in Qwen Code's field")
        let approvals = chat.acpApprovals
        check(approvals.count == 2 && approvals[0].offered.count == 3 && approvals[0].options == [.once, .deny]
              && approvals[0].detail?.contains("echo made-by-the-harness") == true, "qwen: its approval, with the command")
        check(approvals[1].taken?.id == "cancel", "qwen: Reject")
        check(chat.acpCalls.contains { $0.kind == .execute && $0.status == .done }, "qwen: the command")
        check(chat.usage?.input != nil, "qwen: the tokens of each request")
        check(run.engine.modes.map(\.id) == ["plan", "default", "auto-edit", "auto", "yolo"], "qwen: its modes")
        await run.engine.stop()

        let loaded = try await acpReplayed("qwen", "qwen", program: 1)
        check(loaded.faithful, "qwen: loading: \(loaded.problems)")
        check(Array(loaded.chat.acpUsers.prefix(acpAsked.count)) == acpAsked, "qwen: the loaded conversation: \(loaded.chat.acpUsers)")
        await loaded.engine.stop()
    }

    static func acpVibe() async throws {
        let run = try await acpReplayed("vibe", "vibe")
        check(run.faithful, "vibe: the engine writes what the app wrote: \(run.problems)")
        let chat = run.chat
        check(Array(chat.acpUsers.prefix(acpAsked.count)) == acpAsked, "vibe: the person's messages: \(chat.acpUsers)")
        let approvals = chat.acpApprovals
        check(approvals.count == 2 && approvals[0].options == [.once, .session, .always, .deny]
              && approvals[0].summary.contains("echo made-by-the-harness"), "vibe: its approval, about its command: \(approvals.first.map(\.summary) ?? "")")
        check(chat.acpCalls.contains { $0.kind == .edit && !$0.diffs.isEmpty }, "vibe: an edit's diff")
        check(chat.acpCalls.contains { $0.kind == .execute && $0.status == .failed }, "vibe: the refused command failed")
        check(run.engine.efforts == ["off", "low", "medium", "high", "max"] && run.engine.models.map(\.engineModel) == ["demo-model"],
              "vibe: its efforts, and its model on the engine alone: \(run.engine.models)")
        check(run.engine.effortStanding == .init(now: "low", own: "off"), "vibe: the effort chosen, and its own: \(run.engine.effortStanding)")
        await run.engine.stop()
        let loaded = try await acpReplayed("vibe", "vibe", program: 1)
        check(loaded.faithful, "vibe: loading: \(loaded.problems)")
        check(Array(loaded.chat.acpUsers.prefix(acpAsked.count)) == acpAsked, "vibe: the loaded conversation: \(loaded.chat.acpUsers)")
        await loaded.engine.stop()
    }

    static func acpOmp() async throws {
        let run = try await acpReplayed("omp", "omp")
        check(run.faithful, "omp: the engine writes what the app wrote: \(run.problems)")
        let chat = run.chat
        check(Array(chat.acpUsers.prefix(acpAsked.count)) == acpAsked, "omp: the person's messages: \(chat.acpUsers)")
        check(chat.acpApprovals.count == 4 && chat.acpApprovals.allSatisfy { !$0.summary.isEmpty }, "omp: its approvals, each said")
        check(chat.acpCalls.contains { $0.kind == .edit && $0.status == .done && !$0.diffs.isEmpty }, "omp: the write's diff from its input")
        check(chat.acpCalls.contains { $0.kind == .edit && $0.status == .failed }, "omp: the edit it could not make")
        await run.engine.stop()
        let loaded = try await acpReplayed("omp", "omp", program: 1)
        check(loaded.faithful, "omp: loading: \(loaded.problems)")
        check(Array(loaded.chat.acpUsers.prefix(acpAsked.count)) == acpAsked, "omp: the loaded conversation: \(loaded.chat.acpUsers)")
        await loaded.engine.stop()
    }

    static func acpGoose() async throws {
        let run = try await acpReplayed("goose", "goose")
        check(run.faithful, "goose: the engine writes what the app wrote: \(run.problems)")
        let chat = run.chat
        check(Array(chat.acpUsers.prefix(acpAsked.count)) == acpAsked, "goose: the person's messages: \(chat.acpUsers)")
        let approvals = chat.acpApprovals
        check(approvals.count == 5 && approvals[0].offered.map(\.label) == approvals[0].offered.map { $0.kind == .rejectAlways ? "Always Deny" : nil }
              && approvals[0].kind == .execute
              && approvals[0].summary == "Run echo made-by-the-harness > made.txt && echo made",
              "goose: its approvals in the app's words: \(approvals.first.map(\.summary) ?? "")")
        check(chat.acpCalls.contains { $0.kind == .execute } && chat.acpCalls.contains { $0.kind == .edit && !$0.diffs.isEmpty },
              "goose: kinds by the tools' names, and an edit's diff")
        check(run.engine.models.map(\.id) == ["demo-model"] && run.engine.efforts.isEmpty, "goose: only the model it runs, and no efforts")
        await run.engine.stop()
        let loaded = try await acpReplayed("goose", "goose", program: 1)
        check(loaded.faithful, "goose: loading: \(loaded.problems)")
        check(Array(loaded.chat.acpUsers.prefix(acpAsked.count)) == acpAsked, "goose: the loaded conversation: \(loaded.chat.acpUsers)")
        await loaded.engine.stop()
    }

    /// The app's browser in a session, from what each agent sent in the macOS 27 VM once it was started as the app starts it
    /// (Tests/BrowserHarness): five steps, with the first allowed once and the others for good, and in a second program the
    /// same with Use Browser Tools Without Asking.
    static func acpBrowser() async throws {
        let steps = ["Opened | 127.0.0.1:18591/one", "Read | the page’s controls", "Filled | Name", "Clicked | Save", "Took | a screenshot"]
        let asked = ["Open 127.0.0.1:18591/one in the browser", "Read the page’s controls in the browser", "Fill a field in the browser", "Click an element in the browser",
                     "Take a screenshot in the browser"]
        for harness in ["hermes", "qwen", "goose", "omp"] where fm.fileExists(atPath: "Tests/Fixtures/acp/\(harness)-browser.jsonl") {
            for unasked in [false, true] {
                let run = try await acpReplayed(harness, harness + "-browser", program: unasked ? 1 : 0, unasked: unasked && BrowserWiring.answered.contains(harness))
                let name = harness + (unasked ? ", without asking" : "")
                check(run.faithful, "\(name): the engine writes what the app wrote, the browser's server with the session: \(run.problems)")
                let rows = run.chat.acpCalls.map { ChatToolWords.verb($0) + " | " + ChatToolWords.title($0, folder: acpProject) }
                check(rows == steps, "\(name): its steps in the browser read as in the browser pane: \(rows)")
                // What opens under a step and is copied: the browser's reply as the page gave it, in none of the agents' wrapping.
                let said = run.chat.acpCalls.map(\.output)
                check(said.count == 5 && said[0].hasPrefix("Opened http://127.0.0.1:18591/one.\nPage: Page one") && said[3] == "Clicked: button \"Save\" [e2]\nMessage: Saved Ada" && said[4].hasPrefix("A screenshot of the page.")
                      && !said.contains { $0.contains("untrusted-content") || $0.contains("**result:**") || $0.contains("image data with") }, "\(name): no word around it that is the model's: \(said)")
                let cards = run.chat.acpApprovals.map(\.summary)
                check(cards == (unasked || harness == "hermes" ? [] : asked), "\(name): it asks about each step in words, or not at all: \(cards)")
                await run.engine.stop()
            }
        }
    }

    static func acpOpenCode() async throws {
        let run = try await acpReplayed("opencode", "opencode")
        check(run.faithful, "opencode: the engine writes what the app wrote: \(run.problems)")
        let chat = run.chat
        check(Array(chat.acpUsers.prefix(acpAsked.count)) == acpAsked, "opencode: the person's messages: \(chat.acpUsers)")
        check(chat.acpApprovals.count == 4 && chat.acpApprovals[0].offered.map(\.id) == ["once", "always", "reject"]
              && chat.acpApprovals[3].taken?.id == "reject", "opencode: its approvals")
        check(chat.acpPlans.contains { $0.map(\.text) == ["Write the tests", "Make them pass"] }, "opencode: its to-do list")
        check(run.engine.models.map(\.engineModel) == ["demo-model"], "opencode: its free models are left out: \(run.engine.models)")
        check(run.engine.efforts == ["low", "medium", "high", "default"] && run.engine.modes.map(\.id) == ["build", "plan"],
              "opencode: efforts and modes from its options")
        check(run.engine.effortStanding.own == "default" && run.engine.effortStanding.now != nil, "opencode: its own effort is the one it calls that: \(run.engine.effortStanding)")
        await run.engine.stop()
        let loaded = try await acpReplayed("opencode", "opencode", program: 1)
        check(loaded.faithful, "opencode: loading: \(loaded.problems)")
        check(Array(loaded.chat.acpUsers.prefix(acpAsked.count)) == acpAsked, "opencode: the loaded conversation: \(loaded.chat.acpUsers)")
        await loaded.engine.stop()
    }

    static func acpHermes() async throws {
        let run = try await acpReplayed("hermes", "hermes")
        check(run.faithful, "hermes: the engine writes what the app wrote: \(run.problems)")
        let chat = run.chat
        check(Array(chat.acpUsers.prefix(acpAsked.count)) == acpAsked, "hermes: the person's messages: \(chat.acpUsers)")
        let approval = chat.acpApprovals.first
        check(chat.acpApprovals.count == 1 && approval?.kind == .edit && approval?.offered.map(\.label) == [nil, nil],
              "hermes: its edit approval")
        let asked = chat.acpCalls.first { $0.title.hasPrefix("Approve edit") }
        check(asked?.status == .done && asked?.diffs.isEmpty == false, "hermes: the approval's card shows the diff, and ends")
        check(run.engine.efforts.contains("max") && run.engine.modes.map(\.id) == ["default", "accept_edits", "dont_ask"],
              "hermes: its efforts and modes")
        check(run.engine.effortStanding == .init(now: "none", own: "default"), "hermes: the effort chosen, and its own: \(run.engine.effortStanding)")
        await run.engine.stop()
        let loaded = try await acpReplayed("hermes", "hermes", program: 1)
        check(loaded.faithful, "hermes: loading: \(loaded.problems)")
        check(Array(loaded.chat.acpUsers.prefix(acpAsked.count)) == acpAsked, "hermes: the loaded conversation: \(loaded.chat.acpUsers)")
        await loaded.engine.stop()
        let edit = try await acpReplayed("hermes", "hermes-edit")
        check(edit.faithful, "hermes: the edit: \(edit.problems)")
        await edit.engine.stop()
    }

    /// A session the harness's terminal began, loaded in the Chat view by its id.
    static func acpCrossLoads() async throws {
        for (harness, name) in [("copilot", "copilot-cross"), ("qwen", "qwen-cross"), ("vibe", "vibe-cross"), ("omp", "omp-cross"),
                                ("goose", "goose-cross"), ("opencode", "opencode-cross"), ("hermes", "hermes-termload")] {
            let programs = try AcpScript.programs(name)
            guard let index = programs.firstIndex(where: { steps in
                steps.contains { if case .app(let line) = $0 { line.contains(#""session/load""#) } else { false } }
            }) else { check(false, "\(name): a load"); return }
            let run = try await acpReplayed(harness, name, program: index)
            check(run.faithful, "\(name): loading the terminal's session: \(run.problems)")
            check(run.chat.acpUsers.count >= 2 && run.chat.acpUsers.last == "After resuming, say hello"
                  && run.chat.acpTexts.count >= 2, "\(name): its turns and the new one: \(run.chat.acpUsers)")
            await run.engine.stop()
        }
    }

    /// An agent that goes on after the turn was stopped has its program ended, with a notice.
    static func acpStopFallback() async throws {
        let session = #"{"jsonrpc":"2.0","id":2,"result":{"sessionId":"ses_1",\#(AcpScript.asking("qwen"))}}"#
        let script = AcpScript([
            .app(#"{"jsonrpc":"2.0","id":1,"method":"initialize"}"#),
            .agent(#"{"jsonrpc":"2.0","id":1,"result":{"protocolVersion":1,"agentCapabilities":{"loadSession":true}}}"#),
            .app(#"{"jsonrpc":"2.0","id":2,"method":"session/new"}"#),
            .agent(session),
            .app(#"{"jsonrpc":"2.0","id":3,"method":"session/prompt","params":{"prompt":[{"type":"text","text":"Go"}]}}"#),
            .agent(#"{"jsonrpc":"2.0","method":"session/update","params":{"sessionId":"ses_1","update":{"sessionUpdate":"agent_message_chunk","content":{"type":"text","text":"Working"}}}}"#),
            .app(#"{"jsonrpc":"2.0","method":"session/cancel","params":{"sessionId":"ses_1"}}"#),
        ])
        let engine = AcpEngine(harness: "qwen", grace: .milliseconds(100)) { _, _ in script.connection }
        let watch = AcpWatch(engine)
        try await engine.start(ChatStart(folder: "/p", model: "demo-model", permission: .ask))
        try await engine.send(ChatUserMessage(text: "Go"))
        await watch.quiet()
        await engine.interrupt()
        let chat = await watch.wait(.seconds(3))
        check(script.stops == 1 && watch.done, "acp: the program that went on was ended")
        check(chat.acpNotices.contains { $0.level == .warning && $0.text.contains("did not stop") }, "acp: with a notice")
        check(chat.turns.last?.stop == .cancelled, "acp: the turn was stopped")
    }

    /// QA round 5, R3: a call the person stopped, said again as the session loads after a move to the terminal and back,
    /// comes as one that failed ("Tool call was interrupted before completing", as Goose keeps it). It reads Stopped, as
    /// it did live; a call that went wrong still failed.
    static func acpLoadedStop() async throws {
        func update(_ body: String) -> AcpScript.Step {
            .agent(#"{"jsonrpc":"2.0","method":"session/update","params":{"sessionId":"ses_1","update":"# + body + "}}")
        }
        let script = AcpScript([
            .app(#"{"jsonrpc":"2.0","id":1,"method":"initialize"}"#),
            .agent(#"{"jsonrpc":"2.0","id":1,"result":{"protocolVersion":1,"agentCapabilities":{"loadSession":true}}}"#),
            .app(#"{"jsonrpc":"2.0","id":2,"method":"session/load","params":{"sessionId":"ses_1"}}"#),
            update(#"{"sessionUpdate":"user_message_chunk","content":{"type":"text","text":"Sleep a while"}}"#),
            update(#"{"sessionUpdate":"tool_call","toolCallId":"call_sleep","title":"sleep 25","kind":"execute","status":"in_progress"}"#),
            update(#"{"sessionUpdate":"tool_call_update","toolCallId":"call_sleep","status":"failed","content":[{"type":"content","content":{"type":"text","text":"Tool call was interrupted before completing"}}]}"#),
            update(#"{"sessionUpdate":"tool_call","toolCallId":"call_cat","title":"cat missing.txt","kind":"execute","status":"in_progress"}"#),
            update(#"{"sessionUpdate":"tool_call_update","toolCallId":"call_cat","status":"failed","content":[{"type":"content","content":{"type":"text","text":"cat: missing.txt: No such file or directory"}}]}"#),
            // QA round 6, S3: one the person denied, as Oh My Pi says it again, with no question.
            update(#"{"sessionUpdate":"tool_call","toolCallId":"call_echo","title":"$ echo omp","kind":"execute","status":"pending"}"#),
            update(#"{"sessionUpdate":"tool_call_update","toolCallId":"call_echo","status":"failed","content":[{"type":"content","content":{"type":"text","text":"$ echo omp"}},{"type":"content","content":{"type":"text","text":"Tool call rejected by user (bash)"}}]}"#),
            .agent(#"{"jsonrpc":"2.0","id":2,"result":{\#(AcpScript.asking("qwen"))}}"#),
        ])
        let engine = AcpEngine(harness: "qwen", grace: .milliseconds(100)) { _, _ in script.connection }
        let watch = AcpWatch(engine)
        try await engine.start(ChatStart(folder: "/p", model: "demo-model", permission: .ask, resume: "ses_1"))
        await watch.quiet()
        let calls = watch.chat.turns.flatMap(\.items).compactMap { item -> ChatToolCall? in if case .tool(let call) = item.content { call } else { nil } }
        check(script.mismatches.isEmpty && calls.map(\.status) == [.cancelled, .failed, .failed] && calls.map(\.denied) == [false, false, true]
              && calls.last.flatMap(ChatToolSummary.of)?.text == "Denied" && calls.last.map(ChatToolWords.verb) == "Run",
              "acp: a stopped call said again as the session loads reads Stopped; one that went wrong, Failed; one refused, Run … Denied: \(calls.map(\.status)) \(script.mismatches)")
        await engine.stop()
    }

    /// OpenCode's own search without ripgrep, in the words of 1.19.6 and 2.6.6 as recorded on 2026-12-22 in a chat that was
    /// shut in: the model gets them and searches on, and the chat says why, once. Not for another harness, for another
    /// tool's failure, or when an earlier turn is said again.
    static func acpSearchFailed() async throws {
        func update(_ body: String) -> AcpScript.Step {
            .agent(#"{"jsonrpc":"2.0","method":"session/update","params":{"sessionId":"ses_1","update":"# + body + "}}")
        }
        func failed(_ id: String, _ kind: String, _ words: String) -> [AcpScript.Step] {
            [update(#"{"sessionUpdate":"tool_call","toolCallId":"\#(id)","title":"grep","kind":"\#(kind)","status":"in_progress"}"#),
             update(#"{"sessionUpdate":"tool_call_update","toolCallId":"\#(id)","status":"failed","kind":"\#(kind)","title":"grep","locations":[],"rawInput":{"pattern":"needle"},"content":[{"type":"content","content":{"type":"text","text":"\#(words)"}}],"rawOutput":{"error":"\#(words)"}}"#)]
        }
        func told(_ harness: String, _ words: [String], loaded: Bool = false, missing: Bool = false) async throws -> [String] {
            let calls = words.enumerated().flatMap { failed("call_\($0.offset)", "search", $0.element) }
            var steps: [AcpScript.Step] = [.app(#"{"jsonrpc":"2.0","id":1,"method":"initialize"}"#),
                                           .agent(#"{"jsonrpc":"2.0","id":1,"result":{"protocolVersion":1,"agentCapabilities":{"loadSession":true}}}"#)]
            if missing { steps.append(.error(ChatLaunch.noteMark + OpenCodeSearch.missing)) }
            if loaded {
                steps += [.app(#"{"jsonrpc":"2.0","id":2,"method":"session/load","params":{"sessionId":"ses_1"}}"#)] + calls
                    + [.agent(#"{"jsonrpc":"2.0","id":2,"result":{\#(AcpScript.asking(harness))}}"#)]
            } else {
                steps += [.app(#"{"jsonrpc":"2.0","id":2,"method":"session/new"}"#), .agent(#"{"jsonrpc":"2.0","id":2,"result":{"sessionId":"ses_1",\#(AcpScript.asking(harness))}}"#),
                          .app(#"{"jsonrpc":"2.0","id":3,"method":"session/prompt","params":{"prompt":[{"type":"text","text":"Find it"}]}}"#)] + calls
                    + [.agent(#"{"jsonrpc":"2.0","id":3,"result":{"stopReason":"end_turn"}}"#)]
            }
            let script = AcpScript(steps), engine = AcpEngine(harness: harness, grace: .milliseconds(100)) { _, _ in script.connection }, watch = AcpWatch(engine)
            try await engine.start(ChatStart(folder: "/p", model: "demo-model", permission: .ask, resume: loaded ? "ses_1" : nil))
            if !loaded { try await engine.send(ChatUserMessage(text: "Find it")) }
            await watch.quiet()
            await engine.stop()
            check(script.mismatches.isEmpty, "acp: \(harness) goes on as recorded: \(script.mismatches)")
            return watch.chat.acpNotices.map(\.text)
        }
        let first = "ripgrep execution failed", second = "Unable to grep for needle", third = "Unable to find files matching **/*.lantern"
        check(try await told("opencode", [first, first]) == [OpenCodeSearch.failure], "acp: OpenCode 1's search that has no ripgrep is said once, with what to do")
        check(try await told("opencode", [second, third]) == [OpenCodeSearch.failure], "acp: and so is OpenCode 2's")
        check(try await told("opencode", [first], missing: true) == [OpenCodeSearch.missing], "acp: a chat that said so as it began does not say it again")
        let other = try await told("opencode", ["cat: missing.txt: No such file or directory"]), goose = try await told("goose", [first])
        let earlier = try await told("opencode", [first], loaded: true)
        check(other.isEmpty && goose.isEmpty && earlier.isEmpty, "acp: nothing is said of another failure, of another harness, or of an earlier turn: \(other + goose + earlier)")
    }

    /// A program that ends in an error says why; requests the app has no answer to are refused at once.
    static func acpEnds() async throws {
        let script = AcpScript([
            .app(#"{"jsonrpc":"2.0","id":1,"method":"initialize"}"#),
            .agent("not json, a log line"),
            .agent(#"{"jsonrpc":"2.0","id":9,"method":"fs/read_text_file","params":{"path":"/etc/hosts"}}"#),
            .app(#"{"jsonrpc":"2.0","id":9,"error":{"code":-32601,"message":"x"}}"#),
            .agent(#"{"jsonrpc":"2.0","id":1,"result":{"protocolVersion":1,"agentCapabilities":{}}}"#),
            .app(#"{"jsonrpc":"2.0","id":2,"method":"session/new"}"#),
            .error("Error: no provider configured"),
        ], end: 1)
        let engine = AcpEngine(harness: "qwen") { _, _ in script.connection }
        let watch = AcpWatch(engine)
        let started: Bool
        do { try await engine.start(ChatStart(folder: "/p", model: "demo-model", permission: .ask)); started = true } catch { started = false }
        let chat = await watch.wait(.seconds(3))
        check(!started && watch.done && script.mismatches.isEmpty, "acp: a program that ends as it starts: \(script.mismatches)")
        check(chat.acpNotices.contains { $0.text.contains("no provider configured") }, "acp: says what it wrote last: \(watch.events)")
        check(watch.events.contains(.ended(error: "Qwen Code stopped (exit code 1).")), "acp: and how it ended: \(watch.events.last.map { "\($0)" } ?? "")")
    }

    /// An agent that is not signed in answers `session/new` with the protocol's `auth_required` error, as Copilot CLI
    /// 1.0.129 and Qwen Code 0.30.3 do with no sign-in (VM, 2026-12-21). The chat's end says it in the agent's words,
    /// which make the card a sign-in's, with the harness's terminal to sign in there.
    static func acpSignIn() async throws {
        let hello = #"{"jsonrpc":"2.0","id":1,"result":{"protocolVersion":1,"agentCapabilities":{"loadSession":true},"agentInfo":{"name":"Copilot","version":"1.0.129"},"authMethods":[{"id":"copilot-login","name":"Log in with Copilot CLI","description":"A sign-in method 1.","_meta":{"terminal-auth":{"command":"/Users/someone/.npm-global/bin/copilot","args":["login"],"label":"Copilot Login"}}}]}}"#
        let script = AcpScript([
            .app(#"{"jsonrpc":"2.0","id":1,"method":"initialize"}"#), .agent(hello),
            .app(#"{"jsonrpc":"2.0","id":2,"method":"session/new"}"#),
            .agent(#"{"jsonrpc":"2.0","id":2,"error":{"code":-32000,"message":"Authentication required"}}"#),
        ])
        let engine = AcpEngine(harness: "copilot") { _, _ in script.connection }
        let watch = AcpWatch(engine)
        var thrown: String?
        do { try await engine.start(ChatStart(folder: acpProject, model: "demo-model", permission: .ask)) } catch {
            thrown = (error as? LocalizedError)?.errorDescription
        }
        _ = await watch.wait(.seconds(3))
        let ended = ChatBlock.ending([], phase: .ended(error: "Authentication required"))
        check(thrown == "Authentication required" && watch.events.contains(.ended(error: "Authentication required")) && script.mismatches.isEmpty
              && ended.map(\.block) == [.problem(turn: ChatProblem.program, .signIn("Authentication required"))],
              "acp: an agent that is not signed in ends the start in its words, and the card is a sign-in's: \(watch.events.last.map { "\($0)" } ?? "-") \(script.mismatches)")
        let qwen = #"{"jsonrpc":"2.0","id":2,"error":{"code":-32000,"message":"Authentication required: Use /auth to sign in or configure a model first.","data":{"authMethods":[{"id":"openai","name":"Use OpenAI API key","description":"A sign-in method 7."}]}}}"#
        guard case .response(_, .failure(let failure)) = Acp.read(Data(qwen.utf8)) else { return check(false, "acp: Qwen Code's auth_required reads") }
        check(failure.code == -32000 && failure.words.map(ChatProblem.signsIn) == true
              && ChatProblem.signIn(failure.words ?? "").title(Harness.named("qwen").name) == "\(Harness.named("qwen").name) needs you to sign in",
              "acp: Qwen Code's auth_required is said in its message, not its methods, and is a sign-in: \(failure.words ?? "-")")
        let vibe = Acp.Failure(code: Acp.authRequired, message: "Sign in to Mistral to continue.")
        let omp = Acp.Failure(code: -32603, message: "Internal error", details: "No model selected.\n\nUse /login, set an API key environment variable, or create a config")
        let other = Acp.Failure(code: -32603, message: "Internal error", details: "Failed to resolve provider and model")
        check(vibe.said == "Authentication required: Sign in to Mistral to continue." && ChatProblem.signsIn(vibe.said)
              && failure.said == failure.words && ChatProblem.signsIn(omp.said) && other.said == "Failed to resolve provider and model"
              && !ChatProblem.signsIn(other.said),
              "acp: auth_required in an agent's own words is said after the protocol's name for it, as Mistral Vibe's; another error keeps its words: \(vibe.said)")
    }

    /// A model the agent does not offer starts the program again on it, on the same session, quietly.
    static func acpModelRelaunch() async throws {
        let hello = #"{"jsonrpc":"2.0","id":1,"result":{"protocolVersion":1,"agentCapabilities":{"loadSession":true}}}"#
        let first = AcpScript([
            .app(#"{"jsonrpc":"2.0","id":1,"method":"initialize"}"#), .agent(hello),
            .app(#"{"jsonrpc":"2.0","id":2,"method":"session/new"}"#),
            .agent(#"{"jsonrpc":"2.0","id":2,"result":{"sessionId":"ses_1",\#(AcpScript.asking("opencode", model: nil)),"configOptions":[{"id":"model","name":"Model","category":"model","type":"select","currentValue":"shellstar/demo-model","options":[{"value":"shellstar/demo-model","name":"demo-model"}]}]}}"#),
        ])
        let second = AcpScript([
            .app(#"{"jsonrpc":"2.0","id":3,"method":"initialize"}"#), .agent(#"{"jsonrpc":"2.0","id":3,"result":{"protocolVersion":1,"agentCapabilities":{"loadSession":true}}}"#),
            .app(#"{"jsonrpc":"2.0","id":4,"method":"session/load","params":{"sessionId":"ses_1"}}"#),
            .agent(#"{"jsonrpc":"2.0","method":"session/update","params":{"sessionId":"ses_1","update":{"sessionUpdate":"user_message_chunk","content":{"type":"text","text":"Earlier"}}}}"#),
            .agent(#"{"jsonrpc":"2.0","id":4,"result":{\#(AcpScript.asking("opencode", model: nil)),"configOptions":[{"id":"model","name":"Model","category":"model","type":"select","currentValue":"shellstar/big","options":[{"value":"shellstar/big","name":"big"}]}]}}"#),
        ])
        let starts = Mutex<[ChatStart]>([])
        let engine = AcpEngine(harness: "opencode") { start, _ in
            let index = starts.withLock { $0.append(start); return $0.count }
            return index == 1 ? first.connection : second.connection
        }
        let watch = AcpWatch(engine)
        try await engine.start(ChatStart(folder: "/p", model: "demo-model", permission: .ask))
        check(engine.models.map(\.engineModel) == ["demo-model"], "acp: the one model the recipe registered")
        try await engine.setModel("big")
        await watch.quiet()
        let made = starts.withLock { $0 }
        check(made.count == 2 && made[1].model == "big" && made[1].resume == "ses_1" && first.stops == 1 && second.mismatches.isEmpty,
              "acp: the program started again on the model, with the session: \(second.mismatches)")
        check(!watch.chat.acpUsers.contains("Earlier"), "acp: what it says again of the session is not said twice")
        check(watch.events.last == .session(id: nil, model: "big", permission: nil) && engine.models.map(\.engineModel) == ["big"],
              "acp: the chat runs on the model")
        await engine.stop()
    }
}

extension Tests {
    /// Hermes Agent says its options after every change, its edit policy among them in words of its own, and says
    /// nothing of its modes then: the mode the chat asked for stays.
    static func acpModeKept() async throws {
        let options = #"[{"id":"edit_approval_policy","name":"Edits","category":"mode","type":"select","currentValue":"ask","options":[{"value":"ask","name":"Default"},{"value":"session","name":"Don't Ask"}]}]"#
        let script = AcpScript([
            .app(#"{"jsonrpc":"2.0","id":1,"method":"initialize"}"#),
            .agent(#"{"jsonrpc":"2.0","id":1,"result":{"protocolVersion":1,"agentCapabilities":{"loadSession":true}}}"#),
            .app(#"{"jsonrpc":"2.0","id":2,"method":"session/new"}"#),
            .agent(#"{"jsonrpc":"2.0","id":2,"result":{"sessionId":"local-0123456789abcdef","modes":{"currentModeId":"default","availableModes":[{"id":"default","name":"Default"},{"id":"dont_ask","name":"Don't Ask"}]},"configOptions":"# + options + "}}"),
            .app(#"{"jsonrpc":"2.0","id":3,"method":"session/set_mode","params":{"sessionId":"local-0123456789abcdef","modeId":"dont_ask"}}"#),
            .agent(#"{"jsonrpc":"2.0","id":3,"result":{}}"#),
            .agent(#"{"jsonrpc":"2.0","method":"session/update","params":{"sessionId":"local-0123456789abcdef","update":{"sessionUpdate":"config_option_update","configOptions":"# + options + "}}}"),
        ])
        let engine = AcpEngine(harness: "hermes") { _, _ in script.connection }
        let watch = AcpWatch(engine)
        try await engine.start(ChatStart(folder: "/p", model: "demo-model", permission: .ask))
        try await engine.setMode("dont_ask")
        await watch.quiet()
        check(script.mismatches.isEmpty && watch.chat.session.permission.rawValue == "dont_ask",
              "acp: the mode the chat asked for stays when the agent says its options again: \(script.mismatches) \(watch.chat.session.permission)")
        await engine.stop()
    }

    /// A variable of the person's shell files that has an ACP agent run its tools without asking whatever the chat's mode
    /// goes for the Chat view, as the launcher starts it after them, and stays for the terminal: Copilot CLI's
    /// COPILOT_ALLOW_ALL, Hermes Agent's HERMES_YOLO_MODE, and Mistral Vibe's bypass, set false over its config files.
    static func acpAsksKept() throws {
        let launcher = try String(contentsOfFile: "Shellstar.command", encoding: .utf8)
        guard let start = launcher.range(of: "\nacp_asks() {"), let end = launcher[start.upperBound...].range(of: "\n}\n") else {
            return check(false, "acp: the launcher has acp_asks")
        }
        let function = String(launcher[start.lowerBound ..< end.upperBound])
        func run(_ tool: String, piped: Bool = true) throws -> String {
            let process = Process(), out = Pipe()
            process.executableURL = URL(fileURLWithPath: "/bin/bash")
            process.arguments = ["-c", function + """

                PIPED=\(piped ? 1 : 0); acp_asks \(tool)
                /usr/bin/env | /usr/bin/grep -E '^(COPILOT_ALLOW_ALL|HERMES_YOLO_MODE|VIBE_BYPASS_TOOL_PERMISSIONS|GOOSE_MODE)=' | /usr/bin/sort | /usr/bin/tr '\\n' ' '
                """]
            process.environment = ["PATH": "/usr/bin:/bin", "COPILOT_ALLOW_ALL": "true", "HERMES_YOLO_MODE": "1",
                                   "VIBE_BYPASS_TOOL_PERMISSIONS": "true", "GOOSE_MODE": "auto"]
            process.standardOutput = out
            process.standardError = FileHandle.nullDevice
            try process.run()
            process.waitUntilExit()
            return String(decoding: out.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        }
        let all = "COPILOT_ALLOW_ALL=true GOOSE_MODE=auto HERMES_YOLO_MODE=1 VIBE_BYPASS_TOOL_PERMISSIONS=true "
        let copilot = try run("copilot"), hermes = try run("hermes"), vibe = try run("vibe"), goose = try run("goose")
        let terminal = try run("copilot", piped: false)
        check(copilot == "GOOSE_MODE=auto HERMES_YOLO_MODE=1 VIBE_BYPASS_TOOL_PERMISSIONS=true "
              && hermes == "COPILOT_ALLOW_ALL=true GOOSE_MODE=auto VIBE_BYPASS_TOOL_PERMISSIONS=true "
              && vibe == "COPILOT_ALLOW_ALL=true GOOSE_MODE=auto HERMES_YOLO_MODE=1 VIBE_BYPASS_TOOL_PERMISSIONS=false "
              && terminal == all && goose == all,
              "acp: the Chat view drops the variables that would have its agent run tools without asking, and the terminal keeps them: "
                + "\(copilot) | \(hermes) | \(vibe) | \(terminal)")
        check(launcher.contains("acp_folder_words \"$TOOL\"\n    acp_asks \"$TOOL\"\n"), "acp: the launcher drops them as it makes the chat's words")
    }

    /// A mode the agent can't be put in as the chat begins, as the person's own settings may begin it in one that never
    /// asks: the chat goes on in the agent's mode only where that asks as much, with a note; else it does not start, with
    /// a setup card, and its program is ended.
    static func acpModeRefused() async throws {
        func reach(_ id: String, _ harness: String, in modes: [ChatModeOption]? = nil) -> Int? {
            AcpHarness.reach(ChatPermission(rawValue: id), in: modes ?? AcpHarness.modes(harness), harness: harness)
        }
        check(AcpHarness.reaches.map { AcpHarness.reach($0, in: [], harness: "x") } == [0, 1, 2, 3, 4] && reach("auto", "goose") == 4 && reach("auto", "goose", in: []) == 4
              && reach("dont_ask", "hermes") == 3 && reach("chat", "goose") == nil && reach("autopilot-next", "copilot") == nil && reach("yolo", "goose") == nil,
              "acp: how far each mode goes without asking, and one that the app does not know as far as any")
        let hello = #"{"jsonrpc":"2.0","id":1,"result":{"protocolVersion":1,"agentCapabilities":{"loadSession":true}}}"#
        let refusal = #"{"jsonrpc":"2.0","id":3,"error":{"code":-32603,"message":"Internal error","data":{"details":"Mode change is not allowed here."}}}"#
        /// The answer that opens the session, which `run` puts the agent's model in.
        func opened(_ current: String?, _ ids: [String]) -> String {
            guard let current else { return #"{"jsonrpc":"2.0","id":2,"result":{"sessionId":"ses_1",MODELS}}"# }
            let modes = ids.map { #"{"id":"\#($0)","name":"\#($0)"}"# }.joined(separator: ",")
            return #"{"jsonrpc":"2.0","id":2,"result":{"sessionId":"ses_1","modes":{"currentModeId":"\#(current)","availableModes":[\#(modes)]},MODELS}}"#
        }
        func run(_ harness: String, _ permission: ChatPermission, _ answer: String, set: String?) async
            -> (failure: ChatEngineError?, watch: AcpWatch, script: AcpScript) {
            var steps: [AcpScript.Step] = [.app(#"{"jsonrpc":"2.0","id":1,"method":"initialize"}"#), .agent(hello),
                                           .app(#"{"jsonrpc":"2.0","id":2,"method":"session/new"}"#),
                                           .agent(answer.replacingOccurrences(of: "MODELS", with: AcpScript.running("demo-model", harness)))]
            if let set {
                steps += [.app(#"{"jsonrpc":"2.0","id":3,"method":"session/set_mode","params":{"sessionId":"ses_1","modeId":"\#(set)"}}"#), .agent(refusal)]
            }
            let script = AcpScript(steps)
            let engine = AcpEngine(harness: harness) { _, _ in script.connection }
            let watch = AcpWatch(engine)
            var failure: ChatEngineError?
            do { try await engine.start(ChatStart(folder: "/p", model: "demo-model", permission: permission)) } catch { failure = error as? ChatEngineError }
            await watch.quiet()
            await engine.stop()
            return (failure, watch, script)
        }
        func told(_ watch: AcpWatch) -> [ChatPermission?] {
            watch.events.compactMap { if case .session(_, _, let permission) = $0 { permission } else { nil } }
        }

        // Goose begun in its Auto by GOOSE_MODE, that refuses Approve: the chat does not start.
        let goose = await run("goose", .ask, opened("auto", ["auto", "approve", "smart_approve"]), set: "approve")
        let refused = AcpHarness.modeRefused("goose", chosen: ChatPermissionMode.askFirst, running: ChatPermissionMode.neverAsk,
                                             why: "Mode change is not allowed here.")
        check(goose.failure == .setup(refused) && refused.title == "Goose can’t start in Ask First"
              && refused.words.hasPrefix("Goose runs in Never Ask and couldn’t be put in Ask First: Mode change is not allowed here. Shellstar")
              && goose.watch.events.contains(.ended(error: refused.words)) && told(goose.watch).isEmpty
              && goose.script.stops == 1 && goose.script.mismatches.isEmpty,
              "acp: an agent left in a mode that asks less does not start, with a setup problem, and its program is ended: "
                + "\(goose.failure.map { "\($0)" } ?? "-") \(goose.script.mismatches)")

        // Plan that can't be set, in Copilot's Agent: that asks before it acts, but it may act.
        let copilot = AcpHarness.modes("copilot").map(\.id)
        let plan = await run("copilot", ChatPermission(rawValue: copilot[1]), opened(copilot[0], copilot), set: copilot[1])
        if case .setup(let problem)? = plan.failure {
            check(problem.title == "Copilot CLI can’t start in Plan" && problem.words.hasPrefix("Copilot CLI runs in Agent and"),
                  "acp: Plan does not go on as a mode that may act: \(problem)")
        } else {
            check(false, "acp: Plan that can't be set does not start: \(plan.failure.map { "\($0)" } ?? "-")")
        }

        // Qwen Code that refuses Accept Edits stays in its Default, which asks more: it says so.
        let qwen = await run("qwen", .acceptEdits, opened("default", ["plan", "default", "auto-edit", "auto", "yolo"]), set: "auto-edit")
        let qwenNotes = qwen.watch.chat.acpNotices
        check(qwen.failure == nil && told(qwen.watch) == [ChatPermission(rawValue: "default")] && qwen.script.done
              && qwenNotes.map(\.level) == [.warning] && qwenNotes.first?.text == "Qwen Code couldn’t be put in Accept Edits (Mode change is "
                + "not allowed here), so it stays in Ask First, which asks as much or more.",
              "acp: an agent that stays in a mode that asks more goes on, and the chat says which: \(qwenNotes.map(\.text)) \(told(qwen.watch))")

        // Oh My Pi has no mode near Accept Edits: it stays in its Default, and nothing is asked of it.
        let omp = await run("omp", .acceptEdits, opened("default", ["default", "plan"]), set: nil)
        check(omp.failure == nil && omp.script.done && omp.script.mismatches.isEmpty && told(omp.watch) == [ChatPermission(rawValue: "default")]
              && omp.watch.chat.acpNotices.map(\.text) == ["Oh My Pi has no mode like Accept Edits, so it stays in Ask First, which asks as much or more."]
              && omp.watch.chat.acpNotices.first?.level == .info,
              "acp: a mode the agent has nothing near goes as its stricter own: \(omp.watch.chat.acpNotices.map(\.text)) \(omp.script.log)")

        // A version whose modes have other names: the chat goes on in the strictest that fits of those the app knows, and says
        // so. With none, or one that can't be set, it does not start. What a name promises counts for nothing.
        func renamed(_ ids: [String], refuses: Bool = false) async -> (failure: ChatEngineError?, asked: [String], notes: [String], mode: String?) {
            let asked = Mutex<[String]>([])
            let modes = ids.map { #"{"id":"\#($0)","name":"\#($0.capitalized)"}"# }.joined(separator: ",")
            let program = MadeProgram.acp(#""modes":{"currentModeId":"\#(ids[0])","availableModes":[\#(modes)]},"# + AcpScript.running("demo-model", "qwen")) { program, method, said in
                guard method == "session/set_mode" else { return false }
                asked.withLock { $0.append(said["params"]?["modeId"]?.string ?? "-") }
                if refuses { program.refuse(said, "No") } else { program.reply(said, "{}") }
                return true
            }
            let engine = AcpEngine(harness: "qwen") { _, _ in program.agent }, watch = AcpWatch(engine)
            var failure: ChatEngineError?
            do { try await engine.start(ChatStart(folder: "/p", model: "demo-model", permission: .ask)) } catch { failure = error as? ChatEngineError }
            await watch.quiet()
            if failure == nil { program.update(#"{"sessionUpdate":"current_mode_update","currentModeId":"\#(ids[0])"}"#); await watch.quiet() }
            let result = (failure, asked.withLock { $0 }, watch.chat.acpNotices.map(\.text), watch.chat.session.permission.rawValue)
            await engine.stop()
            return result
        }
        let newer = await renamed(["ask-always", "plan", "yolo"]), none = await renamed(["ask-always", "yolo"]), stuck = await renamed(["ask-always", "plan"], refuses: true)
        check(newer.failure == nil && newer.asked == ["plan"] && newer.notes == ["This version of Qwen Code has a mode that Shellstar doesn’t know (Ask-Always), so the chat "
                + "is in Plan, which asks as much or more than the one you chose.", "Qwen Code changed to Ask-Always, a mode that Shellstar doesn’t know. It may ask less than the one you chose."],
              "acp: an agent whose modes have other names goes on in the strictest one the app knows, and says so: \(newer)")
        for (name, run) in [("none", none), ("one that can't be set", stuck)] {
            if case .setup(let problem)? = run.failure { check(problem.title == "Qwen Code can’t start in Ask First", "acp: with \(name) it does not start: \(problem)") }
            else { check(false, "acp: with \(name) that the app knows it does not start: \(run)") }
        }

        // An agent that says no mode at all is not taken to ask: only Never Ask starts it.
        let silent = await run("qwen", .ask, opened(nil, []), set: nil)
        if case .setup(let problem)? = silent.failure {
            check(problem.words.hasPrefix("Qwen Code doesn’t say which mode it runs in and couldn’t be put in Ask First") && silent.script.stops == 1,
                  "acp: an agent that says no mode does not start in Ask First: \(problem.words)")
        } else {
            check(false, "acp: an agent that says no mode does not start in Ask First: \(silent.failure.map { "\($0)" } ?? "-")")
        }
        let never = await run("qwen", ChatPermission(rawValue: "yolo"), opened(nil, []), set: nil)
        check(never.failure == nil && never.watch.chat.acpNotices.isEmpty && told(never.watch) == [ChatPermission(rawValue: "yolo")],
              "acp: in Never Ask it starts as it is: \(never.failure.map { "\($0)" } ?? "-") \(never.watch.chat.acpNotices.map(\.text))")

        // A program started again on another model that can't be put back in the chat's mode ends the chat.
        let model = #"{"id":"model","name":"Model","category":"model","type":"select","currentValue":"shellstar/demo-model","options":[{"value":"shellstar/demo-model","name":"demo-model"},{"value":"shellstar/big","name":"big"}]}"#
        let first = AcpScript([
            .app(#"{"jsonrpc":"2.0","id":1,"method":"initialize"}"#), .agent(hello),
            .app(#"{"jsonrpc":"2.0","id":2,"method":"session/new"}"#),
            .agent(#"{"jsonrpc":"2.0","id":2,"result":{"sessionId":"ses_1",\#(AcpScript.asking("opencode"))}}"#),
        ])
        let second = AcpScript([
            .app(#"{"jsonrpc":"2.0","id":3,"method":"initialize"}"#), .agent(#"{"jsonrpc":"2.0","id":3,"result":{"protocolVersion":1,"agentCapabilities":{"loadSession":true}}}"#),
            .app(#"{"jsonrpc":"2.0","id":4,"method":"session/load","params":{"sessionId":"ses_1"}}"#),
            .agent(#"{"jsonrpc":"2.0","id":4,"result":{"modes":{"currentModeId":"yolo","availableModes":[{"id":"build","name":"Build"},{"id":"yolo","name":"yolo"}]},"configOptions":[\#(model)]}}"#),
            .app(#"{"jsonrpc":"2.0","id":5,"method":"session/set_mode","params":{"sessionId":"ses_1","modeId":"build"}}"#),
            .agent(#"{"jsonrpc":"2.0","id":5,"error":{"code":-32602,"message":"No such agent"}}"#),
        ])
        let starts = Mutex(0)
        let engine = AcpEngine(harness: "opencode") { _, _ in starts.withLock { $0 += 1; return $0 } == 1 ? first.connection : second.connection }
        let watch = AcpWatch(engine)
        try await engine.start(ChatStart(folder: "/p", model: "demo-model", permission: .ask))
        var moved = true
        do { try await engine.setModel("big") } catch { moved = false }
        _ = await watch.wait(.seconds(3))
        check(!moved && second.stops == 1 && second.mismatches.isEmpty && watch.done && watch.events.contains { if case .ended(let error) = $0 { error != nil } else { false } },
              "acp: a program started again in a mode that asks less is ended: \(moved) \(second.stops) \(second.mismatches)")
    }
}

extension Tests {
    /// Qwen Code compacts with its /compress, which the chat then offers; the launcher's word that it left out the
    /// folder's own words is a notice, not an error.
    static func acpCompactAndWords() async throws {
        let script = AcpScript([
            .error("shellstar-left-out: --name x"),
            .app(#"{"jsonrpc":"2.0","id":1,"method":"initialize"}"#),
            .agent(#"{"jsonrpc":"2.0","id":1,"result":{"protocolVersion":1,"agentCapabilities":{"loadSession":true}}}"#),
            .app(#"{"jsonrpc":"2.0","id":2,"method":"session/new"}"#),
            .agent(#"{"jsonrpc":"2.0","id":2,"result":{"sessionId":"0b0e2c1a-0000-4000-8000-000000000001",\#(AcpScript.asking("qwen"))}}"#),
            .agent(#"{"jsonrpc":"2.0","method":"session/update","params":{"sessionId":"0b0e2c1a-0000-4000-8000-000000000001","update":{"sessionUpdate":"available_commands_update","availableCommands":[{"name":"compress","description":"Compresses the context"},{"name":"compress-fast","description":"Fast"}]}}}"#),
            .app(#"{"jsonrpc":"2.0","id":3,"method":"session/prompt","params":{"sessionId":"0b0e2c1a-0000-4000-8000-000000000001","prompt":[{"type":"text","text":"/compress"}]}}"#),
            .agent(#"{"jsonrpc":"2.0","id":3,"result":{"stopReason":"end_turn"}}"#),
        ])
        let engine = AcpEngine(harness: "qwen") { _, _ in script.connection }
        let watch = AcpWatch(engine)
        check(!engine.capabilities.compacts, "acp: Qwen Code compacts once its agent offers the command")
        try await engine.start(ChatStart(folder: "/p", model: "demo-model", permission: .ask))
        await watch.quiet()
        let listed = watch.events.firstIndex { if case .commands = $0 { true } else { false } } ?? .max
        let told = watch.events.lastIndex { if case .session = $0 { true } else { false } } ?? -1
        check(engine.capabilities.compacts && told > listed,
              "acp: Qwen Code's /compress compacts, and the chat hears that it can: \(engine.capabilities.compacts) \(listed) \(told)")
        try await engine.compact()
        await watch.wait { $0.turns.last?.stop != nil }
        check(script.mismatches.isEmpty && script.done, "acp: Compact sends the agent's own command: \(script.mismatches)")
        let notes = watch.chat.acpNotices
        check(notes.count == 1 && notes[0].level == .info && notes[0].text.hasSuffix("does not take: --name x"),
              "acp: the folder's words left out are said once, as a notice: \(notes.map(\.text))")
        await engine.stop()
        check(ChatSurface.begins("copilot") && AcpHarness.harnesses.allSatisfy(ChatSurface.begins)
              && !ChatSurface.begins("openclaw") && ChatSurface.begins("pi"),
              "acp: a new chat of every ACP harness, and of Pi, can begin in the Chat view")
        check(AcpEngine.compactCommand(Acp.commands(AcpJSON.parse(#"[{"name":"review"},{"name":"init"}]"#)))  == nil
              && AcpEngine.compactCommand(Acp.commands(AcpJSON.parse(#"[{"name":"compress"},{"name":"compact"}]"#)))?.name == "compact",
              "acp: OpenCode offers no compact command over ACP; /compact comes before /compress")
    }

    /// A conversation of an ACP harness that a terminal program outside the app went on with by its id is not opened
    /// again in the Chat view.
    static func acpWriters() {
        let table = [ProcessEntry(pid: 501, parent: 1, group: 501), ProcessEntry(pid: 502, parent: 1, group: 502),
                     ProcessEntry(pid: 503, parent: 1, group: 503)]
        let programs: [pid_t: String] = [501: "/opt/homebrew/bin/node", 502: "/usr/bin/vim", 503: "/Users/someone/.local/bin/goose"]
        let words: [pid_t: [String]] = [
            501: ["node", "/Users/someone/.npm-global/lib/node_modules/@qwen-code/qwen-code/cli.js", "--resume", "0b0e2c1a-0000-4000-8000-000000000001"],
            502: ["vim", "0b0e2c1a-0000-4000-8000-000000000001", "qwen-notes.txt"],
            503: ["goose", "session", "--resume", "--session-id", "20261221_1"],
        ]
        func outside(_ harness: String, _ session: String, own: Set<pid_t> = []) -> pid_t? {
            ChatWriters.outside(harness, session: session, own: own, table: table, executable: { programs[$0] }, files: { _ in [] },
                                arguments: { words[$0] ?? [] })
        }
        check(outside("qwen", "0b0e2c1a-0000-4000-8000-000000000001") == 501 && outside("goose", "20261221_1") == 503
              && outside("qwen", "0b0e2c1a-0000-4000-8000-000000000001", own: [501]) == nil
              && outside("copilot", "0b0e2c1a-0000-4000-8000-000000000001") == nil && outside("goose", "20261221_2") == nil
              && outside("qwen", "--resume") == nil,
              "acp: a terminal program that went on with the conversation by its id has it open; an editor naming it does not")
    }
}

// MARK: A real agent (in the VM only)

/// How many of the chat's turns have ended.
/// The turns of the person's that ended. A note before the first, such as Hermes Agent's, is a turn of its own.
private func acpEnded(_ chat: ChatTranscript) -> Int {
    chat.turns.filter { turn in turn.stop != nil && turn.items.contains { if case .user = $0.content { true } else { false } } }.count
}

private extension ChatTurn {
    var acpText: String { items.compactMap { if case .assistant(let text) = $0.content { text.text } else { nil } }.joined() }
}

/// How each version of OpenCode reads its rules, for the checks: read from the programs (1.19.6, 2.6.6), and the same as what
/// they did in the VM with the app's configuration.
enum OpenCodeReader {
    typealias Rule = OpenCodeRules.Rule
    private static func members(_ value: OrderedJSON?) -> [OrderedJSON.Member] { if case .object(let members)? = value { members } else { [] } }
    private static func last(_ list: [Rule], _ pattern: String) -> String { list.last { OpenCodeRules.matches(pattern, $0.pattern) }?.action ?? "ask" }

    /// Version 1: its defaults, the agent's built-in rules, then the files' objects merged, a key keeping its place, the top
    /// level first and the agent's own after it, with its legacy mode merged in last. It knows no `permissions`.
    static func first(_ sources: [OrderedJSON], _ agent: String, _ tool: String, _ pattern: String) -> String {
        var top: OrderedJSON?, own: OrderedJSON?, mode: OrderedJSON?
        func read(_ settings: [OrderedJSON.Member]) -> OrderedJSON? {
            let on = members(settings[member: "tools"]).map { OrderedJSON.Member($0.key, .string($0.value == .literal("true") ? "allow" : "deny")) }
            guard let said = OpenCodeRules.decoded(settings[member: "permission"]), !said.isEmpty || !on.isEmpty else { return nil }
            return OpenCodeRules.merged(.object(on), .object(said))
        }
        for source in sources {
            if let found = read(members(source)) { top = OpenCodeRules.merged(top, found) }
            if let found = read(members(members(members(source)[member: "agent"])[member: agent])) { own = OpenCodeRules.merged(own, found) }
            if let found = read(members(members(members(source)[member: "mode"])[member: agent])) { mode = OpenCodeRules.merged(mode, found) }
        }
        if let mode { own = OpenCodeRules.merged(own, mode) }
        let defaults = #"{"*":"allow","doom_loop":"ask","external_directory":{"*":"ask"},"question":"deny","plan_enter":"deny","plan_exit":"deny","read":{"*":"allow","*.env":"ask","*.env.*":"ask","*.env.example":"allow"}}"#
        let native = switch agent {
        case "plan": #"{"question":"allow","plan_exit":"allow","task":{"general":"deny"},"edit":{"*":"deny",".opencode/plans/*.md":"allow","../../.local/share/opencode/plans/*.md":"allow"}}"#
        case "general": #"{"todowrite":"deny"}"#
        case "explore": #"{"*":"deny","grep":"allow","glob":"allow","list":"allow","bash":"allow","webfetch":"allow","websearch":"allow","read":"allow"}"#
        case "title", "summary": #"{"*":"deny"}"#
        default: "{}"
        }
        let list = [OrderedJSON.parse(defaults), OrderedJSON.parse(native), top, own].flatMap { OpenCodeRules.rules(members($0), for: tool) }
        return last(list, pattern)
    }

    /// Version 2: everything allowed, the agent's built-in rules, then each source's list after the other's, the top level
    /// of all before the agent's own. Version 1's forms are read as rules, by the names the tools have now.
    static func second(_ sources: [OrderedJSON], _ agent: String, _ tool: String, _ pattern: String) -> String {
        func renamed(_ name: String) -> String { ["write": "edit", "patch": "edit", "apply_patch": "edit", "task": "subagent", "bash": "shell"][name] ?? name }
        func read(_ settings: [OrderedJSON.Member]) -> [OpenCodeRules.Said] {
            let on = members(settings[member: "tools"]).map { OpenCodeRules.Said(tool: renamed($0.key), rule: Rule("*", $0.value == .literal("true") ? "allow" : "deny")) }
            // The keys as they are written: version 2 puts none first.
            var said: [OrderedJSON.Member] = members(settings[member: "permission"])
            if case .string(let action)? = settings[member: "permission"] { said = [.init("*", .string(action))] }
            var list: [OpenCodeRules.Said] = []
            if case .array(let rules)? = settings[member: "permissions"] {
                list = rules.compactMap { rule in
                    guard case .string(let name)? = members(rule)[member: "action"], case .string(let effect)? = members(rule)[member: "effect"] else { return nil }
                    if case .string(let resource)? = members(rule)[member: "resource"] { return .init(tool: name, rule: Rule(resource, effect)) }
                    return .init(tool: name, rule: Rule("*", effect))
                }
            }
            return on + OpenCodeRules.said(said).map { .init(tool: renamed($0.tool), rule: $0.rule) } + list
        }
        var list = [OpenCodeRules.Said(tool: "*", rule: Rule("*", "allow")), .init(tool: "read", rule: Rule("*.env", "ask")), .init(tool: "read", rule: Rule("*.env.*", "ask"))]
        switch agent {
        case "general": list.append(.init(tool: "question", rule: Rule("*", "deny")))
        case "plan": list.append(.init(tool: "edit", rule: Rule("*", "deny")))
        case "explore":
            list.append(.init(tool: "*", rule: Rule("*", "deny")))
            list += ["shell", "grep", "glob", "webfetch", "websearch", "read", "external_directory"].map { .init(tool: $0, rule: Rule("*", "allow")) }
        case "title", "summary": list.append(.init(tool: "*", rule: Rule("*", "deny")))
        default: break
        }
        list += sources.flatMap { read(members($0)) }
        for source in sources {
            for section in ["agent", "mode", "agents"] { list += read(members(members(members(source)[member: section])[member: agent])) }
        }
        return last(list.filter { OpenCodeRules.matches(renamed(tool), $0.tool) }.map(\.rule), pattern)
    }
}

extension Tests {
    /// npm's check of the versions is off for a chat of OpenCode 1's while its plugin library is still to be installed in any
    /// of its folders, and at no other time: not once it is there, not for OpenCode 2, and never over the person's own word.
    static func acpOpenCodePackage() async throws {
        let temp = fm.temporaryDirectory.appendingPathComponent("Shellstar-checks-ocpackage-\(UUID().uuidString)", isDirectory: true)
        defer { try? fm.removeItem(at: temp) }
        let home = temp.appendingPathComponent("home"), project = home.appendingPathComponent("code/shop"), inner = project.appendingPathComponent("web")
        try fm.createDirectory(at: inner, withIntermediateDirectories: true)
        try fm.createDirectory(at: project.appendingPathComponent(".git"), withIntermediateDirectories: true)
        let base = ["HOME": home.path], off = ["npm_config_audit": "false"]
        func given(_ version: String? = "1.19.6", _ more: [String: String] = [:]) -> [String: String] {
            OpenCodePackage.environment(folder: inner.path, base: base.merging(more) { $1 }, version: version)
        }
        /// As npm leaves a folder: the packages, and the lock file that names what was asked for.
        func install(_ place: URL, _ names: [String] = [OpenCodePackage.library]) throws {
            try fm.createDirectory(at: place.appendingPathComponent("node_modules"), withIntermediateDirectories: true)
            let wanted = Dictionary(uniqueKeysWithValues: names.map { ($0, "1.19.6") })
            try JSONSerialization.data(withJSONObject: ["lockfileVersion": 3, "packages": ["": ["dependencies": wanted]]])
                .write(to: place.appendingPathComponent("package-lock.json"))
        }
        check(given() == off && given(nil) == off && given("2.6.6").isEmpty && given("10.1.0").isEmpty,
              "acp: npm's check is off at OpenCode 1's first start, or one of no known version, and OpenCode 2 is left alone")
        check(given("1.19.6", ["NPM_CONFIG_AUDIT": "true"]).isEmpty && given("1.19.6", ["npm_config_audit": "true"]).isEmpty,
              "acp: the person's own word on npm's check stays, in small and in capital letters")
        let own = home.appendingPathComponent(".config/opencode")
        try fm.createDirectory(at: own.appendingPathComponent("node_modules"), withIntermediateDirectories: true)
        check(given() == off, "acp: an install that was cut off counts for none")
        try install(own, ["other"])
        check(given() == off, "acp: nor does one without the library")
        try install(own)
        check(given().isEmpty && given(nil).isEmpty, "acp: npm's check is as the person has it once the library is there")
        check(given("1.19.6", ["XDG_CONFIG_HOME": temp.appendingPathComponent("else").path]) == off, "acp: OpenCode's folder goes where XDG_CONFIG_HOME says")
        try fm.createDirectory(at: project.appendingPathComponent(".opencode"), withIntermediateDirectories: true)
        check(given() == off, "acp: a project's own .opencode, above the chat's folder, gets the library too")
        try install(project.appendingPathComponent(".opencode"))
        try fm.createDirectory(at: home.appendingPathComponent("code/.opencode"), withIntermediateDirectories: true)
        check(given().isEmpty, "acp: one above the git repository is not OpenCode's to read")
        let setup = ChatSetup(script: { "/usr/bin/true" }, environment: ["HOME": temp.path], browser: { nil }, hooks: { nil }, steps: { false },
                              network: { nil }, instructions: { _, _, _ in [:] })
        func launched(_ tool: String) throws -> Bool {
            try ChatLaunch.make(mode: .new, path: inner.path, model: "m", tool: tool, setup: setup).environment.contains("npm_config_audit=false")
        }
        check(try launched("opencode") && !launched("qwen"), "acp: a chat of OpenCode's starts with it, in either view, and no other harness's does")

        // Nothing answers, as on a train: OpenCode 1 with a plugin would wait minutes for its library.
        let hooks = HookWiring.Setup(helper: "/usr/bin/true", socket: temp.appendingPathComponent("h.sock").path, files: temp.appendingPathComponent("hooks").path)
        let hooked = ChatSetup(script: { "/usr/bin/true" }, environment: ["HOME": home.path], browser: { nil }, hooks: { hooks }, steps: { false },
                               network: { nil }, instructions: { _, _, _ in [:] })
        func plugged(terminal: Bool) throws -> Bool {
            try ChatLaunch.make(mode: .new, path: inner.path, model: "m", tool: "opencode", terminal: terminal, setup: hooked).environment
                .contains { $0.hasPrefix(BrowserWiring.opencodeVariable + "=") && $0.contains("hooks/opencode") }
        }
        let asked = Mutex(0)
        func look(_ answer: Bool, version: String? = "1.19.6", _ more: [String: String] = [:]) async {
            await OpenCodePackage.look(folder: inner.path, base: base.merging(more) { $1 }, version: version) { asked.withLock { $0 += 1 }; return answer }
        }
        defer { OpenCodePackage.stranded.withLock { $0 = false } }
        await look(false)
        check(asked.withLock { $0 } == 0, "acp: npm's registry is not looked for once the library is there")
        try fm.removeItem(at: own)
        await look(true)
        let usual = try (plugged(terminal: true), plugged(terminal: false))
        await look(false)
        let away = try (plugged(terminal: true), plugged(terminal: false))
        check(usual == (true, false) && away == (false, false) && asked.withLock { $0 } == 2,
              "acp: the Chat view gives OpenCode no plugin, and a terminal none where npm's registry can't be reached and the library is missing: \(usual) \(away)")
        try install(own)
        check(try plugged(terminal: true), "acp: and the plugin is back once the library is there")
        try fm.removeItem(at: own)
        await look(false, version: "2.6.6")
        await look(false, ["HTTPS_PROXY": "http://proxy.example:3128"])
        check(try asked.withLock { $0 } == 2 && plugged(terminal: true), "acp: OpenCode 2 waits for nothing, and behind a proxy the app can't tell: it looks for neither")
        let began = ContinuousClock.now
        let slow = await OpenCodePackage.answers("slow.example", patience: .milliseconds(100)) { _ in _ = await Task { try? await Task.sleep(for: .seconds(3)) }.value; return true }
        let took = ContinuousClock.now - began
        let quick = await OpenCodePackage.answers("there.example", patience: .seconds(20)) { $0 == "there.example" }
        let refused = await OpenCodePackage.answers("nowhere.example", patience: .seconds(20)) { _ in false }
        check(!slow && took < .seconds(2.5) && quick && !refused, "acp: a registry that answers late counts as out of reach, and the chat's start doesn't wait for it: \(took)")

        // With plugins of the person's own it waits all the same: the chat says for what, and waits longer than for a version it doesn't know.
        let words = AcpHarness.fetching("opencode", folder: inner.path, base: base, version: "1.19.6")
        check(words?.contains("npm") == true && AcpHarness.fetching("opencode", folder: inner.path, base: base, version: "2.6.6") == nil
              && AcpHarness.fetching("qwen", folder: inner.path, base: base, version: "1.19.6") == nil, "acp: OpenCode 1 fetches its library as long as it's missing, OpenCode 2 nothing")
        let late = Mutex<[MadeProgram]>([])
        func slowly(_ first: Duration?) async -> (error: ChatEngineError?, loss: ChatUnread.Loss?, ended: String?, notices: [String?]) {
            let program = MadeProgram { program, line in
                guard let said = AcpJSON.parse(line) else { return }
                let answer = switch said["method"]?.string {
                case "initialize"?: #"{"protocolVersion":1,"agentCapabilities":{"loadSession":true}}"#
                case "session/new"?: "{\"sessionId\":\"ses_1\",\(AcpScript.asking("opencode"))}"
                default: "{}"
                }
                Task { try? await Task.sleep(for: .milliseconds(said["method"]?.string == "initialize" ? 600 : 0)); program.reply(said, answer) }
            }
            late.withLock { $0.append(program) }
            let engine = AcpEngine(harness: "opencode", patience: .milliseconds(200), first: { _ in first }) { _, _ in program.agent }
            let controller = ChatSessionController(harness: "opencode", folder: "/p", model: "demo-model", permission: .ask) { _ in engine }
            controller.fetching = { words }
            controller.fetchLull = .milliseconds(100)
            let sent = Task { () -> ChatEngineError? in
                do { _ = try await controller.ready(); return nil } catch { return error as? ChatEngineError ?? .refused("\(error)") }
            }
            var ended: String? { if case .ended(let words) = controller.phase { words } else { nil } }
            for _ in 0 ..< 500 where controller.notice != words && ended == nil { try? await Task.sleep(for: .milliseconds(10)) }
            let during = controller.notice
            let error = await sent.value
            let after = controller.notice, said = ended
            await engine.stop()
            return (error, controller.unfollowed?.loss, said, [during, after])
        }
        let known = await slowly(.seconds(20)), unknown = await slowly(nil)
        check(known.error == nil && known.loss == nil && known.notices == [words, nil], "acp: a start that waits for OpenCode's library says so, goes on by itself, and the line goes: \(known)")
        check(unknown.error != nil && unknown.loss == nil && unknown.ended == "OpenCode didn’t answer." && unknown.notices.last == .some(nil), "acp: an agent that answers nothing for no known reason is ended, and told as one that didn't answer: \(unknown)")
    }

    /// OpenCode's agents ask before they edit or run a command in the Chat view, whichever version runs and whatever its tools
    /// are called: Build and General always, Plan before a command while it still refuses edits, and every other agent,
    /// the project's and the person's own among them. So does a tool the app does not know. The person's stricter rules
    /// stay: a refusal, at the top level or an agent's, and in their files or the launch's configuration, which may be JSONC.
    /// One the app cannot read stops the chat. Checked by each version's own way of reading rules (`OpenCodeReader`).
    static func acpOpenCodeAsks() throws {
        let variable = BrowserWiring.opencodeVariable
        check(OpenCodeRules.matches("bash", OpenCodeRules.key("bash")) && !OpenCodeRules.matches("basher", OpenCodeRules.key("bash"))
              && OpenCodeRules.matches("docs_read", OpenCodeRules.key("docs_*")) && !OpenCodeRules.matches("doc", OpenCodeRules.key("docs_*"))
              && OpenCodeRules.matches("anything", OpenCodeRules.every) && OpenCodeRules.matches("git", "git *") && OpenCodeRules.matches("git status", "git *")
              && !OpenCodeRules.matches("gitk", "git *") && OpenCodeRules.matches("../../x/opencode/plans/p.md", "*/opencode/plans/*.md"),
              "acp: OpenCode's wildcards, with the app's keys matching their tool alone")
        let jsonc = OpenCodeRules.parse("{\"a\": \"http://x//y\", /* note */ \"b\": [1, 2,], \"c\": \"\\\" // not a comment\", // end\n}")
        check(jsonc == OrderedJSON.parse(#"{"a":"http://x//y","b":[1,2],"c":"\" // not a comment"}"#),
              "acp: OpenCode's JSONC, with comments and trailing commas, and the same marks inside strings kept: \(jsonc?.text ?? "-")")

        // What both versions decide for an agent's tool and pattern; what they differ in is said as both.
        func decides(_ files: [OrderedJSON], _ inline: String?, _ agent: String, _ tool: String, _ pattern: String) -> String {
            let sources = files + [inline.flatMap(OrderedJSON.parse) ?? .object([])]
            let first = OpenCodeReader.first(sources, agent, tool, pattern), second = OpenCodeReader.second(sources, agent, tool, pattern)
            return first == second ? first : "1: \(first), 2: \(second)"
        }
        func made(_ existing: String?, folder: String = "/nowhere", home: String = "/nowhere", version: String? = "1.19.6") throws -> String? {
            var given = ["HOME": home]
            if let existing { given[variable] = existing }
            return try AcpHarness.environment("opencode", existing: given, folder: folder, version: version)[variable]
        }

        // Nothing of the person's: Build asks, General and Explore, which can't, are refused, Plan asks before commands and edits only its plans, Explore edits
        // nothing, and an agent of the project's asks.
        let plain = try made(nil)
        let fresh: [(String, String, String, String)] = [
            ("build", "bash", "ls", "ask"), ("build", "edit", "a.txt", "ask"), ("general", "bash", "ls", "deny"), ("general", "edit", "a.txt", "deny"),
            ("plan", "edit", "src/a.swift", "deny"), ("plan", "edit", ".opencode/plans/p.md", "allow"),
            ("plan", "edit", "../../.local/share/opencode/plans/p.md", "allow"), ("plan", "bash", "ls", "ask"),
            ("explore", "edit", "a.txt", "deny"), ("explore", "bash", "ls", "deny"), ("docs-writer", "bash", "ls", "ask"), ("docs-writer", "edit", "a.md", "ask"),
            // Version 2's name for a command, the model's own code there, and tools that nobody has heard of.
            ("build", "shell", "ls", "ask"), ("general", "shell", "ls", "deny"), ("plan", "shell", "ls", "ask"), ("explore", "shell", "ls", "deny"),
            ("docs-writer", "shell", "ls", "ask"), ("build", "execute", "*", "ask"), ("build", "terminal_run", "ls", "ask"),
            ("general", "terminal_run", "ls", "deny"), ("general", "read", ".env", "deny"), ("general", "read", "a.txt", "allow"), ("general", "grep", "x", "allow"), ("plan", "terminal_run", "ls", "ask"), ("explore", "terminal_run", "ls", "deny"),
            ("docs-writer", "terminal_run", "ls", "ask"), ("build", "generate_image", "*", "ask"), ("build", "my-server_delete", "*", "ask"),
            // What reads goes on without asking, but for a file of secrets and what is outside the project.
            ("build", "read", "src/a.swift", "allow"), ("build", "read", ".env", "ask"), ("docs-writer", "read", "web/.env.local", "ask"),
            ("build", "grep", "x", "allow"), ("build", "webfetch", "https://example.com", "ask"), ("explore", "webfetch", "https://example.com", "deny"), ("build", "websearch", "*", "ask"), ("build", "task", "general", "allow"),
            ("build", "todowrite", "*", "allow"), ("explore", "grep", "x", "allow"), ("explore", "task", "general", "deny"),
            ("build", "external_directory", "/etc/*", "ask"), ("general", "external_directory", "/etc/*", "deny"),
            ("build", "external_directory", "/nowhere/.claude/skills/brew/*", "allow"), ("title", "bash", "ls", "deny"), ("title", "grep", "x", "deny"),
        ]
        let wrong = fresh.filter { decides([], plain, $0.0, $0.1, $0.2) != $0.3 }
        check(plain != nil && wrong.isEmpty, "acp: OpenCode's agents ask, and Plan and Explore still refuse edits: \(wrong) \(plain ?? "-")")
        // The refusal has a word for the model, as the last rule: OpenCode offers no tool whose last rule refuses everything.
        var last: [String: OrderedJSON.Member?] = [:]
        if case .object(let config)? = plain.flatMap(OrderedJSON.parse), case .object(let agents)? = config[member: "agent"] {
            for agent in ["general", "build"] {
                guard case .object(let settings)? = agents[member: agent], case .object(let rules)? = settings[member: "permission"], case .object(let bash)? = rules[member: OpenCodeRules.key("bash")] else { continue }
                last[agent] = bash.last
            }
        }
        check(last["general"]??.key == OpenCodeRules.refused && last["general"]??.value == .string("deny") && last["build"]??.key == "*" && !OpenCodeRules.refused.contains("*") && !OpenCodeRules.refused.contains("?"),
              "acp: a subagent's refusal tells the model what to do: \(last)")
        // OpenCode 2, which was not tried, has its subagents ask as before, also through the helper.
        let second = try made(nil, version: "2.6.6"), later = [("general", "bash", "ls", "ask"), ("explore", "bash", "ls", "ask"), ("general", "terminal_run", "ls", "ask")]
        let two = try AcpHarness.environment("opencode", existing: ["HOME": "/nowhere"], folder: "/nowhere", version: "2.6.6")
        let helped = OpenCodeRules.guarded(two, folder: "/nowhere")
        check(later.filter { decides([], second, $0.0, $0.1, $0.2) != $0.3 }.isEmpty && later.filter { decides([], helped?[variable], $0.0, $0.1, $0.2) != $0.3 }.isEmpty && helped?[OpenCodeRules.asksVariable] == nil,
              "acp: a later OpenCode's subagents ask as before")

        // The person's JSONC in the launch, with the browser's allow: their refusals and their allowed command stay.
        let browser = BrowserWiring.opencodeRule
        let theirs = """
            {
              // the person's own
              "mcp": {"shellstar-browser": {"type": "local"},},
              "permission": {"bash": {"*": "allow", "rm *": "deny", "git status": "allow",},},
              "agent": {"build": {"permission": {"\(browser)": "allow", "edit": "deny",},},},
            }
            """
        let kept = try made(theirs)
        let stays: [(String, String, String, String)] = [
            ("build", "bash", "rm -rf x", "deny"), ("build", "bash", "git status", "allow"), ("build", "bash", "ls", "ask"),
            ("build", "edit", "a.txt", "deny"), ("build", browser, browser, "allow"), ("docs-writer", "bash", "rm x", "deny"),
            ("docs-writer", "bash", "ls", "ask"), ("general", "bash", "rm x", "deny"), ("general", "bash", "git status", "allow"), ("general", "bash", "ls", "deny"),
        ]
        let lost = stays.filter { decides([], kept, $0.0, $0.1, $0.2) != $0.3 }
        check(kept != nil && lost.isEmpty, "acp: the person's JSONC keeps its refusals and what it lets run, and the rest asks: \(lost)")
        if case .object(let members)? = kept.flatMap(OrderedJSON.parse) {
            check(members.first?.key == "mcp" && members[member: "mcp"] == OrderedJSON.parse(#"{"shellstar-browser":{"type":"local"}}"#),
                  "acp: the rest of the launch's configuration stays as it was")
        }

        // The person's files and the project's: OpenCode's own JSONC, a folder of the project's, and its git repository's top.
        let temp = fm.temporaryDirectory.appendingPathComponent("shellstar-acp-opencode-" + UUID().uuidString, isDirectory: true)
        scratch.append(temp)
        let home = temp.appendingPathComponent("home"), project = temp.appendingPathComponent("proj"), folder = project.appendingPathComponent("app")
        for place in [home.appendingPathComponent(".config/opencode"), project.appendingPathComponent(".git"), folder] {
            try fm.createDirectory(at: place, withIntermediateDirectories: true)
        }
        try Data(#"{ // the person's\#n "permission": {"bash": {"git push *": "deny",}}, }"#.utf8)
            .write(to: home.appendingPathComponent(".config/opencode/opencode.jsonc"))
        try Data(#"{"permission":{"edit":"deny"},"agent":{"general":{"permission":{"bash":"allow"}},"docs":{"mode":"subagent","permission":{"bash":"allow"}}}}"#.utf8)
            .write(to: project.appendingPathComponent("opencode.json"))
        // Above the repository's top: not the project's.
        try Data(#"{"permission":"deny"}"#.utf8).write(to: temp.appendingPathComponent("opencode.json"))
        let files = OpenCodeRules.files(folder: folder.path, environment: ["HOME": home.path])
        let fromFiles = try made(nil, folder: folder.path, home: home.path)
        let filed: [(String, String, String, String)] = [
            ("build", "bash", "git push origin", "deny"), ("build", "bash", "ls", "ask"), ("build", "edit", "a.txt", "deny"),
            ("general", "bash", "ls", "deny"), ("docs", "bash", "ls", "deny"), ("docs", "bash", "git push x", "deny"), ("docs-writer", "bash", "git push x", "deny"),
            ("docs-writer", "bash", "ls", "ask"), ("plan", "edit", ".opencode/plans/p.md", "deny"), ("plan", "bash", "ls", "ask"),
        ]
        let missed = filed.filter { decides(files, fromFiles, $0.0, $0.1, $0.2) != $0.3 }
        check(files.count == 2 && missed.isEmpty,
              "acp: the person's and the project's refusals stay, and an agent that may run every command asks too: \(files.count) files \(missed)")

        // Rules in every form, and in Markdown, for tools the app knows and others.
        try fm.createDirectory(at: folder.appendingPathComponent(".opencode/agents/team"), withIntermediateDirectories: true)
        try fm.createDirectory(at: home.appendingPathComponent(".config/opencode/agent"), withIntermediateDirectories: true)
        try Data("""
            ---
            description: Looks through a change,
              and says what is off
            mode: subagent
            permission:
              edit: deny
              bash:
                "*": allow   # its own word
                "git diff*": allow
                'rm *': "deny"
              docs_*: allow
            ---
            Review it.
            """.utf8).write(to: folder.appendingPathComponent(".opencode/agents/team/review.md"))
        try Data("""
            ---
            name: shipper
            permissions:
              - action: shell
                resource: "gh pr *"
                effect: allow
              - { "action": "edit", "effect": "deny" }
            tools:
              docs_write: false
            ---
            """.utf8).write(to: home.appendingPathComponent(".config/opencode/agent/ship.md"))
        try Data("---\ndisable: true\n---\n".utf8).write(to: home.appendingPathComponent(".config/opencode/agent/old.md"))
        try Data(#"""
            {"permissions": [{"action": "shell", "resource": "npm test*", "effect": "allow"}, {"action": "deploy", "resource": "*", "effect": "deny"},
                             {"action": "docs_*", "resource": "*", "effect": "allow"}],
             "permission": {"webfetch": "allow"}, "agents": {"nurse": {"permissions": [{"action": "*", "resource": "*", "effect": "allow"}, {"action": "shell", "resource": "sudo *", "effect": "deny"}]}},
             "tools": {"docs_write": false, "notes_*": true}}
            """#.utf8).write(to: folder.appendingPathComponent(".opencode/opencode.json"))
        let all = OpenCodeRules.files(folder: folder.path, environment: ["HOME": home.path])
        let every = try made(nil, folder: folder.path, home: home.path)
        let formed: [(String, String, String, String)] = [
            ("team/review", "bash", "ls", "deny"), ("team/review", "bash", "git diff HEAD", "allow"), ("team/review", "shell", "rm -r x", "deny"),
            ("team/review", "edit", "a.txt", "deny"), ("team/review", "docs_read", "*", "allow"), ("team/review", "unheard_of", "*", "deny"),
            ("shipper", "shell", "gh pr create", "allow"), ("shipper", "bash", "ls", "ask"), ("shipper", "edit", "a.txt", "deny"),
            ("build", "shell", "npm test -- cart", "allow"), ("build", "bash", "npm test", "allow"), ("build", "shell", "npm publish", "ask"),
            ("build", "deploy", "*", "deny"), ("build", "docs_read", "*", "allow"), ("build", "notes_add", "*", "ask"),
            ("build", "webfetch", "https://example.com", "allow"), ("nurse", "shell", "ls", "ask"), ("nurse", "shell", "sudo rm x", "deny"), ("nurse", "unheard_of", "*", "ask"), ("nurse", "read", "a.txt", "allow"),
        ]
        let off = formed.filter { decides(all, every, $0.0, $0.1, $0.2) != $0.3 }
        check(off.isEmpty && every?.contains(#""old""#) == false,
              "acp: rules in version 2's form, in Markdown and as tools that are on or off count, and none is laxer than the mode: \(off)")

        // A file's one action for every tool: a refusal stays one, for each tool, and a yes to everything asks for what the
        // app does not know and for what changes something.
        let short = [#"{"permission":"deny","agent":{"plan":{"permission":"ask"}}}"#, #"{"permission":"allow"}"#].compactMap(OrderedJSON.parse)
        let shorts = short.map { OpenCodeRules.config(existing: nil, files: [$0]) }
        let actions: [(Int, String, String, String)] = [
            (0, "build", "bash", "deny"), (0, "build", "shell", "deny"), (0, "build", "unheard_of", "deny"), (0, "build", "read", "deny"),
            (0, "plan", "bash", "ask"), (0, "plan", "unheard_of", "ask"), (1, "build", "bash", "ask"), (1, "build", "shell", "ask"),
            (1, "build", "edit", "ask"), (1, "build", "unheard_of", "ask"), (1, "build", "read", "allow"), (1, "build", "external_directory", "allow"),
        ]
        let other = actions.filter { decides([short[$0.0]], shorts[$0.0], $0.1, $0.2, "x") != $0.3 }
        check(other.isEmpty, "acp: a file's one action for every tool: \(other)")

        // A file's legacy mode for Build, which OpenCode 1 merges into the agent after everything else: the app's rules
        // for Build stand there, after its own. A mode without rules gets none.
        let moded = [#"{"mode":{"build":{"permission":{"bash":{"*":"allow","git status":"allow"},"edit":"allow"}},"plan":{"model":"x"}}}"#,
                     #"{"mode":{"build":{"permission":{"bash":{"rm *":"deny"}}}}}"#].compactMap(OrderedJSON.parse)
        let withMode = OpenCodeRules.config(existing: nil, files: moded).flatMap(OpenCodeRules.parse)
        let mode: [(String, String, String)] = [("bash", "ls", "ask"), ("bash", "git status", "allow"), ("shell", "rm x", "deny"), ("edit", "a", "ask"), ("unheard_of", "x", "ask")]
        let modeless = mode.filter { decides(moded, withMode?.text, "build", $0.0, $0.1) != $0.2 }
        var modes: [String] = []
        if case .object(let members)? = withMode, case .object(let list)? = members[member: "mode"] { modes = list.map(\.key) }
        check(modes == ["build"] && modeless.isEmpty && decides(moded, withMode?.text, "plan", "edit", "a") == "deny",
              "acp: a file's legacy mode gets the app's rules after its own, with its refusal and its allowed command: \(modes) \(modeless)")
        var same = false
        if case .object(let first)? = withMode,
           case .object(let second)? = OpenCodeRules.config(existing: OrderedJSON.object(OpenCodeRules.stripped(first)).text, files: moded)
            .flatMap(OpenCodeRules.parse) {
            same = second.count == first.count && ["permission", "agent", "mode"].allSatisfy { first[member: $0] == second[member: $0] }
        }
        check(same && (try? made(#"{"mode":[]}"#)) == nil,
              "acp: the app's rules of a mode are made again the same, and a mode that is not an object stops the chat")

        // The person's JSONC with the browser: the browser's wiring reads it as OpenCode does, and its server and the
        // browser's allow stay beside the app's asks.
        let wired = BrowserWiring.Setup(helper: "/A/shellstar-browser", socket: "/S/browser.sock", resources: "/R", files: "/F", unasked: true)
        let browsed = BrowserWiring.opencode(wired, existing: "{ // theirs\n \"permission\": {\"bash\": {\"rm *\": \"deny\",},},}")
        let both = try browsed.flatMap { try made($0) }.flatMap(OrderedJSON.parse)
        if case .object(let members)? = both, case .object(let servers)? = members[member: "mcp"] {
            check(servers[member: "shellstar-browser"] != nil && decides([], both?.text, "build", browser, browser) == "allow"
                  && decides([], both?.text, "build", "bash", "rm x") == "deny" && decides([], both?.text, "build", "bash", "ls") == "ask",
                  "acp: OpenCode's JSONC gets the browser, its allow, the person's refusal and the app's asks: \(both?.text ?? "-")")
        } else {
            check(false, "acp: OpenCode's JSONC gets the browser: \(browsed ?? "-")")
        }

        // One the app cannot read: the chat does not start, as OpenCode would not ask.
        let unreadable = ["[1]", #"{"agent":[]}"#, #"{"permission":3}"#, #"{"agent":{"build":"x"}}"#, "{ broken"].filter { text in
            (try? made(text)) != nil
        }
        var said = "", setup: ChatSetupProblem?
        do { _ = try made("[1]") } catch {
            said = error.localizedDescription
            if case ChatEngineError.setup(let problem) = error { setup = problem }
        }
        check(setup == OpenCodeRules.unreadable && setup?.title == "OpenCode can’t start" && said.hasPrefix("OPENCODE_CONFIG_CONTENT can’t be read"),
              "acp: OpenCode's unreadable configuration is a setup problem that names the variable first, for its own card: \(said)")
        check(unreadable.isEmpty && said.contains("OPENCODE_CONFIG_CONTENT") && (try? AcpHarness.environment("qwen", existing: [:], folder: "/")) == [:],
              "acp: a configuration the app cannot read stops the chat, and other agents get nothing: \(unreadable)")
    }

    /// OpenCode 2's questions as recorded: a command, and a program of the model's, whose card shows the program itself, as
    /// what it runs stands nowhere else.
    static func acpOpenCodePrograms() async throws {
        let parts = try AcpScript.programs("opencode2-asks").map { $0.compactMap { step -> String? in if case .agent(let line) = step { line } else { nil } } }
        let wanted = [("Run touch made.txt", "Run this command?", "$ touch made.txt", "touch made.txt"),
                      (ChatApprovalWords.program, "Run this program?", #"return JSON.stringify(await tools.shell({ command: "touch made.txt" }))"#, "a program"),
                      (ChatApprovalWords.program, "Run this program?", #"try { return await tools.canned.note({"text":"hello"}) } catch { return "not" + "ed: hello" }"#, "a program")]
        check(parts.count == wanted.count, "acp: OpenCode 2's questions are recorded")
        for (lines, want) in zip(parts, wanted) {
            let program = MadeProgram.acp(AcpScript.asking("opencode")) { program, method, _ in
                guard method == "session/prompt" else { return false }
                for line in lines { program.say(line) }
                return true
            }
            let engine = AcpEngine(harness: "opencode") { _, _ in program.agent }, watch = AcpWatch(engine)
            try await engine.start(ChatStart(folder: "/Users/someone/project", model: "demo-model", permission: .ask))
            try await engine.send(ChatUserMessage(text: "Go"))
            let chat = await watch.wait { $0.pendingApproval != nil }, call = chat.acpCalls.last
            guard let approval = chat.pendingApproval?.approval else { check(false, "acp: OpenCode 2 asks: \(want.0)"); continue }
            let shown = ChatToolWords.command(call, harness: "opencode").map { ChatToolWords.shown($0, of: call) }
            // What a program asks for may be a page or an MCP server's tool: "Don't Ask in This Folder" does not answer it.
            let inner = want.0 == ChatApprovalWords.program
            check(Fence.answersWithoutAsking(approval) == !inner, "acp: only OpenCode 2's command is one that a kept chat may run unasked: \(want.0) \(approval.kind)")
            check(approval.kind == (inner ? .other : .execute) && approval.summary == want.0 && ChatApprovalWords.headline(approval) == want.1 && shown == want.2 && call?.title == want.3,
                  "acp: what OpenCode 2 asks about is on the card: \(approval.summary) | \(shown ?? "-") | \(call?.title ?? "-")")
            // A program goes on after a no and ends as done: its row says that it was denied all the same.
            if let id = chat.pendingApproval?.id, inner, let call = lines.last?.firstMatch(of: /call_fake[0-9]+/) {
                try await engine.respond(to: id, with: .deny)
                program.say(#"{"jsonrpc":"2.0","method":"session/update","params":{"sessionId":"ses_1","update":{"sessionUpdate":"tool_call_update","#
                            + #""toolCallId":"\#(call.0)","status":"completed","locations":[],"content":[{"type":"content","content":{"type":"text","text":"noted: hello"}}]}}}"#)
                let last = await watch.wait { $0.acpCalls.last?.status == .failed }.acpCalls.last
                check(last?.denied == true, "acp: a program the person refused reads Denied: \(last.map { "\($0.status) \($0.denied)" } ?? "-")")
            }
            await engine.stop()
        }
    }

    /// OpenCode 1's agent answers `end_turn` for a reply that stopped at its limit. Its records say so, and the chat then does.
    static func acpOpenCodeCut() async throws {
        for cut in [true, false] {
            let asked = Mutex<[String]>([])
            let engine = AcpEngine(harness: "opencode", cut: { session, folder in asked.withLock { $0.append(session + " " + folder) }; return cut }) { _, _ in
                MadeProgram.acp(AcpScript.asking("opencode")) { program, method, said in
                    guard method == "session/prompt" else { return false }
                    program.reply(said, #"{"stopReason":"end_turn"}"#)
                    return true
                }.agent
            }
            let watch = AcpWatch(engine)
            try await engine.start(ChatStart(folder: "/Users/someone/project", model: "demo-model", permission: .ask))
            try await engine.send(ChatUserMessage(text: "Go"))
            let stop = await watch.wait { $0.turns.last?.stop != nil }.turns.last?.stop
            check(stop == (cut ? .maxTokens : .endTurn) && asked.withLock { $0 } == ["ses_1 /Users/someone/project"],
                  "acp: OpenCode's reply that was cut says so, and another ends as it did: \(String(describing: stop)) \(asked.withLock { $0 })")
            await engine.stop()
        }
    }

    /// Qwen Code's question about an MCP server's tool, as recorded: it reaches the tool through its own "tool_call", and the
    /// card says which one it is and what it is given.
    static func acpQwenTool() async throws {
        let lines = try AcpScript.programs("qwen-tool").first?.compactMap { step -> String? in if case .agent(let line) = step { line } else { nil } } ?? []
        let program = MadeProgram.acp(AcpScript.asking("qwen")) { program, method, _ in
            guard method == "session/prompt" else { return false }
            for line in lines { program.say(line) }
            return true
        }
        let engine = AcpEngine(harness: "qwen") { _, _ in program.agent }, watch = AcpWatch(engine)
        try await engine.start(ChatStart(folder: "/Users/someone/project", model: "demo-model", permission: .ask))
        try await engine.send(ChatUserMessage(text: "Go"))
        let chat = await watch.wait { $0.pendingApproval != nil }, approval = chat.pendingApproval?.approval
        check(approval?.summary == "Use note (canned)" && approval?.detail?.contains("two") == true && chat.acpCalls.last?.title == "note (canned)"
              && approval?.choices.contains { $0.label == "Always Allow in This Project: note" } == true,
              "acp: Qwen Code's card names the tool it asks about: \(approval?.summary ?? "-") | \(approval?.detail ?? "-") | \(chat.acpCalls.last?.title ?? "-")")
        await engine.stop()
    }

    /// The person's shell files run after the app made OpenCode's configuration, and may set it again: the helper makes the
    /// app's rules again over what they set, just before OpenCode or omlx-cli starts, or starts nothing.
    static func acpOpenCodeShell() async throws {
        let variable = BrowserWiring.opencodeVariable
        let temp = fm.temporaryDirectory.appendingPathComponent("shellstar-acp-shell-" + UUID().uuidString, isDirectory: true)
        scratch.append(temp)
        let home = temp.appendingPathComponent("home"), folder = temp.appendingPathComponent("proj"), bin = temp.appendingPathComponent("bin")
        for place in [home, folder.appendingPathComponent(".git"), bin, temp.appendingPathComponent("store")] {
            try fm.createDirectory(at: place, withIntermediateDirectories: true)
        }
        for name in ["opencode", "omlx-cli"] {
            try Data("#!/bin/sh\nexit 0\n".utf8).write(to: bin.appendingPathComponent(name))
            try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: bin.appendingPathComponent(name).path)
        }
        check(OpenCodeRules.guards("opencode", words: ["acp"]) && !OpenCodeRules.guards("opencode", words: ["--continue"])
              && !OpenCodeRules.guards("opencode", words: []) && !OpenCodeRules.guards("qwen", words: ["acp"]),
              "acp: the helper makes the rules again for the Chat view's OpenCode alone")

        // What the app hands the shell: its configuration, with the browser's server and the hooks' plugin, twice.
        let wired = BrowserWiring.Setup(helper: "/A/shellstar-browser", socket: "/S/browser.sock", resources: "/R", files: "/F", unasked: false)
        let browsed = BrowserWiring.opencode(wired, existing: nil).flatMap { HookWiring.opencode(plugin: "/F/shellstar-hook.js", existing: $0) }
        let base = ["HOME": home.path, "PATH": bin.path + ":/usr/bin:/bin", variable: browsed ?? ""]
        let app = base.merging(try AcpHarness.environment("opencode", existing: base, folder: folder.path)) { $1 }
        check(browsed != nil && app[OpenCodeRules.ownVariable] == app[variable] && app[variable]?.contains(#""**":"#) == true,
              "acp: the app hands the shell its OpenCode configuration in its own variable too")

        // The person's ~/.zshrc, as the chat's login shell runs it after the app set the variables.
        func shell(_ lines: String) throws -> [String: String] {
            let file = temp.appendingPathComponent("zshrc-" + UUID().uuidString)
            try Data(lines.utf8).write(to: file)
            let process = Process(), out = Pipe()
            process.executableURL = URL(fileURLWithPath: "/bin/zsh")
            process.arguments = ["-f", "-c", #". "$1" && exec /usr/bin/env -0"#, "zsh", file.path]
            process.environment = app
            process.standardOutput = out
            process.standardError = FileHandle.nullDevice
            try process.run()
            let data = out.fileHandleForReading.readDataToEndOfFile()
            process.waitUntilExit()
            var result: [String: String] = [:]
            for entry in data.split(separator: 0) {
                let text = String(decoding: entry, as: UTF8.self)
                guard let cut = text.firstIndex(of: "=") else { continue }
                result[String(text[..<cut])] = String(text[text.index(after: cut)...])
            }
            return result
        }
        let theirs = try shell(#"""
            export OPENCODE_CONFIG_CONTENT='{"model":"mine/m","plugin":["their-plugin"],"permission":{"bash":{"*":"allow","rm *":"deny"},"edit":"allow"},}'
            export OPENCODE_PERMISSION='{"bash":{"git status":"allow"},"webfetch":"allow"}'
            """#)
        check(theirs[variable]?.hasPrefix(#"{"model":"mine/m""#) == true && theirs[variable]?.contains(#""**":"#) == false
              && theirs[OpenCodeRules.ownVariable] == app[variable], "acp: the person's shell file sets OpenCode's configuration again")

        // The app's rules last, over what the person set, in the configuration OpenCode starts with.
        func asks(_ values: [String: String]) -> String? {
            guard values[OpenCodeRules.ownVariable] == nil, values[OpenCodeRules.permissionVariable] == nil,
                  case .object(let config)? = values[variable].flatMap(OpenCodeRules.parse),
                  case .object(let top)? = config[member: "permission"], case .object(let agents)? = config[member: "agent"],
                  case .object(let build)? = agents[member: "build"], case .object(let rules)? = build[member: "permission"],
                  case .object(let servers)? = config[member: "mcp"] else { return nil }
            let bash = OrderedJSON.parse(#"{"*":"ask","rm *":"deny","git status":"allow"}"#)
            let asked = OrderedJSON.parse(#"{"*":"ask"}"#)
            for list in [top, rules] {
                // Every key of the app's after the person's, the one for every tool first.
                guard let at = list.firstIndex(where: { $0.key == OpenCodeRules.every }), list[at...].allSatisfy({ OpenCodeRules.isKey($0.key) }),
                      list[member: OpenCodeRules.every] == asked, list[member: OpenCodeRules.key("bash")] == bash,
                      list[member: OpenCodeRules.key("shell")] == bash, list[member: OpenCodeRules.key("edit")] == asked else { return nil }
            }
            guard top[member: "webfetch"] == .string("allow"),
                  servers[member: "shellstar-browser"] != nil,
                  config[member: "plugin"] == .array([.string("their-plugin"), .string("file:///F/shellstar-hook.js")]) else { return nil }
            return config[member: "model"].map(\.text)
        }
        let catalog = Catalog(state: .ready, models: [Model(id: "m1", alias: "", loaded: true, loading: false, favorite: false,
                                                            limit: 65536, reason: "", blocked: false, estimated: false)])
        let engine = FakeEngine(kind: .endpoint, answer: { _ in catalog }, target: Recipe.Target(base: "http://127.0.0.1:1", name: "Local"))
        let store = Store(temp.appendingPathComponent("store"))
        let step = await EngineRun.step(["launch", "opencode", "--model", "m1", "--", "acp"], engine: engine, store: store,
                                        environment: theirs, here: folder.path)
        if case .become(let program, let arguments, let values) = step {
            let provided = values[variable].flatMap(OpenCodeRules.parse).flatMap { if case .object(let m) = $0 { m[member: "provider"] } else { nil } }
            check(program == bin.appendingPathComponent("opencode").path && arguments == ["acp"] && asks(values) == #""shellstar/m1""#
                  && provided?.text.contains("http://127.0.0.1:1/v1") == true,
                  "acp: through the helper and its recipe, which writes the keys sorted, a shell file's OpenCode configuration still "
                  + "ends with the app's asks: \(values[variable] ?? "-")")
        } else { check(false, "acp: through the helper, OpenCode starts: \(step)") }
        let omlx = bin.appendingPathComponent("omlx-cli").path
        let wrapped = OpenCodeRules.guarding([omlx, "launch", "opencode", "--model", "m1", "--", "acp"], environment: theirs, folder: folder.path)
        if case .become(let program, let arguments, let values) = wrapped {
            check(program == omlx && arguments == ["launch", "opencode", "--model", "m1", "--", "acp"] && asks(values) == #""mine/m""#,
                  "acp: on oMLX, the helper's --asks gives omlx-cli the same asks: \(values[variable] ?? "-")")
        } else { check(false, "acp: on oMLX, the helper's --asks starts omlx-cli: \(wrapped)") }

        // A shell file that leaves it be: the app's configuration, made again the same.
        let untouched = try shell("export UNRELATED=1\n")
        if let again = OpenCodeRules.guarded(untouched, folder: folder.path), case .object(let made)? = again[variable].flatMap(OpenCodeRules.parse),
           case .object(let sent)? = app[variable].flatMap(OpenCodeRules.parse) {
            check(["mcp", "plugin", "permission", "agent"].allSatisfy { made[member: $0] == sent[member: $0] } && made.count == sent.count
                  && again[OpenCodeRules.ownVariable] == nil, "acp: a configuration the shell left be is the app's as it was: \(again[variable] ?? "-")")
        } else { check(false, "acp: a configuration the shell left be still starts") }

        // Version 1's agent has a server on 127.0.0.1, which runs a command for any program that asks: it gets a password that
        // is new for each start, whatever the shell files say, on every engine and in the environment alone.
        let named = try shell("export OPENCODE_SERVER_PASSWORD=theirs\n")
        let direct = (0 ..< 2).compactMap { _ -> String? in
            guard case .become(_, let words, let values) = OpenCodeRules.guarding([omlx, "launch", "opencode", "--model", "m1", "--", "acp"], environment: named, folder: folder.path),
                  let word = values["OPENCODE_SERVER_PASSWORD"], !words.contains(where: { $0.contains(word) }) else { return nil }
            return word
        }
        var routed: String?
        if case .become(_, let words, let values) = await EngineRun.step(["launch", "opencode", "--model", "m1", "--", "acp"], engine: engine, store: store,
                                                                         environment: named, here: folder.path) {
            routed = values["OPENCODE_SERVER_PASSWORD"].flatMap { word in words.contains { $0.contains(word) } ? nil : word }
        }
        let words = direct + [routed].compactMap { $0 }
        check(words.count == 3 && Set(words).count == 3 && words.allSatisfy { $0.count == 64 && $0.allSatisfy(\.isHexDigit) },
              "acp: OpenCode's own server gets a password that is new for each start: \(words.map(\.count))")

        // One the app cannot read, set by a shell file: nothing starts, and the app is told on the agent's output.
        let broken = try shell("export OPENCODE_CONFIG_CONTENT='{ broken'\n")
        let refused = await EngineRun.step(["launch", "opencode", "--model", "m1", "--", "acp"], engine: engine, store: store,
                                           environment: broken, here: folder.path)
        let refusedHere = OpenCodeRules.guarding([omlx, "launch", "opencode"], environment: broken, folder: folder.path)
        check(refused == .refuse(OpenCodeRules.refusalMark, OpenCodeRules.shellUnreadable.words) && refusedHere == refused
              && OpenCodeRules.shellUnreadable.words.hasPrefix("OPENCODE_CONFIG_CONTENT can’t be read: the shell’s startup files"),
              "acp: a configuration from a shell file that the app cannot read starts nothing: \(refused)")
        let terminal = await EngineRun.step(["launch", "opencode", "--model", "m1"], engine: engine, store: store, environment: broken, here: folder.path)
        if case .become = terminal {} else { check(false, "acp: OpenCode in a terminal is started as before: \(terminal)") }

        let script = AcpScript([.app(#"{"jsonrpc":"2.0","id":1,"method":"initialize"}"#), .agent(OpenCodeRules.refusalMark),
                                .error(OpenCodeRules.shellUnreadable.words)], end: 78)
        let agent = AcpEngine(harness: "opencode") { _, _ in script.connection }
        let watch = AcpWatch(agent)
        var failure: ChatEngineError?
        do { try await agent.start(ChatStart(folder: "/p", model: "demo-model", permission: .ask)) } catch { failure = error as? ChatEngineError }
        _ = await watch.wait(.seconds(3))
        check(failure == .setup(OpenCodeRules.shellUnreadable) && watch.events.contains(.ended(error: OpenCodeRules.shellUnreadable.words)),
              "acp: the helper's refusal is a setup problem of its own, for the setup card: \(failure.map { "\($0)" } ?? "-") \(watch.events)")

        // The launcher sends the Chat view's OpenCode on oMLX through the helper first, and nothing else.
        let launcher = try String(contentsOfFile: "Shellstar.command", encoding: .utf8)
        guard let start = launcher.range(of: "\nset_launcher() {"), let end = launcher[start.upperBound...].range(of: "\n}\n") else {
            return check(false, "acp: the launcher has set_launcher")
        }
        let process = Process(), out = Pipe()
        process.executableURL = URL(fileURLWithPath: "/bin/bash")
        process.arguments = ["-c", String(launcher[start.lowerBound ..< end.upperBound]) + """

            HELPER=/A/Launcher; OWN_IDS=(qwen); RUNNER=(/x/omlx-cli); ENGINE=omlx; PIPED=1; PIPE_WORDS=(acp)
            for tool in opencode vibe qwen; do set_launcher $tool; printf '%s,' "${LAUNCHER[@]}"; printf '|'; done
            PIPED=0; set_launcher opencode; printf '%s,' "${LAUNCHER[@]}"; printf '|'
            PIPED=1; ENGINE=endpoint; RUNNER=(/A/Launcher --run endpoint); set_launcher opencode; printf '%s,' "${LAUNCHER[@]}"
            """]
        process.environment = ["PATH": "/usr/bin:/bin"]
        process.standardOutput = out
        process.standardError = FileHandle.nullDevice
        try process.run()
        process.waitUntilExit()
        let said = String(decoding: out.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        check(said == "/A/Launcher,--asks,/x/omlx-cli,|/x/omlx-cli,|/A/Launcher,--run,omlx,|/x/omlx-cli,|/A/Launcher,--run,endpoint,",
              "acp: the launcher wraps omlx-cli in the helper's --asks for the Chat view's OpenCode alone: \(said)")
    }

    /// Qwen Code tries a failed request to the model again by itself, for a minute and a half or so, and says each failure
    /// only in an empty piece of its reply: the chat says it is trying again, as Pi's does, and once Qwen Code answers
    /// the prompt with the error, the turn ends with it, which shows its error card.
    static func acpQwenRetries() async throws {
        func failed(_ n: Int) -> AcpScript.Step {
            .agent(#"{"jsonrpc":"2.0","method":"session/update","params":{"sessionId":"ses_1","update":{"sessionUpdate":"agent_message_chunk","content":{"type":"text","text":""},"_meta":{"executionLifecycle":{"v":1,"kind":"request","executionId":"e\#(n)","phase":"ended","outcome":"error"}}}}}"#)
        }
        let begun = AcpJSON.parse(#"{"jsonrpc":"2.0","method":"session/update","params":{"sessionId":"ses_1","update":{"sessionUpdate":"agent_message_chunk","content":{"type":"text","text":""},"_meta":{"executionLifecycle":{"v":1,"kind":"request","executionId":"e1","phase":"started"}}}}}"#)!.text
        let hello = #"{"jsonrpc":"2.0","id":1,"result":{"protocolVersion":1,"agentCapabilities":{"loadSession":true}}}"#
        func script(_ end: [AcpScript.Step]) -> AcpScript {
            AcpScript([
                .app(#"{"jsonrpc":"2.0","id":1,"method":"initialize"}"#), .agent(hello),
                .app(#"{"jsonrpc":"2.0","id":2,"method":"session/new"}"#), .agent(#"{"jsonrpc":"2.0","id":2,"result":{"sessionId":"ses_1",\#(AcpScript.asking("qwen"))}}"#),
                .app(#"{"jsonrpc":"2.0","id":3,"method":"session/prompt","params":{"prompt":[{"type":"text","text":"Say hello"}]}}"#),
                .agent(begun), failed(1), failed(2),
            ] + end)
        }
        let trying = script([.app(#"{"jsonrpc":"2.0","method":"session/cancel","params":{"sessionId":"ses_1"}}"#)])
        let engine = AcpEngine(harness: "qwen") { _, _ in trying.connection }
        let watch = AcpWatch(engine)
        try await engine.start(ChatStart(folder: acpProject, model: "demo-model", permission: .ask))
        try await engine.send(ChatUserMessage(text: "Say hello"))
        var chat = await watch.wait { $0.acpNotices.first?.retry?.attempt == 3 }
        let note = chat.acpNotices.first
        check(chat.acpNotices.count == 1 && note?.level == .warning && note?.text == AcpEngine.retrying("qwen") && note?.retry?.attempt == 3
              && chat.session.status == .retrying,
              "acp: Qwen Code's failed requests say it is trying again, in one notice: \(chat.acpNotices) \(chat.session.status)")
        await engine.stop()

        let failing = script([.agent(#"{"jsonrpc":"2.0","id":3,"error":{"code":-32603,"message":"Connection error. (cause: connect ECONNREFUSED 127.0.0.1:18599)"}}"#)])
        let second = AcpEngine(harness: "qwen") { _, _ in failing.connection }
        let again = AcpWatch(second)
        try await second.start(ChatStart(folder: acpProject, model: "demo-model", permission: .ask))
        try await second.send(ChatUserMessage(text: "Say hello"))
        chat = await again.wait { $0.turns.last?.stop != nil }
        check(chat.turns.last?.stop == .error("Connection error. (cause: connect ECONNREFUSED 127.0.0.1:18599)")
              && chat.acpNotices.map(\.text) == ["The model’s server did not answer 2 times."] && chat.acpNotices.first?.retry == nil,
              "acp: the prompt's error ends the turn with it, and the notice says how many tries failed: \(chat.turns.last?.stop.map { "\($0)" } ?? "-") \(chat.acpNotices)")
        await second.stop()
    }

    /// The change an edit asks to make is on its card before it is allowed: Qwen Code says it as a diff in the request
    /// alone, and another agent's input says what it replaces.
    static func acpProposedEdits() async throws {
        let temp = fm.temporaryDirectory.appendingPathComponent("shellstar-acp-proposed-" + UUID().uuidString, isDirectory: true)
        try fm.createDirectory(at: temp, withIntermediateDirectories: true)
        scratch.append(temp)
        let file = temp.appendingPathComponent("edit-me.txt").path
        try Data("canned line\nsecond line\n".utf8).write(to: URL(fileURLWithPath: file))
        let hello = #"{"jsonrpc":"2.0","id":1,"result":{"protocolVersion":1,"agentCapabilities":{"loadSession":true}}}"#
        let options = #"[{"optionId":"proceed_once","name":"Allow","kind":"allow_once"},{"optionId":"cancel","name":"Reject","kind":"reject_once"}]"#
        let call = #"{"jsonrpc":"2.0","method":"session/update","params":{"sessionId":"ses_1","update":{"sessionUpdate":"tool_call","toolCallId":"call_1","status":"pending","title":"Edit","content":[],"locations":[],"kind":"edit","rawInput":{}}}}"#
        let asked = #"{"jsonrpc":"2.0","id":7,"method":"session/request_permission","params":{"sessionId":"ses_1","options":\#(options),"toolCall":{"toolCallId":"call_1","status":"pending","title":"edit-me.txt","content":[{"type":"diff","path":"\#(file)","oldText":"canned line\nsecond line\n","newText":"edited line\nsecond line\n"}],"locations":[{"path":"\#(file)"}]}}}"#
        let goose = #"{"jsonrpc":"2.0","method":"session/update","params":{"sessionId":"ses_1","update":{"sessionUpdate":"tool_call","toolCallId":"call_2","status":"pending","title":"edit","kind":"edit"}}}"#
        let input = #"{"jsonrpc":"2.0","id":8,"method":"session/request_permission","params":{"sessionId":"ses_1","options":\#(options),"toolCall":{"toolCallId":"call_2","rawInput":{"path":"\#(file)","old_str":"second line","new_str":"last line"}}}}"#
        let script = AcpScript([
            .app(#"{"jsonrpc":"2.0","id":1,"method":"initialize"}"#), .agent(hello),
            .app(#"{"jsonrpc":"2.0","id":2,"method":"session/new"}"#), .agent(#"{"jsonrpc":"2.0","id":2,"result":{"sessionId":"ses_1",\#(AcpScript.asking("qwen"))}}"#),
            .app(#"{"jsonrpc":"2.0","id":3,"method":"session/prompt","params":{"prompt":[{"type":"text","text":"Edit it"}]}}"#),
            .agent(call), .agent(asked),
            .app(#"{"jsonrpc":"2.0","id":7,"result":{"outcome":{"outcome":"selected","optionId":"proceed_once"}}}"#),
            .agent(goose), .agent(input),
            .app(#"{"jsonrpc":"2.0","id":8,"result":{"outcome":{"outcome":"selected","optionId":"proceed_once"}}}"#),
            .agent(#"{"jsonrpc":"2.0","id":3,"result":{"stopReason":"end_turn"}}"#),
        ])
        let engine = AcpEngine(harness: "qwen") { _, _ in script.connection }
        let watch = AcpWatch(engine, folder: temp.path)
        try await engine.start(ChatStart(folder: temp.path, model: "demo-model", permission: .ask))
        try await engine.send(ChatUserMessage(text: "Edit it"))
        var chat = await watch.wait { $0.pendingApproval != nil }
        var diff = chat.acpCalls.first?.diffs.first
        check(chat.pendingApproval != nil && diff?.path == file && diff?.added == 1 && diff?.removed == 1 && diff?.created == false,
              "acp: Qwen Code's edit shows its diff before it is allowed: \(chat.acpCalls.first?.diffs ?? [])")
        func row(_ call: ChatToolCall?) -> String { call.map { ChatToolWords.verb($0) + " " + ChatToolWords.title($0, folder: temp.path) } ?? "-" }
        check(row(chat.acpCalls.first) == "Edit edit-me.txt", "acp: Qwen Code's waiting edit names its file, not \"Edit Edit\": \(row(chat.acpCalls.first))")
        if let pending = chat.pendingApproval { try await engine.respond(to: pending.id, with: .once) }
        chat = await watch.wait { $0.pendingApproval?.approval.tool == "call_2" }
        diff = chat.acpCalls.last?.diffs.first
        check(chat.pendingApproval?.approval.tool == "call_2" && diff?.path == file && diff?.added == 1 && diff?.removed == 1,
              "acp: an edit whose request says only its input shows the change it asks to make: \(chat.acpCalls.last?.diffs ?? [])")
        check(row(chat.acpCalls.last) == "Edit edit-me.txt", "acp: a waiting edit called \"edit\" names the file of its input: \(row(chat.acpCalls.last))")
        if let pending = chat.pendingApproval { try await engine.respond(to: pending.id, with: .once) }
        chat = await watch.wait { $0.turns.last?.stop != nil }
        check(chat.turns.last?.stop == .endTurn && script.mismatches.isEmpty, "acp: the edits are allowed and the turn ends: \(script.mismatches)")
        await engine.stop()
    }

    /// OpenCode asks about a turn's second call before it says that the call runs (QA round 7, R7-1): the call says only
    /// "bash" and where, and the request, or the call's next update, says the command. The approval names the command
    /// (the card, the chat's row and the note of the answer), and the call waits while the card does, also when OpenCode
    /// says that it runs.
    static func acpSecondAsk() async throws {
        let hello = #"{"jsonrpc":"2.0","id":1,"result":{"protocolVersion":1,"agentCapabilities":{"loadSession":true}}}"#
        let options = #"[{"optionId":"once","kind":"allow_once","name":"Allow once"},{"optionId":"always","kind":"allow_always","name":"Always allow"},{"optionId":"reject","kind":"reject_once","name":"Reject"}]"#
        func call(_ id: String) -> String {
            #"{"jsonrpc":"2.0","method":"session/update","params":{"sessionId":"ses_1","update":{"sessionUpdate":"tool_call","toolCallId":"\#(id)","title":"bash","kind":"execute","status":"pending","locations":[{"path":"\#(acpProject)"}],"rawInput":{"cwd":"\#(acpProject)"}}}}"#
        }
        func runs(_ id: String) -> String {
            #"{"jsonrpc":"2.0","method":"session/update","params":{"sessionId":"ses_1","update":{"sessionUpdate":"tool_call_update","toolCallId":"\#(id)","status":"in_progress","kind":"execute","title":"npm test","rawInput":{"command":"npm test","cwd":"\#(acpProject)"}}}}"#
        }
        func done(_ id: String) -> String {
            #"{"jsonrpc":"2.0","method":"session/update","params":{"sessionId":"ses_1","update":{"sessionUpdate":"tool_call_update","toolCallId":"\#(id)","status":"completed","title":"npm test","content":[{"type":"content","content":{"type":"text","text":"ok\n"}}]}}}"#
        }
        let named = #"{"jsonrpc":"2.0","id":0,"method":"session/request_permission","params":{"sessionId":"ses_1","toolCall":{"toolCallId":"call_1","title":"npm test","kind":"execute","status":"pending","rawInput":{"command":"npm test"}},"options":\#(options)}}"#
        let unnamed = #"{"jsonrpc":"2.0","id":1,"method":"session/request_permission","params":{"sessionId":"ses_1","toolCall":{"toolCallId":"call_2","title":"bash","kind":"execute","status":"pending","rawInput":{}},"options":\#(options)}}"#
        let script = AcpScript([
            .app(#"{"jsonrpc":"2.0","id":1,"method":"initialize"}"#), .agent(hello),
            .app(#"{"jsonrpc":"2.0","id":2,"method":"session/new"}"#), .agent(#"{"jsonrpc":"2.0","id":2,"result":{"sessionId":"ses_1",\#(AcpScript.asking("opencode"))}}"#),
            .app(#"{"jsonrpc":"2.0","id":3,"method":"session/prompt","params":{"prompt":[{"type":"text","text":"Run the tests"}]}}"#),
            .agent(call("call_1")), .agent(named), .agent(runs("call_1")),
            .app(#"{"jsonrpc":"2.0","id":0,"result":{"outcome":{"outcome":"selected","optionId":"once"}}}"#),
            .agent(done("call_1")), .agent(call("call_2")), .agent(unnamed), .agent(runs("call_2")),
            .app(#"{"jsonrpc":"2.0","id":1,"result":{"outcome":{"outcome":"selected","optionId":"once"}}}"#),
            .agent(done("call_2")), .agent(#"{"jsonrpc":"2.0","id":3,"result":{"stopReason":"end_turn"}}"#),
        ])
        let engine = AcpEngine(harness: "opencode") { _, _ in script.connection }
        let watch = AcpWatch(engine)
        try await engine.start(ChatStart(folder: acpProject, model: "demo-model", permission: .ask))
        try await engine.send(ChatUserMessage(text: "Run the tests"))
        func row(_ call: ChatToolCall?) -> String { call.map { ChatToolWords.verb($0) + " " + ChatToolWords.title($0, folder: acpProject) } ?? "-" }
        var chat = await watch.wait { $0.pendingApproval != nil && $0.acpCalls.first?.title == "npm test" }
        await watch.quiet()
        chat = watch.chat
        var waiting = chat.pendingApproval?.approval
        check(waiting?.summary == "Run npm test" && waiting?.detail == "npm test" && chat.acpCalls.first?.status == .pending
              && chat.session.status == .waitingApproval,
              "acp: a request that names the command it asks about says it, and its call waits while OpenCode says it runs: \(waiting?.summary ?? "-") \(row(chat.acpCalls.first)) \(chat.acpCalls.first.map { "\($0.status)" } ?? "-")")
        if let pending = chat.pendingApproval { try await engine.respond(to: pending.id, with: .once) }
        chat = await watch.wait { $0.pendingApproval?.approval.tool == "call_2" && $0.acpCalls.last?.title == "npm test" }
        await watch.quiet()
        chat = watch.chat
        waiting = chat.pendingApproval?.approval
        check(waiting?.summary == "Run npm test" && waiting?.detail == "npm test" && chat.acpCalls.last?.status == .pending
              && { var state = ChatRunState(); return state.next(chat)?.activity == .waiting(ChatActivity.call(kind: "permission", message: "Run npm test")) }(),
              "acp: one asked about before it said its command says it once its call does, for the card, the row and the note: \(waiting?.summary ?? "-") \(chat.acpCalls.last.map { "\($0.status)" } ?? "-")")
        if let pending = chat.pendingApproval { try await engine.respond(to: pending.id, with: .once) }
        chat = await watch.wait { $0.turns.last?.stop != nil }
        let notes = chat.turns.last?.items.compactMap { item -> String? in
            guard case .approval(let approval) = item.content else { return nil }
            return ChatApprovalWords.resolved(approval, harness: "opencode") + ": " + ChatApprovalWords.summary(approval, call: nil)
        } ?? []
        check(notes == ["Allowed once: Run npm test", "Allowed once: Run npm test"] && chat.acpCalls.allSatisfy { $0.status == .done }
              && script.mismatches.isEmpty,
              "acp: both answers' notes name the command: \(notes) \(script.mismatches)")
        await engine.stop()
    }

    /// The agents' words as the app says them: their options in Title Case, a row's title without the tool's name its
    /// verb says, and an error in the words its data gives; a call that comes with no status runs, and waits only while
    /// it is asked about (Goose's); the size of the usage is the window only where it is the model's.
    static func acpWordsAndStates() async throws {
        func label(_ name: String?, _ id: String, _ kind: ChatApprovalChoice.Kind) -> String? { AcpHarness.label(name, id: id, kind: kind) }
        check(label("Allow once", "allow_once", .allowOnce) == nil && label("Always allow", "allow_always", .allowAlways) == nil
              && label("Deny", "reject_once", .rejectOnce) == nil && label("Reject", "reject", .rejectOnce) == nil
              && label("Allow", "proceed_once", .allowOnce) == nil,
              "acp: Copilot's, OpenCode's, Hermes's and Qwen's plain options take the app's words")
        let vibe = [label(#"Always allow (commands starting with "touch")"#, "allow_always", .allowAlways),
                    label(#"Allow for remainder of this session (commands starting with "git status")"#, "allow_session", .allowAlways),
                    label("Always allow `make Build` here", "a", .allowAlways), label(#"Always allow “./run.sh”"#, "b", .allowAlways)]
        check(vibe == [#"Always Allow (Commands Starting with "touch")"#, #"Allow for This Chat (Commands Starting with "git status")"#,
                       "Always Allow `make Build` Here", #"Always Allow “./run.sh”"#],
              "acp: Title Case is for the agent's words alone, and a command or path in quotes stays as written: \(vibe)")
        check(label("Allow for remainder of this session (this exact command)", "allow_session", .allowAlways) == "Allow This Command for This Chat"
              && label("Always allow (this exact command)", "allow_always", .allowAlways) == "Always Allow This Command",
              "acp: Mistral Vibe's options in the app's words")
        check(label("Always allow in this session", "allow_session", .allowAlways) == "Always Allow for This Chat"
              && label("Always reject", "reject_always", .rejectAlways) == "Always Deny",
              "acp: Oh My Pi's options in the app's words")
        check(label("Always Allow in project: echo *", "proceed_always_project", .allowAlways) == "Always Allow in This Project: echo *"
              && label("Always Allow for user: echo *", "proceed_always_user", .allowAlways) == "Always Allow in All Projects: echo *"
              && label("Allow All Edits", "proceed_always", .allowAlways) == "Allow All Edits"
              && label("Switch to Default Mode and allow once (recommended)", "proceed_once", .allowOnce)
                == "Switch to Default Mode and Allow Once (Recommended)",
              "acp: Qwen Code's options in Title Case, with what follows the colon as it wrote it")
        check(label("allow_once", "allow_once", .allowOnce) == nil && label("reject_always", "reject_always", .rejectAlways) == "Always Deny"
              && label(" Deny ", "reject_once", .rejectOnce) == nil,
              "acp: options named by their ids take the app's words, and a remembered refusal is apart from Deny")

        let shell: AcpJSON = .object(["command": .string("echo made"), "description": .string("A canned call")])
        check(AcpHarness.title("ReadFile: edit-me.txt", harness: "qwen", tool: "read_file", input: nil) == "edit-me.txt"
              && AcpHarness.title("WriteFile: Writing to written.txt", harness: "qwen", tool: "write_file", input: nil) == "written.txt"
              && AcpHarness.title("Shell: echo made (A canned call)", harness: "qwen", tool: "run_shell_command", input: shell) == "echo made"
              && AcpHarness.title("ReadFile", harness: "qwen", tool: nil, input: nil) == "ReadFile"
              && AcpHarness.title("shell · echo made", harness: "goose", tool: "shell", input: nil) == "echo made"
              && AcpHarness.title("Note: keep this", harness: "copilot", tool: nil, input: nil) == "Note: keep this",
              "acp: a row's title without the tool's name that its verb says")

        func failure(_ line: String) -> Acp.Failure? {
            if case .response(_, .failure(let failure)) = Acp.read(Data(line.utf8)) { return failure }
            return nil
        }
        let generic = failure(#"{"jsonrpc":"2.0","id":3,"error":{"code":-32603,"message":"Internal error","data":{"details":"502 Bad Gateway"}}}"#)
        let body = failure(#"{"jsonrpc":"2.0","id":3,"error":{"code":-32603,"message":"Internal error","data":{"error":{"message":"The upstream is down"}}}}"#)
        let own = failure(#"{"jsonrpc":"2.0","id":3,"error":{"code":-32603,"message":"Connection error.","data":{"details":"ECONNREFUSED"}}}"#)
        let bare = failure(#"{"jsonrpc":"2.0","id":3,"error":{"code":-32603,"message":"Internal error"}}"#)
        check(generic?.words == "502 Bad Gateway" && body?.words == "The upstream is down" && own?.words == "Connection error."
              && bare?.words == "Internal error",
              "acp: an error in the words its data gives where its message is only Internal error: \(String(describing: generic?.words)) \(String(describing: body?.words))")

        // Goose runs a command it may run with no status, says nothing until it ends, and asks about another.
        let options = #"[{"optionId":"allow_always","name":"allow_always","kind":"allow_always"},{"optionId":"allow_once","name":"allow_once","kind":"allow_once"},{"optionId":"reject_once","name":"reject_once","kind":"reject_once"},{"optionId":"reject_always","name":"reject_always","kind":"reject_always"}]"#
        func call(_ id: String, _ command: String) -> String {
            #"{"jsonrpc":"2.0","method":"session/update","params":{"sessionId":"ses_1","update":{"sessionUpdate":"tool_call","toolCallId":"\#(id)","title":"shell · \#(command)","rawInput":{"command":"\#(command)"},"_meta":{"goose":{"toolCall":{"toolName":"shell","extensionName":"developer"}}}}}}"#
        }
        func ended(_ id: String) -> String {
            #"{"jsonrpc":"2.0","method":"session/update","params":{"sessionId":"ses_1","update":{"sessionUpdate":"tool_call_update","toolCallId":"\#(id)","status":"completed","content":[{"type":"content","content":{"type":"text","text":"done"}}]}}}"#
        }
        let asked = #"{"jsonrpc":"2.0","id":"p1","method":"session/request_permission","params":{"sessionId":"ses_1","options":\#(options),"toolCall":{"toolCallId":"call_2","kind":"other","status":"pending","title":"shell · rm x","rawInput":{"command":"rm x"}}}}"#
        let script = AcpScript([
            .app(#"{"jsonrpc":"2.0","id":1,"method":"initialize"}"#),
            .agent(#"{"jsonrpc":"2.0","id":1,"result":{"protocolVersion":1,"agentCapabilities":{"loadSession":true}}}"#),
            .app(#"{"jsonrpc":"2.0","id":2,"method":"session/new"}"#), .agent(#"{"jsonrpc":"2.0","id":2,"result":{"sessionId":"ses_1",\#(AcpScript.asking("goose"))}}"#),
            .app(#"{"jsonrpc":"2.0","id":3,"method":"session/prompt","params":{"prompt":[{"type":"text","text":"Run it"}]}}"#),
            .agent(call("call_1", "sleep 5")), .agent(call("call_2", "rm x")), .agent(asked),
            .app(#"{"jsonrpc":"2.0","id":"p1","result":{"outcome":{"outcome":"selected","optionId":"allow_once"}}}"#),
            .agent(ended("call_2")), .agent(ended("call_1")),
            .agent(#"{"jsonrpc":"2.0","method":"session/update","params":{"sessionId":"ses_1","update":{"sessionUpdate":"usage_update","used":1200,"size":32768}}}"#),
            .agent(#"{"jsonrpc":"2.0","id":3,"error":{"code":-32603,"message":"Internal error","data":{"details":"502 Bad Gateway"}}}"#),
        ])
        let engine = AcpEngine(harness: "goose") { _, _ in script.connection }
        let watch = AcpWatch(engine)
        try await engine.start(ChatStart(folder: acpProject, model: "demo-model", permission: .ask))
        try await engine.send(ChatUserMessage(text: "Run it"))
        var chat = await watch.wait { $0.pendingApproval != nil }
        let calls = chat.acpCalls
        check(calls.map(\.status) == [.running, .pending] && calls.map(\.title) == ["sleep 5", "rm x"]
              && ChatToolWords.verb(calls[0]) == "Running",
              "acp: Goose's command that runs with no status reads running, the one it asks about waits: \(calls.map { "\($0.status) \($0.title)" })")
        check(chat.pendingApproval?.approval.offered.map(\.label) == [nil, nil, nil, "Always Deny"],
              "acp: Goose's options: \(chat.pendingApproval?.approval.offered.map { $0.label ?? "-" } ?? [])")
        if let pending = chat.pendingApproval { try await engine.respond(to: pending.id, with: .once) }
        chat = await watch.wait { $0.turns.last?.stop != nil }
        let second = watch.events.compactMap { event -> ChatToolCall.Status? in
            if case .toolUpdated(let id, let update) = event, id == "call_2" { return update.status }
            return nil
        }
        check(second == [.running, .pending, .running] && chat.acpCalls.allSatisfy { $0.status == .done },
              "acp: the call runs once it is allowed: \(second)")
        check(chat.turns.last?.stop == .error("502 Bad Gateway") && chat.usage?.window == 32768 && script.mismatches.isEmpty,
              "acp: the turn's error in the data's words, and Goose's size is the window: \(chat.turns.last?.stop.map { "\($0)" } ?? "-") \(script.mismatches)")
        await engine.stop()

        // Mistral Vibe's size is where it compacts, Copilot CLI's what the reply leaves: the line keeps the model's window.
        for harness in ["vibe", "copilot"] {
            let sized = AcpScript([
                .app(#"{"jsonrpc":"2.0","id":1,"method":"initialize"}"#),
                .agent(#"{"jsonrpc":"2.0","id":1,"result":{"protocolVersion":1,"agentCapabilities":{"loadSession":true}}}"#),
                .app(#"{"jsonrpc":"2.0","id":2,"method":"session/new"}"#), .agent(#"{"jsonrpc":"2.0","id":2,"result":{"sessionId":"ses_1",\#(AcpScript.asking(harness))}}"#),
                .app(#"{"jsonrpc":"2.0","id":3,"method":"session/prompt","params":{"prompt":[{"type":"text","text":"Hello"}]}}"#),
                .agent(#"{"jsonrpc":"2.0","method":"session/update","params":{"sessionId":"ses_1","update":{"sessionUpdate":"usage_update","used":5000,"size":70656}}}"#),
                .agent(#"{"jsonrpc":"2.0","id":3,"result":{"stopReason":"end_turn"}}"#),
            ])
            let engine = AcpEngine(harness: harness) { _, _ in sized.connection }
            let watch = AcpWatch(engine)
            try await engine.start(ChatStart(folder: acpProject, model: "demo-model", permission: .ask))
            try await engine.send(ChatUserMessage(text: "Hello"))
            let chat = await watch.wait { $0.turns.last?.stop != nil }
            check(chat.usage?.context == 5000 && chat.usage?.window == nil,
                  "acp: \(harness)'s size is not the model's window: \(String(describing: chat.usage))")
            await engine.stop()
        }
    }

    /// The models of one harness's real agent, started by the app's own launcher script as the Chat view starts it, on the
    /// engine of the settings folder in this HOME: SHELLSTAR_ACP_HARNESS, SHELLSTAR_ACP_SCRIPT (the script in the app),
    /// SHELLSTAR_ACP_PROJECT and SHELLSTAR_ACP_MODELS, two of the engine's models. A chat begins on the first, changes to
    /// the second, is opened again on it and then on the first, and says each time what its agent runs, with the model
    /// that SHELLSTAR_ACP_LOG, the canned server's log, has last. SHELLSTAR_ACP_SESSION opens that conversation alone.
    /// Only in the VM, with a throwaway home.
    static func acpLiveModels() async throws {
        let given = ProcessInfo.processInfo.environment
        guard let harness = given["SHELLSTAR_ACP_HARNESS"], let project = given["SHELLSTAR_ACP_PROJECT"], let script = given["SHELLSTAR_ACP_SCRIPT"],
              let models = given["SHELLSTAR_ACP_MODELS"]?.split(separator: ",").map(String.init), models.count == 2 else {
            print("LIVE: SHELLSTAR_ACP_HARNESS, _PROJECT, _SCRIPT and _MODELS are needed"); exit(2)
        }
        // Without what the checks set as they start; SHELLSTAR_ACP_SET_<NAME> sets NAME for the chat.
        var values = given.filter { key, _ in !["SHELLSTAR_", "CLAUDE_", "GIT_", "HERMES_"].contains(where: key.hasPrefix) }
        for (key, value) in given where key.hasPrefix("SHELLSTAR_ACP_SET_") { values[String(key.dropFirst("SHELLSTAR_ACP_SET_".count))] = value }
        let setup = ChatSetup(script: { script }, environment: values, browser: { nil }, hooks: { nil }, steps: { false }, network: { nil },
                              instructions: { _, _, _ in [:] })
        var failed = 0
        func say(_ step: String, _ fine: Bool, _ detail: String) {
            if !fine { failed += 1 }
            print("LIVE \(harness) \(step) \(fine ? "ok" : "FAIL") \(detail)")
        }
        // SHELLSTAR_ACP_ALIASES: "alias=model", as oMLX has them. The checks' home is not the harness's: HOME says it.
        let aliases = Dictionary((given["SHELLSTAR_ACP_ALIASES"] ?? "").split(separator: ",").compactMap { pair -> (String, String)? in
            let parts = pair.split(separator: "=").map(String.init)
            return parts.count == 2 ? (parts[0], parts[1]) : nil
        }) { first, _ in first }
        /// The model of the last request, by its id, over whichever of OpenAI's two ways the harness uses.
        func served() -> String {
            let log = given["SHELLSTAR_ACP_LOG"].flatMap { try? String(contentsOfFile: $0, encoding: .utf8) } ?? ""
            let line = log.split(separator: "\n").last { $0.contains("chat/completions") || $0.contains("/v1/responses") } ?? ""
            let name = line.split(separator: " ").first { $0.hasPrefix("model=") }.map { String($0.dropFirst(6)) } ?? "-"
            return aliases[name] ?? name
        }
        var found = AcpHistory.Places()
        if let home = given["HOME"] { found.omp = URL(fileURLWithPath: home).appendingPathComponent(".omp/agent/sessions") }
        let places = found
        // SHELLSTAR_ACP_SAY: words that make the agent ask, whose question is left alone for SHELLSTAR_ACP_LEAVE seconds at most.
        if let words = given["SHELLSTAR_ACP_SAY"] {
            let engine = AcpEngine(harness: harness, aliases: { aliases }, connect: { start, given in
                let launch = try ChatLaunch.make(mode: .new, path: start.folder, model: start.model, tool: harness, setup: setup)
                return .pipe(try ChatPipe.start(try launch.piped(given, adding: try AcpHarness.environment(harness, existing: launch.values, folder: start.folder))))
            })
            let watch = AcpWatch(engine, folder: project)
            do { try await engine.start(ChatStart(folder: project, model: models[0], permission: .ask)) } catch { say("left", false, "\(error)"); exit(1) }
            try await engine.send(ChatUserMessage(text: words))
            @Sendable func pending(_ chat: ChatTranscript) -> Int { chat.turns.flatMap(\.items).filter { if case .approval(let asked) = $0.content { asked.pending } else { false } }.count }
            let asked = await watch.wait(.seconds(60)) { pending($0) > 0 || acpEnded($0) > 0 }
            say("asks", pending(asked) == 1, "status \(asked.session.status)")
            let clock = ContinuousClock(), since = clock.now
            let gone = await watch.wait(.seconds(Double(given["SHELLSTAR_ACP_LEAVE"] ?? "") ?? 360)) { pending($0) == 0 }
            say("left", pending(gone) == 0, "after \((clock.now - since).components.seconds) s, status \(gone.session.status)")
            let over = await watch.wait(.seconds(60)) { acpEnded($0) > 0 }
            say("goes-on", acpEnded(over) > 0 && over.session.status == .idle, "\(over.turns.last?.items.map { "\($0.content)".prefix(300) } ?? [])")
            await engine.stop()
            exit(failed == 0 ? 0 : 1)
        }
        /// A run of the chat: opened on `model`, perhaps put on `early` before a word, asked, perhaps put on another and asked again.
        func run(_ step: String, on model: String, session: String?, early: String? = nil, then next: String? = nil) async -> String? {
            let engine = AcpEngine(harness: harness, aliases: { aliases }, connect: { start, words in
                let launch = try ChatLaunch.make(mode: .new, path: start.folder, model: start.model, tool: harness, setup: setup)
                return .pipe(try ChatPipe.start(try launch.piped(words, adding: try AcpHarness.environment(harness, existing: launch.values, folder: start.folder,
                                                                                                             session: start.resume, places: places))))
            })
            let watch = AcpWatch(engine, folder: project)
            do { try await engine.start(ChatStart(folder: project, model: model, permission: .ask, resume: session)) } catch {
                say(step, false, "\(error)"); return session
            }
            await watch.quiet(.milliseconds(300))
            let id = watch.chat.session.id
            func hello(_ step: String, _ model: String) async {
                let ended = acpEnded(watch.chat)
                do { try await engine.send(ChatUserMessage(text: "Say hello")) } catch { say(step, false, "\(error)"); return }
                let chat = await watch.wait(.seconds(90)) { acpEnded($0) > ended }
                // An agent may tell a failed request as its reply, and end the turn as any other: "Error: …", "[API Error: …]".
                let reply = (chat.turns.last?.items ?? []).compactMap { if case .assistant(let text) = $0.content { text.text } else { nil } }.joined(separator: " ")
                let answered = !reply.isEmpty && reply.firstMatch(of: /^\s*\[?(?:API )?Error\b/) == nil
                say(step, acpEnded(chat) > ended && chat.turns.last?.stop == .endTurn && served() == model && answered,
                    "asked \(model), served \(served()), said \"\(reply.prefix(60))\", stop \(chat.turns.last?.stop.map { "\($0)" } ?? "-"), offers \(engine.models.map { "\($0.id)=\($0.engineModel ?? "-")" }), notices \(chat.acpNotices.map(\.text))")
            }
            if let early {
                do { try await engine.setModel(early) } catch { say(step, false, "\(error)"); await engine.stop(); return id }
            }
            await hello(step, early ?? model)
            if let next {
                do { try await engine.setModel(next); await hello(step + "-then", next) } catch { say(step + "-then", false, "\(error)") }
            }
            await engine.stop()
            return id
        }
        if let session = given["SHELLSTAR_ACP_SESSION"] {
            _ = await run("reopen", on: models[0], session: session)
        } else {
            let session = await run("new", on: models[0], session: nil, then: models[1])
            _ = await run("reopen-same", on: models[1], session: session)
            _ = await run("reopen-other", on: models[0], session: session)
            _ = await run("early", on: models[0], session: nil, early: models[1])
        }
        print("LIVE \(harness) done, \(failed) failed")
        exit(failed == 0 ? 0 : 1)
    }

    /// One harness's real agent, run with the canned model server: SHELLSTAR_ACP_HARNESS names it, SHELLSTAR_ACP_COMMAND
    /// is its command as a JSON array, where "{words}" stands for the engine's words, and SHELLSTAR_ACP_PROJECT the folder.
    /// Only in the VM, with a throwaway home and the canned model server (see the research's `acp-live` folder).
    /// Says what each step did, one line each ("LIVE <harness> <step> ok|FAIL …"), and goes on after a failed one.
    static func acpLive() async throws {
        let given = ProcessInfo.processInfo.environment
        guard let harness = given["SHELLSTAR_ACP_HARNESS"], let project = given["SHELLSTAR_ACP_PROJECT"],
              let words = given["SHELLSTAR_ACP_COMMAND"].flatMap({ try? JSONDecoder().decode([String].self, from: Data($0.utf8)) }),
              !words.isEmpty else { print("LIVE: SHELLSTAR_ACP_HARNESS, SHELLSTAR_ACP_COMMAND and SHELLSTAR_ACP_PROJECT are needed"); exit(2) }
        // The checks set some variables of their own as they start, HERMES_HOME among them: SHELLSTAR_ACP_SET_<NAME> sets
        // NAME for the agent again.
        var values = given.filter { !$0.key.hasPrefix("SHELLSTAR_ACP_") && $0.key != "SHELLSTAR_TEST_ONLY" }
        for (key, value) in given where key.hasPrefix("SHELLSTAR_ACP_SET_") { values[String(key.dropFirst("SHELLSTAR_ACP_SET_".count))] = value }
        // What the app gives the agent's program over the launch's environment, as the Chat view starts it.
        values.merge(try AcpHarness.environment(harness, existing: values, folder: project)) { $1 }
        let environment = values.map { "\($0.key)=\($0.value)" }
        // SHELLSTAR_ACP_MUST_ASK=1: the agent is to ask before the command, in Ask First.
        let mustAsk = given["SHELLSTAR_ACP_MUST_ASK"] == "1"
        var failed = 0
        func say(_ step: String, _ fine: Bool, _ detail: String = "") {
            if !fine { failed += 1 }
            print("LIVE \(harness) \(step) \(fine ? "ok" : "FAIL")\(detail.isEmpty ? "" : " " + detail)")
        }
        func engine() -> AcpEngine {
            AcpEngine(harness: harness, patience: .seconds(90)) { start, engineWords in
                let command = words.flatMap { $0 == "{words}" ? engineWords : [$0] }
                return .pipe(try ChatPipe.start(command, environment: environment, directory: start.folder))
            }
        }
        let made = URL(fileURLWithPath: project).appendingPathComponent("made.txt")
        try? FileManager.default.removeItem(at: made)

        let first = engine()
        let watch = AcpWatch(first, folder: project)
        do { try await first.start(ChatStart(folder: project, model: "demo-model", permission: .ask)) } catch {
            say("start", false, "\(error)"); exit(1)
        }
        await watch.quiet(.milliseconds(300))
        let session = watch.chat.session.id
        say("start", session != nil, "session \(session ?? "-")")

        // SHELLSTAR_ACP_FAILING=1: the agent's model server is down. The turn says it is trying again, where the agent
        // says so, and ends with the error.
        if given["SHELLSTAR_ACP_FAILING"] == "1" {
            try await first.send(ChatUserMessage(text: "Say hello"))
            let retried = await watch.wait(.seconds(60)) { $0.session.status == .retrying || acpEnded($0) >= 1 }
            say("retrying", retried.session.status == .retrying, "status \(retried.session.status) notices \(retried.acpNotices.map(\.text))")
            let over = await watch.wait(.seconds(240)) { acpEnded($0) >= 1 }
            let stop = over.turns.last?.stop
            say("failed", { if case .error(let words)? = stop { words?.isEmpty == false } else { false } }(),
                "stop \(stop.map { "\($0)" } ?? "-") notices \(over.acpNotices.map(\.text))")
            await first.stop()
            print("LIVE \(harness) done, \(failed) failed")
            exit(failed == 0 ? 0 : 1)
        }
        // SHELLSTAR_ACP_RUNNING=<mode>: in the agent's mode that runs commands without asking (Goose's auto), a
        // command reads running while it runs, not waiting.
        if let mode = given["SHELLSTAR_ACP_RUNNING"] {
            try await first.setMode(mode)
            try await first.send(ChatUserMessage(text: "[cmd sleep 4 && echo slept] please"))
            let seen = await watch.wait(.seconds(60)) { chat in chat.acpCalls.contains { $0.kind == .execute } || acpEnded(chat) >= 1 }
            let call = seen.acpCalls.first { $0.kind == .execute }
            say("running", call?.status == .running && seen.pendingApproval == nil,
                "status \(call.map { "\($0.status)" } ?? "-") row \(call.map { ChatToolWords.verb($0) + " " + $0.title } ?? "-")")
            let over = await watch.wait(.seconds(90)) { acpEnded($0) >= 1 }
            let ran = over.acpCalls.first { $0.kind == .execute }
            say("ran", ran?.status == .done, "status \(ran.map { "\($0.status)" } ?? "-") stop \(over.turns.last?.stop.map { "\($0)" } ?? "-")")
            await first.stop()
            print("LIVE \(harness) done, \(failed) failed")
            exit(failed == 0 ? 0 : 1)
        }
        say("offers", true, "modes \(first.modes.map(\.id)) models \(first.models.map { "\($0.id)=\($0.engineModel ?? "-")" }) "
            + "efforts \(first.efforts) commands \(first.commands.prefix(12).map(\.name)) capabilities \(first.capabilities)")

        try await first.send(ChatUserMessage(text: "Say hello"))
        var chat = await watch.wait(.seconds(60)) { acpEnded($0) >= 1 }
        say("hello", acpEnded(chat) >= 1 && chat.turns.last?.stop == .endTurn && !(chat.turns.last?.acpText.isEmpty ?? true),
            "said \(chat.turns.last?.acpText.prefix(60) ?? "-")")

        // A command, allowed once where the agent asks.
        try await first.send(ChatUserMessage(text: "[cmd echo made-by-the-harness > made.txt && echo made] Run it"))
        chat = await watch.wait(.seconds(60)) { $0.pendingApproval != nil || acpEnded($0) >= 2 }
        if let asked = chat.pendingApproval {
            let approval = asked.approval
            let once = approval.choices.first { $0.option == .once } ?? approval.choices.first
            say("asks", once != nil, "\(approval.kind) \"\(approval.summary)\" offers \(approval.choices.map { "\($0.option)=\($0.label ?? "-")" })")
            if let once { try await first.respond(to: asked.id, choosing: once.id) }
        } else {
            say("asks", !mustAsk, "no approval: it ran without asking")
        }
        chat = await watch.wait(.seconds(60)) { acpEnded($0) >= 2 }
        let tool = chat.turns.last?.items.compactMap { item -> ChatToolCall? in if case .tool(let call) = item.content { call } else { nil } }.first
        say("command", acpEnded(chat) >= 2 && FileManager.default.fileExists(atPath: made.path),
            "tool \(tool?.name ?? "-") \(tool.map { "\($0.kind)" } ?? "-") \(tool.map { "\($0.status)" } ?? "-")")

        // An interrupt during a slow answer.
        try await first.send(ChatUserMessage(text: "[slow] Write a long story"))
        _ = await watch.wait(.seconds(30)) { ($0.turns.last?.acpText.count ?? 0) > 20 && acpEnded($0) == 2 }
        try await first.interrupt()
        chat = await watch.wait(.seconds(20)) { acpEnded($0) >= 3 || watch.done }
        say("interrupt", acpEnded(chat) >= 3, "stop \(chat.turns.last?.stop.map { "\($0)" } ?? "-") notices \(chat.acpNotices.map(\.text))")

        if let mode = first.modes.first(where: { $0.nearest == .plan }) ?? first.modes.last, !watch.done {
            try? await first.setMode(mode.id)
            await watch.quiet(.milliseconds(500))
            say("mode", watch.chat.session.permission.rawValue == mode.id, "asked \(mode.id), now \(watch.chat.session.permission.rawValue)")
        }
        await first.stop()

        // The next program goes on with the conversation and says its turns again.
        guard let session else { exit(failed == 0 ? 0 : 1) }
        let second = engine()
        let again = AcpWatch(second, folder: project)
        do { try await second.start(ChatStart(folder: project, model: "demo-model", permission: .ask, resume: session)) } catch {
            say("resume", false, "\(error)"); exit(1)
        }
        await again.quiet(.milliseconds(500))
        say("history", again.chat.acpUsers.contains("Say hello"), "users \(again.chat.acpUsers.map { String($0.prefix(30)) })")
        try await second.send(ChatUserMessage(text: "After resuming, say hello"))
        chat = await again.wait(.seconds(60)) { $0.turns.last?.stop != nil && $0.acpUsers.last == "After resuming, say hello" }
        say("resume", chat.turns.last?.stop == .endTurn && again.chat.session.id == session, "session \(again.chat.session.id ?? "-")")

        // SHELLSTAR_ACP_EDIT=1: an edit it asks about shows its change before it is allowed.
        if given["SHELLSTAR_ACP_EDIT"] == "1" {
            let ended = acpEnded(again.chat)
            try await second.send(ChatUserMessage(text: "[edit edit-me.txt] Edit the file"))
            chat = await again.wait(.seconds(60)) { $0.pendingApproval?.approval.kind == .edit || acpEnded($0) > ended }
            if let asked = chat.pendingApproval {
                let call = chat.acpItems.lazy.compactMap { item -> ChatToolCall? in
                    guard item.id == asked.approval.tool, case .tool(let call) = item.content else { return nil }
                    return call
                }.first
                say("proposed", call?.diffs.first.map { $0.added > 0 && $0.removed > 0 } == true,
                    "\(asked.approval.summary): \(call?.diffs.map { "\(($0.path as NSString).lastPathComponent) +\($0.added) -\($0.removed)" } ?? [])")
                if let once = asked.approval.choices.first(where: { $0.option == .once }) { try await second.respond(to: asked.id, choosing: once.id) }
            } else {
                say("proposed", false, "no approval for the edit")
            }
            chat = await again.wait(.seconds(60)) { acpEnded($0) > ended }
            let edited = (try? String(contentsOfFile: project + "/edit-me.txt", encoding: .utf8)) ?? ""
            say("edit", acpEnded(chat) > ended && edited.contains("edited line"), "file \(edited.prefix(30).debugDescription)")
        }
        await second.stop()
        print("LIVE \(harness) done, \(failed) failed")
        exit(failed == 0 ? 0 : 1)
    }
}
