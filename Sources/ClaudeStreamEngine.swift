import Foundation
import Synchronization

// Claude Code in the Chat view. The launcher script starts it as it starts a terminal chat, `omlx-cli launch claude
// --model X -- …` with `--resume <id>` for a chat that goes on, only on pipes and with the stream-json options first
// after "--" (see `ChatLaunch.piped(_:)`). Claude Code then says what it does in lines of JSON (ClaudeStreamMessage),
// which the engine folds with ClaudeStreamAssembler and passes on as ChatEvents, and the person's messages, answers and
// requests go back as lines of the app's (ClaudeStreamInput).
//
// How the app's commands go on the wire:
// - send: a `user` line with the text (a line for each element pointed at in the browser first), the pictures in
//   base64 and other files as @-mentions, and an id of the app's,
//   which Claude Code's echo (`--replay-user-messages`) carries back, so that the message is shown once.
// - respond: the answer to Claude Code's `can_use_tool` request (`--permission-prompt-tool stdio`, as the Agent SDKs
//   ask for it). Once allows the call with its input; for this session and always send the request's own suggestions
//   back as `updatedPermissions`, with the session or the project's local settings as where they go; deny refuses it.
// - answer: AskUserQuestion asks through the same request, and is answered by allowing it with `answers` in its input, or
//   with `response`, the person's own reply in place of its choices.
// - interrupt: the `interrupt` control request. Ctrl+C to the program's group when that cannot be written, is refused,
//   or has no answer within `grace`.
// - setModel and setPermission: the `set_model` and `set_permission_mode` control requests, which wait for the answer.
// - contextUsage: the `get_context_usage` control request, Claude Code's own count of what fills the context.
// - stop: the program ends as a closed chat's does, and whatever waited for it is cancelled.

/// What `ClaudeStreamEngine` speaks with: Claude Code on its pipes (see `ChatPipe`), or in the checks a script that
/// plays recorded lines and keeps what the engine writes.
struct ClaudeStreamLink: Sendable {
    /// What the program says, until `ChatPipe.Output.ended`, which comes last.
    var output: AsyncStream<ChatPipe.Output>
    /// Writes one message, which has no line break of its own, as a line. False once the program takes no more.
    var send: @Sendable (Data) -> Bool
    /// Ctrl+C to the program's process group. False once the program has ended.
    var interrupt: @Sendable () -> Bool
    /// Ends the program and what it started, as closing a chat does.
    var stop: @Sendable () async -> Void
    /// Returns once the program holds its pipes: the person's shell files run first (see `ChatPipe.ready`).
    var ready: @Sendable () async throws -> Void = {}
}

extension ClaudeStreamLink {
    init(_ pipe: ChatPipe) {
        self.init(output: pipe.output, send: { pipe.send($0) }, interrupt: { pipe.interrupt() }, stop: { _ = await pipe.stop() },
                  ready: { try await pipe.ready() })
    }
}

/// Claude Code driven with stream-json for a chat in the Chat view.
///
/// Turns follow the person's messages: one begins when a message is sent while none runs, or when Claude Code starts
/// on something by itself, and it ends with Claude Code's `result`. Items keep Claude Code's ids where it has them: a
/// tool call's, a reply's with the block's index (`msg_…#1`), a request's for an approval or a question, and the app's
/// own id for a message of the person's. TodoWrite and the task tools are shown as the plan (`ClaudeStreamTasks`) and
/// AskUserQuestion as a question, not as tool calls. Lines that are not JSON, such as what the person's shell files print, are passed over, and standard error is
/// shown only when the program ends in an error.
actor ClaudeStreamEngine: ChatEngine {
    /// The tools and the MCP servers it said it has, as one number (see `PickerState.contextSetup`).
    nonisolated var toolset: Int? { tools.withLock { $0 } }
    private nonisolated let tools = Mutex<Int?>(nil)
    nonisolated let harness = "claude"
    nonisolated let events: AsyncStream<ChatEvent>
    private let continuation: AsyncStream<ChatEvent>.Continuation
    private let connect: @Sendable (ChatStart, [String]) throws -> ClaudeStreamLink
    /// How long a request of the app's waits for Claude Code's answer.
    private let patience: Duration
    /// How long an interrupt waits for its answer before the turn is stopped with Ctrl+C.
    private let grace: Duration
    /// A word of this engine's own in the ids it makes, so that they do not meet another run's in one transcript.
    private let tag = String(UUID().uuidString.prefix(8)).lowercased()

    private var link: ClaudeStreamLink?
    private var reader: Task<Void, Never>?
    private var begun: ChatStart?
    /// The program has gone, or the chat was stopped before it started.
    private var over = false
    private var stopping = false
    private var session: String?
    private var model: String?
    /// The folder Claude Code says it works in, which titles are said within.
    private var cwd: String?

    private var assembler = ClaudeStreamAssembler()
    private var requestIDs = ClaudeStreamRequestIDs()
    /// The app's requests that wait for Claude Code's answer, by their ids.
    private var controls: [String: Control] = [:]
    /// The models `initialize` named, with the efforts each takes.
    private var models: [ClaudeStreamModel] = []
    /// The efforts of the model the chat uses, which `efforts` says outside the actor.
    private let levels = Mutex<[String]>([])
    /// What Claude Code says of its effort, for `effortStanding`, and the level the chat asked for.
    private let stands = Mutex(ChatEffort.Standing(returns: true))
    private var askedEffort: String?
    /// Whether ultracode is on, for `ultracode`. Nil until Claude Code has said that it has it.
    private let ultra = Mutex<Bool?>(nil)
    /// A command of the person's that may change the effort or ultracode is under way.
    private var retold = false
    /// How often the effort was asked about: only the last answer counts.
    private var effortAsks = 0
    /// The commands `initialize` listed, and the skills and command names the last `system/init` said.
    private var listed: [ClaudeStreamJSON] = []
    private var skillNames: [String] = [], slashNames: [String] = []
    /// The commands as the chat has them, which `commands` says outside the actor.
    private let offered = Mutex<[ChatCommand]>([])
    private enum Control {
        case initialize
        case interrupt(turn: String?)
        case reply(CheckedContinuation<ClaudeStreamJSON?, any Error>)
    }
    /// Claude Code's requests that wait for the person, by their ids.
    private var asked: [String: Asked] = [:] { didSet { if asked.count != oldValue.count { tellAgents() } } }
    private struct Asked {
        /// Claude Code's id for the request, which the answer goes to: the same as the id it is asked under, unless it was
        /// asked again in a later turn.
        var request: String
        var permission: ClaudeStreamPermission
        var parent: String?
        var question: Bool
        var options: [ChatApproval.Option]
    }
    /// Every tool call so far, by its id.
    private var calls: [String: Call] = [:]
    private struct Call {
        var name: String
        var parent: String?
        /// Shown as the plan or as a question, and not as a tool call.
        var hidden: Bool
        var title: String
        /// Its input has been passed on whole.
        var whole = false
        /// Claude Code has asked the person about it.
        var asked = false
        var finished = false
        /// TodoWrite's list, which is the plan once Claude Code has taken it.
        var todos: [ChatTodo]?
        /// A task tool's input, which its result applies to the task list.
        var input: ClaudeStreamJSON?
    }
    /// How much of each streaming text, thinking and tool input has been passed on, in bytes.
    private var passed: [String: Int] = [:]
    /// What this Claude Code can do, as `system/init` lists it: what to check instead of its version.
    private var abilities: Set<String> = []
    /// The person's messages that Claude Code has not echoed yet.
    private var sent: [(uuid: String, text: String)] = []
    /// Where the reply that streams puts its blocks' ids.
    private var reply = ""
    private var replies = 0
    /// How many blocks of each complete message have come, by the message's id.
    private var blocks: [String: Int] = [:]
    /// Claude Code's task list, as its task tools have said it in this run.
    private var tasks = ClaudeStreamTasks()

    /// The open turn's id.
    private var turn: String?
    /// The subagents and workflows that work on in the background. A turn is over only when its reply is and none of them is
    /// left: they are the turn's work, they change files, and the engine is busy with them.
    private var crew = ClaudeCrew()
    /// The turn's reply is over and its agents were at work then: how it ended, and what it took so far.
    private var held: (stop: ChatTurn.Stop, usage: ChatUsage)?
    /// Nothing but the agents works for the turn: the main conversation says nothing and has been asked nothing.
    private var rests = false
    /// Claude Code said last that it is idle.
    private var idles = false
    /// The line of the agents stands.
    private var crewTold = false
    private var lulls = 0
    private var turns = 0
    /// The app asked to stop the turn, or Claude Code said it was stopped.
    private var interrupted = false
    /// Ctrl+C was sent.
    private var signalled = false
    /// Claude Code's own message for a request that failed, kept to say why the turn ended.
    private var failure: String?
    /// The note of the request that is tried again, while nothing else has come.
    private var retrying: String?
    private var compacting: String?
    private var compactions = 0
    /// The person asked for the compaction with /compact.
    private var compactingByHand = false
    /// What the session had cost at the last result, as Claude Code says it.
    private var costSoFar: Double?
    /// What the conversation took of the context window at its last request, and the window.
    private var context: Int?
    private var window: Int?
    /// The last lines of standard error.
    private var complaints: [String] = []

    /// `connect` starts the program with the words for Claude Code (see `words(_:)`). `patience` is how long a request
    /// of the app's waits for its answer, and `grace` how long an interrupt waits before Ctrl+C.
    init(patience: Duration = .seconds(15), grace: Duration = .seconds(5),
         connect: @escaping @Sendable (_ start: ChatStart, _ words: [String]) throws -> ClaudeStreamLink) {
        (events, continuation) = AsyncStream.makeStream(of: ChatEvent.self)
        self.connect = connect
        self.patience = patience
        self.grace = grace
    }

    /// Claude Code on pipes, started as a terminal chat is: `launch` makes the chat's launch, as `launch(_:engine:…)`
    /// does with the app's engine, switches and setup.
    init(launch: @escaping @Sendable (ChatStart) throws -> ChatLaunch) {
        self.init { start, words in ClaudeStreamLink(try ChatPipe.start(try launch(start).piped(words, adding: ClaudeStreamEngine.environment))) }
    }
    /// Makes Claude Code keep a copy of the files it changes at each message of the person's, which `rewind_files`
    /// brings back (see `rewind`). Claude Code's SDKs turn it on with `enableFileCheckpointing`.
    static let checkpoints = "CLAUDE_CODE_ENABLE_SDK_FILE_CHECKPOINTING"

    /// Claude Code's own variables for a chat in the Chat view: its task list, and the copies of files that going back
    /// to an earlier message puts back. 2.1.353 has no TodoWrite with `-p`, and with this it has TaskCreate, TaskUpdate,
    /// TaskList and TaskGet, whose list is the plan (see `ClaudeStreamTasks`).
    static let environment = ["CLAUDE_CODE_ENABLE_TODO_TOOLS": "1", checkpoints: "true", states: "1"]
    /// Makes Claude Code say when it has nothing left to do (`session_state_changed`): the end of a turn whose agents were
    /// stopped has no `result`.
    static let states = "CLAUDE_CODE_EMIT_SESSION_STATE_EVENTS"

    /// The words that make Claude Code speak stream-json on its pipes and ask the app for permissions, with the
    /// chat's permission mode, which `-p` does not keep for a chat it resumes. A new conversation the app has an id for
    /// takes it (`--session-id`): Claude Code 2.1.353 begins one under it, and writes its transcript with the first
    /// message, after which `--resume` goes on with it.
    static func words(_ start: ChatStart) -> [String] {
        let mode = ClaudeStreamPermissionMode(start.permission)
        var words = ["-p", "--input-format", "stream-json", "--output-format", "stream-json", "--verbose",
                     "--include-partial-messages", "--replay-user-messages", "--permission-prompt-tool", "stdio",
                     "--permission-mode", mode.rawValue]
        // Claude Code takes the mode that never asks only when it is allowed to.
        if mode == .bypassPermissions { words.append("--allow-dangerously-skip-permissions") }
        if let effort = start.effort, !effort.isEmpty { words += ["--effort", effort] }
        // One word for each rule: a rule may hold blanks and commas (`Bash(npm run test:*)`).
        if start.trusted { words += ClaudeSettings.allowed(project: start.folder).map { "--allowedTools=" + $0 } }
        if start.resume == nil, let id = start.named, UUID(uuidString: id) != nil { words += ["--session-id", id] }
        return words
    }

    /// The launch of a chat of Claude Code's, made as a terminal chat's is: a new conversation, or the one
    /// `start.resume` names, which the launcher script opens with `--resume` and the id after the pipe words.
    static func launch(_ start: ChatStart, engine: (any Engine)? = nil, switches: NetSwitches = NetSwitches(),
                       fence: Fence.Word = .unsaid, setup: ChatSetup = ChatSetup()) throws -> ChatLaunch {
        try ChatLaunch.make(mode: start.resume == nil ? .new : .resume, path: start.folder, model: start.model, tool: "claude",
                            session: start.resume, engine: engine, switches: switches, fence: fence, setup: setup)
    }

    // MARK: Commands

    func start(_ start: ChatStart) async throws {
        guard !over else { throw ChatEngineError.notRunning }
        guard link == nil else { throw ChatEngineError.unsupported("start a chat that runs already") }
        let made = try connect(start, Self.words(start))
        begun = start
        askedEffort = start.effort.flatMap { $0.isEmpty ? nil : $0 }
        link = made
        do { try await made.ready() } catch {
            finish(error: stopping ? nil : (error as? LocalizedError)?.errorDescription ?? error.localizedDescription)
            await made.stop()
            throw error
        }
        reader = Task {
            for await output in made.output { take(output) }
            if !over { end(stopping ? 0 : -1) }
        }
        // The SDKs' first request, before any message: Claude Code answers with its commands and models.
        let id = requestIDs.next()
        controls[id] = .initialize
        if !write(.control(requestID: id, .initialize)) { controls[id] = nil }
        // Before the first message, which may come at once. A conversation gone on with has it off, whatever it was before.
        if let ultracode = start.ultracode { _ = write(.control(requestID: requestIDs.next(), .ultracode(ultracode))) }
        listens(id, for: patience * 8)
    }

    /// Who waits for the answer to the first request.
    private var greeting: CheckedContinuation<Void, any Error>?
    /// Claude Code reads a message that it was given before it is up as well, but nobody can have that one back: not with Stop, and a quit in
    /// that moment lost it. So the chat waits for its first answer.
    func greeted() async throws {
        guard !over, !stopping else { throw ChatEngineError.notRunning }
        guard session == nil, controls.values.contains(where: { if case .initialize = $0 { true } else { false } }) else { return }
        try await withCheckedThrowingContinuation { greeting = $0 }
    }
    private func greets(_ outcome: Result<Void, any Error> = .success(())) {
        greeting?.resume(with: outcome)
        greeting = nil
    }
    /// The first request's answer was none that the app can go on with.
    private func lost(_ loss: ChatUnread.Loss) {
        if greeting != nil { greets(.failure(ChatEngineError.unread(loss))) } else { say(.unfollowed(loss)) }
    }
    /// The first request has had no answer, while the program runs. One that has begun its session all the same is there.
    private func silent(_ id: String, after patience: Duration) {
        guard case .initialize? = controls[id], running, !stopping, session == nil else { return }
        // The person's hooks for a session's start come before the answer, and may install packages for minutes. That is no silence, and once
        // they are through it has its time again.
        if !hooks.isEmpty { return listens(id, for: patience) }
        if let hooked, case let left = patience - (ContinuousClock.now - hooked), left > .zero { return listens(id, for: left, of: patience) }
        lost(.silent)
    }
    private func listens(_ id: String, for time: Duration, of patience: Duration? = nil) {
        Task {
            try? await Task.sleep(for: time)
            silent(id, after: patience ?? time)
        }
    }
    /// The hooks that run, by their ids, and when the last one ended.
    private var hooks: Set<String> = []
    private var hooked: ContinuousClock.Instant?

    func send(_ message: ChatUserMessage) async throws {
        let uuid = try put(message)
        open(uuid)
        item(.user(id: uuid, message))
    }
    /// Writes the message for Claude Code, under an id of its own, by which it says it back.
    private func put(_ message: ChatUserMessage) throws -> String {
        guard running else { throw ChatEngineError.notRunning }
        var words = "", images: [ClaudeStreamImage] = [], files: [String] = []
        for part in message.parts {
            switch part {
            case .text(let text): words = text
            case .image(let path): if let image = try Self.picture(at: path) { images.append(image) } else { files.append(path) }
            case .file(let path): files.append(path)
            }
        }
        let text = Self.prompt(words, mentioning: files)
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || !images.isEmpty else {
            throw ChatEngineError.refused("A message needs words or something attached.")
        }
        let uuid = UUID().uuidString.lowercased()
        guard write(.user(ClaudeStreamPrompt(text: text, images: images, sessionID: session, uuid: uuid))) else {
            throw ChatEngineError.notRunning
        }
        sent.append((uuid, text))
        if text.trimmingCharacters(in: .whitespaces).hasPrefix("/compact") { compactingByHand = true }
        if text.trimmingCharacters(in: .whitespaces).hasPrefix("/effort") { retold = true }
        return uuid
    }

    /// The messages given for the turn that runs which Claude Code hasn't said back: it does that as the model reads them.
    private var added: [String: ChatUserMessage] = [:]
    /// The ones that the person's Stop took back in the turn that is open.
    private var withdrawn: [String] = []

    /// The same as `steer`, but the message comes into the chat as the model reads it. A turn that ends before that is followed by one
    /// that begins with it. A Claude Code whose interrupt doesn't give back what it hasn't read has it at once, as before.
    func add(_ message: ChatUserMessage, stopping now: Bool) async throws -> ChatAdded {
        // Behind an interrupt it would be the next turn, which begins as this one stops.
        guard !now, !interrupted else { return .refused }
        guard abilities.contains("interrupt_cancel_queued_v1"), !rests else { return try await steer(message) ? .went : .refused }
        guard running, turn != nil else { return .refused }
        let uuid = try put(message)
        added[uuid] = message
        return .waits(id: uuid, stays: true)
    }
    /// `cancel_async_message`: whether it was still waiting there.
    func takeBack(_ id: String) async -> Bool {
        guard added[id] != nil, running else { return false }
        let answer = try? await request(.other("cancel_async_message", ["message_uuid": .string(id)]))
        guard answer?["cancelled"]?.bool == true else { return false }
        added[id] = nil
        sent.removeAll { $0.uuid == id }
        return true
    }

    /// Claude Code takes a message while a turn runs: it goes into the turn with the next tool result ("The user sent a
    /// new message while you were working"), or, when the turn has no tool call left, as the turn right after it.
    /// Seen with Claude Code 2.1.353 in stream-json.
    func steer(_ message: ChatUserMessage) async throws -> Bool {
        guard running, turn != nil else { return false }
        try await send(message)
        return true
    }

    func interrupt() async {
        guard running, let turn else { return }
        // What waits for the person now will not be answered: Claude Code is told so, and the turn ends.
        for (id, ask) in asked {
            _ = write(.permission(requestID: ask.request, ask.permission.deny(ClaudeStreamTools.stopped, interrupt: true)))
            say(ask.question ? .questionResolved(id: id, .cancelled) : .approvalResolved(id: id, .cancelled))
        }
        asked = [:]
        interrupted = true
        let id = requestIDs.next()
        controls[id] = .interrupt(turn: turn)
        // Stop is for all the person sent: a message put into the turn that Claude Code has not read yet would else be
        // the next turn, which starts as this one stops.
        guard write(.control(requestID: id, .interrupt(cancelQueued: abilities.contains("interrupt_cancel_queued_v1")))) else {
            controls[id] = nil
            signal()
            return
        }
        let grace = grace
        Task {
            try? await Task.sleep(for: grace)
            if overdue(id) { return }
            // Nothing but agents, and they have not gone with it: each is ended by itself, and the person's Stop is a stop.
            if self.turn == turn, interrupted, rests {
                for task in crew.all { _ = write(.control(requestID: requestIDs.next(), .other("stop_task", ["task_id": .string(task)]))) }
                return leave()
            }
            if self.turn == turn, interrupted, idles { return over(turn) }
            // Claude Code said yes, and the turn has some time to end: a tool that cleans up after itself, a hook.
            try? await Task.sleep(for: grace * 2)
            if self.turn == turn, interrupted, !signalled { signal() }
        }
    }

    /// Stop beside a subagent or a workflow: that one alone ends (`stop_task`), and the turn goes on without it. One that works on all the
    /// same is told of.
    func end(command id: String) async -> Bool {
        guard let task = crew.atWork(id) else { return true }
        _ = try? await request(.other("stop_task", ["task_id": .string(task)]))
        let clock = ContinuousClock(), limit = clock.now + min(grace, .seconds(5))
        while running, crew.atWork(task) != nil, clock.now < limit { try? await Task.sleep(for: .milliseconds(20)) }
        guard running, crew.atWork(task) != nil, !interrupted else { return true }
        let what = ChatAgentWords.brief(crew.agents[task].map { $0.task.isEmpty ? calls[$0.call]?.title ?? "" : $0.task } ?? "")
        say(.notice(id: nil, ChatNote(level: .warning, text: "Claude Code did not stop this agent, and it still works: \(what). Stop ends all of them.")))
        return false
    }

    func respond(to approval: String, with option: ChatApproval.Option) async throws {
        try await respond(to: approval, with: option, saying: "")
    }

    /// A plan's answers set the mode the work goes on in, as Claude Code's own do: accepting edits, or asking before
    /// them; keep planning refuses ExitPlanMode with what the person wrote, and the model plans on. Other refusals
    /// pass the person's words on as the reason.
    @discardableResult
    func respond(to approval: String, with option: ChatApproval.Option, saying words: String) async throws -> Bool {
        guard running else { throw ChatEngineError.notRunning }
        guard let ask = asked[approval], !ask.question else { throw ChatEngineError.unknown(approval) }
        guard ask.options.contains(option) else { throw ChatEngineError.unsupported("remember this approval") }
        let planning = ask.permission.toolName == ClaudeStreamTools.planning
        let answer: ClaudeStreamPermissionAnswer = switch option {
        case .once where planning: ask.permission.allow(remember: [ClaudeStreamTools.mode(.ask)])
        case .session where planning, .always where planning: ask.permission.allow(remember: [ClaudeStreamTools.mode(.acceptEdits)])
        case .deny where planning: ask.permission.deny(ClaudeStreamTools.keepPlanning(words, planless: ClaudeStreamTools.planless(ask.permission)))
        case .once: ask.permission.allow()
        case .session: ask.permission.allow(remember: ClaudeStreamTools.remembered(ask.permission.suggestions, always: false))
        case .always: ask.permission.allow(remember: ClaudeStreamTools.remembered(ask.permission.suggestions, always: true))
        case .deny: ask.permission.deny(words)
        }
        guard write(.permission(requestID: ask.request, answer)) else { throw ChatEngineError.notRunning }
        asked[approval] = nil
        say(.approvalResolved(id: approval, .chosen(option)))
        if option != .deny, let tool = ask.permission.toolUseID, let call = calls[tool], !call.hidden, !call.finished {
            item(.toolUpdated(id: tool, ChatToolUpdate(status: .running)), parent: call.parent)
        }
        answered()
        // A refusal takes its words as its reason; an allowance has none.
        return option == .deny
    }

    /// Claude Code goes back to before a message of the person's (`rewind_conversation`), and, with `files`, puts the
    /// files it changed since back as they were then (`rewind_files`, from the copies `checkpoints` makes it keep).
    nonisolated var rewinding: ChatRewinding { [.conversation, .files] }

    func rewindPreview(before message: String) async throws -> ChatRewindPreview {
        do {
            let answer = try await request(.rewindFiles(message, dryRun: true))
            return ClaudeStreamTools.preview(answer)
        } catch ChatEngineError.notRunning {
            throw ChatEngineError.notRunning
        } catch {
            // No copy for that message: one from before the copies were kept, or a chat Claude Code began without them.
            return ChatRewindPreview()
        }
    }

    func rewind(before message: String, turn: String, files: Bool) async throws {
        // The files go back first, from the copies kept at that message, which the conversation's going back may take
        // away with it (the Edit preview asked whether they can). Should the conversation then not go back, the person
        // is told that the files did.
        if files {
            // Copying many files back can take longer than any other request.
            let answer = try await request(.rewindFiles(message, dryRun: false), patience: patience * 8,
                                           silence: "Claude Code did not say whether the files went back. Look at them before you go on.")
            guard answer?["canRewind"]?.bool != false else {
                throw ChatEngineError.refused(answer?["error"]?.string ?? "Claude Code kept no copy of the files from then.")
            }
        }
        let answer: ClaudeStreamJSON?
        do { answer = try await request(.rewindConversation(message)) } catch {
            guard files else { throw error }
            throw ChatEngineError.refused(Self.halfway((error as? LocalizedError)?.errorDescription ?? error.localizedDescription))
        }
        guard answer?["rewound"]?.bool == true else {
            let said = answer?["error"]?.string ?? "Claude Code did not go back to that message."
            throw ChatEngineError.refused(files ? Self.halfway(said) : said)
        }
    }
    /// What went wrong when the files went back and the conversation did not: the person is told both.
    static func halfway(_ said: String) -> String {
        "The files went back as they were before that message, but the conversation did not: " + said
    }

    func answer(_ question: String, with answers: [[String]]) async throws {
        guard running else { throw ChatEngineError.notRunning }
        guard let ask = asked[question], ask.question else { throw ChatEngineError.unknown(question) }
        var chosen: [String: [String]] = [:]
        for (part, answer) in zip(ask.permission.questions, answers) { chosen[part.question] = answer }
        guard write(.permission(requestID: ask.request, ask.permission.answer(chosen))) else { throw ChatEngineError.notRunning }
        asked[question] = nil
        say(.questionResolved(id: question, .answered(answers)))
        answered()
    }

    /// The person's own words are the question's `response`. Files have no place in it: a message with some goes into the
    /// turn as a message does (`steer`), before the answer, which only names it, and the model reads both at once.
    func answer(_ question: String, saying message: ChatUserMessage, with ticked: [[String]]) async throws -> Bool {
        guard running else { throw ChatEngineError.notRunning }
        guard let ask = asked[question], ask.question else { throw ChatEngineError.unknown(question) }
        let beside = !message.attachments.isEmpty
        if beside { try await send(message) }
        let words = beside ? ClaudeStreamPermission.beside : message.text
        guard write(.permission(requestID: ask.request, ask.permission.reply(words, with: ticked))) else { throw ChatEngineError.notRunning }
        asked[question] = nil
        say(.questionResolved(id: question, .said(with: ticked)))
        if !beside { say(.user(id: "answer:" + question, ChatUserMessage(text: message.text, answer: true))) }
        answered()
        return true
    }

    func setModel(_ model: String) async throws {
        _ = try await request(.setModel(model))
        self.model = model
        offer(model)
        // Another model has a level of its own.
        stands.withLock { $0 = ChatEffort.Standing(now: askedEffort, returns: true) }
        say(.session(id: nil, model: model, permission: nil))
        learnEffort()
    }

    /// The efforts `initialize` says the model takes: Claude Code's levels, low to max, for its own models and for any
    /// other name, a local model's too, whose server is then sent `output_config.effort` and may do with it what it
    /// will. None until Claude Code has answered `initialize`, and none for a model it says takes no effort.
    nonisolated var efforts: [String] { levels.withLock { $0 } }

    nonisolated var effortStanding: ChatEffort.Standing { stands.withLock { $0 } }

    nonisolated var ultracode: Bool? { ultra.withLock { $0 } }
    func setUltracode(_ on: Bool) async throws {
        guard ultracode != nil else { throw ChatEngineError.unsupported("use Ultracode with this model") }
        _ = try await request(.ultracode(on))
        ultra.withLock { $0 = on }
        learnEffort()
    }
    /// What `applied` says of ultracode: nil where it is not to be had, and of a Claude Code before 2.1.284, which had it as a
    /// level of its own.
    private static func ultracode(_ applied: ClaudeStreamJSON?) -> Bool? {
        applied?["ultracodeAvailable"]?.bool == true ? applied?["ultracode"]?.bool ?? false : nil
    }

    /// From the next request to the model on (the `apply_flag_settings` request, which `--effort` is at the start).
    func setEffort(_ effort: String?) async throws {
        if let effort, !efforts.contains(effort) { throw ChatEngineError.unsupported("think at “\(effort)” with this model") }
        // A level alone turns ultracode off, however it was turned on: Claude Code is asked, since `/effort ultracode` typed
        // in the chat and a settings file turn it on too.
        let applied = try? await request(.settings, patience: min(patience, .seconds(3)))?["applied"]
        _ = try await request(.effort(effort, ultracode: Self.ultracode(applied) == true))
        askedEffort = effort
        stands.withLock { $0.now = effort ?? $0.own }
        learnEffort()
    }

    /// Asks Claude Code which effort the next request goes with: its own until the chat asked for one, by its settings and
    /// the model. A Claude Code that doesn't know the question says nothing, and the menu has a Default then.
    /// `typed`: after the person's own `/effort`, whose level is not Claude Code's own.
    private func learnEffort(typed: Bool = false) {
        effortAsks += 1
        let asked = askedEffort, ask = effortAsks
        Task {
            guard let applied = try? await request(.settings)?["applied"], ask == effortAsks else { return }
            let level = applied["effort"]?.string.flatMap { ChatHistory.plain($0) ? $0 : nil }
            let news = stands.withLock { stands in
                let before = stands
                stands.now = level
                if asked == nil, !typed { stands.own = level }
                return stands != before
            }
            let turned = Self.ultracode(applied), switched = ultra.withLock { ultra in
                defer { ultra = turned }
                return ultra != turned
            }
            if news || switched { say(.session(id: nil, model: nil, permission: nil)) }
        }
    }

    /// Makes `efforts` the model's, as `initialize` named it.
    private func offer(_ model: String?) {
        let found = ClaudeStreamModel.find(model ?? "", in: models)
        levels.withLock { $0 = found.map { $0.supportsEffort ? $0.levels : [] } ?? [] }
    }

    /// Claude Code takes the mode that never asks only when it was started with
    /// `--allow-dangerously-skip-permissions`, which the app gives a chat that begins in that mode and no other (see
    /// `words(_:)`): to every chat, it would leave the mode one request away in chats that are to ask.
    func startsAgain(for permission: ChatPermission) -> Bool {
        running && ClaudeStreamPermissionMode(permission) == .bypassPermissions
            && begun.map { ClaudeStreamPermissionMode($0.permission) != .bypassPermissions } ?? false
    }

    func setPermission(_ permission: ChatPermission) async throws {
        let mode = ClaudeStreamPermissionMode(permission)
        _ = try await request(.setPermissionMode(mode))
        say(.session(id: nil, model: nil, permission: mode.permission))
    }

    /// Claude Code's commands, as `initialize` and the last `system/init` said them (see `ChatCommand.claude`).
    nonisolated var commands: [ChatCommand] { offered.withLock { $0 } }

    /// Says the commands again when they have changed.
    private func offerCommands() {
        let now = ChatCommand.claude(listed, skills: skillNames, named: slashNames)
        guard offered.withLock({ $0 }) != now else { return }
        offered.withLock { $0 = now }
        say(.commands(now))
    }

    /// One of Claude Code's other requests, by its subtype, for the Chat view's panels: `get_settings`, `mcp_status`,
    /// `mcp_reconnect`, `mcp_toggle`, `rename_session`. Its answer, or an error with Claude Code's words.
    func control(_ subtype: String, _ fields: [String: ClaudeStreamJSON] = [:]) async throws -> ClaudeStreamJSON? {
        try await request(.other(subtype, fields))
    }

    /// What /usage says, which Claude Code would answer only after the turn (the `get_session_cost` request).
    func cost() async throws -> String? {
        try await request(.other("get_session_cost"), patience: min(patience, .seconds(3)))?["text"]?.string
    }

    /// What fills the context window now, by Claude Code's own count, part by part (the `get_context_usage` request).
    func contextUsage() async throws -> ClaudeStreamContextUsage {
        guard let usage = ClaudeStreamContextUsage(try await request(.contextUsage)) else {
            throw ChatEngineError.refused("Claude Code did not say what fills the context.")
        }
        return usage
    }

    func stop() async {
        stopping = true
        for case .reply(let waiter) in controls.values { waiter.resume(throwing: ChatEngineError.notRunning) }
        controls = [:]
        guard let link else {
            if !over {
                over = true
                say(.ended(error: nil))
                continuation.finish()
            }
            return
        }
        await link.stop()
        await reader?.value
    }

    // MARK: Writing

    private var running: Bool { link != nil && !over && !stopping }

    private func write(_ input: ClaudeStreamInput) -> Bool {
        guard let link, !over else { return false }
        return link.send(Data(input.json.text.utf8))
    }

    /// Sends a request of the app's and waits for Claude Code's answer, which is what the request returns, for `patience`
    /// at most: `silence` is what is said when none came.
    private func request(_ control: ClaudeStreamControl, patience: Duration? = nil,
                         silence: String = "Claude Code did not answer.") async throws -> ClaudeStreamJSON? {
        guard running else { throw ChatEngineError.notRunning }
        // Asked while the shell is still at its files: the wait for Claude Code's answer begins after them.
        try await link?.ready()
        let id = requestIDs.next(), patience = patience ?? self.patience
        return try await withCheckedThrowingContinuation { waiter in
            controls[id] = .reply(waiter)
            guard write(.control(requestID: id, control)) else {
                controls[id] = nil
                waiter.resume(throwing: ChatEngineError.notRunning)
                return
            }
            Task {
                try? await Task.sleep(for: patience)
                expire(id, silence)
            }
        }
    }

    private func expire(_ id: String, _ silence: String) {
        guard case .reply(let waiter)? = controls[id] else { return }
        controls[id] = nil
        waiter.resume(throwing: ChatEngineError.refused(silence))
    }

    /// An interrupt that has had no answer: Ctrl+C stops the turn, if it still runs. False when it was answered.
    private func overdue(_ id: String) -> Bool {
        guard case .interrupt(let stopped)? = controls[id] else { return false }
        controls[id] = nil
        if turn != nil, turn == stopped { signal() }
        return true
    }

    /// The messages an interrupt took back before Claude Code read them. The person reads that they did not arrive: the
    /// transcript has them as sent.
    private func takenBack(_ answer: ClaudeStreamJSON?) {
        for entry in answer?["cancelled"]?.array ?? [] {
            guard let uuid = entry.string ?? entry["uuid"]?.string, let index = sent.firstIndex(where: { $0.uuid == uuid }) else { continue }
            let message = sent.remove(at: index)
            // It waits in the composer, which has it back with the turn's end. A turn that ended by itself as the person pressed Stop
            // left it to Claude Code, which has it no more.
            if added.removeValue(forKey: uuid) != nil {
                if turn == nil { say(.unsaid(id: uuid, kept: true, why: nil)) } else { withdrawn.append(uuid) }
                continue
            }
            if message.uuid == turn {
                // It would have begun this turn, which now has no result to end it.
                asked = [:]
                turn = nil
                say(.turnEnded(.cancelled, usage: nil))
            } else {
                say(.notice(id: nil, ChatNote(level: .info, text: "Stopped before Claude Code read “\(TerminalText.plain(message.text, limit: 120))”. Send it again if you still want it.")))
            }
        }
    }

    private func signal() {
        guard let link, !over else { return }
        if link.interrupt() { signalled = true }
    }

    // MARK: Saying

    private func say(_ event: ChatEvent, parent: String? = nil) {
        continuation.yield(parent.map { .child(of: $0, event) } ?? event)
        if case .session = event { greets() }
    }

    /// Something of the turn's: it begins one when none is open. A failure that was kept is a note of its own once the
    /// turn goes on after it, and a note of a request that is tried again stays the newest only until something else comes.
    private func item(_ event: ChatEvent, parent: String? = nil, retry: Bool = false) {
        if turn == nil, let parent {
            guard strays(event) else { return late(event, parent) }
            open()
            // No result comes for it: it ends as a turn does whose reply is over.
            held = (.endTurn, ChatUsage(context: context, window: window))
            rests = true
            if !crew.isEmpty { tellCrew() }
        }
        open()
        if !retry { retrying = nil }
        if let held = failure {
            failure = nil
            say(.notice(id: nil, ChatNote(level: .error, text: held)))
        }
        say(event, parent: parent)
    }

    /// Whether what an agent says while no turn is open begins one: what it asks, which waits for the person, and all else
    /// while it is at work. One that was stopped has its last lines come after the turn's end.
    private func strays(_ event: ChatEvent) -> Bool {
        switch event {
        case .approval, .question: true
        default: !crew.isEmpty
        }
    }
    /// The last lines of an agent whose turn is over: only how a call came out that is there goes into it.
    private func late(_ event: ChatEvent, _ parent: String) {
        switch event {
        case .toolFinished(let id, _, failed: false) where calls[id] != nil: say(event, parent: parent)
        default: break
        }
    }

    /// Begins a turn, unless one is open.
    private func open(_ id: String? = nil) {
        guard turn == nil else { return }
        turns += 1
        let id = id ?? "\(tag)-turn-\(turns)"
        turn = id
        interrupted = false
        signalled = false
        held = nil
        rests = false
        crewTold = false
        crew.begin()
        say(.turnStarted(id: id))
    }

    // MARK: Reading

    private func take(_ output: ChatPipe.Output) {
        guard !over else { return }
        switch output {
        case .line(let data):
            guard let message = ClaudeStreamMessage.decode(line: data) else { return }
            take(message)
        case .overlong(let length):
            say(.notice(id: nil, ChatNote(level: .warning, text: "Claude Code sent a line of \(length / (1 << 20)) MB, too long to read. It was passed over.")))
        case .errorLine(let text):
            if let note = ChatLaunch.leftOut(text, harness: "claude") { say(.notice(id: nil, note)); return }
            let line = ClaudeStreamTools.plain(text)
            guard !line.isEmpty else { return }
            complaints.append(line)
            if complaints.count > 20 { complaints.removeFirst(complaints.count - 20) }
        case .ended(let status):
            end(status)
        }
    }

    private func take(_ message: ClaudeStreamMessage) {
        for name in message.unread { say(.unread(name)) }
        for change in assembler.take(message) { take(change) }
        switch message {
        case .initialized(let start):
            wake()
            session = start.sessionID.isEmpty ? session : start.sessionID
            abilities = Set(start.capabilities)
            model = start.model.isEmpty ? model : start.model
            if !models.isEmpty { offer(model) }
            cwd = start.cwd.isEmpty ? cwd : start.cwd
            say(.session(id: session, model: model, permission: start.permissionMode?.permission))
            skillNames = start.skills
            slashNames = start.slashCommands
            let has = (start.tools.sorted() + start.mcpServers.map { $0.name + " " + $0.status }.sorted()).hashValue
            tools.withLock { $0 = has }
            offerCommands()
        case .retry(let retry):
            open()
            let id = retrying ?? "\(tag)-retry-\(turns)-\(retry.attempt)"
            item(.notice(id: id, ClaudeStreamTools.note(retry)), retry: true)
            retrying = id
        case .compaction(let compaction):
            let id = compacting ?? nextCompaction()
            compacting = nil
            item(.compaction(id: id, ChatCompaction(automatic: compaction.trigger.map { $0 != "manual" } ?? !compactingByHand,
                                                    before: compaction.tokensBefore, done: true)))
            compactingByHand = false
            // The context is what the compact left. The compact's own result counts no tokens, so the figure from
            // before would otherwise stand until the next reply. Unknown when Claude Code does not say it.
            context = compaction.tokensAfter
            if let context { say(.usage(ChatUsage(context: context, window: window))) }
        case .status(let status):
            if status.status == "compacting", compacting == nil {
                let id = nextCompaction()
                compacting = id
                item(.compaction(id: id, ChatCompaction(automatic: !compactingByHand, before: nil, done: false)))
            }
            if let mode = status.permissionMode { say(.session(id: nil, model: nil, permission: mode.permission)) }
        case .user(let user):
            take(user)
        case .result(let result):
            finish(result)
        case .controlRequest(let request):
            take(request)
        case .controlResponse(let response):
            take(response)
        case .controlCancel(let id):
            guard let id = asked.first(where: { $0.value.request == id })?.key, let ask = asked.removeValue(forKey: id) else { return }
            say(ask.question ? .questionResolved(id: id, .cancelled) : .approvalResolved(id: id, .cancelled))
            answered()
        case .unknown("tool_progress", let raw):
            // A tool that takes a while says that it still runs.
            if let id = raw["tool_use_id"]?.string, let call = calls[id], !call.hidden, !call.finished {
                item(.toolUpdated(id: id, ChatToolUpdate(status: .running)), parent: call.parent)
            }
        case .system("session_title_changed", let raw):
            if let title = raw["title"]?.string { say(.title(title)) }
        case .system("hook_started", let raw): hooks.insert(raw["hook_id"]?.string ?? "")
        case .system("hook_response", let raw):
            hooks.remove(raw["hook_id"]?.string ?? "")
            hooked = .now
        case .system("session_state_changed", let raw):
            idles = raw["state"]?.string == "idle"
            if idles { idle() }
        case .system(let line, let raw) where ClaudeCrew.lines.contains(line):
            crewed(line, raw)
        case .unknown("conversation_reset", let raw):
            // /clear: Claude Code goes on in a new conversation, whose `system/init` follows.
            let id = raw["new_conversation_id"]?.string
            if let id, !id.isEmpty { session = id }
            say(.cleared(session: id))
            // The agents of the conversation before work on, and the turn with them.
            if held != nil, let turn { say(.turnStarted(id: turn)) }
        case .thinkingTokens, .system, .streamEvent, .assistant, .keepAlive, .unknown, .notJSON:
            break
        }
    }

    private func nextCompaction() -> String {
        compactions += 1
        return "\(tag)-compaction-\(compactions)"
    }

    // MARK: Replies

    private func take(_ change: ClaudeStreamChange) {
        switch change {
        case .started(let id):
            open()
            wake()
            if id.isEmpty {
                replies += 1
                reply = "\(tag)-reply-\(replies)"
            } else {
                reply = id
            }
        case .updated(let id, let index):
            guard let current = assembler.reply, current.id == id, let part = current.parts.first(where: { $0.index == index }) else { return }
            update(part, id: "\(reply)#\(index)")
        case .finishedPart(let id, let index):
            guard let current = assembler.reply, current.id == id, let part = current.parts.first(where: { $0.index == index }),
                  case .toolUse(let call) = part.block, part.state == .complete else { return }
            settle(call.id.isEmpty ? "\(reply)#\(index)" : call.id, input: call.input)
        case .finished(let id):
            guard let current = assembler.reply, current.id == id else { return }
            say(.messageStopped)
            // The calls the model has written are what Claude Code runs next, unless it asks first.
            for part in current.parts where part.state == .complete {
                guard case .toolUse(let call) = part.block, !call.server, let found = calls[call.id], !found.hidden, !found.asked,
                      !found.finished else { continue }
                item(.toolUpdated(id: call.id, ChatToolUpdate(status: .running)))
            }
            if let usage = current.usage { measured(usage) }
        case .whole(let message):
            whole(message)
        }
    }

    /// A block of the reply that streams, as far as it has come: its pieces as they grow, and the whole block once its
    /// complete message has come.
    private func update(_ part: ClaudeStreamPart, id: String) {
        switch part.block {
        case .text(let text):
            if part.confirmed {
                passed[id] = text.utf8.count
                item(.text(id: id, text))
            } else if let more = more(id, text) {
                item(.textDelta(id: id, more))
            }
        case .thinking(let text, _):
            if part.confirmed {
                passed[id] = text.utf8.count
                item(.thinking(id: id, text: text, summary: nil))
            } else if let more = more(id, text) {
                item(.thinkingDelta(id: id, more))
            }
        case .redactedThinking:
            guard passed[id] == nil else { return }
            passed[id] = 0
            item(.thinking(id: id, text: "", summary: nil))
        case .toolUse(let call):
            let callID = call.id.isEmpty ? id : call.id
            begin(callID, name: call.name, parent: nil)
            if part.confirmed || part.state == .complete {
                settle(callID, input: call.input)
            } else if let more = more(callID, part.json) {
                stream(callID, more, json: part.json)
            }
        case .unknown(let type, let raw):
            served(type, raw, parent: nil)
        case .toolResult, .image:
            break
        }
    }

    /// What has come of a text since it was last passed on.
    private func more(_ id: String, _ text: String) -> String? {
        let bytes = text.utf8, done = passed[id] ?? 0
        guard bytes.count > done else { return nil }
        passed[id] = bytes.count
        return String(decoding: bytes.dropFirst(done), as: UTF8.self)
    }

    /// A message that came complete: a subagent's, one without stream events, or Claude Code's own for an error.
    private func whole(_ message: ClaudeStreamAssistant) {
        let parent = message.parentToolUseID
        if message.synthetic, parent == nil {
            let text = message.content.compactMap { if case .text(let text) = $0 { text } else { nil } }.joined(separator: "\n")
            if message.isAPIError || message.error != nil {
                open()
                if let held = failure { say(.notice(id: nil, ChatNote(level: .error, text: held))) }
                failure = text
            } else if !text.isEmpty {
                item(.notice(id: message.uuid, ChatNote(level: .info, text: text)))
            }
            return
        }
        let key = message.messageID.isEmpty ? (message.uuid ?? "\(tag)-message-\(blocks.count)") : message.messageID
        for block in message.content {
            func next() -> String {
                let count = blocks[key, default: 0]
                blocks[key] = count + 1
                return "\(key)#\(count)"
            }
            switch block {
            case .text(let text): item(.text(id: next(), text), parent: parent)
            case .thinking(let text, _): item(.thinking(id: next(), text: text, summary: nil), parent: parent)
            case .redactedThinking: item(.thinking(id: next(), text: "", summary: nil), parent: parent)
            case .toolUse(let call):
                begin(call.id, name: call.name, parent: parent)
                settle(call.id, input: call.input)
                if let parent, !call.server {
                    crew.runs(call.id, of: parent)
                    tellAgents()
                }
                if !call.server, let found = calls[call.id], !found.hidden, !found.asked, !found.finished {
                    item(.toolUpdated(id: call.id, ChatToolUpdate(status: .running)), parent: parent)
                }
            case .unknown(let type, let raw): served(type, raw, parent: parent)
            case .toolResult, .image: break
            }
        }
        if parent == nil, let usage = message.usage { measured(usage) }
    }

    /// The result of a tool the API runs itself, such as web search, which comes in the reply beside its call.
    private func served(_ type: String, _ raw: ClaudeStreamJSON, parent: String?) {
        guard type.hasSuffix("_tool_result"), let id = raw["tool_use_id"]?.string, var call = calls[id], !call.finished else { return }
        call.finished = true
        calls[id] = call
        if !call.hidden { item(.toolFinished(id: id, output: nil, failed: false), parent: call.parent) }
    }

    /// What one request to the model took, for the status bar.
    private func measured(_ usage: ClaudeStreamUsage) {
        guard let prompt = usage.prompt else { return }
        context = prompt + (usage.output ?? 0)
        say(.usage(ChatUsage(input: Self.fresh(usage), cachedInput: usage.cacheRead, output: usage.output, context: context, prompt: prompt, window: window)))
    }

    /// The prompt's tokens that were read anew: those not in the cache, and those written to it.
    private static func fresh(_ usage: ClaudeStreamUsage) -> Int? {
        guard usage.input != nil || usage.cacheWrite != nil else { return nil }
        return (usage.input ?? 0) + (usage.cacheWrite ?? 0)
    }

    // MARK: Tool calls

    private func begin(_ id: String, name: String, parent: String?) {
        guard calls[id] == nil else { return }
        let hidden = ClaudeStreamTools.hidden.contains(name)
        let title = ClaudeStreamTools.title(name, input: nil, within: folders)
        calls[id] = Call(name: name, parent: parent, hidden: hidden, title: title)
        if !hidden { item(.toolStarted(id: id, name: name, kind: ClaudeStreamTools.kind(name), title: title), parent: parent) }
    }

    /// More of a call's input. While the input is short its title follows what has come, so that the command or the
    /// file shows while the call is still being written.
    private func stream(_ id: String, _ more: String, json: String) {
        guard let call = calls[id], !call.hidden, !call.whole else { return }
        item(.toolInputDelta(id: id, more), parent: call.parent)
        guard json.utf8.count <= 4096, let partial = ClaudeStreamPartialJSON.value(json) else { return }
        let title = ClaudeStreamTools.title(call.name, input: partial, within: folders)
        guard title != call.title else { return }
        calls[id]?.title = title
        item(.toolUpdated(id: id, ChatToolUpdate(title: title)), parent: call.parent)
    }

    /// A call's input is whole: it is passed on with what it says, and for an edit its diff. TodoWrite's list waits for
    /// the call's result.
    private func settle(_ id: String, input: ClaudeStreamJSON) {
        guard var call = calls[id], !call.whole else { return }
        call.whole = true
        if call.hidden {
            if call.name == "TodoWrite" { call.todos = ClaudeStreamTools.todos(input) }
            if ClaudeStreamTasks.tools.contains(call.name) { call.input = input }
            calls[id] = call
            return
        }
        let title = ClaudeStreamTools.title(call.name, input: input, within: folders), renamed = title != call.title
        call.title = title
        calls[id] = call
        item(.toolInput(id: id, input.text), parent: call.parent)
        // Looked at as the call comes, before it can have run. A link that leads nowhere is there too.
        let diffs = ClaudeStreamTools.diffs(call.name, input: input) { path in
            guard path.hasPrefix("/") else { return true }
            var there = stat()
            return lstat(path, &there) == 0 || errno != ENOENT
        }, places = ClaudeStreamTools.locations(call.name, input: input)
        let update = ChatToolUpdate(title: renamed ? title : nil, diffs: diffs.isEmpty ? nil : diffs, locations: places.isEmpty ? nil : places)
        if update != ChatToolUpdate() { item(.toolUpdated(id: id, update), parent: call.parent) }
    }

    private var folders: [String] { [begun?.folder, cwd].compactMap { $0 } }

    // MARK: The person's side

    private func take(_ user: ClaudeStreamUser) {
        let results = user.toolResults
        if !results.isEmpty {
            for result in results { finish(result, of: user, alone: results.count == 1) }
            return
        }
        let text = user.text
        if user.isReplay {
            // Claude Code echoes lines of its own too, as messages nobody sent: the output of the `/model` that a `set_model`
            // request runs, after a /compact the ones it keeps, and with the message after a Stop that the agents were killed.
            // They are not the person's. What the person wrote here is known by its id, whatever it says.
            if let uuid = user.uuid, let waited = added.removeValue(forKey: uuid) {
                _ = echoed(uuid, text)
                open(uuid)
                return item(.user(id: uuid, waited))
            }
            guard !echoed(user.uuid, text), user.parentToolUseID == nil else { return }
            guard !user.harness else {
                if ClaudeSender.stop(user.origin, text) { interrupted = true }
                return
            }
            let id = user.uuid ?? "\(tag)-user-\(turns + 1)"
            open(id)
            item(.user(id: id, ChatUserMessage.restored(text)))
            return
        }
        // Claude Code's own words in the conversation, a skill's instructions and a subagent's prompt are not shown.
        // One agent that was stopped alone has the same words in its own conversation.
        if user.parentToolUseID == nil, ClaudeSender.stop(user.origin, text) { interrupted = true }
    }

    /// Whether Claude Code's echo is of a message the app sent, which is shown already.
    private func echoed(_ uuid: String?, _ text: String) -> Bool {
        if let uuid, let index = sent.firstIndex(where: { $0.uuid == uuid }) {
            sent.remove(at: index)
            return true
        }
        guard let index = sent.firstIndex(where: { $0.text == text }) else { return false }
        sent.remove(at: index)
        return true
    }

    private func finish(_ result: ClaudeStreamToolResult, of user: ClaudeStreamUser, alone: Bool) {
        let id = result.toolUseID
        guard var call = calls[id] else {
            // A call from before this run, as when a chat is resumed in the middle of one.
            item(.toolFinished(id: id, output: ClaudeStreamTools.output(result), failed: result.isError), parent: user.parentToolUseID)
            if result.isError, let refused = ClaudeStreamTools.refused(result.text, live: true) { item(.toolUpdated(id: id, refused), parent: user.parentToolUseID) }
            return
        }
        guard !call.finished else { return }
        call.finished = true
        calls[id] = call
        if let parent = call.parent {
            crew.ran(id, of: parent)
            tellAgents()
        }
        if call.hidden {
            // AskUserQuestion that never reached the person.
            if call.name == "AskUserQuestion", result.isError, !call.asked, !result.text.isEmpty {
                item(.notice(id: nil, ChatNote(level: .warning, text: result.text)), parent: call.parent)
            }
            // A plan Claude Code did not take is none: 2.1.353 has no TodoWrite in -p, and a model that calls it all the
            // same is told "No such tool available".
            if let todos = call.todos, !result.isError { item(.plan(id: id, todos), parent: call.parent) }
            // The task list is the session's, a subagent's tasks included: one plan to a turn, which each change replaces.
            if ClaudeStreamTasks.tools.contains(call.name), !result.isError,
               tasks.take(call.name, input: call.input, result: alone ? user.toolUseResult : nil, text: result.text) {
                item(.plan(id: "plan:" + (turn ?? tag), tasks.todos))
            }
            return
        }
        // The change an edit made, as Claude Code reports it: it replaces the one read from the input.
        if alone, let patch = user.filePatch {
            let diffs = ClaudeStreamTools.diffs(patch, result: user.toolUseResult)
            let line = patch.hunks.first.map { max($0.newStart, 1) }
            item(.toolUpdated(id: id, ChatToolUpdate(diffs: diffs, locations: [ChatLocation(path: patch.filePath, line: line)])), parent: call.parent)
        }
        // A subagent or a workflow that works on: the result is a note to the model that it does, and no more.
        let works = !result.isError && crew.works(id)
        item(.toolFinished(id: id, output: works ? nil : ClaudeStreamTools.output(result), failed: result.isError), parent: call.parent)
        if works { item(.toolUpdated(id: id, ChatToolUpdate(status: .runsOn)), parent: call.parent) } else {
            crew.answered(id, failed: result.isError, says: ClaudeStreamTools.output(result))
            tellAgents()
        }
        if result.isError, let refused = ClaudeStreamTools.refused(result.text, live: true) { item(.toolUpdated(id: id, refused), parent: call.parent) }
    }

    // MARK: Claude Code's requests

    private func take(_ request: ClaudeStreamControlRequest) {
        switch request.request {
        case .canUseTool(let permission):
            ask(request.requestID, permission)
        case .other(let subtype, _):
            // Hook callbacks and MCP messages for servers in the app: there are none, and Claude Code is not left waiting.
            _ = write(.refusal(requestID: request.requestID, error: "Shellstar does not handle \(subtype.isEmpty ? "this request" : subtype)."))
        }
    }

    /// Asks the person. `request` is Claude Code's id for the request, when `id` is another: it is asked a second time.
    private func ask(_ id: String, _ permission: ClaudeStreamPermission, request: String? = nil) {
        let request = request ?? id
        let tool = permission.toolUseID.flatMap { calls[$0] }
        // What a workflow's agent asks is asked under the call that began the workflow, as a subagent's is.
        let parent = tool.map(\.parent) ?? permission.agentID.flatMap(crew.call(of:))
        if let toolID = permission.toolUseID { calls[toolID]?.asked = true }
        let questions = permission.questions
        if !questions.isEmpty {
            asked[id] = Asked(request: request, permission: permission, parent: parent, question: true, options: [])
            item(.question(id: id, ChatQuestion(parts: questions.map(ClaudeStreamTools.part))), parent: parent)
            return
        }
        // Claude Code says which rules would allow calls like this one. Without them there is nothing to remember, and a
        // mode alone is for this session only (see `ClaudeStreamTools.remembered`).
        // A plan is started on accepting edits or asking before them, or planned on (see `respond`).
        let plan = permission.toolName == ClaudeStreamTools.planning ? permission.input["plan"]?.string ?? "" : nil
        let options: [ChatApproval.Option] = plan != nil ? [.session, .once, .deny]
            : [.once] + ClaudeStreamTools.rememberable(permission.suggestions, outside: ClaudeStreamTools.outside(permission, within: folders)) + [.deny]
        asked[id] = Asked(request: request, permission: permission, parent: parent, question: false, options: options)
        if let toolID = permission.toolUseID, let tool, !tool.hidden, !tool.finished {
            item(.toolUpdated(id: toolID, ChatToolUpdate(status: .pending)), parent: parent)
        }
        let (summary, detail) = ClaudeStreamTools.describe(permission, within: folders)
        var approval = ChatApproval(tool: permission.toolUseID, kind: ClaudeStreamTools.kind(permission.toolName),
                                    summary: summary, detail: plan == nil ? detail : nil, options: options)
        approval.plan = plan
        approval.starts = permission.toolName == "Workflow"
        approval.rules = ClaudeStreamTools.rules(permission.suggestions)
        item(.approval(id: id, approval), parent: parent)
    }

    private func take(_ response: ClaudeStreamControlResponse) {
        guard let control = controls.removeValue(forKey: response.requestID) else { return }
        switch (control, response.outcome) {
        case (.initialize, .success(let answer)) where answer?["commands"]?.array == nil && answer?["models"]?.array == nil:
            lost(.shape)
        case (.initialize, .success(let answer)):
            // The first thing the program says: it is there, and waits for a message.
            models = answer?["models"]?.array?.compactMap(ClaudeStreamModel.init) ?? []
            offer(model ?? begun?.model)
            listed = answer?["commands"]?.array ?? []
            offerCommands()
            say(.session(id: begun?.resume ?? begun?.named, model: nil, permission: nil))
            if !efforts.isEmpty { learnEffort() }
        // A Claude Code that is not signed in says so again as the turn's error, which has a card of its own.
        case (.initialize, .error(let words)) where ChatProblem.signsIn(words):
            say(.notice(id: nil, ChatNote(level: .warning, text: "Claude Code did not take the chat's first request: \(words)")))
            say(.session(id: begun?.resume ?? begun?.named, model: nil, permission: nil))
        case (.initialize, .error):
            lost(.refused)
        case (.interrupt, .success(let answer)):
            takenBack(answer)
        case (.interrupt, .error):
            signal()
        case (.reply(let waiter), .success(let value)):
            waiter.resume(returning: value)
        case (.reply(let waiter), .error(let words)):
            waiter.resume(throwing: ChatEngineError.refused(words.isEmpty ? "Claude Code refused." : words))
        }
    }

    // MARK: Ends

    /// The end of a turn, with how it stopped and what it took.
    private func finish(_ result: ClaudeStreamResult) {
        if retold {
            retold = false
            learnEffort(typed: true)
        }
        // A command of Claude Code's own while the agents work, such as /compact, and each agent that ended have a result
        // too, in which the model said nothing. The turn waits on. In a conversation gone on with, that is told of agents
        // that went with the program before, and is not the end of what the person just sent.
        if result.turns == 0, held != nil { return rest() }
        if result.turns == 0, result.ofTasks { return }
        let stop: ChatTurn.Stop
        if (interrupted || signalled) && (result.subtype == "error_during_execution" || result.stopReason == nil) {
            stop = .cancelled
            failure = nil
        } else if result.failed {
            stop = .error(failure ?? ClaudeStreamTools.reason(result))
            failure = nil
        } else {
            if let held = failure {
                failure = nil
                say(.notice(id: nil, ChatNote(level: .error, text: held)))
            }
            stop = switch result.stopReason {
            case "max_tokens": .maxTokens
            case "refusal": .refusal
            default: .endTurn
            }
        }
        let models = result.modelUsage
        if let found = models[model ?? ""] ?? models.values.max(by: { ($0.contextWindow ?? 0) < ($1.contextWindow ?? 0) }),
           let size = found.contextWindow {
            window = size
        }
        let usage = result.usage
        var took = ChatUsage(input: usage.flatMap(Self.fresh), cachedInput: usage?.cacheRead, output: usage?.output,
                             context: context, window: window, cost: cost(of: result))
        if let held { took = held.usage.and(took) }
        guard crew.isEmpty else {
            hold(stop, took)
            return
        }
        end(stop, took)
    }

    // MARK: Agents that work on

    /// The reply is over and its agents work on: the turn stays open. Claude Code speaks again by itself once one is done,
    /// and takes what the person writes meanwhile.
    private func hold(_ stop: ChatTurn.Stop, _ usage: ChatUsage) {
        held = (stop, usage)
        passed = [:]
        retrying = nil
        // What an agent asks still waits for the person. The rest is answered with no, as at a turn's end.
        for (id, ask) in asked.sorted(by: { $0.key < $1.key }) where ask.parent == nil && ask.permission.agentID == nil {
            asked[id] = nil
            _ = write(.permission(requestID: ask.request, ask.permission.deny(ClaudeStreamTools.unanswered)))
            say(ask.question ? .questionResolved(id: id, .cancelled) : .approvalResolved(id: id, .cancelled))
        }
        if context != nil { say(.usage(ChatUsage(context: context, window: window))) }
        rest()
    }

    private func rest() {
        rests = true
        if crew.isEmpty { lull() } else { tellCrew() }
    }

    /// The main conversation is at work again.
    private func wake() {
        guard rests else { return }
        rests = false
        if crewTold { say(.crew(nil)) }
        crewTold = false
    }
    /// What is new of the agents, for the chat's list. One that another agent began stands with the call of the main
    /// conversation that its work belongs to.
    private func tellAgents() {
        crew.asking(Set(asked.values.compactMap(\.permission.agentID)), calls: Set(asked.values.compactMap(\.parent)))
        for var agent in crew.news() {
            guard !agent.call.isEmpty else { continue }
            var call = agent.call
            agent.start = call
            while let above = calls[call]?.parent { (agent.by, call) = (agent.by ?? crew.task(of: above) ?? above, above) }
            agent.call = call
            if agent.task.isEmpty { agent.task = calls[call]?.title ?? "" }
            if !agent.live, interrupted || signalled { (agent.state, agent.says) = (.stopped, nil) }
            say(.agent(agent))
        }
    }
    private func tellCrew() {
        crewTold = true
        say(.crew(crew.roll))
    }

    /// What Claude Code says of the work in the background.
    private func crewed(_ line: String, _ raw: ClaudeStreamJSON) {
        let before = crew.roll
        for ended in crew.take(line, raw) {
            guard let call = calls[ended.call], !call.hidden, call.finished else { continue }
            if let says = ended.says { say(.toolOutputDelta(id: ended.call, says), parent: call.parent) }
            let status: ChatToolCall.Status = switch interrupted || signalled ? .stopped : ended.end { case .done: .done; case .failed: .failed; case .stopped: .cancelled }
            say(.toolUpdated(id: ended.call, ChatToolUpdate(status: status)), parent: call.parent)
        }
        tellAgents()
        guard rests else { return }
        // Stop ends them one after another, and that is no news of how they get on.
        if interrupted || signalled { return settle() }
        if crew.roll != before { tellCrew() }
        if crew.isEmpty { lull() }
    }

    /// Claude Code tells the model at once that its agents are done, in a turn of its own (`system/init`). One that has
    /// nothing to tell says that it is idle; one that says neither does not hold the chat for ever.
    private func lull() {
        lulls += 1
        let lull = lulls, grace = grace
        Task {
            // The Mac's sleep is no silence of Claude Code's.
            try? await Task.sleep(for: grace, clock: .suspending)
            if lull == lulls { settle() }
        }
    }

    /// Where only an agent's question kept the turn open, nothing does once it has its answer.
    private func answered() {
        if rests, crew.isEmpty, asked.isEmpty { lull() }
    }

    /// Claude Code has nothing under way. The agents of a turn that was stopped are gone then, also when it did not say so
    /// of each.
    private func idle() {
        if interrupted, held != nil { leave() } else { settle() }
        guard let turn, held == nil else { return }
        // The turn's result comes before this word. Should none have, whatever the turn was, it is over all the same. Not at
        // once: the word may be from just before Claude Code read the message that began the turn, and then it says that it
        // runs.
        let grace = grace
        Task {
            try? await Task.sleep(for: grace, clock: .suspending)
            over(turn)
        }
    }
    private func over(_ turn: String) {
        guard idles, self.turn == turn, held == nil, crew.isEmpty, asked.isEmpty || interrupted else { return }
        end(interrupted || signalled ? .cancelled : .endTurn, ChatUsage(context: context, window: window))
    }

    /// Nothing is left to wait for: the turn ends as its reply did. What an agent asked still waits for its answer.
    private func settle() {
        guard let held, rests, crew.isEmpty, asked.isEmpty || interrupted || signalled else { return }
        end(interrupted || signalled ? .cancelled : held.stop, held.usage)
    }
    /// The turn ends, whatever its agents do.
    private func leave() {
        crew.forget()
        tellAgents()
        rests = true
        settle()
    }

    private func end(_ stop: ChatTurn.Stop, _ usage: ChatUsage) {
        held = nil
        rests = false
        say(.turnEnded(stop, usage: usage))
        if stop != .cancelled { for id in withdrawn { say(.unsaid(id: id, kept: true, why: nil)) } }
        withdrawn = []
        // Nothing of this turn waits any longer, but a subagent that works on in the background does: its question goes to
        // the person again, in a turn of its own, where the card of the ended one is gone. What is left is answered with
        // no, as Claude Code waits for an answer to everything it asks.
        let waiting = asked
        asked = [:]
        passed = [:]
        turn = nil
        retrying = nil
        let stopped = interrupted || signalled
        interrupted = false
        signalled = false
        for (id, ask) in waiting.sorted(by: { $0.key < $1.key }) {
            if !stopped, ask.parent != nil || ask.permission.agentID != nil {
                self.ask(id + "+", ask.permission, request: ask.request)
            } else {
                _ = write(.permission(requestID: ask.request, ask.permission.deny(ClaudeStreamTools.unanswered)))
            }
        }
    }

    /// What the turn cost. `total_cost_usd` is the session's so far, earlier runs of a resumed one included: the turn's
    /// is what each model cost since the result before (`model_usage_since_last_result`), or, from a Claude Code that does
    /// not say that, what the total grew by in this run. The first turn of a resumed chat then has none.
    private func cost(of result: ClaudeStreamResult) -> Double? {
        defer { if let total = result.costUSD { costSoFar = total } }
        if let models = result.turnModelUsage {
            // None at all is a turn no model had a part in, as /context's.
            let costs = models.values.compactMap(\.costUSD)
            return models.isEmpty ? 0 : costs.isEmpty ? nil : costs.reduce(0, +)
        }
        guard let total = result.costUSD else { return nil }
        if let before = costSoFar { return total >= before ? total - before : nil }
        return begun?.resume == nil ? total : nil
    }

    /// The program has gone. An end the app did not ask for says why, with what the program said on standard error.
    private func end(_ status: Int32) {
        guard !over else { return }
        over = true
        if let held = failure {
            failure = nil
            say(.notice(id: nil, ChatNote(level: .error, text: held)))
        }
        let failed = status != 0 && !stopping && !(signalled && status == 128 + SIGINT)
        if failed, !complaints.isEmpty { say(.notice(id: nil, ChatNote(level: .error, text: complaints.joined(separator: "\n")))) }
        finish(error: failed ? ClaudeStreamTools.ending(status) : nil)
    }
    private func finish(error: String?) {
        over = true
        say(.ended(error: error))
        greets(.failure(ChatEngineError.notRunning))
        for case .reply(let waiter) in controls.values { waiter.resume(throwing: ChatEngineError.notRunning) }
        controls = [:]
        asked = [:]
        turn = nil
        continuation.finish()
    }
}

// MARK: Claude Code's words in the app's

extension ClaudeStreamPermissionMode {
    init(_ permission: ChatPermission) {
        switch permission {
        case .ask: self = .ask
        case .acceptEdits: self = .acceptEdits
        case .plan: self = .plan
        case .auto: self = .auto
        case .bypass: self = .bypassPermissions
        default: self.init(rawValue: permission.rawValue)
        }
    }

    /// The app's word for the mode. "manual" is an older name of the mode that asks.
    var permission: ChatPermission {
        switch self {
        case .ask, Self(rawValue: "manual"): .ask
        case .acceptEdits: .acceptEdits
        case .plan: .plan
        case .auto: .auto
        case .bypassPermissions: .bypass
        default: ChatPermission(rawValue: rawValue)
        }
    }
}

/// Claude Code's task list, as its task tools say it: the plan of a chat in the Chat view. Claude Code 2.1.353 has
/// these with `CLAUDE_CODE_ENABLE_TODO_TOOLS` in place of TodoWrite, which `-p` leaves out, behind its tool search, and
/// asks no permission for them. Each call is about one task by its number, "1" on, and Claude Code keeps the list with
/// the session, so a conversation that goes on has the tasks of its earlier runs: one this run has not heard of shows
/// once a call names its subject, as TaskList does with every task.
///
/// - TaskCreate `{subject, description, activeForm}`, whose result is `{task: {id, subject}}`, said "Task #1 created
///   successfully: …";
/// - TaskUpdate `{taskId, status, subject, …}`, `deleted` for a task that goes; its result says only what changed;
/// - TaskList, `{tasks: [{id, subject, status}]}`, said "#1 [completed] …" a line; TaskGet `{task: {id, subject, status}}`.
struct ClaudeStreamTasks: Equatable, Sendable {
    static let tools: Set<String> = ["TaskCreate", "TaskUpdate", "TaskList", "TaskGet"]
    struct Task: Equatable, Sendable {
        var id: String
        var subject: String
        var status: ChatTodo.Status
    }
    private(set) var tasks: [Task] = []

    /// The list as the plan shows it.
    var todos: [ChatTodo] { tasks.map { ChatTodo(text: $0.subject, status: $0.status) } }

    /// What a call that worked says of the list, from its input, and from its result where the stream has it, else its
    /// text. False when the list is as it was.
    mutating func take(_ name: String, input: ClaudeStreamJSON?, result: ClaudeStreamJSON?, text: String) -> Bool {
        let before = tasks
        switch name {
        case "TaskCreate":
            let made = result?["task"]
            guard let id = Self.id(made?["id"]) ?? Self.created(text),
                  let subject = Self.line(made?["subject"]?.string) ?? Self.line(input?["subject"]?.string) else { break }
            put(Task(id: id, subject: subject, status: Self.status(input?["status"]?.string) ?? .pending))
        case "TaskUpdate":
            guard let id = Self.id(input?["taskId"]) ?? Self.id(result?["taskId"]) else { break }
            let said = input?["status"]?.string ?? result?["statusChange"]?["to"]?.string
            if said == "deleted" { tasks.removeAll { $0.id == id }; break }
            guard let index = tasks.firstIndex(where: { $0.id == id }) else {
                // A task of an earlier run: shown once its subject is known.
                if let subject = Self.line(input?["subject"]?.string) { put(Task(id: id, subject: subject, status: Self.status(said) ?? .pending)) }
                break
            }
            if let status = Self.status(said) { tasks[index].status = status }
            if let subject = Self.line(input?["subject"]?.string) { tasks[index].subject = subject }
        case "TaskList":
            let listed = result?["tasks"]?.array.map { $0.compactMap(Self.task) } ?? Self.listed(text)
            // The whole list, in Claude Code's order. A result that names no task says nothing new of one that is shown.
            if let listed, !listed.isEmpty || result?["tasks"] != nil { tasks = listed }
        case "TaskGet":
            if let task = result?["task"].flatMap(Self.task) { put(task) }
        default:
            break
        }
        return tasks != before
    }

    private mutating func put(_ task: Task) {
        if let index = tasks.firstIndex(where: { $0.id == task.id }) { tasks[index] = task } else { tasks.append(task) }
    }
    private static func task(_ value: ClaudeStreamJSON) -> Task? {
        guard let id = id(value["id"]), let subject = line(value["subject"]?.string) else { return nil }
        return Task(id: id, subject: subject, status: status(value["status"]?.string) ?? .pending)
    }
    /// A task's number, which the tools say as a string and a model may write as a number.
    private static func id(_ value: ClaudeStreamJSON?) -> String? {
        if let text = value?.string?.trimmingCharacters(in: .whitespaces), !text.isEmpty, text.count <= 32 { return text }
        return value?.int.map(String.init)
    }
    private static func status(_ word: String?) -> ChatTodo.Status? {
        switch word {
        case "pending": .pending
        case "in_progress": .active
        case "completed": .done
        default: nil
        }
    }
    private static func line(_ text: String?) -> String? {
        guard let text else { return nil }
        let plain = TerminalText.plain(text, limit: 200)
        return plain.isEmpty ? nil : plain
    }
    /// "Task #3 created successfully: …"
    private static func created(_ text: String) -> String? {
        guard text.hasPrefix("Task #") else { return nil }
        let number = text.dropFirst(6).prefix { $0.isNumber }
        return number.isEmpty ? nil : String(number)
    }
    /// "#1 [completed] Read the notes", a line each. Nil when a line is not of that form.
    private static func listed(_ text: String) -> [Task]? {
        var found: [Task] = []
        for line in text.split(separator: "\n") where !line.trimmingCharacters(in: .whitespaces).isEmpty {
            guard line.hasPrefix("#"), let space = line.firstIndex(of: " ") else { return nil }
            let id = String(line[line.index(after: line.startIndex) ..< space]), rest = line[line.index(after: space)...]
            guard !id.isEmpty, id.allSatisfy(\.isNumber), rest.hasPrefix("["), let close = rest.firstIndex(of: "]"),
                  let subject = Self.line(String(rest[rest.index(after: close)...])) else { return nil }
            found.append(Task(id: id, subject: subject, status: status(String(rest[rest.index(after: rest.startIndex) ..< close])) ?? .pending))
        }
        return found
    }
}

/// What Claude Code's tools are in the Chat view: their kinds, a line about each call, the places and changes they are
/// about, and the plan.
enum ClaudeStreamTools {
    /// Tools that are shown as something else than a tool call: the plan, and a question.
    static let hidden: Set<String> = Set(["TodoWrite", "AskUserQuestion"]).union(ClaudeStreamTasks.tools)

    /// What the app answers Claude Code for a call it asked about when the person stops the turn.
    static let stopped = "The person stopped the turn."
    /// What it answers for one that still waited when the turn ended.
    static let unanswered = "The turn ended before the person answered."
    /// Whether a failed call's result is Claude Code's own error for a question that went with its program: at a quit it
    /// writes "Tool permission request failed: " and what broke, "AbortError: …" or that a stream closed.
    static func cutOff(_ text: String) -> Bool {
        var text = text.trimmingCharacters(in: .whitespacesAndNewlines)[...]
        if text.hasPrefix("Error: ") { text = text.dropFirst("Error: ".count) }
        return text.hasPrefix("Tool permission request failed")
    }
    /// What it says of a command that ran as it was quit, before what the model is to do about it.
    static let killed = "This command was cut off: it was killed while Claude Code was shutting down"
    /// A failed call's result that says it never ran: refused, by the app's answer (`ClaudeStreamPermission.deny`), by
    /// the mode, or in Claude Code's own terminal, it reads Denied; one whose turn was stopped first reads Not run.
    ///
    /// Claude Code gives a call that was stopped while it ran the words of a refusal too. 2.1.353 corrects them in the same
    /// text; an older one may not. In the Chat view (`live`) they only ever come of a stop: the person's no there has the
    /// app's own words.
    static func refused(_ text: String, live: Bool = false) -> ChatToolUpdate? {
        if text.contains(killed) { return ChatToolUpdate(status: .cancelled) }
        var text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if text.hasPrefix("Error: ") { text.removeFirst("Error: ".count) }
        // The app's own two answers are for a call that waited: it never ran.
        if cutOff(text) || text == stopped || text == unanswered { return ChatToolUpdate(status: .cancelled, unanswered: true) }
        if text.hasPrefix("[Request interrupted by user") { return ChatToolUpdate(status: .cancelled) }
        if text.hasPrefix("Permission to use "), text.contains(" has been denied") { return ChatToolUpdate(denied: true) }
        if text.hasPrefix("The user doesn't want to proceed with this tool use") || text.hasPrefix("The user doesn't want to take this action") {
            return live || text.contains("this call was stopped while running") ? ChatToolUpdate(status: .cancelled) : ChatToolUpdate(denied: true)
        }
        return nil
    }

    /// What a call gave back, for the person. An address that the chat's proxy refused comes from WebFetch as a line of JSON for
    /// the model (`ChatNetwork.Core.answer`): it reads as a sentence that says where to look.
    static func output(_ result: ClaudeStreamToolResult) -> String {
        if result.isError, cutOff(result.text) { return ChatToolCall.neverAnswered }
        if !result.isError, launched(result.text) { return "" }
        guard result.isError, result.text.count < 2_000, let start = result.text.firstIndex(of: "{"), ["", "Error: "].contains(result.text[..<start]),
              let told = try? JSONSerialization.jsonObject(with: Data(result.text[start...].utf8)) as? [String: Any],
              told["error_type"] as? String == "EGRESS_BLOCKED", let site = told["domain"] as? String, !site.isEmpty, site.count < 254 else { return result.isError ? bare(result.text) : result.text }
        return "\(site) is blocked for this chat. See its Network page."
    }

    /// Why a call failed, without the marks that Claude Code puts around it for the model.
    static func bare(_ text: String) -> String {
        let open = "<tool_use_error>", close = "</tool_use_error>"
        return text.hasPrefix(open) && text.hasSuffix(close) && text.count >= open.count + close.count ? String(text.dropFirst(open.count).dropLast(close.count)) : text
    }

    /// The result of a subagent or a workflow that works on in the background: a note to the model that it does, with ids and
    /// paths, and nothing of what comes of it.
    static func launched(_ text: String) -> Bool {
        text.hasPrefix("Async agent launched successfully") || text.hasPrefix("Workflow launched in background")
    }

    static func kind(_ name: String) -> ChatToolCall.Kind {
        switch name {
        case "Read", "NotebookRead", "LS": .read
        case "Edit", "MultiEdit", "Write", "NotebookEdit": .edit
        case "Bash", "BashOutput", "KillShell", "KillBash", "PowerShell": .execute
        case "Glob", "Grep": .search
        case "WebFetch", "WebSearch", "web_search", "web_fetch": .fetch
        default: .other
        }
    }

    /// One line about a call: the command, the file, the pattern. Paths in one of `folders` are said from there.
    static func title(_ name: String, input: ClaudeStreamJSON?, within folders: [String]) -> String {
        func field(_ key: String) -> String? { input?[key]?.string.flatMap { $0.isEmpty ? nil : $0 } }
        func place(_ key: String) -> String? { field(key).map { relative($0, within: folders) } }
        func search(_ pattern: String?) -> String? {
            guard let pattern else { return nil }
            return place("path").map { "\(pattern) in \($0)" } ?? pattern
        }
        let words: String? = switch name {
        case "Bash", "PowerShell": field("command")
        case "Read", "Edit", "MultiEdit", "Write": place("file_path")
        case "NotebookEdit", "NotebookRead": place("notebook_path")
        case "Glob", "Grep": search(field("pattern"))
        case "LS": place("path")
        case "WebFetch": field("url")
        case "WebSearch", "web_search": field("query")
        case "Task", "Agent": field("description")
        case "Workflow": field("script").flatMap(ClaudeCrew.about) ?? field("name") ?? field("scriptPath").map { ($0 as NSString).lastPathComponent }
        case "Skill": field("skill") ?? field("command")
        case "ExitPlanMode": "Plan"
        default: nil
        }
        let line = TerminalText.plain(words ?? "", limit: 200)
        if !line.isEmpty { return line }
        // An MCP server's tool, mcp__server__tool, by its own name and its server's.
        let parts = name.components(separatedBy: "__")
        if parts.count >= 3, parts[0] == "mcp" { return "\(parts[2...].joined(separator: "__")) (\(parts[1]))" }
        return name
    }

    static func relative(_ path: String, within folders: [String]) -> String {
        for folder in folders where !folder.isEmpty {
            let base = folder.hasSuffix("/") ? folder : folder + "/"
            if path.hasPrefix(base), path.count > base.count { return String(path.dropFirst(base.count)) }
        }
        return path
    }

    /// What an approval says: one line about what the call would do, and more of it.
    static func describe(_ permission: ClaudeStreamPermission, within folders: [String]) -> (summary: String, detail: String?) {
        let input = permission.input, name = permission.toolName
        // The app's own browser tools say what they would do; Claude Code's words for them are the tool's name.
        if ChatMCPTool.browser(name) != nil, let summary = ChatMCPTool.summary(name, input: arguments(input)) {
            return (summary, permission.decisionReason.flatMap { $0.isEmpty ? nil : $0 })
        }
        let title = self.title(name, input: input, within: folders)
        let named = title != name
        let summary: String = switch name {
        case "Bash", "PowerShell": named ? "Run \(title)" : "Run a command"
        case "Edit", "MultiEdit", "NotebookEdit": named ? "Edit \(title)" : "Edit a file"
        case "Write": named ? "Write \(title)" : "Write a file"
        case "Read", "NotebookRead": named ? "Read \(title)" : "Read a file"
        case "WebFetch": named ? "Fetch \(title)" : "Fetch a page"
        case "WebSearch": named ? "Search the web for \(title)" : "Search the web"
        case "Glob", "Grep", "LS": named ? "Look for \(title)" : "Look through files"
        case "ExitPlanMode": planless(permission) ? "Start without a plan" : "Start on the plan"
        case "Task", "Agent": named ? "Start an agent: \(title)" : "Start an agent"
        case "Workflow": named ? "Run a workflow: \(title)" : "Run a workflow"
        default: permission.title.map { TerminalText.plain($0, limit: 200) }.flatMap { $0.isEmpty ? nil : $0 }
            ?? "Use \(permission.displayName ?? (named ? title : name))"
        }
        var more: [String] = []
        if name == "Workflow" { more.append("Its agents ask as this chat does. The line above has its script.") }
        if name == "ExitPlanMode", let plan = input["plan"]?.string { more.append(plan) }
        // A command that does not fit on one line is given whole.
        if let command = input["command"]?.string, command.contains("\n") || command.count > 200 { more.append(command) }
        if let text = permission.description ?? input["description"]?.string, !text.isEmpty, name != "Workflow" || text != title { more.append(text) }
        if let reason = permission.decisionReason, !reason.isEmpty { more.append(reason) }
        // Claude Code names the path a call would touch also when it is in the project, where it says nothing more.
        if let path = permission.blockedPath, !path.isEmpty,
           !folders.contains(where: { !$0.isEmpty && (path == $0 || path.hasPrefix($0.hasSuffix("/") ? $0 : $0 + "/")) }) {
            more.append("It is outside the project: \(path)")
        }
        return (summary, more.isEmpty ? nil : more.joined(separator: "\n\n"))
    }

    /// An input as the app's shared words take it.
    private static func arguments(_ input: ClaudeStreamJSON) -> [String: Any]? {
        (try? JSONSerialization.jsonObject(with: Data(input.text.utf8))) as? [String: Any]
    }

    /// What an answer that is remembered lets through, a line for each rule or folder: `Bash(npm run:*)`,
    /// `WebFetch(domain:example.com)`, `/Users/me/notes`. A mode is no rule (see `remembered`).
    static func rules(_ suggestions: [ClaudeStreamJSON]) -> [String] {
        suggestions.flatMap { suggestion -> [String] in
            switch suggestion["type"]?.string {
            case "addRules", "replaceRules":
                return (suggestion["rules"]?.array ?? []).compactMap { rule in
                    guard let tool = rule["toolName"]?.string, !tool.isEmpty else { return nil }
                    return rule["ruleContent"]?.string.flatMap { $0.isEmpty ? nil : "\(tool)(\($0))" } ?? tool
                }
            case "addDirectories": return (suggestion["directories"]?.array ?? []).compactMap(\.string)
            default: return []
            }
        }
    }

    static func locations(_ name: String, input: ClaudeStreamJSON) -> [ChatLocation] {
        switch name {
        case "Read":
            guard let path = input["file_path"]?.string else { return [] }
            return [ChatLocation(path: path, line: input["offset"]?.int)]
        case "Edit", "MultiEdit", "Write":
            return input["file_path"]?.string.map { [ChatLocation(path: $0)] } ?? []
        case "NotebookEdit", "NotebookRead":
            return input["notebook_path"]?.string.map { [ChatLocation(path: $0)] } ?? []
        case "Glob", "Grep", "LS":
            return input["path"]?.string.map { [ChatLocation(path: $0)] } ?? []
        default:
            return []
        }
    }

    /// An edit's change as its input says it, before Claude Code has made it. A file that is written may be there
    /// already, so it is said to be new only where `existed` says that nothing was there as the call began.
    static func diffs(_ name: String, input: ClaudeStreamJSON, existed: (String) -> Bool = { _ in true }) -> [DiffModel] {
        guard let path = input["file_path"]?.string else { return [] }
        switch name {
        case "Edit":
            guard let old = input["old_string"]?.string, let new = input["new_string"]?.string else { return [] }
            return [DiffModel.replacing(old, with: new, path: path)]
        case "MultiEdit":
            var model = DiffModel(path: path, numbered: false)
            for edit in input["edits"]?.array ?? [] {
                guard let old = edit["old_string"]?.string, let new = edit["new_string"]?.string else { continue }
                model.hunks += DiffModel.replacing(old, with: new, path: path).hunks
            }
            return model.hunks.isEmpty ? [] : [model]
        case "Write":
            guard let content = input["content"]?.string else { return [] }
            var model = DiffModel.writing(content, path: path)
            model.created = !existed(path)
            return [model]
        default:
            return []
        }
    }

    /// The change Claude Code made, from the structured patch in the tool's result. A file Write made new has no
    /// hunks there, and is made from what was written.
    static func diffs(_ patch: ClaudeStreamFilePatch, result: ClaudeStreamJSON?) -> [DiffModel] {
        if patch.created, patch.hunks.isEmpty {
            return [result?["content"]?.string.map { DiffModel.writing($0, path: patch.filePath) } ?? DiffModel(path: patch.filePath, created: true)]
        }
        let hunks = patch.hunks.map { hunk in
            DiffModel.Hunk(oldStart: hunk.oldStart, newStart: hunk.newStart, lines: hunk.lines.compactMap { line -> DiffModel.Line? in
                switch line.first {
                case "+": DiffModel.Line(kind: .added, text: String(line.dropFirst()))
                case "-": DiffModel.Line(kind: .removed, text: String(line.dropFirst()))
                case " ": DiffModel.Line(kind: .context, text: String(line.dropFirst()))
                // "\ No newline at end of file"
                case "\\": nil
                default: DiffModel.Line(kind: .context, text: line)
                }
            })
        }
        return [DiffModel(path: patch.filePath, hunks: hunks, created: patch.created)]
    }

    /// TodoWrite's list as the plan.
    static func todos(_ input: ClaudeStreamJSON) -> [ChatTodo] {
        (input["todos"]?.array ?? []).compactMap { todo in
            guard let text = todo["content"]?.string else { return nil }
            let status: ChatTodo.Status = switch todo["status"]?.string {
            case "in_progress": .active
            case "completed": .done
            default: .pending
            }
            return ChatTodo(text: text, status: status)
        }
    }

    static func part(_ question: ClaudeStreamQuestion) -> ChatQuestion.Part {
        ChatQuestion.Part(header: question.header.isEmpty ? nil : question.header, text: question.question,
                          choices: question.options.map { ChatQuestion.Choice(label: $0.label, detail: $0.description.isEmpty ? nil : $0.description) },
                          multiple: question.multiSelect)
    }

    /// The rules a request suggests, to be remembered for this session or from now on. From now on they go where Claude
    /// Code suggests, which is the project's local settings unless it says another file; a suggestion for the session
    /// alone goes there too.
    ///
    /// A suggestion of a mode (`setMode`, acceptEdits for an edit and beside a command's rules) is another answer than
    /// the rules: allowed with them, it switched Claude Code 2.1.353 to that mode for the rest of the session, so that
    /// nothing was asked any more. It is sent only when it is all there is, as Claude Code's own "allow all edits during
    /// this session", and never from now on: saved, it became the project's `defaultMode`, which the app's own
    /// `--permission-mode` overrides at every start, so that it did nothing for the app's chats and changed the person's
    /// terminal ones.
    static func remembered(_ suggestions: [ClaudeStreamJSON], always: Bool) -> [ClaudeStreamJSON] {
        let rules = suggestions.filter { !isMode($0) }
        let chosen = always || !rules.isEmpty ? rules : suggestions
        return chosen.map { suggestion in
            guard var fields = suggestion.object else { return suggestion }
            if !always {
                fields["destination"] = .string("session")
            } else if fields["destination"]?.string == "session" || fields["destination"] == nil {
                fields["destination"] = .string("localSettings")
            }
            return .object(fields)
        }
    }

    /// How a request that suggests these may be remembered, besides once and deny.
    /// The tool with which the model asks to start on its plan.
    static let planning = "ExitPlanMode"
    /// A rule that puts the session in a mode, as Claude Code's own answer to a plan sends it.
    static func mode(_ mode: ClaudeStreamPermissionMode) -> ClaudeStreamJSON {
        .object(["type": .string("setMode"), "mode": .string(mode.rawValue), "destination": .string("session")])
    }
    /// It came without a plan: Claude Code sends what its file of the plan holds, and nothing where there is none to read.
    static func planless(_ permission: ClaudeStreamPermission) -> Bool { (permission.input["plan"]?.string ?? "").allSatisfy(\.isWhitespace) }
    /// What the model reads when the person keeps planning: their words, or that it is to ask what to change. Where no plan
    /// came, that it is to show one, by the ways Claude Code itself names: its file, or the reply.
    static func keepPlanning(_ words: String, planless: Bool = false) -> String {
        let said = words.trimmingCharacters(in: .whitespacesAndNewlines)
        if planless {
            return "The person was shown no plan, as none came with this call, and wants to keep planning. "
                + (said.isEmpty ? "" : "They said: " + said + "\n\n")
                + "Write the whole plan to your plan file, or in your reply if that file can’t be written, and then call this tool again."
        }
        return said.isEmpty ? "The person did not accept the plan yet and wants to keep planning. Ask what to change, or improve the plan."
            : "The person did not accept the plan and wants to keep planning. They said: " + said
    }
    /// What `rewind_files` with `dry_run` says would change: the files, and the lines that would come and go.
    static func preview(_ answer: ClaudeStreamJSON?) -> ChatRewindPreview {
        guard let answer, answer["canRewind"]?.bool == true else { return ChatRewindPreview() }
        return ChatRewindPreview(files: answer["filesChanged"]?.array?.compactMap(\.string) ?? [],
                                 added: answer["insertions"]?.int ?? 0, removed: answer["deletions"]?.int ?? 0, possible: true)
    }

    /// A call about a path outside the project is remembered for this chat only: a rule kept in the project's settings
    /// would let it through "in This Project" for a file that is not in it.
    static func rememberable(_ suggestions: [ClaudeStreamJSON], outside: Bool = false) -> [ChatApproval.Option] {
        if suggestions.isEmpty { return [] }
        return suggestions.allSatisfy(isMode) || outside ? [.session] : [.session, .always]
    }
    /// Whether a call is about a path outside the chat's folders: the one Claude Code names, or the file of an edit,
    /// compared as the disk has them (see `ChatChanges.outside`).
    static func outside(_ permission: ClaudeStreamPermission, within folders: [String]) -> Bool {
        let roots = folders.filter { !$0.isEmpty }, input = permission.input
        let paths = [permission.blockedPath, input["file_path"]?.string, input["notebook_path"]?.string].compactMap { $0 }.filter { !$0.isEmpty }
        return !roots.isEmpty && paths.contains { path in roots.allSatisfy { ChatChanges.outside(path, folder: $0) } }
    }

    private static func isMode(_ suggestion: ClaudeStreamJSON) -> Bool { suggestion["type"]?.string == "setMode" }

    /// A request that is tried again, said for the person.
    static func note(_ retry: ClaudeStreamRetry) -> ChatNote {
        let text = switch retry.error {
        case "rate_limit": "The model's server takes no more requests for now."
        case "overloaded": "The model's server is busy."
        case "authentication_failed": "The model's server did not take the chat's key."
        default: retry.errorStatus.map { "The model's server answered with an error (\($0))." } ?? "The model's server can't be reached."
        }
        return ChatNote(level: .warning, text: text, retry: ChatNote.Retry(
            attempt: retry.attempt, attempts: retry.maxRetries, delay: retry.delayMilliseconds.map { Double($0) / 1000 },
            resets: retry.resetsAt.map { Date(timeIntervalSince1970: $0) }))
    }

    /// Why a turn ended in an error: Claude Code's words when it gave any.
    static func reason(_ result: ClaudeStreamResult) -> String? {
        let errors = result.errors.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
        if !errors.isEmpty { return errors.joined(separator: "\n") }
        if result.isError, let text = result.result?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty { return text }
        return switch result.subtype {
        case "error_max_turns": "The turn took as many steps as it may."
        case "error_max_budget_usd": "The turn cost as much as it may."
        case "error_max_structured_output_retries": "The answer did not take the form it was asked for."
        default: nil
        }
    }

    /// How the program ended, when it ended in an error.
    static func ending(_ status: Int32) -> String {
        if status == 78 { return "Claude Code could not be started." }
        return ChatStop.ended(status, harness: "Claude Code")
    }

    /// A line of standard error as it can be shown: without a terminal's colours and other escapes, and not too long.
    static func plain(_ line: String) -> String {
        let bare = line.replacing(#/\x1B\[[0-9;?]*[ -\/]*[@-~]|\x1B\][^\x07\x1B]*(\x07|\x1B\\)?|\x1B[@-_]/#, with: "")
        let kept = String(bare.unicodeScalars.filter { $0 == "\t" || !CharacterSet.controlCharacters.contains($0) })
        let trimmed = kept.trimmingCharacters(in: .whitespaces)
        return trimmed.count > 500 ? String(trimmed.prefix(499)) + "…" : trimmed
    }
}

extension ClaudeStreamEngine {
    /// A message's text with the files that go with it, as Claude Code's @-mentions after it.
    static func prompt(_ text: String, mentioning files: [String]) -> String {
        guard !files.isEmpty else { return text }
        let mentions = files.map { $0.contains(where: \.isWhitespace) ? "@\"\($0)\"" : "@\($0)" }.joined(separator: " ")
        return text.isEmpty ? mentions : text + "\n\n" + mentions
    }

    /// A picture to send, or nil for a file that is not one of the kinds the model reads. One that cannot be read is
    /// refused.
    static func picture(at path: String) throws -> ClaudeStreamImage? {
        try ChatPicture.read(path).map { ClaudeStreamImage(mediaType: $0.mediaType, bytes: $0.data) }
    }
}

extension ClaudeSettings {
    /// The rules of a project's own settings that let tools run without asking: `permissions.allow` in its
    /// `.claude/settings.json`, then in its `.claude/settings.local.json`, each once, in their order.
    ///
    /// Claude Code 2.1.353's `-p` leaves out those of `.claude/settings.json` while its own record does not trust the
    /// folder ("Ignoring 3 permissions.allow entries from .claude/settings.json: this workspace has not been trusted"),
    /// also where the person said Trust and Continue to the app's question, whose yes is in the app's record. In its
    /// terminal they count, once the person has trusted the folder there. `--allowedTools` gives them back (see
    /// `ClaudeStreamEngine.words`), for a folder the person trusts and no other. Deny and ask rules count without that,
    /// and win over these.
    static func allowed(project: String) -> [String] {
        guard project.hasPrefix("/") else { return [] }
        let folder = URL(fileURLWithPath: project, isDirectory: true).appendingPathComponent(".claude", isDirectory: true)
        let largest = 1 << 20
        var rules: [String] = []
        for name in ["settings.json", "settings.local.json"] {
            let url = folder.appendingPathComponent(name)
            // A regular file only, and a small one: a pipe or a device in a project's folder would keep the read waiting.
            var info = stat()
            guard stat(url.path, &info) == 0, info.st_mode & S_IFMT == S_IFREG, info.st_size > 0, Int(info.st_size) <= largest,
                  let handle = try? FileHandle(forReadingFrom: url) else { continue }
            defer { try? handle.close() }
            guard let data = try? handle.read(upToCount: largest + 1), data.count <= largest,
                  let settings = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let allow = (settings["permissions"] as? [String: Any])?["allow"] as? [Any] else { continue }
            for case let rule as String in allow {
                let rule = rule.trimmingCharacters(in: .whitespaces)
                // A rule is a tool's name and what it lets through, on one line.
                guard !rule.isEmpty, rule.count <= 1000, rule.first?.isLetter == true, printable(rule),
                      !rules.contains(rule), rules.count < 500 else { continue }
                rules.append(rule)
            }
        }
        return rules
    }
}
