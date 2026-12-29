import Foundation

/// Where a chat's conversation is shown: in its terminal, as the harness draws it there, or in the Chat view, from the
/// harness's own stream of events (see `ChatEngine`). A chat is in one or the other, never both, and in its terminal
/// unless the person moved it. Each mode runs a program of its own on the same conversation, so moving a chat ends the
/// program that runs and goes on with the conversation in the other mode by its id.
enum ChatSurface: String, Codable, Sendable {
    case terminal
    case chat

    /// The harnesses the app drives with structured events: Claude Code over stream-json, Codex over its app-server,
    /// and the ones that speak the Agent Client Protocol (`AcpHarness.harnesses`), and Pi over its RPC mode (`PiRpcEngine`).
    static let harnesses: Set<String> = Set(["claude", "codex", "pi"]).union(AcpHarness.harnesses)
    static func offered(_ harness: String) -> Bool { harnesses.contains(harness) }
    /// Whether a new chat of the harness can begin in the Chat view: the app drives it there, and its engine begins a
    /// conversation of its own (`ChatCapabilities.begins`).
    static func begins(_ harness: String) -> Bool { offered(harness) && ChatCapabilities.standard(harness).begins }
    /// The harnesses that write a conversation down only with its first message, and whose program in the Chat view says
    /// a new one's id as it starts, before any message: Codex, whose rollout comes with the first turn and whose
    /// `thread/start` answers with the thread. A chat of theirs whose conversation the app has not found in its terminal
    /// has had no message, and moves to the Chat view by beginning one there. Claude Code's terminal says its id as it
    /// starts, so one that is not known yet may have had messages all the same.
    static let beginsUnknown: Set<String> = ["codex"]
    /// The harnesses whose new conversation the app names as the Chat view begins it, with Claude Code's
    /// `--session-id`: Claude Code says a conversation's id only with the first message's turn.
    static let named: Set<String> = ["claude"]
    /// The mode a chat in this one moves to.
    var other: ChatSurface { self == .chat ? .terminal : .chat }

    /// A word that a later version may write reads as the terminal, so that the chats that were open still come back.
    init(from decoder: Decoder) throws {
        self = ChatSurface(rawValue: try decoder.singleValueContainer().decode(String.self)) ?? .terminal
    }

    /// Why a chat cannot move to `surface`, in words for the person. Nil when it can.
    static func refusal(to surface: ChatSurface, from current: ChatSurface, harness: Harness, mode: ChatMode,
                        session: String?) -> String? {
        guard surface != current else {
            return surface == .chat ? "This chat is in the Chat view already." : "This chat is in its terminal already."
        }
        if mode == .update { return "An update of \(harness.name) is no conversation, so it has no Chat view." }
        guard offered(harness.id) else { return "\(harness.name) has no Chat view yet. Its chats stay in their terminal." }
        guard let session, KeptChat.named(session) else {
            if surface == .chat, beginsUnknown.contains(harness.id) { return nil }
            return "\(harness.name) has not said which conversation runs in this chat yet, so it could not go on in the "
                + (surface == .chat ? "Chat view" : "terminal") + ". Try again once it has replied."
        }
        return nil
    }

    /// What to know once a chat has moved. A program that starts on a conversation has the model read all of it again
    /// with the next message, and Claude Code's terminal and its stream begin their prompts differently, so the model
    /// server's cache of the prompt does not help: on a local model the first reply after a move can take a while.
    static func prefill(_ harness: Harness) -> String? {
        guard harness.id == "claude" else { return nil }
        return "Claude Code rereads the whole conversation with your next message. On a local model the reply may take a while to start."
    }

    /// And what Claude Code's terminal starts with that the chat did not have: its own word for ultracode takes the effort
    /// to xhigh (see `terminalWords`).
    static func raised(_ harness: Harness, effort: String?, ultracode: Bool) -> String? {
        guard harness.id == "claude", ultracode, effort != "xhigh" else { return nil }
        return "With Ultracode on it starts there at Extra High."
    }

    /// The words that start the harness in its terminal in the mode and at the effort the chat had in the Chat view: a
    /// harness that goes on with a conversation starts in its own default mode otherwise. Claude Code takes them as
    /// options. Codex takes the mode as its options for it, `-a` and `-s`, in the nearest it has to the chat's (see
    /// `CodexAppServerEngine.terminalPolicy`), and the effort as a setting, as the app's hooks are given to it: it has
    /// no option for that. A word that is not plain is left out.
    /// `ultracode`: Claude Code's own word for it at the start puts the effort at xhigh as well, and it takes one level.
    static func terminalWords(_ harness: String, permission: ChatPermission, effort: String?, ultracode: Bool = false) -> [String] {
        let effort = effort.flatMap { ChatHistory.plain($0) ? $0 : nil }, permission = permission.told
        var words: [String] = []
        switch harness {
        case "claude":
            let mode = ClaudeStreamPermissionMode(permission).rawValue
            if ChatHistory.plain(mode) { words += ["--permission-mode", mode] }
            if let effort = ultracode ? "ultracode" : effort { words += ["--effort", effort] }
        case "codex":
            if let policy = CodexAppServerEngine.terminalPolicy(permission),
               ChatHistory.plain(policy.approval.rawValue), ChatHistory.plain(policy.sandbox.rawValue) {
                words += ["-a", policy.approval.rawValue, "-s", policy.sandbox.rawValue]
            }
            if let effort { words += ["-c", "model_reasoning_effort=\"\(effort)\""] }
        case "pi":
            // Pi's terminal has no modes and asks nothing: only the thinking level goes with it.
            if let effort { words += ["--thinking", effort] }
        default:
            words += AcpHarness.terminalWords(harness, permission: permission)
        }
        return words
    }

    /// The mode a chat that comes back to the Chat view goes on in, when its records say `read`: the one it left the
    /// Chat view in, while its terminal is still in the mode it was started in for that one. Codex's terminal has
    /// the nearest it has to some modes, as Read Only for Ask First, and the records say that one.
    static func returning(_ read: ChatPermission?, left: ChatPermission?, harness: String) -> ChatPermission? {
        // The terminal knows Don't Ask in This Folder as asking first.
        if left == .inFolder, harness == "claude", read == .ask { return left }
        guard harness == "codex", let read, let left = left == .inFolder ? .ask : left, let started = CodexAppServerEngine.terminalPolicy(left),
              CodexAppServerEngine.permission(started) == read else { return read }
        return left
    }

    /// Whether the harness has written the conversation down, so that a program can go on with it by its id. Claude
    /// Code says a new conversation's id as it starts, but writes its transcript only with the first message, and
    /// refuses to go on with one it has not: "No conversation found with session ID". Codex's `thread/start` names a
    /// thread whose rollout comes only with its first turn, and `thread/resume` refuses one without: "no rollout found
    /// for thread id". Codex 0.179.0, checked in the VM. Pi writes a new conversation down with its first reply too, and
    /// goes on with one by `--session` only from its file. Pi 1.10.0, checked in the VM.
    /// Any other harness's is taken to be.
    static func recorded(harness: String, folder: String, session: String, claude: URL = Sessions.root,
                         codex: URL = CodexStore.root, pi: URL? = nil) -> Bool {
        if harness == "codex" { return CodexStore.rollout(of: session, in: codex) != nil }
        if harness == "pi" {
            guard folder.hasPrefix("/"), let url = PiStore.pi.file(of: session, folder: folder, in: pi),
                  let size = (try? fm.attributesOfItem(atPath: url.path))?[.size] as? Int else { return false }
            return size > 0
        }
        guard harness == "claude" else { return true }
        guard UUID(uuidString: session) != nil, folder.hasPrefix("/"),
              let url = LiveSession.transcript(LiveSession.Entry(id: session, folder: folder), in: claude),
              let size = (try? fm.attributesOfItem(atPath: url.path))?[.size] as? Int else { return false }
        return size > 0
    }
}

/// What came of asking a chat to move to the other mode.
enum ChatSwitch: Equatable, Sendable {
    /// It moved. The note says what to know about it, when there is something.
    case switched(note: String?)
    /// Nothing changed, for this reason.
    case refused(String)
}

/// What a chat in Chat mode needs of the rest of the app. `PickerState` fills it in for the chats in the window, and
/// the checks stand in for each part.
struct ChatModeHost {
    /// A new engine for one run of the chat's conversation: an engine starts once, so each run has its own.
    var engine: @MainActor (OpenChat, ChatStart) throws -> any ChatEngine = { chat, _ in
        throw ChatEngineError.unsupported("show \(chat.harness.name) in the Chat view here")
    }
    /// Starts the chat again in its terminal, going on with the conversation by this id, with these words for the
    /// harness (see `ChatSurface.terminalWords`). Without an id it begins a new one: the harness had not written the
    /// conversation down, so there is nothing to go on with. It returns once the terminal is there, or will not come.
    var resume: @MainActor (_ chat: OpenChat, _ id: String?, _ words: [String]) async -> Void = { _, _, _ in }
    /// The conversation's turns from the harness's own records, read without starting the harness. It runs away from
    /// the main actor. Nil when there are none to read.
    var history: @Sendable (_ harness: String, _ folder: String, _ session: String) -> ChatHistory? = {
        ChatHistory.read(harness: $0, folder: $1, session: $2)
    }
    /// How long a message sent after a start of the app waits for them, at the most.
    var longestReading = Duration.seconds(10)
    /// Whether the harness has written the conversation down, so that a program can go on with it by its id (see
    /// `ChatSurface.recorded`). It runs away from the main actor.
    var recorded: @Sendable (_ harness: String, _ folder: String, _ session: String) -> Bool = {
        ChatSurface.recorded(harness: $0, folder: $1, session: $2)
    }
    /// Nothing was ever said in the conversation of a chat from last time, and its harness does not have it: the chat was
    /// kept for what its composer held. There is nothing to go on with, and the next message begins a conversation.
    var unsaid: (@MainActor (_ chat: OpenChat, _ session: String) async -> Bool)?
    /// Whether a model of the chat's engine thinks, as far as anything says.
    var thinks: (@MainActor (_ chat: OpenChat, _ model: String) -> Bool?)?
    /// Ends what a chat's terminal left running, and returns once it has. Nil until `OpenChats` lists the chat, which
    /// then ends it as it ends what a closed chat left.
    var retire: (@MainActor (OpenChat.Retired) async -> Void)?
    /// Ends the program of a chat that goes from the Chat view to its terminal, and returns once it has. Nil until
    /// `OpenChats` lists the chat, whose quit then waits for the program as for a closed chat's.
    var release: (@MainActor (ChatSessionController) async -> Void)?
    /// Why the chat cannot open the conversation by this id: another chat or a program outside the app has it open (see
    /// `OpenChats.writing`). Nil when nobody else writes it, and until `OpenChats` lists the chat.
    var writing: (@MainActor (_ chat: OpenChat, _ session: String) -> String?)?
    /// Why the chat can't start its program as it is to, in words for the person: Block Internet does not hold on this Mac,
    /// its model could not be reached, or its harness's gateway runs otherwise. Nil when it can. Asked at each start.
    var startRefusal: (@MainActor (_ chat: OpenChat) async -> String?)?
    /// What waits for the end of the chat's reply and comes before its next message: Block Internet and Quiet as the person
    /// switched them meanwhile. It returns once that is done, or can't be.
    var beforeNext: (@MainActor (_ chat: OpenChat) async -> Void)?
    /// What has the chat's engine take up its model before a message goes, where the app sees to that (`ChatSessionController.brings`).
    var model: (@MainActor (_ chat: OpenChat) -> (@MainActor () async -> String?)?)?
    /// Something is asked before the chat's program may start (`beforeNext`): it does not start by itself.
    var asksFirst: (@MainActor (_ chat: OpenChat) -> Bool)?
    /// The lines of the engines, where a chat's messages wait for the others (see `ChatTurns`). `OpenChats` sets it.
    var turns: ChatTurns?
    /// What can be asked of the engine behind the chat's model while a turn waits for it (see `ChatTurnWatch`).
    var asks: (@MainActor (_ chat: OpenChat) -> ChatTurnWatch.Asks?)?
    /// Asks about a folder the person has not trusted yet before the harness starts in it (see ChatFolderTrust.swift).
    /// Nil asks nothing: the app sets it.
    var trust: ChatFolderGate?
    /// The project's check after each turn of a conversation (see ChatChecker.swift). Nil runs none: the app sets it.
    var checker: (@MainActor (OpenChat, ChatSessionController) -> ChatChecker?)?
    /// What a chat that is kept to its folder can read, and where copies of what it can't go
    /// (`ChatSessionController.keptTo`).
    var keptTo: (@MainActor (_ chat: OpenChat) -> KeptFiles?)?
    /// What a ref or a tab of the chat's browser is called on its page.
    var naming: (@MainActor (_ chat: OpenChat, _ ref: String) -> String?)?
    /// Says something of a chat in its terminal, which has no place for the app's words: the window's line of notices.
    var says: (@MainActor (String) -> Void)?
    /// What the chat's conversation asks of Keep to This Folder. Nil: nothing is kept.
    var keeping: (@MainActor (_ chat: OpenChat) -> ChatKeeping)?
    /// Whether the chat begins in Don't Ask in This Folder, as its project says.
    var unasked: (@MainActor (_ chat: OpenChat) -> Bool)?
    /// The app has put files of the chat back, or back again (`ChatUndo.moved`).
    var moved: (@MainActor (_ chat: OpenChat) -> Void)?
    /// The person's own name for the chat's conversation, and that its harness goes on with it under another name of its own
    /// (see ChatLabels.swift).
    var called: (@MainActor (_ chat: OpenChat) -> String?)?
    var movedOn: (@MainActor (_ chat: OpenChat, _ from: String, _ to: String) -> Void)?
    /// The Chat view could not follow the chat's harness, for the app to remember (see `HarnessUnread`).
    var lost: (@MainActor (_ chat: OpenChat, ChatUnread.Loss) -> Void)?
}

/// How a run in Chat mode is doing, in the terms a chat in its terminal uses (see `ChatActivity`), so that its row, the
/// menu bar, the Dock's number, notifications and Notice Stuck Chats follow it as they follow a terminal. Waiting for an
/// approval or an answer is waiting for the person. A turn that ends says how, once: done, stopped, or interrupted.
struct ChatRunState: Equatable, Sendable {
    /// What was said last.
    private(set) var activity: ChatActivity?
    /// The turn that was last seen at work and has not been said to end yet.
    private var watched: String?

    /// What the transcript says now, when that is new: the activity, and for a turn that stopped why it did.
    mutating func next(_ transcript: ChatTranscript) -> (activity: ChatActivity, reason: String?)? {
        var next: ChatActivity?, reason: String?
        switch transcript.session.status {
        case .starting, .ended:
            return nil
        case .working, .retrying:
            watched = transcript.openTurn?.id
            next = .working
        case .waitingApproval:
            watched = transcript.openTurn?.id
            next = .waiting(ChatActivity.call(kind: "permission", message: transcript.pendingApproval?.approval.summary))
        case .waitingQuestion:
            watched = transcript.openTurn?.id
            let part = transcript.pendingQuestion?.question.parts.first
            next = .waiting(ChatActivity.call(kind: "question", message: part?.text ?? part?.header))
        case .idle:
            if let turn = transcript.turns.last, turn.id == watched, let stop = turn.stop {
                watched = nil
                (next, reason) = Self.ending(stop)
            } else if activity == nil || watched != nil {
                // The turn that was at work went with its conversation, as /clear's own does: nobody says how it ended.
                watched = nil
                next = .idle
            }
        }
        guard let next, next != activity else { return nil }
        activity = next
        return (next, reason)
    }

    /// How a turn's stop is said: a finished reply is done, the person's stop leaves the chat idle, and the rest stopped
    /// it, with the reason the row and the notification give: the words of its card in the conversation, where the app has
    /// words of its own for it.
    static func ending(_ stop: ChatTurn.Stop) -> (ChatActivity, String?) {
        switch stop {
        case .endTurn: (.done, nil)
        case .cancelled: (.idle, nil)
        case .maxTokens: (.failed, ChatProblem.cut.title(""))
        case .refusal: (.failed, ChatProblem.refused.title(""))
        case .error(let words):
            (.failed, words.map { said in
                if case .tooLarge? = ChatProblem.of(stop) { return ChatProblem.tooLarge(said).title("") }
                return TurnError.describe(said) ?? TerminalText.plain(said, limit: TurnError.limit)
            })
        }
    }
}
