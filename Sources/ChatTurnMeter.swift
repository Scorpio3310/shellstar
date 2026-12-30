import SwiftUI

// What a turn does while a local model is slow to answer, and how fast it was once it has answered. A local model may
// take minutes to load and to read an agent's long prompt before its first word, and the line under the last words
// says which of these it is doing (`ChatTurnPhase`): from what the engine reports where it reports it (oMLX's
// `/admin/api/activity`, `EngineTurnActivity`), and otherwise from the events themselves: no first token yet after the
// model was asked is a prompt being read. Each finished turn gets its figures (`ChatTurnFigures`): time to the first
// token, the speeds of reading and writing, and how much of the prompt the engine's cache held. How fast a reply is being
// written is counted here too, from its pieces, for the engines that don't say it (`WritingPace`).

/// What the engine says it does for a chat's model at this moment. Only oMLX says: other engines leave it nil.
struct EngineTurnActivity: Equatable, Sendable {
    /// The model is being loaded, for so long, and about so long more where the engine has timed loads.
    struct Loading: Equatable, Sendable {
        var seconds: Double?
        var left: Double?
    }
    var loading: Loading?
    /// Requests ahead of it in the engine's queue, where it waits.
    var queued: Int?
    /// The prompt being read: tokens read of those that have to be, the ones the cache held, which are not among them, the speed,
    /// the seconds left, how long the whole prompt is, and for how long it has been read so far, where the engine says; and which
    /// request it is.
    struct Reading: Equatable, Sendable {
        var done: Int
        var total: Int
        var cached: Int?
        var speed: Double?
        var left: Double?
        var prompt: Int?
        var elapsed: Double?
        var id: String?
        /// How far it is read, from 0 to 1.
        var share: Double { min(1, max(0, Double(done) / Double(max(1, total)))) }
        /// The part of the whole prompt that the cache held, from 0 to 1.
        var held: Double? {
            guard let cached, case let whole = prompt ?? cached + total, whole > 0, cached <= whole else { return nil }
            return Double(cached) / Double(whole)
        }
    }
    var reading: Reading?
    /// The reply being written: its tokens so far and the speed.
    struct Writing: Equatable, Sendable {
        var tokens: Int
        var speed: Double?
    }
    var writing: Writing?
    /// How many requests the engine has on the model, whatever it does with them.
    var requests = 0

    /// oMLX's live list (`/admin/api/activity`) for the model by any of its names. Of several requests on one model the
    /// one furthest on is taken: the chats on one model cannot be told apart there. Nil when the list does not have it.
    static func omlx(_ data: Data, model names: [String]) -> EngineTurnActivity? {
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let models = (json["active_models"] as? [String: Any])?["models"] as? [[String: Any]],
              let entry = models.first(where: { names.contains($0["id"] as? String ?? "") }) else { return nil }
        func number(_ value: Any?) -> Double? {
            guard let number = value as? NSNumber, CFGetTypeID(number) != CFBooleanGetTypeID(), number.doubleValue.isFinite,
                  number.doubleValue >= 0 else { return nil }
            return min(number.doubleValue, 1e12)
        }
        func count(_ value: Any?) -> Int? { number(value).map { Int($0) } }
        var found = EngineTurnActivity()
        if entry["is_loading"] as? Bool == true {
            found.loading = Loading(seconds: number(entry["loading_elapsed_seconds"]), left: number(entry["loading_remaining_seconds_estimate"]))
        }
        if let waiting = entry["waiting"] as? [[String: Any]], !waiting.isEmpty {
            found.queued = waiting.compactMap { count($0["queue_position"]) }.min() ?? waiting.count
        }
        let rows = (entry["prefilling"] as? [[String: Any]] ?? []).compactMap { row -> Reading? in
            guard let done = count(row["processed"]), let total = count(row["total"]), total > 0 else { return nil }
            return Reading(done: min(done, total), total: total, cached: count(row["cached_tokens"]), speed: number(row["speed"]),
                           left: number(row["eta"]), prompt: count(row["prompt_tokens"]).flatMap { $0 > 0 ? $0 : nil },
                           elapsed: number(row["elapsed"]), id: row["request_id"] as? String)
        }
        // One stands under `waiting` and `prefilling` at once until the first part of it is read.
        var ids: Set<String> = []
        for list in ["waiting", "prefilling", "generating"] {
            for row in entry[list] as? [[String: Any]] ?? [] {
                if let id = row["request_id"] as? String { ids.insert(id) } else { found.requests += 1 }
            }
        }
        found.requests += ids.count + ((entry["activities"] as? [Any])?.count ?? 0)
        found.reading = rows.max { Double($0.done) / Double($0.total) < Double($1.done) / Double($1.total) }
        let writing = (entry["generating"] as? [[String: Any]] ?? []).compactMap { row -> Writing? in
            count(row["generated_tokens"]).map { Writing(tokens: $0, speed: number(row["tokens_per_second"])) }
        }
        found.writing = writing.max { $0.tokens < $1.tokens }
        return found
    }

    /// Whether an engine says what it does at all: oMLX, and Splash, started by the app or by the person.
    static func says(_ engine: (any Engine)?) -> Bool {
        guard let engine else { return false }
        return [.omlx, .splash].contains(engine.kind) || (engine as? EndpointEngine).map { $0.settings.preset == .splash && $0.settings.loopback } ?? false
    }
    /// What the chat's engine says now. Asks only those that say it, on this Mac, as the status bar does; nil for the others.
    static func read(_ engine: (any Engine)?, model names: [String]) async -> EngineTurnActivity? {
        if let splash = engine as? SplashEngine { return await splash.turn() }
        if let endpoint = engine as? EndpointEngine { return endpoint.settings.loopback ? await endpoint.splash()?.turn : nil }
        guard let engine, engine.kind == .omlx, let settings = try? LocalSettings.load(),
              let data = await Catalog.admin("/admin/api/activity", settings: settings) else { return nil }
        return omlx(data, model: names)
    }
}

/// What the open turn does now, for the line under the last words.
enum ChatTurnPhase: Equatable, Sendable {
    case loading(left: Double?)
    case queued(Int)
    /// Reading the prompt: how far, where the engine says, and for how long so far.
    case reading(EngineTurnActivity.Reading?)
    case thinking
    case writing
    /// What the transcript says it does otherwise: "Waiting for you", "Running a command", "Working".
    case other(String)

    /// The phase from what the transcript says (`ChatProgress.doing`), what the engine says, and when the model was last
    /// asked with no word of its answer yet. The engine's word counts while the model is asked and nothing streams (not
    /// while a tool runs): it is loaded, queued or reads; without it, a model asked 2 seconds ago that has not answered
    /// reads its prompt.
    /// `crew`: the agents that alone work for the turn. The engine's word is about them then, one or another. `framed`: how they
    /// are stands in their frame in this turn, and is not said twice. `runs`: a call is at work. Then the turn does that, whatever came
    /// after it: of two side by side the one that ended first asks nobody anything, and the model reads no results while the other runs.
    static func of(doing: String, engine: EngineTurnActivity?, waiting: TimeInterval?, crew: ChatCrew? = nil, framed: Bool = false, runs: Bool = false) -> ChatTurnPhase {
        if runs { return .other(doing) }
        switch doing {
        case "Thinking": return .thinking
        case "Writing": return .writing
        case "Working" where crew != nil: return .other(framed && !crew!.stopping ? ChatAgentWords.waiting(crew!) : crew!.words)
        case "Working", "Starting": break
        default: return .other(doing)
        }
        if let engine, waiting != nil || doing == "Starting" {
            if let loading = engine.loading { return .loading(left: loading.left) }
            if let reading = engine.reading { return .reading(reading) }
            if let queued = engine.queued { return .queued(queued) }
            if engine.writing != nil { return .writing }
        }
        if let waiting, waiting >= 2 { return .reading(nil) }
        return .other(doing)
    }

    /// "Reading your message…", "Loading model · about 0:20 left", "Thinking". How many tokens are in the tooltip
    /// (`detail`), and how far it is in the bar beside it (`share`).
    var words: String {
        switch self {
        case .loading(let left):
            guard let left, left >= 1 else { return "Loading model" }
            return "Loading model · about \(ChatProgress.clock(left)) left"
        case .queued(let ahead): return ahead > 1 ? "Waiting for the engine · \(ahead - 1) ahead" : "Waiting for the engine"
        case .reading: return "Reading your message…"
        case .thinking: return "Thinking"
        case .writing: return "Writing"
        case .other(let doing): return doing
        }
    }
    /// How far the prompt is read, from 0 to 1, where the engine says.
    var share: Double? {
        if case .reading(let reading?) = self { return reading.share }
        return nil
    }
    /// The figures of reading, for the line's tooltip: "12,400 of 31,000 tokens read · 18,600 from the cache".
    var detail: String? {
        guard case .reading(let reading?) = self else { return nil }
        var text = "\(reading.done.grouped) of \(reading.total.grouped) tokens read"
        if let cached = reading.cached, cached > 0 { text += " · \(cached.grouped) from the cache" }
        return text
    }
}

/// When the prompt will be read, by what the engine reckons each second. Its first guesses are far out, as the rate has
/// not settled: until three in a row agree there is none.
struct ChatReadingEnd: Equatable, Sendable {
    private var guesses: [Date] = []
    private(set) var end: Date?

    mutating func take(_ reading: EngineTurnActivity.Reading, at now: Date) {
        guard let left = reading.left ?? reading.speed.flatMap({ $0 > 0 ? Double(reading.total - reading.done) / $0 : nil }) else { return }
        let guess = now + left, room = max(3, left * 0.2)
        guesses = guesses.suffix(2) + [guess]
        if let end {
            // One that has settled stays, for as long as it is near enough: the words don't go up and down.
            if abs(guess.timeIntervalSince(end)) > room { self.end = guess }
        } else if guesses.count == 3, let first = guesses.min(), let last = guesses.max(), last.timeIntervalSince(first) <= room {
            end = guess
        }
    }

    /// "about 2 min left", "about 40 s left".
    static func words(_ left: TimeInterval) -> String {
        if left >= 90 { return "about \(Int((left / 60).rounded(.up))) min left" }
        if left < 5 { return "a few seconds left" }
        let step = left > 30 ? 10.0 : 5.0
        return "about \(Int((left / step).rounded(.up) * step)) s left"
    }
}

/// How one finished turn went, as far as it can be told.
struct ChatTurnFigures: Equatable, Sendable {
    /// From the person's message to the model's first token.
    var firstToken: TimeInterval?
    /// Prompt tokens read a second, and reply tokens written a second.
    var prefill: Double?
    var generation: Double?
    /// The reply's tokens: the harness's count, else the engine's, else the app's own from what came.
    var output: Int?
    /// The tokens are the app's own count, and the speed goes by them: an estimate, which is marked wherever it shows.
    var about = false
    /// The part of the prompt that came from the engine's cache, from 0 to 1.
    var cached: Double?
    /// What a minute or more of it went to, where that is known.
    var loss: ChatTurnLoss?

    var empty: Bool { firstToken == nil && prefill == nil && generation == nil && output == nil && cached == nil && loss == nil }

    /// The figure the reply's row shows: how fast the model wrote, "38 tok/s".
    var speed: String? { generation.map { Speed(generation: $0, about: about).text } }
    /// All of them in words, for the row's tooltip: "First word after 21 s · read the prompt at 1,450 tok/s · wrote
    /// 1,204 tokens at 38 tok/s · 92% of the prompt from the cache".
    var detail: String {
        var parts: [String] = []
        if let firstToken { parts.append("First word after " + Self.seconds(firstToken)) }
        if let prefill { parts.append("read the prompt at " + Speed.rounded(prefill) + " tok/s") }
        let tokens = output.map { (about ? "about " : "") + ($0 == 1 ? "1 token" : "\($0.grouped) tokens") }
        switch (tokens, speed) {
        case let (tokens?, speed?): parts.append("wrote \(tokens) at " + speed)
        case let (tokens?, nil): parts.append("wrote " + tokens)
        case let (nil, speed?): parts.append("wrote at " + speed)
        case (nil, nil): break
        }
        if let cached { parts.append("\(Int((cached * 100).rounded()))% of the prompt from the cache") }
        let line = parts.joined(separator: " · ")
        return line.prefix(1).uppercased() + line.dropFirst()
    }
    static func seconds(_ value: TimeInterval) -> String {
        value < 10 ? String(format: "%.1f s", value) : value < 60 ? "\(Int(value.rounded())) s" : ChatProgress.clock(value)
    }
}

/// Times the turns of one chat as its events come (see ChatSessionController's `take`), and keeps what the engine said
/// of the turn that runs (see `ChatPhaseLine`).
@MainActor @Observable
final class ChatTurnMeter {
    /// When the model was last asked: the turn's start, or the end of a tool call or an answer to an approval, after which
    /// the harness asks it again. Nil once it has begun to answer.
    private(set) var asked: Date?
    /// How fast the newest finished turn went, for the status bar, which says what the line under that reply says. Kept
    /// apart from `figures`, so that the bar is drawn again once a turn and not with every word of it.
    var newest: Speed?
    /// How fast the model writes, as the app counts it, while a turn runs. Set by `look` alone, at most once a second and
    /// only when it reads differently, so that the bar isn't drawn again with every word.
    private(set) var counted: Counted?
    struct Counted: Equatable, Sendable {
        var speed: Speed
        /// It writes at this moment. Otherwise this is how fast it wrote a moment ago, before a tool or a prompt.
        var now: Bool
    }
    /// What the engine says now, while a turn runs.
    private(set) var engine: EngineTurnActivity?
    /// The figures of each finished turn of this run, by the turn's id.
    var figures: [String: ChatTurnFigures] = [:]
    /// How long each step takes.
    let clock = ChatStepClock()
    /// What the turn's waits for the model went to (see ChatTurnLoss.swift).
    @ObservationIgnored private(set) var losses = ChatTurnLosses()
    /// Where the chat's model runs, and whether another chat of the app is at work there now.
    @ObservationIgnored var sight: @MainActor () -> ChatEngineSight? = { nil }
    @ObservationIgnored var crowded: @MainActor () -> Bool = { false }
    @ObservationIgnored private let words: ChatCacheWord
    /// How long the Mac has slept so far. Nothing is read, loaded or waited for meanwhile: `losses` goes by the time without it.
    @ObservationIgnored var slept: () -> TimeInterval = { LaterMoment.now().slept }
    private func awake(_ now: Date) -> Date { now - slept() }
    /// A moment of `losses` as the clock on the wall had it, but for a sleep since.
    func wall(_ moment: Date) -> Date { moment + slept() }
    /// How long it had slept when the model was asked last.
    @ObservationIgnored private var sleptBefore: TimeInterval = 0
    /// When the engine said last what it does.
    @ObservationIgnored private(set) var heardAt: Date?
    /// A turn that ended before it was known whether the model had come into memory: its waits as they were, and what was told of the
    /// last one.
    @ObservationIgnored private var open: (losses: ChatTurnLosses, told: ChatUsage?, ended: Date, stopped: Bool, turn: String, read: Double?, unseen: TimeInterval?)?
    /// When the model last answered, or was at it.
    @ObservationIgnored private var worked: Date?

    @ObservationIgnored private var turn: String?
    @ObservationIgnored private var began: Date?
    @ObservationIgnored private var firstToken: TimeInterval?
    /// When the model began to answer the current request, and when it last wrote.
    @ObservationIgnored private var answering: Date?
    @ObservationIgnored private var wrote: Date?
    /// Seconds spent writing over the turn's requests.
    @ObservationIgnored private var writing: TimeInterval = 0
    /// What the app counted of what came, the seconds in which it did, and when the current request's came first and last:
    /// a call that the harness sends whole is in neither.
    @ObservationIgnored private var written = WrittenCount()
    @ObservationIgnored private var coming: TimeInterval = 0
    @ObservationIgnored private var came: (first: Date, last: Date)?
    /// The text of the item that comes in, as its next piece may go on with a word.
    @ObservationIgnored private var text = TokenCount()
    @ObservationIgnored private var item: String?
    /// How fast it comes in.
    @ObservationIgnored private var pace = WritingPace()
    /// The current request: what the app counted of it and how long it was written, and whether it called a tool.
    @ObservationIgnored private var request: (count: WrittenCount, seconds: TimeInterval, called: Bool) = (WrittenCount(), 0, false)
    /// The requests whose tokens the harness told and whose writing took time: a call that comes whole took none.
    @ObservationIgnored private var timed = (tokens: 0, seconds: 0.0)
    /// Who writes: the harness and the model, by which `scales` knows how the app's count stands to the model's own.
    @ObservationIgnored var writer = (harness: "", model: "")
    @ObservationIgnored private let scales: TokenScales
    /// Seconds the turn's requests waited for their first token, together.
    @ObservationIgnored private var waited: TimeInterval = 0
    /// The model was loaded in the current wait, or the conversation compacted, and in one of the turn's: such a wait says nothing
    /// of how fast a prompt is read. How long the current request waited, where it does, and the new tokens and waits of those alone.
    @ObservationIgnored private var loads = false
    @ObservationIgnored private var loaded = false
    @ObservationIgnored private var readFor: TimeInterval?
    @ObservationIgnored private var readings = (tokens: 0, seconds: 0.0)
    /// What the harness counted of the turn's requests: the current one, the one before it, and all but the current one.
    @ObservationIgnored private var told: ChatUsage?
    @ObservationIgnored private var earlier: ChatUsage?
    @ObservationIgnored private var total = ChatUsage()
    /// What the engine said during the turn: the prompt it read last, and the last speeds.
    @ObservationIgnored private var read: EngineTurnActivity.Reading?
    @ObservationIgnored private var prefill: Double?
    @ObservationIgnored private var generation: Double?
    @ObservationIgnored private var tokens: Int?
    /// When the prompt that is being read will be.
    @ObservationIgnored private(set) var reads = ChatReadingEnd()

    init(scales: TokenScales = .shared, words: ChatCacheWord = .shared) {
        self.scales = scales
        self.words = words
    }

    /// Notes an event at `now`, with the turn it went into.
    func take(_ event: ChatEvent, turn open: String?, at now: Date = Date()) {
        clock.take(event, at: now)
        var inner = event, own = true
        while case .child(_, let next) = inner { (inner, own) = (next, false) }
        if let open, open != turn { begin(open, at: now) }
        switch inner {
        case .textDelta(let id, let piece), .thinkingDelta(let id, let piece), .thinkingSummaryDelta(let id, let piece), .toolInputDelta(let id, let piece):
            let sign: ChatTurnLosses.Sign = switch inner {
            case .textDelta: .words
            case .toolInputDelta: .whole
            default: .thinking
            }
            answered(at: now, own: own ? sign : nil)
            // A subagent writes beside the chat's own model, or while that waits for it.
            if own { count(piece, of: id, at: now) }
        case .toolStarted:
            answered(at: now, own: own ? .whole : nil)
            if own { request.called = true }
        case .text, .thinking:
            answered(at: now, own: own ? .whole : nil)
        case .messageStopped:
            if own { pace.rest() }
        // It is told what its agents came back with, and reads that.
        case .toolFinished, .approvalResolved, .questionResolved, .crew(nil):
            close(at: now)
            if own { pace.rest() }
            if turn != nil {
                ask(at: now)
                if own { losses.ask(at: awake(now), on: sight()); beside() }
            }
        case .compaction(_, let compaction):
            guard own else { break }
            losses.compacts(compaction, at: awake(now), on: sight())
            // The wait begins anew once it is through.
            if turn != nil { if compaction.done { ask(at: now); beside() } else { asked = nil } }
        case .cleared:
            losses.forget()
        case .notice(_, let note):
            if own, note.retry != nil { losses.disturb() }
        case .usage(let usage):
            if own { losses.counted(usage.context) }
            // Said again as a request goes on, and once more after a compaction: the last word on each request counts.
            let request = ChatUsage(input: usage.input, cachedInput: usage.cachedInput, output: usage.output)
            if turn != nil, request != ChatUsage(), request != earlier { told = request }
        case .turnEnded(let stop, let usage):
            losses.counted(usage?.context)
            finish(usage, at: now, stopped: stop == .cancelled)
        case .ended:
            if turn != nil { finish(nil, at: now) }
        default:
            break
        }
    }

    // MARK: Why it was slow

    /// The model or the effort is another one from now on.
    func change(_ change: ChatTurnLoss.Change, from old: String?, to new: String?) { losses.change(change, from: old, to: new) }
    /// A new run of the harness begins, on a conversation of so many tokens.
    func starts(_ harness: String, with context: Int?) { losses.starts(harness, with: context) }
    /// The harness has said that it runs.
    func started(at now: Date = Date()) { losses.started(at: awake(now)) }
    /// The conversation goes on from an earlier message.
    func forget() { losses.forget() }
    /// The chat's message waits for its turn on the engine, or not any more. And: it was put back.
    func stands(_ held: ChatHeld?, at now: Date = Date()) {
        var held = held
        if let since = held?.since { held?.since = awake(since) }
        losses.stands(held, at: awake(now))
    }
    func gaveUp() { losses.gaveUp() }
    /// Agents of the chat are at work.
    func agents(_ live: Bool) { if losses.agents != live { losses.agents = live } }
    /// Another chat on the engine makes this one's wait longer, and how much nobody says.
    func beside() { if let wait = losses.wait, wait.sight?.way == .counted, !wait.disturbed, crowded() { losses.disturb() } }
    /// The model was not in memory as the message goes; as the wait of this number began; and is there now that the model has answered.
    func goes() { losses.goes() }
    func absent(in number: Int? = nil) { if let number { losses.absent(in: number) } else { losses.absent() } }
    func came(in number: Int) {
        if losses.answered?.number == number {
            // The wait was for more than reading.
            (readFor, loaded) = (nil, true)
            return losses.came(in: number)
        }
        guard var late = open, late.losses.answered?.number == number else { return }
        open = nil
        figures[late.turn]?.prefill = late.read
        newest?.prompt = late.read
        late.losses.came(in: number)
        late.losses.settle(late.told, unseen: late.unseen, by: words, harness: writer.harness)
        guard let loss = late.losses.finish(at: late.ended, stopped: late.stopped, by: words, harness: writer.harness) else { return }
        figures[late.turn, default: ChatTurnFigures()].loss = loss
    }
    /// The model was asked nothing for this long as the current wait began: the engine may have let it go.
    var idle: TimeInterval { losses.wait.flatMap { wait in worked.map { wait.began.timeIntervalSince($0) } } ?? 0 }

    /// What the engine says now, for the turn that runs.
    func heard(_ activity: EngineTurnActivity?, at now: Date = Date()) {
        if engine != activity { engine = activity }
        if let reading = activity?.reading { reads.take(reading, at: now) } else { reads = ChatReadingEnd() }
        looked(activity, at: now)
    }
    /// The same where nobody sees the line that says it.
    func looked(_ activity: EngineTurnActivity?, at now: Date = Date()) {
        heardAt = now
        guard let activity, turn != nil else { return }
        losses.heard(activity, at: awake(now))
        if activity.loading != nil, asked != nil { loads = true }
        // Of two requests on the model nobody says which is this chat's, and with an agent at work it may be the agent's.
        guard activity.requests <= 1, !losses.agents else { return }
        if let reading = activity.reading {
            read = reading
            if let speed = reading.speed, speed > 0 { prefill = speed }
        }
        if let writing = activity.writing {
            if let speed = writing.speed, speed > 0 { generation = speed }
            tokens = writing.tokens
        }
    }

    /// Looks how fast the model writes, by what has come: once a second, while somebody sees it.
    func look(at now: Date = Date()) {
        guard turn != nil else { return }
        guard let speed = writes(at: now) else {
            if counted?.now == true { counted?.now = false }
            return
        }
        // Within a twenty-fifth it is the same speed: an estimate can't tell them apart, and the figure stands still.
        if let counted, abs(speed.generation - counted.speed.generation) <= counted.speed.generation / 25 {
            if !counted.now { self.counted?.now = true }
        } else {
            counted = Counted(speed: speed, now: true)
        }
    }
    /// How fast the model writes at `now` by the app's own count. Nil while that can't be told.
    func writes(at now: Date) -> Speed? {
        guard turn != nil else { return nil }
        return pace.speed(at: now, of: written, by: scales[writer.harness, writer.model]).map { Speed(generation: $0, about: true) }
    }
    private func count(_ piece: String, of id: String, at now: Date) {
        guard turn != nil else { return }
        if item != id { (item, text) = (id, TokenCount()) }
        let come = WrittenCount.piece(text.add(piece))
        written += come
        request.count += come
        came = (came?.first ?? now, now)
        pace.add(come, at: now)
    }

    /// The seconds since the model was asked, while it has not begun to answer.
    func waiting(at now: Date) -> TimeInterval? { asked.map { now.timeIntervalSince($0) } }

    /// The model is asked, and the wait for its first word begins.
    private func ask(at now: Date) {
        asked = now
        sleptBefore = slept()
        loads = false
    }
    private func begin(_ id: String, at now: Date) {
        turn = id
        began = now
        ask(at: now)
        open = nil
        losses.begin(at: awake(now), on: sight())
        beside()
        firstToken = nil
        answering = nil
        wrote = nil
        writing = 0
        written = WrittenCount()
        coming = 0
        came = nil
        item = nil
        pace = WritingPace()
        request = (WrittenCount(), 0, false)
        timed = (0, 0)
        if counted != nil { counted = nil }
        waited = 0
        loaded = false
        readFor = nil
        readings = (0, 0)
        told = nil
        earlier = nil
        total = ChatUsage()
        read = nil
        prefill = nil
        generation = nil
        tokens = nil
        engine = nil
    }
    /// `own`: how the chat's own model began, and nil for a subagent's.
    private func answered(at now: Date, own: ChatTurnLosses.Sign?) {
        guard turn != nil else { return }
        defer { if own != nil { worked = awake(now) } }
        if answering == nil {
            answering = now
            settle()
            if let asked, case let wait = max(0, now.timeIntervalSince(asked) - (slept() - sleptBefore)) {
                waited += wait
                readFor = loads ? nil : wait
                if loads { loaded = true }
            }
            if firstToken == nil, let began { firstToken = now.timeIntervalSince(began) }
        }
        if let own, losses.wait != nil {
            beside()
            losses.settle(nil, unseen: nil, by: words, harness: writer.harness)
            losses.answers(at: awake(now), with: own)
        }
        wrote = now
        if asked != nil { asked = nil }
    }
    /// A request's answer is over: its writing time counts.
    private func close(at now: Date) {
        if let answering, let wrote, case let took = max(0, wrote.timeIntervalSince(answering)) {
            writing += took
            request.seconds += took
        }
        if let came { coming += max(0, came.last.timeIntervalSince(came.first)) }
        came = nil
        answering = nil
        wrote = nil
    }
    /// How long the tokens took that the harness told of the current request and that nobody saw come: thinking that it keeps to
    /// itself, or a call that it sends whole. Within a quarter of them the app's own count may be wrong. Nil where it told none.
    private var unseen: TimeInterval? {
        guard let output = told?.output, output > 0 else { return nil }
        let seen = scales[writer.harness, writer.model].tokens(request.count, of: written), left = Double(output) - seen
        guard left * 4 > Double(output) else { return 0 }
        return left / max(1, request.seconds >= 1 && seen > 0 ? seen / request.seconds : newest?.generation ?? 10)
    }
    /// The count of the request before goes to the turn's, once the next one is answered or the turn is over.
    private func settle() {
        losses.settle(told, unseen: unseen, by: words, harness: writer.harness)
        guard let told else { return }
        func sum(_ a: Int?, _ b: Int?) -> Int? { a == nil && b == nil ? nil : (a ?? 0) + (b ?? 0) }
        total = ChatUsage(input: sum(total.input, told.input), cachedInput: sum(total.cachedInput, told.cachedInput),
                          output: sum(total.output, told.output))
        if let readFor, let tokens = told.input { readings = (readings.tokens + tokens, readings.seconds + readFor) }
        readFor = nil
        if let tokens = told.output, tokens > 0 {
            if request.seconds >= 0.25 { timed = (timed.tokens + tokens, timed.seconds + request.seconds) }
            // What a call takes around its input doesn't show, nor the input where the harness sends it whole.
            if !request.called { scales[writer.harness, writer.model].learn(tokens, from: request.count) }
        }
        request = (WrittenCount(), 0, false)
        earlier = told
        self.told = nil
    }
    private static func speed(_ read: (tokens: Int, seconds: Double)) -> Double? {
        read.tokens > 0 && read.seconds >= 0.5 ? Double(read.tokens) / read.seconds : nil
    }
    private func finish(_ said: ChatUsage?, at now: Date, stopped: Bool = false) {
        close(at: now)
        if let turn, let last = losses.answered, last.absent, !last.came { open = (losses, told, awake(now), stopped, turn, Self.speed(readings), unseen) }
        settle()
        defer {
            turn = nil
            asked = nil
            if engine != nil { engine = nil }
            if counted != nil { counted = nil }
        }
        guard let turn else { return }
        // Claude Code's result adds up the turn's requests, Pi's end has the last one's alone, and Codex's none.
        func most(_ a: Int?, _ b: Int?) -> Int? { a.map { max($0, b ?? 0) } ?? b }
        let usage = ChatUsage(input: most(said?.input, total.input), cachedInput: most(said?.cachedInput, total.cachedInput),
                              output: most(said?.output, total.output))
        // A first token in no time is one whose wait the meter did not see, as words said all at once.
        var result = ChatTurnFigures(firstToken: firstToken.flatMap { $0 >= 0.1 ? $0 : nil })
        let own = scales[writer.harness, writer.model].tokens(written, of: written)
        // A turn that was stopped may have only a part of its tokens told, or the few that its last request began with.
        // So may the engine's word, which is of the last look at one request.
        let known = [usage.output, tokens].lazy.compactMap(\.self).first { $0 > 0 && Double($0) >= own / 2 }
        let output = known ?? (own > 0 ? max(1, Int(own.rounded())) : nil)
        result.output = output
        result.about = known == nil && output != nil
        // The engine's own speed, else that of the requests whose tokens are known and whose writing was seen, else of all.
        let took = result.about ? coming : writing
        result.generation = generation ?? (timed.seconds >= 1 ? Double(timed.tokens) / timed.seconds
                                           : output.flatMap { took >= 1 ? Double($0) / took : nil })
        let input = usage.input ?? 0, cached = usage.cachedInput ?? 0
        if input + cached > 0, usage.cachedInput != nil { result.cached = Double(cached) / Double(input + cached) }
        else if let held = read?.held { result.cached = held }
        // The engine's own speed, else the new tokens of the turn's prompts over the waits for their first tokens: of those without
        // a load, where there was one.
        result.prefill = prefill ?? Self.speed(loaded ? readings : (tokens: input, seconds: waited))
        result.loss = losses.finish(at: awake(now), stopped: stopped, by: words, harness: writer.harness)
        if !result.empty { figures[turn] = result }
        if let speed = result.generation { newest = Speed(generation: speed, prompt: result.prefill, about: result.about) }
    }
}

/// The line at the foot of a turn that runs: what it does and one time, for how long or how long yet. A step that runs is said here
/// and nowhere else. While the model thinks the line opens to the thought, which has no other line then, and while a command runs to
/// what it prints. It asks the chat's engine what it does each second while it shows (see `EngineTurnActivity.read`). How fast the
/// model writes is in the status bar.
struct ChatPhaseLine: View {
    let state: PickerState
    let chat: OpenChat
    let conversation: ChatSessionController
    /// What the model thinks now, by its item's id.
    var thought: (id: String, thinking: ChatThinking)? = nil
    @Environment(\.chatScroll) private var scroll
    @Environment(\.chatType) private var type
    @State private var spoken = ChatSpoken()

    /// The fold of a command's output under this line, or of a summary. It goes with them: the next one starts closed.
    static func fold(_ id: String) -> String { "now:" + id }

    var body: some View {
        let turn = conversation.transcript.openTurn, step = ChatNow.of(turn, folder: conversation.folder), thought = step == nil ? thought : nil
        let command = step?.command, printed = command.flatMap { id -> ChatToolCall? in
            guard case .tool(let call)? = conversation.transcript.item(id)?.content else { return nil }
            return call
        }
        // A summary stands open where it has a line of its own, and is closed here: its heading is said.
        let fold = thought.map { ChatFolds.opensThinking($0.thinking) ? Self.fold($0.id) : $0.id } ?? command.map(Self.fold)
        let open = fold.map { conversation.folds.shows($0, standard: false) } ?? false
        VStack(alignment: .leading, spacing: 0) {
            if let fold {
                // A button only where it opens something, so that the keyboard stops at it then and not else.
                Button { scroll.fold(opens: !open) { conversation.folds.flip(fold) } } label: { line(thought, open: open, opens: true) }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(.updatesFrequently)
                    .accessibilityHint(thought != nil ? (open ? "Hides the thinking" : "Shows the thinking") : open ? "Hides the output" : "Shows the output")
            } else {
                line(thought, open: false, opens: false).accessibilityElement(children: conversation.held == nil ? .combine : .contain).accessibilityAddTraits(.updatesFrequently)
            }
            if open {
                if let thought { ChatThoughtText(thinking: thought.thinking) } else if let printed {
                    ChatOutputView(output: printed.output, tail: true, command: ChatToolWords.command(printed, harness: conversation.harness), brief: true,
                                   whole: ChatToolWords.command(printed, harness: conversation.harness))
                        .padding(.leading, ChatStep.indent).padding(.top, 2).padding(.bottom, 8)
                }
            }
        }
        // VoiceOver hears of each step that goes on for a while, and of one that failed.
        .onChange(of: conversation.halted != nil ? "Stopping" : step?.text) { _, words in spoken.now(words) }
        .onChange(of: Self.broke(turn)) { _, id in
            if let id, case .tool(let call)? = conversation.transcript.item(id)?.content { spoken.failed(call, folder: conversation.folder) }
        }
        // Once, as the message goes to a harness that starts for it.
        .onAppear { tell() }
        .onChange(of: conversation.way?.row) { tell() }
        .onDisappear { spoken.hush() }
        .task(id: conversation.turnBegan) {
            // Of an engine that doesn't say what it does, the line goes by the events alone.
            guard EngineTurnActivity.says(chat.engine) else { return }
            let names = names()
            while !Task.isCancelled, conversation.turnBegan != nil {
                conversation.meter.heard(await EngineTurnActivity.read(chat.engine, model: names))
                try? await Task.sleep(for: .seconds(1), tolerance: .milliseconds(200))
            }
        }
    }

    /// "Sent. Starting Mistral Vibe", to VoiceOver.
    private func tell() {
        guard let way = conversation.way, way.fresh, !way.told, way.failed == nil, ChatSpoken.listens() else { return }
        conversation.way?.told = true
        ChatSpoken.says("Sent. " + Self.before(way, conversation, loads: chat.loads, at: way.began).now.text, true)
    }

    private func line(_ thought: (id: String, thinking: ChatThinking)?, open: Bool, opens: Bool) -> some View {
        TimelineView(.periodic(from: .now, by: 1)) { context in
            let meter = conversation.meter, turn = conversation.transcript.openTurn, phase = Self.phase(conversation, at: context.date), halted = conversation.halted
            // Before there is a turn: what the message waits for (ChatWay.swift).
            let before = turn == nil ? conversation.way.map { Self.before($0, conversation, loads: chat.loads, engine: state.starting(for: chat) ? (chat.engine ?? state.engine).name : nil, at: context.date) } : nil
            let said = before ?? halted.map { Self.stopping(at: $0, began: conversation.turnBegan) } ?? Self.said(phase, turn: turn, left: meter.reads.end?.timeIntervalSince(context.date),
                                 elapsed: conversation.turnBegan.map { context.date.timeIntervalSince($0) },
                                 ran: { meter.clock.began[$0].map { context.date.timeIntervalSince($0) } }, thought: thought?.thinking, folder: conversation.folder)
            let quiet = said.now.call.flatMap { meter.clock.quiet($0, at: context.date) }
            ChatStepLine(symbol: said.now.symbol, open: open, opens: opens, holds: opens) {
                ChatLit(key: said.now.text) {
                    (said.now.code.isEmpty ? Text(said.now.words) : Text("\(Text(said.now.words)) \(Text(said.now.code).font(type.outputFont))"))
                        .font(type.stepFont).lineLimit(1).truncationMode(.middle)
                }
                if let time = said.time { Text("· " + time).monospacedDigit().fixedSize().padding(.leading, -4) }
                if let quiet { Text("· " + quiet).monospacedDigit().lineLimit(1).padding(.leading, -4) }
                if before != nil, conversation.held != nil {
                    Button("Send Anyway") { conversation.sendAnyway() }.buttonStyle(.bordered).controlSize(.small).fixedSize()
                        .foregroundStyle(Color.primary).padding(.leading, 4)
                        .help("Sends it now, beside the chat that is at work. Both are slower then.")
                }
                // How far the prompt is read, where the engine says.
                if halted == nil, let share = phase.share {
                    ProgressView(value: share).progressViewStyle(.linear).controlSize(.small).frame(width: 96)
                        .accessibilityHidden(true)
                }
            }
            .help(before != nil ? Self.why(conversation) : halted != nil ? "\(chat.harness.name) was told to stop, and ends what it had begun." : [phase.detail, Self.help(phase, waited: meter.waiting(at: context.date))].compactMap { $0 }.filter { !$0.isEmpty }
                .joined(separator: "\n"))
        }
    }

    static func phase(_ conversation: ChatSessionController, at now: Date) -> ChatTurnPhase {
        let meter = conversation.meter, turn = conversation.transcript.openTurn
        // Claude Code takes the message before it has said that it runs: until then it starts, unless the engine says more.
        if let turn, conversation.runningEngine != nil, !conversation.offerSaid, meter.engine?.reading == nil, meter.engine?.loading == nil, conversation.bare(turn) {
            return .other(starting(Harness.named(conversation.harness).name, for: conversation.turnBegan.map { now.timeIntervalSince($0) } ?? 0).words)
        }
        return .of(doing: ChatProgress.doing(turn), engine: meter.engine, waiting: meter.waiting(at: now), crew: conversation.transcript.crew, framed: conversation.framed,
                   runs: ChatNow.of(turn, folder: conversation.folder) != nil)
    }

    /// The newest step of the turn that failed.
    static func broke(_ turn: ChatTurn?) -> String? {
        turn?.items.suffix(40).last { item in
            guard item.parent == nil, case .tool(let call) = item.content else { return false }
            return call.status == .failed && !call.denied
        }?.id
    }

    /// The chat's model by every name its engine may file it under.
    private func names() -> [String] { state.engineNames(conversation.model) }

    static func help(_ phase: ChatTurnPhase, waited: TimeInterval?) -> String {
        switch phase {
        case .loading: return "The engine is loading the model into memory before it reads the prompt."
        case .queued: return "The engine answers other requests first."
        case .reading:
            let long = (waited ?? 0) >= 20 ? " An agent's prompt is long, tens of thousands of tokens: on a local model this is normal." : ""
            return "The model reads the prompt before its first word." + long
        default: return ""
        }
    }
}

private extension Int {
    /// "12,400", as the app's other figures read whatever the Mac's region.
    var grouped: String { formatted(.number.locale(Locale(identifier: "en_US"))) }
}
