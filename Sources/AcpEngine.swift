import Foundation
import Synchronization

/// A harness that speaks ACP, the Agent Client Protocol (see `Acp`), in the Chat view: Copilot CLI, Qwen Code, Mistral
/// Vibe, Oh My Pi, Goose, OpenCode and Hermes Agent, each told in the app's own words (`ChatEvent`).
///
/// The program starts as a chat in the window starts the harness, on pipes, with the harness's words for ACP
/// (`AcpHarness.words`), so it runs on the chat's engine with the same recipe, hooks and network wiring as in its
/// terminal, and a session begun here goes on in the terminal and the other way round. The launch is a new chat's: a
/// session is gone on with by `session/load`, by its id, which says its turns again (`ChatCapabilities.replays`).
///
/// A chat goes like this. `start` sends `initialize`, then `session/new` or `session/load`, keeps the session's id, and
/// puts the session in the chat's mode, model and effort. `send` opens a turn with the person's message and sends
/// `session/prompt`, whose answer, when the turn is over, says why it stopped. The agent's `session/update`s become
/// events as they come, and its permission requests wait in the transcript until `respond` answers them, with one of
/// the agent's own options. Qwen Code asks its questions as a permission request of its own, which `answer` answers.
/// A request the app has no answer to (files, terminals, vendor methods) is refused at once, so that the agent does
/// not wait. `interrupt` sends `session/cancel`; an agent that goes on all the same, as OpenCode 1.19 does, has its
/// program ended after a moment, and the next message goes on with the session in a new one.
actor AcpEngine: ChatEngine {
    /// The engine's way to its program, as `CodexAppServerEngine` has it.
    struct Connection: Sendable {
        var output: AsyncStream<ChatPipe.Output>
        /// Sends one message, a line without its break. False once the program takes no more.
        var send: @Sendable (Data) -> Bool
        /// Ends the program and what it started.
        var stop: @Sendable () async -> Void
        /// Returns once the program holds its pipes: the person's shell files run first (see `ChatPipe.ready`).
        var ready: @Sendable () async throws -> Void = {}
        /// The app's browser, for an agent that is told of it with its session.
        var browser = BrowserWiring.Session()

        static func pipe(_ pipe: ChatPipe, browser: BrowserWiring.Session = BrowserWiring.Session()) -> Connection {
            Connection(output: pipe.output, send: { pipe.send($0) }, stop: { _ = await pipe.stop() }, ready: { try await pipe.ready() }, browser: browser)
        }
    }

    /// The name the app gives itself in `initialize`.
    static let client = "shellstar"
    /// How many of the last lines of standard error the notice of a program that ended in an error shows.
    static let errorLines = 20
    /// What the launcher writes to standard error before the words it left out (see `acp_folder_words` there).
    static let leftOutMark = "shellstar-left-out:"
    /// The helper's line on the agent's output for an agent it did not start (see `OpenCodeRules.refusalMark`).
    static let refusalMark = Data(OpenCodeRules.refusalMark.utf8)

    nonisolated let harness: String
    nonisolated let events: AsyncStream<ChatEvent>
    private let continuation: AsyncStream<ChatEvent>.Continuation
    private let tally = Mutex(0)
    nonisolated var eventCount: Int? { tally.withLock { $0 } }
    private let connect: @Sendable (ChatStart, [String]) throws -> Connection
    private let patience: Duration, grace: Duration, lull: Duration
    private let first: @Sendable (ChatStart) -> Duration?
    private let names: @Sendable () async -> [String: String]
    /// The engine's ids of its models by their other names, once they were needed (`names`).
    private var aliases: [String: String] = [:]
    /// What the ids of the person's messages, turns and texts begin with: each engine has its own, so that a chat
    /// that goes on in a new program gives none of them an id of an earlier one.
    private let tag: String

    /// What the engine offers, read without waiting for the actor.
    private struct Offered: Sendable {
        var efforts: [String] = []
        var standing = ChatEffort.Standing()
        var modes: [ChatModeOption] = []
        var models: [ChatModelOption] = []
        var commands: [ChatCommand] = []
        var capabilities: ChatCapabilities
    }
    private let offered: Mutex<Offered>
    nonisolated var efforts: [String] { offered.withLock { $0.efforts } }
    nonisolated var effortStanding: ChatEffort.Standing { offered.withLock { $0.standing } }
    nonisolated var modes: [ChatModeOption] { offered.withLock { $0.modes } }
    nonisolated var models: [ChatModelOption] { offered.withLock { $0.models } }
    nonisolated var capabilities: ChatCapabilities { offered.withLock { $0.capabilities } }
    nonisolated var commands: [ChatCommand] { offered.withLock { $0.commands } }

    private var connection: Connection?
    private var reader: Task<Void, Never>?
    /// Which program the reader reads: one started again on the same session has the next number, and what the one
    /// before still says is not heard.
    private var generation = 0
    private var nextID = 1
    /// The app's requests that something waits on, by their ids.
    private var waiters: [Int: CheckedContinuation<AcpJSON, any Error>] = [:]
    /// The prompts whose answer has not come, by their ids, with the turn each went into.
    private var prompts: [Int: String] = [:]
    private var begun: ChatStart?
    /// The chat has heard of the session: a change of what the engine can do is then said with another `.session`.
    private var introduced = false
    private var session: String?
    /// Whether the newest reply of a conversation in a folder stopped at its limit, for an agent that says only that its
    /// turn ended (`OpenCodeStore.cut`).
    private let cut: @Sendable (String, String) -> Bool
    private var agent = Acp.Agent()
    private var offer = Acp.Offer()
    /// The session's mode, model and effort by the agent's ids for them.
    private var mode: String?
    private var model: String?
    private var effort: String? { didSet { offered.withLock { $0.standing.now = effort } } }
    /// The chat has been told that the agent doesn't say which model it runs.
    private var unsaid = false
    /// The turn that runs, and the last one the person stopped.
    private var turn: String?
    private var stopped: String?
    /// When the agent last said something of a turn.
    private var heardAt = ContinuousClock.now
    private var turns = 0, messages = 0, texts = 0
    /// The chat went on with an earlier conversation.
    private var earlier = false
    /// Nothing has been said in the conversation yet.
    private var untouched: Bool { !earlier && turns == 0 }
    /// The requests to the model of the turn that runs that failed, which the agent tries again by itself.
    private var failedRequests = 0
    /// What Qwen Code has said of the tasks in the background that are over, by their ids, until it says it again.
    private var tasksTold: [String: String] = [:]
    /// `session/load` is saying the session's turns again.
    private var loading = false
    /// The chat has said why OpenCode can't search in it.
    private var toldOfSearch = false
    /// The engine is starting its program again on the same session, after a model it was not started with, and what
    /// the program says of the turns before is not said again.
    private var quiet = false
    /// The person's message `session/load` is saying, while nothing else has come since, with the agent's id of it.
    private var replayed: (id: String, message: ChatUserMessage, agent: String?)?
    /// The text or the thinking the agent is writing, and what it has written of it.
    private var segment: Segment?
    private struct Segment {
        var thought: Bool
        var id: String
        /// The agent's id of the message, where it gives one.
        var message: String?
        var text = ""
    }
    private var tools: [String: Tool] = [:]
    private struct Tool {
        var name: String
        var kind: ChatToolCall.Kind
        var title: String
        var input: AcpJSON?
        /// The output said so far, while the call runs.
        var output = ""
        var done = false
        /// The turn the agent last said something of the call in.
        var turn: String?
        /// The agent sent a diff of what it changed.
        var diffed = false
        /// Whether each file the call is about was there when the call was first heard of: what tells a file it
        /// writes whole from one it makes. Not known of a call replayed as a session loads.
        var existed: [String: Bool] = [:]
        /// The card stands for a permission request alone, for an agent that asks about no call it said (Hermes
        /// Agent's "Approve edit"): it ends as the request is answered.
        var asked = false
        /// The person's last answer about it was no.
        var refused = false
        /// The call that started the agent whose it is, for one of Copilot CLI's.
        var owner: String?
    }
    private var approvals: [String: Asked] = [:]
    private var questions: [String: Asked] = [:]
    private struct Asked {
        let request: AcpJSON
        let tool: String
        var approval: ChatApproval?
        /// The parts of a question, as many as it asked.
        var parts = 0
        let number: Int
        /// The approval's line is not the call's input, which had not said what the call does when it was asked: the call's
        /// next update may say it (see `tool`).
        var vague = false
        /// The call as the request said it.
        var call: AcpJSON = .null
    }
    private var asking = 0
    private var given: Set<String> = []
    /// The messages given for the turn that runs that the model hasn't read, in their order.
    private var added: [Added] = []
    private struct Added {
        let id: String
        let message: ChatUserMessage
        let prompt: [AcpJSON]
        /// The agent has it and gives it to the model by itself. One that isn't given can be taken back.
        var given = false
        /// The prompt it was given with.
        var request: Int?
        /// How often its own request came back with an error, and when it was written.
        var fell = 0
        var at = Date()
        /// The same with the line that a step was stopped for it.
        var stopping: Added {
            var words = message
            words.text = ChatMidway.stopping(words.text)
            return Added(id: id, message: words, prompt: prompt.map { part in
                guard case .object(var members) = part, let text = members["text"]?.string else { return part }
                members["text"] = .string(ChatMidway.stopping(text))
                return .object(members)
            }, given: given, request: request, fell: fell, at: at)
        }
    }
    /// The messages whose own request has no answer yet, by that. The chat has them as read already: an error may still come (`fell`).
    private var unsure: [Int: [Added]] = [:]
    /// How a prompt of the turn was answered that went well, while another one is open.
    private var well: Result<AcpJSON, Acp.Failure>?
    /// The requests that nobody waits for any more: their answer took too long.
    private var expired: Set<Int> = []
    /// The prompt under way is being cancelled, and not the turn: what waits goes in its place.
    private var passing = false
    /// The calls that ran as the person stopped the step for a message: they were stopped, whatever the agent says of them.
    private var ceased: Set<String> = []
    /// Those of them that began as the cancel was on its way: it ended a step it wasn't for. And those that asked first and weren't let begin.
    private var met: Set<String> = [], heldBack: Set<String> = []
    /// When the last call ended.
    private var endedAt: ContinuousClock.Instant?
    /// The look whether a step is over, of the last call that ended.
    private var steps = 0
    /// The agent's id of the message it says, where it gives one.
    private var saying: String?
    /// Goose's id of its run, which a message for it names.
    private var gooseRun: String?
    /// Mistral Vibe's subagents, which work on when its reply is over and when it is told to stop.
    private var crew = VibeCrew()
    /// How the turn ends once they are through: its reply is over.
    private var held: ChatTurn.Stop?
    private var crewTold: ChatCrew?
    private var watching = false
    /// The person stopped them, and their program is being started again without them.
    private var endsCrew = false
    /// How the subagents of the conversation that is being opened were left, by their sessions.
    private var before: [String: VibeCrew.Said] = [:]
    /// Copilot CLI's subagents, what each is writing, by its call, and the conversation's record, which says whose words are whose.
    private var copilots = CopilotCrew()
    private var drafts: [String: Segment] = [:]
    private var record: RecordTail?
    private var reading = false
    private let sessions: URL
    /// How Copilot CLI's subagents of the conversation that is being opened were left, by their calls.
    private var pastCopilots: [String: CopilotCrew.Past] = [:]
    /// The calls of OpenCode's whose agents may wait for an answer.
    private var watched: Set<String> = []
    /// OpenCode's subagents at work, by their calls: over ACP it says only that each began and ended, and what one does meanwhile is in its
    /// database.
    private var others: [String: Other] = [:]
    private struct Other: Sendable {
        let task: String
        let began: Date
        /// Its session and the database that has it, once OpenCode has written them down, and that as it was last looked at.
        var session: String?, place: URL?, stamp: String?
        var doing: AcpHistory.Doing?
    }
    private var looksAtOthers = false
    private let databases: @Sendable () -> [URL]
    /// How one of Mistral Vibe's subagents is stopped, and the calls of those that the person stopped alone, until they have ended.
    private let vibeStop: VibeStop?
    /// Subagents that go on once their call is over, and whether they are looked at.
    private var behind = BackCrew()
    private var watchesBehind = false
    private var dismissed: Set<String> = []
    /// The call whose subagent asks.
    private var nesting: String?
    private var usage = ChatUsage()
    /// What Mistral Vibe's requests took until now, and its newest request's count with the prompt's part of it.
    private var summed: (prompts: Int, replies: Int)?, counted: (context: Int, prompt: Int)?
    private var errors: [String] = []
    private var stopping = false, ended = false
    private var reason: String?
    /// Why the helper did not start the agent, when it said so.
    private var refused: ChatSetupProblem?
    /// The agent has answered `initialize`. One that has not taken it can't be followed (`ChatEngineError.unread`).
    private var greeted = false

    /// `connect` starts the program with the harness's words, `words`, for the chat that `start` describes.
    /// `messages` is what the ids of the person's messages begin with: one of the engine's own unless it is given.
    /// `patience` is how long a request other than a prompt waits for its answer, `grace` how long a stopped turn
    /// waits for the agent to say it has stopped, before the program is ended, and `lull` how long the agent says
    /// nothing before a turn it opened by itself is over (see `attend`). `aliases` says the engine's ids of its models
    /// by their other names, under which a recipe may register them, as oMLX's does for Copilot CLI: it is asked only
    /// where the agent runs a model that isn't the chat's by its name, or offers none by it. `first`: how long the start's
    /// own requests wait instead, for an agent that fetches something first (see `AcpHarness.fetching`).
    init(harness: String, messages: String? = nil, patience: Duration = .seconds(120), grace: Duration = .seconds(5), lull: Duration = .seconds(30),
         aliases: @escaping @Sendable () async -> [String: String] = { [:] }, cut: @escaping @Sendable (String, String) -> Bool = { _, _ in false },
         first: @escaping @Sendable (ChatStart) -> Duration? = { _ in nil }, vibe: URL? = nil, records: TimeInterval? = nil, sessions: URL = CopilotStore.root,
         databases: (@Sendable () -> [URL])? = nil, stops: URL? = nil, connect: @escaping @Sendable (ChatStart, [String]) throws -> Connection) {
        self.harness = harness
        names = aliases
        self.cut = cut
        self.connect = connect
        self.patience = patience
        self.first = first
        self.grace = grace
        self.lull = lull
        if let vibe { crew.root = vibe }
        if let records { crew.patience = records }
        self.sessions = sessions
        self.databases = databases ?? { harness == "hermes" ? [HermesStore.database] : [OpenCodeStore.database] + Fence.chats("opencode") }
        vibeStop = harness == "vibe" ? stops.flatMap(VibeStop.init(in:)) : nil
        tag = messages ?? "acp-" + UUID().uuidString.prefix(8).lowercased()
        offered = Mutex(Offered(modes: AcpHarness.modes(harness), capabilities: .standard(harness)))
        (events, continuation) = AsyncStream.makeStream(of: ChatEvent.self)
    }

    /// A chat in the window. `launch` makes the chat's launch for the harness as a new chat in the window is made,
    /// which the program then starts on pipes with the harness's words for ACP.
    init(harness: String, launch: @escaping @Sendable (ChatStart) throws -> ChatLaunch) {
        self.init(harness: harness, connect: { start, words in .pipe(try ChatPipe.start(launch(start).piped(words))) })
    }

    // MARK: Commands

    func start(_ start: ChatStart) async throws {
        guard connection == nil, !ended else { throw ChatEngineError.refused("This chat has started already.") }
        begun = start
        earlier = start.resume != nil
        do {
            try await open(start)
        } catch {
            stopping = true
            finish(error: Self.describe(error))
            await connection?.stop()
            throw error
        }
    }

    /// Starts the program and opens the session, new or by its id, in the chat's mode, model and effort.
    private func open(_ start: ChatStart) async throws {
        let left = try await endLeft(start)
        let connection = try connect(start, AcpHarness.words(harness))
        self.connection = connection
        try await connection.ready()
        generation += 1
        let output = connection.output, generation = generation
        reader = Task { for await piece in output { take(piece, of: generation) } }
        let hello = try await request("initialize", Acp.initialize(name: Self.client, title: appName, version: version))
        let spoken = hello["protocolVersion"]?.int
        if let spoken, spoken != Acp.protocolVersion { emit(.unread(.init(version: spoken))) }
        guard spoken == Acp.protocolVersion || spoken == nil && hello["agentCapabilities"] != nil else { throw ChatEngineError.unread(.shape) }
        greeted = true
        agent = Acp.Agent(hello)
        if adding == .between { offered.withLock { $0.capabilities.adding = .kept } }
        let cwd = AcpJSON.string(start.folder), servers = AcpJSON.array(connection.browser.servers)
        // A program started again on the session is in the mode and on the model it says, not in the last one's.
        mode = nil
        model = nil
        offer = Acp.Offer()
        let result: AcpJSON
        if let id = start.resume {
            if agent.load {
                if harness == "vibe", !quiet {
                    let root = crew.root
                    before = await VibeCrew.away { VibeLeft.ends(of: id, in: root) }
                    if ended { throw reason.map(ChatEngineError.refused) ?? ChatEngineError.notRunning }
                }
                if harness == "copilot", !quiet {
                    let root = sessions
                    pastCopilots = await VibeCrew.away { CopilotCrew.past(id, in: root) }
                    if ended { throw reason.map(ChatEngineError.refused) ?? ChatEngineError.notRunning }
                }
                loading = true
                defer { (loading, before, pastCopilots) = (false, [:], [:]) }
                do {
                    result = try await request("session/load", .object(opened(["sessionId": .string(id), "cwd": cwd, "mcpServers": servers])))
                    session = id
                    // Vibe is at it already. The main turn can still be stopped, before a message of the person's goes.
                    if left != nil { write(Acp.notification("session/cancel", .object(["sessionId": .string(id)]))) }
                } catch ChatEngineError.refused(let words) {
                    // Mistral Vibe keeps no session before something is said in it. There is nothing to go on with then.
                    guard untouched else { throw AcpHarness.earlierRefused(harness, words).map(ChatEngineError.setup) ?? .refused(words) }
                    result = try await anew(cwd, servers)
                }
                closeReplay()
            } else if agent.resume {
                result = try await request("session/resume", .object(["sessionId": .string(id), "cwd": cwd, "mcpServers": servers]))
                session = id
            } else {
                throw ChatEngineError.unsupported("go on with an earlier conversation")
            }
        } else {
            result = try await anew(cwd, servers)
        }
        if ended { throw reason.map(ChatEngineError.refused) ?? ChatEngineError.notRunning }
        take(offer: Acp.Offer(result))
        // The agent's own effort: the one it calls its default, else the one a new session has. A session gone on with is at
        // the level it was left at.
        let new = start.resume == nil || session != start.resume
        offered.withLock { offered in
            if offered.efforts.contains("default") { offered.standing.own = "default" } else if new { offered.standing.own = offered.standing.now }
        }
        // The chat's mode, model and effort, set where the session has another.
        let note = try await enter(start.permission)
        let doubt = try await settle(on: start.model)
        if let effort = start.effort, efforts.contains(effort), effort != self.effort { try? await choose(effort: effort) }
        emit(.session(id: session, model: runs(start.model) ? start.model : nil, permission: mode.map(ChatPermission.init(rawValue:)) ?? start.permission))
        introduced = true
        if start.resume == nil, let caveat = AcpHarness.caveat(harness) { emit(.notice(id: nil, ChatNote(level: .info, text: caveat))) }
        for note in [note, doubt] { if let note { emit(.notice(id: nil, note)) } }
        if let left { goesOn(left) }
    }

    /// The words that open a session, with the app's folder for Mistral Vibe beside the project (`VibeStop`).
    private func opened(_ words: [String: AcpJSON]) -> [String: AcpJSON] {
        guard let vibeStop else { return words }
        return words.merging(["additionalDirectories": .array([.string(vibeStop.folder.path)])]) { $1 }
    }

    /// Opens a session of its own, and answers with what the agent says of it.
    private func anew(_ cwd: AcpJSON, _ servers: AcpJSON) async throws -> AcpJSON {
        let result: AcpJSON
        do {
            result = try await request("session/new", .object(opened(["cwd": cwd, "mcpServers": servers])))
        } catch ChatEngineError.refused(let words) {
            throw AcpHarness.serverLost(harness, version: agent.version, words).map(ChatEngineError.setup) ?? .refused(words)
        }
        guard let id = result["sessionId"]?.string, KeptChat.named(id) else {
            throw ChatEngineError.unread(.shape)
        }
        session = id
        return result
    }

    /// Puts the session on the chat's model as it begins, where the agent says it runs another, as a session gone on
    /// with keeps the one it had: by the agent's own id for it, or by one made as its ids are. The agent has the last
    /// word: when it does not say it runs the model then, the chat does not start (`AcpHarness.modelRefused`), its
    /// program is ended, and nothing is sent. An agent that says no model at all runs on, with the note returned, once.
    private func settle(on chosen: String) async throws -> ChatNote? {
        if chosen.isEmpty || runs(chosen) { return nil }
        if model != nil { aliases = await names() }
        if runs(chosen) { return nil }
        guard model != nil || !offer.models.isEmpty || offer.option("model") != nil else {
            defer { unsaid = true }
            return unsaid ? nil : ChatNote(level: .info, text: AcpHarness.modelUnsaid(harness))
        }
        let before = shownModel
        var why: String?
        do {
            if let wanted = AcpHarness.engineProviders(harness)?.first, !onEngine { try await choose(option: Self.providerOption, wanted) }
            if !runs(chosen) {
                if let id = localModel(chosen)?.id ?? AcpHarness.modelID(chosen, like: model, harness: harness) { try await choose(model: id) }
                else { why = "it doesn’t offer it" }
            }
        } catch {
            if ended { throw error }
            why = Self.describe(error)
        }
        if runs(chosen) { return nil }
        throw ChatEngineError.setup(AcpHarness.modelRefused(harness, chosen: chosen, running: shownModel ?? before, why: why))
    }

    /// Puts the session in the chat's mode as it begins, where it is in another: Qwen Code begins in its Auto and
    /// Mistral Vibe in Accept Edits, and the person's own settings for the harness may begin any of them in a mode
    /// that never asks. An agent that can't be put in it goes on in its own mode only where that asks as much, with
    /// the note returned; else the chat does not start (`AcpHarness.modeRefused`), and its program is ended.
    private func enter(_ chosen: ChatPermission) async throws -> ChatNote? {
        let wanted = wantedMode(chosen)
        var why: String?
        if let wanted {
            if wanted == mode { return nil }
            do {
                try await setMode(wanted, saying: false)
                return nil
            } catch {
                why = Self.describe(error)
            }
        }
        let modes = modes, harness = harness, name = Harness.named(harness).name
        let asked = AcpHarness.modeName(wanted.map(ChatPermission.init(rawValue:)) ?? chosen, in: modes, harness: harness)
        let running = mode.map(ChatPermission.init(rawValue:))
        // A mode the app can't place is taken as the least far: only one that goes no further than a plan is in its place.
        let most = AcpHarness.reach(chosen, in: modes, harness: harness) ?? 0
        if let running, let reach = AcpHarness.reach(running, in: modes, harness: harness), reach <= most {
            let stays = AcpHarness.modeName(running, in: modes, harness: harness)
            let text = why.map { "\(name) couldn’t be put in \(asked) (\($0.trimmingCharacters(in: CharacterSet(charactersIn: "."))))" }
                ?? "\(name) has no mode like \(asked)"
            return ChatNote(level: why == nil ? .info : .warning, text: text + ", so it stays in \(stays), which asks as much or more.")
        }
        // In Never Ask whatever mode the agent is in asks as much.
        if most == AcpHarness.reaches.count - 1 { return nil }
        // An agent whose modes have other names now goes to the strictest that fits of those the app knows.
        let strange = modes.filter { AcpHarness.reach($0.permission, in: modes, harness: harness) == nil }.map(\.name)
        if wanted == nil, !strange.isEmpty, let kept = AcpHarness.fallback(chosen, in: modes, harness: harness),
           (try? await setMode(kept.id, saying: false)) != nil {
            return ChatNote(level: .warning, text: AcpHarness.modeUnknown(harness, strange, stays: kept.name))
        }
        throw ChatEngineError.setup(AcpHarness.modeRefused(harness, chosen: asked, running: running.map {
            AcpHarness.modeName($0, in: modes, harness: harness)
        }, why: why))
    }

    func send(_ message: ChatUserMessage) async throws {
        guard connection != nil, !ended, let session else { throw ChatEngineError.notRunning }
        let prompt = try Self.prompt(message, agent: agent)
        let turn = self.turn ?? open()
        held = nil
        tellCrew()
        // What the agent asks from now on may be about this message.
        stopped = nil
        messages += 1
        emit(.user(id: "\(tag)-\(messages)", Self.shown(message)))
        guard self.prompt(prompt, in: turn, session) != nil else { throw ChatEngineError.notRunning }
    }

    /// Mistral Vibe's reply is over and its subagents work on: it takes a message as its next then, beside them. Stop, which
    /// Send Now does where this says no, would end them all with its program (`endCrew`).
    func steer(_ message: ChatUserMessage) async throws -> Bool {
        guard held != nil, turn != nil, prompts.isEmpty, !endsCrew else { return false }
        try await send(message)
        return true
    }

    // MARK: A message while a turn runs

    func add(_ message: ChatUserMessage, stopping now: Bool) async throws -> ChatAdded {
        guard connection != nil, !ended, !stopping, !loading, !endsCrew, let session, let turn, turn != stopped else { return .refused }
        if try await steer(message) { return .went }
        var one = Added(id: "\(tag)-\(messages + 1)", message: Self.shown(message), prompt: try Self.prompt(message, agent: agent))
        messages += 1
        if now {
            added.append(one)
            pass()
            return .waits(id: one.id)
        }
        switch adding {
        case .joins:
            one.request = prompt(one.prompt, in: turn, session)
            guard one.request != nil else { throw ChatEngineError.notRunning }
            one.given = true
            added.append(one)
        case .steers:
            // Without a run's id, or refused, it waits here as with an agent that has no way of its own.
            guard let gooseRun else { added.append(one); break }
            one.given = true
            added.append(one)
            let words: [String: AcpJSON] = ["sessionId": .string(session), "expectedRunId": .string(gooseRun), "prompt": .array(one.prompt)]
            // One that has no answer in time may be there all the same: Goose says so as the model reads it.
            let asked = nextID
            if (try? await request("_goose/unstable/session/steer", .object(words))) == nil, !expired.contains(asked), let place = added.firstIndex(where: { $0.id == one.id }) {
                added[place].given = false
                stepped()
            }
        case .command:
            added.append(one)
            if busy(turn) { giveByCommand() }
        case .asks, .between: added.append(one)
        }
        return .waits(id: one.id)
    }

    /// Hermes Agent gets what waits while a call is under way. While it writes it says nothing by which one would know that the model
    /// has it: then it waits here for the next call, or for the turn's end. One with files waits for the end of the step.
    private func giveByCommand() {
        guard adding == .command, let session, let turn, turn != stopped, !passing else { return }
        for place in added.indices where !added[place].given && added[place].message.attachments.isEmpty {
            guard let text = added[place].prompt.first?["text"]?.string else { continue }
            added[place].request = prompt([.object(["type": .string("text"), "text": .string("/steer " + text)])], in: turn, session)
            added[place].given = added[place].request != nil
        }
    }

    func takeBack(_ id: String) async -> Bool {
        guard let place = added.firstIndex(where: { $0.id == id }), !added[place].given else { return false }
        // The prompt is on its way out for it, and would leave nothing in its place.
        guard !passing || added.contains(where: { !$0.given && $0.id != id }) else { return false }
        added.remove(at: place)
        return true
    }

    /// How this agent takes one, by its version too.
    private var adding: AcpHarness.Adding { AcpHarness.adding(harness, version: agent.version) }

    /// Sends a prompt into the turn, and says its request's id. Nil when the program takes no more.
    private func prompt(_ prompt: [AcpJSON], in turn: String, _ session: String) -> Int? {
        let id = nextID
        nextID += 1
        prompts[id] = turn
        guard write(Acp.request(id, "session/prompt", .object(["sessionId": .string(session), "prompt": .array(prompt)]))) else {
            prompts[id] = nil
            return nil
        }
        return id
    }
    /// A message's own request came back with an error, before its step was over or long after: OpenCode 1 answers so now and then, and the
    /// model never gets it. A message is where the model read it, or it waits: so it leaves the chat again, if it stood there, and is given
    /// once more, after the step under way or, with nothing else open in the turn, at once. After a second error it waits for the person,
    /// and at once where nothing says whether it arrived: given on a guess, the model might have it twice. The same is asked of one that a
    /// Stop met before the model had read it.
    private func fell(_ ones: [Added], shown: Bool, in turn: String, _ result: Result<AcpJSON, Acp.Failure>) {
        added.removeAll { one in ones.contains { $0.id == one.id } }
        // The turn stays open until it is known what becomes of them.
        let open = -nextID
        nextID += 1
        prompts[open] = turn
        Task {
            var left: [Added] = [], unknown: [Added] = []
            for one in ones {
                switch await arrived(one, result) {
                case true?: if !shown { say(one) }
                case false?: left.append(one)
                case nil: unknown.append(one)
                }
            }
            prompts[open] = nil
            guard self.turn == turn, !ended else { return }
            let ends = turn == stopped || stopping
            let name = Harness.named(harness).name
            for one in unknown { emit(.unsaid(id: one.id, kept: true, why: ends ? "\(name) may have it already" : "\(name) answered with an error")) }
            for one in left where ends || one.fell > 0 { emit(.unsaid(id: one.id, kept: !ends, why: "\(name) didn’t take it, twice")) }
            let again: [Added] = ends ? [] : left.filter { $0.fell == 0 }.map { one in
                var one = one
                (one.fell, one.given, one.request) = (1, false, nil)
                return one
            }
            if !again.isEmpty {
                if !prompts.values.contains(turn), let session, let request = prompt(again.flatMap(\.prompt), in: turn, session) {
                    if !shown { again.forEach(say) }
                    unsure[request] = again
                } else {
                    if shown { for one in again { emit(.unsaid(id: one.id, kept: false, why: nil)) } }
                    added += again
                    stepped()
                }
            }
            guard !prompts.values.contains(turn) else { return }
            if turn == stopped { close(.cancelled) } else { answered(turn, well ?? result) }
        }
    }
    private func say(_ one: Added) {
        endSegment()
        emit(.user(id: one.id, one.message))
    }
    /// Whether the agent has the message, though it answered with an error: an answer that only refuses it tells, and its database.
    /// Nil where neither does.
    private func arrived(_ one: Added, _ result: Result<AcpJSON, Acp.Failure>) async -> Bool? {
        if case .failure(let failure) = result, failure.refuses { return false }
        if ["opencode", "hermes"].contains(harness), let session, let text = one.prompt.first?["text"]?.string {
            let databases = databases
            // It may be in the middle of something for a moment. And Hermes Agent writes one that a Stop met down only as the command it ended is
            // over: that it isn't there yet is asked again, as one that is given back though Hermes has it could go twice.
            var known = false
            for look in 0 ..< 3 {
                if look > 0 { try? await Task.sleep(for: .milliseconds(200)) }
                let told = await VibeCrew.away { [harness] in
                    databases().compactMap { harness == "hermes" ? AcpHistory.hermesHas(text, in: session, since: one.at, at: $0) : AcpHistory.opencodeHas(text, in: session, since: one.at, at: $0) }
                }
                if told.contains(true) { return true }
                if !told.isEmpty, harness != "hermes" { return false }
                known = known || !told.isEmpty
            }
            if known { return false }
        }
        return nil
    }

    /// How long nothing more has to come after a call for its step to be over. In a program that the model wrote, as Mistral Vibe's,
    /// one call begins as the one before ends, and the agent says nothing of the program around them. No longer than that: a quick model
    /// begins its next step soon after, and the cancel would end it (see `met`).
    static let pause = Duration.milliseconds(100)

    /// A call has ended. With none left the model's next request goes, and what waits goes with it.
    private func stepped() {
        endedAt = .now
        guard !added.isEmpty, !loading else { return }
        steps += 1
        let step = steps
        guard stands else { return }
        // The agent gives the model what it has by itself. Goose says so (`user`), and Hermes Agent has it once it has answered: until then
        // it may stay for the step after, or for the next prompt, which Hermes begins with it before the turn is over.
        if adding != .steers { readGiven(answered: adding == .command) }
        guard added.contains(where: { !$0.given }), adding != .asks else { return }
        Task {
            try? await Task.sleep(for: Self.pause)
            guard step == steps, stands else { return }
            pass()
        }
    }
    /// A call asks first, no other is under way, and a message waits: it goes in before that one, which has not begun. The model hears
    /// that its step was stopped, and takes it again. A quick model may leave no other gap.
    private func yields(_ id: String) -> Bool {
        guard let turn, turn != stopped, !loading, adding != .asks, prompts.values.contains(turn), added.contains(where: { !$0.given }), approvals.isEmpty, questions.isEmpty,
              !tools.contains(where: { $0.key != id && $0.value.turn == turn && !$0.value.done }) else { return false }
        // In a program of the model's the next call asks as the one before ends: it is of the same step.
        return harness != "vibe" || endedAt.map { ContinuousClock.now - $0 > Self.pause } ?? true
    }
    /// How a call reads that ended for a message.
    private func ceasing(_ id: String) -> ChatToolUpdate { ChatToolUpdate(status: .cancelled, unanswered: heldBack.contains(id) ? true : nil) }
    /// No call of the turn is under way, and nobody is asked anything.
    private var stands: Bool { turn.map { $0 != stopped && !busy($0) } ?? false }

    /// The messages the agent had are with the model now.
    private func readGiven(_ most: Int = .max, answered: Bool = false) {
        let read = added.filter { one in one.given && !(answered && one.request.map { prompts[$0] != nil } ?? false) }.prefix(most)
        guard !read.isEmpty else { return }
        added.removeAll { one in read.contains { $0.id == one.id } }
        for one in read {
            if let request = one.request, prompts[request] != nil { unsure[request, default: []].append(one) }
            say(one)
        }
    }

    /// Cancels the prompt under way for what waits. A turn that no prompt is in, which the agent began by itself, takes it as it is.
    /// What works beside the turn, as Mistral Vibe's subagents, goes on: this is no Stop.
    private func pass() {
        guard !passing, let session, let turn, added.contains(where: { !$0.given }) else { return }
        guard prompts.values.contains(turn) else { _ = passed(turn); return }
        passing = true
        ceased.formUnion(tools.filter { $0.value.turn == turn && !$0.value.done }.keys)
        let cancel = Acp.notification("session/cancel", .object(["sessionId": .string(session)]))
        write(cancel)
        // One that came between two requests may not take (Mistral Vibe 3.2.9, once in three tries), and OpenCode's fails now and then.
        Task {
            for _ in 0 ..< 3 {
                try? await Task.sleep(for: grace / 3)
                guard passing, self.turn == turn, turn != stopped, !ended else { return }
                write(cancel)
            }
        }
    }
    /// The prompt is over: what waits goes as the next one, in the same turn. False when nothing waits any more.
    private func passed(_ turn: String) -> Bool {
        passing = false
        // The model is told that a step was stopped for it, and runs that again.
        let cut = !met.isEmpty, going = added.filter { !$0.given }.map { cut ? $0.stopping : $0 }
        met = []
        // As the app goes, what waits stays with the chat, which keeps it.
        guard !stopping, let session, !going.isEmpty, let request = prompt(going.flatMap(\.prompt), in: turn, session) else { return false }
        // OpenCode 1 may answer this one with an error too.
        if adding == .joins { unsure[request] = going }
        added.removeAll { !$0.given }
        endSegment()
        // One that the agent says nothing more of would keep the next step from ever being over.
        for id in ceased where tools[id]?.done == false {
            tools[id]?.done = true
            emit(.toolUpdated(id: id, ceasing(id)))
        }
        for one in going { emit(.user(id: one.id, one.message)) }
        return true
    }

    /// Qwen Code asks for what waits, after each step. One refusal, and it asks no more in the turn. It has other questions by the
    /// same name, for an editor's own queue: those are refused as ever.
    private func drained(_ id: AcpJSON, _ params: AcpJSON) {
        guard params["waitForUserInput"]?.bool != true else { return refuse(id, "craft/drainMidTurnQueue") }
        let going = turn == nil || turn == stopped || passing ? [] : added
        var answer: [String: AcpJSON] = ["hasQueuedPrompt": .bool(false)]
        if going.contains(where: { $0.prompt.count > 1 || $0.prompt.first?["text"] == nil }) {
            answer["items"] = .array(going.map { .object(["content": .array($0.prompt), "displayText": .string($0.message.text)]) })
        } else {
            answer["messages"] = .array(going.compactMap { $0.prompt.first?["text"] })
        }
        guard write(Acp.result(id, .object(answer))), !going.isEmpty else { return }
        added = []
        endSegment()
        for one in going { emit(.user(id: one.id, one.message)) }
    }
    private func refuse(_ id: AcpJSON, _ method: String) { write(Acp.error(id, code: Acp.notFound, "Method not found: \(method)")) }

    /// The message as the chat shows it: without the words that were read out of its files.
    private static func shown(_ message: ChatUserMessage) -> ChatUserMessage {
        var shown = message
        for index in shown.attachments.indices { shown.attachments[index].words = nil }
        return shown
    }

    func interrupt() async {
        guard connection != nil, !ended, let session, let turn else { return }
        stopped = turn
        passing = false
        cancelApprovals()
        cancelQuestions()
        write(Acp.notification("session/cancel", .object(["sessionId": .string(session)])))
        if harness == "hermes", !behind.working.isEmpty, prompts.isEmpty { return close(.cancelled) }
        if !crew.left.isEmpty || opens || endsBehind { return endCrew(turn) }
        let grace = grace, again = AcpHarness.cancelsAgain(harness) ? grace / 3 : nil
        Task {
            if let again {
                try? await Task.sleep(for: again)
                cancelAgain(turn)
                try? await Task.sleep(for: grace - again)
            } else {
                try? await Task.sleep(for: grace)
            }
            await overdue(turn)
        }
    }

    /// The cancel once more, for an agent whose first one may not take (`AcpHarness.cancelsAgain`), while the turn runs.
    private func cancelAgain(_ stopped: String) {
        guard turn == stopped, !ended, !stopping, let session else { return }
        write(Acp.notification("session/cancel", .object(["sessionId": .string(session)])))
    }

    func respond(to approval: String, with option: ChatApproval.Option) async throws {
        guard let asked = approvals[approval], let offered = asked.approval else { throw ChatEngineError.unknown(approval) }
        guard let choice = offered.choices.first(where: { $0.option == option }) else {
            throw ChatEngineError.unsupported(option == .always ? "allow this from now on" : option == .session
                                              ? "allow this for the rest of the chat" : "answer this way")
        }
        try await respond(to: approval, choosing: choice.id)
    }

    func respond(to approval: String, choosing choice: String) async throws {
        guard let asked = approvals[approval], var offered = asked.approval else { throw ChatEngineError.unknown(approval) }
        guard let chosen = offered.choices.first(where: { $0.id == choice }) else { throw ChatEngineError.unknown(choice) }
        let outcome = chosen == Self.denial ? AcpJSON.object(["outcome": .object(["outcome": .string("cancelled")])])
            : .object(["outcome": .object(["outcome": .string("selected"), "optionId": .string(chosen.id)])])
        guard write(Acp.result(asked.request, outcome)) else { throw ChatEngineError.notRunning }
        approvals[approval] = nil
        heardAt = .now
        offered.picked = chosen.id
        emit(.approval(id: approval, offered))
        emit(.approvalResolved(id: approval, .chosen(chosen.option)))
        settle(asked.tool, allowed: chosen.kind.allows)
        copilotsAsk()
    }

    /// Answers Qwen Code's question: its Submit, with what was said to each part by the part's number, in the field it
    /// reads beside the outcome. Nothing said to any part declines it.
    func answer(_ question: String, with answers: [[String]]) async throws {
        guard let asked = questions[question] else { throw ChatEngineError.unknown(question) }
        var said: [String: AcpJSON] = [:]
        for (index, words) in answers.prefix(asked.parts).enumerated() {
            let words = words.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
            if !words.isEmpty { said[String(index)] = .string(words.joined(separator: ", ")) }
        }
        let answer: AcpJSON = said.isEmpty
            ? .object(["outcome": .object(["outcome": .string("selected"), "optionId": .string("cancel")])])
            : .object(["outcome": .object(["outcome": .string("selected"), "optionId": .string("proceed_once")]), "answers": .object(said)])
        guard write(Acp.result(asked.request, answer)) else { throw ChatEngineError.notRunning }
        questions[question] = nil
        heardAt = .now
        emit(.questionResolved(id: question, said.isEmpty ? .cancelled : .answered(answers)))
    }

    /// Qwen Code takes words only as the answer of one of its questions, by its number, and leaves out any other: the
    /// person's go with the first that has no answer. Files have no place there.
    func answer(_ question: String, saying message: ChatUserMessage, with ticked: [[String]]) async throws -> Bool {
        guard let asked = questions[question] else { throw ChatEngineError.unknown(question) }
        guard message.attachments.isEmpty, asked.parts > 0 else { return false }
        var said: [String: AcpJSON] = [:]
        let place = (0 ..< asked.parts).first { !ticked.indices.contains($0) || ticked[$0].isEmpty } ?? asked.parts - 1
        for index in 0 ..< asked.parts {
            let words = (ticked.indices.contains(index) ? ticked[index] : []) + (index == place ? [message.text] : [])
            if !words.isEmpty { said[String(index)] = .string(words.joined(separator: ", ")) }
        }
        let answer = AcpJSON.object(["outcome": .object(["outcome": .string("selected"), "optionId": .string("proceed_once")]), "answers": .object(said)])
        guard write(Acp.result(asked.request, answer)) else { throw ChatEngineError.notRunning }
        questions[question] = nil
        heardAt = .now
        emit(.questionResolved(id: question, .said(with: ticked)))
        emit(.user(id: "answer:" + question, ChatUserMessage(text: message.text, answer: true)))
        return true
    }

    /// One of the agent's models on the chat's engine, by the engine's id for it. A model the agent does not offer,
    /// as one its recipe was not started with, starts the program again on it, going on with the same session.
    func setModel(_ next: String) async throws {
        guard connection != nil, !ended else { throw ChatEngineError.notRunning }
        guard capabilities.modelSwitch else { throw ChatEngineError.unsupported("change the model while it runs") }
        let before = session
        if localModel(next) == nil { aliases = await names() }
        if let option = localModel(next) {
            if !runs(next) {
                try await choose(model: option.id)
                guard runs(next) else {
                    let name = Harness.named(harness).name
                    throw ChatEngineError.refused("\(name) didn’t change to \(next)" + (shownModel.map { ": it says it runs \($0)." } ?? "."))
                }
            }
        } else {
            try await relaunch(model: next)
        }
        // By its id too, when nothing was said yet and it is another one now (`anew`).
        emit(.session(id: session == before ? nil : session, model: next, permission: nil))
    }

    func setPermission(_ permission: ChatPermission) async throws {
        guard connection != nil, !ended else { throw ChatEngineError.notRunning }
        guard let wanted = wantedMode(permission) else {
            // A harness without modes runs as it does: there is nothing to set.
            if modes.isEmpty, offer.option("mode") == nil { return }
            throw ChatEngineError.unsupported("run in the mode “\(ChatPermissionMode.title(permission.rawValue))”")
        }
        try await setMode(wanted, saying: true)
    }

    func setMode(_ id: String) async throws { try await setPermission(ChatPermission(rawValue: id)) }

    func setEffort(_ level: String?) async throws {
        guard connection != nil, !ended else { throw ChatEngineError.notRunning }
        guard let next = level ?? effortStanding.own else { throw ChatEngineError.unsupported("go back to an effort of its own, which it does not say") }
        guard efforts.contains(next) else { throw ChatEngineError.unsupported("think at “\(next)”") }
        try await choose(effort: next)
    }

    func stop() async {
        guard !ended else { return }
        guard let connection else { return finish(error: nil) }
        stopping = true
        cancelApprovals()
        cancelQuestions()
        await cancelBeforeEnd()
        await connection.stop()
        finish(error: nil)
    }
    /// How long the agent has to note that its turn was cancelled, as closing and quitting wait for it.
    static let noting = Duration.seconds(1)
    private func cancelBeforeEnd() async {
        guard AcpHarness.cancelsBeforeEnd(harness), let turn, let session else { return }
        // One the person has just stopped has been told already.
        if stopped != turn { write(Acp.notification("session/cancel", .object(["sessionId": .string(session)]))) }
        let clock = ContinuousClock(), limit = clock.now + Self.noting
        while !ended, !prompts.isEmpty, clock.now < limit { try? await Task.sleep(for: .milliseconds(20)) }
    }

    // MARK: Options

    /// The agent's mode for a permission: its own id, or the one nearest to the app's mode.
    private func wantedMode(_ permission: ChatPermission) -> String? {
        let ids = modes.map(\.id)
        if ids.contains(permission.rawValue) { return permission.rawValue }
        return modes.first { $0.nearest == permission }?.id
    }

    private func setMode(_ id: String, saying: Bool) async throws {
        guard let session else { throw ChatEngineError.notRunning }
        if !offer.modes.isEmpty {
            try await settled(request("session/set_mode", .object(["sessionId": .string(session), "modeId": .string(id)])))
        } else if let option = offer.option("mode") {
            try await settled(request("session/set_config_option", .object(["sessionId": .string(session), "configId": .string(option.id),
                                                                            "value": .string(id)])))
        } else {
            throw ChatEngineError.unsupported("change its mode")
        }
        mode = id
        if saying { emit(.session(id: nil, model: nil, permission: ChatPermission(rawValue: id))) }
    }

    private func choose(model id: String) async throws {
        guard let session else { throw ChatEngineError.notRunning }
        let answer: AcpJSON, before = model
        if !offer.models.isEmpty {
            answer = try await request("session/set_model", .object(["sessionId": .string(session), "modelId": .string(id)]))
        } else if let option = offer.option("model") {
            answer = try await request("session/set_config_option", .object(["sessionId": .string(session), "configId": .string(option.id),
                                                                              "value": .string(id)]))
        } else {
            throw ChatEngineError.unsupported("change the model")
        }
        // The answer is the agent's yes, but for one that says which model it runs, in its options here or before it.
        if model == before { model = id }
        settled(answer)
    }

    private func choose(option id: String, _ value: String) async throws {
        guard let session else { throw ChatEngineError.notRunning }
        try await settled(request("session/set_config_option", .object(["sessionId": .string(session), "configId": .string(id), "value": .string(value)])))
    }

    private func choose(effort next: String) async throws {
        guard let session, let option = offer.option("thought_level") else { throw ChatEngineError.unsupported("change the reasoning effort") }
        let before = effort
        try await settled(request("session/set_config_option", .object(["sessionId": .string(session), "configId": .string(option.id),
                                                                        "value": .string(next)])))
        // The answer is the agent's yes, but for one that says which level it is at.
        if effort == before { effort = next }
    }

    /// An answer that is a set of options says them: some agents answer `set_config_option` with all of them.
    private func settled(_ result: AcpJSON) {
        if result["configOptions"] != nil { take(offer: Acp.Offer(result), merge: true) }
    }

    /// The agent's model that runs `model` of the chat's engine.
    private func localModel(_ model: String) -> ChatModelOption? {
        models.first { $0.engineModel == model } ?? models.first { $0.engineModel.map { same($0, model) } ?? false }
    }
    private func same(_ said: String, _ model: String) -> Bool { AcpHarness.same(aliases[said] ?? said, aliases[model] ?? model) }

    /// Goose's option for a session's provider.
    private static let providerOption = "provider"
    /// Whether the session's provider is the chat's engine, for a harness that has an option for it.
    private var onEngine: Bool {
        guard let engines = AcpHarness.engineProviders(harness),
              let current = offer.options.first(where: { $0.id == Self.providerOption })?.current else { return true }
        return engines.contains(current)
    }
    /// The agent's words for the model it says it runs, nil where it says none.
    private var said: Acp.Option.Choice? {
        guard let model else { return nil }
        return (offer.models.isEmpty ? offer.option("model")?.choices ?? [] : offer.models).first { $0.value == model }
            ?? Acp.Option.Choice(value: model, name: "")
    }
    /// The model the agent says it runs, by the engine's id for it: nil for one of another engine's, and where it says none.
    private var running: String? {
        guard onEngine, let said else { return nil }
        let listed = (offer.models.isEmpty ? offer.option("model")?.choices ?? [] : offer.models).map(\.value)
        return AcpHarness.engineModel(said.value, name: said.name, harness: harness, current: said.value, listed: listed).map { aliases[$0] ?? $0 }
    }
    private func runs(_ model: String) -> Bool { running.map { same($0, model) } ?? false }
    /// The model the agent says it runs, for the person: another engine's with its provider.
    private var shownModel: String? {
        guard let said else { return nil }
        if let running { return running }
        let provider = onEngine ? nil : offer.options.first { $0.id == Self.providerOption }?.current
        return provider.map { "\(said.value) (\($0))" } ?? said.value
    }

    /// What a session's answer or a `config_option_update` says of its modes, models and efforts.
    private func take(offer next: Acp.Offer, merge: Bool = false) {
        var next = next
        if merge || (next.modes.isEmpty && next.models.isEmpty && !next.options.isEmpty && !offer.options.isEmpty) {
            // An update of the options alone keeps the modes and models the session said, and the ones it runs in
            // now: Hermes Agent says its options after every turn and change, with its edit policy's own words.
            if next.modes.isEmpty { next.modes = offer.modes; next.mode = next.mode ?? mode ?? offer.mode }
            // The model as the option says it now, for an agent that says its models apart as well.
            if next.models.isEmpty { next.models = offer.models; next.model = next.model ?? next.option("model")?.current ?? model ?? offer.model }
        }
        offer = next
        let modeOption = next.option("mode"), modelOption = next.option("model"), effortOption = next.option("thought_level")
        let modeChoices = next.modes.isEmpty ? modeOption?.choices ?? [] : next.modes
        mode = (next.modes.isEmpty ? modeOption?.current : next.mode) ?? mode
        let modelChoices = next.models.isEmpty ? modelOption?.choices ?? [] : next.models
        model = (next.models.isEmpty ? modelOption?.current : next.model) ?? model
        effort = effortOption?.current ?? effort
        let harness = harness, agent = agent
        let modes = modeChoices.map { AcpHarness.mode($0.value, name: $0.name, description: $0.description, harness: harness) }
        let current = model, listed = modelChoices.map(\.value)
        let models = modelChoices.compactMap { choice -> ChatModelOption? in
            guard let local = AcpHarness.engineModel(choice.value, name: choice.name, harness: harness, current: current, listed: listed) else { return nil }
            return ChatModelOption(id: choice.value, name: choice.name, description: choice.description, engineModel: local)
        }
        let efforts = (effortOption?.choices.map(\.value) ?? []).count > 1 ? effortOption?.choices.map(\.value) ?? [] : []
        // This version may take a message in another way than the harness's others, as OpenCode 2 does.
        let between = adding == .between
        offered.withLock { offered in
            if !modes.isEmpty { offered.modes = modes }
            offered.models = models
            offered.efforts = efforts
            var can = ChatCapabilities.standard(harness)
            can.images = agent.images
            can.effort = !efforts.isEmpty
            can.modes = !offered.modes.isEmpty
            can.compacts = Self.compactCommand(offered.commands) != nil
            if between { can.adding = .kept }
            offered.capabilities = can
        }
    }

    /// Starts the program again on the same session with another model of the chat's engine, which its recipe then
    /// registers: what it says of the session's turns again is not said, the chat has them.
    private func relaunch(model next: String) async throws {
        guard turn == nil, prompts.isEmpty, !endsCrew else { throw ChatEngineError.refused("The model changes once the turn has ended.") }
        try await restart(on: next)
    }
    private func restart(on next: String) async throws {
        guard var start = begun, let session else { throw ChatEngineError.notRunning }
        start.model = next
        start.resume = session
        start.permission = mode.map(ChatPermission.init(rawValue:)) ?? start.permission
        start.effort = effort
        let old = connection
        reader?.cancel()
        connection = nil
        // The end of the program before is not heard: one that ends from here on is the new one's, and says why.
        generation += 1
        quiet = true
        defer { quiet = false }
        stopping = true
        await old?.stop()
        stopping = false
        for waiter in waiters.values { waiter.resume(throwing: ChatEngineError.notRunning) }
        waiters = [:]
        tools = [:]
        segment = nil
        errors = []
        do {
            try await open(start)
        } catch {
            // The chat does not go on in a program that opened the session in part, or in a mode it was not to.
            stopping = true
            finish(error: Self.describe(error))
            await connection?.stop()
            throw error
        }
        begun = start
    }

    // MARK: Requests

    /// Sends a request and waits for its answer, for `patience` at most.
    private func request(_ method: String, _ params: AcpJSON) async throws -> AcpJSON {
        guard let connection, !ended else { throw reason.map(ChatEngineError.refused) ?? ChatEngineError.notRunning }
        let id = nextID
        nextID += 1
        let patience = introduced ? patience : max(patience, begun.flatMap(first) ?? patience), name = Harness.named(harness).name
        return try await withCheckedThrowingContinuation { waiter in
            waiters[id] = waiter
            if !connection.send(Acp.request(id, method, params)) {
                waiters[id] = nil
                waiter.resume(throwing: ChatEngineError.notRunning)
                return
            }
            Task {
                try? await Task.sleep(for: patience)
                expire(id, name: name)
            }
        }
    }

    private func expire(_ id: Int, name: String) {
        guard let waiter = waiters.removeValue(forKey: id) else { return }
        expired.insert(id)
        waiter.resume(throwing: greeted ? ChatEngineError.refused("\(name) did not answer in time.") : .unread(.silent))
    }

    /// Writes a line that waits for nothing: a notification, an answer.
    @discardableResult private func write(_ line: Data) -> Bool {
        guard let connection, !ended else { return false }
        return connection.send(line)
    }

    /// A stopped turn that the agent has not ended in time: the program is ended, as closing its terminal would, and
    /// the next message goes on with the session in a new one. A turn the agent opened by itself has no answer that
    /// ends it, so one that has gone quiet is over.
    private func overdue(_ stopped: String) async {
        guard turn == stopped, !ended, !stopping else { return }
        // One of Vibe's subagents that began as the turn was stopped.
        if !crew.left.isEmpty || opens { return endCrew(stopped) }
        if !prompts.values.contains(stopped), !busy(stopped), ContinuousClock.now - heardAt >= grace / 2 { return close(.cancelled) }
        let name = Harness.named(harness).name
        emit(.notice(id: nil, ChatNote(level: .warning, text: "\(name) did not stop the turn, so its program was ended. The next message goes on with the conversation.")))
        await stop()
    }

    /// Answers every approval that waits as cancelled, which stops its turn, in the order they were asked.
    private func cancelApprovals() {
        for (id, asked) in approvals.sorted(by: { $0.value.number < $1.value.number }) {
            write(Acp.result(asked.request, .object(["outcome": .object(["outcome": .string("cancelled")])])))
            emit(.approvalResolved(id: id, .cancelled))
            settle(asked.tool, allowed: false)
        }
        approvals = [:]
    }

    /// The call an approval was about, once it is answered: one the agent runs goes on, and the card of a request
    /// alone ends.
    private func settle(_ tool: String, allowed: Bool) {
        guard let call = tools[tool], !call.done else { return }
        tools[tool]?.refused = !allowed
        if call.asked {
            tools[tool]?.done = true
            if allowed, call.owner == nil {
                // Whose it is, or what came of it, nobody says: Goose asks for its subagents this way, and Hermes Agent for a call that it
                // says beside. So it doesn't end as a step of the conversation's own does (`ChatSessionController.step`).
                emit(.toolInput(id: tool, nil))
                emit(.toolUpdated(id: tool, ChatToolUpdate(status: .done)))
            } else if allowed { emit(.toolFinished(id: tool, output: nil, failed: false)) } else { emit(.toolUpdated(id: tool, ChatToolUpdate(status: .cancelled))) }
        } else if allowed {
            emit(.toolUpdated(id: tool, ChatToolUpdate(status: .running)))
        }
    }

    /// The agent no longer waits for what it asked, which then leaves the chat: it withdrew the request, or the call it
    /// was about has ended, as Hermes Agent's does five minutes after it asked (`approvals.timeout`). An answer now would
    /// say something was allowed that never ran. `ended`: the call says its own end.
    private func withdraw(ended: Bool = false, where gone: (Asked) -> Bool) {
        for (id, asked) in (approvals.merging(questions) { one, _ in one }).sorted(by: { $0.value.number < $1.value.number }) where gone(asked) {
            write(Acp.error(asked.request, code: Acp.requestCancelled, "Request cancelled"))
            if approvals.removeValue(forKey: id) != nil {
                emit(.approvalResolved(id: id, .cancelled))
                if !ended { settle(asked.tool, allowed: false) }
            } else if questions.removeValue(forKey: id) != nil {
                emit(.questionResolved(id: id, .cancelled))
            }
        }
    }

    private func cancelQuestions() {
        for (id, asked) in questions.sorted(by: { $0.value.number < $1.value.number }) {
            write(Acp.result(asked.request, .object(["outcome": .object(["outcome": .string("cancelled")])])))
            emit(.questionResolved(id: id, .cancelled))
        }
        questions = [:]
    }

    /// The agent's command that compacts the conversation, as its terminal's does: /compact, or Qwen Code's and Hermes
    /// Agent's /compress. OpenCode offers none over ACP.
    static func compactCommand(_ commands: [ChatCommand]) -> ChatCommand? {
        commands.first { $0.name == "compact" } ?? commands.first { $0.name == "compress" }
    }

    func compact() async throws {
        guard let command = Self.compactCommand(commands) else {
            throw ChatEngineError.unsupported("compact the conversation in the Chat view")
        }
        guard let connection, !ended, let session else { throw ChatEngineError.notRunning }
        let turn = self.turn ?? open()
        held = nil
        tellCrew()
        stopped = nil
        shorten(automatic: false, in: turn)
        let id = nextID
        nextID += 1
        prompts[id] = turn
        guard connection.send(Acp.request(id, "session/prompt", .object(["sessionId": .string(session), "prompt": .array([.object(["type": .string("text"), "text": .string(command.line(""))])])]))) else {
            prompts[id] = nil
            throw ChatEngineError.notRunning
        }
    }
    /// Its own compact command is no message of the person's: the chat has one line for it.
    func run(_ command: ChatCommand, arguments: String) async throws {
        if arguments.isEmpty, command.name == Self.compactCommand(commands)?.name { return try await compact() }
        try await send(ChatUserMessage(text: command.line(arguments)))
    }

    /// The conversation is being compacted: the line in the chat, and for one that the person asked for its turn and what the agent says
    /// of it meanwhile ("Compressing context...", a tool call), which shows only if it came to nothing.
    private var shortening: (id: String, automatic: Bool, turn: String?, said: String)?
    private var shortenings = 0
    /// The count from before the last compaction. Mistral Vibe says it once more as the next message goes.
    private var stale: Int?

    private func shorten(automatic: Bool, in turn: String? = nil) {
        guard shortening == nil else { return }
        endSegment()
        shortenings += 1
        shortening = ("\(tag)-compaction-\(shortenings)", automatic, turn, "")
        emit(.compaction(id: shortening!.id, ChatCompaction(automatic: automatic, done: false)))
    }
    private func shortened(before: Int? = nil, failed: Bool = false) {
        guard let done = shortening else { return }
        shortening = nil
        if !failed, !loading {
            stale = usage.context
            (usage.context, usage.prompt, counted) = (nil, nil, nil)
        }
        emit(.compaction(id: done.id, ChatCompaction(automatic: done.automatic, before: before, done: true, failed: failed)))
    }
    /// What an agent says of a compaction, by itself or because the person asked. Qwen Code marks its words for it, and Mistral Vibe its tool call.
    private func shortens(_ update: AcpJSON) -> Bool {
        let kind = update["sessionUpdate"]?.string, asked = shortening?.automatic == false
        if let phase = update["_meta"]?["contextCompression"]?["phase"]?.string {
            if turn == nil { open() }
            shorten(automatic: true)
            if phase == "done" { shortened(before: update["_meta"]?["contextCompression"]?["originalTokenCount"]?.int) }
            else if phase != "progress" { shortening?.said += Acp.text(update["content"]) ?? "" }
            return true
        }
        if kind == "tool_call" || kind == "tool_call_update", update["_meta"]?["checkpoint_kind"]?.string == "compaction" {
            if turn == nil { open() }
            shorten(automatic: update["rawInput"]?["trigger"]?.string != "manual")
            // One that was asked for is over with its turn: Vibe leaves this call open then.
            switch update["status"]?.string {
            case "completed": shortened()
            case "failed", "cancelled": if !asked { shortened(failed: true) }
            default: break
            }
            return true
        }
        guard asked else { return false }
        switch kind {
        case "agent_message_chunk":
            guard let text = Acp.text(update["content"]), !text.isEmpty else { return false }
            shortening?.said += text
            return true
        case "tool_call", "tool_call_update": return true
        default: return false
        }
    }
    /// The turn of a compaction is over. Whether it came to anything the agent says in words, if at all.
    private func endShortening(_ stop: ChatTurn.Stop) {
        guard let one = shortening else { return }
        let said = one.said.trimmingCharacters(in: .whitespacesAndNewlines)
        let came = stop == .endTurn && !one.automatic && Self.compacted(said)
        shortened(failed: !came)
        if !came, !said.isEmpty { emit(.notice(id: nil, ChatNote(level: .info, text: said))) }
    }
    /// Oh My Pi shows the first 4,000 characters of an output, and says all of it beside: what the model read.
    static func whole(_ shown: String?, _ raw: AcpJSON?) -> String? {
        guard let shown, shown.hasSuffix("…"), let all = Acp.text(raw?["content"]), all.utf8.count > shown.utf8.count else { return shown }
        return all.hasPrefix(shown.suffix(400).dropLast()) || all.contains(shown.suffix(400).dropLast()) ? all : shown
    }
    /// "Soft compacted. Tokens: 20837 -> 9474", and nothing at all, but not "Nothing to compact" or "Compaction failed".
    static func compacted(_ said: String) -> Bool {
        let said = said.lowercased()
        return said.isEmpty || said.contains(/(compact|compress|summari[sz])ed|compaction (complete|done)/) && !said.contains(/nothing|\bnot\b|n[’']t\b|fail|error|too (small|short)|already/)
    }

    // MARK: What the program says

    private func take(_ piece: ChatPipe.Output, of program: Int) {
        guard !ended, program == generation else { return }
        switch piece {
        case .line(let data):
            // The helper's word that it did not start the agent, whose setup it could not make safe. It is on the
            // agent's output, which ends before the program's end is heard.
            if data.elementsEqual(Self.refusalMark) { refused = OpenCodeRules.shellUnreadable; return }
            read(Acp.read(data))
        case .errorLine(let text):
            if let note = ChatLaunch.note(text) {
                if !quiet { emit(.notice(id: nil, note)) }
                if note.text == OpenCodeSearch.missing { toldOfSearch = true }
                return
            }
            // The launcher's word that it left out the folder's own words for the harness's terminal.
            if text.hasPrefix(Self.leftOutMark) {
                let words = text.dropFirst(Self.leftOutMark.count).trimmingCharacters(in: .whitespaces)
                if !words.isEmpty, !quiet {
                    emit(.notice(id: nil, ChatNote(level: .info, text: "\(Harness.named(harness).name) started without this folder's "
                        + "words for its terminal, which its agent in the Chat view does not take: \(words)")))
                }
                return
            }
            errors.append(text)
            if errors.count > Self.errorLines { errors.removeFirst() }
        case .overlong: break
        case .ended(let status): exited(status)
        }
    }

    private func read(_ incoming: Acp.Incoming) {
        switch incoming {
        case .unreadable: break
        case .response(let id, let result):
            if let turn = prompts.removeValue(forKey: id) {
                let shown = unsure.removeValue(forKey: id), ones = shown ?? added.filter { $0.request == id && $0.given }
                if case .failure = result, self.turn == turn {
                    if !ones.isEmpty { return fell(ones, shown: shown != nil, in: turn, result) }
                    if prompts.values.contains(turn) { return }
                }
                return answered(turn, result)
            }
            guard let waiter = waiters.removeValue(forKey: id) else { return }
            switch result {
            case .success(let value): waiter.resume(returning: value)
            case .failure(let failure):
                waiter.resume(throwing: greeted || !ChatUnread.refused(failure.code) ? ChatEngineError.refused(failure.said) : .unread(.refused))
            }
        case .notification(let method, let params):
            guard params["sessionId"]?.string.map({ session == nil || $0 == session }) ?? true else { return }
            switch method {
            case "session/update":
                guard let update = params["update"] else { return }
                heardAt = .now
                self.update(update)
            case "$/cancel_request":
                if let request = params["requestId"] { withdraw { $0.request == request } }
            case "_qwencode/end_turn":
                // Qwen Code's word that a turn it began by itself is over, as after a task in the background: no prompt's
                // answer ends it. A turn a prompt is in ends with that prompt's answer.
                if let turn, !prompts.values.contains(turn) {
                    let stop = turn == stopped ? .cancelled : Acp.stop(params["reason"]?.string)
                    if !holds(stop) { close(stop) }
                }
            // Qwen Code's own notes of a session, for its own editor: none is about a turn.
            case let own where own.hasPrefix("qwen/notify/"): break
            default: emit(.unread(.init(.message, method)))
            }
        case .request(let id, let method, let params):
            switch method {
            case "session/request_permission": permission(id, params)
            case "_qwencode/start_turn":
                // Qwen Code goes on by itself, and says when it is done (`_qwencode/end_turn`): the chat works from here on,
                // however long the model takes to read. It goes on with any answer.
                if turn == nil, !loading { open(ends: true) }
                // It goes on from what an agent in the background came back with, and says itself when that is over.
                held = nil
                tellCrew()
                refuse(id, method)
            case "craft/drainMidTurnQueue" where adding == .asks: drained(id, params)
            default:
                refuse(id, method)
                if !Self.declined.contains(method) { emit(.unread(.init(.request, method))) }
            }
        }
    }

    /// A prompt's answer: the turn it went into ends, once every prompt of it has its answer.
    private func answered(_ turn: String, _ result: Result<AcpJSON, Acp.Failure>) {
        guard self.turn == turn else { return }
        guard !prompts.values.contains(turn) else {
            if case .success = result { well = result }
            return
        }
        if passing, turn != stopped, case .success = result, passed(turn) { return }
        // OpenCode 1 writes a message down as it is given, and Hermes Agent as the command that the Stop ended is over; both read it with the
        // next one then. Whether they have this one is asked before the stopped turn ends.
        if turn == stopped, [.joins, .command].contains(adding), case let given = added.filter(\.given), !given.isEmpty { return fell(given, shown: false, in: turn, result) }
        let stop: ChatTurn.Stop
        switch result {
        case .success(let value):
            let said = Acp.stop(value["stopReason"]?.string)
            // The answer has the newest request's prompt and reply apart where they make up the count: Goose's always, others' after a turn of one
            // request.
            if let input = value["usage"]?["inputTokens"]?.int, let output = value["usage"]?["outputTokens"]?.int, output > 0 {
                if input + output == usage.context { usage.prompt = input }
                // The reply's tokens, also where the count leaves them out.
                if input + output == usage.context || input == usage.context { usage.output = output }
            }
            stop = said == .endTurn && session.map { cut($0, begun?.folder ?? "") } == true ? .maxTokens : said
        case .failure(let failure): stop = .error(failure.code == Acp.authRequired ? failure.said : failure.words)
        }
        guard !holds(stop) else { return }
        close(stop)
    }

    // MARK: OpenCode's subagents

    private func otherBegan(_ id: String, _ input: AcpJSON) {
        guard harness == "opencode", !loading, tools[id]?.name == AcpHarness.starting, others[id] == nil, let task = input["description"]?.string ?? input["prompt"]?.string else { return }
        let other = Other(task: task, began: Date())
        others[id] = other
        show(other, id, .working)
        lookAtOthers()
    }
    /// Reads what each does, once a second while one works, where OpenCode has written something since.
    private func lookAtOthers() {
        guard !looksAtOthers, let main = session else { return }
        looksAtOthers = true
        Task {
            while !ended, !others.isEmpty {
                let now = others, databases = databases
                let found = await VibeCrew.away {
                    var found = now
                    for (id, other) in now {
                        var other = other
                        if other.session == nil {
                            for place in databases() { if let session = AcpHistory.opencodeAgent(of: id, main, at: place) { (other.session, other.place) = (session, place); break } }
                        }
                        if let session = other.session, let place = other.place, let stamp = AcpHistory.opencodeStamp(session, at: place), stamp != other.stamp {
                            other.stamp = stamp
                            other.doing = AcpHistory.opencodeDoing(session, at: place) ?? other.doing
                        }
                        found[id] = other
                    }
                    return found
                }
                for (id, other) in found where others[id] != nil {
                    let news = other.doing != others[id]?.doing || other.session != others[id]?.session
                    others[id] = other
                    if news { show(other, id, .working) }
                }
                try? await Task.sleep(for: Self.look)
            }
            looksAtOthers = false
        }
    }
    private func show(_ other: Other, _ call: String, _ state: ChatAgent.State, says: String? = nil) {
        var step: String?, waits: Date?
        if state == .working {
            switch other.doing {
            case .waits(let since)?: waits = since ?? other.began
            case .thinks?: step = "Thinking"
            case .writes?: step = "Writing"
            case .runs(let name, let title)?: step = ChatAgentWords.step(ChatToolCall(name: name, kind: Acp.kind(named: name), title: title), folder: begun?.folder ?? "")
            case nil: break
            }
        }
        emit(.agent(ChatAgent(id: call, call: call, task: other.task, state: state, step: step, waits: waits, began: other.began, ended: state == .working ? nil : Date(), says: says,
                              stops: state == .working && other.session != nil, halts: state == .working && dismissed.contains(call), record: other.session)))
    }

    /// A subagent of OpenCode's that may ask (`OpenCodeRules.asks`): its question reaches nobody, and it waits for ever. Once
    /// nothing at all has been heard for a minute the chat says that this may be so. It may as well only take its time.
    private func watchAgent(_ id: String, _ input: AcpJSON) {
        guard harness == "opencode", !loading, !watched.contains(id), let kind = input["subagent_type"]?.string, OpenCodeRules.asks(kind, folder: begun?.folder ?? "") else { return }
        watched.insert(id)
        let limit = lull * 2, note = "waits:" + id
        Task {
            var said = false
            while !ended, let call = tools[id], !call.done, turn != nil {
                let quiet = ContinuousClock.now - heardAt >= limit && approvals.isEmpty && questions.isEmpty
                if quiet != said {
                    said = quiet
                    emit(.notice(id: note, quiet ? ChatNote(level: .warning, text: "This agent may wait for an answer that OpenCode doesn’t pass on.", running: id) : ChatNote(level: .info, text: "The agent went on.")))
                }
                try? await Task.sleep(for: limit / 12)
            }
            if said { emit(.notice(id: note, ChatNote(level: .info, text: "The agent is no longer at work."))) }
        }
    }

    /// Stop beside a subagent, or on the note about one that may wait: it ends, and the turn goes on without it.
    func end(command id: String) async -> Bool {
        await decline(of: id)
        if let agent = crew.agents.first(where: { $0.call == id }) { return dismiss(agent) }
        if let session = others[id]?.session { return await dismiss(session, of: id) }
        if let agent = behind.agent(id) { return await dismiss(agent) }
        guard watched.contains(id) else { return true }
        await interrupt()
        return true
    }

    /// One that waits for the person's answer ends only once it has one: what it asked is not allowed. Of a question of Vibe's that no agent is
    /// known for, it is this one's where no other waits.
    private func decline(of call: String) async {
        var theirs = approvals.filter { tools[$0.value.tool]?.owner == call }
        if theirs.isEmpty, crew.agents.contains(where: { $0.call == call && $0.asks }) {
            let owners = Set(approvals.values.compactMap { tools[$0.tool]?.owner })
            let loose = approvals.filter { $0.value.tool.contains("#") && tools[$0.value.tool]?.owner == nil }
            if loose.count == 1, crew.agents.count(where: { $0.asks && !owners.contains($0.call) }) == 1 { theirs = loose }
        }
        for (id, asked) in theirs {
            guard let deny = asked.approval?.choices.first(where: { !$0.kind.allows }) else { continue }
            try? await respond(to: id, choosing: deny.id)
        }
    }

    /// OpenCode ends the session of an agent as it ends any: by `session/cancel`, once this side has it open too.
    private func dismiss(_ session: String, of call: String) async -> Bool {
        guard connection != nil, !ended, dismissed.insert(call).inserted else { return true }
        if let other = others[call] { show(other, call, .working) }
        let opened = try? await request("session/resume", .object(["sessionId": .string(session), "cwd": .string(begun?.folder ?? "/"), "mcpServers": .array([])]))
        guard others[call] != nil, !ended else { return true }
        if opened != nil { write(Acp.notification("session/cancel", .object(["sessionId": .string(session)]))) }
        let clock = ContinuousClock(), limit = clock.now + grace
        while !ended, others[call] != nil, clock.now < limit { try? await Task.sleep(for: .milliseconds(30)) }
        guard !ended, let other = others[call] else { return true }
        dismissed.remove(call)
        emit(.notice(id: nil, ChatNote(level: .warning, text: "OpenCode did not stop this agent, and it still works: \(ChatAgentWords.brief(other.task)). Stop ends all of them.")))
        return false
    }

    // MARK: Subagents in the background

    /// Whether a Stop ends those at work, with their program. Hermes Agent's are not in it.
    private var endsBehind: Bool { harness != "hermes" && !behind.working.isEmpty }

    /// The call that started one is over, and the agent works on. Said again as a session loads, that means only that it had begun.
    private func goesOn(_ call: String, as name: String) {
        tools[call]?.done = true
        guard !loading else { return emit(.toolFinished(id: call, output: nil, failed: false)) }
        let input = tools[call]?.input, asked = input?["description"]?.string ?? input?["prompt"]?.string ?? input?["tasks"]?.array?.first?["goal"]?.string
        if let agent = behind.began(call, as: name, task: asked ?? tools[call]?.title ?? "") { show(agent) }
        watchBehind()
    }
    /// A step of one, which OpenCode 2 says as it happens, with the agent's title before its own. It goes under the call that started the agent.
    private func behind(_ call: String, _ update: AcpJSON, _ title: String?) {
        guard loading || turn != nil else { return }
        var update = update
        if case .object(var members) = update, let said = members["title"]?.string, let title, said.hasPrefix(title + ": ") {
            members["title"] = .string(String(said.dropFirst(title.count + 2)))
            update = .object(members)
        }
        let own = segment
        (segment, nesting) = (nil, call)
        tool(update)
        (segment, nesting) = (own, nil)
        guard let id = update["toolCallId"]?.string, let known = tools[id] else { return }
        tools[id]?.owner = call
        let step = known.done ? nil : ChatAgentWords.step(ChatToolCall(name: known.name, kind: known.kind, title: known.title), folder: begun?.folder ?? "")
        if let agent = behind.does(call, step) { show(agent) }
    }

    /// Looks once a second how they get on, until the turn that waits for them is over.
    private func watchBehind() {
        guard !watchesBehind else { return }
        watchesBehind = true
        Task {
            while !ended, !endsCrew, turn != nil, !behind.working.isEmpty || held != nil {
                let rests = await lookBehind()
                // The reply goes on by itself with what they came back with: the turn is over once that is.
                if let held, behind.working.isEmpty, rests, prompts.isEmpty, approvals.isEmpty, questions.isEmpty, ContinuousClock.now - heardAt >= Self.look * 2, !ended, !endsCrew {
                    self.held = nil
                    close(held)
                }
                try? await Task.sleep(for: Self.look)
            }
            watchesBehind = false
        }
    }
    /// Takes what is new of them. Returns whether the main conversation is over, as far as is known.
    private func lookBehind() async -> Bool {
        guard let session else { return true }
        let working = behind.working, databases = databases, run = generation
        switch harness {
        case "qwen":
            guard !working.isEmpty, let list = try? await request("qwen/status/session/tasks", .object(["sessionId": .string(session)])), run == generation else { return true }
            for (call, word) in BackCrew.tasks(list) where working.contains(where: { $0.call == call }) { heard(word, of: call) }
            return true
        case "opencode":
            guard let found = await VibeCrew.away({ databases().lazy.compactMap { AcpHistory.opencodeBack(session, at: $0) }.first }), run == generation else { return true }
            for word in found.words { if let call = behind.call(of: word.id) { heard(word, of: call) } }
            return found.rests
        case "hermes":
            var rests = true
            for agent in working.isEmpty ? Array(behind.agents.suffix(1)) : working {
                guard let found = await VibeCrew.away({ databases().lazy.compactMap { AcpHistory.hermesBack(agent.id, in: session, at: $0) }.first }), run == generation else { continue }
                if found.there { heard(BackCrew.Word(id: agent.id, state: .done), of: agent.call) }
                rests = found.rests
            }
            return rests
        default: return true
        }
    }
    private func heard(_ word: BackCrew.Word, of call: String) {
        guard word.state == .working else {
            if let agent = behind.ended(call, word.state) { over(agent) }
            return
        }
        guard let step = word.step else { return }
        if let agent = behind.does(call, ChatAgentWords.step(ChatToolCall(name: step.name, kind: Acp.kind(named: step.name), title: step.title), folder: begun?.folder ?? "")) { show(agent) }
    }
    private func show(_ agent: BackCrew.Agent) {
        let asks = approvals.values.contains { tools[$0.tool]?.owner == agent.call }, own = nesting
        nesting = nil
        emit(.agent(ChatAgent(id: agent.call, call: agent.call, task: agent.task, state: agent.state, step: agent.step, began: agent.began, ended: agent.ended, asks: asks && agent.state == .working,
                              stops: harness != "hermes" && agent.state == .working, halts: agent.halts && agent.state == .working, record: harness == "opencode" ? agent.id : nil)))
        nesting = own
        tellCrew()
    }
    /// One is through: so is its call.
    private func over(_ agent: BackCrew.Agent) {
        show(agent)
        // What it asked is nobody's any more.
        withdraw(ended: true) { tools[$0.tool]?.owner == agent.call }
        let own = nesting
        nesting = nil
        emit(.toolFinished(id: agent.call, output: nil, failed: agent.state == .failed))
        if [.stopped, .left].contains(agent.state) { emit(.toolUpdated(id: agent.call, ChatToolUpdate(status: agent.state == .left ? .ranOn : .cancelled))) }
        nesting = own
    }
    /// Stop beside one of them.
    private func dismiss(_ agent: BackCrew.Agent) async -> Bool {
        guard agent.state == .working, !agent.halts, let session, !ended, let news = behind.halt(agent.call) else { return true }
        show(news)
        switch harness {
        case "qwen":
            let ask: [String: AcpJSON] = ["sessionId": .string(session), "taskId": .string(agent.id), "taskKind": .string("agent")]
            if (try? await request("qwen/control/session/task/cancel", .object(ask))) != nil { _ = await lookBehind() }
        case "opencode":
            // Version 2 cancels only what a prompt of this side is in. Closing the agent's session ends what it does, and keeps the session.
            if (try? await request("session/close", .object(["sessionId": .string(agent.id)]))) != nil { _ = await lookBehind() }
        default: break
        }
        let clock = ContinuousClock(), limit = clock.now + grace
        while !ended, behind.agent(agent.call)?.state == .working, clock.now < limit { try? await Task.sleep(for: .milliseconds(50)) }
        guard !ended, let still = behind.halt(agent.call, false) else { return true }
        show(still)
        emit(.notice(id: nil, ChatNote(level: .warning, text: "\(Harness.named(harness).name) did not stop this agent, and it still works: \(ChatAgentWords.brief(agent.task)). Stop ends all of them.")))
        return false
    }

    // MARK: Copilot CLI's subagents

    /// What a subagent thinks, writes or runs. It goes under the call that started it: none of it is the main conversation's.
    private func of(_ agent: String, _ update: AcpJSON) {
        heardAt = .now
        // Without a record it is known all the same where only one can be meant.
        if copilots.call(of: agent) == nil, record == nil, let only = copilots.only { place(agent, only) }
        guard let call = copilots.call(of: agent) else {
            // As a session loads, its call has the report from the record.
            guard !loading, turn != nil else { return }
            copilots.keep(update, of: agent)
            return readCopilots()
        }
        guard loading || turn != nil else { return }
        let own = segment
        (segment, nesting) = (drafts[call], call)
        switch update["sessionUpdate"]?.string {
        case "agent_message_chunk", "agent_thought_chunk":
            let thought = update["sessionUpdate"]?.string == "agent_thought_chunk"
            chunk(update, thought: thought)
            if Acp.text(update["content"])?.isEmpty == false { copilots.speaks(call, thought: thought) }
        case "tool_call", "tool_call_update":
            if let words = segment, !words.thought { copilots.said(call, words.text) }
            tool(update)
            if let id = update["toolCallId"]?.string, let known = tools[id] {
                tools[id]?.owner = call
                if known.done {
                    copilots.ran(call, id)
                } else {
                    copilots.runs(call, id, ChatAgentWords.step(ChatToolCall(name: known.name, kind: known.kind, title: known.title), folder: begun?.folder ?? ""))
                }
            }
        // A plan of its own, or a mode, is nothing that the chat shows.
        default: break
        }
        (drafts[call], segment, nesting) = (segment, own, nil)
        show(copilot: call)
    }

    /// The call of a subagent's, which has said what it is to do.
    private func copilotBegan(_ id: String, _ input: AcpJSON) {
        guard harness == "copilot", !loading, tools[id]?.name == AcpHarness.starting, copilots.agent(id) == nil else { return }
        if copilots.working.isEmpty, let session, let path = CopilotCrew.record(session, in: sessions) { record = RecordTail(path, back: 256 << 10) }
        copilots.began(id, by: nesting, task: input["description"]?.string ?? input["prompt"]?.string ?? tools[id]?.title ?? "")
        show(copilot: id)
        readCopilots()
    }
    /// A subagent's call has its answer. True where the subagent works on in the background: then nothing of the answer is for the
    /// person, and the call goes on for as long as the subagent does.
    private func copilotAnswered(_ id: String, _ output: String?, failed: Bool) -> Bool {
        let background = failed ? nil : CopilotCrew.background(output)
        if loading {
            guard background != nil else { return false }
            let past = pastCopilots[id] ?? CopilotCrew.Past()
            if case .failed(let why) = past.kind { emit(.toolFinished(id: id, output: why, failed: true)) } else { emit(.toolFinished(id: id, output: past.says, failed: false)) }
            if past.kind == .stopped || past.kind == .started { emit(.toolUpdated(id: id, ChatToolUpdate(status: past.kind == .stopped ? .cancelled : .ranOn))) }
            return true
        }
        guard copilots.agent(id) != nil else { return false }
        guard let background else {
            // It may be through before the record was read.
            if copilots.unplaced.count == 1, copilots.only == id, let agent = copilots.unplaced.keys.first { place(agent, id) }
            finishDraft(id)
            if copilots.ended(id, failed ? .failed : .done, says: output) { show(copilot: id) }
            return false
        }
        place(background, id)
        return true
    }
    /// It is known which call an agent belongs to: what came of it before is said now.
    private func place(_ agent: String, _ call: String) {
        for update in copilots.know(agent, call) { of(agent, update) }
    }

    /// Reads what the record says of the subagents, once a second while one works: whose words are whose, and how each ended.
    private func readCopilots() {
        guard !reading else { return }
        reading = true
        Task {
            while !ended, turn != nil, !copilots.working.isEmpty, let tail = record {
                let run = generation
                let (next, words, whole) = await VibeCrew.away { () -> (RecordTail, [CopilotCrew.Word], [String]) in
                    var tail = tail
                    let lines = tail.more()
                    return (tail, CopilotCrew.words(lines), CopilotCrew.whole(lines))
                }
                guard !ended, run == generation else { break }
                record = next
                for word in words { heard(word) }
                // The reply the chat is still writing is over, and it waits for its agents.
                if let open = segment, !open.thought, whole.contains(open.text.trimmingCharacters(in: .whitespacesAndNewlines)) { endSegment() }
                // The record may be another one's, or not be there: of one agent alone it is known all the same whose the words are.
                if words.isEmpty, copilots.unplaced.count == 1, let id = copilots.unplaced.keys.first, let only = copilots.only { place(id, only) }
                try? await Task.sleep(for: copilots.unplaced.isEmpty ? Self.look : .milliseconds(100))
            }
            reading = false
        }
    }
    private func heard(_ word: CopilotCrew.Word) {
        place(word.agent, word.call)
        let state: ChatAgent.State, why: String?
        switch word.kind {
        case .started: return
        case .done: (state, why) = (.done, nil)
        case .stopped: (state, why) = (.stopped, nil)
        case .failed(let words): (state, why) = (.failed, words)
        }
        // A call that waits for its agent has the answer itself.
        guard tools[word.call]?.done == true else { return }
        end(copilot: word.call, state, says: why, at: word.at ?? Date())
    }
    private func end(copilot call: String, _ state: ChatAgent.State, says: String? = nil, at: Date = Date()) {
        finishDraft(call)
        guard copilots.ended(call, state, says: says, at: at), let agent = copilots.agent(call) else { return }
        show(copilot: call)
        nesting = agent.by
        emit(.toolFinished(id: call, output: [.stopped, .left].contains(state) ? nil : agent.says, failed: state == .failed))
        if [.stopped, .left].contains(state) { emit(.toolUpdated(id: call, ChatToolUpdate(status: state == .left ? .ranOn : .cancelled))) }
        nesting = nil
    }
    /// What an agent was writing is whole.
    private func finishDraft(_ call: String) {
        guard let words = drafts.removeValue(forKey: call) else { return }
        if !words.thought { copilots.said(call, words.text) }
        let own = segment
        (segment, nesting) = (words, call)
        endSegment()
        (segment, nesting) = (own, nil)
    }
    /// The turn is over: Copilot's answer waits for every subagent, and Stop ends them. An error waits for none, and nobody says how they end.
    private func copilotsEnd(_ stop: ChatTurn.Stop) {
        let state: ChatAgent.State = switch stop { case .cancelled: .stopped; case .error: .left; default: .done }
        for agent in copilots.working { end(copilot: agent.call, state) }
        (drafts, record) = ([:], nil)
    }
    private func show(copilot call: String) {
        guard let agent = copilots.agent(call), !loading else { return }
        let asks = approvals.values.contains { tools[$0.tool]?.owner == call } || questions.values.contains { tools[$0.tool]?.owner == call }
        let news = ChatAgent(id: call, call: copilots.root(of: call), by: agent.by, task: agent.task, state: agent.state, step: agent.step, waits: asks ? nil : agent.waits, began: agent.began,
                             ended: agent.ended, asks: asks && agent.state == .working, says: agent.state == .working ? nil : agent.says, record: agent.id)
        guard copilotsTold[call] != news else { return }
        copilotsTold[call] = news
        let own = nesting
        nesting = nil
        emit(.agent(news))
        nesting = own
    }
    private var copilotsTold: [String: ChatAgent] = [:]
    /// Something of theirs is asked, or has its answer.
    private func copilotsAsk() { for agent in copilots.working { show(copilot: agent.call) } }

    // MARK: Mistral Vibe's subagents

    /// A subagent has begun. For Vibe the call is over with that; in the chat it goes on for as long as the agent is known to
    /// work. False for any other call.
    private func began(_ id: String, _ update: AcpJSON) -> Bool {
        guard harness == "vibe", let said = update["_meta"], said["effect_kind"]?.string == "subagent", let child = said["child_session_id"]?.string else { return false }
        tools[id]?.done = true
        guard !loading else {
            // An earlier one, said again as the session is opened. That its call is over doesn't mean that it was ever done.
            let past = before[child] ?? VibeCrew.Said()
            var words = past.says, failed = false
            if case .failed(let why)? = past.state { (words, failed) = (why, true) }
            emit(.toolFinished(id: id, output: words, failed: failed))
            if let status = past.left { emit(.toolUpdated(id: id, ChatToolUpdate(status: status))) }
            return true
        }
        crew.began(child, call: id, task: said["task"]?.string ?? tools[id]?.title ?? "", name: update["title"]?.string.flatMap(VibeCrew.name), since: unnamed.removeValue(forKey: id)?.since)
        if let agent = crew.agents.last, agent.id == child { show(agent) }
        watchCrew()
        return true
    }

    /// The call that starts a subagent and isn't over. Vibe says who the subagent is only as that call ends, and that is once the
    /// subagent's first question has its answer: until then a question about no call that is known is this one's.
    private var opening: String? {
        let open = opened
        return open.count == 1 ? open.first : nil
    }
    /// Several may begin at once, and each may be at work by now.
    private var opened: [String] { harness == "vibe" ? tools.filter { $0.value.name == VibeCrew.starting && !$0.value.done && $0.value.turn == turn }.map(\.key) : [] }
    private var opens: Bool { !opened.isEmpty }
    /// Those calls whose subagent has asked, as the chat's list has them.
    private var unnamed: [String: (task: String, since: Date)] = [:]
    private func asksAsItBegins(_ call: String) {
        let one = unnamed[call] ?? (tools[call]?.input?["task"]?.string ?? tools[call]?.title ?? "", Date())
        unnamed[call] = one
        emit(.agent(ChatAgent(id: call, call: call, task: one.task, state: .working, began: one.since, asks: true)))
    }

    /// Reads what the subagents' own records say, once a second while one may work.
    private func watchCrew() {
        guard !watching else { return }
        watching = true
        Task {
            while !ended, !endsCrew, crew.fresh() || !crew.working.isEmpty || held != nil {
                await lookAtCrew()
                try? await Task.sleep(for: Self.look)
            }
            watching = false
        }
    }
    /// How often the records are looked at. They are read only where they grew.
    static let look = Duration.seconds(1)

    /// Stop beside a subagent of Vibe's: it ends before its next step (`VibeStop`).
    private func dismiss(_ agent: VibeCrew.Agent) -> Bool {
        guard !agent.state.ended, let vibeStop else { return true }
        guard vibeStop.stop(agent.id) else {
            emit(.notice(id: nil, ChatNote(level: .warning, text: "Mistral Vibe could not be told to stop this agent: \(ChatAgentWords.brief(agent.task)). Stop ends all of them.")))
            return false
        }
        if let told = crew.dismiss(agent.id) { show(told) }
        return true
    }

    /// A subagent as the chat's list has it.
    private func show(_ agent: VibeCrew.Agent) {
        var words: String?
        let state: ChatAgent.State
        switch agent.state {
        case .begun: state = agent.forgone ? .begun : .working
        case .working: state = .working
        case .done: (state, words) = (.done, agent.says)
        case .failed(let why): (state, words) = (.failed, why)
        case .stopped: state = .stopped
        }
        // Its last step is over once it asks the model again.
        let waits = agent.asked != nil && !agent.asks && !agent.state.ended
        // Stopped alone it still ends the step it is at (`VibeStop`).
        let step = agent.dismissed && !agent.state.ended ? agent.asks ? "Stopping once its question is answered" : waits ? "Stopping once the model has answered" : "Stopping after this step" : waits ? nil : agent.step.map { step -> String in
            // Vibe's own tools with the group they are in left off: "file_system.bash".
            let name = step.name.split(separator: ".").last.map(String.init) ?? step.name, command = step.input["command"]?.string
            let title = command ?? AcpHarness.path(step.input) ?? step.input["pattern"]?.string ?? step.input["query"]?.string ?? ""
            return ChatAgentWords.step(ChatToolCall(name: name, kind: Acp.kind(named: name), title: title), folder: begun?.folder ?? "")
        }
        // By its call, which is known before the subagent is.
        emit(.agent(ChatAgent(id: agent.call, call: agent.call, task: agent.task, name: agent.name, state: state, step: step, waits: waits && !agent.dismissed ? agent.asked?.since : nil, began: agent.since ?? agent.began,
                              ended: agent.ended, asks: agent.asks, says: words, stops: vibeStop != nil && !agent.state.ended && !agent.forgone, halts: agent.dismissed && !agent.state.ended, fails: agent.fails, record: agent.id)))
        if agent.state.ended { vibeStop?.forget(agent.id) }
    }

    /// Reads the records away from here: the disk may take its time, and a Stop doesn't wait for it. `over`: the reply has just
    /// ended, and if nothing of them is at work any more the turn ends with it.
    private func lookAtCrew(over: Bool = false) async {
        let crew = crew, run = generation
        let found = await VibeCrew.away { crew.readings() }
        guard !ended, !endsCrew, run == generation else { return }
        heardOfCrew(found, over: over)
    }
    private func heardOfCrew(_ found: [VibeCrew.Reading], over: Bool) {
        let news = crew.take(found)
        for agent in news { show(agent) }
        // One that was given up on, as nothing was there to read, is at work after all.
        for agent in news where agent.forgone && agent.state == .working { emit(.toolUpdated(id: agent.call, ChatToolUpdate(status: .running))) }
        for agent in news where agent.state.ended {
            let why: String? = if case .failed(let why) = agent.state { why } else { agent.says }
            emit(.toolFinished(id: agent.call, output: why, failed: { if case .failed = agent.state { true } else { false } }()))
            if agent.state == .stopped { emit(.toolUpdated(id: agent.call, ChatToolUpdate(status: .cancelled))) }
        }
        // Of these nobody will hear any more: the call is over, as Vibe says.
        for agent in crew.forgo() {
            emit(.toolFinished(id: agent.call, output: nil, failed: false))
            show(agent)
        }
        tellCrew()
        // Vibe may go on by itself with what they came back with: the turn is over once it says nothing more.
        if let held, crew.working.isEmpty, !crew.fresh(), approvals.isEmpty, asksWhose == 0, over || ContinuousClock.now - heardAt >= Self.look * 2 {
            self.held = nil
            close(held)
        }
    }

    /// Whether the turn stays open though its reply is over: subagents of it work on, or may, until their records have been read.
    private func holds(_ stop: ChatTurn.Stop) -> Bool {
        if endsCrew { return true }
        // One that began after the person's Stop goes with the program, as those before it do.
        if let turn, turn == stopped, !crew.left.isEmpty || opens || endsBehind {
            endCrew(turn)
            return true
        }
        // Hermes Agent's began in the reply that the person stopped, and work on in its gateway.
        if let turn, turn == stopped, !behind.working.isEmpty {
            close(.cancelled)
            return true
        }
        if !behind.working.isEmpty {
            held = stop
            endSegment()
            watchBehind()
            tellCrew()
            return true
        }
        guard harness == "vibe", !crew.left.isEmpty else { return false }
        held = stop
        endSegment()
        Task { await lookAtCrew(over: true) }
        watchCrew()
        tellCrew()
        return true
    }
    private func tellCrew() {
        let news = endsCrew ? ChatCrew(stopping: true) : held == nil ? nil : !crew.working.isEmpty ? crew.roll : !behind.working.isEmpty ? behind.roll : nil
        guard news != crewTold else { return }
        crewTold = news
        emit(.crew(news))
    }

    /// A Stop while subagents are at work, or may be. Nothing that Vibe takes over ACP ends them but the end of its program,
    /// so that is started again, on the same conversation. The chat has stopped once they are gone, and takes the next
    /// message then.
    private func endCrew(_ stopping: String) {
        guard !endsCrew else { return }
        endsCrew = true
        held = nil
        tellCrew()
        let grace = grace
        Task {
            // The reply's own end first, which Vibe writes down with the conversation.
            let clock = ContinuousClock(), limit = clock.now + grace
            while !ended, prompts.values.contains(stopping), clock.now < limit { try? await Task.sleep(for: .milliseconds(30)) }
            guard !ended, turn == stopping else { return }
            endSegment()
            prompts = [:]
            (replayed, turn, added, passing) = (nil, nil, [], false)
            // A failure is said as the chat's end.
            guard let model = begun?.model, (try? await restart(on: model)) != nil else { return }
            crew.leave()
            for agent in crew.agents where agent.state == .stopped { show(agent) }
            for (call, one) in unnamed { emit(.agent(ChatAgent(id: call, call: call, task: one.task, state: .stopped, began: one.since, ended: Date()))) }
            unnamed = [:]
            for agent in behind.leave() { over(agent) }
            endsCrew = false
            crewTold = nil
            emit(.turnEnded(.cancelled, usage: usage == ChatUsage() ? nil : usage))
        }
    }

    /// Before Mistral Vibe opens a conversation again: what a program that is gone left at work there is ended, so that Vibe doesn't
    /// go on with it by itself (see `VibeLeft`). Returns what goes on all the same.
    private func endLeft(_ start: ChatStart) async throws -> VibeLeft? {
        guard harness == "vibe", let id = start.resume else { return nil }
        let root = crew.root
        guard let left = await VibeCrew.away({ VibeLeft.look(id, in: root) }) else { return nil }
        guard !ended, !stopping else { throw ChatEngineError.notRunning }
        var told = false
        if let other = try? connect(start, VibeLeft.words) {
            // The chat may be closed meanwhile, and this program with it.
            connection = other
            told = await VibeLeft.end(id, folder: start.folder, version: version, over: other, patience: min(patience, VibeLeft.patience))
            connection = nil
            guard !ended, !stopping else { throw ChatEngineError.notRunning }
        }
        if told { return nil }
        // The person has just stopped them. Vibe would go on with them where nobody sees it, so it is not started.
        guard !endsCrew else { throw ChatEngineError.refused(VibeLeft.stays) }
        return left
    }
    /// Vibe goes on with what was left, and the chat says so. The subagents are at work in it as any others are: the person's
    /// message waits for them, or stops them.
    private func goesOn(_ left: VibeLeft) {
        emit(.notice(id: nil, ChatNote(level: .warning, text: VibeLeft.goesOn)))
        guard !left.agents.isEmpty else { return }
        if turn == nil { _ = open() }
        for agent in left.agents {
            crew.began(agent.id, call: agent.id, task: agent.task, since: agent.began)
            if let agent = crew.agents.last, agent.id == agent.call { show(agent) }
        }
        held = .endTurn
        tellCrew()
        watchCrew()
    }

    private func update(_ update: AcpJSON) {
        if harness == "copilot", let agent = CopilotCrew.id(of: update) { return of(agent, update) }
        if harness == "opencode", let child = update["_meta"]?["opencode/child-session"], let call = child["id"]?.string.flatMap(behind.call) { return behind(call, update, child["title"]?.string) }
        if finished(update) || shortens(update) { return }
        switch update["sessionUpdate"]?.string {
        case "agent_message_chunk": chunk(update, thought: false)
        case "agent_thought_chunk": chunk(update, thought: true)
        case "user_message_chunk": user(update)
        case "tool_call", "tool_call_update": tool(update)
        case "plan":
            let turn = self.turn ?? open()
            emit(.plan(id: "plan:" + turn, Acp.todos(update["entries"])))
        case "current_mode_update":
            guard let id = update["currentModeId"]?.string ?? update["modeId"]?.string, id != mode else { return }
            mode = id
            emit(.session(id: nil, model: nil, permission: ChatPermission(rawValue: id)))
            if introduced, !loading, AcpHarness.reach(ChatPermission(rawValue: id), in: modes, harness: harness) == nil {
                let name = AcpHarness.modeName(ChatPermission(rawValue: id), in: modes, harness: harness)
                emit(.notice(id: nil, ChatNote(level: .warning, text: AcpHarness.modeStrayed(harness, name))))
            }
        case "config_option_update":
            let before = (mode, model, effort)
            take(offer: Acp.Offer(update), merge: true)
            if before.0 != mode {
                emit(.session(id: nil, model: nil, permission: mode.map(ChatPermission.init(rawValue:))))
            } else if introduced, !loading, !quiet, before.2 != effort {
                emit(.session(id: nil, model: nil, permission: nil))
            }
            // The agent changed its model by itself: the chat says the one it runs, or that it is none of its engine's.
            if introduced, !loading, !quiet, before.1 != nil, before.1 != model {
                if let running {
                    emit(.session(id: nil, model: running, permission: nil))
                } else if let shownModel {
                    emit(.notice(id: nil, ChatNote(level: .warning, text: "\(Harness.named(harness).name) changed to \(shownModel), "
                        + "which is not a model of this chat’s engine.")))
                }
            }
        case "usage_update":
            // Until something is counted after a compaction, the count from before it is said again.
            if let used = update["used"]?.int, used != stale || used == 0 {
                stale = nil
                usage.context = used
                usage.prompt = AcpHarness.countsPrompt(harness) ? used : nil
                // Mistral Vibe sums up what its requests took: what came to it since is the newest one's, where it makes up the count.
                if let prompts = update["_meta"]?["promptTokens"]?.int, let replies = update["_meta"]?["completionTokens"]?.int {
                    let prompt = prompts - (summed?.prompts ?? 0), reply = replies - (summed?.replies ?? 0)
                    if prompt > 0, prompt + reply == used { counted = (used, prompt) }
                    summed = (prompts, replies)
                    if let counted, counted.context == used { usage.prompt = counted.prompt }
                }
            }
            if let size = update["size"]?.int, size > 0, AcpHarness.sizeIsWindow(harness) { usage.window = size }
            if let cost = update["cost"]?["amount"]?.double { usage.cost = cost }
            if !loading { emit(.usage(usage)) }
        case "available_commands_update":
            let list = Acp.commands(update["availableCommands"])
            let changed = offered.withLock { offered -> Bool in
                offered.commands = list
                let compacts = Self.compactCommand(list) != nil
                defer { offered.capabilities.compacts = compacts }
                return offered.capabilities.compacts != compacts
            }
            emit(.commands(list))
            // The chat reads what the engine can do again as the session says something of itself.
            if changed, introduced, !loading { emit(.session(id: nil, model: nil, permission: nil)) }
        case "session_info_update":
            if let run = AcpHarness.run(update) { gooseRun = run.string }
            if let title = update["title"]?.string, !title.isEmpty { emit(.title(title)) }
        default:
            // The agents' own: nothing the transcript shows.
            emit(.unread(.init(.message, update["sessionUpdate"]?.string ?? "")))
        }
    }

    /// Qwen Code's word that a task in the background is over ("Background shell "Tests" completed."), which it says as a
    /// piece of the reply and once more as the turn that goes on from it begins, in a session read again as the person's
    /// message. It is the harness's word, not the model's: a notice of its own, said once.
    private func finished(_ update: AcpJSON) -> Bool {
        let told = "background_task_completed"
        guard let source = update["_meta"]?["source"]?.string, source == told || source == "background_notification",
              let text = Acp.text(update["content"]), !text.isEmpty else { return false }
        let task = update["_meta"]?["backgroundTask"], id = task?["taskId"]?.string ?? text
        endSegment()
        // An agent that the chat's list has: its row says it.
        if !loading, let call = task?["toolUseId"]?.string, behind.agent(call) != nil {
            if let agent = behind.ended(call, task?["status"]?.string.flatMap(BackCrew.state) ?? .done) { over(agent) }
            return true
        }
        if source == told { tasksTold[id] = text }
        if source == told || tasksTold.removeValue(forKey: id) != text {
            let level: ChatNote.Level = task?["status"]?.string == "failed" ? .warning : .info
            emit(.notice(id: nil, ChatNote(level: level, text: text)))
        }
        // What the agent says from here on is a turn of its own, as it was when it ran.
        if source != told, loading, turn != nil { close(.endTurn) }
        return true
    }

    /// A piece of the agent's text or thinking. Qwen Code says each request's tokens in the `_meta` of an empty one.
    private func chunk(_ update: AcpJSON, thought: Bool) {
        if let request = update["_meta"]?["executionLifecycle"], !loading { lifecycle(request) }
        if let tokens = update["_meta"]?["usage"], !loading {
            let input = tokens["inputTokens"]?.int, output = tokens["outputTokens"]?.int, cached = tokens["cachedReadTokens"]?.int
            // Its input counts the cached tokens too, as OpenAI's prompt_tokens does: `input` is those read anew.
            usage.input = input.map { max(0, $0 - (cached ?? 0)) }
            usage.output = output
            usage.cachedInput = cached
            if let input { (usage.context, usage.prompt) = (input + (output ?? 0), input) }
            emit(.usage(usage))
        }
        guard let text = Acp.text(update["content"]), !text.isEmpty else { return }
        if !thought, AcpHarness.stopWords(harness, text) || AcpHarness.addedWords(harness, text) { return }
        if turn == nil { open() }
        replayed = nil
        let message = update["messageId"]?.string
        // A message given while the agent wrote, with no call under way, is read once it writes the next.
        if let message, message != saying {
            saying = message
            if !loading, adding == .joins { readGiven() }
        }
        if let segment, segment.thought == thought, message == nil || segment.message == nil || segment.message == message {
            self.segment?.text += text
        } else {
            endSegment()
            texts += 1
            segment = Segment(thought: thought, id: "\(tag)-\(thought ? "thought" : "text")-\(texts)", message: message, text: text)
        }
        guard let id = segment?.id else { return }
        emit(thought ? .thinkingDelta(id: id, text) : .textDelta(id: id, text))
    }

    /// Qwen Code's word of each request to the model, in an empty piece of its reply: one that failed it tries again by
    /// itself, for a minute and a half or so, and only then answers the prompt with the error. Until then the turn
    /// says so, as Pi's does, rather than seem to read the prompt for good.
    private func lifecycle(_ request: AcpJSON) {
        guard request["kind"]?.string == "request", request["phase"]?.string == "ended", request["outcome"]?.string == "error",
              let turn else { return }
        failedRequests += 1
        emit(.notice(id: "\(turn)-retry", ChatNote(level: .warning, text: Self.retrying(harness),
                                                    retry: ChatNote.Retry(attempt: failedRequests + 1, attempts: nil))))
    }
    static func retrying(_ harness: String) -> String {
        "The model’s server did not answer. \(Harness.named(harness).name) is trying again"
    }

    /// The text or the thinking that was being written is whole.
    private func endSegment() {
        guard let done = segment else { return }
        segment = nil
        emit(done.thought ? .thinking(id: done.id, text: done.text, summary: nil) : .text(id: done.id, done.text))
    }

    /// The person's message, as `session/load` says it again: it opens a turn of its own. A message in several pieces,
    /// as text and a picture, is one.
    private func user(_ update: AcpJSON) {
        guard loading else {
            // Goose says a message back as the model reads it.
            if AcpHarness.steered(update) { readGiven(1) }
            return
        }
        endSegment()
        let content = update["content"]
        // The compact command said again: a line of its own, as it was when it ran.
        if let text = Acp.text(content), text == "/compact" || text == "/compress" {
            if turn != nil { close(.endTurn) }
            shorten(automatic: false, in: open())
            return
        }
        var piece = ChatUserMessage(text: ChatMidway.bare(Acp.text(content) ?? ""))
        if content?["type"]?.string == "resource_link" || content?["type"]?.string == "resource",
           let uri = content?["uri"]?.string ?? content?["resource"]?["uri"]?.string, let url = URL(string: uri), url.isFileURL {
            piece.attachments = [ChatAttachment(path: url.path, kind: .file)]
        } else if content?["type"]?.string == "image", let uri = content?["uri"]?.string, let url = URL(string: uri), url.isFileURL {
            piece.attachments = [ChatAttachment(path: url.path, kind: .image)]
        }
        // Copilot in its Autopilot tells itself to go on with messages that say nothing: they are nobody's, and begin no turn.
        if content?["type"]?.string == "text", piece.text.isEmpty, turn != nil { return }
        // A piece of the message before: one with the same id of the agent's, or, where the agent gives none, a picture
        // or a file. Text without an id is a message of its own, as Copilot says one it stopped and the next.
        let agentID = update["messageId"]?.string
        let same = agentID != nil ? agentID == replayed?.agent : piece.text.isEmpty && replayed?.agent == nil
        // Several that went in together are pieces of one message too, and each is the person's own.
        let next = same && !piece.text.isEmpty && replayed.map { ChatMidway.isOne($0.message.text, orStopped: true) } == true
        if var said = replayed, turn != nil, same, !next {
            said.message.text += piece.text
            said.message.attachments += piece.attachments
            replayed = said
            emit(.user(id: said.id, Self.restored(said.message)))
            return
        }
        // One that was read within a turn stays in it.
        if turn != nil, !next, !ChatMidway.isOne(piece.text, orStopped: true) { close(.endTurn) }
        if turn == nil { open() }
        for text in ChatMidway.apart(piece.text) {
            messages += 1
            piece.text = text
            replayed = ("\(tag)-\(messages)", piece, agentID)
            emit(.user(id: "\(tag)-\(messages)", Self.restored(piece)))
        }
    }

    /// What a call is given, as the agent says it. Mistral Vibe says a subagent's name only in the title of the call that starts it,
    /// which becomes what the subagent is to do: the name stays with the input, where the row finds it.
    private static func input(_ update: AcpJSON, _ harness: String) -> AcpJSON? {
        guard harness == "vibe", update["_meta"]?["effect_kind"]?.string == "subagent", case .object(var members)? = update["rawInput"], members["name"] == nil,
              let name = update["title"]?.string.flatMap(VibeCrew.name) else { return update["rawInput"] }
        members["name"] = .string(name)
        return .object(members)
    }

    /// A tool call, or more of one.
    private func tool(_ update: AcpJSON) {
        guard let id = update["toolCallId"]?.string, !id.isEmpty else { return }
        if turn == nil { open() }
        endSegment()
        replayed = nil
        // OpenCode names the call of an agent only at first, and then by its task alone ("Find where …", which is no search).
        let delegates = AcpHarness.delegated(update, harness)
        let name = AcpHarness.toolName(update) ?? delegates.map { _ in "delegate_task" } ?? (AcpHarness.starts(update["rawInput"]) ? AcpHarness.starting : tools[id]?.name == AcpHarness.starting ? AcpHarness.starting : nil)
        var title = update["title"]?.string.flatMap {
            AcpHarness.title($0, harness: harness, tool: name ?? tools[id]?.name, input: update["rawInput"] ?? tools[id]?.input)
        }
        // Mistral Vibe calls the start of a subagent by the name the model gave it; the row says what it is to do.
        if harness == "vibe", let said = update["_meta"], said["effect_kind"]?.string == "subagent", let task = said["task"]?.string, !task.isEmpty {
            title = TerminalText.plain(task, limit: 200)
        }
        var kind = Acp.kind(update["kind"]?.string)
        if let delegates { title = delegates }
        // Its answer says "execute" again, with no title.
        if delegates != nil || harness == "hermes" && tools[id]?.name == "delegate_task" { kind = .other }
        // A program that the model wrote runs commands and calls tools: OpenCode 2's "execute", which it calls `other`.
        if Self.program(update["rawInput"]) != nil, kind == nil || kind == .other {
            kind = .execute
            if let said = title, said.lowercased() == (name ?? tools[id]?.name)?.lowercased() { title = "a program" }
        }
        // An agent that calls every tool `other` says what it is in its name. A call that is known keeps the kind it began with: OpenCode says
        // no kind as one ends, and its title there is what the command was for ("Open the ledger").
        let known = tools[id]?.kind
        if kind == nil || kind == .other, known == nil || known == .other, let guess = (name ?? (known == nil ? title : nil)).map(Acp.kind(named:)), guess != .other { kind = guess }
        let fresh = tools[id] == nil
        // A title that says only the row's verb ("Edit Edit") gives way to the file, once it is named.
        let bare = title.map { AcpHarness.bare($0, tool: name ?? tools[id]?.name, kind: kind ?? tools[id]?.kind) } ?? false
        if var known = tools[id] {
            var change = ChatToolUpdate()
            if let title, !bare, title != known.title { known.title = title; change.title = title }
            if let kind, kind != known.kind, kind != .other { known.kind = kind; change.kind = kind }
            if let name, known.name != name {
                if known.name == "tool_call" { change.name = name }
                known.name = name
            }
            tools[id] = known
            if change.title != nil || change.kind != nil || change.name != nil { emit(.toolUpdated(id: id, change)) }
        } else {
            let given = title ?? name ?? "Tool"
            let shown = bare ? (update["rawInput"].flatMap(AcpHarness.path) ?? "") : given
            tools[id] = Tool(name: name ?? given, kind: kind ?? .other, title: shown)
            emit(.toolStarted(id: id, name: name ?? given, kind: kind ?? .other, title: shown))
        }
        tools[id]?.turn = turn
        if fresh, !loading {
            giveByCommand()
            // The cancel for a message is on its way and ends this call too, unless it is over before.
            if passing { ceased.insert(id); met.insert(id) }
        }
        // While the person is asked, what the call is to do stays what the request said: the answer is about that.
        let asked = approvals.contains { $0.value.tool == id }
        if let input = Self.input(update, harness), input != .null, input != .object([:]), let known = tools[id], known.input != input,
           !asked || Self.asked(input, after: known.input, was: known.kind, kind: known.kind)?.other != true {
            tools[id]?.input = input
            emit(.toolInput(id: id, Acp.plain(input)))
            watchAgent(id, input)
            otherBegan(id, input)
            copilotBegan(id, input)
            if let todos = AcpHarness.todos(tool: tools[id]?.name ?? "", input: input) {
                emit(.plan(id: "plan:" + (turn ?? id), todos))
            }
        }
        look(id, update)
        let existed = tools[id]?.existed ?? [:]
        var diffs = Acp.diffs(update["content"]) { existed[$0] }
        if !diffs.isEmpty { tools[id]?.diffed = true }
        var status = Acp.status(update["status"]?.string)
        // A call that comes with no status runs: Goose and Hermes Agent say none, and only that it ended. One that is
        // to wait for an answer waits once it is asked about (see `permission`).
        if fresh, update["status"] == nil { status = .running }
        // Copilot CLI leaves the call of an agent "pending" until its answer, though the agent works.
        if status == .pending, copilots.agent(id)?.state == .working { status = .running }
        if let (asked, waiting) = approvals.first(where: { $0.value.tool == id && $0.value.approval != nil }) {
            // A call that waits for the person still waits when the agent says it runs, as OpenCode does for the second
            // call of a turn it asks about: the answer says when it runs (`settle`).
            if status == .running { status = .pending }
            // Asked before it said what it does, the approval says it now: the card's line, the chat's row and the note
            // of the answer name the command, not the tool.
            if waiting.vague, var approval = waiting.approval, let known = tools[id],
               let said = Self.said(known.kind, input: known.input, locations: update["locations"], folder: begun?.folder) {
                if !Self.within(known, waiting.call) { approval.kind = known.kind }
                approval.summary = said
                approval.detail = detail(known) ?? approval.detail
                approvals[asked]?.approval = approval
                approvals[asked]?.vague = false
                emit(.approval(id: asked, approval))
            }
        }
        if status == .done || status == .failed { withdraw(ended: true) { $0.tool == id } }
        // An edit that ends without a diff of its own has one from what it wrote, where that says it.
        if status == .done, tools[id]?.diffed == false, tools[id]?.kind == .edit {
            diffs = AcpHarness.diffs(input: tools[id]?.input, output: update["rawOutput"]) { existed[$0] }
        }
        let locations = Acp.locations(update["locations"]).flatMap { $0.isEmpty ? nil : $0 }
        let going = status == .pending || status == .running
        if !diffs.isEmpty || locations != nil || going {
            emit(.toolUpdated(id: id, ChatToolUpdate(status: going ? status : nil, diffs: diffs.isEmpty ? nil : diffs, locations: locations)))
        }
        let text = Acp.text(update["content"])
        // Copilot CLI says what a command prints with no status beside it: the call's stays as it was.
        let prints = going || status == nil && !fresh && tools[id]?.done == false && tools[id]?.kind == .execute
        if prints, let text, let said = tools[id]?.output, text.count > said.count, text.hasPrefix(said) {
            tools[id]?.output = text
            emit(.toolOutputDelta(id: id, String(text.dropFirst(said.count))))
        }
        if status == .done, began(id, update) { return stepped() }
        if status == .done, let name = BackCrew.id(harness, update, call: id, text: text) {
            goesOn(id, as: name)
            return stepped()
        }
        if status == .done || status == .failed {
            tools[id]?.done = true
            let output = Self.whole(text, update["rawOutput"]) ?? Acp.output(update["rawOutput"])
            // One of Copilot CLI's in the background goes on; one that its call waited for is through with it.
            if harness == "copilot", copilotAnswered(id, output, failed: status == .failed) { return }
            // The person stopped this one alone: its call comes back as one that failed.
            if let other = others[id], dismissed.remove(id) != nil {
                others[id] = nil
                show(other, id, .stopped)
                emit(.toolFinished(id: id, output: nil, failed: false))
                emit(.toolUpdated(id: id, ChatToolUpdate(status: .cancelled)))
                return stepped()
            }
            if let other = others.removeValue(forKey: id) { show(other, id, status == .failed ? .failed : output.map(AcpHistory.aborted) == true ? .stopped : .done, says: output.flatMap(ChatAgentWords.report)) }
            // A program of the model's (OpenCode 2) goes on after the person refused what it asked to do, and ends as done.
            // Its card asked whether it may run, so its row says that it was denied.
            let refused = tools[id]?.refused == true && Self.program(tools[id]?.input) != nil
            emit(.toolFinished(id: id, output: output, failed: status == .failed || refused))
            if status == .failed, harness == "opencode", !loading, !toldOfSearch, let output, OpenCodeSearch.failed(output) {
                toldOfSearch = true
                emit(.notice(id: nil, ChatNote(level: .info, text: OpenCodeSearch.failure)))
            }
            if status == .done, harness == "opencode", let output, AcpHistory.aborted(output) { emit(.toolUpdated(id: id, ChatToolUpdate(status: .cancelled))) }
            // A call the person or the mode refused reads Denied, also said again as a session loads, where no question
            // came with it (Oh My Pi's "Tool call rejected by user"). One the person stopped, said again, comes as one
            // that failed, as the records keep it (Goose's "Tool call was interrupted before completing"), and reads
            // Stopped as it did live.
            if status == .failed, let output {
                if AcpHistory.refused(output) {
                    emit(.toolUpdated(id: id, ChatToolUpdate(denied: true)))
                } else if loading, AcpHistory.stopped(output) {
                    emit(.toolUpdated(id: id, ChatToolUpdate(status: .cancelled)))
                }
            }
            if status == .failed, ceased.contains(id) { emit(.toolUpdated(id: id, ceasing(id))) }
            if status == .done { met.remove(id) }
            stepped()
        }
    }

    /// Notes whether the files a call names are there, the first time it names each: in its input, its diffs and its
    /// locations. A file looked at once the call has written it reads as there, which is the safe side: it is not taken
    /// for one the call made. Nothing is looked at as a session loads, when what is there now says nothing of before.
    private func look(_ id: String, _ update: AcpJSON) {
        guard !loading, tools[id] != nil else { return }
        var paths: [String] = []
        if let input = update["rawInput"] ?? tools[id]?.input, let path = AcpHarness.path(input) { paths.append(path) }
        for block in update["content"]?.array ?? [] where block["type"]?.string == "diff" {
            if let path = block["path"]?.string { paths.append(path) }
        }
        for place in update["locations"]?.array ?? [] { if let path = place["path"]?.string { paths.append(path) } }
        for path in paths where path.hasPrefix("/") && tools[id]?.existed[path] == nil {
            tools[id]?.existed[path] = fm.fileExists(atPath: path)
        }
    }

    /// Whose question it is, by the subagents' records.
    private enum Whose { case unread, nobody, new, call(String) }
    /// The calls of the subagents that have asked in this turn, by the name of the step they asked about.
    private var askedAs: [String: [String]] = [:]
    /// Questions whose asker is being looked for.
    private var asksWhose = 0
    private var turnBegan = Date()
    /// Looks in the records whose question it is, away from here, and then asks it. A program that has been started again since
    /// has no such question.
    private func whose(_ step: String, _ request: AcpJSON, _ params: AcpJSON, looked: Int, after pause: Duration = .zero) {
        let run = generation
        asksWhose += 1
        Task {
            if pause > .zero { try? await Task.sleep(for: pause) }
            let crew = crew, input = params["toolCall"]?["rawInput"], asked = Set(askedAs[step] ?? []), since = opens ? turnBegan : nil
            let waits = Set(approvals.values.compactMap { $0.tool.hasPrefix(step + "#") ? tools[$0.tool]?.owner : nil })
            let found = await VibeCrew.away { () -> Whose in
                let known = crew.owner(of: step, doing: input, but: asked, waits: waits)?.call, new = since.map { crew.isNew(step, doing: input, since: $0) } == true
                // It can be either.
                if known != nil, new { return .nobody }
                return known.map(Whose.call) ?? (new ? .new : .nobody)
            }
            asksWhose -= 1
            guard !ended, run == generation else { return }
            permission(request, params, looked: looked, by: found)
        }
    }

    /// Copilot CLI names in a question only the call. While it isn't known yet whose an agent is, its call is kept back
    /// (`CopilotCrew.unplaced`), and so is its question, which would be the main conversation's otherwise. Once the turn it came in is
    /// over nobody is asked, and the call is not allowed.
    private func waitsForPlace(_ request: AcpJSON, _ params: AcpJSON, looked: Int) {
        let run = generation, asked = turn
        asksWhose += 1
        readCopilots()
        Task {
            try? await Task.sleep(for: .milliseconds(50))
            asksWhose -= 1
            guard !ended, run == generation else { return }
            guard turn == asked else {
                write(Acp.result(request, .object(["outcome": .object(["outcome": .string("cancelled")])])))
                return
            }
            permission(request, params, looked: looked + 1)
        }
    }

    /// A permission request: an approval, with the agent's own options, or a question that Qwen Code asks this way.
    private func permission(_ request: AcpJSON, _ params: AcpJSON, looked: Int = 0, by found: Whose = .unread) {
        // One that was on its way as the person stopped the turn, or comes once it is over about a call of it: nobody is
        // asked, and the call is not allowed.
        let about = params["toolCall"]?["toolCallId"]?.string.flatMap { tools[$0]?.turn }
        if endsCrew || stopped != nil && (turn == stopped || about == stopped) {
            write(Acp.result(request, .object(["outcome": .object(["outcome": .string("cancelled")])])))
            return
        }
        heardAt = .now
        let call = params["toolCall"] ?? .object([:])
        let step = call["toolCallId"]?.string
        var toolID = step ?? "permission-\(asking + 1)"
        // Subagents of Vibe's may ask about steps of the same name, which the main conversation may have too (`VibeCrew.owner`). Each question of
        // theirs has a row of its own.
        let agents = harness == "vibe" && (!crew.left.isEmpty || opens), own = step.flatMap { tools[$0] }.map { !$0.asked && !Self.another($0, call) } ?? false
        if agents, !own, let step { toolID = "\(step)#\((askedAs[step]?.count ?? 0) + 1)" }
        // Mistral Vibe asks for a subagent as if the main conversation asked: the card goes under the call that started it. Of a call that
        // Copilot CLI asks about it is known whose it is.
        var asker = harness == "copilot" ? tools[toolID]?.owner : nil
        defer { copilotsAsk() }
        // An agent asks, and it isn't sure which: the card says that, and no name.
        var unsure = false
        if harness == "copilot", tools[toolID] == nil, copilots.keeps(toolID) {
            // Five seconds at most: a question that nobody sees would keep its agent waiting.
            if looked < 100 { return waitsForPlace(request, params, looked: looked) }
            unsure = true
        }
        if agents, !own {
            switch (found, opening) {
            case (.unread, _) where !crew.left.isEmpty: return whose(step ?? toolID, request, params, looked: looked)
            case (.call(let call), _):
                asker = call
                // Its record says by now that it waits.
                Task { await lookAtCrew() }
            // With no other at work it can only be the one that begins.
            case (.new, let opening?), (_, let opening?) where crew.left.isEmpty:
                asker = opening
                asksAsItBegins(opening)
            case (.nobody, _) where looked < 40 && (!crew.working.isEmpty || crew.fresh()):
                // It may be writing the step down just now, which on a busy Mac takes a while: two seconds at most. The card comes
                // once it is known whose it is, and doesn't move then.
                return whose(step ?? toolID, request, params, looked: looked + 1, after: .milliseconds(50))
            default: unsure = true
            }
            if let step { askedAs[step, default: []].append(asker ?? "") }
            // The person has stopped it meanwhile: nobody is asked.
            if let asker, crew.agents.contains(where: { $0.call == asker && $0.dismissed && !$0.state.ended }) {
                let deny = params["options"]?.array?.first { $0["kind"]?.string == "reject_once" }?["optionId"]?.string
                write(Acp.result(request, .object(["outcome": .object(deny.map { ["outcome": .string("selected"), "optionId": .string($0)] } ?? ["outcome": .string("cancelled")])])))
                return
            }
        }
        if turn == nil { open() }
        nesting = asker
        defer { nesting = nil }
        if tools[toolID] == nil {
            // A request about no call the agent said: its card shows what the request does, as Hermes Agent's diff.
            var said = call
            if case .object(var members) = said {
                members["toolCallId"] = .string(toolID)
                members["status"] = .string("pending")
                said = .object(members)
            }
            tool(said)
            tools[toolID]?.asked = true
            tools[toolID]?.owner = asker
        } else {
            renew(toolID, call)
        }
        if asker == nil, !unsure, passing || yields(toolID) {
            ceased.insert(toolID)
            met.insert(toolID)
            heldBack.insert(toolID)
            write(Acp.result(request, .object(["outcome": .object(["outcome": .string("cancelled")])])))
            return pass()
        }
        // Qwen Code reaches a tool it keeps back through another one, "tool_call", and names it only as it asks.
        if let named = AcpHarness.toolName(call), let known = tools[toolID], named != known.name,
           let said = ChatMCPTool.summary(named, input: Self.arguments(known, call)) {
            tools[toolID]?.name = named
            tools[toolID]?.title = said
            emit(.toolUpdated(id: toolID, ChatToolUpdate(title: said)))
        }
        // A call whose title was only its tool's name ("bash") has the request's, which says what it does.
        if let known = tools[toolID], !known.title.isEmpty, known.title.lowercased() == known.name.lowercased(),
           let said = call["title"]?.string.flatMap({ AcpHarness.title($0, harness: harness, tool: known.name, input: known.input) }),
           said.lowercased() != known.name.lowercased(), !AcpHarness.bare(said, tool: known.name, kind: known.kind) {
            tools[toolID]?.title = said
            emit(.toolUpdated(id: toolID, ChatToolUpdate(title: said)))
        }
        // A call that had only the row's verb for a title is about the file the request names (Qwen Code's "Edit").
        if let known = tools[toolID], known.title.isEmpty {
            let said = call["title"]?.string.flatMap { AcpHarness.title($0, harness: harness, tool: known.name, input: known.input) }
            if let file = said.flatMap({ AcpHarness.bare($0, tool: known.name, kind: known.kind) ? nil : $0 })
                ?? known.input.flatMap(AcpHarness.path) ?? Acp.locations(call["locations"])?.first?.path {
                tools[toolID]?.title = file
                emit(.toolUpdated(id: toolID, ChatToolUpdate(title: file)))
            }
        }
        // The call waits for the answer, whatever the agent said of it before.
        if let known = tools[toolID], !known.done, !known.asked { emit(.toolUpdated(id: toolID, ChatToolUpdate(status: .pending))) }
        look(toolID, call)
        proposed(toolID, call)
        asking += 1
        if let parts = AcpHarness.question(call), !parts.isEmpty {
            let id = unique("question:" + toolID)
            questions[id] = Asked(request: request, tool: toolID, parts: parts.count, number: asking)
            emit(.question(id: id, ChatQuestion(parts: parts, asker: unsure ? .unknown : nil)))
            return
        }
        // A choice of a kind the app does not know may allow anything: it is not offered.
        let all = params["options"]?.array ?? [], options = all.filter { Self.kind($0) != nil }
        for option in all where Self.kind(option) == nil { emit(.unread(.init(.choice, option["kind"]?.string ?? ""))) }
        let kinds = options.compactMap(Self.kind)
        let everywhere = options.indices.filter { AcpHarness.everywhere(options[$0]["name"]?.string, id: options[$0]["optionId"]?.string) }
        let mapped = ChatApprovalChoice.options(for: kinds, everywhere: Set(everywhere))
        var choices: [ChatApprovalChoice] = []
        for (index, option) in options.enumerated() {
            guard let id = option["optionId"]?.string, !choices.contains(where: { $0.id == id }) else { continue }
            choices.append(ChatApprovalChoice(id: id, label: AcpHarness.label(option["name"]?.string, id: id, kind: kinds[index]),
                                              kind: kinds[index], option: mapped[index]))
        }
        if !choices.contains(where: { $0.option == .deny }), options.count < all.count || all.isEmpty { choices.append(Self.denial) }
        let known = tools[toolID]
        // Use Browser Tools Without Asking: for this once each time, so that the agent keeps no rule of its own.
        if connection?.browser.unasked == true, let known, ChatMCPTool.certain(known.name, input: Self.arguments(known, call)),
           let once = choices.first(where: { $0.option == .once }) {
            write(Acp.result(request, .object(["outcome": .object(["outcome": .string("selected"), "optionId": .string(once.id)])])))
            settle(toolID, allowed: true)
            return
        }
        let reason = Acp.text(call["content"])
        let within = known.map { Self.within($0, call) } ?? false
        var approval = ChatApproval(tool: toolID, kind: within ? .other : known?.kind ?? Acp.kind(call["kind"]?.string) ?? .other,
                                    summary: summary(known, call: call), detail: detail(known) ?? given(known, call, reason),
                                    options: ChatApprovalChoice.options(choices), choices: choices)
        if unsure { approval.asker = .unknown }
        let id = unique("approval:" + toolID)
        let vague = Self.said(within ? .execute : approval.kind, input: known?.input ?? call["rawInput"], locations: call["locations"], folder: begun?.folder) == nil
        approvals[id] = Asked(request: request, tool: toolID, approval: approval, number: asking, vague: vague, call: call)
        emit(.approval(id: id, approval))
    }

    /// Whether a question that names a step of the main conversation's is about one of a subagent's with the same name: that step is over, or
    /// the question says another tool, or another input.
    private static func another(_ known: Tool, _ call: AcpJSON) -> Bool {
        if known.done { return true }
        if let name = AcpHarness.toolName(call), name != known.name { return true }
        guard case .object(let wanted)? = call["rawInput"], case .object(let does)? = known.input, !does.isEmpty else { return false }
        return !wanted.allSatisfy { $0.value == .null || does[$0.key] == $0.value }
    }

    /// Requests the app knows and does not take: the protocol's for a client's files and terminals, which it says it has
    /// none of and OpenCode asks for all the same, and Qwen Code's for an editor's own queue (`drained`).
    static let declined: Set<String> = ["fs/read_text_file", "fs/write_text_file", "terminal/create", "terminal/output", "terminal/wait_for_exit",
                                       "terminal/kill", "terminal/release", "craft/drainMidTurnQueue"]
    private static func kind(_ option: AcpJSON) -> ChatApprovalChoice.Kind? { option["kind"]?.string.flatMap(ChatApprovalChoice.Kind.init(rawValue:)) }
    /// The app's own Deny, where the agent offers no refusal that the app knows: its request is answered as cancelled.
    private static let denial = ChatApprovalChoice(id: "shellstar-deny", label: nil, kind: .rejectOnce, option: .deny)

    /// What a call is to do as the request to allow it says, which is what the answer allows. Some agents say it first
    /// here (Qwen Code), OpenCode the command of a call that had said only where. One that says another input than its
    /// call did has the request's shown, and nothing that was made from the earlier one.
    private func renew(_ id: String, _ call: AcpJSON) {
        guard let input = call["rawInput"], input != .null, input != .object([:]), var known = tools[id] else { return }
        let kind = Acp.kind(call["kind"]?.string).flatMap { $0 == .other ? nil : $0 } ?? known.kind
        guard let asked = Self.asked(input, after: known.input, was: known.kind, kind: kind) else { return }
        known.input = asked.input
        if asked.other {
            known.kind = kind
            known.diffed = false
            // The row names what is asked about: the command, the file or the page.
            let said = Self.said(kind, input: asked.input, locations: call["locations"], folder: begun?.folder)?.split(separator: " ", maxSplits: 1).last
            known.title = said.map(String.init) ?? call["title"]?.string.flatMap {
                AcpHarness.title($0, harness: harness, tool: known.name, input: asked.input)
            } ?? known.title
            emit(.toolUpdated(id: id, ChatToolUpdate(title: known.title, kind: kind, diffs: [], locations: Acp.locations(call["locations"]) ?? [])))
        }
        tools[id] = known
        emit(.toolInput(id: id, Acp.plain(asked.input)))
    }
    /// A call's input once a request says `input` of it, and whether that is another than `known`, which the call said
    /// before of a call of the kind `was`: another kind, command, file or page, or another value of anything in it. Nil
    /// when the request says nothing new that the card shows, as with the copies of an edit's file and diff that OpenCode
    /// and Copilot CLI add.
    static func asked(_ input: AcpJSON, after known: AcpJSON?, was: ChatToolCall.Kind,
                      kind: ChatToolCall.Kind) -> (input: AcpJSON, other: Bool)? {
        guard case .object(let before)? = known, case .object(let more) = input else {
            return known == input ? nil : (input, known != nil)
        }
        func says(_ input: AcpJSON?) -> String? { said(kind, input: input, locations: nil, folder: nil) }
        // Said under another name, the request's word is the one that counts.
        var now = AcpJSON.object(before.merging(more) { _, new in new })
        if let own = says(input), own != says(now) { now = input }
        let had = says(known)
        let other = was != kind && was != .other || had != nil && had != says(now)
            || more.contains { key, value in before[key].map { $0 != value } ?? false }
        return other || had != says(now) || more.keys.contains { before[$0] == nil && circumstances.contains($0) } ? (now, other) : nil
    }
    /// How a call would run, which its card says as well (`ChatToolWords.circumstances`).
    private static let circumstances: Set<String> = ["cwd", "dangerouslyDisableSandbox", "run_in_background"]

    /// The change an edit asks to make, shown before it is allowed. Qwen Code says it as a diff in the request alone,
    /// its call having said only "Edit" with no input; an agent that sends no diff has one from its input, which the
    /// call's end makes again from what it wrote (see `tool`).
    private func proposed(_ id: String, _ call: AcpJSON) {
        guard let known = tools[id], !known.done else { return }
        let existed = known.existed
        // The request's own diff is what is asked about, also after one that the call said.
        var diffs = Acp.diffs(call["content"]) { existed[$0] }
        if !diffs.isEmpty {
            tools[id]?.diffed = true
        } else if known.kind == .edit, !known.diffed {
            diffs = AcpHarness.diffs(input: known.input, output: nil) { existed[$0] }
        }
        guard !diffs.isEmpty else { return }
        emit(.toolUpdated(id: id, ChatToolUpdate(diffs: diffs)))
    }

    private func unique(_ id: String) -> String {
        var name = id, number = 2
        while given.contains(name) { name = "\(id)-\(number)"; number += 1 }
        given.insert(name)
        return name
    }

    /// One line about what an approval would let the agent do.
    private func summary(_ tool: Tool?, call: AcpJSON) -> String {
        // The app's own browser says what the step would do, as Claude Code's and Codex's cards do.
        if let tool, let said = ChatMCPTool.step(tool.name, input: Self.arguments(tool, call)) { return said }
        if let said = Self.said(tool?.kind, input: tool?.input ?? call["rawInput"], locations: call["locations"], folder: begun?.folder) {
            return said
        }
        // A tool of an MCP server, as Codex's card says it.
        if let tool, let said = ChatMCPTool.summary(tool.name, input: Self.arguments(tool, call)) { return "Use " + said }
        // A call whose title said only its verb, and that names no file (Oh My Pi's "edit" with a patch alone).
        if let title = tool?.title, !title.isEmpty { return title }
        if let title = call["title"]?.string, !title.isEmpty { return title }
        return tool?.kind == .edit ? "Edit a file" : tool?.kind == .read ? "Read a file" : "Use a tool"
    }
    /// What a tool that the app has no words for is given, after the agent's own reason: that is what the person decides on.
    /// Nil for a step in the app's browser, whose line says it.
    private func given(_ tool: Tool?, _ call: AcpJSON, _ reason: String?) -> String? {
        guard let tool, tool.kind == .other, ChatMCPTool.step(tool.name, input: Self.arguments(tool, call)) == nil,
              case .object(let members)? = tool.input ?? call["rawInput"], !members.isEmpty, let input = Acp.plain(.object(members)), reason != input else { return reason }
        return [reason, input].compactMap { $0 }.joined(separator: "\n\n")
    }
    /// A call's input, as it was said with the call or with the request to allow it.
    private static func arguments(_ tool: Tool, _ call: AcpJSON) -> [String: Any]? {
        ChatToolCall.object(Acp.plain(tool.input ?? call["rawInput"]) ?? "")
    }
    /// What a call's input says it does: the command it runs, the file it edits, the page it fetches. Nil when it says none.
    static func said(_ kind: ChatToolCall.Kind?, input: AcpJSON?, locations: AcpJSON?, folder: String?) -> String? {
        switch kind {
        case .execute?:
            if let command = input?["command"]?.string ?? input?["cmd"]?.string { return "Run " + command }
            if program(input) != nil { return ChatApprovalWords.program }
        case .edit?:
            if let path = input?["path"]?.string ?? input?["file_path"]?.string ?? input?["filePath"]?.string ?? input?["fileName"]?.string
                ?? Acp.locations(locations)?.first?.path {
                return "Edit " + named(path, in: folder ?? "")
            }
        case .fetch?:
            if let url = input?["url"]?.string { return "Fetch " + url }
        default:
            break
        }
        return nil
    }
    private func detail(_ tool: Tool?) -> String? {
        guard tool?.kind == .execute else { return nil }
        return tool?.input?["command"]?.string ?? Self.program(tool?.input)
    }
    /// Whether a request is about something in a program that runs already, as OpenCode 2's are, and doesn't say what: a
    /// command, a page or an MCP server's tool. So it counts as none of them: nothing that lets commands pass answers it.
    private static func within(_ tool: Tool, _ call: AcpJSON) -> Bool { program(tool.input) != nil && Acp.kind(call["kind"]?.string) == .other }
    /// The program that a call runs, where its input is one and no command.
    static func program(_ input: AcpJSON?) -> String? {
        guard input?["command"] == nil, input?["cmd"] == nil, let code = input?["code"]?.string, !code.isEmpty else { return nil }
        return code
    }
    /// A path inside the project as the project names it.
    static func named(_ path: String, in folder: String) -> String {
        let base = folder.hasSuffix("/") ? folder : folder + "/"
        return folder.isEmpty || !path.hasPrefix(base) ? path : String(path.dropFirst(base.count))
    }

    // MARK: Turns

    /// Opens a turn of the app's, for the person's message or for what the agent says by itself. `ends`: the agent says
    /// itself when it is over.
    @discardableResult private func open(ends: Bool = false) -> String {
        turns += 1
        let id = "\(tag)-turn-\(turns)"
        turn = id
        turnBegan = Date()
        failedRequests = 0
        crewTold = nil
        crew.begin()
        askedAs = [:]
        copilots.begin()
        behind.begin()
        emit(.turnStarted(id: id))
        if !loading, !ends { attend(id) }
        return id
    }

    /// Sees to it that a turn the agent opened by itself ends, as when it goes on after a task in the background: no
    /// prompt is in it, whose answer would end it. It is over once the agent has said nothing for a while (`lull`) with
    /// no call of it running and nothing asked.
    private func attend(_ id: String) {
        let step = lull / 4
        Task { [weak self] in
            repeat { try? await Task.sleep(for: step) } while await self?.goesOn(id) == true
        }
    }
    private func goesOn(_ id: String) -> Bool {
        guard turn == id, !ended, !prompts.values.contains(id) else { return false }
        if busy(id) || held != nil || endsCrew || !crew.working.isEmpty || !behind.working.isEmpty || ContinuousClock.now - heardAt < lull { return true }
        close(id == stopped ? .cancelled : .endTurn)
        return false
    }
    /// A turn in which something is asked, or a call has not ended.
    private func busy(_ id: String) -> Bool {
        !approvals.isEmpty || !questions.isEmpty || tools.values.contains { $0.turn == id && !$0.done }
    }

    private func close(_ stop: ChatTurn.Stop) {
        guard let ending = turn else { return }
        endSegment()
        endShortening(stop)
        copilotsEnd(stop)
        for (id, other) in others { show(other, id, .stopped) }
        others = [:]
        // After an error nobody says how they end, and Hermes Agent's work on in its gateway after a Stop too.
        let left = behind.leave(stop == .cancelled && harness != "hermes" ? .stopped : .left)
        for agent in left { over(agent) }
        if stop == .cancelled, harness == "hermes", !left.isEmpty { emit(.notice(id: nil, ChatNote(level: .warning, text: BackCrew.hermesStays))) }
        replayed = nil
        // Once the turn is over, the word of the tries again says how many there were.
        if failedRequests > 0 {
            let times = failedRequests == 1 ? "once" : "\(failedRequests) times"
            emit(.notice(id: "\(ending)-retry", ChatNote(level: .warning, text: "The model’s server did not answer \(times).")))
        }
        failedRequests = 0
        // What the agent had and has answered with the turn was read, though it said no word of it.
        if [.endTurn, .maxTokens].contains(stop), [.joins, .command].contains(adding) { readGiven() }
        (added, passing, saying, ceased, met, heldBack, endedAt, unsure, well) = ([], false, nil, [], [], [], nil, [:], nil)
        turn = nil
        held = nil
        crewTold = nil
        tools = tools.filter { !$0.value.done }
        emit(.turnEnded(stop, usage: loading || usage == ChatUsage() ? nil : usage))
    }

    /// `session/load` has said the session's turns: the last one is over.
    private func closeReplay() {
        if turn != nil { close(.endTurn) }
        tools = [:]
    }

    private func exited(_ status: Int32) {
        if let refused, !stopping { return finish(error: refused.words, failure: .setup(refused)) }
        guard !stopping, status != 0 else { return finish(error: nil) }
        if !errors.isEmpty { emit(.notice(id: nil, ChatNote(level: .error, text: errors.joined(separator: "\n")))) }
        let name = Harness.named(harness).name
        finish(error: ChatStop.ended(status, harness: name))
    }

    private func finish(error: String?, failure given: ChatEngineError? = nil) {
        guard !ended else { return }
        ended = true
        reason = error
        let failure = given ?? error.map(ChatEngineError.refused) ?? ChatEngineError.notRunning
        for waiter in waiters.values { waiter.resume(throwing: failure) }
        waiters = [:]
        approvals = [:]
        questions = [:]
        prompts = [:]
        turn = nil
        quiet = false
        emit(.ended(error: error))
        continuation.finish()
    }

    private func emit(_ event: ChatEvent) {
        if quiet, !Self.kept(event) { return }
        tally.withLock { $0 += 1 }
        continuation.yield(nesting.map { .child(of: $0, event) } ?? event)
    }
    /// What a program started again on the same session still says: what it asks, and how it ends.
    private static func kept(_ event: ChatEvent) -> Bool {
        switch event {
        case .ended, .approval, .question, .notice: true
        default: false
        }
    }

    // MARK: Words

    /// The person's message as the prompt's content, from the parts every harness's input is made of (`ChatInputPart`):
    /// the words, with a line for each element pointed at, the path of each picture the model can't see and what is in its
    /// files, and its pictures where the agent takes them. A file that is too long for that, or no text, is its path in the
    /// words. None goes as a link: some agents put all that it leads to into the request, however long, and others drop it
    /// without a word (`ChatFileWords`).
    static func prompt(_ message: ChatUserMessage, agent: Acp.Agent) throws -> [AcpJSON] {
        var said = "", named: [String] = [], blocks: [AcpJSON] = []
        for part in message.parts {
            switch part {
            case .text(let text): said = text
            case .image(let path):
                if agent.images, let picture = try ChatPicture.read(path) {
                    blocks.append(.object(["type": .string("image"), "mimeType": .string(picture.mediaType),
                                           "data": .string(picture.data.base64EncodedString()), "uri": .string(URL(fileURLWithPath: path).absoluteString)]))
                } else {
                    named.append(path)
                }
            case .file(let path): named.append(path)
            }
        }
        // After the files whose text is in the words, if there are any: the same list goes on.
        let files = named.map { ChatFileWords.section($0, nil) }.joined(separator: "\n")
        if !files.isEmpty { said += (said.isEmpty ? "" : message.attachments.contains { $0.words != nil } ? "\n" : "\n\n") + files }
        if !said.isEmpty { blocks.insert(.object(["type": .string("text"), "text": .string(said)]), at: 0) }
        guard !blocks.isEmpty else { throw ChatEngineError.refused("The message is empty.") }
        return blocks
    }

    /// A message the agent says again as a session loads, its words and attachments as they came: with what `parts` added
    /// to the words as what it stood for, an element pointed at as its chip.
    static func restored(_ message: ChatUserMessage) -> ChatUserMessage {
        ChatUserMessage.restored(message.text, pictures: message.attachments.filter { $0.kind == .image }.map(\.path),
                                 files: message.attachments.filter { $0.kind == .file }.map(\.path))
    }

    static func describe(_ error: any Error) -> String {
        (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
    }
}
