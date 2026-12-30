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
    /// The app's question before the harness starts in the folder (`ChatFolderGate`) had nothing to ask, or was answered
    /// with Trust and Continue. For Claude Code that is a folder the person trusts, in its own record or the app's; a folder
    /// Codex was told not to trust is not asked about either. False where there is no question, as in the checks.
    var trusted = false
    /// Ultracode on or off from the first message on (`ChatEngine.ultracode`). Nil leaves it to the harness.
    var ultracode: Bool? = nil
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
    /// The chat's setup keeps the program from starting, and starting it again cannot help until that is put right.
    case setup(ChatSetupProblem)
    /// The program did not take the app's first request, or answered it in a form the app does not know: the Chat view
    /// can't follow it (see `ChatUnfollowed`).
    case unread(ChatUnread.Loss)

    var errorDescription: String? {
        switch self {
        case .notRunning: "The chat's program is not running."
        case .unsupported(let what): "This harness cannot \(what)."
        case .refused(let words): words
        case .unknown(let id): "Nothing waits for an answer to \(id)."
        case .setup(let problem): problem.words
        case .unread(.silent): "It didn’t answer."
        case .unread: "It answered in a way this \(appName) does not know."
        }
    }
}

/// What keeps a chat's program from starting, in the app's words: what is wrong, and how to put it right.
struct ChatSetupProblem: Equatable, Sendable {
    var title: String
    var words: String
    var advice: String
    /// It is Keep to This Folder that kept it, whose card has ways on of its own (`FenceNotice`).
    var fence: Fence.Stop? = nil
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
    /// How many events it has said so far. By it the app knows when it has taken in all that was said by some moment, such as
    /// the turns of a conversation that a harness says again before its `start` returns. Nil: it doesn't count them.
    var eventCount: Int? { get }

    func start(_ start: ChatStart) async throws
    /// Returns once the program that `start` began has answered: it is up, and what it is given now it reads. Throws as `start` does.
    func greeted() async throws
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
    /// Whether the program takes `permission` only as it starts: the chat then starts it again on the same conversation
    /// in that mode, instead of `setPermission`.
    func startsAgain(for permission: ChatPermission) async -> Bool
    /// The reasoning efforts the model takes here, in the harness's own words, least first. Empty when it takes none.
    /// It can change when the program has started (`ChatEvent.session`) and when the model changes.
    var efforts: [String] { get }
    /// What stands of the effort now, as the harness says it (see `ChatEffort.Standing`). It changes with `efforts`, and
    /// where the harness changes it by itself.
    var effortStanding: ChatEffort.Standing { get }
    /// The reasoning effort for the next turns, one of `efforts`. Nil goes back to the harness's own.
    func setEffort(_ effort: String?) async throws
    /// What the conversation cost so far, in the harness's words, asked beside a turn that runs. Nil where it can't be asked.
    func cost() async throws -> String?
    /// Whether Claude Code's ultracode is on, as it says itself: it splits larger tasks among several agents by itself. It
    /// stands beside the effort, at any level. Nil where it is not to be had: another harness, a Claude Code from before it was
    /// a switch, workflows turned off. It changes with `effortStanding`.
    var ultracode: Bool? { get }
    func setUltracode(_ on: Bool) async throws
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
    /// The models the harness offers that run on the chat's engine. Empty when it says none. `setModel` takes any of the
    /// engine's, offered or not.
    var models: [ChatModelOption] { get }
    /// What the harness can do here. It can change when the program has started.
    var capabilities: ChatCapabilities { get }
    /// Answers an approval with one of its `ChatApproval.offered` choices, by the choice's id.
    func respond(to approval: String, choosing choice: String) async throws
    /// Has the harness compact the conversation now, as its /compact does in the terminal: a summary of the turns so far
    /// takes their place in the model's context. It shows as a compaction the person asked for.
    func compact() async throws

    /// Answers an approval with the person's words beside it, such as what to change in a plan that is to be planned
    /// further. An engine with no room for words answers as `respond(to:with:)` does. Returns whether the harness heard
    /// the words.
    @discardableResult
    func respond(to approval: String, with option: ChatApproval.Option, saying words: String) async throws -> Bool
    /// What the harness can take back of the conversation (see `rewind(before:turn:files:)`). It is the same for the
    /// whole run.
    var rewinding: ChatRewinding { get }
    /// What going back to before the person's message `message` would put back in the project's files, without doing
    /// it. One that cannot put them back says so (`ChatRewindPreview.possible`).
    func rewindPreview(before message: String) async throws -> ChatRewindPreview
    /// Goes back to before the person's message `message`, which began or is in `turn`: the harness forgets it and all
    /// that came after, and the next message goes on from there. With `files`, where `rewinding` has `.files`, the
    /// project's files are put back as they were before it too. Only while no turn runs.
    func rewind(before message: String, turn: String, files: Bool) async throws
    /// Puts the person's message into the turn that runs, without stopping it: Send Now on a queued message. True when
    /// it went (the engine shows it as it shows a message sent); false when the harness can't take one mid-turn, or no
    /// turn runs, and the caller sends it its own way.
    func steer(_ message: ChatUserMessage) async throws -> Bool
    /// Gives the person's message to the turn that runs, which goes on with it: the model reads it after the step under way.
    /// `stopping`: that step is stopped for it, and nothing else, as subagents that work beside it. An engine that can't do the
    /// one or the other says `refused`, and has done nothing.
    func add(_ message: ChatUserMessage, stopping: Bool) async throws -> ChatAdded
    /// Takes back a message that `add` said waits. False once the model has it, or the harness does and doesn't give it back.
    func takeBack(_ id: String) async -> Bool
    /// Answers a question with a message the person wrote in the composer, in place of the question's choices: the model
    /// reads it as their answer, in the turn that waits for it. `ticked`: what they had chosen themselves in each part,
    /// which goes along. The engine shows the message as the person's, after the question. False when the harness takes no
    /// words there, or no files: nothing was answered then, and the caller takes the question back and sends the message.
    func answer(_ question: String, saying message: ChatUserMessage, with ticked: [[String]]) async throws -> Bool
    /// Ends the command of the call `id`, which goes on though the person stopped its turn (`ChatNote.running`). False
    /// while it still runs.
    func end(command id: String) async -> Bool
}

extension ChatEngine {
    var eventCount: Int? { nil }
    /// Most have the program's answer before `start` returns.
    func greeted() async throws {}
    /// An engine that says nothing of reasoning effort offers none, and the Chat view's model menu has no Effort then.
    nonisolated var efforts: [String] { [] }
    nonisolated var effortStanding: ChatEffort.Standing { .init() }
    func cost() async throws -> String? { nil }
    nonisolated var ultracode: Bool? { nil }
    func setUltracode(_ on: Bool) async throws { throw ChatEngineError.unsupported("split a task among agents by itself") }
    func setEffort(_ effort: String?) async throws { throw ChatEngineError.unsupported("change the reasoning effort") }
    func startsAgain(for permission: ChatPermission) async -> Bool { false }
    func end(command id: String) async -> Bool { false }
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

    @discardableResult
    func respond(to approval: String, with option: ChatApproval.Option, saying words: String) async throws -> Bool {
        try await respond(to: approval, with: option)
        return false
    }
    /// An engine that cannot go back offers no Edit on the person's messages.
    nonisolated var rewinding: ChatRewinding { [] }
    func rewindPreview(before message: String) async throws -> ChatRewindPreview { ChatRewindPreview() }
    func rewind(before message: String, turn: String, files: Bool) async throws {
        throw ChatEngineError.unsupported("go back to an earlier message")
    }
    /// An engine that says nothing of it takes no message mid-turn: Send Now stops the turn and sends it after.
    func steer(_ message: ChatUserMessage) async throws -> Bool { false }
    /// An engine that says nothing of it takes a message for the turn as it takes one at once, or not at all.
    func add(_ message: ChatUserMessage, stopping: Bool) async throws -> ChatAdded {
        guard !stopping else { return .refused }
        return try await steer(message) ? .went : .refused
    }
    func takeBack(_ id: String) async -> Bool { false }
    /// An engine that says nothing of it takes only what its questions offer.
    func answer(_ question: String, saying message: ChatUserMessage, with ticked: [[String]]) async throws -> Bool { false }
}

/// What a harness can take back of a conversation: the person's messages and what came after them, and the changes
/// its tools made to the project's files.
struct ChatRewinding: OptionSet, Equatable, Sendable {
    let rawValue: Int
    init(rawValue: Int) { self.rawValue = rawValue }
    static let conversation = ChatRewinding(rawValue: 1)
    static let files = ChatRewinding(rawValue: 2)
    /// It goes back by whole turns, as Codex does: only a message that begins its turn can be written again.
    static let turns = ChatRewinding(rawValue: 4)
}

/// What going back to before a message would put back in the project's files, as the harness counts it.
struct ChatRewindPreview: Equatable, Sendable {
    /// The files it would change, by their paths.
    var files: [String] = []
    /// The lines it would add and take away.
    var added = 0
    var removed = 0
    /// Whether the harness can put the files back: it kept them as they were (Claude Code's file checkpoints).
    var possible = false
}
