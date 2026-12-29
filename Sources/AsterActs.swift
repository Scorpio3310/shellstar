import Foundation

// What Aster shows of a chat: which of its acts wins, how long one stays, and when it hops. Nothing of a view is in here, and the
// clock is the caller's. How the acts look: AsterArt.swift; how they go in time: AsterFilm.swift.

/// What a step works with, as far as Aster can show it.
enum AsterThing: CaseIterable, Sendable { case browser, editing, command, reading }

/// The acts, in the order in which they win.
enum AsterAct: Hashable, Sendable {
    /// It waits for the person, or a subagent of its does.
    case asks
    /// The turn or its program ended in an error. Never the person's own Stop.
    case wentWrong
    /// Another chat has the engine.
    case waitsTurn
    case compacts
    case failed(AsterThing)
    case uses(AsterThing)
    case writes
    case waitsForCrew
    /// Everything else at work. The dots claim nothing.
    case dots
    /// It has finished its turn, and the person hasn't seen that yet.
    case finished
    case rests
    case asleep

    static let all: [AsterAct] = [.asks, .wentWrong, .waitsTurn, .compacts] + AsterThing.allCases.map(failed) + AsterThing.allCases.map(uses)
        + [.writes, .waitsForCrew, .dots, .finished, .rests, .asleep]

    var thing: AsterThing? {
        switch self {
        case .failed(let thing), .uses(let thing): thing
        default: nil
        }
    }
    /// It is at work, and stays for `AsterPast.least`.
    var works: Bool {
        switch self {
        case .compacts, .failed, .uses, .writes, .waitsForCrew, .dots: true
        case .asks, .wentWrong, .waitsTurn, .finished, .rests, .asleep: false
        }
    }
    /// Something of it goes on for as long as it holds. The others stand still.
    var moves: Bool { AsterScene(self).goesOn }
    /// It has something at its right that comes up from behind the card's edge and goes back there.
    var holds: Bool {
        switch self {
        case .waitsTurn, .compacts, .failed, .uses, .writes, .dots, .finished: true
        case .asks, .wentWrong, .waitsForCrew, .rests, .asleep: false
        }
    }
    /// Shown at once, and gone at once: for a second it would be wrong.
    var urgent: Bool { self == .asks || self == .wentWrong }
}

/// What a chat tells Aster at one look, beside its mood and its subagents.
struct AsterTurn: Equatable, Sendable {
    /// How many calls of the main conversation went well in a turn.
    static func steps(_ turn: ChatTurn) -> Int { turn.items.count { item in if case .tool(let call) = item.content { item.parent == nil && call.status == .done } else { false } } }

    /// The turn that runs.
    var open: ChatTurn?
    /// The chat's folder: a command that goes into it first is still a step in the browser.
    var folder: String?
    /// Nothing of the turn is at work but its agents (`ChatTranscript.crew`).
    var awaits = false
    /// The chat waits for the engine (`ChatSessionController.held`).
    var held = false
    /// A message of the person's is on its way, or goes by itself next.
    var sends = false
    /// The harness only starts again on a conversation that is there, and nobody has asked it anything yet.
    var resumes = false
    /// The turn is over and the project's check runs.
    var checks = false
    /// The conversation ends in a failure of this run of the app.
    var failed = false
    /// The last turn, once it has finished well in this run of the app and until its tick has been seen.
    var finished: String?
    /// How many steps of it went well.
    var steps = 0
    /// Since when nothing has come of the harness, nor of the person's look at the tick.
    var quiet: ContinuousClock.Instant
}

/// What Aster showed so far, as far as that decides what it shows next.
struct AsterPast: Sendable {
    /// How long an act at work stays, its coming included; how long a step's act stays once the step is over; how long after a
    /// failed step no other is shown; how long after its hops for a question it hops for none; and how long it rests awake.
    static let least = Duration.milliseconds(1200), gap = Duration.seconds(2), calm = Duration.seconds(10), once = Duration.seconds(30), awake = Duration.seconds(300)

    typealias Moment = ContinuousClock.Instant
    /// What it shows. Nil before the first look: then it goes straight to what holds.
    fileprivate(set) var act: AsterAct?
    fileprivate var since: Moment?
    /// The first look at which the step was over whose act it still shows.
    fileprivate var over: Moment?
    fileprivate var hopped: Moment?
    fileprivate var crossed: Moment?
    /// The failed steps it knows of, and the one it is still to show.
    fileprivate var known: Set<String> = []
    fileprivate var broken: (id: String, thing: AsterThing)?
    /// What each call works with, by its id: a call's arguments are read anew each time they are asked for.
    fileprivate var things: [String: AsterThing] = [:]
    /// Since when its small extras are counted, and how many of them are behind it. Which idle comes next.
    fileprivate var extras: (from: Moment, done: Int)?
    fileprivate var idle = 0

    /// Nobody could see it for a while: the next look goes straight to what holds then, and nothing is made up for.
    mutating func away() { (act, since, over, broken, extras) = (nil, nil, nil, nil, nil) }

    /// When it does something small of its own accord: three times as it rests, before it falls asleep, and three times while it asks.
    /// So the app wakes for it four times in the first hour of rest, and never after.
    static let idles: [Duration] = [.seconds(40), .seconds(120), .seconds(210)], waves: [Duration] = [.seconds(20), .seconds(60), .seconds(180)]

    /// What it does now of that, if anything, and when the next one is due. `quiet`: since when the chat rests.
    fileprivate mutating func extra(quiet: Moment, now: Moment) -> (AsterExtra?, Moment?) {
        guard let act, let since, act == .rests || act == .asks else { extras = nil; return (nil, nil) }
        let (from, times) = act == .rests ? (quiet, Self.idles) : (since, Self.waves), due = times.count { from + $0 <= now }
        // What was due before anybody looked is not made up for.
        guard let behind = extras, behind.from == from else { extras = (from, due); return (nil, due < times.count ? from + times[due] : nil) }
        extras = (from, due)
        let next = due < times.count ? from + times[due] : nil
        guard due > behind.done else { return (nil, next) }
        guard act == .rests else { return (.wave, next) }
        let one = AsterIdle.allCases[idle % AsterIdle.allCases.count]
        idle += 1
        return (.idle(one), next)
    }
}

/// What to show, and how it gets there.
struct AsterShow: Equatable, Sendable {
    enum Way: Sendable {
        /// It shows that already.
        case stays
        /// As a chat comes into view: straight to the act, as it stands or goes round.
        case straight
        case comes
        /// It comes and hops twice.
        case hops
    }
    var act: AsterAct
    var way: Way
    /// When to look again, if nothing changes until then.
    var again: ContinuousClock.Instant?
    /// It stays, and does something small once.
    var extra: AsterExtra?
}

/// The act for a chat, `now`. `past` is what this Aster showed before, and takes this look in. `moves`: it may move; else it does
/// nothing of its own accord, and doesn't look for that.
func asterAct(_ mood: SidebarMood, _ turn: AsterTurn, _ crew: AsterCrew, moves: Bool = true, now: ContinuousClock.Instant, _ past: inout AsterPast) -> AsterShow {
    let step = AsterStep.of(turn.open, folder: turn.folder, &past)
    past.look(for: step.failures, now)
    // What failed before anybody looked is not acted out.
    if past.act == nil { past.broken = nil }
    let wanted = AsterAct.holding(mood, turn, crew, step, broken: past.broken?.thing, now: now)
    // A failed step that something weightier came over is not made up for later.
    if wanted.urgent || wanted == .waitsTurn || wanted == .compacts { past.broken = nil }
    let sleeps = wanted == .rests ? turn.quiet + AsterPast.awake : nil
    /// What it does of its own accord, and when to look again.
    func extra() -> (AsterExtra?, ContinuousClock.Instant?) {
        let (one, next) = moves ? past.extra(quiet: turn.quiet, now: now) : (nil, nil)
        return (one, [sleeps, next].compactMap { $0 }.min())
    }

    guard let act = past.act, let since = past.since else {
        past.take(wanted, now)
        return AsterShow(act: wanted, way: .straight, again: extra().1)
    }
    if wanted == act {
        past.over = nil
        let (one, again) = extra()
        return AsterShow(act: act, way: .stays, again: again, extra: one)
    }
    if case .uses = act, past.over == nil { past.over = now }
    if !wanted.urgent, !act.urgent {
        if act.works, now < since + AsterPast.least { return AsterShow(act: act, way: .stays, again: since + AsterPast.least) }
        // Between two steps the first one's act stays a while: it would flicker at every step otherwise.
        if wanted == .dots, let over = past.over, now < over + AsterPast.gap { return AsterShow(act: act, way: .stays, again: over + AsterPast.gap) }
    }
    past.take(wanted, now)
    var way = AsterShow.Way.comes, again = extra().1
    switch wanted {
    case .asks where past.hopped.map({ now >= $0 + AsterPast.once }) ?? true:
        way = .hops
        past.hopped = now
    case .finished: way = .hops
    case .failed:
        past.crossed = now
        past.broken = nil
        again = now + AsterPast.least
    default: break
    }
    return AsterShow(act: wanted, way: way, again: again)
}

private extension AsterPast {
    mutating func take(_ next: AsterAct, _ now: Moment) { (act, since, over, extras) = (next, now, nil, nil) }

    /// Takes in the failed steps of the turn that runs: a new one is to be shown, once in ten seconds at the most.
    mutating func look(for failures: [(id: String, thing: AsterThing?)], _ now: Moment) {
        // A later call of its kind put it right, or its turn is over.
        if let id = broken?.id, !failures.contains(where: { $0.id == id }) { broken = nil }
        let new = failures.first { !known.contains($0.id) }
        known.formUnion(failures.map(\.id))
        // Over the dots there is no thing that could have the cross.
        guard let new, let thing = new.thing, crossed.map({ now >= $0 + Self.calm }) ?? true else { return }
        broken = (new.id, thing)
    }
}

/// What the turn that runs does now, as far as an act needs it. The main conversation's own items alone count.
struct AsterStep {
    /// The newest call that runs, or whose input is still being written: what it works with, and whether it set agents to work.
    var runs = false
    var thing: AsterThing?
    var delegates = false
    var writes = false
    var thinks = false
    var compacts = false
    /// The failed calls that no later one of their kind put right, the last first.
    var failures: [(id: String, thing: AsterThing?)] = []

    static func of(_ turn: ChatTurn?, folder: String? = nil, _ past: inout AsterPast) -> AsterStep {
        var step = AsterStep(), newest = true
        guard let turn else { return step }
        for item in turn.items.reversed() where item.parent == nil {
            switch item.content {
            case .tool(let call) where !step.runs && (call.status == .running || call.status == .pending):
                step.runs = true
                step.thing = past.thing(item.id, call, folder)
                // One that only waits for them is as good as the one that started them.
                step.delegates = ChatToolWords.delegated(call) || call.name == "Workflow" || ChatToolWords.asides.contains(call.name)
            case .assistant(let text): if text.streaming { step.writes = true }
            case .thinking(let thinking): if thinking.streaming { step.thinks = true }
            case .compaction(let compaction): if newest, !compaction.done { step.compacts = true }
            default: break
            }
            // A line of the app's own, or a message sent meanwhile, may stand after a compaction that goes on.
            switch item.content {
            case .notice, .user: break
            default: newest = false
            }
        }
        step.failures = ChatFolds.failures(turn.items).compactMap { failure in
            guard case .tool(let call)? = turn.items.last(where: { $0.id == failure.id })?.content else { return (failure.id, nil) }
            // What never ran, as its question had no answer, says "Not run" and is no failure.
            return call.unanswered ? nil : (failure.id, past.thing(failure.id, call, folder))
        }
        return step
    }
}

extension AsterPast {
    /// What a call works with. Its arguments, which may say that a command is a step in the browser, are read once it runs: while
    /// it waits its row says less of it, and one that nothing is known of yet may still say more.
    fileprivate mutating func thing(_ id: String, _ call: ChatToolCall, _ folder: String?) -> AsterThing? {
        if let known = things[id] { return known }
        let thing = AsterThing.of(call, folder: folder)
        if thing != nil, call.inputState != .streaming, call.status != .pending { things[id] = thing }
        return thing
    }
}

extension AsterThing {
    /// The browser is asked first: its steps are of no kind, or a command, which may be several of them. So Aster shows what the
    /// step's row says.
    static func of(_ call: ChatToolCall, folder: String? = nil) -> AsterThing? {
        if !ChatMCPTool.steps(call, folder: folder).isEmpty { return .browser }
        // Another server's tool, whatever kind its harness gives it or guesses: nobody knows what it works with.
        guard ChatMCPTool.parts(call.name) == nil, !ChatToolWords.guessed(call) else { return nil }
        return switch call.kind {
        case .edit: .editing
        case .execute: .command
        case .read, .search, .fetch: .reading
        case .other: nil
        }
    }
}

extension AsterAct {
    /// What holds now, whatever was shown before: the first in the order. `broken`: a failed step that is still to be shown.
    static func holding(_ mood: SidebarMood, _ turn: AsterTurn, _ crew: AsterCrew, _ step: AsterStep, broken: AsterThing?, now: ContinuousClock.Instant) -> AsterAct {
        if mood == .waiting || crew.asks { return .asks }
        // Until the next message.
        if mood == .stopped || turn.failed, !turn.sends { return .wentWrong }
        if mood == .held || turn.held { return .waitsTurn }
        if step.compacts { return .compacts }
        if let broken { return .failed(broken) }
        if let thing = step.thing { return .uses(thing) }
        if turn.checks { return .uses(.command) }
        if step.writes { return .writes }
        // With no turn of its own any more it waits for them too. While the model itself thinks it doesn't.
        if !step.thinks, turn.awaits || step.delegates || turn.open == nil && crew.works { return .waitsForCrew }
        if turn.open != nil || turn.sends || [.working, .stuck].contains(mood) || mood == .starting && !turn.resumes { return .dots }
        if turn.finished != nil { return .finished }
        if mood.over || now >= turn.quiet + AsterPast.awake { return .asleep }
        return .rests
    }
}

/// For how long the person has had the tick before their eyes: with the app in front, this chat in the window, and the window in
/// view. After `long` it is seen, its hops included.
struct AsterTick: Sendable {
    static let long = Duration.seconds(4)
    private var turn: String?
    private var since: ContinuousClock.Instant?

    /// `turn`: the one whose tick shows, nil while none does. Returns whether it has now been seen, or when to look again.
    mutating func look(_ shown: String?, before eyes: Bool, now: ContinuousClock.Instant) -> (seen: Bool, again: ContinuousClock.Instant?) {
        guard let shown, eyes else { (turn, since) = (nil, nil); return (false, nil) }
        if turn != shown || since == nil { (turn, since) = (shown, now) }
        guard let since, now < since + Self.long else { (turn, since) = (nil, nil); return (true, nil) }
        return (false, since + Self.long)
    }
}

/// The turn whose tick the person has seen, and when.
struct AsterSeen: Equatable, Sendable {
    var turn: String
    var at: ContinuousClock.Instant
}

extension AsterTurn {
    /// What a chat in the Chat view tells of itself now.
    @MainActor static func of(_ conversation: ChatSessionController, activity: ChatActivity?) -> AsterTurn {
        let last = conversation.turns.last, open = conversation.transcript.openTurn, seen = conversation.tickSeen
        // A turn of the records, or one that a harness says again as it goes on, is not acted out: not its end, nor its failure.
        let own = last != nil && last?.id == conversation.endedHere
        // The program itself went, or was lost: that is always this run's.
        let gone = conversation.unfollowed != nil || { if case .ended(_?) = conversation.phase { true } else { false } }()
        // What a quit left in the queue goes only when the person says so.
        let sends = conversation.underway != nil || conversation.jumping != nil || conversation.queued.contains { !$0.kept }
        let quiet = seen.flatMap { $0.turn == last?.id ? max($0.at, conversation.heardAt) : nil } ?? conversation.heardAt
        let done = own && open == nil && activity == .done && last?.stop == .endTurn && seen?.turn != last?.id
        let steps = done ? last.map(Self.steps) ?? 0 : 0
        return AsterTurn(open: open, folder: conversation.folder, awaits: conversation.transcript.crew != nil, held: conversation.held != nil, sends: sends,
                         resumes: open == nil && last != nil && !sends && !conversation.opening, checks: conversation.holdsEnd,
                         failed: conversation.endsInFailure && (own || gone),
                         finished: done ? last?.id : nil, steps: steps, quiet: quiet)
    }
}
