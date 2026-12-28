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

/// What the app can ask of the engine behind a chat's model.
struct ChatEngineSight: Sendable {
    enum Way: Equatable, Sendable {
        /// The engine says what it does and for how long: oMLX.
        case measured
        /// It says nothing of that: what the harness counts of each request tells whether the chat was read again.
        case counted
    }
    var way: Way
    /// "Ollama", "LM Studio".
    var name: String
    /// The engine and the model on it, for what holds of these two alone.
    var key: String
    /// The model thinks before it answers. Nil where nobody says.
    var thinks: Bool?
}

/// The engines that have said, for a harness and a model, how much of a prompt they held. A zero from one that never said more may
/// stand for no answer at all: Ollama writes 0 where its runner says nothing, and Pi's and Codex's missing count is read as 0.
@MainActor final class ChatCacheWord {
    static let shared = ChatCacheWord()
    private var said: Set<String> = []
    func heard(_ key: String) { said.insert(key) }
    func vouches(_ key: String) -> Bool { said.contains(key) }
}

/// Adds up, over one turn, what its waits for the model went to. It is told what the app hears, with the time, and has no clock and
/// asks nobody.
struct ChatTurnLosses: Sendable {
    /// One wait for the model's first word, and what was seen while it went on.
    struct Wait: Sendable {
        var number: Int
        var began: Date
        /// Where the model runs. Nil for another computer and for a cloud model, of which nothing is said.
        var sight: ChatEngineSight?
        /// When the harness had said that it runs: what it needs for its own start is no reading. Nil until then.
        var from: Date?
        /// How long it was, once the model answered.
        var took: TimeInterval?
        /// What the conversation took before this request, and with it and its answer, by the harness's next count.
        var before: Int?
        var after: Int?
        /// The model and the effort that it was sent with, where another was chosen in this chat.
        var with: [ChatTurnLoss.Change: String?] = [:]
        var changes: [ChatTurnLoss.Change] = []
        /// The seconds of loading that the engine counted.
        var loading: TimeInterval?
        /// The requests that were read alone on the model, by their ids.
        var reads: [String: Read] = [:]
        /// Something else was at work on the engine, or in the way: the length of the wait measures nothing.
        var disturbed = false
        /// The model was not in memory as it was asked, and was there once it had answered.
        var absent = false
        var came = false
        /// What came first of the answer.
        var sign = Sign.words
    }
    /// How an answer began: with a piece of its words or its thinking, or with something whole, whose writing nobody saw.
    enum Sign: Equatable, Sendable { case words, thinking, whole }
    struct Read: Sendable {
        var prompt: Int
        var cached: Int
        var seconds: TimeInterval
        var since: Date
        /// It was being read before this chat asked: it is somebody else's.
        var foreign = false
    }
    private struct Sum: Sendable {
        var seconds: TimeInterval = 0
        /// The waits it is of, whole: what is said is never more than these.
        var room: TimeInterval = 0
        var about = false
        var tokens = 0
        var requests = 0
        var change: ChatTurnLoss.Change?
        var engine = ""
    }
    private enum Kind: CaseIterable { case read, loaded, both, compacted }

    /// Agents of the chat are at work: the engine's list doesn't say whose a request is, and they share the engine with the chat.
    var agents = false { didSet { if agents { disturb() } } }
    /// What the conversation takes, by the harness's last count. Nil where the next request will not begin with it.
    private(set) var conversation: Int?
    /// The model or the effort: what the last request that was answered went with, and what the next one does.
    private struct Setting: Sendable { var was: String?, now: String? }
    private var settings: [ChatTurnLoss.Change: Setting] = [:]
    /// The harness started again since the last request was answered.
    private var restarted: ChatTurnLoss.Change?
    /// The harness has said that it runs.
    private var runs = true

    private(set) var wait: Wait?
    /// The wait before it, until the harness's count of that request is in.
    private(set) var answered: Wait?
    private var number = 0
    private var began: Date?
    private var sums: [Kind: Sum] = [:]
    private var compacting: (since: Date, automatic: Bool)?
    /// The model was not in memory as the message went that begins the next turn. And: the first wait of the turn that runs.
    private var gone = false
    private var opening = 0
    /// The line the chat's message stands in: since when, for whom how long, for whom now, and since when for that one.
    private var line: (since: Date, names: [String: TimeInterval], now: String, from: Date)?
    /// How long the message waited that begins the next turn, and until when; and the one that began this.
    private var stood: (name: String, seconds: TimeInterval, until: Date)?
    private var first: (name: String, seconds: TimeInterval)?

    // MARK: What the person and the app did

    /// The person chose another model or effort, from the next request on.
    mutating func change(_ change: ChatTurnLoss.Change, from old: String?, to new: String?) {
        settings[change, default: Setting(was: old)].now = new
    }
    /// A new run of the harness begins, and goes on with a conversation of this size where there is one.
    mutating func starts(_ harness: String, with context: Int?) {
        if let context, context > 0 { conversation = context }
        if conversation != nil { restarted = .started(harness) }
        runs = false
    }
    /// The harness has said that it runs.
    mutating func started(at now: Date) {
        runs = true
        if wait != nil, wait?.from == nil { wait?.from = now }
    }
    /// The next request does not begin with what the last one had: the conversation was cleared or compacted, or goes on from an
    /// earlier message.
    mutating func forget() {
        conversation = nil
        wait?.before = nil
    }

    /// The message waits for another chat, or for none any more.
    mutating func stands(_ held: ChatHeld?, at now: Date) {
        if var line { line.names[line.now, default: 0] += max(0, now.timeIntervalSince(line.from)); line.from = now; self.line = line }
        guard let held else {
            if let line, let most = line.names.max(by: { ($0.value, $1.key) < ($1.value, $0.key) }) {
                let whole = max(0, now.timeIntervalSince(line.since))
                stood = (most.value * 2 >= whole ? most.key : "other chats", whole, now)
            }
            line = nil
            return
        }
        let name = switch held.ahead {
        case .chats(let name, _): name
        case .benchmark: "the benchmark"
        }
        if line == nil { line = (held.since, [:], name, held.since) } else { line?.now = name }
    }
    /// The message did not go, or what went begins no turn of its own.
    mutating func gaveUp() { (line, stood, gone) = (nil, nil, false) }
    /// A turn that begins later than this after its message's turn in line had come is another one.
    static let late: TimeInterval = 300

    // MARK: The turn

    mutating func begin(at now: Date, on sight: ChatEngineSight?) {
        began = now
        (sums, answered, compacting) = ([:], nil, nil)
        first = nil
        if let stood, now.timeIntervalSince(stood.until) < Self.late { first = (stood.name, stood.seconds) }
        stood = nil
        ask(at: now, on: sight)
        opening = number
        if gone { wait?.absent = true }
        gone = false
    }
    /// The model is asked, and the wait for its first word begins.
    mutating func ask(at now: Date, on sight: ChatEngineSight?) {
        guard began != nil else { return }
        number += 1
        compacting = nil
        // One that was changed and put back is no change.
        let changes = settings.filter { $0.value.was != $0.value.now }.map(\.key) + [restarted].compactMap(\.self)
        wait = Wait(number: number, began: now, sight: sight, from: runs ? now : nil, before: conversation, with: settings.mapValues(\.now), changes: changes, disturbed: agents)
    }
    /// The model answers.
    mutating func answers(at now: Date, with sign: Sign) {
        // Words came where it was to compact: whatever became of that, nobody said how long it took.
        compacting = nil
        guard var wait else { return }
        wait.took = max(0, now.timeIntervalSince(wait.began))
        wait.sign = sign
        // What was counted meanwhile is of the request before, or already of this one: the smaller of the two is what both had.
        if let known = wait.before { wait.before = min(known, conversation ?? known) }
        for (change, sent) in wait.with { settings[change]?.was = sent }
        if let restarted, wait.changes.contains(restarted) { self.restarted = nil }
        (answered, self.wait) = (wait, nil)
    }
    /// The newest count of the conversation.
    mutating func counted(_ context: Int?) {
        if let context, context > 0 { conversation = context; answered?.after = context }
    }
    /// What the harness told of the request that was answered last, before the next one is, or the turn is over. `unseen`: how long the
    /// tokens took that it told and nobody saw come, as where it keeps the thinking to itself. Nil where it tells none.
    @MainActor mutating func settle(_ told: ChatUsage?, unseen: TimeInterval?, by words: ChatCacheWord, harness: String) {
        guard let done = answered else { return }
        answered = nil
        tally(done, told, unseen, words, harness)
    }
    /// The harness compacts the conversation, or has.
    mutating func compacts(_ compaction: ChatCompaction, at now: Date, on sight: ChatEngineSight?) {
        if began != nil {
            if compaction.done {
                if let compacting, compacting.automatic, compaction.automatic { compacted(for: now.timeIntervalSince(compacting.since)) }
                ask(at: now, on: sight)
            } else if compacting == nil {
                compacting = (now, compaction.automatic)
                wait = nil
            }
        }
        forget()
    }
    private mutating func compacted(for seconds: TimeInterval) {
        guard seconds > 0 else { return }
        sums[.compacted, default: Sum(room: .infinity)].seconds += seconds
    }

    // MARK: What is seen while it waits

    /// Something else is at work on the engine, or the harness waits by itself before it asks again.
    mutating func disturb() { wait?.disturbed = true }
    /// A look at the engine's own list.
    mutating func heard(_ activity: EngineTurnActivity, at now: Date) {
        // Of two requests on the model nobody says which is this chat's.
        guard var wait, wait.sight?.way == .measured, activity.requests <= 1, !agents else { return }
        let since = max(0, now.timeIntervalSince(wait.began))
        if let loading = activity.loading?.seconds { wait.loading = max(wait.loading ?? 0, min(loading, since)) }
        if activity.requests == 1, let row = activity.reading, let id = row.id, let cached = row.cached, let prompt = row.prompt,
           // All of it is read but for what the cache held, and not a part that was picked, as SpecPrefill does.
           (cached + row.total) * 50 >= prompt * 49 {
            var read = wait.reads[id] ?? Read(prompt: prompt, cached: cached, seconds: 0, since: now)
            if let elapsed = row.elapsed, elapsed > since + 2 { read.foreign = true }
            read.seconds = max(read.seconds, min(row.elapsed ?? now.timeIntervalSince(read.since), since))
            wait.reads[id] = read
        }
        self.wait = wait
    }
    /// The model was not in memory as the message went that begins the next turn, or has begun it meanwhile.
    mutating func absent() { if began == nil { gone = true } else { absent(in: opening) } }
    mutating func absent(in number: Int) { if wait?.number == number { wait?.absent = true } }
    /// Another message goes.
    mutating func goes() { gone = false }
    /// The model is there, now that it has answered.
    mutating func came(in number: Int) { if answered?.number == number { answered?.came = true } }

    // MARK: What it comes to

    @MainActor private mutating func tally(_ wait: Wait, _ told: ChatUsage?, _ unseen: TimeInterval?, _ words: ChatCacheWord, _ harness: String) {
        guard let sight = wait.sight, let took = wait.took else { return }
        func add(_ kind: Kind, _ seconds: TimeInterval, of whole: TimeInterval, about: Bool, tokens: Int? = nil) {
            var sum = sums[kind] ?? Sum()
            (sum.seconds, sum.room, sum.about, sum.engine) = (sum.seconds + min(seconds, whole), sum.room + whole, about, sight.name)
            if let tokens {
                sum.change = sum.requests == 0 ? Self.first(wait.changes) : nil
                (sum.tokens, sum.requests) = (sum.tokens + tokens, sum.requests + 1)
            }
            sums[kind] = sum
        }
        switch sight.way {
        case .measured:
            let read = Self.read(wait, told), loading = wait.loading ?? 0
            if loading > 0 {
                add(read == nil ? .loaded : .both, loading + (read?.seconds ?? 0), of: took, about: false)
            } else if let read {
                add(.read, read.seconds, of: took, about: false, tokens: read.tokens)
            }
        case .counted:
            let key = harness + "\u{0}" + sight.key
            if let cached = told?.cachedInput, cached > 0 { words.heard(key) }
            guard !wait.disturbed, let from = wait.from, let before = wait.before, before > 0 else { return }
            // The wait for the first word is no measure where the model may have thought or written all the while.
            guard let unseen = unseen ?? (wait.sign == .thinking || wait.sign == .words && sight.thinks == false ? 0 : nil), unseen * 4 <= took else { return }
            let whole = took - max(0, from.timeIntervalSince(wait.began)) - unseen
            guard whole > 0 else { return }
            let held = told?.cachedInput.flatMap { $0 > 0 || words.vouches(key) ? $0 : nil }
            if wait.absent, wait.came {
                // All of the prompt was read, and what is new in it for the first time. Where that is much beside the chat, or nobody says how
                // much it is, the wait has no one name.
                let prompt = told?.input.flatMap { $0 > 0 ? $0 + (told?.cachedInput ?? 0) : nil } ?? wait.after.map { $0 - (told?.output ?? 0) }
                guard let prompt, (prompt - before) * 4 <= before else { return }
                // A model that has just come has nothing of the chat. One that held half of it was there all along.
                if (held ?? 0) * 2 < before { add(.both, whole, of: took, about: true) }
            } else if let held, let new = told?.input, new > 0, case let again = min(before, held + new) - held, again * 2 >= before {
                add(.read, whole * Double(again) / Double(new), of: took, about: true, tokens: again)
            }
        }
    }
    /// What of the wait's one request had been read before, by the engine's own list: the tokens, and their part of its time.
    private static func read(_ wait: Wait, _ told: ChatUsage?) -> (tokens: Int, seconds: TimeInterval)? {
        guard let before = wait.before, before > 0 else { return nil }
        let own = wait.reads.values.filter { read in
            // The harness asks for a title and the like beside the chat. Such a prompt is short, and not the chat.
            guard !read.foreign, read.prompt * 10 >= before * 9 else { return false }
            // Where the harness counts the request itself, it is that one.
            guard let input = told?.input, let cached = told?.cachedInput, case let said = input + cached, said > 0 else { return true }
            return abs(said - read.prompt) * 10 <= read.prompt
        }
        guard own.count == 1, let one = own.first, case let new = one.prompt - one.cached, new > 0,
              case let again = min(before, one.prompt) - one.cached, again * 2 >= before else { return nil }
        return (again, one.seconds * Double(again) / Double(new))
    }
    /// Of two reasons one is said: the model, else the effort, else the new start.
    private static func first(_ changes: [ChatTurnLoss.Change]) -> ChatTurnLoss.Change? {
        changes.contains(.model) ? .model : changes.contains(.effort) ? .effort : changes.first
    }

    /// The turn is over: the one cause that took longest, where that is worth a sentence. `stopped`: by the person.
    @MainActor mutating func finish(at now: Date, stopped: Bool, by words: ChatCacheWord, harness: String) -> ChatTurnLoss? {
        defer { (began, wait, answered, compacting, first, sums) = (nil, nil, nil, nil, nil, [:]) }
        guard let began else { return nil }
        // It ended while it waited: what the engine had said until then stands. The wait alone says nothing.
        if var open = wait, open.sight?.way == .measured {
            open.took = max(0, now.timeIntervalSince(open.began))
            tally(open, nil, nil, words, harness)
        }
        if stopped, let compacting, compacting.automatic { compacted(for: now.timeIntervalSince(compacting.since)) }
        let turn = max(0, now.timeIntervalSince(began))
        var found: ChatTurnLoss?, most = 0.0
        for kind in Kind.allCases {
            guard let sum = sums[kind], sum.seconds > most, ChatTurnLoss.counts(sum.seconds, of: turn) else { continue }
            most = sum.seconds
            let cause: ChatTurnLoss.Cause = switch kind {
            case .read: .read
            case .loaded: .loaded
            case .both: .loadedAndRead
            case .compacted: .compacted
            }
            found = ChatTurnLoss(cause: cause, seconds: ChatTurnLoss.rounded(sum.seconds, about: sum.about, most: min(turn.rounded(), sum.room.rounded(.down))),
                                 about: sum.about, change: sum.change, tokens: kind == .read ? sum.tokens : nil, requests: max(1, sum.requests), engine: sum.engine)
        }
        if let first, first.seconds > most, ChatTurnLoss.counts(first.seconds, of: turn) {
            found = ChatTurnLoss(cause: .waited(first.name), seconds: ChatTurnLoss.rounded(first.seconds, about: false, most: .infinity))
        }
        return found
    }
}
