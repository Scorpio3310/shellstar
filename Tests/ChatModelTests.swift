import Foundation
import Synchronization

/// An engine that runs no program: it says what a chat would, from what it is asked, and what a check gives it.
actor FakeChatEngine: ChatEngine {
    nonisolated let harness: String
    nonisolated let events: AsyncStream<ChatEvent>
    private let continuation: AsyncStream<ChatEvent>.Continuation
    /// What it was asked, in order, in a word or two each.
    private(set) var asked: [String] = []
    private var running = false, turns = 0

    /// How it was started, each time.
    private(set) var starts: [ChatStart] = []
    private let levels: [String], atStart: Bool
    /// Takes a message mid-turn (`ChatEngine.steer`), as Codex and Claude Code do.
    private let steers: Bool
    /// Takes a message as a question's answer (`ChatEngine.answer(_:saying:with:)`), unless it is to refuse.
    private let takesWords: Bool
    private var refusing = false
    func refuse(_ now: Bool = true) { refusing = now }
    private let offered: Mutex<[String]>
    nonisolated var efforts: [String] { offered.withLock { $0 } }
    private let stands: Mutex<ChatEffort.Standing>
    nonisolated var effortStanding: ChatEffort.Standing { stands.withLock { $0 } }
    /// As Claude Code says it of itself: nil where it doesn't have it. The program begins with it off, unless the start says otherwise.
    private let ultra = Mutex<Bool?>(nil)
    nonisolated var ultracode: Bool? { ultra.withLock { $0 } }
    func setUltracode(_ on: Bool) async throws {
        guard ultracode != nil else { throw ChatEngineError.unsupported("use Ultracode with this model") }
        asked.append("ultracode \(on ? "on" : "off")")
        ultra.withLock { $0 = on }
    }
    /// It says of itself what it has, as after a command of the person's.
    func splits(_ on: Bool?) {
        ultra.withLock { $0 = on }
        continuation.yield(.session(id: nil, model: nil, permission: nil))
    }
    /// The harness's own modes, as an engine that has them says them.
    nonisolated let modes: [ChatModeOption]
    /// The models the harness lists itself, as an ACP agent does.
    nonisolated let models: [ChatModelOption]

    /// The turn and the message of a send that has not been said yet (`saysLate`), as Codex's until its server has named the
    /// turn. The send itself is over by then, or waits with it (`waits`).
    private var unsaid: [ChatEvent] = [], waiting: [CheckedContinuation<Void, any Error>] = []
    private let saysLate: Bool, waits: Bool

    /// `offeredAtStart`: the efforts are there only once it has started, as Claude Code's are once it answers.
    /// `restartsFor`: a mode it takes only as it starts, as Claude Code does the one that never asks.
    /// `standing`: what it says of its effort, as Claude Code does. Without it, it says nothing.
    init(harness: String = "claude", efforts: [String] = [], standing: ChatEffort.Standing = .init(), offeredAtStart: Bool = false, modes: [ChatModeOption] = [],
         models: [ChatModelOption] = [], steers: Bool = false, takesWords: Bool = false, restartsFor: ChatPermission? = nil, saysLate: Bool = false, waits: Bool = false,
         adding: ChatTakes? = nil, stays: Bool = false, stopsStep: Bool = false) {
        self.takesWords = takesWords
        self.adding = adding
        self.stays = stays
        self.stopsStep = stopsStep
        self.harness = harness
        self.saysLate = saysLate
        self.waits = waits
        restarting = restartsFor
        self.modes = modes
        self.models = models
        self.steers = steers
        levels = efforts
        stands = Mutex(standing)
        atStart = offeredAtStart
        offered = Mutex(offeredAtStart ? [] : efforts)
        (events, continuation) = AsyncStream.makeStream(of: ChatEvent.self)
    }

    func start(_ start: ChatStart) async throws {
        asked.append("start \(start.model)")
        starts.append(start)
        if let on = start.ultracode, ultracode != nil { ultra.withLock { $0 = on } }
        if atStart { offered.withLock { $0 = levels } }
        running = true
        continuation.yield(.session(id: start.resume ?? start.named ?? "11111111-1111-4111-8111-111111111111", model: start.model,
                                    permission: start.permission))
    }
    func send(_ message: ChatUserMessage) async throws {
        guard running else { throw ChatEngineError.notRunning }
        turns += 1
        asked.append("send \(message.text)")
        let events: [ChatEvent] = [.turnStarted(id: "turn-\(turns)"), .user(id: "user-\(turns)", message)]
        guard saysLate else { return events.forEach { continuation.yield($0) } }
        unsaid += events
        if waits { try await withCheckedThrowingContinuation { waiting.append($0) } }
    }
    /// Now it says what was sent, or that it could not be.
    func says(failing error: ChatEngineError? = nil) {
        if error == nil { unsaid.forEach { continuation.yield($0) } }
        unsaid = []
        for one in waiting { if let error { one.resume(throwing: error) } else { one.resume() } }
        waiting = []
    }
    func steer(_ message: ChatUserMessage) async throws -> Bool {
        guard steers, running else { return false }
        await dawdled()
        asked.append("steer \(message.text)")
        continuation.yield(.user(id: "steer-\(turns)", message))
        return true
    }
    /// How it takes a message for the end of a step (`ChatEngine.add`). Nil: as an engine that says nothing of it.
    private let adding: ChatTakes?, stays: Bool, stopsStep: Bool
    nonisolated var capabilities: ChatCapabilities {
        var can = ChatCapabilities.standard(harness)
        if let adding { (can.adding, can.stopsStep) = (adding, stopsStep) }
        return can
    }
    private var added: [(id: String, message: ChatUserMessage)] = [], adds = 0
    var toBeRead: [String] { added.map(\.message.text) }
    func add(_ message: ChatUserMessage, stopping: Bool) async throws -> ChatAdded {
        guard adding != nil else {
            if stopping { return .refused }
            return try await steer(message) ? .went : .refused
        }
        guard running, !refusing, adding != ChatTakes.none else { return .refused }
        asked.append((stopping ? "add! " : "add ") + message.text)
        adds += 1
        added.append(("added-\(adds)", message))
        return .waits(id: "added-\(adds)", stays: stays)
    }
    func takeBack(_ id: String) async -> Bool {
        guard adding == .kept, !clings, let place = added.firstIndex(where: { $0.id == id }) else { return false }
        asked.append("back " + added.remove(at: place).message.text)
        return true
    }
    /// It has begun with what waits and hasn't said so yet, as Claude Code behind a slow hook: nothing comes back.
    private var clings = false
    func cling() { clings = true }
    /// The model reads what waits.
    func read() {
        for one in added { continuation.yield(.user(id: one.id, one.message)) }
        added = []
    }
    /// It takes its time over a message that goes into the turn, and over going back.
    private var dawdling = false
    func dawdles(_ now: Bool = true) { dawdling = now }
    private func dawdled() async { while dawdling { try? await Task.sleep(for: .milliseconds(5)) } }
    /// It hears a Stop, and its turn ends only when the check says so, as a harness's that ends its agents first.
    private var slow = false
    func stopsLate(_ now: Bool = true) { slow = now }
    func interrupt() async {
        asked.append("interrupt")
        guard !slow else { return }
        continuation.yield(.turnEnded(.cancelled, usage: nil))
    }
    func respond(to approval: String, with option: ChatApproval.Option) async throws {
        asked.append("respond \(approval) \(option.rawValue)")
        continuation.yield(.approvalResolved(id: approval, .chosen(option)))
    }
    /// One of the harness's own choices, as an ACP agent's or Pi's: a refusal by its kind's name, else an allowing.
    func respond(to approval: String, choosing choice: String) async throws {
        if let option = ChatApproval.Option(rawValue: choice) { return try await respond(to: approval, with: option) }
        asked.append("choose \(approval) \(choice)")
        continuation.yield(.approvalResolved(id: approval, .chosen(choice.hasPrefix("reject") ? .deny : .once)))
    }
    func answer(_ question: String, with answers: [[String]]) async throws {
        asked.append("answer \(question)")
        continuation.yield(.questionResolved(id: question, .answered(answers)))
    }
    func answer(_ question: String, saying message: ChatUserMessage, with ticked: [[String]]) async throws -> Bool {
        guard !refusing else { throw ChatEngineError.notRunning }
        guard takesWords else { return false }
        asked.append("say \(question) [\(ticked.map { $0.joined(separator: ",") }.joined(separator: "|"))] \(message.text)")
        continuation.yield(.questionResolved(id: question, .said(with: ticked)))
        continuation.yield(.user(id: "answer:" + question, ChatUserMessage(text: message.text, answer: true)))
        return true
    }
    /// What it answers when it is asked what the conversation cost. Nil: it doesn't know the question.
    private var costs: String?
    func costs(_ words: String?) { costs = words }
    func cost() async throws -> String? {
        if costs != nil { asked.append("cost") }
        return costs
    }
    func setModel(_ model: String) async throws {
        asked.append("model \(model)")
        continuation.yield(.session(id: nil, model: model, permission: nil))
    }
    func setEffort(_ effort: String?) async throws {
        guard effort.map(levels.contains) ?? true else { throw ChatEngineError.unsupported("change the reasoning effort") }
        asked.append("effort \(effort ?? "of its own")")
        stands.withLock { if $0 != .init() { $0.now = effort ?? $0.own } }
    }
    /// The harness changes its effort by itself, or says it only now.
    func stand(_ standing: ChatEffort.Standing) {
        stands.withLock { $0 = standing }
        continuation.yield(.session(id: nil, model: nil, permission: nil))
    }
    private let restarting: ChatPermission?
    func startsAgain(for permission: ChatPermission) async -> Bool { permission == restarting && starts.last?.permission != permission }
    func setPermission(_ permission: ChatPermission) async throws {
        asked.append("permission \(permission.rawValue)")
        continuation.yield(.session(id: nil, model: nil, permission: permission))
    }
    func stop() async {
        asked.append("stop")
        running = false
        continuation.yield(.ended(error: nil))
        continuation.finish()
    }
    /// What the program would say by itself.
    func say(_ events: ChatEvent...) { for event in events { continuation.yield(event) } }

    // Going back, as each harness can (see ChatRewind.swift).
    nonisolated var rewinding: ChatRewinding { ChatRewinding.standard(harness) }
    func rewindPreview(before message: String) async throws -> ChatRewindPreview {
        asked.append("preview \(message)")
        return ChatRewindPreview(files: ["/Users/person/project/Cart.swift"], added: 3, removed: 1, possible: true)
    }
    func rewind(before message: String, turn: String, files: Bool) async throws {
        await dawdled()
        asked.append("rewind \(message) \(turn)" + (files ? " files" : ""))
    }
    /// Claude Code takes words with a refusal; the others' refusal is a refusal alone.
    func respond(to approval: String, with option: ChatApproval.Option, saying words: String) async throws -> Bool {
        guard !words.isEmpty, harness == "claude" else {
            try await respond(to: approval, with: option)
            return false
        }
        asked.append("respond \(approval) \(option.rawValue): \(words)")
        continuation.yield(.approvalResolved(id: approval, .chosen(option)))
        return true
    }
}

/// Everything a pipe's program says, as it comes, for the checks to wait on.
final class ChatPipeLog: Sendable {
    private let got = Mutex<[ChatPipe.Output]>([])
    init(_ pipe: ChatPipe) {
        Task.detached { [self] in
            for await output in pipe.output { got.withLock { $0.append(output) } }
        }
    }
    var all: [ChatPipe.Output] { got.withLock { $0 } }
    /// The JSON objects of the lines so far.
    var objects: [[String: Any]] { all.compactMap(ChatPipeLog.object) }
    var ended: Int32? {
        for output in all { if case .ended(let status) = output { return status } }
        return nil
    }
    /// What has come once `enough` holds of it, the program has ended, or `limit` has passed.
    func wait(_ limit: Duration = .seconds(10), until enough: @Sendable ([ChatPipe.Output]) -> Bool = { _ in false }) async -> [ChatPipe.Output] {
        let clock = ContinuousClock(), end = clock.now + limit
        while clock.now < end {
            let now = all
            if enough(now) || ended != nil { return now }
            try? await Task.sleep(for: .milliseconds(10))
        }
        return all
    }
    func wait(_ limit: Duration = .seconds(10), forKey key: String) async -> [String: Any]? {
        _ = await wait(limit) { $0.contains { ChatPipeLog.object($0)?[key] != nil } }
        return objects.first { $0[key] != nil }
    }
    static func object(_ output: ChatPipe.Output) -> [String: Any]? {
        guard case .line(let data) = output else { return nil }
        return (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
    }
}

extension Tests {
    static func chatModel(_ root: URL) async throws {
        chatStreaming()
        chatLongCode()
        chatToolCalls()
        chatStatus()
        chatDiffs()
        chatLines()
        chatLocal()
        try await chatTurnLoss()
        try await chatLocalAcp()
        try await chatEngine()
        try await chatPipes(root)
        try await chatLaunch(root)
        try await chatGate(root)
        try await chatUnderway()
        try await chatWays(root)
        try await chatSeconds(root)
        try await chatState(root)
        try await chatView(root)
    }

    private static func transcript() -> ChatTranscript {
        ChatTranscript(session: ChatSession(harness: "claude", folder: "/Users/person/project", model: large, permission: .ask))
    }

    // MARK: The reducer

    static func chatStreaming() {
        var chat = transcript()
        chat.apply(.turnStarted(id: "t1"))
        chat.apply(.user(id: "u1", ChatUserMessage(text: "Fix the build")))
        chat.apply(.textDelta(id: "m1:0", "The build "))
        chat.apply(.textDelta(id: "m1:0", "fails in"))
        check(chat.item("m1:0")?.content == .assistant(ChatText(text: "The build fails in", streaming: true))
              && chat.openTurn?.items.map(\.id) == ["u1", "m1:0"],
              "Pieces of the answer add to the open item, after the person's message")
        chat.apply(.text(id: "m1:0", "The build fails in `make`."))
        chat.apply(.textDelta(id: "m1:0", " late"))
        check(chat.item("m1:0")?.content == .assistant(ChatText(text: "The build fails in `make`.", streaming: false)),
              "The whole message replaces what the pieces added up to, and takes no more pieces")
        chat.apply(.user(id: "u1", ChatUserMessage(text: "Fix the build", attachments: [ChatAttachment(path: "/tmp/a.png", kind: .image)])))
        check(chat.openTurn?.items.count == 2 && chat.item("u1")?.content == .user(ChatUserMessage(text: "Fix the build",
              attachments: [ChatAttachment(path: "/tmp/a.png", kind: .image)])),
              "The person's message said back by the program replaces it, and is in the transcript once")

        chat.apply(.thinkingSummaryDelta(id: "r1", "Reading "))
        chat.apply(.thinkingSummaryDelta(id: "r1", "the Makefile"))
        chat.apply(.thinkingDelta(id: "r1", "The target is missing."))
        chat.apply(.thinking(id: "r1", text: "The target is missing. It moved.", summary: nil))
        check(chat.item("r1")?.content == .thinking(ChatThinking(text: "The target is missing. It moved.", summary: "Reading the Makefile", streaming: false)),
              "Thinking comes in pieces with its summary, and the whole of it keeps the summary it had")

        chat.apply(.textDelta(id: "m2:0", "Half an answ"))
        chat.apply(.messageStopped)
        chat.apply(.textDelta(id: "m2:0", "er"))
        check(chat.item("m2:0")?.content == .assistant(ChatText(text: "Half an answ", streaming: false)),
              "A message that stops ends the text that was still coming")

        chat.apply(.toolStarted(id: "call", name: "Bash", kind: .execute, title: "ls"))
        chat.apply(.textDelta(id: "call", "not a tool's text"))
        check(chat.item("call")?.content == .tool(ChatToolCall(name: "Bash", kind: .execute, title: "ls")),
              "An event that does not fit the item it names is passed over")

        chat.apply(.child(of: "task", .textDelta(id: "sub:0", "Looking")))
        chat.apply(.child(of: "task", .turnEnded(.endTurn, usage: nil)))
        chat.apply(.child(of: "task", .child(of: "inner", .text(id: "sub:1", "Deeper"))))
        check(chat.item("sub:0")?.parent == "task" && chat.item("sub:1")?.parent == "inner" && chat.openTurn?.id == "t1",
              "A subagent's items belong to the call that started it, and its end is not the turn's")

        chat.apply(.plan(id: "plan", [ChatTodo(text: "Read", status: .active), ChatTodo(text: "Fix", status: .pending)]))
        chat.apply(.plan(id: "plan", [ChatTodo(text: "Read", status: .done), ChatTodo(text: "Fix", status: .active)]))
        check(chat.plan == [ChatTodo(text: "Read", status: .done), ChatTodo(text: "Fix", status: .active)]
              && chat.openTurn?.items.filter({ $0.id == "plan" }).count == 1,
              "A plan said again replaces the one before")

        let usage = ChatUsage(input: 1200, cachedInput: 30000, output: 400, context: 31600, window: 262144, cost: nil)
        chat.apply(.turnEnded(.maxTokens, usage: usage))
        check(chat.turns.last?.stop == .maxTokens && chat.turns.last?.usage == usage && chat.usage == usage && chat.openTurn == nil,
              "A turn ends with its stop's reason and its usage")

        chat.apply(.notice(id: nil, ChatNote(level: .warning, text: "Context almost full")))
        check(chat.turns.count == 1 && chat.turns[0].items.last.map({ $0.id.hasPrefix("note-") }) == true && chat.session.status == .idle,
              "A note between turns goes with the turn before and begins none")
        chat.apply(.textDelta(id: "m3:0", "Again"))
        check(chat.turns.count == 2 && chat.openTurn?.id == "turn-2" && chat.session.status == .working,
              "An answer with no turn open begins one of its own")
        chat.apply(.turnStarted(id: "t1"))
        check(chat.turns.count == 3 && chat.turns[1].stop == .endTurn && chat.turns[1].items.first?.content == .assistant(ChatText(text: "Again", streaming: false))
              && chat.openTurn?.id == "t1-2",
              "A turn that begins while one is open ends that one, and a turn's id stays its own")

        var early = transcript()
        early.apply(.notice(id: "hello", ChatNote(level: .info, text: "Resumed")))
        check(early.turns.count == 1 && early.openTurn == nil && early.session.status == .starting,
              "A note before anything else is kept without beginning a turn")
    }

    static func chatToolCalls() {
        var chat = transcript()
        chat.apply(.session(id: "s", model: nil, permission: nil))
        chat.apply(.turnStarted(id: "t"))
        chat.apply(.toolStarted(id: "a", name: "Bash", kind: .execute, title: ""))
        chat.apply(.toolInputDelta(id: "a", #"{"command":"#))
        chat.apply(.toolInputDelta(id: "a", #""npm test"}"#))
        chat.apply(.toolInput(id: "a", nil))
        guard case .tool(let whole)? = chat.item("a")?.content else { check(false, "The call is a tool call"); return }
        check(whole.inputState == .whole && whole.arguments?["command"] as? String == "npm test" && whole.status == .pending,
              "A tool call's input comes in pieces and is whole once it ends")
        chat.apply(.toolUpdated(id: "a", ChatToolUpdate(title: "npm test", status: .running)))
        chat.apply(.toolOutputDelta(id: "a", "> test\n"))
        chat.apply(.toolOutputDelta(id: "a", "1 failed\n"))
        chat.apply(.toolFinished(id: "a", output: nil, failed: true))
        guard case .tool(let failed)? = chat.item("a")?.content else { return }
        check(failed.title == "npm test" && failed.output == "> test\n1 failed\n" && failed.status == .failed,
              "Its output comes in pieces, and its result says that it failed")

        chat.apply(.toolStarted(id: "b", name: "Edit", kind: .edit, title: "src/app.ts"))
        chat.apply(.toolInputDelta(id: "b", #"{"file_path":"/Users/person/project/src/app.ts","old_str"#))
        chat.apply(.toolStarted(id: "c", name: "Read", kind: .read, title: "README.md"))
        chat.apply(.toolInput(id: "c", "not JSON at all"))
        chat.apply(.toolInput(id: "d", #"{"pattern":"TODO"}"#))
        chat.apply(.messageStopped)
        let states = ["b", "c", "d"].map { id -> ChatToolCall.Input? in
            if case .tool(let call)? = chat.item(id)?.content { return call.inputState }
            return nil
        }
        check(states == [.incomplete, .incomplete, .whole],
              "Input that the stream cut off, and input that is not JSON, make incomplete calls, and a call nobody announced is still one")
        chat.apply(.toolInput(id: "b", #"{"file_path":"/Users/person/project/src/app.ts","old_string":"a","new_string":"b"}"#))
        if case .tool(let fixed)? = chat.item("b")?.content {
            check(fixed.inputState == .whole && fixed.arguments?["new_string"] as? String == "b",
                  "The whole input the program sends after the pieces is the one that counts")
        }
        chat.apply(.toolOutputDelta(id: "e", "output of a call that was never announced"))
        chat.apply(.turnEnded(.cancelled, usage: nil))
        let ends = ["b", "c", "e", "a"].map { id -> ChatToolCall.Status? in
            if case .tool(let call)? = chat.item(id)?.content { return call.status }
            return nil
        }
        check(ends == [.cancelled, .cancelled, .cancelled, .failed], "A stopped turn cancels the calls that had not finished")
        chat.apply(.toolFinished(id: "e", output: "late", failed: false))
        if case .tool(let late)? = chat.item("e")?.content {
            check(late.status == .done && late.output == "late" && chat.openTurn == nil, "A result that comes after its turn still finds its call")
        }

        // Output that keeps coming is cut once in a while, at characters, and keeps its start and its newest part.
        var call = ChatToolCall(name: "Bash", kind: .execute, title: "yes")
        let piece = String(repeating: "č", count: 20_000) + "\n"
        for index in 0 ..< 160 { call.append(output: index == 0 ? "first " + piece : piece) }
        call.append(output: "the end")
        let bytes = call.output.utf8.count
        check(call.outputCut && bytes <= ChatToolCall.outputLimit * 3 / 2 && bytes >= ChatToolCall.outputLimit / 2
              && call.output.hasPrefix("first čč") && call.output.hasSuffix("č\nthe end") && call.output.contains(ChatToolCall.cut)
              && !call.output.contains("\u{FFFD}") && call.output.components(separatedBy: ChatToolCall.cut).count == 2,
              "A long output keeps its start and its end, cut once, and no character is broken")
    }

    static func chatStatus() {
        var chat = transcript()
        var seen = [chat.session.status]
        chat.apply(.session(id: "abc", model: medium, permission: .acceptEdits))
        seen.append(chat.session.status)
        check(chat.session.id == "abc" && chat.session.model == medium && chat.session.permission == .acceptEdits,
              "The program's word about itself sets the session's id, model and mode")
        chat.apply(.turnStarted(id: "t"))
        seen.append(chat.session.status)
        chat.apply(.approval(id: "p1", ChatApproval(tool: "call", kind: .execute, summary: "Run npm test", options: [.once, .session, .always, .deny])))
        chat.apply(.question(id: "q1", ChatQuestion(parts: [ChatQuestion.Part(header: "Port", text: "Which port?",
                                                                            choices: [.init(label: "3000"), .init(label: "8080")])])))
        seen.append(chat.session.status)
        chat.apply(.approvalResolved(id: "p1", .chosen(.session)))
        seen.append(chat.session.status)
        chat.apply(.questionResolved(id: "q1", .answered([["8080"]])))
        seen.append(chat.session.status)
        chat.apply(.notice(id: "retry", ChatNote(level: .warning, text: "Overloaded", retry: .init(attempt: 1, attempts: 10, delay: 2))))
        seen.append(chat.session.status)
        chat.apply(.textDelta(id: "m", "Back"))
        seen.append(chat.session.status)
        chat.apply(.approval(id: "p2", ChatApproval(tool: nil, kind: .edit, summary: "Edit README.md")))
        seen.append(chat.session.status)
        chat.apply(.approvalResolved(id: "p1", .chosen(.deny)))
        check(chat.pendingApproval?.id == "p2" && chat.item("p1")?.content == .approval(ChatApproval(tool: "call", kind: .execute, summary: "Run npm test",
              options: [.once, .session, .always, .deny], resolution: .chosen(.session))),
              "An approval is answered once, and the next one is the one that waits")
        chat.apply(.turnEnded(.cancelled, usage: nil))
        seen.append(chat.session.status)
        check(seen == [.starting, .idle, .working, .waitingApproval, .waitingQuestion, .working, .retrying, .working, .waitingApproval, .idle],
              "The status follows the session: starting, idle, working, waiting for an approval or a question, retrying")
        check(chat.item("p2")?.content == .approval(ChatApproval(tool: nil, kind: .edit, summary: "Edit README.md", resolution: .cancelled))
              && chat.pendingApproval == nil, "A stop resolves the approvals nobody answered as cancelled")

        chat.apply(.turnStarted(id: "u"))
        chat.apply(.question(id: "q2", ChatQuestion(parts: [ChatQuestion.Part(text: "Go on?")])))
        chat.apply(.compaction(id: "c", ChatCompaction(automatic: true, before: 180_000, done: false)))
        chat.apply(.ended(error: "Claude Code stopped (exit code 1)"))
        check(chat.session.status == .ended(error: "Claude Code stopped (exit code 1)") && chat.turns.last?.stop == .error("Claude Code stopped (exit code 1)")
              && chat.item("q2")?.content == .question(ChatQuestion(parts: [ChatQuestion.Part(text: "Go on?")], resolution: .cancelled))
              && chat.item("c")?.content == .compaction(ChatCompaction(automatic: true, before: 180_000, done: true)),
              "A program that goes ends its turn in its error, and resolves what waited")
        let ended = chat
        chat.apply(.textDelta(id: "after", "nothing"))
        chat.apply(.session(id: "other", model: nil, permission: nil))
        check(chat == ended, "Nothing changes a chat whose program has gone")
    }

    // MARK: Diffs

    static func chatDiffs() {
        let edit = DiffModel.replacing("let a = 1\nlet b = 2\nlet c = 3\n", with: "let a = 1\nlet b = 20\nlet c = 3\n", path: "src/x.swift")
        check(edit.hunks.count == 1 && edit.hunks[0].lines.map(\.kind) == [.context, .removed, .added, .context]
              && edit.hunks[0].lines[2].text == "let b = 20" && edit.added == 1 && edit.removed == 1 && !edit.numbered
              && edit.hunks[0].oldStart == 1 && edit.hunks[0].oldCount == 3 && edit.hunks[0].newCount == 3,
              "An edit's old and new text make a hunk of what changed, with the lines around it")
        let placed = DiffModel.replacing("b", with: "c", path: "x", line: 40)
        check(placed.numbered && placed.hunks.first?.oldStart == 40 && placed.hunks.first?.newStart == 40, "An edit whose line is known is numbered from there")
        let long = (1 ... 20).map { "line \($0)" }
        func changed(_ lines: Set<Int>) -> String { long.enumerated().map { lines.contains($0.offset + 1) ? "LINE \($0.offset + 1)" : $0.element }.joined(separator: "\n") }
        let apart = DiffModel.replacing(long.joined(separator: "\n"), with: changed([2, 18]), path: "x")
        let near = DiffModel.replacing(long.joined(separator: "\n"), with: changed([2, 7]), path: "x")
        check(apart.hunks.count == 2 && apart.hunks[1].oldStart == 15 && apart.hunks[1].lines.count == 7 && near.hunks.count == 1,
              "Changes far apart have hunks of their own, and changes close together share one")
        let smallest = DiffModel.compare(["a", "b", "c", "d"], ["a", "c", "d", "e"])
        check(smallest.map(\.kind) == [.context, .removed, .context, .context, .added], "The smallest change is found")
        let written = DiffModel.writing("one\ntwo\n", path: "new.txt")
        check(written.created && written.added == 2 && written.hunks.first?.oldStart == 0 && written.hunks.first?.newStart == 1,
              "A file written whole is new, all its lines added")
        check(DiffModel.replacing("same\n", with: "same\n", path: "x").hunks.isEmpty, "An edit that changes nothing has no hunks")

        let unified = """
        diff --git a/src/app.ts b/src/app.ts
        index 3b18e51..a9c1f2d 100644
        --- a/src/app.ts
        +++ b/src/app.ts
        @@ -1,3 +1,3 @@ export function main() {
         import x from "x"
        --- a comment that starts with dashes
        +++ another one
         keep
        @@ -10 +10,2 @@
        -old
        +new
        +more
        \\ No newline at end of file
        diff --git a/notes/new file.md b/notes/new file.md
        new file mode 100644
        --- /dev/null
        +++ b/notes/new file.md
        @@ -0,0 +1,2 @@
        +# Notes
        +
        diff --git a/old.txt b/moved.txt
        similarity index 100%
        rename from old.txt
        rename to moved.txt
        diff --git a/logo.png b/logo.png
        Binary files a/logo.png and b/logo.png differ
        diff --git a/gone.txt b/gone.txt
        deleted file mode 100644
        --- a/gone.txt
        +++ /dev/null
        @@ -1 +0,0 @@
        -bye
        """
        let files = DiffModel.parse(unified)
        check(files.map(\.path) == ["src/app.ts", "notes/new file.md", "moved.txt", "logo.png", "gone.txt"]
              && files[0].hunks.count == 2 && files[0].hunks[0].lines.map(\.kind) == [.context, .removed, .added, .context]
              && files[0].hunks[0].lines[1].text == "-- a comment that starts with dashes"
              && files[0].hunks[1].oldStart == 10 && files[0].hunks[1].lines.count == 3 && files[0].added == 3 && files[0].removed == 2
              && files[1].created && files[1].added == 2 && files[1].hunks[0].lines[1].text == ""
              && files[2].oldPath == "old.txt" && files[2].hunks.isEmpty && files[3].binary && files[4].deleted && files[4].removed == 1
              && files[0].oldPath == nil,
              "A unified diff gives each file its hunks, and a line inside a hunk is never taken for a header")
        let bare = DiffModel.parse("@@ -1,2 +1,2 @@\n a\n-b\n+c\n", path: "src/b.rs")
        check(bare.count == 1 && bare[0].path == "src/b.rs" && bare[0].added == 1, "Hunks without a header are the named file's")
        check(DiffModel.parse("not a diff\n@@ nonsense @@\n+++").allSatisfy({ $0.hunks.isEmpty })
              && DiffModel.parse("@@ -1,3 +1,3 @@\n a\n-b").first?.removed == 1, "Text that is no diff, or a cut one, gives what could be read of it")
        check(DiffModel.parse("--- a.txt\t2026-12-20 10:00\n+++ a.txt\t2026-12-20 10:01\n@@ -1 +1 @@\n-x\n+y\n").first?.path == "a.txt",
              "diff -u's own headers name the file without their dates")
    }

    // MARK: Lines

    static func chatLines() {
        var lines = ChatLines()
        let first = lines.feed(Data(#"{"a":"#.utf8)), second = lines.feed(Data("1}\r\n\n{\"b\"".utf8)), third = lines.feed(Data(":2}\n".utf8))
        check(first.isEmpty && second == [.line(Data(#"{"a":1}"#.utf8))] && third == [.line(Data(#"{"b":2}"#.utf8))],
              "A line that comes in pieces is whole once its break comes, without a carriage return, and empty lines are passed over")
        let text = #"{"t":"Črna mapa čšž 🙂"}"# + "\n"
        var split = ChatLines(), pieces: [ChatLines.Piece] = []
        for byte in Data(text.utf8) { pieces += split.feed(Data([byte])) }
        check(pieces.count == 1 && pieces.first.map { if case .line(let data) = $0 { String(decoding: data, as: UTF8.self) + "\n" == text } else { false } } == true,
              "A character that a read cuts in two is whole in its line")
        var big = ChatLines(), got: [ChatLines.Piece] = []
        let long = Data(repeating: UInt8(ascii: "x"), count: 5_000_000) + Data([0x0A]) + Data("{}".utf8)
        for start in stride(from: 0, to: long.count, by: 65536) { got += big.feed(long[start ..< min(start + 65536, long.count)]) }
        got += big.finish()
        check(got.count == 2 && got[0] == .line(Data(repeating: UInt8(ascii: "x"), count: 5_000_000)) && got[1] == .line(Data("{}".utf8)),
              "A very long line is kept whole, and a last line without its break is not lost")
        var small = ChatLines(limit: 1000)
        var cut = small.feed(Data(repeating: 0x61, count: 600))
        cut += small.feed(Data(repeating: 0x61, count: 600))
        cut += small.feed(Data(repeating: 0x61, count: 300) + Data("\nok\n".utf8) + Data(repeating: 0x62, count: 2000) + Data("\n".utf8))
        cut += small.feed(Data(repeating: 0x63, count: 1500))
        cut += small.finish()
        check(cut == [.overlong(1500), .line(Data("ok".utf8)), .overlong(2000), .overlong(1500)],
              "A line past the limit is passed over with its length, and the next one is read as usual")
        check(ChatLines.frame(Data("{}".utf8)) == Data("{}\n".utf8) && ChatLines.frame(Data("{\n}".utf8)) == nil && ChatLines.frame(Data()) == nil,
              "A message goes out as a line of its own, and one with a break of its own does not go")
    }

    // MARK: The engine's commands

    static func chatEngine() async throws {
        let engine = FakeChatEngine()
        let listening = Task { () -> ChatTranscript in
            var chat = ChatTranscript(session: ChatSession(harness: engine.harness, folder: "/p", model: large, permission: .ask))
            for await event in engine.events { chat.apply(event) }
            return chat
        }
        do { try await engine.send(ChatUserMessage(text: "too early")); check(false, "A message to an engine that has not started is refused") }
        catch { check(error as? ChatEngineError == .notRunning, "A message to an engine that has not started is refused") }
        try await engine.start(ChatStart(folder: "/p", model: large, permission: .ask, resume: nil))
        try await engine.send(ChatUserMessage(text: "Run the tests"))
        await engine.say(.toolStarted(id: "call", name: "Bash", kind: .execute, title: "npm test"),
                         .approval(id: "ask", ChatApproval(tool: "call", kind: .execute, summary: "Run npm test")))
        try await engine.respond(to: "ask", with: .once)
        try await engine.setModel(medium)
        try await engine.setPermission(.plan)
        await engine.interrupt()
        await engine.stop()
        let chat = await listening.value
        check(await engine.asked == ["start \(large)", "send Run the tests", "respond ask once", "model \(medium)", "permission plan", "interrupt", "stop"]
              && chat.session.status == .ended(error: nil) && chat.session.model == medium && chat.session.permission == .plan
              && chat.turns.first?.stop == .cancelled
              && chat.item("ask")?.content == .approval(ChatApproval(tool: "call", kind: .execute, summary: "Run npm test", resolution: .chosen(.once)))
              && chat.item("user-1")?.content == .user(ChatUserMessage(text: "Run the tests")),
              "An engine's events, from its commands, add up to the chat in the transcript")
    }

    // MARK: The program on pipes

    static func chatPipes(_ root: URL) async throws {
        let folder = root.appendingPathComponent("chat-pipes")
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        let base = ["PATH=/usr/bin:/bin", "HOME=\(folder.path)", "LANG=en_US.UTF-8"]
        func script(_ name: String, _ body: String) throws -> String {
            let url = folder.appendingPathComponent(name)
            try ("#!/bin/sh\n" + body + "\n").write(to: url, atomically: true, encoding: .utf8)
            return url.path
        }
        func real(_ path: String) -> String? { realpath(path, nil).map { defer { free($0) }; return String(cString: $0) } }

        // Lines both ways through cat, the longest and the oddest included.
        let echo = try ChatPipe.start(["/bin/cat"], environment: base, directory: folder.path)
        let echoed = ChatPipeLog(echo)
        let huge = String(repeating: "ž", count: 1_500_000)
        check(echo.send(json: ["type": "user", "text": "Črna mapa 🙂"]) && echo.send(json: ["big": huge]) && echo.send(Data(#"{"n":3}"#.utf8))
              && !echo.send(Data("{\n}".utf8)) && !echo.send(json: "not an object"),
              "Messages go out as lines, and one that would make two lines does not")
        _ = await echoed.wait { $0.count >= 3 }
        let back = echoed.objects
        check(back.count == 3 && back[0]["text"] as? String == "Črna mapa 🙂" && (back[1]["big"] as? String)?.count == 1_500_000
              && back[2]["n"] as? Int == 3, "What goes in comes back whole and in order, a line of three megabytes too")
        check(getsid(echo.pid) == echo.pid && getpgid(echo.pid) == echo.pid && echo.leader?.pid == echo.pid,
              "The program leads a session and a process group of its own, as a terminal's shell does")
        echo.closeInput()
        _ = await echoed.wait()
        check(echoed.ended == 0 && echoed.all.last == .ended(0) && !echo.send(Data("{}".utf8)) && echo.status == 0,
              "Closing the input ends a program that reads to its end, and its end comes last")

        // Where it starts, what it gets, and what it says on standard error. A character cut in two by the writer.
        let place = try script("place.sh", """
            open=""; fd=3; while [ $fd -le 40 ]; do [ -e /dev/fd/$fd ] && open="$open $fd"; fd=$((fd + 1)); done
            printf '{"dir":"%s","mark":"%s","open":"%s"}\\n' "$(pwd -P)" "$CHAT_MARK" "$open"
            echo 'something went wrong' >&2
            printf '\\033[?1000l\\033[?1006l\\033[?7h\\033[?12l\\033[?25h\\033[K\\n' >&2
            printf '\\033[38;5;209m\\342\\200\\272\\033[0m \\033[1m\\033[39mopencode-app\\033[0m starts\\n' >&2
            printf '{"t":"\\304'; sleep 0.2; printf '\\215"}\\n'
            """)
        let placed = try ChatPipe.start(["/bin/sh", place], environment: base + ["CHAT_MARK=Črna"], directory: folder.path)
        let said = ChatPipeLog(placed)
        _ = await said.wait()
        let facts = said.objects.first ?? [:]
        check(facts["dir"] as? String == real(folder.path) && facts["mark"] as? String == "Črna" && said.objects.last?["t"] as? String == "č"
              && said.all.contains(.errorLine("something went wrong")) && said.ended == 0 && facts["open"] as? String == "",
              "It starts in its folder with its environment, nothing else of the app's open, and says its errors apart")
        let errorLines = said.all.compactMap { if case .errorLine(let text) = $0 { text } else { nil } }
        check(errorLines == ["something went wrong", "› opencode-app starts"],
              "Its errors come as plain text: the launcher's colours and modes go, and a line of nothing else with them (QA round 6, S6): \(errorLines)")
        check(TerminalText.output("\u{1B}]0;title\u{07}a\u{202E}b\u{1B}(Bc\td") == "abc d" && TerminalText.output(String(repeating: "x", count: 600)).count == 500,
              "A title, a direction mark and a character set go too; a tab is a space; a long line is cut")

        // Ctrl+C: SIGINT to the program's group, which a harness takes as the end of its turn.
        let caught = try script("interrupt.sh", """
            trap 'echo "{\\"interrupted\\":true}"; exit 0' INT
            echo '{"ready":true}'
            while :; do sleep 0.05; done
            """)
        let stopping = try ChatPipe.start(["/bin/sh", caught], environment: base, directory: folder.path)
        let interrupted = ChatPipeLog(stopping)
        _ = await interrupted.wait(forKey: "ready")
        check(stopping.interrupt(), "An interrupt is sent while the program runs")
        _ = await interrupted.wait()
        check(interrupted.objects.contains { $0["interrupted"] as? Bool == true } && interrupted.ended == 0 && !stopping.interrupt(),
              "The program gets SIGINT as from Ctrl+C, and after its end nothing more is sent")

        // The end of a closed terminal: SIGHUP, and SIGKILL for what does not go, its children too.
        let polite = try ChatPipe.start(["/bin/sh", "-c", "echo '{\"ready\":true}'; while :; do sleep 0.05; done"], environment: base, directory: folder.path)
        let politeLog = ChatPipeLog(polite)
        _ = await politeLog.wait(forKey: "ready")
        let leftPolite = await polite.stop(grace: .milliseconds(600))
        _ = await politeLog.wait()
        check(leftPolite.isEmpty && politeLog.ended == 128 + SIGHUP, "Stopping asks first with SIGHUP, as closing a terminal does")
        let stubborn = try script("stubborn.sh", """
            trap '' HUP TERM INT
            ( trap '' HUP TERM INT; while :; do sleep 0.05; done ) &
            echo "{\\"child\\":$!}"
            while :; do sleep 0.05; done
            """)
        let mule = try ChatPipe.start(["/bin/sh", stubborn], environment: base, directory: folder.path)
        let muleLog = ChatPipeLog(mule)
        let child = await muleLog.wait(forKey: "child")?["child"] as? Int
        let childEntry = child.flatMap { ProcessTree.entry(pid_t($0)) }
        let clock = ContinuousClock(), began = clock.now
        let leftMule = await mule.stop(grace: .milliseconds(600))
        let took = clock.now - began
        _ = await muleLog.wait()
        check(childEntry != nil && leftMule.isEmpty && muleLog.ended == 128 + SIGKILL && took >= .milliseconds(600)
              && childEntry.map(ProcessTree.alive) == false,
              "What ignores SIGHUP and SIGTERM is killed after the grace, and so is what it started")

        // What a program leaves behind when it ends goes when the chat is stopped, and holds up nothing meanwhile.
        let leaving = try script("leave.sh", """
            sleep 30 &
            echo "{\\"child\\":$!}"
            """)
        let leaver = try ChatPipe.start(["/bin/sh", leaving], environment: base, directory: folder.path)
        let leaverLog = ChatPipeLog(leaver)
        let started = clock.now
        _ = await leaverLog.wait()
        let orphan = (leaverLog.objects.first?["child"] as? Int).flatMap { ProcessTree.entry(pid_t($0)) }
        check(leaverLog.ended == 0 && clock.now - started < .seconds(ChatPipe.drain + 3) && orphan.map(ProcessTree.alive) == true,
              "A program whose child still holds its output still ends, once the output has had its time")
        _ = await leaver.stop(grace: .milliseconds(600))
        check(orphan.map(ProcessTree.alive) == false, "What it left in its session is ended when the chat stops")

        // A program that is gone takes no more, and the app is not hurt by writing to it.
        let gone = try ChatPipe.start(["/usr/bin/true"], environment: base, directory: folder.path)
        let goneLog = ChatPipeLog(gone)
        _ = await goneLog.wait()
        for _ in 0 ..< 3 { gone.send(Data(String(repeating: "x", count: 200_000).utf8)) }
        try await Task.sleep(for: .milliseconds(100))
        check(goneLog.ended == 0 && !gone.send(Data("{}".utf8)), "Writing to a program that has gone closes its input, and nothing breaks")
        _ = await gone.stop()

        do { _ = try ChatPipe.start(["/nowhere/harness"], environment: base, directory: folder.path); check(false, "A program that is not there does not start") }
        catch { check(error as? ChatPipe.Fault == .spawn("/nowhere/harness", ENOENT), "A program that is not there does not start, and says so") }
        do { _ = try ChatPipe.start(["cat"], environment: base, directory: folder.path); check(false, "Only a program by its full path starts") }
        catch { check(error is ChatPipe.Fault, "Only a program by its full path starts") }

        // A terminal's program is being forked, which passes on every descriptor that is not close-on-exec: the pipes
        // are made once it has been, and none of their ends goes to the terminal's program.
        final class Forking: Sendable { let state = Mutex(false) }
        let forking = Forking()
        Thread { ChatPipe.forking { forking.state.withLock { $0 = true }; Thread.sleep(forTimeInterval: 0.3) } }.start()
        while !forking.state.withLock({ $0 }) { try await Task.sleep(for: .milliseconds(2)) }
        let asked = clock.now
        let after = try ChatPipe.start(["/usr/bin/true"], environment: base, directory: folder.path)
        check(clock.now - asked >= .milliseconds(200), "A chat's pipes are not made while a terminal's program is being forked")
        _ = await ChatPipeLog(after).wait()
        _ = await after.stop()
    }

    // MARK: The launch, as a chat in the window starts

    static func chatLaunch(_ root: URL) async throws {
        let folder = root.appendingPathComponent("chat-launch")
        let project = folder.appendingPathComponent("Črna mapa")
        try fm.createDirectory(at: project, withIntermediateDirectories: true)
        // A stand-in for the launcher script: it says what it was given, and then is the harness, an echo.
        let script = folder.appendingPathComponent("Shellstar.command")
        try """
            #!/bin/sh
            printf '\\nshellstar-ready %s\\n' "$SHELLSTAR_PIPE_READY"
            printf '{"embedded":"%s","words":"%s","args":"%s"}\\n' "$SHELLSTAR_EMBEDDED" "$(printf '%s' "$SHELLSTAR_PIPE_WORDS" | tr '\\n' ',')" "$*"
            exec /bin/cat
            """.write(to: script, atomically: true, encoding: .utf8)
        try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: script.path)
        var setup = ChatSetup()
        setup.script = { script.path }
        setup.shell = ChatShell(path: "/bin/sh", flags: [])
        setup.environment = ["HOME": folder.path, "PATH": "/usr/bin:/bin", "SHELLSTAR_PIPE_WORDS": "from another chat"]
        setup.browser = { nil }
        setup.hooks = { nil }
        setup.network = { nil }
        let window = try ChatLaunch.make(mode: .new, path: project.path, model: large, setup: setup)
        let words = ["-p", "--input-format", "stream-json", "--output-format", "stream-json"]
        let piped = try window.piped(words)
        check(!window.environment.contains { $0.hasPrefix("SHELLSTAR_PIPE_WORDS=") } && window.environment.contains("SHELLSTAR_EMBEDDED=1"),
              "A chat in the window does not inherit another chat's pipe words")
        check(piped.executable == window.executable && piped.arguments == window.arguments && piped.start == window.start
              && piped.directory == window.directory && piped.environment.contains("SHELLSTAR_EMBEDDED=pipes")
              && piped.environment.contains("SHELLSTAR_PIPE_WORDS=" + words.joined(separator: "\n"))
              && Set(piped.environment.filter { !$0.hasPrefix("SHELLSTAR_EMBEDDED=") && !$0.hasPrefix("SHELLSTAR_PIPE_") })
                == Set(window.environment.filter { !$0.hasPrefix("SHELLSTAR_EMBEDDED=") }),
              "A chat on pipes starts as one in the window, and tells the script so with the harness's words")
        let refusals: [() throws -> ChatLaunch] = [
            { try window.piped([]) }, { try window.piped(["-p", "two\nwords"]) },
            { try ChatLaunch(executable: "/bin/sh", arguments: [], environment: ["HOME=/"], directory: "/", start: "/").piped(words) },
        ]
        check(refusals.allSatisfy { (try? $0()) == nil }, "No words, a word with a line break, and a run that is not a chat are refused")

        let pipe = try ChatPipe.start(piped)
        let log = ChatPipeLog(pipe)
        let told = await log.wait(forKey: "embedded")
        check(told?["embedded"] as? String == "pipes" && told?["words"] as? String == words.joined(separator: ",")
              && told?["args"] as? String == "--native new \(project.path) \(large) claude",
              "The shell starts the launcher script with the chat's words, and the script is told of the pipes")
        pipe.send(json: ["type": "user"])
        let answered = await log.wait(forKey: "type")
        check(answered?["type"] as? String == "user", "The harness the script became reads and writes the pipes")
        let left = await pipe.stop(grace: .milliseconds(600))
        _ = await log.wait()
        // The harness reads its input to the end and may go by itself before SIGHUP reaches it.
        check(left.isEmpty && [0, 128 + SIGHUP].contains(log.ended) && pipe.leader.map(ProcessTree.alive) == false,
              "Ending it closes its input and ends it as a chat in the window ends")

        // The launcher script's own part: on pipes the harness gets them, and the script writes beside them, not on them.
        let driver = """
            eval "$(sed -n '/^pipe_words() {/,/^}/p; /^ask_yn() {/,/^}/p; /^embedded_chat() {/,/^}/p; /^embedded_tool() {/,/^}/p' Shellstar.command)"
            network_proxy() { :; }; record_run() { :; }; stand_in() { :; }; clear_of_project() { :; }; engine_only() { :; }
            PIPED=1; NET_UNFENCED=0; NET_FENCE=(); RUN_OUT=""
            SHELLSTAR_PIPE_WORDS=$'--input-format\\nstream-json'
            pipe_words
            ask_yn "Start it now?" y >/dev/null; asked=$?
            printf '{"asked":%s,"left":"%s"}\\n' "$asked" "${SHELLSTAR_PIPE_WORDS-unset}"
            LAUNCHER=(/bin/sh -c 'open=""; for fd in 3 4; do [ -e /dev/fd/$fd ] && open="$open$fd"; done
                printf "{\\"open\\":\\"%s\\",\\"words\\":\\"%s\\",\\"dir\\":\\"%s\\"}\\n" "$open" "$*" "$(pwd -P)"; exec cat' tool)
            exec 3<&0 4>&1 </dev/null >&2
            echo 'the script says this'
            embedded_chat "$1" "${PIPE_WORDS[@]}"
            """
        let real = try ChatPipe.start(["/bin/bash", "-c", driver, "driver", project.path],
                                      environment: ["PATH=/usr/bin:/bin", "HOME=\(folder.path)"], directory: fm.currentDirectoryPath)
        let realLog = ChatPipeLog(real)
        let tool = await realLog.wait(forKey: "open")
        let asked = realLog.objects.first { $0["asked"] != nil }
        real.send(json: ["echo": true])
        let echoed = await realLog.wait(forKey: "echo")
        real.closeInput()
        _ = await realLog.wait()
        check(asked?["asked"] as? Int == 1 && asked?["left"] as? String == "unset"
              && tool?["open"] as? String == "" && tool?["words"] as? String == "--input-format stream-json"
              && (tool?["dir"] as? String).map { $0.hasSuffix("/Črna mapa") } == true && echoed != nil
              && realLog.all.contains(.errorLine("the script says this")) && realLog.ended == 0,
              "The launcher script on pipes asks nothing, gives the harness the pipes and its words alone, and says its own on standard error")
    }
}
