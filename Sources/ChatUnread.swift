import Foundation

// A harness updates itself, and a new version may say things this app does not know. Single messages the app passes over
// change nothing on screen. When so much is unknown that the Chat view no longer shows what the harness does, the chat
// says so and offers its terminal (`ChatUnfollowed`). Each engine says the names of what it does not know
// (`ChatEvent.unread`), and refuses a request it does not know: it is never left waiting, and never allowed.

/// What a harness said that the app does not know, by name alone, with how often it came: never a message's text, a path
/// or a key, since the person can copy it into a report (`ChatUnfollowed.details`).
struct ChatUnread: Equatable, Sendable {
    /// What the name is of, in the words of the details.
    enum Kind: String, Sendable {
        case message = "message type"
        case content = "content type"
        case request = "request"
        case choice = "kind of choice"
        case version = "protocol version"
    }
    struct Name: Hashable, Sendable {
        let kind: Kind
        let name: String
        init(_ kind: Kind, _ name: String) {
            self.kind = kind
            self.name = ChatUnread.plain(name) ? name : ChatUnread.leftOut
        }
        /// The version of its protocol, a number, that the harness answered with.
        init(version: Int) {
            kind = .version
            name = String(version)
        }
        var words: String { name == ChatUnread.leftOut ? "\(kind.rawValue) with a name left out" : "\(kind.rawValue) `\(name)`" }
    }
    /// What stands for a name that may be more than a name.
    static let leftOut = ""
    /// No more names than this are kept apart: a harness that puts an id into each is counted, and not listed.
    static let most = 24

    private(set) var counts: [Name: Int] = [:]
    /// Messages whose names came after the most that are kept.
    private(set) var others = 0
    var isEmpty: Bool { counts.isEmpty && others == 0 }
    var names: Set<Name> { Set(counts.keys) }

    mutating func note(_ name: Name) {
        if counts[name] != nil || counts.count < Self.most { counts[name, default: 0] += 1 } else { others += 1 }
    }

    /// The names with how often each came, the most frequent first: "message type `turn/finished2`, 14 times".
    var lines: [String] {
        func times(_ count: Int) -> String { count == 1 ? "once" : "\(count) times" }
        return counts.sorted { ($1.value, $0.key.words) < ($0.value, $1.key.words) }.map { "\($0.key.words), \(times($0.value))" }
            + (others == 0 ? [] : ["others, \(times(others))"])
    }

    /// Whether `text` is a name as protocols have them: `turn/finished2`, `session/update`, `agent_message_chunk`,
    /// `$/cancel_request`. The harness wrote it, and one that is wrong about its own fields may have put anything there:
    /// what has a space, begins as a path does, is long, or looks like an id or a key is no name.
    static func plain(_ text: String) -> Bool {
        guard (1 ... 64).contains(text.utf8.count) else { return false }
        let bare = text.hasPrefix("$/") ? text.dropFirst(2) : text[...]
        guard let first = bare.unicodeScalars.first, letter(first) || first == "_", !ChatSecrets.held(in: text) else { return false }
        let words = bare.split(omittingEmptySubsequences: false) { "/.:-_".contains($0) }
        return words.count <= 9 && words.enumerated().allSatisfy { index, word in
            // A name may begin with the underscore of a harness's own additions, `_qwencode/end_turn`.
            if word.isEmpty { return index == 0 && first == "_" }
            return word.count <= 32 && word.unicodeScalars.allSatisfy { letter($0) || digit($0) } && word.unicodeScalars.count(where: digit) <= 3
        }
    }
    private static func letter(_ scalar: Unicode.Scalar) -> Bool { ("a" ... "z").contains(scalar) || ("A" ... "Z").contains(scalar) }
    private static func digit(_ scalar: Unicode.Scalar) -> Bool { ("0" ... "9").contains(scalar) }

    /// Whether an error by this JSON-RPC code is about the request itself, which the harness does not take in this form: not
    /// JSON-RPC, no such method, or other parameters. Any other says what went wrong in the harness's own words.
    static func refused(_ code: Int) -> Bool { [-32700, -32600, -32601, -32602].contains(code) }

    /// How the Chat view lost the harness.
    enum Loss: Equatable, Sendable {
        /// The program refused the app's first request, or answered it in another shape.
        case refused, shape
        /// It runs, and has not answered the first request in time.
        case silent
        /// A turn ended with no words, no tool call and no error, and something unknown came in it.
        case wordless
        /// The reply is over by all the app can tell, something unknown came after it, and nothing says that the turn ended.
        case endless

        /// Which of the cases it was, for the details.
        var words: String {
            switch self {
            case .refused: "it refused the first request"
            case .shape: "it answered the first request in another form"
            case .silent: "it did not answer the first request in time"
            case .wordless: "a turn ended without an answer that the app could read"
            case .endless: "nothing said that the turn had ended"
            }
        }
        /// Whether once is enough to begin the harness's new chats in its terminal. A refusal and another form are the
        /// program's own word. The others have other reasons too, a slow Mac or a model that says nothing: they take two
        /// chats (see `HarnessUnread`).
        var certain: Bool { self == .refused || self == .shape }
        /// Whether the harness may still go on, and the chat with it: the card then goes again.
        var passing: Bool { self == .silent || self == .endless }
    }
}

/// A chat whose harness the Chat view can't follow, for the card and Copy Details.
struct ChatUnfollowed: Equatable, Sendable {
    let loss: ChatUnread.Loss
    var unread = ChatUnread()

    static func title(_ harness: String, version: String?) -> String {
        "The Chat view can’t follow " + (version.map { "\(harness) \($0)" } ?? "this \(harness)")
    }
    /// `begun`: something was said in the conversation, which the harness has in its records.
    static func words(_ harness: String, begun: Bool) -> String {
        "It answered in a way this \(appName) does not know. " + (begun
            ? "The conversation is safe in \(harness)’s own records, and goes on in its terminal."
            : "The chat can begin in \(harness)’s terminal instead.")
    }
    /// What Copy Details copies: the versions, which case it was, and the names of what was not understood.
    static func details(_ unread: ChatUnread, loss: ChatUnread.Loss?, harness: Harness, installed: String?, app: String = version,
                        system: OperatingSystemVersion = ProcessInfo.processInfo.operatingSystemVersion) -> String {
        let checked = HarnessChecked.versions[harness.id].map { ", checked with \(harness.name) \($0)" } ?? ""
        var lines = ["\(appName) \(app)\(checked)",
                     "macOS \(system.majorVersion).\(system.minorVersion)" + (system.patchVersion == 0 ? "" : ".\(system.patchVersion)"),
                     "\(harness.name) \(installed ?? "of an unknown version")"]
        if let loss { lines.append("The Chat view could not follow it: \(loss.words).") }
        lines.append(unread.isEmpty ? "Nothing unknown came." : "Not understood:")
        return (lines + unread.lines.map { "- " + $0 }).joined(separator: "\n")
    }
}

/// Whether the Chat view still follows a harness, judged from the events of a run as they come. One to a run.
struct ChatFollowing: Equatable, Sendable {
    /// Everything unknown of the run.
    private(set) var unread = ChatUnread()
    /// The turns something unknown came in, by their ids, for Copy Details on their replies.
    private(set) var turns: [String: ChatUnread] = [:]
    private var turn: String?
    /// The names that came in a turn that went well: they are no turn's end and no reply.
    private var harmless: Set<ChatUnread.Name> = []
    /// The open turn has something to show for it: words, a tool call, an error.
    private var shown = false
    /// The last thing known of the turn is the model's words, and something unknown came after them.
    private var worded = false, after = false

    /// The turn may have ended in a way the app does not know: the model's words were the last of it, and something came
    /// after them that the app has not seen in a turn that went on.
    var mayBeOver: Bool { turn != nil && worded && after }

    mutating func heard(_ name: ChatUnread.Name) {
        unread.note(name)
        guard let turn else { return }
        turns[turn, default: ChatUnread()].note(name)
        if worded, !harmless.contains(name) { after = true }
    }

    /// Takes an event. A turn that ended with nothing to show for it, and something unknown in it, is a `wordless` one.
    mutating func take(_ event: ChatEvent) -> ChatUnread.Loss? {
        switch event {
        case .turnStarted(let id):
            turn = id
            shown = false
            worded = false
            after = false
        case .turnEnded(let stop, _):
            let names = turn.flatMap { turns[$0]?.names } ?? []
            defer { turn = nil }
            guard stop == .endTurn else { return nil }
            if shown { harmless.formUnion(names) } else if !names.subtracting(harmless).isEmpty { return .wordless }
        case .text(_, let text), .textDelta(_, let text):
            guard !text.isEmpty else { return nil }
            shown = true
            said(words: true)
        case .toolStarted, .toolInput, .toolInputDelta, .toolUpdated, .toolOutputDelta, .toolFinished, .approval, .question, .plan, .compaction, .child,
             .approvalResolved, .questionResolved, .turnDiff:
            shown = true
            said(words: false)
        case .notice(_, let note):
            // A warning may come with every turn, as Codex's of a model it does not know.
            if note.level != .warning { shown = true }
        case .user, .thinking, .thinkingDelta, .thinkingSummaryDelta, .crew, .agent, .work:
            said(words: false)
        case .cleared:
            turns = [:]
        case .session, .ended, .time, .usage, .messageStopped, .commands, .title, .unread, .unfollowed, .unsaid:
            break
        }
        return nil
    }
    /// The turn went on: what was unknown before this was no end of it.
    private mutating func said(words: Bool) {
        if after, let turn, let names = turns[turn]?.names { harmless.formUnion(names) }
        worded = words
        after = false
    }
}
