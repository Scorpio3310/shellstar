import Foundation
import Synchronization

// The Claude Code engine on streams recorded from the real Claude Code (2.1.353) in the VM, against a canned model
// server: Tests/Fixtures/claude-stream/recorded (see its README). Each recording has both sides: what the app wrote
// and what Claude Code wrote back, in the order they came. The engine is driven the way the Chat view drives it, and has
// to write what the recording's app wrote, line for line, while it is given what Claude Code wrote.

/// The project the recordings were made in, as they say it after scrubbing.
private let recordedProject = "/Users/someone/project"

/// Claude Code as it was recorded. It plays the program's lines up to the next line of the app's, and when the engine
/// writes that line (or sends Ctrl+C where the recording did) it plays on. The ids the app made in the recording (its
/// messages' uuids, its requests' ids) are the engine's from then on: they are put in place of the recorded ones in
/// what is played after.
private final class ClaudeRecording: Sendable {
    enum Step: Sendable {
        /// "> ": what the app wrote.
        case app(String)
        /// "< ": a line of Claude Code's standard output.
        case claude(String)
        /// "! ": a line of its standard error.
        case error(String)
        /// "^C": the app sent Ctrl+C to the program's group.
        case signal
        /// "= N": the program ended by itself with this status.
        case exit(Int32)
    }
    private struct State {
        var steps: [Step]
        var next = 0
        /// Recorded ids and the engine's in their place.
        var ids: [(recorded: String, given: String)] = []
        var log: [String] = []
        var mismatches: [String] = []
        var ended = false
        /// The effort of the next request, as `get_settings` says it.
        var effort: String?
    }
    private let state: Mutex<State>
    let output: AsyncStream<ChatPipe.Output>
    private let continuation: AsyncStream<ChatPipe.Output>.Continuation

    /// `effort`: the level Claude Code is at when it is asked. The question is not in the recordings, which are older.
    init(_ steps: [Step], effort: String? = nil) {
        state = Mutex(State(steps: steps, effort: effort))
        (output, continuation) = AsyncStream.makeStream(of: ChatPipe.Output.self)
        state.withLock { play(&$0) }
    }

    static func steps(_ name: String) throws -> [Step] {
        let text = try String(contentsOfFile: "Tests/Fixtures/claude-stream/recorded/\(name).jsonl", encoding: .utf8)
        return text.split(separator: "\n").compactMap { line -> Step? in
            if line.hasPrefix("> ") { return .app(String(line.dropFirst(2))) }
            if line.hasPrefix("< ") { return .claude(String(line.dropFirst(2))) }
            if line.hasPrefix("! ") { return .error(String(line.dropFirst(2))) }
            if line == "^C" { return .signal }
            if line.hasPrefix("= "), let status = Int32(line.dropFirst(2)) { return .exit(status) }
            return nil
        }
    }

    func connect(_ start: ChatStart, _ words: [String]) -> ClaudeStreamLink {
        ClaudeStreamLink(output: output, send: { self.take($0) }, interrupt: { self.signal() }, stop: { self.stop() })
    }

    /// The step the recording waits at for the engine, nil once it waits for nothing.
    var waiting: Step? {
        state.withLock { state in
            guard !state.ended, state.next < state.steps.count else { return nil }
            return state.steps[state.next]
        }
    }
    /// How far the recording has got, in steps.
    var position: Int { state.withLock { $0.next } }
    var mismatches: [String] { state.withLock { $0.mismatches } }
    /// The tool call that began the recording's task of this id.
    func call(of task: String) -> String? {
        state.withLock { state in
            for case .claude(let line) in state.steps where line.contains("\"task_started\"") && line.contains(task) {
                return ClaudeStreamJSON.parse(line)?["tool_use_id"]?.string
            }
            return nil
        }
    }
    var log: [String] { state.withLock { $0.log } }
    /// Every step has been played.
    var done: Bool { state.withLock { $0.next == $0.steps.count } }

    private func take(_ data: Data) -> Bool {
        state.withLock { state in
            guard !state.ended else { return false }
            let line = String(decoding: data, as: UTF8.self)
            if let asked = ClaudeStreamJSON.parse(line), let id = asked["request_id"]?.string {
                let request = asked["request"]
                if request?["subtype"]?.string == "get_settings" {
                    let level = state.effort.map { "\"\($0)\"" } ?? "null"
                    continuation.yield(.line(Data(#"{"type":"control_response","response":{"subtype":"success","request_id":"\#(id)","response":{"effective":{},"applied":{"model":"demo-model","effort":\#(level)}}}}"#.utf8)))
                    return true
                }
                if request?["subtype"]?.string == "apply_flag_settings" { state.effort = request?["settings"]?["effortLevel"]?.string ?? "high" }
                // After the recording's end, another effort or model is taken as Claude Code takes one.
                if state.next == state.steps.count, ["apply_flag_settings", "set_model"].contains(request?["subtype"]?.string ?? "") {
                    continuation.yield(.line(Data(#"{"type":"control_response","response":{"subtype":"success","request_id":"\#(id)","response":{}}}"#.utf8)))
                    return true
                }
            }
            state.log.append(line)
            guard state.next < state.steps.count, case .app(let expected) = state.steps[state.next] else {
                state.mismatches.append("not in the recording: " + line)
                return true
            }
            if let problem = Self.compare(line, Self.renumber(expected, state.ids), &state.ids) { state.mismatches.append(problem) }
            state.next += 1
            play(&state)
            return true
        }
    }

    /// Passes over the app's line the recording waits at, for something the engine rightly does not write.
    func skip() {
        state.withLock { state in
            guard state.next < state.steps.count, case .app = state.steps[state.next] else { return }
            state.next += 1
            play(&state)
        }
    }

    private func signal() -> Bool {
        state.withLock { state in
            guard !state.ended else { return false }
            state.log.append("<Ctrl+C>")
            guard state.next < state.steps.count, case .signal = state.steps[state.next] else {
                state.mismatches.append("Ctrl+C where the recording has none")
                return true
            }
            state.next += 1
            play(&state)
            return true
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

    private func play(_ state: inout State) {
        while state.next < state.steps.count {
            switch state.steps[state.next] {
            case .app, .signal: return
            case .claude(let line): continuation.yield(.line(Data(Self.renumber(line, state.ids).utf8)))
            case .error(let line): continuation.yield(.errorLine(line))
            case .exit(let status):
                state.next += 1
                state.ended = true
                continuation.yield(.ended(status))
                continuation.finish()
                return
            }
            state.next += 1
        }
    }

    private static func renumber(_ line: String, _ ids: [(recorded: String, given: String)]) -> String {
        ids.reduce(line) { $0.replacingOccurrences(of: $1.recorded, with: $1.given) }
    }

    /// What is wrong with the line the engine wrote, when the app wrote another in the recording. Messages and requests
    /// are the same but for their ids, and answers to Claude Code's requests the same in all.
    private static func compare(_ wrote: String, _ expected: String, _ ids: inout [(recorded: String, given: String)]) -> String? {
        guard let line = ClaudeStreamJSON.parse(wrote), let wanted = ClaudeStreamJSON.parse(expected) else { return "not JSON: \(wrote)" }
        let same: Bool
        switch wanted["type"]?.string {
        case "user":
            same = line["type"] == wanted["type"] && line["message"] == wanted["message"] && line["parent_tool_use_id"] == wanted["parent_tool_use_id"]
            if let recorded = wanted["uuid"]?.string, let given = line["uuid"]?.string { ids.append((recorded, given)) }
        case "control_request":
            // The recordings are from before the app's Stop took the messages back that Claude Code had not read.
            var request = line["request"]
            if case .object(var members)? = request, members["subtype"] == .string("interrupt"), wanted["request"]?["cancel_queued"] == nil {
                members["cancel_queued"] = nil
                request = .object(members)
            }
            same = line["type"] == wanted["type"] && request == wanted["request"]
            if let recorded = wanted["request_id"]?.string, let given = line["request_id"]?.string, recorded != given { ids.append((recorded, given)) }
        default:
            same = line == wanted
        }
        return same ? nil : "wanted \(expected), got \(wrote)"
    }
}

/// What an engine says, and the transcript it adds up to.
private final class RecordedLog: Sendable {
    private struct State {
        var chat: ChatTranscript
        var events: [ChatEvent] = []
        var done = false
    }
    private let state: Mutex<State>

    init(_ engine: some ChatEngine) {
        state = Mutex(State(chat: ChatTranscript(session: ChatSession(harness: engine.harness, folder: recordedProject, model: "", permission: .ask))))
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

    /// Waits until no event has come for a moment: the engine has taken what it was given.
    func settle(_ quiet: Duration = .milliseconds(40), limit: Duration = .seconds(3)) async {
        let clock = ContinuousClock(), end = clock.now + limit
        var count = events.count, since = clock.now
        while clock.now < end, !done {
            try? await Task.sleep(for: .milliseconds(5))
            let now = events.count
            if now != count { count = now; since = clock.now } else if clock.now - since >= quiet { return }
        }
    }
}

private extension ChatTranscript {
    var recordedItems: [ChatItem] { turns.flatMap(\.items) }
    var recordedUsers: [String] { recordedItems.compactMap { if case .user(let message) = $0.content { message.text } else { nil } } }
    var recordedTexts: [String] { recordedItems.compactMap { if case .assistant(let text) = $0.content { text.text } else { nil } } }
    var recordedCalls: [ChatToolCall] { recordedItems.compactMap { if case .tool(let call) = $0.content { call } else { nil } } }
    var recordedApprovals: [ChatApproval] { recordedItems.compactMap { if case .approval(let approval) = $0.content { approval } else { nil } } }
    var recordedNotices: [ChatNote] { recordedItems.compactMap { if case .notice(let note) = $0.content { note } else { nil } } }
}

/// A recording played to an engine, and what came of it.
private struct Replay {
    var recording: ClaudeRecording
    var log: RecordedLog
    var engine: ClaudeStreamEngine
    /// What `get_context_usage` answered, each time the app asked.
    var usages: [ClaudeStreamContextUsage] = []
    /// The app's lines the engine did not write, because the person could not have done what the app did then.
    var skipped: [String] = []
    var chat: ChatTranscript { log.chat }
    var mismatches: [String] { recording.mismatches }
    var done: Bool { recording.done }
}

/// Plays a recording to an engine started as the Chat view starts one, and does at each line of the app's what the
/// person did then: sends the message, answers the approval or the question, stops the turn, changes the model or the
/// mode, asks what fills the context. An interrupt while nothing runs is passed over: the Chat view has no Stop then,
/// and the engine sends none. Ends with `stop` unless the program ended by itself.
private func replayed(_ name: String, permission: ChatPermission = .ask, resume: String? = nil, effort: String? = nil,
                      grace: Duration = .seconds(5), stopping: Bool = true) async throws -> Replay {
    let recording = ClaudeRecording(try ClaudeRecording.steps(name), effort: effort ?? "high")
    let engine = ClaudeStreamEngine(patience: .seconds(5), grace: grace) { start, words in recording.connect(start, words) }
    var replay = Replay(recording: recording, log: RecordedLog(engine), engine: engine)
    let log = replay.log
    try await engine.start(ChatStart(folder: recordedProject, model: "demo-model", permission: permission, resume: resume, effort: effort))
    var rounds = 0
    while let step = recording.waiting, rounds < 400 {
        rounds += 1
        await log.settle()
        let before = recording.position
        guard case .app(let text) = step, let line = ClaudeStreamJSON.parse(text) else {
            // Ctrl+C: the engine sends it once its interrupt has had no answer for `grace`.
            try await advanced(recording, from: before, limit: grace + .seconds(3))
            continue
        }
        switch line["type"]?.string {
        case "user":
            try await engine.send(ChatUserMessage(text: line["message"]?["content"]?.string ?? ""))
        case "control_request":
            let request = line["request"]
            switch request?["subtype"]?.string {
            case "interrupt" where log.chat.session.status == .idle:
                replay.skipped.append(text)
                recording.skip()
                continue
            case "interrupt": await engine.interrupt()
            case "set_model": try await engine.setModel(request?["model"]?.string ?? "")
            case "set_permission_mode":
                try await engine.setPermission(ClaudeStreamPermissionMode(rawValue: request?["mode"]?.string ?? "").permission)
            case "get_context_usage": replay.usages.append(try await engine.contextUsage())
            case "apply_flag_settings": try await engine.setEffort(request?["settings"]?["effortLevel"]?.string ?? "")
            case "stop_task": _ = await engine.end(command: recording.call(of: request?["task_id"]?.string ?? "") ?? "")
            case let other: throw ChatEngineError.unsupported("replay a \(other ?? "") request")
            }
        case "control_response":
            let id = line["response"]?["request_id"]?.string ?? "", answer = line["response"]?["response"]
            if answer?["behavior"]?.string == "deny" {
                if answer?["interrupt"]?.bool == true { await engine.interrupt() } else { try await engine.respond(to: id, with: .deny) }
            } else if let answers = answer?["updatedInput"]?["answers"]?.object {
                // As the question card answers: the labels chosen, several for a question that takes more than one, or
                // nothing for a question skipped.
                let questions = answer?["updatedInput"]?["questions"]?.array ?? []
                let notes = answer?["updatedInput"]?["annotations"]
                try await engine.answer(id, with: questions.map { question in
                    let text = question["question"]?.string ?? ""
                    guard notes?[text]?["unanswered"]?.string != "skipped", let said = answers[text]?.string, !said.isEmpty else { return [] }
                    return question["multiSelect"]?.bool == true ? said.components(separatedBy: ", ") : [said]
                })
            } else if let remembered = answer?["updatedPermissions"]?.array, !remembered.isEmpty {
                let session = remembered.allSatisfy { $0["destination"]?.string == "session" }
                try await engine.respond(to: id, with: session ? .session : .always)
            } else {
                try await engine.respond(to: id, with: .once)
            }
        case let other:
            throw ChatEngineError.unsupported("replay a line of type \(other ?? "")")
        }
        try await advanced(recording, from: before)
    }
    await log.settle()
    if stopping { await engine.stop() }
    _ = await finished(log)
    return replay
}

/// Waits until the recording has gone past the step it was at.
private func advanced(_ recording: ClaudeRecording, from position: Int, limit: Duration = .seconds(5)) async throws {
    let clock = ContinuousClock(), end = clock.now + limit
    while recording.position == position, recording.waiting != nil {
        guard clock.now < end else { throw ChatEngineError.refused("the engine did not write what the recording has next") }
        try await Task.sleep(for: .milliseconds(2))
    }
}

private func finished(_ log: RecordedLog, limit: Duration = .seconds(5)) async -> ChatTranscript {
    let clock = ContinuousClock(), end = clock.now + limit
    while !log.done, clock.now < end { try? await Task.sleep(for: .milliseconds(5)) }
    return log.chat
}

extension Tests {
    static func chatClaudeReal() async throws {
        try await chatClaudeRecordedSession()
        try await chatClaudeRecordedPermissions()
        try await chatClaudeRecordedInterrupts()
        try await chatClaudeRecordedResume()
        try await chatClaudeRecordedModes()
        try await chatClaudeRecordedMentions()
        try await chatClaudeRecordedQuestions()
        try await chatClaudeRecordedEffort()
        try await chatClaudeRecordedCrew()
        chatClaudeCrew()
        try await chatClaudeCrewLulls()
        try await chatClaudeCrewEnds()
        try await chatClaudeCrewWaited()
        try await chatClaudeOwnLines()
        try chatClaudeRecordedUnanswered()
        chatClaudeNewConversation()
    }

    /// Claude Code writes "No response requested." in place of the reply to a turn that was interrupted, as it goes on
    /// with the conversation. It is no reply and nothing to show: not in the column read from the transcript, nor as the
    /// stream would bring it.
    static func chatClaudeRecordedUnanswered() throws {
        let text = try String(contentsOfFile: "Tests/Fixtures/claude-stream/recorded/interrupted.transcript.jsonl", encoding: .utf8)
        let lines = text.split(separator: "\n")
        let events = ClaudeHistory.events(lines, folder: recordedProject)
        let history = ChatHistory.of(events, harness: "claude", folder: recordedProject)
        let shown = history.turns.flatMap(\.items).map(\.content)
        let notices = shown.compactMap { if case .notice(let note) = $0 { note.text } else { nil } }
        check(lines.contains { $0.contains(#""model":"<synthetic>""#) && $0.contains(ClaudeStreamAssistant.unanswered) }
              && history.turns.map(\.stop) == [.cancelled, .endTurn] && notices.isEmpty
              && !shown.contains { if case .assistant(let reply) = $0 { reply.text.contains("No response") } else { false } },
              "Read from the transcript, the interrupted turn ends as stopped, and Claude Code's stand-in reply does not show: \(notices)")
        guard let line = lines.first(where: { $0.contains(ClaudeStreamAssistant.unanswered) }),
              case .assistant(let standIn)? = ClaudeStreamMessage.decode(line: line) else {
            check(false, "The stand-in reply reads as Claude Code's own")
            return
        }
        check(standIn.synthetic && standIn.content.isEmpty, "On the stream it would read as a reply of Claude Code's without words")
        let other = #"{"type":"assistant","message":{"id":"m","model":"<synthetic>","role":"assistant","content":[{"type":"text","text":"Prompt is too long"}]},"session_id":"s","uuid":"u"}"#
        if case .assistant(let kept)? = ClaudeStreamMessage.decode(line: Substring(other)) {
            check(kept.content == [.text("Prompt is too long")], "Claude Code's other words in place of a reply stay")
        } else {
            check(false, "Claude Code's other words in place of a reply stay")
        }
    }

    /// A new conversation under the id the chat knows from its terminal, which Claude Code had not written down yet:
    /// `--session-id` instead of `--resume`, as the VM showed Claude Code 2.1.353 takes it.
    static func chatClaudeNewConversation() {
        let id = "4b3a2918-0f7e-4d6c-9b5a-1e2d3c4b5a69"
        let named = ClaudeStreamEngine.words(ChatStart(folder: recordedProject, model: "demo-model", permission: .ask, resume: nil, named: id))
        let resumed = ClaudeStreamEngine.words(ChatStart(folder: recordedProject, model: "demo-model", permission: .ask, resume: id, named: id))
        let bad = ClaudeStreamEngine.words(ChatStart(folder: recordedProject, model: "demo-model", permission: .ask, resume: nil, named: "not-an-id"))
        check(named.suffix(2) == ["--session-id", id] && !resumed.contains("--session-id") && !bad.contains("--session-id"),
              "A new conversation takes the chat's id, one that goes on is resumed by it, and a word that is no id is not passed")
    }

    /// AskUserQuestion answered as the question card answers it: a choice, several, words of the person's own, a skip,
    /// one question of two skipped, both skipped, and a question the person stops the turn at.
    static func chatClaudeRecordedQuestions() async throws {
        let replay = try await replayed("ask")
        let chat = replay.chat
        check(replay.mismatches.isEmpty && replay.done, "The engine answers questions as the app did in the recording: \(replay.mismatches.prefix(2))")
        let questions = chat.recordedItems.compactMap { if case .question(let question) = $0.content { question } else { nil } }
        check(questions.map(\.resolution) == [.answered([["Violet"]]), .answered([["Lint", "Tests"]]), .answered([["Teal, with a darker border"]]),
                                               .answered([[]]), .answered([["Coral"], []]), .answered([[], []]), .cancelled],
              "Each question is resolved as it was answered, and the one the turn stopped at is cancelled: \(questions.map(\.resolution))")
        check(questions[1].parts.first?.multiple == true && questions[4].parts.count == 2,
              "A question that takes several choices says so, and two asked together are two parts")
        // The canned model says back the tool result it was sent: Claude Code's words for each answer.
        let said = chat.recordedTexts
        check(said.contains { $0.contains("The user did not answer the questions.") }
              && said.contains { $0.contains("=\"Coral\"") && $0.contains("The user skipped question 2; a skip is not a yes.") }
              && said.contains { $0.contains("\"Which checks should run?\"=\"Lint, Tests\"") },
              "Claude Code tells the model of a skip, and of one question skipped of two, and the choices joined: \(said.filter { $0.hasPrefix("You answered") })")
        check(chat.turns.count == 8 && chat.turns[6].stop == .cancelled && chat.turns.last?.stop == .endTurn,
              "The turn stopped at its question is cancelled, and the chat goes on: \(chat.turns.map(\.stop))")

        // What Claude Code makes of other shapes of an answer, which the engine does not send (ask-shapes.jsonl).
        let shapes = try String(contentsOfFile: "Tests/Fixtures/claude-stream/recorded/ask-shapes.jsonl", encoding: .utf8)
            .split(separator: "\n").filter { $0.hasPrefix("# the model was sent") }.map(String.init)
        check(shapes.count == 13 && shapes[3].hasSuffix("\"The user did not answer the questions.\"")
              && shapes[9].contains("=\\\"Coral\\\"") && !shapes[9].contains("skipped") && shapes[8].contains("The user skipped question 2"),
              "An empty answer skips a question asked alone, but of two it is lost, and only \"[No preference]\" with the annotation is a skip: \(shapes.count)")
    }

    /// The effort at the start (--effort) and changed while the program runs (apply_flag_settings), from the levels
    /// initialize says the model takes.
    static func chatClaudeRecordedEffort() async throws {
        let start = ChatStart(folder: recordedProject, model: "demo-model", permission: .ask, effort: "low")
        check(Array(ClaudeStreamEngine.words(start).suffix(2)) == ["--effort", "low"]
              && !ClaudeStreamEngine.words(ChatStart(folder: recordedProject, model: "demo-model", permission: .ask)).contains("--effort"),
              "A chat begun with an effort starts Claude Code with --effort, and one without leaves it to Claude Code")
        let recorded = try String(contentsOfFile: "Tests/Fixtures/claude-stream/recorded/effort.jsonl", encoding: .utf8)
        check(recorded.contains("--permission-mode default --model demo-model --effort low")
              && recorded.contains("# effortLevel max: the request carried output_config {\"effort\":\"max\"}"),
              "The recording began with --effort low, and each request to the model carried the effort set")
        let replay = try await replayed("effort", effort: "low")
        check(replay.mismatches.isEmpty && replay.done, "The engine changes the effort as the app did in the recording: \(replay.mismatches.prefix(2))")
        check(replay.engine.efforts == ["low", "medium", "high", "xhigh", "max"],
              "The efforts are the levels initialize says the model takes: \(replay.engine.efforts)")
        check(replay.engine.effortStanding == .init(now: "max", own: nil, returns: true),
              "Begun with a level, Claude Code says the one it is at and not its own: \(replay.engine.effortStanding)")
        let plain = try await replayed("session")
        check(plain.mismatches.isEmpty && plain.engine.effortStanding == .init(now: "high", own: "high", returns: true),
              "Begun without one, the level it says is its own: \(plain.engine.effortStanding) \(plain.mismatches.prefix(1))")
        // And on from the recording's end: back to its own, another, and another model.
        let further = try await replayed("effort", effort: "low", stopping: false).engine
        func stands(_ wanted: ChatEffort.Standing) async -> Bool {
            let clock = ContinuousClock(), end = clock.now + .seconds(5)
            while further.effortStanding != wanted, clock.now < end { try? await Task.sleep(for: .milliseconds(5)) }
            return further.effortStanding == wanted
        }
        try await further.setEffort(nil)
        check(await stands(.init(now: "high", own: "high", returns: true)), "Back at its own, Claude Code says which that is: \(further.effortStanding)")
        try await further.setEffort("medium")
        check(await stands(.init(now: "medium", own: "high", returns: true)), "Its own is known from then on: \(further.effortStanding)")
        try await further.setModel("demo-two")
        check(await stands(.init(now: "medium", own: nil, returns: true)), "Another model keeps the effort asked for, and has one of its own that isn't known: \(further.effortStanding)")
        await further.stop()
        do {
            try await replay.engine.setEffort("turbo")
            check(false, "A level the model does not take is refused, which Claude Code would answer success to and pass over")
        } catch {
            check(error as? ChatEngineError == .unsupported("think at “turbo” with this model"),
                  "A level the model does not take is refused, which Claude Code would answer success to and pass over")
        }
        let none = ClaudeStreamEngine(patience: .seconds(1)) { _, _ in throw ChatEngineError.notRunning }
        check(none.efforts.isEmpty, "Before Claude Code has answered initialize, the engine offers no efforts")

        let models = [ClaudeStreamModel(value: "default", resolved: "demo-model[1m]", supportsEffort: true, levels: ["low", "high"]),
                      ClaudeStreamModel(value: "opus", resolved: "demo-model", supportsEffort: true, levels: ["low", "medium", "high"]),
                      ClaudeStreamModel(value: "haiku", resolved: "small-model", supportsEffort: false, levels: [])]
        check(ClaudeStreamModel.find("opus", in: models)?.value == "opus" && ClaudeStreamModel.find("demo-model", in: models)?.value == "opus"
              && ClaudeStreamModel.find("small-model[1m]", in: models)?.value == "haiku" && ClaudeStreamModel.find("other", in: models)?.value == "default"
              && ClaudeStreamModel.find("other", in: []) == nil,
              "A model is found by its alias, the model it stands for, that without [1m], and the default's otherwise")
    }

    /// Subagents and workflows work on in the background after the reply that began them (recorded with 2.1.356): the turn is
    /// open until they are done and Claude Code has spoken of them, and says meanwhile how they are.
    static func chatClaudeRecordedCrew() async throws {
        func words(_ replay: Replay) -> [String] {
            replay.log.events.compactMap { event in
                switch event {
                case .crew(let crew): crew?.words ?? "–"
                case .turnStarted: "began"
                case .turnEnded(let stop, _): "ended \(stop)"
                default: nil
                }
            }
        }
        let workflow = try await replayed("workflow"), told = words(workflow)
        check(workflow.mismatches.isEmpty && workflow.done, "The engine answers a workflow's agents as the app did: \(workflow.mismatches.prefix(2))")
        check(told == ["began", "1 agent at work, 2 waiting", "2 agents at work, 1 waiting", "2 agents at work, 1 done", "1 agent at work, 2 done", "3 agents done", "–", "ended endTurn"],
              "A turn is open until its workflow is done, and says how many agents work, wait and are done: \(told)")
        let run = workflow.chat.recordedCalls.first { $0.name == "Workflow" }
        check(run.map(ChatToolWords.prose) == true && run?.status == .done && run?.title == "Canned fan-out" && run?.output == "", "Its call is done when it is, without the note to the model: \(run.map { "\($0.status) \($0.title) \($0.output)" } ?? "none")")
        let asks = workflow.chat.turns.flatMap(\.items).filter { if case .approval = $0.content { true } else { false } }
        check(asks.count == 4 && asks.dropFirst().allSatisfy { $0.parent == "toolu_1" } && asks[0].parent == nil,
              "What a workflow's agents ask is asked under its call: \(asks.map { $0.parent ?? "-" })")
        let cards = asks.compactMap { if case .approval(let approval) = $0.content { approval } else { nil } }
        check(cards.map(\.starts) == [true, false, false, false] && cards[0].summary == "Run a workflow: Canned fan-out" && cards[1].summary == "Run touch made.txt",
              "The card says what the workflow is for, and an agent's what it wants to run: \(cards.map(\.summary))")
        check(workflow.chat.turns.count == 1 && workflow.chat.turns[0].usage?.output == 60, "One turn, with what all of it took: \(workflow.chat.turns.map { $0.usage?.output ?? 0 })")

        let flow = workflow.chat.agents.all, asked = workflow.log.events.contains { if case .agent(let agent) = $0 { agent.asks && agent.live } else { false } }
        check(flow.count == 1 && flow[0].call == "toolu_1" && flow[0].state == .done && flow[0].many == ChatCrew(done: 3) && flow[0].task == "Canned fan-out" && asked && !flow[0].asks,
              "In the chat's list a workflow is one, with the numbers of its agents, and asks while one of them does: \(flow.map { "\($0.state) \($0.many?.words ?? "-") \($0.task)" })")

        let agents = try await replayed("agents"), said = words(agents)
        check(agents.mismatches.isEmpty && agents.done, "A message sent while agents work goes to Claude Code: \(agents.mismatches.prefix(2))")
        check(said == ["began", "2 agents at work", "–", "2 agents at work", "1 agent at work, 1 done", "2 agents done", "–", "ended endTurn"],
              "The turn takes the message in, and goes on until the agents are done: \(said)")
        check(agents.chat.recordedCalls.map(\.output) == ["done AGENT 0", "done AGENT 1"] && agents.chat.recordedCalls.allSatisfy { $0.status == .done },
              "A subagent's row has what it came back with: \(agents.chat.recordedCalls.map(\.output))")
        let list = agents.chat.agents.all
        check(list.map(\.call) == agents.chat.recordedCalls.indices.map { "toolu_1_\($0)" } && list.map(\.task) == ["a0", "a1"] && list.map(\.state) == [.done, .done] && list.map(\.says) == ["done AGENT 0", "done AGENT 1"]
              && list.allSatisfy { $0.stops && $0.began != nil && $0.ended != nil && $0.step == nil && $0.many == nil }, "In the chat's list each has its task, its end and its report: \(list.map { "\($0.call) \($0.task) \($0.state) \($0.says ?? "-")" })")

        let stopped = try await replayed("workflow-stopped"), left = words(stopped)
        check(stopped.mismatches.isEmpty && stopped.done && stopped.skipped.isEmpty, "Stop is sent while only agents work: \(stopped.mismatches.prefix(2)) \(stopped.skipped)")
        check(left == ["began", "1 agent at work, 3 waiting", "ended cancelled"] && stopped.chat.session.status == .ended(error: nil)
              && stopped.chat.recordedCalls.map(\.status) == [.cancelled], "Stop ends the agents, and the turn with them: \(left) \(stopped.chat.recordedCalls.map(\.status))")
        check(stopped.chat.agents.all.map(\.state) == [.stopped], "And in the chat's list they were stopped: \(stopped.chat.agents.all.map { "\($0.state)" })")

        let one = try await replayed("agent-stopped"), rest = words(one)
        check(one.mismatches.isEmpty && one.done, "One agent is stopped by itself: \(one.mismatches.prefix(2))")
        check(rest == ["began", "2 agents at work", "1 agent at work", "–", "1 agent at work", "1 agent done", "–", "ended endTurn"]
              && one.chat.recordedCalls.map(\.status) == [.done, .cancelled], "The turn goes on with the others: \(rest) \(one.chat.recordedCalls.map(\.status))")
        check(one.chat.agents.all.map(\.state) == [.done, .stopped] && one.chat.agents.all[1].says == nil, "In the chat's list one is done and one was stopped: \(one.chat.agents.all.map { "\($0.state)" })")
    }

    /// What of the background a turn waits for, line by line.
    static func chatClaudeCrew() {
        func line(_ text: String) -> ClaudeStreamJSON { ClaudeStreamJSON.parse(text) ?? .null }
        var crew = ClaudeCrew()
        _ = crew.take("task_started", line(#"{"task_id":"b","task_type":"local_bash","tool_use_id":"server"}"#))
        _ = crew.take("task_started", line(#"{"task_id":"w","task_type":"local_agent","tool_use_id":"own","ambient":true}"#))
        _ = crew.take("background_tasks_changed", line(#"{"tasks":[{"task_id":"b","task_type":"local_bash"},{"task_id":"w","task_type":"local_agent","ambient":true}]}"#))
        check(crew.isEmpty && !crew.works("server") && !crew.works("own"), "A server in the background holds no turn, and nor does what Claude Code runs for itself")
        _ = crew.take("task_started", line(#"{"task_id":"c","task_type":"local_bash","owned_by_subagent":true,"parent_task_id":"a","tool_use_id":"inner"}"#))
        check(crew.news().isEmpty, "None of them is an agent in the chat's list, nor a command that an agent runs for long")
        _ = crew.take("background_tasks_changed", line(#"{"tasks":[{"task_id":"a","task_type":"local_agent"},{"task_id":"b","task_type":"local_bash"}]}"#))
        check(crew.roll == ChatCrew(working: 1) && crew.call(of: "a") == nil, "An agent counts from when it is listed, also before the line that says who began it")
        _ = crew.take("task_started", line(#"{"task_id":"a","task_type":"local_agent","tool_use_id":"one"}"#))
        _ = crew.take("task_progress", line(#"{"task_id":"a","tool_use_id":"one","description":"Running Cat src/orders.js"}"#))
        crew.asking(["a"], calls: [])
        let now = crew.news()
        check(now.count == 1 && now[0].step == "Cat src/orders.js" && now[0].call == "one" && now[0].asks && crew.news().isEmpty, "The list hears of an agent once for each thing that is new: \(now)")
        check(["Running Run the rounding tests", "Running npm test", "Reading Cart.swift", "Running "].map(ClaudeCrew.step) == ["Run the rounding tests", "Running npm test", "Reading Cart.swift", "Running "], "A step says what a command is for once, with no Running before its own verb")
        _ = crew.take("task_notification", line(#"{"task_id":"a","status":"failed","summary":"No model"}"#))
        let ended = crew.take("background_tasks_changed", line(#"{"tasks":[]}"#))
        check(ended.map(\.call) == ["one"] && ended.first?.end == .failed && ended.first?.says == "No model" && crew.isEmpty && crew.roll == ChatCrew(failed: 1),
              "One that failed is counted as failed, and its call says why")
        crew.begin()
        check(crew.roll == ChatCrew(), "A new turn counts from nothing")
        check(ClaudeCrew.about(#"export const meta = { name: "audit", description: 'Audit every route\'s checks', phases: [{ title: 'Look' }] }"#) == "Audit every route's checks"
              && ClaudeCrew.about(#"export const meta = { "name": "audit", phases: [{ title: 'Look', description: 'At all' }] }; agent('description: "x"')"#) == "audit"
              && ClaudeCrew.about("export const meta = { name: 'audit' }") == "audit" && ClaudeCrew.about("agent('go')") == nil,
              "A workflow goes by what its script says it is for, or by its name")
        check([ChatCrew(), ChatCrew(working: 5, done: 2), ChatCrew(working: 1, waiting: 9, done: 3), ChatCrew(waiting: 2), ChatCrew(done: 1, failed: 1)].map(\.words)
              == ["Starting its agents", "5 agents at work, 2 done", "1 agent at work, 9 waiting, 3 done", "2 agents waiting", "1 agent done, 1 failed"],
              "The line says how the agents are, and no nought")
        // What the transcript keeps of them: Claude Code tells the model of each that ended, as a message that nobody typed.
        func use(_ id: String, _ name: String, _ input: String) -> String {
            #"{"type":"assistant","message":{"id":"m-\#(id)","role":"assistant","content":[{"type":"tool_use","id":"\#(id)","name":"\#(name)","input":\#(input)}]}}"#
        }
        func launched(_ id: String, _ words: String) -> String { #"{"type":"user","message":{"role":"user","content":[{"type":"tool_result","tool_use_id":"\#(id)","content":"\#(words)"}]}}"# }
        func told(_ id: String, _ status: String, _ result: String) -> String {
            #"{"type":"user","promptSource":"system","message":{"role":"user","content":"<task-notification>\n<tool-use-id>\#(id)</tool-use-id>\n<status>\#(status)</status>\n<result>\#(result)</result>\n</task-notification>"}}"#
        }
        let records = [#"{"type":"user","uuid":"u1","promptSource":"sdk","message":{"role":"user","content":"Look at all of it"}}"#,
                       use("one", "Agent", #"{"description":"Look at a"}"#), launched("one", "Async agent launched successfully. (internal)"),
                       use("two", "Agent", #"{"description":"Look at b"}"#), launched("two", "Async agent launched successfully. (internal)"),
                       use("run", "Workflow", #"{"script":"export const meta = { name: 'audit' }"}"#), launched("run", "Workflow launched in background. Task ID: w"),
                       use("last", "Workflow", #"{"script":"export const meta = { name: 'again' }"}"#), launched("last", "Workflow launched in background. Task ID: x"),
                       told("one", "completed", "All good"), told("two", "killed", ""), told("run", "completed", "3")]
        let read = ChatHistory.of(ClaudeHistory.events(records.map { $0[...] }, folder: recordedProject), harness: "claude", folder: recordedProject)
        let rows = read.turns.flatMap(\.items).compactMap { if case .tool(let call) = $0.content { call } else { nil } }
        check(read.turns.count == 1 && rows.map(\.status) == [.done, .cancelled, .done, .ranOn] && rows.map(\.output) == ["All good", "", "", ""] && rows.map(\.title) == ["Look at a", "Look at b", "audit", "again"],
              "Read again after a quit, each has how it ended, and one that went with its program was still running: \(rows.map { "\($0.title) \($0.status) \($0.output)" })")
        check(ChatTurnPhase.of(doing: "Working", engine: nil, waiting: 40, crew: ChatCrew(working: 5, done: 2)).words == "5 agents at work, 2 done"
              && ChatTurnPhase.of(doing: "Waiting for you", engine: nil, waiting: nil, crew: ChatCrew(working: 5)).words == "Waiting for you"
              && ChatPhaseLine.words(.other("5 agents at work, 2 done"), turn: nil, left: nil, elapsed: 725) == "5 agents at work, 2 done · 12:05",
              "What waits for the person says so before the agents do")
    }

    /// Agents that end while Claude Code says nothing more, neither a reply nor that it is idle, do not hold the chat for ever.
    static func chatClaudeCrewLulls() async throws {
        let steps = try ClaudeRecording.steps("workflow")
        // The recording up to the end of the workflow, and nothing after it.
        let last = steps.lastIndex { if case .claude(let line) = $0 { line.contains("\"background_tasks_changed\"") } else { false } } ?? 0
        // Once it says that it is idle, that is the end at once; without that, a while of silence.
        try await lulls(Array(steps[...last]) + [.claude(#"{"type":"system","subtype":"session_state_changed","state":"idle"}"#)], grace: .seconds(60))
        try await lulls(Array(steps[...last]), grace: .milliseconds(80))
    }
    private static func lulls(_ steps: [ClaudeRecording.Step], grace: Duration) async throws {
        let recording = ClaudeRecording(steps, effort: "high")
        let engine = ClaudeStreamEngine(patience: .seconds(5), grace: grace) { start, words in recording.connect(start, words) }
        let log = RecordedLog(engine)
        try await engine.start(ChatStart(folder: recordedProject, model: "demo-model", permission: .ask))
        try await engine.send(ChatUserMessage(text: "[wf 3] do<touch made.txt> go"))
        let clock = ContinuousClock(), end = clock.now + .seconds(5)
        while clock.now < end, !recording.done || log.chat.session.status != .idle {
            await log.settle(.milliseconds(10))
            for item in log.chat.turns.last?.items ?? [] { if case .approval(let approval) = item.content, approval.pending { try? await engine.respond(to: item.id, with: .once) } }
        }
        check(recording.done && log.chat.session.status == .idle && log.chat.turns.map(\.stop) == [.endTurn],
              "A turn whose agents are done ends also when Claude Code says nothing more: \(log.chat.session.status) \(log.chat.turns.map { $0.stop.map { "\($0)" } ?? "open" })")
        await engine.stop()
    }

    /// Claude Code as a check plays it, line by line, with what the engine wrote to it.
    private final class Played: Sendable {
        let output: AsyncStream<ChatPipe.Output>
        private let continuation: AsyncStream<ChatPipe.Output>.Continuation
        private let state = Mutex<(wrote: [ClaudeStreamJSON], signals: Int)>(([], 0))
        init() { (output, continuation) = AsyncStream.makeStream(of: ChatPipe.Output.self) }
        var wrote: [ClaudeStreamJSON] { state.withLock { $0.wrote } }
        var signals: Int { state.withLock { $0.signals } }
        var link: ClaudeStreamLink {
            ClaudeStreamLink(output: output, send: { data in
                let line = ClaudeStreamJSON.parse(String(decoding: data, as: UTF8.self)) ?? .null
                self.state.withLock { $0.wrote.append(line) }
                // Each request of the app's is answered with yes.
                if let id = line["request_id"]?.string { self.say(#"{"type":"control_response","response":{"subtype":"success","request_id":"\#(id)","response":{"commands":[],"models":[]}}}"#) }
                return true
            }, interrupt: { self.state.withLock { $0.signals += 1 }; return true }, stop: { self.continuation.finish() })
        }
        func say(_ lines: String...) { for line in lines { continuation.yield(.line(Data(line.utf8))) } }
        func exit(_ status: Int32) { continuation.yield(.ended(status)); continuation.finish() }

        static let begins = #"{"type":"system","subtype":"init","session_id":"s","model":"demo-model","cwd":"/p","tools":[],"capabilities":["interrupt_cancel_queued_v1"]}"#
        static let idle = #"{"type":"system","subtype":"session_state_changed","state":"idle"}"#
        static func words(_ id: String, _ text: String, under parent: String? = nil) -> String {
            #"{"type":"assistant","parent_tool_use_id":\#(parent.map { "\"\($0)\"" } ?? "null"),"message":{"id":"\#(id)","role":"assistant","content":[{"type":"text","text":"\#(text)"}]}}"#
        }
        static func call(_ id: String, _ name: String, _ input: String = "{}", under parent: String? = nil) -> String {
            #"{"type":"assistant","parent_tool_use_id":\#(parent.map { "\"\($0)\"" } ?? "null"),"message":{"id":"m-\#(id)","role":"assistant","content":[{"type":"tool_use","id":"\#(id)","name":"\#(name)","input":\#(input)}]}}"#
        }
        static func answer(_ id: String, _ text: String, failed: Bool = false, under parent: String? = nil) -> String {
            #"{"type":"user","parent_tool_use_id":\#(parent.map { "\"\($0)\"" } ?? "null"),"message":{"role":"user","content":[{"type":"tool_result","tool_use_id":"\#(id)","is_error":\#(failed),"content":"\#(text)"}]}}"#
        }
        static func live(_ agents: String...) -> String {
            #"{"type":"system","subtype":"background_tasks_changed","tasks":[\#(agents.map { #"{"task_id":"\#($0)","task_type":"local_agent"}"# }.joined(separator: ","))]}"#
        }
        static func begun(_ agent: String, by call: String) -> String { #"{"type":"system","subtype":"task_started","task_id":"\#(agent)","task_type":"local_agent","tool_use_id":"\#(call)"}"# }
        static func ended(_ agent: String, _ status: String) -> String { #"{"type":"system","subtype":"task_updated","task_id":"\#(agent)","patch":{"status":"\#(status)"}}"# }
        static func result(_ turns: Int, ofTasks: Bool = false, failed: Bool = false) -> String {
            #"{"type":"result","subtype":"success","is_error":\#(failed),"num_turns":\#(turns),"stop_reason":\#(turns > 0 ? "\"end_turn\"" : "null")\#(ofTasks ? #","origin":{"kind":"task-notification"}"# : "")}"#
        }
        /// A turn with two agents at work, each at a command of its own, whose reply is over.
        static let atWork = [begins, call("one", "Agent", #"{"description":"a"}"#), live("a"), begun("a", by: "one"), answer("one", "Async agent launched successfully."),
                             call("two", "Agent", #"{"description":"b"}"#), live("a", "b"), begun("b", by: "two"), answer("two", "Async agent launched successfully."),
                             words("m1", "Two agents look at it."), result(3), call("c1", "Bash", #"{"command":"sleep 9"}"#, under: "one")]
        /// What Claude Code's agents say once they were stopped.
        static let refused = [answer("c1", "The user doesn't want to proceed with this tool use.", failed: true, under: "one"),
                              #"{"type":"user","parent_tool_use_id":"one","message":{"role":"user","content":[{"type":"text","text":"[Request interrupted by user for tool use]"}]}}"#]
    }
    private static func played(_ lines: [String], to message: String = "Look at both", grace: Duration = .seconds(60), resume: String? = nil) async throws -> (Played, ClaudeStreamEngine, RecordedLog) {
        let played = Played()
        let engine = ClaudeStreamEngine(patience: .seconds(5), grace: grace) { _, _ in played.link }
        let log = RecordedLog(engine)
        try await engine.start(ChatStart(folder: recordedProject, model: "demo-model", permission: .ask, resume: resume))
        await log.settle()
        try await engine.send(ChatUserMessage(text: message))
        for line in lines { played.say(line) }
        await log.settle()
        return (played, engine, log)
    }

    /// Lines that stand in the person's name and are Claude Code's: after a Stop the next message brings one for each agent that
    /// was killed (as Claude Code 2.1.353 sent it). Neither live nor from the records is it a message, and a person who writes
    /// the same words sees them.
    static func chatClaudeOwnLines() async throws {
        func users(_ turns: [ChatTurn]) -> [String] { turns.flatMap(\.items).compactMap { if case .user(let message) = $0.content { message.text } else { nil } } }
        let killed = "<task-notification>\\n<task-id>a</task-id>\\n<tool-use-id>one</tool-use-id>\\n<status>killed</status>\\n<summary>Task \\\"a\\\" was stopped</summary>\\n</task-notification>"
        func own(_ uuid: String, _ text: String, _ more: String) -> String { #"{"type":"user","message":{"role":"user","content":"\#(text)"},"parent_tool_use_id":null,"uuid":"\#(uuid)","isReplay":true\#(more)}"# }
        let sender = #","origin":{"kind":"task-notification","runId":"r"}"#
        let (claude, engine, log) = try await played(Played.atWork)
        await engine.interrupt()
        claude.say(Played.ended("a", "killed"), Played.live(), Played.ended("b", "killed"), Played.idle)
        await log.settle()
        try await engine.send(ChatUserMessage(text: "Go on"))
        claude.say(Played.begins, own("u-own", killed, sender), own("u-reminder", "<system-reminder>\\nBe brief\\n</system-reminder>", #","isSynthetic":true"#), own("u-stop", "[Request interrupted by user]", ""),
                   Played.words("m2", "On it."), Played.result(1), Played.idle)
        await log.settle()
        check(users(log.chat.turns) == ["Look at both", "Go on"] && log.chat.turns.count == 2 && log.chat.turns.last?.stop == .endTurn && log.chat.turns.last?.items.count == 2,
              "What Claude Code writes in the person's name after a Stop is no message: \(users(log.chat.turns)) \(log.chat.turns.map { $0.stop.map { "\($0)" } ?? "open" })")
        // A command in the background that has ended: Claude Code answers it by itself, in a turn without a message.
        claude.say(Played.begins, own("u-command", killed, sender), Played.words("m3", "The server has ended."), Played.result(1), Played.idle)
        await log.settle()
        check(log.chat.turns.count == 3 && users(log.chat.turns) == ["Look at both", "Go on"] && log.chat.turns.last?.items.count == 1 && log.chat.turns.last?.stop == .endTurn, "Its answer to such a line stands without one: \(log.chat.turns.count) \(users(log.chat.turns))")
        // Another session, a channel, and a sender the app has never heard of: whatever they write is shown.
        for (kind, text) in [("peer", "<bash-stdout>3 failed</bash-stdout>"), ("channel", "[Request interrupted by user] is what I saw"), ("moon", "<task-notification>Hello")] {
            let before = log.chat.turns.count
            claude.say(Played.begins, own("u-" + kind, text, #","origin":{"kind":"\#(kind)"}"#), Played.words("m-" + kind, "I see."), Played.result(1), Played.idle)
            await log.settle()
            check(users(log.chat.turns).last == text && log.chat.turns.count == before + 1 && log.chat.turns.last?.stop == .endTurn, "What a \(kind) writes is shown, whatever it begins with: \(users(log.chat.turns).last ?? "-") \(log.chat.turns.last?.stop.map { "\($0)" } ?? "open")")
        }
        // The person writes the same words, and Claude Code echoes them by their id.
        let pasted = "<task-notification>\nWhy did I get this?"
        try await engine.send(ChatUserMessage(text: pasted))
        await log.settle()
        check(users(log.chat.turns).last == pasted, "A person who pastes such a text sees their message: \(users(log.chat.turns))")
        await engine.stop()

        func record(_ uuid: String, _ text: String, _ more: String) -> String { #"{"type":"user","uuid":"\#(uuid)","isSidechain":false,"message":{"role":"user","content":"\#(text)"},"timestamp":"2026-12-27T10:11:28.570Z"\#(more)}"# }
        func reply(_ uuid: String, _ text: String) -> String { #"{"type":"assistant","uuid":"\#(uuid)","isSidechain":false,"message":{"id":"\#(uuid)","role":"assistant","content":[{"type":"text","text":"\#(text)"}],"stop_reason":"end_turn"},"timestamp":"2026-12-27T10:11:29.570Z"}"# }
        let sdk = #","promptSource":"sdk","turnOrigin":"sdk""#, system = #","promptSource":"system","turnOrigin":"task_notification","origin":{"kind":"task-notification","producer":"session-task"}"#
        let lines = [record("1", "Look at both", sdk), reply("2", "Two agents look at it."), record("3", killed, system), record("4", "<system-reminder>\\nBe brief\\n</system-reminder>", #","isMeta":true"#), record("5", "Go on", sdk), reply("6", "On it."),
                     record("7", "<task-notification>\\nWhy did I get this?", sdk), reply("8", "It is Claude Code's."), record("9", "<command-name>/context</command-name>", sdk), record("10", "<div>What is wrong here?</div>", sdk), reply("11", "Nothing."),
                     #"{"type":"attachment","uuid":"12","attachment":{"type":"queued_command","commandMode":"task-notification","prompt":"\#(killed)"}}"#, #"{"type":"attachment","uuid":"13","attachment":{"type":"queued_command","commandMode":"prompt","prompt":"<b>And this?</b>"}}"#]
        var past = ChatTranscript(session: ChatSession(harness: "claude", folder: "/p", model: "m", permission: .ask))
        for event in ClaudeHistory.events(lines.map { Substring($0) }, folder: "/p") { past.apply(event) }
        check(users(past.turns) == ["Look at both", "Go on", "<task-notification>\nWhy did I get this?", "<div>What is wrong here?</div>", "<b>And this?</b>"] && past.turns.count == 4, "The records go by who sent a line: \(users(past.turns)) in \(past.turns.count)")
        let others = [record("1", "Look", sdk), reply("2", "Yes."), record("3", "[Request interrupted by user] is what I saw", #","promptSource":"system","origin":{"kind":"channel"}"#), reply("4", "I see."),
                      record("5", "<bash-stdout>3 failed</bash-stdout>", #","origin":{"kind":"peer"}"#), reply("6", "I see."), record("7", "<task-notification>Hello", #","promptSource":"later","origin":{"kind":"moon"}"#), reply("8", "Hello."),
                      record("9", "<cross-session-message from=\\\"b\\\">Are you done?</cross-session-message>", ""), reply("10", "Yes.")]
        var elsewhere = ChatTranscript(session: ChatSession(harness: "claude", folder: "/p", model: "m", permission: .ask))
        for event in ClaudeHistory.events(others.map { Substring($0) }, folder: "/p") { elsewhere.apply(event) }
        check(users(elsewhere.turns) == ["Look", "[Request interrupted by user] is what I saw", "<bash-stdout>3 failed</bash-stdout>", "<task-notification>Hello", "<cross-session-message from=\"b\">Are you done?</cross-session-message>"]
              && elsewhere.turns.map(\.stop) == Array(repeating: .endTurn, count: 5), "So it is from the records, and another session's message where no sender is named: \(users(elsewhere.turns)) \(elsewhere.turns.map { $0.stop.map { "\($0)" } ?? "open" })")
        let old = [record("1", "Look", ""), reply("2", "Yes."), record("3", killed, ""), record("4", "Go on", "")]
        var older = ChatTranscript(session: ChatSession(harness: "claude", folder: "/p", model: "m", permission: .ask))
        for event in ClaudeHistory.events(old.map { Substring($0) }, folder: "/p") { older.apply(event) }
        check(users(older.turns) == ["Look", "Go on"], "In older records, which name no sender, by its form: \(users(older.turns))")
        func title(_ line: String) -> String? { (try? JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any]).flatMap(Sessions.prompt) }
        let typed = #","promptSource":"typed""#
        check(title(record("1", killed, system)) == nil && title(record("1", killed, "")) == nil && title(record("1", "Look at both", typed)) == "Look at both" && title(record("1", "<div> is empty", typed)) == "<div> is empty"
              && title(record("1", "<cross-session-message from=\\\"b\\\">Hi</cross-session-message>", "")) == nil && title(record("1", "Hi", #","origin":{"kind":"peer"}"#)) == nil && title(record("1", "Look at both", #","promptSource":"typed","origin":{"kind":"human"}"#)) == "Look at both", "Nor is such a line a conversation's title")
    }

    /// An agent that the reply waits for has a Stop too, which ends it. One that works on all the same is told of.
    static func chatClaudeCrewWaited() async throws {
        let waited = [Played.begins, Played.call("one", "Agent", #"{"description":"Look at the cart"}"#), Played.begun("a", by: "one")]
        func told(_ claude: Played) -> [String] { claude.wrote.filter { $0["request"]?["subtype"]?.string == "stop_task" }.compactMap { $0["request"]?["task_id"]?.string } }
        func notes(_ log: RecordedLog) -> [String] { log.chat.turns.flatMap(\.items).compactMap { if case .notice(let note) = $0.content { note.text } else { nil } } }
        var (claude, engine, log) = try await played(waited)
        check(log.chat.agents.all.map(\.stops) == [true] && log.chat.agents.all.allSatisfy(\.live), "An agent that the reply waits for has a Stop: \(log.chat.agents.all)")
        let stop = Task { [engine] in await engine.end(command: "a") }
        await log.settle()
        claude.say(Played.ended("a", "killed"), Played.answer("one", "The agent was stopped.", failed: true))
        let ended = await stop.value
        await log.settle()
        check(told(claude) == ["a"] && ended && notes(log).isEmpty && log.chat.agents.all.map(\.state) == [.stopped] && log.chat.openTurn != nil,
              "Its Stop ends it, and the turn goes on: \(told(claude)) \(ended) \(notes(log)) \(log.chat.agents.all.map(\.state))")
        await engine.stop()

        (claude, engine, log) = try await played(waited, grace: .milliseconds(80))
        let still = await engine.end(command: "a")
        await log.settle()
        check(told(claude) == ["a"] && !still && notes(log) == ["Claude Code did not stop this agent, and it still works: Look at the cart. Stop ends all of them."] && log.chat.agents.all.allSatisfy(\.live),
              "One that goes on all the same is told of: \(told(claude)) \(still) \(notes(log))")
        await engine.stop()
    }

    /// Every way a turn with agents could stay open for ever, or end while they work.
    static func chatClaudeCrewEnds() async throws {
        func how(_ log: RecordedLog) -> String { "\(log.chat.session.status) \(log.chat.turns.map { $0.stop.map { "\($0)" } ?? "open" }) \(log.chat.crew?.words ?? "-")" }
        // Stop: the agents' last lines come after Claude Code has said that it is idle.
        var (claude, engine, log) = try await played(Played.atWork)
        check(log.chat.session.status == .working && log.chat.crew?.words == "2 agents at work", "Two agents work on after the reply: \(how(log))")
        await engine.interrupt()
        claude.say(Played.ended("a", "killed"), Played.live("b"), Played.ended("b", "killed"), Played.live(), Played.idle)
        for line in Played.refused { claude.say(line) }
        await log.settle()
        check(log.chat.session.status == .idle && log.chat.turns.map(\.stop) == [.cancelled], "A stopped agent's last lines begin no turn, which nothing would end: \(how(log))")
        try await engine.send(ChatUserMessage(text: "Go on"))
        claude.say(Played.begins, Played.words("m2", "On it."), Played.result(1), Played.idle)
        await log.settle()
        check(log.chat.turns.map(\.stop) == [.cancelled, .endTurn] && log.chat.turns.last?.items.count == 2, "And the next message is a turn as any other: \(how(log))")
        await engine.stop()

        // Stop, and Claude Code says yes but never that the agents are gone.
        (claude, engine, log) = try await played(Played.atWork, grace: .milliseconds(60))
        await engine.interrupt()
        await log.settle(.milliseconds(250))
        let told = claude.wrote.filter { $0["request"]?["subtype"]?.string == "stop_task" }.compactMap { $0["request"]?["task_id"]?.string }
        check(log.chat.turns.map(\.stop) == [.cancelled] && claude.signals == 0 && told == ["a", "b"],
              "Stop ends the turn also then, each agent is told to end, and Claude Code goes on running: \(how(log)) \(claude.signals)")
        await engine.stop()

        // A version that calls itself idle as soon as its reply is over, and drops an agent from its list before it says how it ended.
        (claude, engine, log) = try await played(Played.atWork + [Played.idle])
        check(log.chat.session.status == .working, "Idle right after the reply is not the agents' end: \(how(log))")
        claude.say(Played.live("b"), Played.ended("a", "failed"), Played.live(), Played.ended("b", "completed"))
        await log.settle()
        let agents: [ChatToolCall.Status] = log.chat.recordedCalls.filter { $0.name == "Agent" }.map(\.status)
        check(log.chat.crew == ChatCrew(done: 1, failed: 1) && agents == [.failed, .done], "How each ended counts also when it is said afterwards: \(how(log))")
        claude.say(Played.begins, Played.words("m2", "Both are done."), Played.result(1, ofTasks: true), Played.idle)
        await log.settle()
        check(log.chat.session.status == .idle && log.chat.turns.map(\.stop) == [.endTurn], "The turn ends with what Claude Code says of them: \(how(log))")
        await engine.stop()

        // A command of Claude Code's own, sent with Send Now while the agents work.
        for ends in [true, false] {
            (claude, engine, log) = try await played(Played.atWork)
            let taken = try await engine.steer(ChatUserMessage(text: "/compact"))
            claude.say(Played.begins, Played.result(0))
            await log.settle()
            check(taken && log.chat.session.status == .working && log.chat.crew?.words == "2 agents at work", "After /compact the turn waits for its agents as before: \(how(log))")
            if ends { claude.say(Played.live(), Played.idle) } else { await engine.interrupt(); claude.say(Played.live(), Played.idle) }
            await log.settle()
            check(log.chat.turns.map(\.stop) == [ends ? .endTurn : .cancelled], "And ends with them, or with Stop: \(how(log))")
            await engine.stop()
        }

        // /clear: the agents work on in the new conversation.
        (claude, engine, log) = try await played(Played.atWork)
        _ = try await engine.steer(ChatUserMessage(text: "/clear"))
        claude.say(#"{"type":"conversation_reset","new_conversation_id":"t"}"#, Played.live("a", "b"), Played.begins, Played.result(0))
        await log.settle()
        check(log.chat.session.status == .working && log.chat.crew?.words == "2 agents at work" && log.chat.recordedItems.isEmpty, "A cleared chat is at work until its agents are done: \(how(log))")
        claude.say(Played.answer("c1", "ok", under: "one"), Played.live(), Played.begins, Played.words("m2", "Both are done."), Played.result(1, ofTasks: true), Played.idle)
        await log.settle()
        check(log.chat.session.status == .idle && log.chat.turns.count == 1 && log.chat.recordedTexts == ["Both are done."], "And ends as another: \(how(log))")
        await engine.stop()

        // Gone on with after a crash: Claude Code first tells the model what became of the agents, and says nothing of it.
        (claude, engine, log) = try await played([Played.result(0, ofTasks: true)], to: "Hello again", resume: "s")
        check(log.chat.session.status == .working, "That is not the end of what the person just sent: \(how(log))")
        claude.say(Played.begins, Played.words("m2", "Hello."), Played.result(1), Played.idle)
        await log.settle()
        check(log.chat.turns.map(\.stop) == [.endTurn] && log.chat.turns.first?.items.count == 2, "The reply is: \(how(log))")
        await engine.stop()

        // A version that keeps no list of them: the turn is over with its reply, and an agent that then asks has its answer.
        (claude, engine, log) = try await played(Played.atWork.filter { !$0.contains("background_tasks_changed") }, grace: .milliseconds(60))
        check(log.chat.turns.map(\.stop) == [.endTurn], "Without a list a turn ends with its reply, and what an agent says begins none: \(how(log))")
        claude.say(#"{"type":"control_request","request_id":"ask","request":{"subtype":"can_use_tool","tool_name":"Bash","tool_use_id":"c2","agent_id":"a","input":{"command":"make"}}}"#)
        await log.settle(.milliseconds(200))
        let asked = log.chat.recordedItems.last { if case .approval(let approval) = $0.content { approval.pending } else { false } }
        check(asked != nil && log.chat.session.status == .waitingApproval, "What it asks waits for the person: \(how(log))")
        try await engine.respond(to: asked?.id ?? "", with: .once)
        await log.settle(.milliseconds(200))
        check(log.chat.session.status == .idle && !log.chat.turns.contains { $0.stop == nil }, "And once it is answered nothing holds the chat: \(how(log))")
        claude.say(#"{"type":"control_request","request_id":"which","request":{"subtype":"can_use_tool","tool_name":"AskUserQuestion","tool_use_id":"c3","agent_id":"a","input":{"questions":[{"question":"Which?","header":"Which","options":[{"label":"A","description":"a"},{"label":"B","description":"b"}],"multiSelect":false}]}}}"#)
        await log.settle(.milliseconds(200))
        let question = log.chat.recordedItems.last { if case .question = $0.content { true } else { false } }
        check(log.chat.session.status == .waitingQuestion, "Its question waits too: \(how(log))")
        _ = try await engine.answer(question?.id ?? "", saying: ChatUserMessage(text: "Neither"), with: [])
        await log.settle(.milliseconds(200))
        check(log.chat.session.status == .idle && !log.chat.turns.contains { $0.stop == nil }, "And the person's own words end that wait as well: \(how(log))")
        await engine.stop()

        // The last net: Claude Code is idle, and no result came for the turn, whatever it was.
        let runs = #"{"type":"system","subtype":"session_state_changed","state":"running"}"#
        (claude, engine, log) = try await played([runs, Played.begins, Played.words("m1", "Half a word"), Played.idle], to: "/something", grace: .milliseconds(60))
        await log.settle(.milliseconds(200))
        check(log.chat.session.status == .idle && log.chat.turns.map(\.stop) == [.endTurn], "Idle with nothing at work is the turn's end, also without a result: \(how(log))")
        try await engine.send(ChatUserMessage(text: "And this"))
        claude.say(Played.idle, runs, Played.begins)
        await log.settle(.milliseconds(200))
        check(log.chat.session.status == .working && log.chat.turns.count == 2, "The word from just before a message was read does not end what it began: \(how(log))")
        claude.say(Played.words("m2", "Yes."), Played.result(1), Played.idle)
        await log.settle(.milliseconds(200))
        check(log.chat.turns.map(\.stop) == [.endTurn, .endTurn], "It ends with its result, once: \(how(log)) \(log.events.count { if case .turnEnded = $0 { true } else { false } })")
        check(log.events.count { if case .turnEnded = $0 { true } else { false } } == 2, "And nobody is told of an end twice")
        try await engine.send(ChatUserMessage(text: "Ask first"))
        claude.say(runs, Played.begins, #"{"type":"control_request","request_id":"q","request":{"subtype":"can_use_tool","tool_name":"Bash","tool_use_id":"c9","input":{"command":"make"}}}"#, Played.idle)
        await log.settle(.milliseconds(200))
        check(log.chat.session.status == .waitingApproval, "What waits for the person's answer is not over: \(how(log))")
        await engine.stop()

        // A command alone in the background is most often a server.
        (claude, engine, log) = try await played([Played.begins, Played.call("run", "Bash", #"{"command":"npm start","run_in_background":true}"#),
                                                  #"{"type":"system","subtype":"background_tasks_changed","tasks":[{"task_id":"x","task_type":"local_bash"}]}"#,
                                                  Played.answer("run", "Command running in background with ID: x"), Played.words("m1", "It runs."), Played.result(2), Played.idle])
        check(log.chat.session.status == .idle && log.chat.turns.map(\.stop) == [.endTurn], "It leaves the chat done, as ever: \(how(log))")
        await engine.stop()

        // The engine goes away: the agents fail, and so does what Claude Code would say of them.
        (claude, engine, log) = try await played(Played.atWork)
        claude.say(Played.ended("a", "failed"), Played.live("b"), Played.ended("b", "failed"), Played.live(), Played.begins, Played.result(1, ofTasks: true, failed: true), Played.idle)
        await log.settle()
        var wrong = false
        if case .error? = log.chat.turns.last?.stop { wrong = true }
        check(log.chat.session.status == .idle && log.chat.turns.count == 1 && wrong, "A turn whose agents failed with the engine ends with that: \(how(log))")
        await engine.stop()

        // Claude Code goes, by itself or killed, while they work.
        for status in [Int32(0), 137] {
            (claude, engine, log) = try await played(Played.atWork)
            claude.exit(status)
            await log.settle()
            var ended = false
            if case .ended = log.chat.session.status { ended = true }
            let open = log.chat.turns.contains { $0.stop == nil }, runs = log.chat.recordedCalls.contains { $0.status == .runsOn }
            check(ended && log.chat.crew == nil && !open && !runs, "Its agents went with it, and the turn is over: \(how(log)) \(log.chat.recordedCalls.map(\.status))")
        }
    }

    /// A session of plain turns: thinking, the model changed, /context, /cost and /compact as messages.
    static func chatClaudeRecordedSession() async throws {
        let replay = try await replayed("session")
        let chat = replay.chat
        check(replay.mismatches.isEmpty && replay.done, "The engine writes what the app wrote in the recorded session: \(replay.mismatches.prefix(2))")
        check(chat.recordedUsers == ["[think] Say hi", "Second message", "After the switch", "/context", "/cost", "/compact", "After compact"],
              "Each message is shown once, and Claude Code's echoes of its own commands (the model it was set to, the compaction) are not the person's")
        check(chat.turns.count == 7 && chat.turns.allSatisfy { $0.stop == .endTurn }, "Every message is a turn of its own, and each ends: \(chat.turns.map(\.stop))")
        check(chat.recordedTexts.contains("Hi! I thought about it first.") && chat.recordedItems.contains { if case .thinking(let thought) = $0.content { !thought.text.isEmpty } else { false } },
              "The thinking and the reply of the first turn are shown")
        let said = chat.recordedNotices.filter { $0.level == .info }.map(\.text)
        check(said.count == 2 && said[0].hasPrefix("## Context Usage") && said[0].contains("| System prompt |") && said[1].hasPrefix("Estimated cost:"),
              "/context's table and what /cost says are Claude Code's notes, once each though Claude Code says them again after the compaction: \(said.map { $0.prefix(20) })")
        check(chat.session.id == "fc68cb73-8446-4ac8-b131-253df1dc2644" && chat.session.model == "demo-model[1m]",
              "The session's id comes with the first turn, and the model is the one Claude Code names in the turn's init: \(chat.session.id ?? "") \(chat.session.model)")
        let costs = chat.turns.map { $0.usage?.cost }
        check(costs.allSatisfy { $0 != nil } && abs(costs.compactMap { $0 }.reduce(0, +) - 0.159215) < 0.000001 && costs[3] == 0 && costs[4] == 0
              && (costs[0] ?? 0) < 0.03,
              "A turn's cost is its own, not the session's so far, /context and /cost cost nothing, and together they are the session's: \(costs)")
        check(chat.turns[1].usage?.input == 4426 && chat.turns[1].usage?.window == 1_000_000,
              "A turn says its tokens and the window Claude Code assumes for the model: \(String(describing: chat.turns[1].usage))")
        check(chat.recordedItems.contains { if case .compaction(let compaction) = $0.content { !compaction.automatic && compaction.done && compaction.before == 4879 } else { false } },
              "/compact is shown as a compaction the person asked for, with what the conversation took before")
        // The compact's result counts no tokens: the context is what Claude Code says the compact left, not the figure
        // from before it, which kept "Context almost full" up until the next reply.
        let compacted = replay.log.events.contains { if case .usage(let usage) = $0 { usage.context == 2875 } else { false } }
        check(compacted && chat.turns[5].usage?.context == 2875,
              "After /compact the context is what the compact left: \(String(describing: chat.turns[5].usage))")
        let before = replay.usages.first, after = replay.usages.last
        check(replay.usages.count == 2 && before?.window == 1_000_000 && before?.total == 13033 && before?.compactsAt == 967_000
              && before?.parts.map(\.id) == ["system_prompt", "system_tools", "system_tools_deferred", "skills", "autocompact_buffer", "free_space"]
              && before?.parts.first?.tokens == 1878 && before?.skills.count == 13 && before?.messages?.total == 64
              && (after?.messages?.user ?? 0) > 500,
              "Claude Code says what fills the context by its own parts, and the messages apart, the compaction's summary among them after it: \(replay.usages.map { "\($0.parts.map(\.id)) \(String(describing: $0.messages))" })")
    }

    /// Approvals as the person answers them: once, for the session, always, no, and a turn stopped while one waits.
    static func chatClaudeRecordedPermissions() async throws {
        // The suggestions of a Bash call, as Claude Code 2.1.353 sends them, and of a Write, which has only the mode.
        let bash = ClaudeStreamJSON.parse(#"[{"type":"addRules","rules":[{"toolName":"Bash","ruleContent":"touch a.txt"}],"behavior":"allow","destination":"localSettings"},{"type":"addDirectories","directories":["/p"],"destination":"session"},{"type":"setMode","mode":"acceptEdits","destination":"session"}]"#)?.array ?? []
        let write = ClaudeStreamJSON.parse(#"[{"type":"setMode","mode":"acceptEdits","destination":"session"}]"#)?.array ?? []
        let session = ClaudeStreamTools.remembered(bash, always: false), always = ClaudeStreamTools.remembered(bash, always: true)
        check(session.map { $0["type"]?.string ?? "" } == ["addRules", "addDirectories"] && session.allSatisfy { $0["destination"]?.string == "session" }
              && always.map { $0["destination"]?.string ?? "" } == ["localSettings", "localSettings"]
              && ClaudeStreamTools.remembered(write, always: false) == write
              && ClaudeStreamTools.rememberable(bash) == [.session, .always] && ClaudeStreamTools.rememberable(write) == [.session]
              && ClaudeStreamTools.rememberable([]) == [],
              "A command's rules are remembered without the mode Claude Code suggests beside them, and an edit's mode only for the session")
        // QA round 6, S10: a write outside the project, which Claude Code asks about with the folder to add, is
        // remembered for this chat only: a rule in the project's settings would read "in This Project" of it.
        func asked(_ json: String) throws -> ClaudeStreamPermission { try JSONDecoder().decode(ClaudeStreamPermission.self, from: Data(json.utf8)) }
        let outside = try asked(#"{"tool_name":"Write","input":{"file_path":"/q/outside/notes.txt","content":"x"},"blocked_path":"/q/outside/notes.txt","permission_suggestions":[{"type":"addDirectories","directories":["/q/outside"],"destination":"session"},{"type":"setMode","mode":"acceptEdits","destination":"session"}]}"#)
        let inside = try asked(#"{"tool_name":"Edit","input":{"file_path":"src/a.ts","old_string":"a","new_string":"b"}}"#)
        let command = try asked(#"{"tool_name":"Bash","input":{"command":"ls"}}"#)
        let sibling = try asked(#"{"tool_name":"Write","input":{"file_path":"/p-other/notes.txt","content":"x"}}"#)
        check(ClaudeStreamTools.outside(outside, within: ["/p"]) && ClaudeStreamTools.outside(sibling, within: ["/p"])
              && !ClaudeStreamTools.outside(outside, within: ["/p", "/q"]) && !ClaudeStreamTools.outside(inside, within: ["/p"])
              && !ClaudeStreamTools.outside(command, within: ["/p"]) && !ClaudeStreamTools.outside(outside, within: []),
              "A call is about a path outside the project where its file, or the path Claude Code names, is in none of the chat's folders")
        check(ClaudeStreamTools.rememberable(outside.suggestions, outside: true) == [.session]
              && ClaudeStreamTools.rememberable(bash, outside: false) == [.session, .always],
              "Outside the project it is remembered for this chat only; inside, also in the project")

        let replay = try await replayed("permission")
        let chat = replay.chat
        check(replay.mismatches.isEmpty && replay.done, "The engine answers Claude Code as the app did in the recording: \(replay.mismatches.prefix(2))")
        let approvals = chat.recordedApprovals
        check(approvals.map(\.resolution) == [.chosen(.once), .chosen(.session), .chosen(.always), .chosen(.deny), .chosen(.once), .cancelled, .chosen(.session)],
              "Each approval is resolved as it was answered, and the calls remembered are not asked again: \(approvals.map(\.resolution))")
        check(approvals.first?.options == [.once, .session, .always, .deny] && approvals.last?.options == [.once, .session, .deny],
              "A command's rules can be remembered for the session or always, an edit's mode for the session alone")
        check(chat.turns.count == 14 && chat.turns[9].stop == .cancelled
              && chat.turns.enumerated().allSatisfy { $0.offset == 9 || $0.element.stop == .endTurn },
              "The turn stopped while it asked ends as cancelled, the others as they should: \(chat.turns.map(\.stop))")
        check(chat.recordedItems.contains { if case .question(let question) = $0.content { question.resolution == .answered([["Violet"]]) } else { false } }
              && chat.plan == nil,
              "AskUserQuestion is answered as a question, and a TodoWrite Claude Code refuses as a tool it does not have is no plan")
        check(chat.session.permission == .acceptEdits, "Allowing all edits for the session puts the chat in Accept Edits, as Claude Code says")
        let writes = chat.recordedCalls.filter { $0.name == "Write" }.map(\.status)
        check(writes.count == 4 && writes[0] == .failed && [.failed, .cancelled].contains(writes[1]) && writes[2] == .done && writes[3] == .done
              && chat.recordedCalls.filter { $0.name != "Write" }.allSatisfy { $0.status == .done },
              "The write refused and the one stopped at did not run, and every other call did: \(chat.recordedCalls.map { "\($0.name) \($0.status)" })")
    }

    /// The interrupt request, an interrupt with nothing running, and Ctrl+C, which ends the program in -p.
    static func chatClaudeRecordedInterrupts() async throws {
        let replay = try await replayed("interrupt")
        let chat = replay.chat
        check(replay.mismatches.isEmpty && replay.done && replay.skipped.count == 1,
              "The engine stops a turn as the app did in the recording, and sends no interrupt while nothing runs: \(replay.mismatches.prefix(2))")
        check(chat.turns.map(\.stop) == [.cancelled, .endTurn] && chat.recordedNotices.allSatisfy { $0.level != .error },
              "A stopped turn ends as cancelled, without Claude Code's diagnostic as an error, and the chat goes on: \(chat.turns.map(\.stop)) \(chat.recordedNotices)")

        let signalled = try await replayed("sigint", grace: .milliseconds(200), stopping: false)
        let ended = signalled.chat
        check(signalled.mismatches.isEmpty && signalled.done, "With no answer to its interrupt the engine sends Ctrl+C: \(signalled.mismatches.prefix(2))")
        check(ended.turns.map(\.stop) == [.cancelled] && ended.session.status == .ended(error: nil),
              "Ctrl+C stops the turn and ends Claude Code, which is not an error: \(ended.turns.map(\.stop)) \(ended.session.status)")

        // A command that ran when the turn was stopped: Claude Code calls it refused first, on the stream and in its transcript.
        let stopped = try await replayed("stopped")
        let said = try String(contentsOfFile: "Tests/Fixtures/claude-stream/recorded/stopped.transcript.jsonl", encoding: .utf8).split(separator: "\n")
        let kept = ChatHistory.of(ClaudeHistory.events(said, folder: recordedProject), harness: "claude", folder: recordedProject)
        for (turns, place) in [(stopped.chat.turns, "in the chat"), (kept.turns, "read from the transcript")] {
            let calls = turns.flatMap(\.items).compactMap { if case .tool(let call) = $0.content { call } else { nil } }
            check(calls.map(\.status) == [.cancelled] && calls.allSatisfy { !$0.denied && ChatToolSummary.of($0)?.text == "Stopped" && ($0.output ?? "").hasPrefix("The user doesn't want to proceed") },
                  "A command that was allowed and stopped while it ran reads Stopped, not Denied, \(place): \(calls.map { "\($0.status) \($0.denied)" })")
        }
        check(stopped.mismatches.isEmpty && stopped.chat.turns.map(\.stop) == [.cancelled], "Its turn ends as stopped: \(stopped.mismatches.prefix(2))")
    }

    /// A chat resumed by its id goes on in the same session, the chat's own and one a terminal began.
    static func chatClaudeRecordedResume() async throws {
        let id = "fc68cb73-8446-4ac8-b131-253df1dc2644"
        let replay = try await replayed("resume", resume: id)
        let chat = replay.chat
        check(replay.mismatches.isEmpty && replay.done, "The resumed chat goes as recorded: \(replay.mismatches.prefix(2))")
        check(chat.session.id == id && chat.recordedUsers == ["Chat after resume"] && chat.turns.first?.usage?.cost == 0.02786,
              "It keeps the session's id, and its first turn's cost is its own, not the session's: \(chat.session.id ?? "") \(chat.turns.first?.usage?.cost ?? -1)")
        let terminal = "5f252ae3-0506-45a3-a8e3-18481a00e627"
        let begun = try await replayed("resume-terminal", resume: terminal)
        check(begun.mismatches.isEmpty && begun.done && begun.chat.session.id == terminal && begun.chat.turns.first?.stop == .endTurn,
              "A session a terminal began goes on in a chat")
    }

    /// A mode changed in the session, and a chat that never asks.
    static func chatClaudeRecordedModes() async throws {
        let replay = try await replayed("controls")
        let chat = replay.chat
        check(replay.mismatches.isEmpty && replay.done, "The engine changes the mode as the app did in the recording: \(replay.mismatches.prefix(2))")
        check(chat.session.permission == .acceptEdits && chat.recordedApprovals.isEmpty && chat.recordedCalls.map(\.status) == [.done, .done, .done],
              "In Accept Edits neither the edit nor a command that writes in the project is asked about")
        let usage = replay.usages.first
        check(usage.map { $0.total == 13033 && ($0.messages?.toolCalls ?? 0) > 0 && ($0.messages?.toolResults ?? 0) > 0 } == true,
              "The context's messages count the tool calls and their results: \(String(describing: usage?.messages))")

        let bypass = try await replayed("bypass", permission: .bypass)
        check(bypass.mismatches.isEmpty && bypass.done && bypass.chat.session.permission == .bypass && bypass.chat.recordedApprovals.isEmpty
              && bypass.chat.recordedCalls.map(\.status) == [.done],
              "Bypass Permissions runs a command that writes a file without asking, with no other flag")
    }

    /// Messages with @-mentions go as they are: Claude Code reads the files itself.
    static func chatClaudeRecordedMentions() async throws {
        let replay = try await replayed("mention")
        check(replay.mismatches.isEmpty && replay.done
              && replay.chat.recordedUsers == ["Look at @notes.txt please", "And @/Users/someone/project/src/main.txt too", "And @\"/Users/someone/project/src\""]
              && replay.chat.recordedCalls.isEmpty,
              "A message's @-mentions are shown as typed, and the files Claude Code reads for them are not calls")
    }
}

/// All that the engine says of a recording, for the checks of what Aster shows.
func asterClaudeEvents(_ name: String) async throws -> [ChatEvent] { try await replayed(name).log.events }
