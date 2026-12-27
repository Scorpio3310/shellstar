import Foundation

/// A reply that a model is writing at this moment, as the engine says: for how long so far, and how many tokens it has.
struct EngineReply: Equatable, Sendable {
    /// Nil where the engine does not say.
    var seconds: Double?
    var tokens: Int?
}

/// What a chat may be going in circles with, as the bar over its terminal, its row and its notification say it.
struct StuckFinding: Equatable, Sendable {
    /// In the order the bar takes them when several are found at once.
    enum Kind: Int, Comparable, Sendable {
        /// The same call ended in the same failure again and again.
        case failing
        /// Edits to one file failed again and again.
        case editing
        /// The same click in the browser beside the chat, or the same key, of which nothing was seen, again and again.
        case clicking
        /// The same call, with the same input, that comes to the same again and again.
        case repeating
        /// One reply of the model has run for minutes without a tool call.
        case writing

        static func < (a: Kind, b: Kind) -> Bool { a.rawValue < b.rawValue }
    }
    var kind: Kind
    /// How many times, or for a reply, for how many minutes.
    var count: Int
    /// The tool's name, for a reply the model's, and for a click what was clicked, or the key.
    var name: String
    /// A command's first words (see `HookStep`).
    var command: String? = nil
    /// The name of the file the edits were for, without its folder.
    var file: String? = nil
    /// For a reply: its tokens so far, where the engine says.
    var tokens: Int? = nil
    /// For a click: it was a key.
    var key = false
    /// What tells this one from the others of the turn: putting the bar away hides this one only.
    var subject: String
}

/// Tells a chat that goes in circles within one turn. A turn starts when the person sends a prompt or types in the chat,
/// and ends when the program has finished, stopped or been interrupted. The watch is fed the fingerprints of the chat's
/// tool calls (see `HookStep`) and what the engine says of the replies the chat's model writes. It is a plain value:
/// the checks drive it with made-up steps and times.
///
/// - The same call ends in the same failure 3 times.
/// - Edits to one file fail 3 times.
/// - The same call, with the same input, comes to the same 5 times, and nothing new was done in between.
/// - One reply of the chat's model runs for 8 minutes or more, with no tool call of the chat's in that time.
///
/// A later run of the call that works takes back its failures, and its runs count afresh; an edit of the file that
/// works takes back the failed edits. A call that failed since it last worked does not count as a repeat. Nor does one that
/// runs again after something new that may have changed what it comes to: an edit or a command that the turn did not have
/// before, and that worked. So the tests may run after each edit, and the state of the repository be asked for as often as one
/// likes, while an edit and its opposite by turns, or the same two commands, are a circle. Without the call's answer, as in a
/// harness's terminal that does not say it, the same input alone counts.
/// What was found stays while it lasts, and goes once the chat has done three other steps since, or the turn ends. When it
/// comes back the person is not called again. Put away, a finding stays
/// away for the rest of the turn; another one can still show.
struct StuckWatch: Sendable {
    static let failures = 3, repeats = 5, edits = 3
    /// So many other steps, and the chat has moved on. Those that go round together are fewer.
    static let past = 3
    static let longReply: TimeInterval = 8 * 60
    /// The engine and the app have clocks of their own, and a report takes a moment to arrive: a reply that seems to have
    /// begun this long before the chat's last tool call ended may have begun after it.
    static let leeway: TimeInterval = 15

    private struct Call: Sendable {
        var name: String
        var command: String?
        var file: String?
    }
    private var calls: [String: Call] = [:]
    /// How many times each call came to the same since something new was done, and what it came to.
    private var runs: [String: Int] = [:]
    private var answers: [String: String] = [:]
    /// How many other steps have ended since each call last did, and since each file's last edit.
    private var since: [String: Int] = [:]
    /// How many times each call ended in each failure since it last worked, by the call and the error.
    private var failures: [String: Int] = [:]
    /// The calls that failed since they last worked. Their failures say what they repeat.
    private var failing: Set<String> = []
    /// How many edits of each file failed since one last worked, and the files' names.
    private var edits: [String: Int] = [:]
    private var names: [String: String] = [:]
    private var reply: StuckFinding?
    private var click: StuckFinding?
    /// The findings of the turn, in the order they came.
    private var order: [String] = []
    private var dismissed: Set<String> = []
    private var told: Set<String> = []
    /// When the turn began or the chat's last tool call ended. A reply that began before then is not one without a tool call.
    private(set) var quiet: Date
    /// What the bar shows: the first finding of the turn that is still there and was not put away. The same one stays
    /// while it lasts, with its count brought up to date.
    private(set) var shown: StuckFinding?

    init(at time: Date = Date()) { quiet = time }

    /// A new turn: nothing counts from before it.
    mutating func begin(at time: Date) { self = StuckWatch(at: time) }

    /// A tool call ended.
    mutating func record(_ step: HookStep, at time: Date) {
        quiet = time
        reply = nil
        if calls[step.call] == nil, step.changes == true, step.failed != true { runs = [:] }
        calls[step.call] = Call(name: step.name, command: step.command, file: step.file)
        for key in since.keys where key != step.call && key != step.file { since[key, default: 0] += 1 }
        since[step.call] = 0
        if let file = step.file { since[file] = 0 }
        // Another answer than the last time: it got somewhere, as a page further on or a job that comes along.
        if let answer = step.answer {
            if let last = answers[step.call], last != answer { runs[step.call] = 0 }
            answers[step.call] = answer
        }
        // The browser counts its clicks itself, by what was seen of them (`stand`).
        if step.clicks != true { runs[step.call, default: 0] += 1 }
        if let file = step.file, let name = step.fileName { names[file] = name }
        switch step.failed {
        case true?:
            failing.insert(step.call)
            if let file = step.file { edits[file, default: 0] += 1 } else { failures[step.call + "|" + (step.error ?? ""), default: 0] += 1 }
        case false?:
            // A call that works after it failed has got somewhere: its runs count afresh.
            if failing.remove(step.call) != nil { runs[step.call] = 1 }
            failures = failures.filter { !$0.key.hasPrefix(step.call + "|") }
            if let file = step.file { edits[file] = nil }
        case nil:
            break
        }
        update()
    }

    /// The browser's own count of the same click or key, with nothing seen of it (`BrowserHub.Still`). Nil once the agent did
    /// something else there.
    mutating func stand(_ step: (name: String, times: Int, key: Bool)?) {
        click = step.flatMap { $0.times >= Self.repeats ? StuckFinding(kind: .clicking, count: $0.times, name: $0.name, key: $0.key, subject: "clicking " + $0.name) : nil }
        update()
    }

    /// What the engine says of the replies the chat's model is writing at `time`. Nil or none: it writes none, and a
    /// long reply that was found is over. A reply of a length the engine does not say has run since the chat's last
    /// tool call, as far as can be told.
    mutating func sample(_ replies: [EngineReply]?, model: String, at time: Date) {
        defer { update() }
        let since = time.timeIntervalSince(quiet)
        let longest = (replies ?? []).map { EngineReply(seconds: $0.seconds ?? since, tokens: $0.tokens) }
            .filter { ($0.seconds ?? 0) <= since + Self.leeway }
            .max { ($0.seconds ?? 0) < ($1.seconds ?? 0) }
        guard let longest, let seconds = longest.seconds, seconds >= Self.longReply else { reply = nil; return }
        reply = StuckFinding(kind: .writing, count: Int(seconds / 60), name: model, tokens: longest.tokens, subject: "writing")
    }

    /// The person put the bar away: what it showed stays away for the rest of the turn.
    mutating func dismiss() {
        if let shown { dismissed.insert(shown.subject) }
        update()
    }

    /// Whether the person is yet to be told of this finding in this turn. Asking counts as telling.
    mutating func tell(_ finding: StuckFinding) -> Bool { told.insert(finding.subject).inserted }

    private mutating func update() {
        var found: [StuckFinding] = []
        func lasts(_ key: String) -> Bool { since[key] ?? 0 < Self.past }
        for (key, count) in failures where count >= Self.failures {
            let call = String(key.prefix { $0 != "|" }), about = calls[call]
            guard lasts(call) else { continue }
            found.append(StuckFinding(kind: .failing, count: count, name: about?.name ?? "", command: about?.command, subject: "failing " + key))
        }
        var edited: Set<String> = []
        for (file, count) in edits where count >= Self.edits && lasts(file) {
            edited.insert(file)
            let name = calls.values.first { $0.file == file }?.name ?? ""
            found.append(StuckFinding(kind: .editing, count: count, name: name, file: names[file], subject: "editing " + file))
        }
        // A call that fails is told by its failures, and an edit of a file whose edits fail by those.
        for (call, count) in runs where count >= Self.repeats && !failing.contains(call) && lasts(call) {
            let about = calls[call]
            if let file = about?.file, edited.contains(file) { continue }
            found.append(StuckFinding(kind: .repeating, count: count, name: about?.name ?? "", command: about?.command, subject: "repeating " + call))
        }
        if let click { found.append(click) }
        if let reply { found.append(reply) }
        found.sort { ($0.kind, $0.subject) < ($1.kind, $1.subject) }
        for finding in found where !order.contains(finding.subject) { order.append(finding.subject) }
        let open = found.filter { !dismissed.contains($0.subject) }
        if let shown, let same = open.first(where: { $0.subject == shown.subject }) {
            self.shown = same
            return
        }
        shown = order.lazy.compactMap { subject in open.first { $0.subject == subject } }.first
    }
}

/// What the bar, the row, the notification and the question for the model say of a finding. Only a command's first
/// words, a tool's name and a file's name: nothing else of what a call was given is known to the app.
enum StuckWords {
    /// The mark of a chat that may be going in circles, in the bar, the sidebar and the menu bar.
    static let symbol = "arrow.triangle.2.circlepath.circle.fill"

    /// What Interrupt does. In its own terminal Codex leaves a command that has started running, and says how to end it.
    static func interrupt(_ harness: String, _ name: String, terminal: Bool) -> String {
        (terminal ? "Presses Escape in the chat, which stops \(name)'s turn." : "Stops \(name)'s turn.") + " \(name) goes on running."
            + (terminal && harness == "codex" ? " A command that has started goes on as a background terminal: /stop ends it, and with it the servers that Codex runs there." : "")
    }

    /// "Clicked “Place Order”", "Pressed Enter", and "Clicked the same place" where it has no name.
    private static func pressed(_ finding: StuckFinding) -> String {
        finding.key ? "Pressed \(finding.name)" : finding.name.isEmpty ? "Clicked the same place" : "Clicked “\(ChatMarks.shown(TerminalText.plain(finding.name, limit: 40)))”"
    }
    /// What happened, over the bar: "Claude Code ran the same failing command 5 times".
    static func title(_ finding: StuckFinding, harness: String) -> String {
        let times = "\(finding.count) times"
        switch finding.kind {
        case .failing:
            return finding.command != nil ? "\(harness) ran the same failing command \(times)"
                : "\(harness) ran the same failing \(finding.name) step \(times)"
        case .editing: return "\(harness)'s edits to \(finding.file ?? "one file") failed \(times)"
        case .clicking: return "\(pressed(finding)) \(times), and nothing changes"
        case .repeating: return "\(harness) repeated the same step \(times)"
        case .writing: return "\(model(finding.name)) has written one reply for \(minutes(finding.count))"
        }
    }
    /// Under it: what it was, and what it may mean. `code` comes first, in the font of code.
    static func detail(_ finding: StuckFinding) -> (code: String?, rest: String) {
        let circles = " The model may be going in circles."
        switch finding.kind {
        case .failing:
            if let command = finding.command { return (command, " fails with the same error each time." + circles) }
            return (nil, "It fails with the same error each time." + circles)
        case .editing: return (nil, "Each try to change the file ended in an error." + circles)
        case .clicking: return (nil, String(circles.dropFirst()))
        case .repeating:
            if let command = finding.command { return (command, " ran with the same input each time." + circles) }
            return (nil, "The same \(finding.name) call, with the same input each time." + circles)
        case .writing:
            let tokens = finding.tokens.map { tokenCount($0) + " without a tool call." } ?? "No tool call in all that time."
            return (nil, tokens + " It may be reasoning in circles.")
        }
    }
    /// The row's second line, which has little room: "Same error 5×". The bar over the chat has the whole sentence.
    static func line(_ finding: StuckFinding) -> String {
        switch finding.kind {
        case .failing: "Same error \(finding.count)×"
        case .editing: "Edits failed \(finding.count)×"
        case .clicking: "Same \(finding.key ? "key" : "click") \(finding.count)×"
        case .repeating: "Same step \(finding.count)×"
        case .writing: "One reply for \(finding.count) min"
        }
    }
    /// The notification's text, under "Claude Code may be stuck".
    static func notice(_ finding: StuckFinding) -> String {
        let times = "\(finding.count) times"
        switch finding.kind {
        case .failing:
            return finding.command.map { "The same failing command \(times): \($0)" } ?? "The same failing \(finding.name) step \(times)"
        case .editing: return "Edits to \(finding.file ?? "one file") failed \(times)"
        case .clicking: return "\(pressed(finding)) \(times), and nothing changes"
        case .repeating: return finding.command.map { "The same step \(times): \($0)" } ?? "The same \(finding.name) step \(times)"
        case .writing: return "\(model(finding.name)) has written one reply for \(minutes(finding.count))"
        }
    }
    /// The harnesses whose turn takes a message as it runs (`ChatEngine.steer`), so that nothing has to be stopped to ask.
    static let joins: Set<String> = ["claude", "codex"]
    /// What Interrupt and Ask Why, and in the Chat view Ask Why, sends the model. Nil for a long reply: there is no step to ask about.
    static func question(_ finding: StuckFinding) -> String? {
        let ask = " Stop, tell me what blocks you, and propose another approach before you go on."
        let times = "\(finding.count) times"
        switch finding.kind {
        case .failing:
            let what = finding.command.map { "`\($0)`" } ?? "the same \(finding.name) step"
            return "You ran \(what) \(times) and it failed the same way each time." + ask
        case .editing:
            return "Your edits to \(finding.file.map { "`\($0)`" } ?? "the same file") failed \(times)." + ask
        case .clicking:
            return "You \(pressed(finding).prefix(1).lowercased() + pressed(finding).dropFirst()) \(times) and nothing changed." + ask
        case .repeating:
            let what = finding.command.map { "`\($0)`" } ?? "the same \(finding.name) step"
            return "You ran \(what) \(times) with the same input." + ask
        case .writing:
            return nil
        }
    }

    /// A model by its family's name, without the size and the build: "Qwen3.8" for "Qwen3.8-27B-oQ4e-mtp", as people
    /// say it. A name with no size in it is said whole.
    static func model(_ id: String) -> String {
        let name = id.split(separator: "/").last.map(String.init) ?? id
        let parts = name.split(separator: "-", omittingEmptySubsequences: false)
        guard let size = parts.indices.dropFirst().first(where: { sized(parts[$0]) }) else { return name }
        return parts[..<size].joined(separator: "-")
    }
    /// "27B", "0.6b", "A3B", "135M": a count of parameters.
    private static func sized(_ part: Substring) -> Bool {
        var text = part.lowercased()
        if text.hasPrefix("a") { text.removeFirst() }
        guard let last = text.last, "bm".contains(last) else { return false }
        let number = text.dropLast()
        return !number.isEmpty && number.allSatisfy { $0.isNumber || $0 == "." } && number.first?.isNumber == true
    }
    static func tokenCount(_ count: Int) -> String {
        count < 1000 ? "\(count) tokens" : "\(count / 1000)K tokens"
    }
    static func minutes(_ count: Int) -> String { count == 1 ? "1 minute" : "\(count) minutes" }
}

/// How the buttons of the bar stop a harness's turn: with its own key for that, which leaves the program running.
/// Never Control-C, which ends some of them when the turn has just ended.
enum StuckKeys {
    /// How many presses of Escape stop a turn. OpenCode and Copilot CLI ask for a second press within a moment. Nil where
    /// no key does it safely: Hermes Agent and Goose stop a turn only with Control-C, which ends them at their prompt.
    static func escapes(_ tool: String) -> Int? {
        switch tool {
        case "claude", "codex", "pi", "omp", "qwen", "vibe", "openclaw": 1
        case "opencode", "copilot": 2
        default: nil
        }
    }
    /// Whether the harness says that its turn is over once the key stopped it, through the terminal or its hooks, so
    /// that a question can wait until it takes one. Copilot CLI says nothing of a turn that was stopped.
    static func answers(_ tool: String) -> Bool {
        ["claude", "codex", "pi", "omp", "qwen", "opencode"].contains(tool)
    }
    /// Escape, as the keyboard gives it: to a program that asked the terminal to tell its keys apart (the kitty keyboard
    /// protocol), as a key of its own.
    static func escape(enhanced: Bool) -> [UInt8] { enhanced ? Array("\u{1B}[27u".utf8) : [0x1B] }
    /// Return, as the keyboard gives it: as a key of its own only to a program that asked for every key that way.
    static func enter(allKeys: Bool) -> [UInt8] { allKeys ? Array("\u{1B}[13u".utf8) : [0x0D] }
}
