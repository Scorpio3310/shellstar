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
        /// The same with a wait before each time: it looks whether something is done.
        case looking
        /// One reply of the model has run for minutes without a tool call.
        case writing

        static func < (a: Kind, b: Kind) -> Bool { a.rawValue < b.rawValue }
    }
    var kind: Kind
    /// How many times, or for a reply, for how many minutes.
    var count: Int
    /// Of failures: how many of them came since something new was done, as a file changed. Nil: all of them.
    var since: Int? = nil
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

extension StuckFinding {
    /// Whether a task of Run Later ends for it, where nobody is there to go on. A failing test that is tried again after each change
    /// is ordinary work of a small model, up to the fifth time. One long reply is no circle, as a slow model may write for long, nor is
    /// waiting for a build: the task's time ends those.
    var ends: Bool {
        switch kind {
        case .writing, .looking: false
        case .failing: (since ?? count) >= StuckWatch.failures || count >= StuckWatch.tries
        case .editing, .clicking, .repeating: true
        }
    }
}

/// Tells a chat that goes in circles within one turn. A turn starts when the person sends a prompt or types in the chat,
/// and ends when the program has finished, stopped or been interrupted. The watch is fed the fingerprints of the chat's
/// tool calls (see `HookStep`) and what the engine says of the replies the chat's model writes. It is a plain value:
/// the checks drive it with made-up steps and times.
///
/// - The same call ends in the same failure 3 times.
/// - Edits to one file fail 3 times.
/// - The same call, with the same input, comes to the same 5 times, and nothing new was done in between.
/// - The same with a wait before each, as one looks whether a build is done, 10 times.
/// - One reply of the chat's model runs for 8 minutes or more, with no tool call of the chat's in that time.
///
/// Each agent is counted by itself, and the chat's own steps too: five that look at the same folder once are no circle. Nor are
/// calls that ran side by side, as five agents that are set to the same work at once, or those of which nobody says whose they are.
///
/// A later run of the call that works takes back its failures, and its runs count afresh; an edit of the file that
/// works takes back the failed edits. A call that failed since it last worked does not count as a repeat. Nor does one that
/// runs again after something new that may have changed what it comes to: an edit or a command that its agent had not done
/// before in the turn, and that worked. So the tests may run after each edit, and the state of the repository be asked for as often
/// as one likes, while an edit and its opposite by turns, or the same eight commands, are a circle, and one. Nor does one that comes
/// again while its agent reads its way through a project, more than eight things it had not looked at before. Without the call's
/// answer, as in a harness's terminal that does not say it, the same input alone counts.
/// What was found stays while it lasts, and goes once its agent has done three steps since that are not of the circle, or the turn
/// ends. When it comes back the person is not called again. Put away, a finding stays
/// away for the rest of the turn; another one can still show.
struct StuckWatch: Sendable {
    static let failures = 3, repeats = 5, edits = 3
    /// So many of the same failure end a task of Run Later though something new was done between them (`StuckFinding.ends`).
    static let tries = 5
    /// So many looks with a wait before each.
    static let looks = 10
    /// A circle has so many steps at the most. More that its agent had never done before, and it gets on, though none of them changes anything.
    static let longest = 8
    /// So many other steps, and the chat has moved on.
    static let past = 3
    static let longReply: TimeInterval = 8 * 60
    /// The engine and the app have clocks of their own, and a report takes a moment to arrive: a reply that seems to have
    /// begun this long before the chat's last tool call ended may have begun after it.
    static let leeway: TimeInterval = 15

    private struct Call: Sendable {
        var name: String
        var command: String?
        var file: String?
        var waits: Bool
        /// The how manieth call of its agent it was.
        var place: Int
    }
    /// What one agent did in the turn.
    private struct Track: Sendable {
        var calls: [String: Call] = [:]
        /// How many times each call came to the same since something new was done, how many of those without a wait before it, and what
        /// it came to.
        var runs: [String: Int] = [:]
        var hasty: [String: Int] = [:]
        var answers: [String: String] = [:]
        /// How many calls it had never made before came since the runs began to count.
        var unseen = 0
        /// The calls after whose last run it waited.
        var rested: Set<String> = []
        /// How many times each call ended in each failure since it last worked, by the call and the error. Not one it waited for.
        var failures: [String: Int] = [:]
        /// The same since something new was done.
        var fresh: [String: Int] = [:]
        /// The calls that failed since they last worked. Their failures say what they repeat.
        var failing: Set<String> = []
        /// How many edits of each file failed since one last worked, and the files' names.
        var edits: [String: Int] = [:]
        var names: [String: String] = [:]
        /// The call that a circle was told by, for each of its steps.
        var led: [String: String] = [:]
        /// How many steps it has done since the last that is of a circle, and how many the others have since its own last.
        var strange = 0, idle = 0

        /// Something new was done: what a call comes to may be another thing now.
        mutating func renew() { (runs, hasty, fresh, unseen) = ([:], [:], [:], 0) }
        /// Whether a step is of a circle, or comes near to it. A look after a wait comes near to one only by the longer count.
        func circles(_ call: String, _ file: String?) -> Bool {
            hasty[call] ?? 0 >= StuckWatch.repeats - 1 && !failing.contains(call) || runs[call] ?? 0 >= StuckWatch.looks - 1
                || failures.contains { $0.key.hasPrefix(call + "|") && $0.value >= StuckWatch.failures - 1 }
                || file.map { edits[$0] ?? 0 >= StuckWatch.edits - 1 } ?? false
        }
        /// One of the calls of a circle, for all of them: the same as long as it goes on.
        mutating func leader(_ circle: [String]) -> String? {
            guard let first = circle.min(by: { (calls[$0]?.waits == true ? 1 : 0, -(runs[$0] ?? 0), calls[$0]?.place ?? 0) < (calls[$1]?.waits == true ? 1 : 0, -(runs[$1] ?? 0), calls[$1]?.place ?? 0) })
            else { return nil }
            let lead = circle.lazy.compactMap { [led] in led[$0] }.first { circle.contains($0) } ?? first
            let mark = led[lead] ?? lead
            for call in runs.keys where circles(call, nil) { led[call] = led[call] ?? mark }
            return lead
        }
    }
    /// By the agent: the chat's own steps have none.
    private var tracks: [String: Track] = [:]
    /// The calls that are nobody's.
    private var loose: Set<String> = []
    private var reply: StuckFinding?
    private var click: StuckFinding?
    /// The agent whose click it was, and how many other steps it and the rest have done since.
    private var clicker = "", away = 0, others = 0
    /// The findings of the turn, in the order they came.
    private var order: [String] = []
    private var dismissed: Set<String> = []
    private var told: Set<String> = []
    /// When the turn began or the chat's last tool call ended. A reply that began before then is not one without a tool call.
    private(set) var quiet: Date
    /// What the bar shows: the first finding of the turn that is still there and was not put away. The same one stays
    /// while it lasts, with its count brought up to date.
    private(set) var shown: StuckFinding?
    /// What a task of Run Later ends for. It may stand behind what is shown.
    private(set) var ending: StuckFinding?

    init(at time: Date = Date()) { quiet = time }

    /// A new turn: nothing counts from before it.
    mutating func begin(at time: Date) { self = StuckWatch(at: time) }

    /// A tool call ended.
    mutating func record(_ step: HookStep, at time: Date) {
        quiet = time
        reply = nil
        if step.loose == true {
            let fresh = loose.insert(step.call).inserted && step.changes == true
            for other in tracks.keys { tracks[other]?.idle += 1; if fresh { tracks[other]?.renew() } }
            others += 1
            return update()
        }
        let who = step.agent ?? ""
        if step.clicks == true { (clicker, away, others) = (who, 0, 0) } else if who == clicker { away += 1 } else { others += 1 }
        var track = tracks[who] ?? Track()
        for other in tracks.keys where other != who { tracks[other]?.idle += 1 }
        let known = track.calls[step.call]
        if known == nil, step.changes == true, step.failed != true {
            for other in tracks.keys { tracks[other]?.renew() }
            track.renew()
        } else if known == nil, step.failed != true {
            track.unseen += 1
            if track.unseen > Self.longest { (track.runs, track.hasty, track.unseen) = ([:], [:], 0) }
        }
        track.calls[step.call] = Call(name: step.name, command: step.command, file: step.file, waits: step.waits == true, place: known?.place ?? track.calls.count)
        // Another answer than the last time: it got somewhere, as a page further on or a job that comes along.
        if let answer = step.answer {
            if let last = track.answers[step.call], last != answer { (track.runs[step.call], track.hasty[step.call]) = (0, 0) }
            track.answers[step.call] = answer
        }
        let rested = track.rested.remove(step.call) != nil, waited = step.waits == true || rested, beside = step.beside == true && known != nil
        // The browser counts its clicks itself, by what was seen of them (`stand`).
        if step.clicks != true, !beside {
            track.runs[step.call, default: 0] += 1
            if !waited { track.hasty[step.call, default: 0] += 1 }
        }
        if step.waits == true { track.rested.formUnion(track.calls.keys) }
        if let file = step.file, let name = step.fileName { track.names[file] = name }
        switch step.failed {
        // Several edits of one file in one message, that are all refused, are one try.
        case true? where step.beside == true:
            track.failing.insert(step.call)
        case true?:
            track.failing.insert(step.call)
            if let file = step.file {
                track.edits[file, default: 0] += 1
            } else if !waited {
                let failure = step.call + "|" + (step.error ?? "")
                track.failures[failure, default: 0] += 1
                track.fresh[failure, default: 0] += 1
            }
        case false?:
            // A call that works after it failed has got somewhere: its runs count afresh.
            if track.failing.remove(step.call) != nil { (track.runs[step.call], track.hasty[step.call]) = (1, waited ? 0 : 1) }
            track.failures = track.failures.filter { !$0.key.hasPrefix(step.call + "|") }
            track.fresh = track.fresh.filter { !$0.key.hasPrefix(step.call + "|") }
            if let file = step.file { track.edits[file] = nil }
        case nil:
            break
        }
        track.idle = 0
        track.strange = track.circles(step.call, step.file) ? 0 : track.strange + 1
        tracks[who] = track
        update()
    }

    /// The browser's own count of the same click or key, with nothing seen of it (`BrowserHub.Still`). Nil once the agent did
    /// something else there. What it does elsewhere the browser doesn't see: after three such steps this goes too, until it clicks again.
    mutating func stand(_ step: (name: String, times: Int, key: Bool)?) {
        (away, others) = (0, 0)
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

    /// What one agent goes in circles with.
    private mutating func found(_ who: String) -> [StuckFinding] {
        guard var track = tracks[who], track.strange < Self.past, track.idle < Self.past * tracks.count else { return [] }
        defer { tracks[who] = track }
        var found: [StuckFinding] = []
        for (key, count) in track.failures where count >= Self.failures {
            let about = track.calls[String(key.prefix { $0 != "|" })]
            found.append(StuckFinding(kind: .failing, count: count, since: track.fresh[key] == count ? nil : track.fresh[key] ?? 0, name: about?.name ?? "", command: about?.command,
                                      subject: "failing " + who + key))
        }
        var edited: Set<String> = []
        for (file, count) in track.edits where count >= Self.edits {
            edited.insert(file)
            let name = track.calls.values.first { $0.file == file }?.name ?? ""
            found.append(StuckFinding(kind: .editing, count: count, name: name, file: track.names[file], subject: "editing " + who + file))
        }
        // A call that fails is told by its failures, and an edit of a file whose edits fail by those.
        func open(_ call: String) -> Bool { track.calls[call]?.file.map { !edited.contains($0) } ?? true }
        let circle = track.hasty.keys.filter { track.hasty[$0] ?? 0 >= Self.repeats && !track.failing.contains($0) && open($0) }
        // Of a wait and a look by turns it is told by the look.
        let looked = track.runs.contains { $0.value >= Self.looks - 1 && track.calls[$0.key]?.waits == false }
        let waits = track.runs.keys.filter { track.runs[$0] ?? 0 >= Self.looks && track.hasty[$0] ?? 0 < Self.repeats && open($0) && (!looked || track.calls[$0]?.waits == false) }
        for (kind, calls) in [(StuckFinding.Kind.repeating, circle), (.looking, waits)] {
            guard let call = track.leader(calls), let about = track.calls[call] else { continue }
            found.append(StuckFinding(kind: kind, count: track.runs[call] ?? 0, name: about.name, command: about.command, subject: "\(kind) " + who + (track.led[call] ?? call)))
        }
        return found
    }

    private mutating func update() {
        var found = tracks.keys.sorted().flatMap { self.found($0) }
        if let click, away < Self.past, others < Self.past * max(1, tracks.count) { found.append(click) }
        if let reply { found.append(reply) }
        found.sort { ($0.kind, $0.subject) < ($1.kind, $1.subject) }
        for finding in found where !order.contains(finding.subject) { order.append(finding.subject) }
        let open = found.filter { !dismissed.contains($0.subject) }
        ending = open.first(where: \.ends)
        if let shown, let same = open.first(where: { $0.subject == shown.subject }) {
            self.shown = same
            return
        }
        shown = order.lazy.compactMap { subject in open.first { $0.subject == subject } }.first
    }
}

/// Which calls of a turn began before the same one had ended.
struct StepOrder: Sendable {
    /// How many calls had ended when each began, and when the same one ended last.
    private var began: [String: Int] = [:], last: [String: Int] = [:]
    private var ended = 0, over: Set<String> = []

    /// Whether the call has ended before.
    mutating func again(_ id: String) -> Bool { !over.insert(id).inserted }
    mutating func begins(_ id: String) { if began[id] == nil { began[id] = ended } }
    /// Whether the call ran side by side with the one before it that is the same. `print`: what makes two the same.
    mutating func ends(_ id: String, as print: String) -> Bool {
        ended += 1
        defer { last[print] = ended }
        guard let began = began.removeValue(forKey: id), let last = last[print] else { return false }
        return began < last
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
        case .looking: return "\(harness) looked \(times), and nothing changed"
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
        case .looking:
            let waits = " It may wait for something that doesn't come."
            if let command = finding.command { return (command, " said the same each time, after a wait." + waits) }
            return (nil, "The same \(finding.name) call said the same each time, after a wait." + waits)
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
        case .looking: "Looked \(finding.count)×"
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
        case .looking: return "Looked \(times), and nothing changed" + (finding.command.map { ": " + $0 } ?? "")
        case .writing: return "\(model(finding.name)) has written one reply for \(minutes(finding.count))"
        }
    }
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
        case .looking:
            let what = finding.command.map { "`\($0)`" } ?? "the same \(finding.name) step"
            return "You looked with \(what) \(times) and nothing changed." + ask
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
