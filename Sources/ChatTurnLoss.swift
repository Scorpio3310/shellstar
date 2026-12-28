import Foundation

// Why a finished turn was slow, where the app knows it: the engine read the chat again, loaded the model, the harness compacted the
// conversation, or the message waited for another chat. One sentence at the end of the row under the reply, from a minute on. A cause
// is told only from what was measured or counted for this chat's own request. A figure that is missing, a zero that nobody vouched
// for, or a second request in the engine at that moment, which may be anybody's, give none: then the row says nothing. "After the
// effort changed" is what the app saw itself, and never "because": no engine says that the one made the other.

/// What a minute or more of a turn went to, and how it is said.
struct ChatTurnLoss: Equatable, Sendable {
    enum Cause: Equatable, Sendable {
        /// The engine read again what it had read of the chat before.
        case read
        case loaded
        /// Both in one wait, which only their sum describes.
        case loadedAndRead
        case compacted
        /// The message stood in line for this: a chat's name, "the benchmark", "other chats".
        case waited(String)
    }
    /// What changed between the reply before and the request that read the chat again.
    enum Change: Hashable, Sendable {
        case model, effort
        /// The harness started again, by its name.
        case started(String)
    }
    var cause: Cause
    /// As it is said: whole seconds, tens of them where it is `about`, and whole minutes from ten on.
    var seconds: TimeInterval
    /// The time is the wait for the first word, and not the engine's own word.
    var about = false
    var change: Change?
    /// The tokens that were read a second time, and in how many requests.
    var tokens: Int?
    var requests = 1
    /// The engine, for the tooltip.
    var engine = ""

    // MARK: Words

    private var time: String { (about ? "about " : "") + ChatTimes.length(seconds) }
    /// "1 min 48 s went to reading the chat again, after the effort changed".
    var long: String { middle + (change.map { ", " + Self.words($0) } ?? "") }
    /// The same without what changed.
    var middle: String {
        switch cause {
        case .read: time + " went to reading the chat again"
        case .loaded: time + " went to loading the model"
        case .loadedAndRead: time + " went to loading the model and reading the chat again"
        case .compacted: time + " went to compacting the conversation"
        case .waited(let name): "waited \(time) for \(Self.shortened(name)) first"
        }
    }
    var short: String {
        switch cause {
        case .read: "read the chat again"
        case .loaded: "loaded the model"
        case .loadedAndRead: "loaded the model, read the chat again"
        case .compacted: "compacted the conversation"
        case .waited(let name): "waited for \(Self.shortened(name))"
        }
    }
    /// What the tooltip says beside the turn's figures. Nil where the sentence says it all.
    var detail: String? {
        var lines: [String] = []
        switch cause {
        case .read:
            guard let tokens else { break }
            let count = tokens.formatted(.number.locale(Locale(identifier: "en_US")))
            lines.append("The model read \(count) tokens a second time" + (requests > 1 ? ", in \(requests) requests." : "."))
        case .loaded, .loadedAndRead:
            lines.append("The model wasn't in memory when it was asked.")
            if engine == EngineKind.ollama.name { lines.append("How long Ollama keeps a resting model is its own setting, OLLAMA_KEEP_ALIVE.") }
        case .compacted: break
        case .waited: lines.append("The turn's time begins after the wait.")
        }
        if about { lines.append("Timed by the wait for its first word, as \(engine.isEmpty ? "the engine" : engine) doesn't say what it does.") }
        return lines.isEmpty ? nil : lines.joined(separator: " ")
    }
    /// The sentence as it begins a tooltip.
    var sentence: String { long.prefix(1).uppercased() + long.dropFirst() + "." }

    private static func words(_ change: Change) -> String {
        switch change {
        case .model: "after the model changed"
        case .effort: "after the effort changed"
        case .started(let harness): "after \(harness) started again"
        }
    }
    /// The longest a chat's name stands in the row, cut in its middle.
    static let longest = 28
    static func shortened(_ name: String) -> String {
        guard name.count > longest else { return name }
        let kept = longest - 1, front = (kept + 1) / 2
        return name.prefix(front).trimmingCharacters(in: .whitespaces) + "…" + name.suffix(kept - front).trimmingCharacters(in: .whitespaces)
    }

    // MARK: When it is said

    /// The least that is worth a sentence, and what is worth one however long the turn was. Between the two it has to be a tenth of
    /// the turn: 61 seconds explain nothing of forty minutes.
    static let least: TimeInterval = 60
    static let always: TimeInterval = 300
    static func counts(_ seconds: TimeInterval, of turn: TimeInterval) -> Bool {
        seconds >= least && (seconds >= always || seconds * 10 >= turn)
    }
    /// A time as it is said, never more than `most`: the row has the turn's own time beside it.
    static func rounded(_ seconds: TimeInterval, about: Bool, most: TimeInterval) -> TimeInterval {
        func to(_ step: Double, _ rule: FloatingPointRoundingRule) -> TimeInterval { (seconds / step).rounded(rule) * step }
        let near = to(about ? 10 : 1, .toNearestOrAwayFromZero), step = near >= 600 ? 60.0 : about ? 10 : 1, said = to(step, .toNearestOrAwayFromZero)
        return said <= most ? said : to(step, .down)
    }
}
