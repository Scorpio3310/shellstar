import Foundation

/// How a chat in the Chat view begins.
struct ChatStart: Equatable, Sendable {
    /// The project folder.
    var folder: String
    var model: String
    var permission: ChatPermission
    /// The conversation to go on with, by the harness's id for it. Nil begins a new one.
    var resume: String?
    /// The reasoning effort to begin with, one the engine offered before. Nil leaves it to the harness.
    var effort: String? = nil
    /// The id a new conversation takes, where the harness takes one from the app (Claude Code's `--session-id`): the
    /// one the chat knows from its terminal, for a conversation the harness had not written down yet. Only without
    /// `resume`. Nil lets the harness choose.
    var named: String? = nil
}

enum ChatEngineError: LocalizedError, Equatable {
    /// The program is not running: it has not been started, or it has gone.
    case notRunning
    /// The harness has no way to do this.
    case unsupported(String)
    /// The program refused, in its own words.
    case refused(String)
    /// Nothing waits for an answer by this id.
    case unknown(String)

    var errorDescription: String? {
        switch self {
        case .notRunning: "The chat's program is not running."
        case .unsupported(let what): "This harness cannot \(what)."
        case .refused(let words): words
        case .unknown(let id): "Nothing waits for an answer to \(id)."
        }
    }
}

/// A harness driven with structured messages instead of a terminal, one engine to a chat. What its program says
/// comes out of `events` in the app's own words (`ChatEvent`), which `ChatTranscript` adds up to what the chat shows.
/// Each engine speaks its program's own protocol over `ChatPipe`, which starts the program as a chat in the window
/// starts its harness.
protocol ChatEngine: AnyObject, Sendable {
    /// The harness, by the app's id for it (see `Harness`).
    var harness: String { get }
    /// Everything the engine has to say, in order. The stream ends after `ChatEvent.ended`, once the program has gone.
    var events: AsyncStream<ChatEvent> { get }

    func start(_ start: ChatStart) async throws
    /// Sends the person's message. The engine says it back as `ChatEvent.user`, so that it is in the transcript once.
    func send(_ message: ChatUserMessage) async throws
    /// Stops the turn that runs. The engine says how it ended, with `ChatTurn.Stop.cancelled`.
    func interrupt() async
    func respond(to approval: String, with option: ChatApproval.Option) async throws
    /// `answers` follow the question's parts, one list for each. An empty list skips its part, and so does a part with
    /// no list: all of them empty skip the question.
    func answer(_ question: String, with answers: [[String]]) async throws
    func setModel(_ model: String) async throws
    func setPermission(_ permission: ChatPermission) async throws
    /// The reasoning efforts the model takes here, in the harness's own words, least first. Empty when it takes none.
    /// It can change when the program has started (`ChatEvent.session`) and when the model changes.
    var efforts: [String] { get }
    /// The reasoning effort for the next turns, one of `efforts`.
    func setEffort(_ effort: String) async throws
    /// Ends the program and everything it started, as closing a chat in the window does.
    func stop() async
    /// The run's hooks that wait for the person's trust before the harness runs them, as Codex asks "Hooks need review"
    /// in its terminal (see `ChatHookTrust`). Asked once the program runs. Empty for a harness that runs its hooks
    /// without asking.
    func hooksToReview() async -> [ChatHookTrust.Hook]
    /// Trusts `hooks` as the harness's own review does, for this run from its next turn on and for the runs after it.
    func trustHooks(_ hooks: [ChatHookTrust.Hook]) async throws
    /// The commands the harness offers in the composer's `/` menu, as far as the engine knows them now. The list can
    /// change once the program has started; the engine says each new one with `ChatEvent.commands`.
    var commands: [ChatCommand] { get }
    /// Runs one of `commands` (or a command the person typed) with what followed its name.
    func run(_ command: ChatCommand, arguments: String) async throws

    // What the harness offers beyond its messages (see ChatOptions.swift).
    /// The modes the harness offers in its own words, in its order. Empty for a harness the app has its own words for
    /// (`ChatPermissionMode`). It can change when the program has started (`ChatEvent.session`).
    var modes: [ChatModeOption] { get }
    /// Puts the harness in one of `modes`, by its id. The chat's permission is then that id.
    func setMode(_ id: String) async throws
    /// The models the harness offers that run on the chat's engine. Empty when it says none.
    var models: [ChatModelOption] { get }
    /// What the harness can do here. It can change when the program has started.
    var capabilities: ChatCapabilities { get }
    /// Answers an approval with one of its `ChatApproval.offered` choices, by the choice's id.
    func respond(to approval: String, choosing choice: String) async throws
    /// Has the harness compact the conversation now, as its /compact does in the terminal: a summary of the turns so far
    /// takes their place in the model's context. It shows as a compaction the person asked for.
    func compact() async throws
}

extension ChatEngine {
    /// An engine that says nothing of reasoning effort offers none, and the Chat view's model menu has no Effort then.
    nonisolated var efforts: [String] { [] }
    func setEffort(_ effort: String) async throws { throw ChatEngineError.unsupported("change the reasoning effort") }
    /// An engine that says nothing of its harness's commands offers none: the `/` menu has the app's own then.
    nonisolated var commands: [ChatCommand] { [] }
    /// The harness takes the command as a message that begins with it, as its terminal does.
    func run(_ command: ChatCommand, arguments: String) async throws {
        try await send(ChatUserMessage(text: command.line(arguments)))
    }

    nonisolated var modes: [ChatModeOption] { [] }
    /// A mode is a permission the engine knows by that name.
    func setMode(_ id: String) async throws { try await setPermission(ChatPermission(rawValue: id)) }
    nonisolated var models: [ChatModelOption] { [] }
    nonisolated var capabilities: ChatCapabilities { .standard(harness) }
    /// A harness that asks nobody to trust its hooks has none waiting.
    func hooksToReview() async -> [ChatHookTrust.Hook] { [] }
    func trustHooks(_ hooks: [ChatHookTrust.Hook]) async throws { throw ChatEngineError.unsupported("trust hooks") }
    /// The app's own choices are its options, by their names.
    func respond(to approval: String, choosing choice: String) async throws {
        guard let option = ChatApproval.Option(rawValue: choice) else { throw ChatEngineError.unknown(choice) }
        try await respond(to: approval, with: option)
    }
    /// The harness's own compact command, as `run` runs it (Codex's engine asks its app server with
    /// `thread/compact/start`, an ACP agent takes /compact as a message), or /compact as a message for a harness that
    /// takes it so (`ChatCapabilities.compacts`), as Claude Code does before it has listed its commands.
    func compact() async throws {
        if let command = commands.first(where: { $0.name == "compact" }) { return try await run(command, arguments: "") }
        guard capabilities.compacts else { throw ChatEngineError.unsupported("compact the conversation in the Chat view") }
        try await run(ChatCommand(name: "compact", description: "Compact the conversation", kind: .engine), arguments: "")
    }
}
