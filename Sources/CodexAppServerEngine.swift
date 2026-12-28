import Foundation
import Synchronization

/// Codex in the Chat view: `codex app-server`, the person's own Codex without its terminal, driven with the messages of
/// `CodexAppServer` and told in the app's own words (`ChatEvent`).
///
/// The program starts as a chat in the window starts Codex, on pipes (see `ChatLaunch.piped(_:)`): the launcher runs
/// `launch codex --model <id> -- app-server …`, so Codex gets the same `-c` words as a terminal chat on the same engine,
/// the provider among them, and a thread started here can be resumed in the terminal and the other way round. The
/// launch is a new chat's: a thread is resumed with `thread/resume`, by its id, not with the launcher's resume words.
///
/// A chat goes like this. `start` sends `initialize` and `initialized`, then `thread/start` or `thread/resume`, and
/// keeps the thread's id. `send` starts a turn with `turn/start`, which carries the model and the permission that were
/// set since the last one. The server's notifications become events as they come, and its requests for approvals wait
/// in the transcript until `respond` answers them. A request the engine does not know is refused at once, so that the
/// server does not wait. `interrupt` sends `turn/interrupt`, and `stop` ends the program, after it has cancelled what
/// still waits for an answer.
actor CodexAppServerEngine: ChatEngine {
    /// The engine's way to its program: what it says, how a message goes to it, and how it is ended. `pipe(_:)` makes
    /// one of a `ChatPipe`; the checks make one of a script that plays a recorded session.
    struct Connection: Sendable {
        var output: AsyncStream<ChatPipe.Output>
        /// Sends one message, a line without its break. False once the program takes no more.
        var send: @Sendable (Data) -> Bool
        /// Ends the program and what it started, once what was sent before has gone out.
        var stop: @Sendable () async -> Void
        /// Returns once the program holds its pipes: the person's shell files run first (see `ChatPipe.ready`).
        var ready: @Sendable () async throws -> Void = {}
        /// Ends a command that Codex runs, by its processes. False while one of them still runs, or it can't be told.
        var end: @Sendable (_ command: String) async -> Bool = { _ in false }

        static func pipe(_ pipe: ChatPipe) -> Connection {
            Connection(output: pipe.output, send: { pipe.send($0) }, stop: { _ = await pipe.stop() }, ready: { try await pipe.ready() },
                       end: { await CodexCommands.end($0, below: pipe.pid) })
        }
    }

    /// What the commands of a thread may do: when Codex asks, and what its sandbox lets them touch.
    struct Policy: Equatable, Sendable {
        var approval: CodexAppServer.ApprovalPolicy
        var sandbox: CodexAppServer.SandboxMode
    }

    /// The harness's words for a chat on pipes, which the launcher puts first after "--": Codex's own subcommand.
    static let words = ["app-server"]
    /// The name the app gives itself in `initialize`, which Codex keeps as the originator of the threads it starts.
    static let client = "shellstar"
    /// How many of the last lines of standard error the notice of a program that ended in an error shows.
    static let errorLines = 20

    /// Each permission mode as Codex's approval policy and sandbox, the first of a pair the one that a pair reads back
    /// as. A mode that is not here is written "<approval> <sandbox>" in Codex's words, such as "never read-only".
    static let policies: [(permission: ChatPermission, policy: Policy)] = [
        // Codex's own default: edits and commands in the project without asking, and a question to go further.
        (.auto, Policy(approval: .onRequest, sandbox: .workspaceWrite)),
        // Codex asks before every command it does not know to be safe, and before every change of a file. Only its
        // app-server has this one: its terminal starts in Read Only for it (see `terminalPolicy`).
        (.ask, Policy(approval: .untrusted, sandbox: .workspaceWrite)),
        // Codex has no mode that changes files without asking and asks for every command: this is the nearest.
        (.acceptEdits, Policy(approval: .onRequest, sandbox: .workspaceWrite)),
        // Codex's Read Only: it reads, and asks before it changes anything.
        (.plan, Policy(approval: .onRequest, sandbox: .readOnly)),
        // Codex's Full Access, for the app's setting that never asks.
        (.bypass, Policy(approval: .never, sandbox: .dangerFullAccess)),
    ]

    nonisolated let harness = "codex"
    nonisolated let events: AsyncStream<ChatEvent>
    private let continuation: AsyncStream<ChatEvent>.Continuation
    private let tally = Mutex(0)
    nonisolated var eventCount: Int? { tally.withLock { $0 } }
    private let connect: @Sendable (ChatStart, [String]) throws -> Connection
    private let kept: Bool
    private let patience: Duration, grace: Duration
    /// What the ids of the person's messages begin with. Each engine has its own, so that a chat that goes on in a new
    /// program does not give a message the id of an earlier one.
    private let tag: String

    private var connection: Connection?
    private var reader: Task<Void, Never>?
    private var correlator = CodexAppServer.Correlator()
    /// The app's requests that something waits on, by their ids.
    private var waiters: [CodexAppServer.RequestID: CheckedContinuation<CodexAppServer.Reply, any Error>] = [:]
    private var thread: String?
    private var folder = ""
    private var permission = ChatPermission.ask
    /// What the next `turn/start` changes. Codex keeps both for the turns after it.
    private var nextModel: String?
    private var nextPolicy: Policy?
    /// What the thread has now, as it was opened or as the last `turn/start` left it.
    private var threadPolicy: Policy?
    private var nextEffort: Effort?
    private enum Effort: Equatable {
        case level(String)
        /// Codex's own, which it doesn't name.
        case own
    }
    /// The level the chat asked for, which a new thread is to have too.
    private var askedEffort: String?
    private var threadModel: String?
    /// What Codex says of its effort, for `effortStanding`: the thread's, and the one of the person's Codex settings.
    private let stands = Mutex(ChatEffort.Standing(returns: true))
    /// The turn that runs, once the server has named it.
    private var turn: String?
    /// Turns that have ended, which what comes late of them does not open again.
    private var closed: Set<String> = []
    /// The person's messages whose turn the server has not named yet, oldest first. A message sent while a turn runs,
    /// or before the turn of the one before it is named, goes into that turn, as Codex 0.179.0 puts it there.
    private var sending: [(id: String, message: ChatUserMessage)] = []
    /// The message of each `turn/start` that waits for its response.
    private var starting: [CodexAppServer.RequestID: String] = [:]
    /// The message of each `turn/steer` that waits for its response.
    private var steering: [CodexAppServer.RequestID: (id: String, message: ChatUserMessage)] = [:]
    /// The messages given for the turn that runs which Codex hasn't said back: it does that as the model reads them.
    private var added: [String: ChatUserMessage] = [:]
    private var messages = 0
    /// The app's ids of its messages, and the server's items of them: both are in the transcript already.
    private var sent: Set<String> = [], own: Set<String> = []
    /// Turns of the app's whose message the server has not said back yet.
    private var unsaid: Set<String> = []
    /// The person stopped a turn that the server had not named yet.
    private var interruptOnStart = false
    /// How often the open turn's requests were tried again.
    private var retries = 0
    private var approvals: [String: Asked] = [:]
    private var questions: [String: Question] = [:]
    /// Every approval id given out, so that none is used twice.
    private var given: Set<String> = []
    private var asking = 0
    /// What came of each reasoning item in pieces, until the item is whole.
    private var reasoning: [String: Thought] = [:]
    /// The files of each file change that has started, for its approval's summary.
    private var files: [String: [String]] = [:]
    /// The MCP tools that run, for the approvals, which do not say which call they are about.
    private var tools: [String: CodexAppServer.McpToolCall] = [:]
    /// The commands that are not over, by their items, each with the thread it runs in; and those of them that have not
    /// started, as nobody has allowed them yet.
    private var running: [String: (thread: String, command: String)] = [:]
    private var unstarted: Set<String> = []
    /// Those of them that the model waits for. Codex says the tokens of a request once all that the model called in it has
    /// answered. A command that goes on has by then, after ten seconds unless the model said otherwise: a server that the
    /// turn started is waited for no longer.
    private var awaited: Set<String> = []
    /// Those that the person's Stop is to end, until they have ended, and those of them that the chat has said still run.
    private var halting: Set<String> = [], surviving: Set<String> = []
    /// Those that ran on when their turn ended: nobody waits for them, and the chat says that they still run.
    private var outliving: Set<String> = []
    /// How many turns the app has opened for a subagent that asked when none ran.
    private var asides = 0
    /// The last lines of standard error.
    private var errors: [String] = []
    /// The warnings said in this chat. Codex says some on every turn: 0.179.0 says that it has no metadata for the model
    /// with each turn/start, which is every turn for a model it does not know, as every local one.
    private var warned: Set<String> = []
    /// Warnings that came with the engine's message before its turn was named, for that turn.
    private var held: [ChatNote] = []
    private var stopping = false, ended = false
    /// Why the program ended, when it ended in an error.
    private var reason: String?
    /// The model the thread started on, or the one chosen since: a new thread starts on it.
    private var model: String?
    /// The skills `skills/list` said the project has, and the commands as the chat has them, which `commands` says
    /// outside the actor.
    private var skills: [ChatCommand] = []
    private let offered = Mutex<[ChatCommand]>([])
    /// The person asked for the compaction with /compact.
    private var compactingByHand = false
    /// A new thread of /new is being started: what came before goes once it has opened.
    private var clearing = false
    private var listing = false

    /// A request of the server's that waits for the person.
    private struct Asked {
        enum Kind: Equatable {
            /// The words of the rule Codex proposes for commands like it, when it proposes one.
            case command(amendment: [String]?)
            case fileChange
            /// Whether an MCP server's tool may run.
            case tool
        }
        let request: CodexAppServer.RequestID
        let kind: Kind
        /// The item it is about.
        let tool: String
        let turn: String
        /// What the person sees, with its options.
        let shown: ChatApproval
        /// The order it was asked in.
        let number: Int
        /// A subagent asks, from a thread of its own.
        let child: Bool
        let thread: String
        var options: [ChatApproval.Option] { shown.options }
    }

    /// Questions of the model's that wait for the person (request_user_input).
    private struct Question {
        let request: CodexAppServer.RequestID
        let turn: String
        /// The ids of its questions, in the order of the parts shown.
        let ids: [String]
        let shown: ChatQuestion
        let child: Bool
        let thread: String
    }

    /// A subagent's command, change or tool call that has started. The Chat view shows it only once the subagent asks
    /// about it: a card on its own would not say what it is about.
    private struct ChildItem {
        var item: CodexAppServer.ThreadItem
        let thread: String
        let turn: String
        var shown = false
    }
    /// The subagents' items that run, by their ids.
    private var childItems: [String: ChildItem] = [:]
    /// Commands of subagents that ran on when the turn of theirs was over. The chat has said so (see `outliving`).
    private var childServers: [String: ChildItem] = [:]
    private var crew = CodexCrew()
    /// The calls that started subagents and have a line in the chat.
    private var lined: Set<String> = []
    /// The turn that is open in the transcript for subagents alone: this thread's own turn, whose reply is over while they
    /// work on, or one of the app's, for a subagent that works or asks when no turn runs. The chat is at work until they are
    /// through: they change files, the engine is busy with them, and one that asks has its card in this turn.
    private var lingering: (id: String, end: ChatTurn.Stop)?
    /// This thread's turn waits for its subagents, by the model's own call.
    private var waitsForCrew = false
    /// What was said last of how they are.
    private var crewTold: ChatCrew?
    /// The person's Stop ends the open turn. The chat says that it has stopped once nothing of it runs any more.
    private var stops = false
    private var pursuits = 0
    /// The turns the person stopped. A subagent of one that begins only then is stopped as it does.
    private var stopped: Set<String> = []
    /// Subagents that were stopped by themselves, whose threads are still to be closed (`letGo`), and whether that is under way.
    private var letting: Set<String> = [], lettingGo = false
    /// The subagents the person stopped by themselves, for the same reason.
    private var dismissed: Set<String> = []
    /// What the open turn changed, as Codex says it as a whole and edit by edit; what it had changed before it went on in
    /// another of Codex's turns; and the edits of its subagents, which Codex says in their threads alone.
    private var turnDiff: [DiffModel]?, ownEdits: [DiffModel] = [], earlierEdits: [DiffModel] = [], childEdits: [DiffModel] = []
    /// The turns of a thread that goes on are said again: nothing of them is at work.
    private var past = false
    /// Which call of a past turn started each subagent, until its end is told.
    private var pastCalls: [String: String] = [:]
    /// The call whose steps are being said: a subagent's work belongs to the call that started it.
    private var nesting: String?
    /// The subagent's thread whose own conversation is being said.
    private var taping: String?
    private var ofChild = false

    private struct Thought {
        var text = ""
        var part: Int?
        var summaryPart: Int?
    }

    /// `connect` starts the program with the harness's words, `words`, for the chat that `start` describes.
    /// `messages` is what the ids of the person's messages begin with: one of the engine's own unless it is given.
    /// `patience` is how long a request waits for its response, and `grace` how long a stopped turn waits for Codex to
    /// say it has ended, before the program is ended.
    /// `kept`: the chat runs in the app's fence (Keep to This Folder), so Codex runs none of its own (see `kept(_:)`).
    init(messages: String? = nil, kept: Bool = false, patience: Duration = .seconds(60), grace: Duration = .seconds(5),
         connect: @escaping @Sendable (ChatStart, [String]) throws -> Connection) {
        self.connect = connect
        self.kept = kept
        self.patience = patience
        self.grace = grace
        tag = messages ?? "message-" + UUID().uuidString.prefix(8).lowercased()
        (events, continuation) = AsyncStream.makeStream(of: ChatEvent.self)
    }

    /// A chat in the window. `launch` makes the chat's launch for Codex as a new chat in the window is made, which the
    /// program then starts on pipes with `words`.
    init(launch: @escaping @Sendable (ChatStart) throws -> ChatLaunch) {
        self.init(connect: { start, words in .pipe(try ChatPipe.start(launch(start).piped(words))) })
    }

    // MARK: Commands

    func start(_ start: ChatStart) async throws {
        guard connection == nil, !ended else { throw ChatEngineError.refused("This chat has started already.") }
        guard let policy = policy(for: start.permission) else {
            throw ChatEngineError.unsupported("run in the permission mode “\(start.permission.rawValue)”")
        }
        folder = start.folder
        permission = start.permission
        model = start.model.isEmpty ? nil : start.model
        askedEffort = start.effort.flatMap { efforts.contains($0) ? $0 : nil }
        nextEffort = askedEffort.map(Effort.level)
        let connection: Connection
        do { connection = try connect(start, Self.words) } catch {
            finish(error: Self.describe(error))
            throw error
        }
        self.connection = connection
        do {
            try await connection.ready()
            let output = connection.output
            reader = Task { for await piece in output { take(piece) } }
            let hello = try await request(.initialize(.init(clientInfo: .init(name: Self.client, title: appName, version: version),
                                                            capabilities: .init(experimentalApi: true))), silence: .unread(.silent))
            switch hello {
            case .initialize(let said) where said != .init(): break
            case .failed(let error): throw Self.lost(error)
            default: throw ChatEngineError.unread(.shape)
            }
            guard write(try CodexAppServer.line(.initialized)) else { throw ChatEngineError.notRunning }
            let reply: CodexAppServer.Reply
            if let id = start.resume {
                // By its id and the chat's permission: the model and the provider stay the ones saved with the thread,
                // as `codex resume` keeps them.
                reply = try await request(.threadResume(.init(threadId: id, approvalPolicy: policy.approval, sandbox: policy.sandbox)))
            } else {
                // The provider is the launcher's `-c model_provider`, as in the terminal. The model goes here: Codex
                // takes `-m` only for its terminal, not for the app server.
                reply = try await request(.threadStart(.init(model: start.model.isEmpty ? nil : start.model, cwd: start.folder,
                                                             approvalPolicy: policy.approval, sandbox: policy.sandbox)))
            }
            // The thread opened where its response was read.
            switch reply {
            case .threadStart, .threadResume: break
            // Codex refuses a conversation that is gone, or a provider that is not set up, in its own words.
            case .failed(let error): throw error.code == CodexAppServer.RPCError.methodNotFound ? Self.lost(error) : ChatEngineError.refused(error.message)
            default: throw ChatEngineError.unread(.shape)
            }
            if ended { throw reason.map(ChatEngineError.refused) ?? ChatEngineError.notRunning }
            // A thread gone on with says the effort it was last at, not the one of Codex's settings.
            if start.resume != nil { learnEffort() }
            offerCommands()
        } catch {
            // Why, before the program goes: its end is then no longer news.
            stopping = true
            finish(error: Self.describe(error))
            await connection.stop()
            throw error
        }
    }

    /// A refusal of the app's first request: of the request itself, which this Codex does not take, or in its own words.
    private static func lost(_ error: CodexAppServer.RPCError) -> ChatEngineError { ChatUnread.refused(error.code) ? .unread(.refused) : .refused(error.message) }

    func send(_ message: ChatUserMessage) async throws { try await send(message, adding: []) }

    /// The message as a turn's input, with more input after it: a skill.
    private func send(_ message: ChatUserMessage, adding more: [CodexAppServer.UserInput]) async throws {
        guard connection != nil, !ended, let thread else { throw ChatEngineError.notRunning }
        messages += 1
        let id = "\(tag)-\(messages)"
        let model = nextModel, policy = nextPolicy, effort = nextEffort
        nextModel = nil
        nextPolicy = nil
        nextEffort = nil
        sent.insert(id)
        sending.append((id, message))
        func undo() {
            if let waiting = sending.firstIndex(where: { $0.id == id }) {
                sending.remove(at: waiting)
                // Should the turn come after all, its message is the server's to say.
                sent.remove(id)
                if sending.isEmpty {
                    interruptOnStart = false
                    say(held)
                }
            }
            if nextModel == nil { nextModel = model }
            if nextPolicy == nil { nextPolicy = policy }
            if nextEffort == nil { nextEffort = effort }
        }
        let reply: CodexAppServer.Reply
        do {
            var level: String?, back: CodexAppServer.CollaborationMode?
            switch effort {
            case .level(let next): level = next
            case .own: back = (model ?? self.model ?? threadModel).map(CodexAppServer.CollaborationMode.init)
            case nil: break
            }
            reply = try await request(.turnStart(.init(threadId: thread, input: Self.input(message) + more, model: model, effort: level, collaborationMode: back,
                                                       approvalPolicy: policy?.approval,
                                                       sandboxPolicy: kept ? .external : policy.map { .init($0.sandbox) },
                                                       clientUserMessageId: id)), carrying: id)
        } catch {
            undo()
            throw error
        }
        // The turn the response names is open already: the response was read in its place among the server's lines.
        if case .failed(let error) = reply {
            undo()
            throw ChatEngineError.refused(error.message)
        }
        if let policy { threadPolicy = policy }
    }

    /// `turn/steer`: the message joins the turn that runs, which goes on with it. Codex says it back as a user message
    /// item with the app's id (`clientId`), and refuses a turn that is a review or a compaction, or one that has ended:
    /// false then, for the caller to send it its own way.
    func steer(_ message: ChatUserMessage) async throws -> Bool {
        guard connection != nil, !ended, let thread else { throw ChatEngineError.notRunning }
        guard let turn, sending.isEmpty else {
            // The reply is over and its subagents work on: Codex takes the message as its next turn, beside them.
            guard turn == nil, sending.isEmpty, restsForCrew else { return false }
            try await send(message)
            return true
        }
        messages += 1
        let id = "\(tag)-\(messages)"
        sent.insert(id)
        let reply: CodexAppServer.Reply
        do {
            reply = try await request(.turnSteer(.init(threadId: thread, expectedTurnId: turn, input: Self.input(message), clientUserMessageId: id)),
                                      steering: (id, message))
        } catch {
            sent.remove(id)
            throw error
        }
        // The message is in the transcript by now: it was put there as the response was read, before the turn's end,
        // which may have come right after it.
        if case .failed = reply {
            sent.remove(id)
            return false
        }
        return true
    }

    /// The same as `steer`, but the message comes into the chat as the model reads it, after the step under way. Codex has no call
    /// that gives it back.
    func add(_ message: ChatUserMessage, stopping now: Bool) async throws -> ChatAdded {
        guard !now, connection != nil, !ended, let thread else { return .refused }
        guard let turn, sending.isEmpty else { return try await steer(message) ? .went : .refused }
        messages += 1
        let id = "\(tag)-\(messages)"
        sent.insert(id)
        added[id] = message
        let reply = try? await request(.turnSteer(.init(threadId: thread, expectedTurnId: turn, input: Self.input(message), clientUserMessageId: id)))
        if case .failed? = reply { added[id] = nil }
        guard reply != nil, added[id] != nil || own.contains(id) else {
            added[id] = nil
            sent.remove(id)
            return .refused
        }
        return .waits(id: id)
    }

    func interrupt() async {
        guard connection != nil, !ended else { return }
        cancelApprovals()
        cancelQuestions()
        if turn == nil, !sending.isEmpty { interruptOnStart = true }
        guard let open = turn ?? lingering?.id else { return }
        stops = true
        stopped.insert(open)
        stopped.formUnion(crew.members.compactMap(\.root))
        lingering?.end = .cancelled
        if turn != nil {
            sendInterrupt()
            if let thread { halt(in: [thread]) }
        }
        // Codex ends the turn it is told to end, and no subagent's, nor what they run.
        stopAgents(crew.members)
        // One that Codex never said who started is known by what it asked alone.
        let strangers = Set(childItems.values.filter { $0.shown && crew.agent($0.thread) == nil }.map { [$0.thread, $0.turn] })
        for one in strangers { sendInterrupt(one[1], in: one[0]) }
        halt(in: Set(strangers.map { $0[0] }))
        for (id, known) in childItems where crew.agent(known.thread) == nil { childItems[id]?.shown = false }
        pursue()
        tellCrew()
        settleLingering()
    }

    func respond(to approval: String, with option: ChatApproval.Option) async throws {
        guard let asked = approvals[approval] else { throw ChatEngineError.unknown(approval) }
        guard asked.options.contains(option) else {
            throw ChatEngineError.unsupported(option == .always ? "allow this from now on" : option == .session
                                              ? "allow this for the rest of the chat" : "answer this way")
        }
        let line: Data
        switch asked.kind {
        case .command(let amendment):
            let decision: CodexAppServer.CommandDecision = switch option {
            case .once: .accept
            case .session: .acceptForSession
            case .always: .acceptWithExecpolicyAmendment(amendment ?? [])
            case .deny: .decline
            }
            line = try CodexAppServer.answer(asked.request, command: decision)
        case .fileChange:
            let decision: CodexAppServer.FileChangeDecision = option == .deny ? .decline : option == .session ? .acceptForSession : .accept
            line = try CodexAppServer.answer(asked.request, fileChange: decision)
        case .tool:
            line = try CodexAppServer.answer(asked.request, elicitation: option == .deny ? .decline : .accept,
                                             remember: option == .session ? .session : option == .always ? .always : nil)
        }
        guard write(line) else { throw ChatEngineError.notRunning }
        approvals[approval] = nil
        if option != .deny, running[asked.tool] != nil {
            unstarted.remove(asked.tool)
            awaited.insert(asked.tool)
        }
        emit(.approvalResolved(id: approval, .chosen(option)))
        if asked.child { asks(asked.thread) }
        if option != .deny, !asked.tool.isEmpty { emit(.toolUpdated(id: asked.tool, ChatToolUpdate(status: .running))) }
        settleLingering()
    }

    /// Answers request_user_input with what was said to each part. A part with nothing is left out of the answer, which
    /// is how Codex says a question nobody answered; all left out skip the whole.
    func answer(_ question: String, with answers: [[String]]) async throws {
        guard let asked = questions[question] else { throw ChatEngineError.unknown(question) }
        var said: [String: [String]] = [:]
        for (id, words) in zip(asked.ids, answers) {
            let words = words.filter { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
            if !words.isEmpty { said[id] = words }
        }
        guard write(try CodexAppServer.answer(asked.request, userInput: said)) else { throw ChatEngineError.notRunning }
        questions[question] = nil
        emit(.questionResolved(id: question, .answered(answers)))
        if asked.child { asks(asked.thread) }
        settleLingering()
    }

    /// The person's own words go into the turn as their message (`turn/steer`), before the answer with what they had ticked:
    /// the model reads them right behind it, in the same request, and Codex's records have them. The question of a subagent,
    /// whose turn is another one, and one of a turn that takes no message have them as Codex's terminal gives a note
    /// ("user_note: …"), with the first question that has no answer. Files have no place there.
    func answer(_ question: String, saying message: ChatUserMessage, with ticked: [[String]]) async throws -> Bool {
        guard let child = questions[question]?.child else { throw ChatEngineError.unknown(question) }
        let went = child ? false : try await steer(message)
        guard went || message.attachments.isEmpty else { return false }
        // It can have gone while the message went, as with a turn that ended.
        guard let asked = questions[question] else { return went }
        var said: [String: [String]] = [:]
        for (id, words) in zip(asked.ids, ticked) where !words.isEmpty { said[id] = words }
        if !went, let place = asked.ids.first(where: { said[$0] == nil }) ?? asked.ids.last { said[place, default: []].append(Self.note + message.text) }
        guard write(try CodexAppServer.answer(asked.request, userInput: said)) else { throw ChatEngineError.notRunning }
        questions[question] = nil
        emit(.questionResolved(id: question, .said(with: ticked)))
        if asked.child { asks(asked.thread) }
        if !went { emit(.user(id: "answer:" + question, ChatUserMessage(text: message.text, answer: true))) }
        settleLingering()
        return true
    }
    /// What Codex's terminal writes before words that go with a question's answer.
    static let note = "user_note: "

    /// The efforts Codex is asked for on `turn/start`. Codex sends the word to the provider as `reasoning.effort`
    /// whatever it is, and keeps it for the turns after; `model/list` has only Codex's own models, never the local one
    /// the chat uses. These are the words every Responses server knows, and the provider decides what each does.
    static let levels = ["low", "medium", "high"]
    nonisolated let efforts = CodexAppServerEngine.levels

    /// Codex goes back by whole turns (`thread/revert`), and leaves the files.
    nonisolated var rewinding: ChatRewinding { [.conversation, .turns] }

    func rewind(before message: String, turn: String, files: Bool) async throws {
        guard let thread else { throw ChatEngineError.notRunning }
        guard self.turn == nil, crew.working.isEmpty else { throw ChatEngineError.refused("Wait for the turn to end, then send the message again.") }
        if files { throw ChatEngineError.unsupported("put the files back") }
        let reply = try await request(.threadRevert(.init(threadId: thread, beforeTurnId: turn)))
        if case .failed(let error) = reply { throw ChatEngineError.refused(error.message) }
    }

    /// From the next turn on, as the model.
    func setEffort(_ effort: String?) async throws {
        guard connection != nil, !ended else { throw ChatEngineError.notRunning }
        if let effort, !efforts.contains(effort), effort != effortStanding.now { throw ChatEngineError.unsupported("think at “\(effort)”") }
        let next = effort ?? effortStanding.own
        askedEffort = effort
        nextEffort = next.map(Effort.level) ?? .own
        stands.withLock { $0.now = next }
    }
    nonisolated var effortStanding: ChatEffort.Standing { stands.withLock { $0 } }

    /// The effort of the person's Codex settings, which a new thread has. Nothing else of them is read.
    private func learnEffort() {
        Task {
            guard case .unknown(let read)? = try? await request(.call("config/read", .object(["includeLayers": .bool(false), "cwd": .string(folder)]))) else { return }
            let own = read["config"]?["model_reasoning_effort"]?.string.flatMap { ChatHistory.plain($0) ? $0 : nil }
            guard let own, stands.withLock({ stands in
                defer { stands.own = own }
                return stands.own != own
            }) else { return }
            emit(.session(id: nil, model: nil, permission: nil))
        }
    }

    /// From the next turn on: `turn/start` carries it, and Codex keeps it for the turns after.
    func setModel(_ model: String) async throws {
        guard connection != nil, !ended else { throw ChatEngineError.notRunning }
        nextModel = model
        self.model = model
        emit(.session(id: nil, model: model, permission: nil))
    }

    /// From the next turn on, as the model.
    func setPermission(_ permission: ChatPermission) async throws {
        guard connection != nil, !ended else { throw ChatEngineError.notRunning }
        guard let policy = policy(for: permission) else {
            throw ChatEngineError.unsupported("run in the permission mode “\(permission.rawValue)”")
        }
        let changes = permission != self.permission
        nextPolicy = policy
        self.permission = permission
        emit(.session(id: nil, model: nil, permission: permission))
        // The header says the new mode at once, and the turn that runs goes on in the one it began in.
        if changes, turn != nil {
            emit(.notice(id: nil, ChatNote(level: .info, text: "\(ChatPermissionMode.named(permission, harness: harness).title) counts from your next message. The turn that runs keeps the mode it began in.")))
        }
    }

    /// Whether the mode was changed since the last turn, so that a turn which does not carry it would run in the one
    /// before: `review/start` has no room for it, and Codex's request that changes a thread between turns
    /// (`thread/settings/update`) is experimental. The chat starts the program again then, on the same thread.
    var waitsForTurn: Bool { nextPolicy.map { $0 != threadPolicy } ?? false }
    /// The model chosen for the next turn, which a program that starts again does not know: a thread keeps its own.
    var chosenModel: String? { nextModel }

    // MARK: Commands of Codex's terminal

    /// What the app does with Codex's requests for the commands of its terminal, its skills and its prompt files (see
    /// `ChatCommand.codex`).
    nonisolated var commands: [ChatCommand] { offered.withLock { $0 } }

    /// The folder of the person's prompt files: `$CODEX_HOME/prompts`, else `~/.codex/prompts`.
    static var prompts: URL {
        let home = ProcessInfo.processInfo.environment["CODEX_HOME"].map { URL(fileURLWithPath: $0) }
            ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".codex")
        return home.appendingPathComponent("prompts")
    }

    private func offerCommands() {
        let now = ChatCommand.codex + skills + ChatCommand.codexPrompts(in: Self.prompts)
        guard offered.withLock({ $0 }) != now else { return }
        offered.withLock { $0 = now }
        emit(.commands(now))
    }

    /// Asks Codex for the project's skills, once the menu that lists them is opened: they are said with the commands.
    func listSkills() async {
        guard !listing else { return }
        listing = true
        defer { listing = false }
        guard !folder.isEmpty, case .unknown(let answer)? = try? await request(.call("skills/list", .object(["cwds": .array([.string(folder)])])))
        else { return }
        skills = ChatCommand.codexSkills(answer)
        offerCommands()
    }

    /// Codex's app server runs no commands of its own: each is one of its requests, or a message.
    func run(_ command: ChatCommand, arguments: String) async throws {
        guard connection != nil, !ended, let thread else { throw ChatEngineError.notRunning }
        let words = arguments.trimmingCharacters(in: .whitespacesAndNewlines)
        switch command.name {
        case "compact":
            compactingByHand = true
            do { try settle(await request(.call("thread/compact/start", .object(["threadId": .string(thread)])))) } catch {
                compactingByHand = false
                throw error
            }
        case "new", "clear":
            try await startThread()
        case "init":
            try await send(ChatUserMessage(text: ChatCommand.codexInit))
        default:
            if command.kind == .skill, let path = command.path {
                // As Codex's terminal sends a skill: its name in the words, and the skill as an input of its own.
                let skill: CodexAppServer.JSON = .object(["type": .string("skill"), "name": .string(command.name), "path": .string(path)])
                try await send(ChatUserMessage(text: "$" + command.name + (words.isEmpty ? "" : " " + words)), adding: [.other(skill)])
            } else if command.name.hasPrefix("prompts:"), let path = command.path {
                guard let text = try? String(contentsOfFile: path, encoding: .utf8) else {
                    throw ChatEngineError.refused("The prompt file \(shortened(path)) could not be read.")
                }
                try await send(ChatUserMessage(text: ChatCommand.expand(prompt: ChatCommand.body(text), arguments: words)
                    .trimmingCharacters(in: .whitespacesAndNewlines)))
            } else {
                try await send(ChatUserMessage(text: command.line(words)))
            }
        }
    }

    /// /new: a new thread in the same folder, on the same model and in the same mode. The conversation so far goes
    /// once the thread has opened.
    private func startThread() async throws {
        guard turn == nil, sending.isEmpty, crew.working.isEmpty else { throw ChatEngineError.refused("Stop the turn that runs before starting a new thread.") }
        guard let policy = nextPolicy ?? policy(for: permission) else {
            throw ChatEngineError.unsupported("run in the permission mode “\(permission.rawValue)”")
        }
        clearing = true
        defer { clearing = false }
        nextEffort = askedEffort.map(Effort.level)
        let reply = try await request(.threadStart(.init(model: nextModel ?? model, cwd: folder, approvalPolicy: policy.approval, sandbox: policy.sandbox)))
        switch reply {
        case .threadStart: break
        case .failed(let error): throw ChatEngineError.refused(error.message)
        default: throw ChatEngineError.refused("Codex did not say which thread it opened.")
        }
    }

    /// /review: Codex's reviewer on the changes `target` names, in a turn of the thread (`review/start`):
    /// `{"type": "uncommittedChanges"}`, `{"type": "baseBranch", "branch": …}`, `{"type": "commit", "sha": …}` or
    /// `{"type": "custom", "instructions": …}`. It runs in the mode the thread has (see `waitsForTurn`), on
    /// its model.
    func review(_ target: CodexAppServer.JSON) async throws {
        guard connection != nil, !ended, let thread else { throw ChatEngineError.notRunning }
        try settle(await request(.call("review/start", .object(["threadId": .string(thread), "target": target]))))
    }

    /// A new name for the thread. Codex says it back with `thread/name/updated`.
    func rename(_ name: String) async throws {
        guard connection != nil, !ended, let thread else { throw ChatEngineError.notRunning }
        try settle(await request(.call("thread/name/set", .object(["threadId": .string(thread), "name": .string(name)]))))
    }

    /// One of the app server's other requests, by its method, for the Chat view's panels: its result as it came.
    func call(_ method: String, _ params: CodexAppServer.JSON = .object([:])) async throws -> CodexAppServer.JSON {
        let reply = try await request(.call(method, params))
        try settle(reply)
        if case .unknown(let result) = reply { return result }
        return .null
    }

    /// Throws Codex's words for a request it refused.
    private func settle(_ reply: CodexAppServer.Reply) throws {
        if case .failed(let error) = reply { throw ChatEngineError.refused(error.message) }
    }

    func stop() async {
        guard !ended else { return }
        guard let connection else { return finish(error: nil) }
        stopping = true
        cancelApprovals()
        cancelQuestions()
        await connection.stop()
        finish(error: nil)
    }

    // MARK: Hooks that wait for trust

    /// The thread's hooks that Codex runs only once the person trusts them (`hooks/list`), as its terminal asks "Hooks
    /// need review" as it starts (see `ChatHookTrust`). Empty when none wait, or Codex did not say.
    func hooksToReview() async -> [ChatHookTrust.Hook] {
        guard connection != nil, !ended, let thread,
              case .unknown(let listed)? = try? await request(.call("hooks/list", .object(["threadId": .string(thread)])))
        else { return [] }
        return ChatHookTrust.codex(listed)
    }

    /// Trusts the hooks as Codex's Trust all and continue does: Codex writes their hashes into the person's
    /// `config.toml` with its own `config/batchWrite`, and the thread runs them from its next turn on.
    func trustHooks(_ hooks: [ChatHookTrust.Hook]) async throws {
        guard connection != nil, !ended else { throw ChatEngineError.notRunning }
        guard !hooks.isEmpty else { return }
        if case .failed(let error) = try await request(.call("config/batchWrite", ChatHookTrust.codexTrust(hooks))) {
            throw ChatEngineError.refused(error.message)
        }
    }

    // MARK: Requests

    /// Sends a request and waits for its response, which comes in its place among the server's lines, for `patience`
    /// at most, or for `limit`. `carrying` is the id of the person's message a `turn/start` carries, and `steering` the
    /// message of a `turn/steer`. `silence` is the error of one that has none.
    private func request(_ request: CodexAppServer.ClientRequest, silence: ChatEngineError = .refused("Codex did not answer in time."), within limit: Duration? = nil,
                         carrying message: String? = nil,
                         steering steered: (id: String, message: ChatUserMessage)? = nil) async throws -> CodexAppServer.Reply {
        guard let connection, !ended else { throw reason.map(ChatEngineError.refused) ?? ChatEngineError.notRunning }
        let (id, line) = try correlator.send(request)
        if let message { starting[id] = message }
        if let steered { steering[id] = steered }
        let patience = limit ?? patience
        return try await withCheckedThrowingContinuation { waiter in
            waiters[id] = waiter
            if !connection.send(Self.message(line)) {
                waiters[id] = nil
                starting[id] = nil
                steering[id] = nil
                waiter.resume(throwing: ChatEngineError.notRunning)
                return
            }
            Task {
                try? await Task.sleep(for: patience)
                expire(id, silence)
            }
        }
    }

    /// A request that has had no response in time. A response that comes after it opens its turn, but places no message.
    private func expire(_ id: CodexAppServer.RequestID, _ silence: ChatEngineError) {
        guard let waiter = waiters.removeValue(forKey: id) else { return }
        starting[id] = nil
        steering[id] = nil
        waiter.resume(throwing: silence)
    }

    /// Writes a line that waits for nothing: a notification, an answer, an interrupt.
    @discardableResult private func write(_ line: Data) -> Bool {
        guard let connection, !ended else { return false }
        return connection.send(Self.message(line))
    }

    private func sendInterrupt(_ turn: String, in thread: String) {
        if let (_, line) = try? correlator.send(.turnInterrupt(.init(threadId: thread, turnId: turn))) { write(line) }
    }
    private func sendInterrupt() {
        guard let thread, let turn else { return }
        sendInterrupt(turn, in: thread)
        let grace = grace
        Task {
            try? await Task.sleep(for: grace)
            await overdue(turn)
        }
    }

    // MARK: Commands that outlive a stopped turn

    /// Ends the commands that a stopped turn waited for. `turn/interrupt` ends the turn alone: a command that has started
    /// runs on, as what Codex calls a background terminal. One that the model waited for no longer, such as a server the
    /// chat started, is left alone.
    private func halt(in threads: Set<String>) {
        let ids = awaited.filter { id in running[id].map { threads.contains($0.thread) } ?? false }
        awaited.subtract(ids)
        halting.formUnion(ids)
        for (thread, ids) in Dictionary(grouping: ids, by: { running[$0]?.thread ?? "" }) { Task { await end(Set(ids), in: thread) } }
    }

    private func end(_ ids: Set<String>, in thread: String) async {
        let clock = ContinuousClock(), limit = clock.now + haltPatience
        var asked: Set<String> = [], listed = true
        while listed, !ended, !halting.isDisjoint(with: ids), clock.now < limit {
            // An older Codex has no such list.
            guard case .unknown(let said)? = try? await request(.call("thread/backgroundTerminals/list", .object(["threadId": .string(thread)])), within: haltPatience) else { listed = false; break }
            for one in said["data"]?.array ?? [] {
                guard let id = one["itemId"]?.string, ids.contains(id), halting.contains(id), let process = one["processId"], asked.insert(id).inserted else { continue }
                _ = try? await request(.call("thread/backgroundTerminals/terminate", .object(["threadId": .string(thread), "processId": process])), within: haltPatience)
            }
            if !halting.isDisjoint(with: ids) { try? await Task.sleep(for: .milliseconds(150)) }
        }
        // One that had not started ends with the turn, and Codex says so at once.
        if !listed { await over(ids, within: haltPatience / 5) }
        for id in ids where halting.contains(id) && !ended {
            guard let command = running[id]?.command else { continue }
            if await endProcesses(of: id) { endedByHand.insert(id); continue }
            surviving.insert(id)
            // A subagent's has no line of its own, unless it asked: the note says it.
            if thread == self.thread || childItems[id]?.shown == true || childServers[id] != nil { nested(thread) { emit(.toolUpdated(id: id, ChatToolUpdate(status: .runsOn))) } }
            emit(.notice(id: "runs:" + id, ChatNote(level: .warning, text: "Codex ended the turn, but this command still runs: \(Self.brief(command))", running: id)))
        }
        settleLingering()
    }
    /// How long Codex has for ending a command before the app ends its processes.
    private var haltPatience: Duration { min(patience, .seconds(6)) }

    /// Waits until Codex has said of these commands that they are over.
    private func over(_ ids: Set<String>, within patience: Duration) async {
        let clock = ContinuousClock(), limit = clock.now + patience
        while !ended, !halting.isDisjoint(with: ids), clock.now < limit { try? await Task.sleep(for: .milliseconds(50)) }
    }
    private func endProcesses(of id: String) async -> Bool {
        guard let connection, let command = running[id]?.command else { return true }
        return await connection.end(Self.shown(command))
    }

    /// Stop on a command that runs on, on its line or on the note that says so; or on a subagent.
    func end(command id: String) async -> Bool {
        let agents = crew.agent(id).map { [$0] } ?? crew.started(by: id)
        if !agents.isEmpty { return await end(agents) }
        guard let one = running[id] else { return true }
        halting.insert(id)
        pressed.insert(id)
        await end([id], in: one.thread)
        guard surviving.contains(id) else { return true }
        // Codex may not have said yet that it is over.
        guard running[id] == nil || endedByHand.contains(id) else { return false }
        surviving.remove(id)
        emit(.toolUpdated(id: id, ChatToolUpdate(status: .cancelled)))
        emit(.notice(id: "runs:" + id, ChatNote(level: .info, text: "Stopped: \(Self.brief(one.command))")))
        return true
    }

    // MARK: Subagents that are stopped

    /// Tells Codex to end the subagents and what they run. Codex answers for one that has ended by then that it has no turn
    /// to interrupt, which is as well. A command of theirs goes on without its turn, so that is ended by itself.
    private func stopAgents(_ agents: [CodexCrew.Agent]) {
        guard !agents.isEmpty else { return }
        for agent in agents { if let turn = agent.turn { sendInterrupt(turn, in: agent.thread) } }
        for agent in agents where !agent.closed {
            if let (_, line) = try? correlator.send(.call("thread/backgroundTerminals/clean", .object(["threadId": .string(agent.thread)]))) { write(line) }
        }
        let threads = Set(agents.map(\.thread)), ids = running.filter { threads.contains($0.value.thread) && !unstarted.contains($0.key) }.map(\.key)
        awaited.subtract(ids)
        halting.formUnion(ids)
        for (thread, ids) in Dictionary(grouping: ids, by: { running[$0]?.thread ?? "" }) {
            Task {
                await over(Set(ids), within: again)
                // An older Codex doesn't know the request.
                await end(Set(ids), in: thread)
            }
        }
    }
    /// How long after a Stop it is said again, to subagents that began as it was: Codex may have had no turn to end yet.
    private var again: Duration { min(.seconds(1), grace / 2) }

    /// Sees a Stop through: it is said once more to subagents that still work, and a Codex whose subagents work on all the
    /// same is ended, which ends them.
    private func pursue() {
        pursuits += 1
        let number = pursuits, again = again, grace = grace
        Task {
            try? await Task.sleep(for: again)
            guard stops, number == pursuits, !ended else { return }
            leaveUnbegun()
            stopAgents(crew.working)
            settleLingering()
            try? await Task.sleep(for: grace)
            guard stops, number == pursuits, !ended, !stopping, !crew.working.isEmpty else { return }
            emit(.notice(id: nil, ChatNote(level: .warning, text: "Codex did not stop its subagents, so its program was ended. The next message goes on with the conversation.")))
            await stop()
        }
    }
    /// A subagent that has a thread and never began is waited for no longer. Should it begin after all, that is heard.
    private func leaveUnbegun() {
        for agent in crew.working where agent.state == .starting {
            if let left = crew.ended(nil, in: agent.thread, as: .stopped) { tell(left) }
        }
    }

    /// Stop beside a subagent: it ends with all it started, and the turn goes on without it.
    private func end(_ agents: [CodexCrew.Agent]) async -> Bool {
        let clock = ContinuousClock()
        for agent in agents { dismissed.insert(agent.thread) }
        for _ in 0 ..< 2 {
            stopAgents(agents.flatMap { crew.below($0.thread) }.filter { !$0.state.ended })
            let limit = clock.now + max(again, grace / 2)
            while !ended, clock.now < limit {
                if !agents.contains(where: { crew.below($0.thread).contains { !$0.state.ended } }) {
                    letGo(agents)
                    return true
                }
                try? await Task.sleep(for: .milliseconds(20))
            }
        }
        guard !ended, let first = agents.first else { return true }
        emit(.notice(id: nil, ChatNote(level: .warning, text: "Codex did not stop this subagent, and it still works: \(Self.brief(first.task)). Stop ends all of them.")))
        return false
    }

    /// For Codex a subagent whose turn was interrupted may still go on: a model that waits for it by its own call waits up to
    /// the call's time limit, a minute or an hour. Only a closed thread is an end to it. So the thread is archived, which
    /// closes it, and the model reads first who stopped it. Several Stops at once, as by Stop All, are said in one.
    private func letGo(_ agents: [CodexCrew.Agent]) {
        letting.formUnion(agents.map(\.thread))
        guard !letting.isEmpty, !lettingGo else { return }
        lettingGo = true
        Task {
            for _ in 0 ..< 20 {
                try? await Task.sleep(for: .milliseconds(50))
                if !crew.working.contains(where: { dismissed.contains($0.thread) }) { break }
            }
            let gone = crew.agents(of: letting)
            (letting, lettingGo) = ([], false)
            guard !ended, !stopping, !stops else { return }
            let waited = turn
            // Who started them is told: the main agent, or the subagent whose own they were.
            for parent in Set(gone.compactMap(\.parent)).sorted() {
                guard let working = parent == thread ? turn : crew.agent(parent)?.turn, let words = Self.note(on: gone.filter { $0.parent == parent }.map(\.thread)) else { continue }
                messages += 1
                let id = "\(tag)-\(messages)"
                sent.insert(id)
                if let (_, line) = try? correlator.send(.turnSteer(.init(threadId: parent, expectedTurnId: working, input: Self.input(ChatUserMessage(text: words)), clientUserMessageId: id))) { write(line) }
            }
            for agent in gone.flatMap({ crew.below($0.thread) }) where agent.state.ended && !agent.closed {
                crew.closed(agent.thread)
                if let (_, line) = try? correlator.send(.call("thread/archive", .object(["threadId": .string(agent.thread)]))) { write(line) }
            }
            // A Codex that doesn't close it: the chat says why it goes on waiting.
            guard waited != nil, waitsForCrew else { return }
            try? await Task.sleep(for: again + again)
            guard !ended, !stops, turn == waited, waitsForCrew, crew.working.isEmpty else { return }
            emit(.notice(id: nil, ChatNote(level: .info, text: "Codex still waits for what you stopped, for as long as its model said. Stop ends the turn.")))
        }
    }
    /// What a model reads of subagents that the person stopped. Codex takes it in the person's name, so it says whose it is, and
    /// nothing in it was written by a model: a task's own words could say more in that name. The subagents go by the ids that
    /// Codex gave them, which the model has from the calls that started them. Nil for an id of another form.
    static func note(on threads: [String]) -> String? {
        guard !threads.isEmpty, threads.allSatisfy(plain) else { return nil }
        let (head, tail) = threads.count == 1 ? noteOnOne : noteOnMore
        return head + threads.joined(separator: ", ") + tail
    }
    /// Whether a message in the person's name is that note, from its first word to its last. The chat doesn't show it. What a
    /// person writes about it, or with it, is theirs.
    static func isNote(_ text: String) -> Bool {
        [noteOnOne, noteOnMore].contains { head, tail in
            text.count > head.count + tail.count && text.hasPrefix(head) && text.hasSuffix(tail) && text.dropFirst(head.count).dropLast(tail.count).components(separatedBy: ", ").allSatisfy(plain)
        }
    }
    private static func plain(_ id: String) -> Bool { (1 ... 80).contains(id.utf8.count) && id.utf8.allSatisfy { (48 ... 57).contains($0) || (65 ... 90).contains($0) || (97 ... 122).contains($0) || $0 == 45 } }
    private static let whose = "Note from Shellstar, the app that runs this chat. The person did not write it. The person stopped the subagent"
    private static let noteOnOne = (whose + " with the agent_id ", ". It is shut down and will not report. Go on without it.")
    private static let noteOnMore = (whose + "s with the agent_ids ", ". They are shut down and will not report. Go on without them.")

    /// Commands whose processes the app has ended, and those whose own Stop the person pressed.
    private var endedByHand: Set<String> = [], pressed: Set<String> = []

    /// A command is over, and what comes of it is said before its end is: one whose own Stop was pressed reads Stopped,
    /// however it ended and whether Codex says that before or after it answers the Stop. One that ended with a stopped turn
    /// does too, unless it got to its end all the same: then it is finished.
    private func over(_ command: CodexAppServer.CommandExecution, said: Bool = true) {
        running[command.id] = nil
        awaited.remove(command.id)
        endedByHand.remove(command.id)
        unstarted.remove(command.id)
        let halted = halting.remove(command.id) != nil, outlived = outliving.remove(command.id) != nil
        let stopped = pressed.remove(command.id) != nil || (halted ? command.status != .completed || (command.exitCode ?? 0) != 0 : outlived && Self.signalled(command.exitCode))
        if surviving.remove(command.id) != nil {
            emit(.notice(id: "runs:" + command.id, ChatNote(level: .info, text: (stopped ? "Stopped: " : "It has ended by now: ") + Self.brief(command.command))))
        }
        if stopped, said { emit(.toolUpdated(id: command.id, ChatToolUpdate(stopped: true))) }
    }
    /// Whether a command was ended from outside, by the number it ended with: Codex says a signal's as a shell does, or -1.
    static func signalled(_ exit: Int?) -> Bool { exit.map { $0 < 0 || $0 > 128 } ?? false }
    /// A command's first line, short enough for a line in the chat.
    private static func brief(_ command: String) -> String {
        let line = TerminalText.plain(String(shown(command).split(separator: "\n").first ?? ""), limit: 200)
        return line.count > 80 ? line.prefix(79) + "…" : line
    }

    /// A stopped turn that Codex has not ended in time: the program is ended, as Ctrl+C ends Claude Code's, and the
    /// next message goes on with the thread in a new one.
    private func overdue(_ stopped: String) async {
        guard turn == stopped, !ended, !stopping else { return }
        emit(.notice(id: nil, ChatNote(level: .warning, text: "Codex did not stop the turn, so its program was ended. The next message goes on with the conversation.")))
        await stop()
    }

    /// Answers every approval that waits with `cancel`, which stops its turn, in the order they were asked.
    private func cancelApprovals() {
        for (id, asked) in approvals.sorted(by: { $0.value.number < $1.value.number }) {
            let line = switch asked.kind {
            case .command: try? CodexAppServer.answer(asked.request, command: .cancel)
            case .fileChange: try? CodexAppServer.answer(asked.request, fileChange: .cancel)
            case .tool: try? CodexAppServer.answer(asked.request, elicitation: .cancel)
            }
            if let line { write(line) }
            emit(.approvalResolved(id: id, .cancelled))
        }
        approvals = [:]
    }

    /// Questions that wait are not answered: Codex lets go of them itself when their turn stops.
    private func cancelQuestions() {
        for id in questions.keys.sorted() { emit(.questionResolved(id: id, .cancelled)) }
        questions = [:]
    }

    // MARK: What the program says

    private func take(_ piece: ChatPipe.Output) {
        guard !ended else { return }
        switch piece {
        case .line(let data): read(CodexAppServer.read(data))
        // Only a person reads these, and only when the program ends in an error.
        case .errorLine(let text):
            if let note = ChatLaunch.leftOut(text, harness: "codex") { emit(.notice(id: nil, note)); return }
            errors.append(text)
            if errors.count > Self.errorLines { errors.removeFirst() }
        case .overlong(let length):
            emit(.notice(id: nil, ChatNote(level: .warning, text: "Codex sent a line of \(length / (1 << 20)) MB, too long to read. It was passed over.")))
        case .ended(let status): exited(status)
        }
    }

    private func read(_ incoming: CodexAppServer.Incoming) {
        switch incoming {
        case .unreadable: break
        case .response, .failure:
            guard let settled = correlator.settle(incoming) else { return }
            // A thread or a turn opens here, before the lines that come after its response, whatever waits for it.
            switch settled.reply {
            case .threadStart(let opened): open(opened, new: true)
            case .threadResume(let opened): open(opened, new: false)
            case .turnStart(let started): placed(started.turn.id, by: settled.id)
            case .failed: steering[settled.id] = nil
            default:
                // The steered message goes into the turn here, before the lines that come after the response: its end may
                // be the next one, and the message would then begin a turn that never ends.
                if let steered = steering.removeValue(forKey: settled.id) { joined(steered.id, steered.message) }
            }
            waiters.removeValue(forKey: settled.id)?.resume(returning: settled.reply)
        case .notification(let notification):
            if let name = notification.unread { emit(.unread(name)) }
            notify(notification)
        case .request(let id, let request):
            if case .unknown(let method, _) = request { emit(.unread(.init(.request, method))) }
            asked(id, request)
        }
    }

    private func notify(_ notification: CodexAppServer.ServerNotification) {
        switch notification {
        case .turnStarted(let event):
            guard ours(event.threadId) else { return childBegan(event) }
            join(event.turn.id)
        case .turnCompleted(let event):
            guard ours(event.threadId) else { return childEnded(event.turn, thread: event.threadId) }
            close(event.turn)
        case .itemStarted(let event):
            if case .commandExecution(let command) = event.item, command.status == .inProgress {
                running[command.id] = (event.threadId, command.command)
                awaited.insert(command.id)
            }
            guard ours(event.threadId) else { return childStarted(event.item, thread: event.threadId, turn: event.turnId, began: event.startedAtMs) }
            join(event.turnId)
            started(event.item, turn: event.turnId, began: event.startedAtMs)
        case .itemCompleted(let event):
            guard ours(event.threadId) else {
                if case .commandExecution(let command) = event.item {
                    // One that has no line in the chat says nothing there of its end.
                    let shown = childItems[command.id]?.shown == true || childServers[command.id]?.shown == true
                    nested(event.threadId) { over(command, said: shown) }
                }
                childFinished(event.item, thread: event.threadId, turn: event.turnId)
                // A Stop waits for what the subagents ran, too.
                settleLingering()
                return
            }
            join(event.turnId)
            if case .commandExecution(let command) = event.item { over(command) }
            finished(event.item, turn: event.turnId)
            settleLingering()
        case .agentMessageDelta(let delta):
            guard ours(delta.threadId) else { return tape(delta.threadId) { emit(.textDelta(id: delta.itemId, delta.delta)) } }
            join(delta.turnId)
            emit(.textDelta(id: delta.itemId, delta.delta))
        case .planDelta(let delta):
            guard ours(delta.threadId) else { return }
            join(delta.turnId)
            emit(.textDelta(id: ChatText.planID(delta.itemId), delta.delta))
        case .reasoningSummaryTextDelta(let delta):
            guard ours(delta.threadId) else { return tape(delta.threadId) { think(delta, summary: true) } }
            join(delta.turnId)
            think(delta, summary: true)
        case .reasoningTextDelta(let delta):
            guard ours(delta.threadId) else { return tape(delta.threadId) { think(delta, summary: false) } }
            join(delta.turnId)
            think(delta, summary: false)
        case .commandOutputDelta(let delta):
            guard ours(delta.threadId) else { return tape(delta.threadId) { emit(.toolOutputDelta(id: delta.itemId, delta.delta)) } }
            join(delta.turnId)
            emit(.toolOutputDelta(id: delta.itemId, delta.delta))
        case .fileChangePatchUpdated(let event):
            guard ours(event.threadId) else {
                if childItems[event.itemId] != nil { files[event.itemId] = event.changes.map(\.path) }
                return
            }
            join(event.turnId)
            files[event.itemId] = event.changes.map(\.path)
            emit(.toolUpdated(id: event.itemId, ChatToolUpdate(title: title(event.changes.map(\.path)), diffs: Self.diffs(event.changes),
                                                              locations: event.changes.map { ChatLocation(path: $0.path) })))
        case .mcpToolCallProgress(let event):
            guard ours(event.threadId) else { return }
            join(event.turnId)
            emit(.toolOutputDelta(id: event.itemId, event.message + "\n"))
        case .turnPlanUpdated(let event):
            guard ours(event.threadId) else { return }
            join(event.turnId)
            emit(.plan(id: "plan:" + event.turnId, Self.todos(event.plan)))
        case .turnDiffUpdated(let event):
            guard ours(event.threadId) else { return }
            join(event.turnId)
            turnDiff = earlierEdits + DiffModel.parse(event.diff)
            sayDiff()
        case .tokenUsageUpdated(let event):
            awaited = awaited.filter { running[$0]?.thread != event.threadId }
            guard ours(event.threadId) else { return }
            join(event.turnId)
            emit(.usage(Self.usage(event.tokenUsage)))
        case .serverRequestResolved(let event):
            // Answered elsewhere, or no longer asked, as when its turn was stopped.
            if let (id, asked) = questions.first(where: { $0.value.request == event.requestId }) {
                questions[id] = nil
                emit(.questionResolved(id: id, .cancelled))
                if asked.child { asks(asked.thread) }
            }
            if let (id, asked) = approvals.first(where: { $0.value.request == event.requestId }) {
                approvals[id] = nil
                emit(.approvalResolved(id: id, .cancelled))
                if asked.child { asks(asked.thread) }
            }
            settleLingering()
        case .error(let event):
            // Why a subagent's turn failed is with the turn's end.
            guard ours(event.threadId) else {
                if event.willRetry, crew.does("Trying again: " + event.error.message, in: event.threadId) { asks(event.threadId) }
                return
            }
            failed(event)
        case .warning(let warning):
            guard warning.threadId.map(ours) ?? true, warned.insert(warning.message).inserted else { return }
            // Codex says it before its answer to turn/start: it goes in the turn, after the person's message.
            let note = ChatNote(level: .warning, text: Self.plain(warning: warning.message))
            if !sending.isEmpty { held.append(note) } else { emit(.notice(id: nil, note)) }
        // The thread's own state follows from its turns and approvals, and the reasoning's parts from their deltas.
        case .unknown("thread/name/updated", let params):
            guard let id = params["threadId"]?.string, ours(id), let name = params["threadName"]?.string else { return }
            emit(.title(name))
        // The model types into a command that goes on, or waits for it again.
        case .unknown("item/commandExecution/terminalInteraction", let params):
            if let id = params["itemId"]?.string, running[id] != nil { awaited.insert(id) }
        case .unknown("skills/changed", _):
            Task { await listSkills() }
        case .threadStatusChanged(let event):
            guard !ours(event.threadId), let turn = crew.agent(event.threadId)?.turn, event.status.type != "active" else { return }
            // The turn's end comes with it. Should it not, the subagent holds the chat no longer.
            let grace = grace, state: CodexCrew.State = event.status.type == "systemError" ? .failed(nil) : .done
            Task {
                try? await Task.sleep(for: grace, clock: .suspending)
                childEnded(turn, thread: event.threadId, as: state)
            }
        case .threadStarted, .reasoningSummaryPartAdded, .unknown: break
        }
    }

    /// Whether a notification is about this chat's thread. A subagent has a thread of its own: the Chat view shows what it
    /// asks the person, and that it works.
    private func ours(_ id: String) -> Bool { thread == nil || thread == id }

    // MARK: Subagents

    /// A subagent is at work: one that a call started, or whose turn says that it works for a turn of this thread's.
    private func childBegan(_ event: CodexAppServer.TurnEvent) {
        let thread = event.threadId, root = event.turn.rootTurnId
        guard crew.agent(thread) != nil || root.map({ $0 == turn || closed.contains($0) }) == true else { return }
        dismissed.remove(thread)
        crew.began(event.turn.id, in: thread, root: root ?? turn)
        guard let agent = crew.agent(thread) else { return }
        tape(thread) { emit(.turnStarted(id: event.turn.id)) }
        // It began as the person stopped what it belongs to.
        if agent.root.map(stopped.contains) == true || agent.parent.map(dismissed.contains) == true { return stopAgents([agent]) }
        if turn == nil, lingering == nil { openAside() }
        tell(agent)
        tellCrew()
    }

    /// The line of the call that started a subagent: it still works, or how it ended and with what words. What a subagent
    /// started itself has no line in the main conversation.
    private func tell(_ agent: CodexCrew.Agent) {
        show(agent)
        guard let call = agent.call, agent.parent == thread, lined.contains(call) else { return }
        let words: String? = switch agent.state {
        case .done: agent.says
        case .failed(let why): why
        case .starting, .working, .stopped: nil
        }
        if let words, !words.isEmpty { emit(.toolOutputDelta(id: call, words + "\n")) }
        // A call may start several.
        let all = crew.started(by: call)
        let failed = all.contains { if case .failed = $0.state { true } else { false } }
        let status: ChatToolCall.Status = all.contains { !$0.state.ended } ? .runsOn : failed ? .failed : all.contains { $0.state == .stopped } ? .cancelled : .done
        emit(.toolUpdated(id: call, ChatToolUpdate(status: status)))
    }

    /// Says what `say` says as a subagent's own, in a conversation of its thread: for the page that shows it, and nothing of it in the
    /// chat's column.
    private func tape(_ thread: String, _ say: () -> Void) {
        guard crew.agent(thread) != nil, !stopping else { return }
        let child = ofChild
        (taping, ofChild) = (thread, true)
        say()
        (taping, ofChild) = (nil, child)
    }
    private func tape(_ item: CodexAppServer.ThreadItem, in thread: String, turn: String, whole: Bool, began: Int? = nil) {
        tape(thread) {
            switch item {
            // What it was told is with the call that did.
            case .userMessage: break
            case .contextCompaction(let id): emit(.compaction(id: id, ChatCompaction(automatic: true, done: whole)))
            case .unknown("collabAgentToolCall", let raw):
                guard let id = raw["id"]?.string, raw["tool"]?.string == "spawnAgent" else { break }
                let prompt = raw["prompt"]?.string ?? ""
                emit(.toolStarted(id: id, name: Self.spawning, kind: .other, title: Self.task(prompt)))
                emit(.toolInput(id: id, Self.text(.object(["prompt": .string(prompt)]))))
                emit(whole ? .toolFinished(id: id, output: nil, failed: raw["status"]?.string == "failed") : .toolUpdated(id: id, ChatToolUpdate(status: .running)))
            case .unknown: break
            default: if whole { finished(item, turn: turn) } else { started(item, turn: turn, began: began) }
            }
        }
    }

    /// The subagent as the chat's list has it (`ChatAgent`), one that another subagent started too: it stands with the call of
    /// the main conversation that its work belongs to.
    private func show(_ agent: CodexCrew.Agent) {
        guard let call = crew.call(of: agent.thread, in: thread), lined.contains(call) else { return }
        var words = agent.says
        let state: ChatAgent.State
        switch agent.state {
        case .starting, .working: (state, words) = (.working, nil)
        case .done: state = .done
        case .failed(let why): (state, words) = (.failed, why)
        case .stopped: (state, words) = (.stopped, nil)
        }
        let asks = approvals.values.contains { $0.thread == agent.thread } || questions.values.contains { $0.thread == agent.thread }
        emit(.agent(ChatAgent(id: agent.thread, call: call, by: agent.parent == thread ? nil : agent.parent, task: agent.task, state: state, step: agent.step, waits: agent.waits,
                              began: agent.since, ended: agent.over, asks: asks && !agent.state.ended, says: words, stops: true)))
    }
    /// The subagent of a thread as the one that asks: what another one started stands under the same call.
    private func asker(_ thread: String) -> ChatAsker { crew.agent(thread) == nil ? .unknown : .agent(thread) }
    /// A subagent asks, or has its answer.
    private func asks(_ thread: String) { if let agent = crew.agent(thread) { show(agent) } }
    /// What a subagent has begun to do.
    private func does(_ item: CodexAppServer.ThreadItem, in thread: String) {
        let words: String? = switch item {
        case .commandExecution(let command): ChatAgentWords.step(Self.made(command), folder: folder)
        case .fileChange(let change): ChatAgentWords.step(ChatToolCall(name: "fileChange", kind: .edit, title: title(change.changes.map(\.path))), folder: folder)
        case .mcpToolCall(let call):
            ChatAgentWords.step(ChatToolCall(name: ChatMCPTool.name(server: call.server, tool: call.tool), kind: .other, title: "\(call.tool) (\(call.server))", input: Self.text(call.arguments ?? .object([:])), inputState: .whole), folder: folder)
        case .webSearch(let search): ChatAgentWords.step(ChatToolCall(name: "webSearch", kind: .fetch, title: search.query), folder: folder)
        case .reasoning: "Thinking"
        case .agentMessage: "Writing its report"
        case .contextCompaction: "Compacting its conversation"
        case .unknown("collabAgentToolCall", let raw) where raw["tool"]?.string == "spawnAgent": "Starting an agent"
        case .unknown("collabAgentToolCall", let raw) where raw["tool"]?.string == "wait": "Waiting for its own agents"
        default: nil
        }
        if let words, crew.does(words, in: thread), let agent = crew.agent(thread) { show(agent) }
    }
    private static func made(_ command: CodexAppServer.CommandExecution) -> ChatToolCall {
        let (kind, locations) = sort(command.commandActions)
        var call = ChatToolCall(name: "commandExecution", kind: kind, title: shown(command.command))
        call.locations = locations
        return call
    }

    /// How the subagents are, while the chat waits for nothing else. Nil once the main conversation is at work again.
    private func tellCrew() {
        var news: ChatCrew?
        if stops {
            if lingering != nil { news = ChatCrew(stopping: true) }
        } else if !crew.working.isEmpty, lingering != nil || waitsForCrew {
            news = crew.roll
            news?.awaited = lingering == nil
        }
        guard news != crewTold else { return }
        crewTold = news
        emit(.crew(news))
    }

    private func childStarted(_ item: CodexAppServer.ThreadItem, thread: String, turn: String, began: Int? = nil) {
        if let id = Self.work(item) { crew.runs(id, in: thread) }
        does(item, in: thread)
        tape(item, in: thread, turn: turn, whole: false, began: began)
        guard let id = Self.work(item) else { return }
        if case .fileChange(let change) = item { files[id] = change.changes.map(\.path) }
        childItems[id] = ChildItem(item: item, thread: thread, turn: turn)
    }

    private func childFinished(_ item: CodexAppServer.ThreadItem, thread: String, turn: String) {
        tape(item, in: thread, turn: turn, whole: true)
        if let id = Self.work(item), crew.ran(id, in: thread), let agent = crew.agent(thread) { show(agent) }
        switch item {
        case .agentMessage(let message): crew.said(message.text, in: thread)
        case .fileChange(let change) where change.status == .completed:
            childEdits += Self.diffs(change.changes).map(named)
            sayDiff()
        case .unknown("collabAgentToolCall", let raw): called(raw, by: thread, for: nil)
        default: break
        }
        guard let id = Self.work(item), let known = childItems.removeValue(forKey: id) ?? childServers.removeValue(forKey: id) else { return }
        files[id] = nil
        guard known.shown else { return }
        nested(known.thread) { finished(item, turn: known.turn) }
    }

    /// What the open turn changed, its subagents' edits with it.
    private func sayDiff() {
        guard turnDiff != nil || !childEdits.isEmpty else { return }
        emit(.turnDiff((turnDiff ?? ownEdits) + childEdits))
    }
    /// A file of an edit as Codex names it in the whole turn's changes: by its path in the project.
    private func named(_ diff: DiffModel) -> DiffModel {
        var diff = diff
        diff.path = name(diff.path)
        diff.oldPath = diff.oldPath.map(name)
        return diff
    }

    private func childEnded(_ ended: CodexAppServer.Turn, thread: String) {
        let state: CodexCrew.State = switch ended.status {
        case .interrupted: .stopped
        case .failed: .failed(ended.error?.message)
        default: .done
        }
        tape(thread) { emit(.turnEnded(Self.stop(ended), usage: nil)) }
        let last = (ended.items ?? []).reversed().lazy.compactMap { if case .agentMessage(let message) = $0, !message.text.isEmpty { message.text } else { nil } }.first
        childEnded(ended.id, thread: thread, as: state, says: last)
    }

    /// A subagent's turn has ended, and what it asked in it no longer waits.
    private func childEnded(_ ended: String, thread: String, as state: CodexCrew.State, says: String? = nil) {
        guard !self.ended else { return }
        for (id, asked) in approvals where asked.child && asked.turn == ended {
            approvals[id] = nil
            emit(.approvalResolved(id: id, .cancelled))
        }
        for (id, asked) in questions where asked.child && asked.turn == ended {
            questions[id] = nil
            emit(.questionResolved(id: id, .cancelled))
        }
        let over = crew.ended(ended, in: thread, as: state, says: says)
        // One that was stopped as it began may have begun a command since: that ends with it.
        if let over, over.state == .stopped, over.root.map(stopped.contains) == true || dismissed.contains(thread),
           running.contains(where: { $0.value.thread == thread && !halting.contains($0.key) && !unstarted.contains($0.key) }) { stopAgents([over]) }
        for (id, known) in childItems where known.turn == ended {
            childItems[id] = nil
            // A command that is being ended says itself how it ended, and one that nobody ends runs on, as one of the main
            // conversation's does: most often a server.
            if let one = running[id], !unstarted.contains(id), known.shown || crew.agent(thread) != nil {
                childServers[id] = known
                guard !halting.contains(id), turn != nil || lingering != nil else { continue }
                childServers[id]?.shown = true
                outliving.insert(id)
                nested(one.thread) {
                    if !known.shown { started(known.item, turn: known.turn) }
                    emit(.toolUpdated(id: id, ChatToolUpdate(status: .runsOn)))
                }
            } else if known.shown { emit(.toolUpdated(id: id, ChatToolUpdate(status: .cancelled))) }
        }
        if let over {
            tell(over)
            tellCrew()
        }
        settleLingering()
    }

    /// The id of an item that does something the person may be asked about.
    private static func work(_ item: CodexAppServer.ThreadItem) -> String? {
        switch item {
        case .commandExecution(let command): command.id
        case .fileChange(let change): change.id
        case .mcpToolCall(let call): call.id
        default: nil
        }
    }

    /// Says what `say` says as steps of the call that started the subagent, while the turn of that call is open.
    private func nested(_ thread: String, _ say: () -> Void) {
        nesting = thread == self.thread || lingering?.id.hasPrefix(Self.aside) == true ? nil : crew.call(of: thread, in: self.thread)
        ofChild = thread != self.thread
        say()
        (nesting, ofChild) = (nil, false)
    }

    /// Opens the transcript for what a subagent asks: its own turn, when none is open, and the call it asks about.
    /// `made` is how the call is shown when Codex has not said it started.
    private func childAsks(_ item: String, thread: String, turn: String, made: [ChatEvent]) {
        if self.turn == nil, lingering == nil { openAside() }
        nested(thread) {
            if let known = childItems[item] {
                if !known.shown { started(known.item, turn: known.turn) }
                childItems[item]?.shown = true
            } else if !item.isEmpty {
                made.forEach(emit)
            }
        }
    }
    private func openAside() {
        asides += 1
        let id = "\(Self.aside)\(tag)-\(asides)"
        lingering = (id, .endTurn)
        crew.begin()
        (turnDiff, earlierEdits, ownEdits, childEdits) = (nil, [], [], [])
        emit(.turnStarted(id: id))
    }
    /// What the ids of the turns the app opens for a subagent begin with.
    private static let aside = "aside-"

    /// Ends the turn that was open for subagents alone, once they are through, wait for nothing and what was allowed is done;
    /// and one that the person stopped once what it ran has ended, or the chat has said that it could not be ended.
    private func settleLingering() {
        guard lingering != nil, crew.working.isEmpty, !waitsForChild, !childItems.values.contains(where: \.shown), !ending else { return }
        endLingering()
    }
    /// The turn is open for its subagents alone, and goes on with whatever the main conversation does next.
    private var restsForCrew: Bool { lingering.map { !$0.id.hasPrefix(Self.aside) } == true && !stops && !crew.working.isEmpty }
    private var ending: Bool { stops && !halting.isSubset(of: surviving.union(endedByHand)) }
    private func endLingering() {
        guard let open = lingering else { return }
        lingering = nil
        stops = false
        crewTold = nil
        emit(.turnEnded(open.end, usage: nil))
    }
    private var waitsForChild: Bool { approvals.values.contains(where: \.child) || questions.values.contains(where: \.child) }

    /// A turn opened while a subagent waits for an answer: the transcript let go of the card with the turn before, so
    /// it is asked again in this one.
    private func askAgain() {
        for (id, asked) in approvals.sorted(by: { $0.value.number < $1.value.number }) where asked.child {
            approvals[id] = nil
            let again = unused(id)
            approvals[again] = asked
            emit(.approval(id: again, asked.shown))
        }
        for (id, asked) in questions.sorted(by: { $0.key < $1.key }) where asked.child {
            questions[id] = nil
            let again = unused(id)
            questions[again] = asked
            emit(.question(id: again, asked.shown))
        }
    }
    /// An approval's or a question's id that was not given out before.
    private func unused(_ id: String) -> String {
        var id = id
        while given.contains(id) { id += "+" }
        given.insert(id)
        return id
    }

    /// Something of a turn came: the turn opens, if it is not the one that runs, and has not ended. So a turn Codex
    /// begins by itself is the open one too, which Stop interrupts.
    private func join(_ id: String) {
        if turn != id, !closed.contains(id) { open(turn: id) }
    }

    /// Codex named the turn a `turn/start` of the app's went into: a new one, which opens with the message, or the one
    /// that runs, which the message joins.
    private func placed(_ id: String, by request: CodexAppServer.RequestID) {
        let message = starting.removeValue(forKey: request)
        if turn != id, !closed.contains(id) { return open(turn: id, taking: message.map(Take.message) ?? .nothing) }
        guard let message, let waiting = sending.firstIndex(where: { $0.id == message }) else { return }
        let joined = sending.remove(at: waiting)
        emit(.user(id: joined.id, joined.message))
        if sending.isEmpty { say(held) }
    }

    /// The turn that runs has taken a message of the person's. One whose turn has ended by then is a turn of its own.
    private func joined(_ id: String, _ message: ChatUserMessage) {
        let late = turn == nil && lingering == nil
        if late { emit(.turnStarted(id: id)) }
        emit(.user(id: id, message))
        if late { emit(.turnEnded(.endTurn, usage: nil)) }
    }

    /// The message a turn opens with.
    private enum Take {
        /// The one whose `turn/start` named the turn.
        case message(String)
        /// The oldest that waits, for a turn named by something of it before its response.
        case oldest
        /// None: the response came after its request had given up.
        case nothing
    }

    private func open(turn id: String, taking take: Take = .oldest) {
        guard turn != id else { return }
        let goesOn = restsForCrew
        if goesOn { lingering = nil } else { endLingering() }
        turn = id
        retries = 0
        (stops, waitsForCrew) = (false, false)
        if goesOn {
            // Its subagents are still at the work of the turn before, which is one with this for the person.
            earlierEdits = turnDiff ?? ownEdits
            (turnDiff, ownEdits) = (nil, earlierEdits)
            tellCrew()
        } else {
            crewTold = nil
            crew.begin()
            (turnDiff, earlierEdits, ownEdits, childEdits) = (nil, [], [], [])
            emit(.turnStarted(id: id))
        }
        defer { if !goesOn { askAgain() } }
        let index: Int? = switch take {
        case .message(let message): sending.firstIndex { $0.id == message }
        case .oldest: sending.indices.first
        case .nothing: nil
        }
        if let index {
            let waiting = sending.remove(at: index)
            // Its response, when it comes, names this turn: nothing is left to place.
            starting = starting.filter { $0.value != waiting.id }
            unsaid.insert(id)
            emit(.user(id: waiting.id, waiting.message))
        }
        if sending.isEmpty { say(held) }
        if interruptOnStart {
            interruptOnStart = false
            stops = true
            stopped.insert(id)
            sendInterrupt()
            pursue()
        }
    }

    private func close(_ ended: CodexAppServer.Turn) {
        guard !closed.contains(ended.id), turn == nil || turn == ended.id else { return }
        closed.insert(ended.id)
        // Codex no longer waits for what it asked in the turn.
        for (id, asked) in approvals where asked.turn == ended.id { approvals[id] = nil }
        for (id, asked) in questions where asked.turn == ended.id { questions[id] = nil }
        unsaid.remove(ended.id)
        // What runs still is not over with the turn, but for what the person's Stop is ending.
        for (id, one) in running where one.thread == thread && !halting.contains(id) && !unstarted.contains(id) && outliving.insert(id).inserted { emit(.toolUpdated(id: id, ChatToolUpdate(status: .runsOn))) }
        tools = tools.filter { childItems[$0.key] != nil }
        turn = nil
        waitsForCrew = false
        lingering = (ended.id, Self.stop(ended))
        settleLingering()
        guard lingering != nil else { return }
        tellCrew()
        guard crew.working.contains(where: { $0.state == .starting }) else { return }
        let grace = grace
        Task {
            try? await Task.sleep(for: grace * 2, clock: .suspending)
            guard lingering?.id == ended.id else { return }
            leaveUnbegun()
            settleLingering()
        }
    }

    /// The thread as `thread/start` or `thread/resume` opened it, and the turns it has had.
    private func open(_ opened: CodexAppServer.ThreadOpened, new: Bool) {
        if clearing {
            clearing = false
            closed = []
            crew = CodexCrew()
            (stopped, dismissed, lined) = ([], [], [])
            (childItems, childServers) = ([:], [:])
            emit(.cleared(session: opened.thread.id))
        }
        thread = opened.thread.id
        threadModel = opened.model ?? opened.thread.model ?? threadModel
        let level = opened.reasoningEffort.flatMap { ChatHistory.plain($0) ? $0 : nil }
        stands.withLock { stands in
            if new { stands.own = level }
            if case .level(let next)? = nextEffort { stands.now = next } else { stands.now = level }
        }
        threadPolicy = Self.policy(approval: opened.approvalPolicy, sandbox: opened.sandbox) ?? threadPolicy
        let now = Self.policy(approval: opened.approvalPolicy, sandbox: opened.sandbox).map { said in
            // In the fence every mode has the same sandbox, none: the mode is told by when Codex asks.
            kept ? policy(for: permission)?.approval == said.approval ? permission
                : Self.policies.first { Self.kept($0.policy).approval == said.approval }?.permission ?? .ask
                : Self.permission(said, asked: permission)
        }
        if let now { permission = now }
        emit(.session(id: opened.thread.id, model: opened.model ?? opened.thread.model, permission: now))
        past = true
        defer { (past, pastCalls) = (false, [:]) }
        for earlier in opened.thread.turns ?? [] {
            closed.insert(earlier.id)
            emit(.turnStarted(id: earlier.id))
            for item in earlier.items ?? [] { finished(item, turn: earlier.id) }
            emit(.turnEnded(Self.stop(earlier), usage: nil))
        }
    }

    // MARK: Items

    private func started(_ item: CodexAppServer.ThreadItem, turn: String, began: Int? = nil) {
        switch item {
        case .userMessage(let message): user(message, turn: turn)
        case .commandExecution(let command):
            describe(command)
            if command.status == .inProgress { emit(.toolUpdated(id: command.id, ChatToolUpdate(status: .running, began: began.map { Date(timeIntervalSince1970: Double($0) / 1000) }))) }
        case .fileChange(let change): changed(change, whole: false)
        case .mcpToolCall(let call): called(call, whole: false)
        case .webSearch(let search): searched(search, whole: false)
        case .contextCompaction(let id): emit(.compaction(id: id, ChatCompaction(automatic: !compactingByHand, done: false)))
        // Their words come in pieces, and whole at the end.
        case .agentMessage, .reasoning, .plan: break
        case .unknown("collabAgentToolCall", let raw):
            delegated(raw, whole: false)
            if raw["tool"]?.string == "wait" {
                waitsForCrew = true
                tellCrew()
            }
        // Pictures and the like are not shown yet. A review says what it reviews as it ends.
        case .unknown: break
        }
    }

    /// An item whole, which replaces what its pieces added up to. Each describes itself again, so that one whose start
    /// did not come, as in the turns of a resumed thread, is complete.
    private func finished(_ item: CodexAppServer.ThreadItem, turn: String) {
        switch item {
        case .userMessage(let message): user(message, turn: turn)
        case .agentMessage(let message):
            if !message.text.isEmpty { emit(.text(id: message.id, message.text)) }
        case .plan(let plan):
            // A plan of plan mode, which the column shows as a plan rather than as a reply.
            if !plan.text.isEmpty { emit(.text(id: ChatText.planID(plan.id), plan.text)) }
        case .reasoning(let whole):
            let came = reasoning.removeValue(forKey: whole.id)
            let content = whole.content ?? [], parts = whole.summary ?? []
            let text = content.isEmpty ? came?.text ?? "" : content.joined(separator: "\n\n")
            let summary = parts.isEmpty ? nil : parts.joined(separator: "\n\n")
            guard came != nil || !text.isEmpty || summary != nil else { return }
            emit(.thinking(id: whole.id, text: text, summary: summary))
        case .commandExecution(let command):
            describe(command)
            // A thread that goes on has it so where its program ended first: nobody knows what came of it.
            if command.status == .inProgress { return emit(.toolUpdated(id: command.id, ChatToolUpdate(status: .ranOn))) }
            let failed = command.status != .completed || (command.exitCode ?? 0) != 0
            emit(.toolFinished(id: command.id, output: command.aggregatedOutput, failed: failed))
        case .fileChange(let change): changed(change, whole: true)
        case .mcpToolCall(let call): called(call, whole: true)
        case .webSearch(let search): searched(search, whole: true)
        case .contextCompaction(let id):
            emit(.compaction(id: id, ChatCompaction(automatic: !compactingByHand, done: true)))
            compactingByHand = false
        case .unknown("collabAgentToolCall", let raw):
            delegated(raw, whole: true)
            if let thread { called(raw, by: thread, for: turn) }
        case .unknown("enteredReviewMode", let raw):
            guard let id = raw["id"]?.string, let what = raw["review"]?.string, !what.isEmpty else { return }
            emit(.notice(id: id, ChatNote(level: .info, text: "Reviewing " + what)))
        case .unknown("exitedReviewMode", let raw):
            // The reviewer's findings, as Codex's terminal shows them.
            guard let id = raw["id"]?.string, let review = raw["review"]?.string, !review.isEmpty else { return }
            emit(.text(id: id, review))
        case .unknown: break
        }
    }

    /// The person's message as the server says it back. The app's own is in the transcript already, as it was sent.
    private func user(_ message: CodexAppServer.UserMessage, turn: String) {
        if let client = message.clientId, sent.contains(client) {
            if let waited = added.removeValue(forKey: client) {
                own.insert(client)
                emit(.user(id: client, waited))
            }
            own.insert(message.id)
            unsaid.remove(turn)
            return
        }
        if own.contains(message.id) { return }
        if Self.isNote(Self.message(message).text) {
            own.insert(message.id)
            return
        }
        // A server that does not say the app's id back: the first message of the app's turn is the app's.
        if unsaid.remove(turn) != nil {
            own.insert(message.id)
            return
        }
        emit(.user(id: message.id, Self.message(message)))
    }

    private func think(_ delta: CodexAppServer.ReasoningDelta, summary: Bool) {
        var thought = reasoning[delta.itemId] ?? Thought()
        var piece = delta.delta
        // A new part of the summary, or of the reasoning, is a paragraph of its own.
        if summary {
            if let part = thought.summaryPart, let index = delta.summaryIndex, index != part { piece = "\n\n" + piece }
            thought.summaryPart = delta.summaryIndex ?? thought.summaryPart
            emit(.thinkingSummaryDelta(id: delta.itemId, piece))
        } else {
            if let part = thought.part, let index = delta.contentIndex, index != part { piece = "\n\n" + piece }
            thought.part = delta.contentIndex ?? thought.part
            thought.text += piece
            emit(.thinkingDelta(id: delta.itemId, piece))
        }
        reasoning[delta.itemId] = thought
    }

    private func describe(_ command: CodexAppServer.CommandExecution) {
        let (kind, locations) = Self.sort(command.commandActions)
        emit(.toolStarted(id: command.id, name: "commandExecution", kind: kind, title: Self.shown(command.command)))
        emit(.toolInput(id: command.id, Self.text(.object(["command": .string(command.command), "cwd": command.cwd.map { .string($0) } ?? .null]))))
        if !locations.isEmpty { emit(.toolUpdated(id: command.id, ChatToolUpdate(locations: locations))) }
    }

    private func changed(_ change: CodexAppServer.FileChange, whole: Bool) {
        let paths = change.changes.map(\.path)
        files[change.id] = whole ? nil : paths
        emit(.toolStarted(id: change.id, name: "fileChange", kind: .edit, title: title(paths)))
        let input: [CodexAppServer.JSON] = change.changes.map { .object(["path": .string($0.path), "kind": .string($0.kind.type)]) }
        emit(.toolInput(id: change.id, Self.text(.object(["changes": .array(input)]))))
        var update = ChatToolUpdate(diffs: Self.diffs(change.changes), locations: paths.map { ChatLocation(path: $0) })
        if !whole && change.status == .inProgress { update.status = .running }
        emit(.toolUpdated(id: change.id, update))
        if whole { emit(.toolFinished(id: change.id, output: nil, failed: change.status != .completed)) }
        guard whole, change.status == .completed, !ofChild else { return }
        ownEdits += Self.diffs(change.changes).map(named)
        if turnDiff == nil { sayDiff() }
    }

    /// The start of a subagent (`spawnAgent`): the call that the subagent's work belongs to. The model's other calls about
    /// its subagents, to wait for one or to close it, are not shown.
    private func delegated(_ raw: CodexAppServer.JSON, whole: Bool) {
        guard let id = raw["id"]?.string, raw["tool"]?.string == "spawnAgent" else { return }
        // One that Codex tells of once its turn has ended opens no other.
        guard past || turn != nil || lingering != nil else { return }
        lined.insert(id)
        let prompt = raw["prompt"]?.string ?? ""
        emit(.toolStarted(id: id, name: Self.spawning, kind: .other, title: Self.task(prompt)))
        emit(.toolInput(id: id, Self.text(.object(["prompt": .string(prompt)]))))
        emit(whole ? .toolFinished(id: id, output: nil, failed: raw["status"]?.string == "failed") : .toolUpdated(id: id, ChatToolUpdate(status: .running)))
    }
    /// What a call of the model's about its subagents, the main conversation's or one of theirs, says of them: which it has
    /// started, how those it waited for are, and that it closed one.
    private func called(_ raw: CodexAppServer.JSON, by caller: String, for turn: String?) {
        guard let id = raw["id"]?.string else { return }
        let threads = (raw["receiverThreadIds"]?.array ?? []).compactMap(\.string)
        var states: [String: CodexAppServer.JSON] = [:]
        if case .object(let told)? = raw["agentsStates"] { states = told }
        switch raw["tool"]?.string {
        case "spawnAgent":
            guard raw["status"]?.string != "failed", !threads.isEmpty else { return }
            if past { return threads.forEach { pastCalls[$0] = id } }
            crew.started(threads, by: id, in: caller, task: raw["prompt"]?.string ?? "", root: turn)
            for agent in crew.started(by: id) {
                if agent.turn != nil, agent.root.map(stopped.contains) == true || dismissed.contains(caller) { stopAgents([agent]) }
                if agent == crew.started(by: id).last { tell(agent) } else { show(agent) }
            }
        case "wait":
            if caller == thread, !past { waitsForCrew = false }
        case "closeAgent":
            if !past { for thread in threads {
                crew.closed(thread)
                if let agent = crew.ended(nil, in: thread, as: states[thread].flatMap(CodexCrew.state)?.0 ?? .stopped) { tell(agent) }
            } }
        default: break
        }
        for (thread, told) in states.sorted(by: { $0.key < $1.key }) {
            guard let (state, words) = CodexCrew.state(told) else { continue }
            if past {
                // How a subagent of a past turn ended is known only by what its parent was told.
                guard let call = pastCalls.removeValue(forKey: thread) else { continue }
                let why: String? = if case .failed(let why) = state { why } else { words }
                if let why { emit(.toolOutputDelta(id: call, why)) }
                emit(.toolUpdated(id: call, ChatToolUpdate(status: state == .done ? .done : state == .stopped ? .cancelled : .failed)))
            } else if let agent = crew.ended(nil, in: thread, as: state, says: words) { tell(agent) }
        }
        tellCrew()
        settleLingering()
    }
    /// The model's tool that starts a subagent, by its name in Codex's records.
    static let spawning = "spawn_agent"
    /// What a subagent was set to do, in a line.
    static func task(_ prompt: String) -> String {
        let line = TerminalText.plain(prompt, limit: 200)
        return line.isEmpty ? "A subagent" : line
    }

    private func called(_ call: CodexAppServer.McpToolCall, whole: Bool) {
        let name = ChatMCPTool.name(server: call.server, tool: call.tool)
        tools[call.id] = whole ? nil : call
        emit(.toolStarted(id: call.id, name: name, kind: .other, title: "\(call.tool) (\(call.server))"))
        emit(.toolInput(id: call.id, Self.text(call.arguments ?? .object([:]))))
        guard whole else {
            if call.status == .inProgress { emit(.toolUpdated(id: call.id, ChatToolUpdate(status: .running))) }
            return
        }
        let failed = call.status != .completed || call.error != nil || call.result?["isError"]?.bool == true
        emit(.toolFinished(id: call.id, output: Self.output(of: call), failed: failed))
    }

    private func searched(_ search: CodexAppServer.WebSearch, whole: Bool) {
        emit(.toolStarted(id: search.id, name: "webSearch", kind: .fetch, title: search.query))
        emit(.toolInput(id: search.id, Self.text(.object(["query": .string(search.query)]))))
        emit(whole ? .toolFinished(id: search.id, output: nil, failed: false) : .toolUpdated(id: search.id, ChatToolUpdate(status: .running)))
    }

    private func failed(_ event: CodexAppServer.ErrorEvent) {
        var text = event.error.message
        if let more = event.error.additionalDetails, !more.isEmpty { text += "\n" + more }
        guard event.willRetry else {
            // The turn's end says it, with a card of its own.
            if Self.cut(text) { return }
            return emit(.notice(id: nil, ChatNote(level: .error, text: text)))
        }
        retries += 1
        let said = Self.attempt(in: event.error.message)
        emit(.notice(id: nil, ChatNote(level: .warning, text: text,
                                       retry: ChatNote.Retry(attempt: said?.attempt ?? retries, attempts: said?.attempts))))
    }

    // MARK: The server's requests

    private func asked(_ id: CodexAppServer.RequestID, _ request: CodexAppServer.ServerRequest) {
        switch request {
        case .commandApproval(let asked):
            // A command the person typed takes only accept, decline and cancel.
            let human = asked.kind == "humanCommand"
            let amendment = human ? nil : asked.proposedExecpolicyAmendment.flatMap { $0.isEmpty ? nil : $0 }
            let options: [ChatApproval.Option] = human ? [.once, .deny] : amendment == nil ? [.once, .session, .deny] : [.once, .session, .always, .deny]
            let command = Self.shown(asked.command ?? "")
            let summary = command.isEmpty ? "Run a command" : asked.kind == "writeStdin" ? "Send input to \(command)" : "Run \(command)"
            let network = asked.networkApprovalContext.map { "It would reach \($0.host) over \($0.protocol)." }
            // The request has the command that runs, and not what would be typed into it.
            let input = asked.kind == "writeStdin" ? "The command runs already. Codex does not say here what the input is." : nil
            // One that has not started yet ends with a stopped turn. What the model would type goes to one that runs already.
            if asked.kind != "writeStdin" {
                awaited.remove(asked.itemId)
                unstarted.insert(asked.itemId)
            }
            var approval = ChatApproval(tool: asked.itemId, kind: .execute, summary: summary, detail: Self.lines(asked.reason, network, input), options: options)
            approval.rules = amendment.map { [Self.rule($0)] } ?? []
            // What it would type goes to a command that runs, and one asked about again has run in the sandbox.
            approval.runs = asked.kind == "writeStdin" || asked.approvalId != nil
            wait(id, .command(amendment: amendment), thread: asked.threadId, turn: asked.turnId, approval: asked.approvalId, approval,
                 made: [.toolStarted(id: asked.itemId, name: "commandExecution", kind: .execute, title: command),
                        .toolInput(id: asked.itemId, Self.text(.object(["command": .string(asked.command ?? ""), "cwd": asked.cwd.map { .string($0) } ?? .null])))])
        case .fileChangeApproval(let asked):
            let paths = files[asked.itemId] ?? []
            // Codex may say why and ask for a folder at once: the folder is what the answer gives away, so it is always said.
            let root = asked.grantRoot.map { "It asks to write in \(name($0)) for the rest of the chat." }
            wait(id, .fileChange, thread: asked.threadId, turn: asked.turnId, approval: nil,
                 ChatApproval(tool: asked.itemId, kind: .edit, summary: paths.isEmpty ? "Change files" : "Edit \(title(paths))",
                              detail: Self.lines(asked.reason, root), options: [.once, .session, .deny]),
                 made: [.toolStarted(id: asked.itemId, name: "fileChange", kind: .edit, title: "files")])
        case .userInput(let asked):
            let child = !ours(asked.threadId)
            if child { childAsks("", thread: asked.threadId, turn: asked.turnId, made: []) } else { join(asked.turnId) }
            let key = "question:" + asked.itemId + (questions.keys.contains("question:" + asked.itemId) ? ":" + id.description : "")
            given.insert(key)
            var shown = ChatQuestion(parts: asked.questions.map { question in
                ChatQuestion.Part(header: question.header.flatMap { $0.isEmpty ? nil : $0 }, text: question.question,
                                  choices: (question.options ?? []).map { ChatQuestion.Choice(label: $0.label, detail: $0.description) })
            })
            if child { shown.asker = asker(asked.threadId) }
            questions[key] = Question(request: id, turn: asked.turnId, ids: asked.questions.map(\.id), shown: shown, child: child, thread: asked.threadId)
            if child { nested(asked.threadId) { emit(.question(id: key, shown)) } } else { emit(.question(id: key, shown)) }
            if child { asks(asked.threadId) }
        case .elicitation(let asked) where asked.approvesTool:
            approve(asked, id)
        case .elicitation(let asked):
            // A form with fields, or a page to sign in on: only Codex's terminal has those. The server is told no, and the
            // turn goes on.
            if let line = try? CodexAppServer.answer(id, elicitation: .decline) { write(line) }
            let words = TerminalText.plain(asked.message ?? "", limit: 300)
            refused("The MCP server \(asked.serverName) asked for something the Chat view can’t show" + (words.isEmpty ? "." : ": “\(words)”")
                    + " It was answered with no. Codex’s terminal can answer it.", thread: asked.threadId, turn: asked.turnId)
        case .unknown(let method, let params):
            if let line = try? CodexAppServer.refuse(id, message: "\(appName) does not answer \(method).") { write(line) }
            // Codex asks for more than its sandbox gives, which it does only with a feature that is off by default.
            guard method == "item/permissions/requestApproval" else { return }
            let reason = TerminalText.plain(params["reason"]?.string ?? "", limit: 300)
            refused("Codex asked for more permissions, which the Chat view can’t give" + (reason.isEmpty ? "." : ": “\(reason)”")
                    + " It was answered with no.", thread: params["threadId"]?.string, turn: params["turnId"]?.string)
        }
    }

    /// Says that something Codex asked was answered with no, unasked: without it the model's words about a refusal are all
    /// there is.
    private func refused(_ words: String, thread: String?, turn: String?) {
        if let thread, let turn, ours(thread) { join(turn) }
        emit(.notice(id: nil, ChatNote(level: .warning, text: words)))
    }

    /// Whether an MCP tool may run. The request does not say which call it is about: it is the server's call of that tool
    /// that runs, with the same arguments where there are several.
    private func approve(_ asked: CodexAppServer.Elicitation, _ id: CodexAppServer.RequestID) {
        let child = !ours(asked.threadId)
        let running: [CodexAppServer.McpToolCall] = child
            ? childItems.values.compactMap { if case .mcpToolCall(let call) = $0.item, $0.thread == asked.threadId { call } else { nil } }
            : tools.values.filter { childItems[$0.id] == nil }
        let waiting = Set(approvals.values.map(\.tool))
        let fits = running.filter { $0.server == asked.serverName && (asked.tool == nil || $0.tool == asked.tool) && !waiting.contains($0.id) }
            .sorted { $0.id < $1.id }
        let call = fits.first { $0.arguments == asked.arguments } ?? fits.first
        let tool = asked.tool ?? call?.tool ?? "", input = asked.arguments ?? call?.arguments ?? .object([:])
        let name = ChatMCPTool.name(server: asked.serverName, tool: tool)
        let arguments = (try? JSONSerialization.jsonObject(with: Data(Self.text(input).utf8))) as? [String: Any]
        // Remembered for good, Codex writes the tool into its config.toml: under a server that the app gives each run, that
        // would be a server's settings with no server.
        let persist = asked.persist, own = ChatMCPTool.own.contains(asked.serverName)
        let options: [ChatApproval.Option] = [.once] + (persist.contains("session") ? [.session] : [])
            + (persist.contains("always") && !own ? [.always] : []) + [.deny]
        let summary = tool.isEmpty ? "Use a tool of \(asked.serverName)"
            : (own ? "" : "Use ") + (ChatMCPTool.summary(name, input: arguments) ?? tool)
        // What a tool is given is what the person decides on, unless the line above says it all.
        let said = own && ![.fill, .type, .eval].contains(ChatMCPTool.browser(name))
        let what = arguments.flatMap { $0.isEmpty || said ? nil : Self.text(input) }
        wait(id, .tool, thread: asked.threadId, turn: asked.turnId ?? turn ?? "", approval: call == nil ? id.description : nil,
             ChatApproval(tool: call?.id, kind: .other, summary: summary, detail: what, options: options), made: [])
    }

    private func wait(_ request: CodexAppServer.RequestID, _ kind: Asked.Kind, thread: String, turn: String, approval: String?, _ shown: ChatApproval,
                      made: [ChatEvent]) {
        let child = !ours(thread), tool = shown.tool ?? ""
        var shown = shown
        if child {
            childAsks(tool, thread: thread, turn: turn, made: made)
            shown.asker = asker(thread)
            shown.detail = Self.lines(ChatApprovalWords.asked, shown.detail)
        } else if !turn.isEmpty {
            join(turn)
        }
        // A command asked about again, outside the sandbox, has an approval id of its own.
        var id = "approval:" + tool + (approval.map { ":" + $0 } ?? "")
        if given.contains(id) { id = unused(id + ":" + request.description) }
        given.insert(id)
        asking += 1
        approvals[id] = Asked(request: request, kind: kind, tool: tool, turn: turn, shown: shown, number: asking, child: child, thread: thread)
        func ask() {
            if !tool.isEmpty { emit(.toolUpdated(id: tool, ChatToolUpdate(status: .pending))) }
            emit(.approval(id: id, shown))
        }
        if child { nested(thread, ask) } else { ask() }
        if child { asks(thread) }
    }

    /// The paragraphs there are, a line each. Nil when there are none.
    private static func lines(_ parts: String?...) -> String? {
        let said = parts.compactMap { $0 }.filter { !$0.isEmpty }
        return said.isEmpty ? nil : said.joined(separator: "\n")
    }
    /// The start of the commands a rule is for, as they would be typed: a word with a space in it in quotes.
    static func rule(_ words: [String]) -> String {
        words.map { $0.isEmpty || $0.contains(where: \.isWhitespace) ? "\"\($0)\"" : $0 }.joined(separator: " ")
    }

    /// A warning of Codex's in the app's words where the app knows it: a local model Codex has no metadata for is the
    /// usual one, and says nothing the person can act on but that Codex guesses its limits.
    static func plain(warning: String) -> String {
        if warning.hasPrefix("Model metadata for"), warning.contains("not found") {
            return "Codex doesn’t know this model, and uses default limits for it."
        }
        return warning
    }

    // MARK: The end

    private func exited(_ status: Int32) {
        guard !stopping, status != 0 else { return finish(error: nil) }
        if !errors.isEmpty { emit(.notice(id: nil, ChatNote(level: .error, text: errors.joined(separator: "\n")))) }
        finish(error: ChatStop.ended(status, harness: "Codex"))
    }

    private func finish(error: String?) {
        guard !ended else { return }
        (running, unstarted, awaited, halting, surviving, outliving, endedByHand, pressed) = ([:], [], [], [], [], [], [], [])
        crew = CodexCrew()
        lingering = nil
        stops = false
        ended = true
        reason = error
        _ = correlator.abandon()
        let failure = error.map(ChatEngineError.refused) ?? ChatEngineError.notRunning
        for waiter in waiters.values { waiter.resume(throwing: failure) }
        waiters = [:]
        approvals = [:]
        questions = [:]
        sending = []
        starting = [:]
        interruptOnStart = false
        turn = nil
        emit(.ended(error: error))
        continuation.finish()
    }

    private func emit(_ event: ChatEvent) {
        tally.withLock { $0 += 1 }
        continuation.yield(taping.map { .work(of: $0, event) } ?? nesting.map { .child(of: $0, event) } ?? event)
    }
    /// The warnings held for a turn, now.
    private func say(_ notes: [ChatNote]) {
        held = []
        for note in notes { emit(.notice(id: nil, note)) }
    }

    // MARK: Words

    /// A path inside the project as the project names it.
    private func name(_ path: String) -> String {
        let base = folder.hasSuffix("/") ? folder : folder + "/"
        return folder.isEmpty || !path.hasPrefix(base) ? path : String(path.dropFirst(base.count))
    }
    /// The files of a change, in a line.
    private func title(_ paths: [String]) -> String {
        let names = paths.map(name)
        return names.count <= 3 ? names.joined(separator: ", ") : names.prefix(2).joined(separator: ", ") + " and \(names.count - 2) more"
    }
}

// MARK: Codex's words in the app's

extension CodexAppServerEngine {
    /// The policy this chat runs a mode with.
    private func policy(for permission: ChatPermission) -> Policy? {
        Self.policy(permission).map { kept ? Self.kept($0) : $0 }
    }
    /// A mode's policy in a chat that is kept to its folder. Codex's own sandbox can't start in the fence, so it is off: the
    /// fence is stricter than its workspace-write, and closes the internet as that does. But nothing there holds a mode
    /// that is only to read. Codex asks before each command it does not know to be safe and each change then, where its
    /// read-only sandbox would have refused them.
    static func kept(_ policy: Policy) -> Policy {
        Policy(approval: policy.sandbox == .readOnly ? .untrusted : policy.approval, sandbox: .dangerFullAccess)
    }
    /// The mode of a conversation's records, for a chat that goes on with it. One that ran in the fence has no sandbox in
    /// them, while Codex still asked: outside the fence that would be a chat that nothing holds, so it goes on in the mode
    /// with Codex's own sandbox that asks alike. `kept`: whether chats of its project have run in the fence.
    static func unkept(_ said: ChatPermission?, kept: Bool) -> ChatPermission? {
        guard kept, let said, let policy = policy(said), policy.sandbox == .dangerFullAccess, policy.approval != .never else { return said }
        return policy.approval == .untrusted ? .ask : .auto
    }

    /// The policy of a permission mode, or nil for one that is not Codex's.
    static func policy(_ permission: ChatPermission) -> Policy? {
        if let known = policies.first(where: { $0.permission == permission }) { return known.policy }
        let words = permission.rawValue.split(separator: " ").map(String.init)
        guard words.count == 2 else { return nil }
        let policy = Policy(approval: .init(rawValue: words[0]), sandbox: .init(rawValue: words[1]))
        guard [.untrusted, .onRequest, .never].contains(policy.approval),
              [.readOnly, .workspaceWrite, .dangerFullAccess].contains(policy.sandbox) else { return nil }
        return policy
    }

    /// The approval policies Codex's command line takes (`-a`), as `codex --help` 0.179.0 lists them. It refuses
    /// `untrusted`, which its app-server still takes: "approval_policy = "untrusted" is no longer supported".
    static let terminalApprovals: [CodexAppServer.ApprovalPolicy] = [.onRequest, .never]
    /// The sandboxes it takes (`-s`).
    static let terminalSandboxes: [CodexAppServer.SandboxMode] = [.readOnly, .workspaceWrite, .dangerFullAccess]

    /// A permission mode as Codex's terminal takes it. A policy its command line has no word for is its Read Only
    /// there, the nearest that still asks before anything changes: Ask First starts the terminal in Read Only. Moving
    /// back reads that as the mode the chat left (see `ChatSurface.returning`).
    static func terminalPolicy(_ permission: ChatPermission) -> Policy? {
        guard let policy = policy(permission) else { return nil }
        guard terminalApprovals.contains(policy.approval), terminalSandboxes.contains(policy.sandbox) else {
            return Policy(approval: .onRequest, sandbox: .readOnly)
        }
        return policy
    }

    /// The permission mode of a policy: `asked` when that is the mode the policy came from.
    static func permission(_ policy: Policy, asked: ChatPermission? = nil) -> ChatPermission {
        if let asked, Self.policy(asked) == policy { return asked }
        return policies.first { $0.policy == policy }?.permission
            ?? ChatPermission(rawValue: policy.approval.rawValue + " " + policy.sandbox.rawValue)
    }

    /// The policy that a thread's response says, or nil when it says one of finer rules or a sandbox the app has no
    /// word for.
    static func policy(approval: CodexAppServer.JSON?, sandbox: CodexAppServer.JSON?) -> Policy? {
        guard let word = approval?.string, let type = sandbox?["type"]?.string ?? sandbox?.string else { return nil }
        let mode: CodexAppServer.SandboxMode
        switch type {
        case "readOnly", "read-only": mode = .readOnly
        case "workspaceWrite", "workspace-write": mode = .workspaceWrite
        case "dangerFullAccess", "danger-full-access": mode = .dangerFullAccess
        default: return nil
        }
        return Policy(approval: .init(rawValue: word), sandbox: mode)
    }

    /// The person's message as Codex takes it. A picture goes as itself, which Codex reads, any other file by its path,
    /// for Codex to read, and an element pointed at in the browser as its line and its picture.
    static func input(_ message: ChatUserMessage) -> [CodexAppServer.UserInput] {
        message.parts.map { part in
            switch part {
            case .text(let text): .text(text)
            case .image(let path): .localImage(path: path)
            case .file(let path): .text(path)
            }
        }
    }

    /// A message the server says, as the person's.
    static func message(_ item: CodexAppServer.UserMessage) -> ChatUserMessage {
        ChatUserMessage.restored(texts: item.content.compactMap(\.text), pictures: item.content.compactMap { part in
            if case .localImage(let path) = part { return path }
            return nil
        })
    }

    /// How a turn ended. One still in progress, among a resumed thread's turns, never will.
    static func stop(_ turn: CodexAppServer.Turn) -> ChatTurn.Stop {
        switch turn.status {
        case .interrupted, .inProgress: .cancelled
        case .failed: cut(turn.error?.message) ? .maxTokens : .error(turn.error?.message)
        default: .endTurn
        }
    }
    /// The reply stopped at the longest it may be. Codex 0.179.0 has no word for that and fails the turn with this sentence,
    /// where the engine ends the stream with `response.incomplete`. One that ends it with `response.completed` tells Codex
    /// nothing, and the turn is one that ended.
    static func cut(_ words: String?) -> Bool { words?.contains("Incomplete response returned, reason: max_output_tokens") == true }

    /// A command as it was written: Codex 0.179.0 runs each in the person's shell and says it so, `/bin/zsh -lc '…'`.
    /// One that is not just that is left as it is.
    static func shown(_ command: String) -> String { ChatShellWords.unwrapped(command) }

    /// What a command does, as Codex read it, and the files it reads or searches.
    static func sort(_ actions: CodexAppServer.JSON?) -> (ChatToolCall.Kind, [ChatLocation]) {
        let list = actions?.array ?? []
        let types = list.compactMap { $0["type"]?.string }
        var locations: [ChatLocation] = []
        for path in list.compactMap({ $0["path"]?.string }) where !locations.contains(where: { $0.path == path }) {
            locations.append(ChatLocation(path: path))
        }
        if !types.isEmpty && types.allSatisfy({ $0 == "read" }) { return (.read, locations) }
        if !types.isEmpty && types.allSatisfy({ $0 == "search" || $0 == "listFiles" }) { return (.search, locations) }
        return (.execute, locations)
    }

    /// Each file of a change as a diff. Codex gives an update as a unified diff, and a file it adds or deletes as the
    /// file's text.
    static func diffs(_ changes: [CodexAppServer.FileUpdate]) -> [DiffModel] {
        changes.map { change in
            let text = change.diff
            let unified = text.hasPrefix("@@ ") || text.hasPrefix("--- ") || text.hasPrefix("diff --git ")
            var model: DiffModel
            switch change.kind.type {
            case "add" where !unified:
                model = DiffModel.writing(text, path: change.path)
            case "delete" where !unified:
                model = DiffModel.writing("", path: change.path, previous: text)
            default:
                model = DiffModel.parse(text, path: change.path).first ?? DiffModel(path: change.path)
            }
            model.path = change.path
            model.created = change.kind.type == "add"
            model.deleted = change.kind.type == "delete"
            if let moved = change.kind.movePath, moved != change.path {
                model.oldPath = change.path
                model.path = moved
            }
            return model
        }
    }

    static func todos(_ steps: [CodexAppServer.PlanUpdated.Step]) -> [ChatTodo] {
        steps.map { step in
            ChatTodo(text: step.step, status: step.status == "completed" ? .done : step.status == "inProgress" ? .active : .pending)
        }
    }

    /// The newest request's tokens. What the conversation takes of the window is all of that request, prompt and
    /// reply, as the app reads it from Codex's own files for a chat in the terminal.
    static func usage(_ usage: CodexAppServer.TokenUsage) -> ChatUsage {
        let last = usage.last
        return ChatUsage(input: max(0, last.inputTokens - last.cachedInputTokens), cachedInput: last.cachedInputTokens,
                         output: last.outputTokens, context: last.totalTokens > 0 ? last.totalTokens : last.inputTokens + last.outputTokens,
                         prompt: last.inputTokens > 0 ? last.inputTokens : nil,
                         window: usage.modelContextWindow)
    }

    /// What an MCP tool gave back: its text, else its structured content, else its error.
    static func output(of call: CodexAppServer.McpToolCall) -> String? {
        if let error = call.error { return error.message }
        guard let result = call.result else { return nil }
        let texts = (result["content"]?.array ?? []).compactMap { part in part["type"]?.string == "text" ? part["text"]?.string : nil }
        if !texts.isEmpty { return texts.joined(separator: "\n") }
        if let structured = result["structuredContent"], structured != .null { return text(structured) }
        return result["content"].map(text)
    }

    /// The try and the tries of a retry, where the server's words count them: "retrying 2/5 in 400ms".
    static func attempt(in text: String) -> (attempt: Int, attempts: Int)? {
        guard let match = text.firstMatch(of: /(\d+)\/(\d+)/), let attempt = Int(match.1), let attempts = Int(match.2),
              attempt > 0, attempts >= attempt else { return nil }
        return (attempt, attempts)
    }

    /// A JSON value as text, as a tool call's input is kept.
    static func text(_ value: CodexAppServer.JSON) -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        return (try? encoder.encode(value)).map { String(decoding: $0, as: UTF8.self) } ?? ""
    }

    /// A line as one message, without its break, as `ChatPipe.send` takes it.
    static func message(_ line: Data) -> Data { line.last == 0x0A ? Data(line.dropLast()) : line }

    static func describe(_ error: any Error) -> String {
        (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
    }
}
