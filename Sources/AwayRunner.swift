import Foundation

// Does what `AwayWatch` says, for one chat (Away.swift). What it needs of the app is in PickerState+Away.swift.

/// The chat as its time away works with it. It can look at it, stop it, start it again and send it on, and that is all: there
/// is no way here to answer a card, so none is ever answered because nobody came.
@MainActor protocol AwayChat: AnyObject {
    /// The conversation, by its harness's own name for it, once that is known.
    var session: String? { get }
    /// How many turns there are.
    var turns: Int { get }
    /// How many messages wait and go by themselves.
    var waiting: Int { get }
    /// What was switched on counts from a start of the program, and that has not been yet.
    var owes: Bool { get }
    /// Its program is only just starting, and nothing was sent to it yet. A look at the chat says that it works.
    var starting: Bool { get }
    /// How the chat is now. What it says of the proofs is asked of macOS at this moment, not remembered. `after`: how many turns
    /// there were as the last message went, and only a later one is the work of that. Nil: the newest is.
    func sight(after turns: Int?) -> AwaySight
    /// Stops the turn where it stands, and keeps what waits. Returns once it has ended, or its time for that is over: the start
    /// after it ends its program anyway.
    func cut() async
    /// Switches the limits on, and starts the program again on the same conversation where one runs. Why it can't be, else nil.
    func limit() async -> AwayEnd?
    /// Don't Ask in This Folder where that is switched on, and Ask First where the chat has it and it is switched off.
    func unask() async
    /// Sends something on. False: it did not go.
    func say(_ word: AwayWord) async -> Bool
    /// Stops the turn as Stop does, and returns once it has ended. What waits stays in the queue, and nothing of it goes by itself.
    func halt() async
    /// What waits stays in the queue, and nothing of it goes by itself.
    func keepQueue()
    /// Somebody is there again: what the app held back in the queue has Send beside it.
    func letGo()
    /// Ends the program and what the chat left running.
    func quit() async
    /// The mode from before.
    func backToMode()
}

/// What goes to the harness.
enum AwayWord: Equatable, Sendable {
    /// What the sheet said that it goes on with: the messages that wait, or what stands in the composer.
    case begin
    /// The app's own words, after a start in the middle.
    case goOn
    /// The same after an engine that came back; the person's message once more where nothing had come of it yet.
    case again
    /// The person came back while it was being started again: it goes on, and somebody is there.
    case seen
    /// What went wrong, this once, in one of the app's lines (`AloneSlip`).
    case tell(String)
}

/// One chat's time away, from Go On to its line. It writes down what it is about to do before it does it, and everything it
/// waits for has a limit, counted by the clock that stands still while the Mac sleeps.
@MainActor @Observable
final class AwayRunner: Identifiable {
    /// The app's side. Nothing has a value of its own where forgetting it would leave something on that must not be.
    struct Port {
        /// Whether the chat's engine answers.
        var answers: @MainActor () async -> Bool
        var mac: @MainActor () -> LaterMac
        var save: @MainActor (AwayRecord) throws -> Void
        /// The chat is on its own from now on, or no longer: the Mac stays awake for it, and it calls nobody. False: macOS did not
        /// take the hold.
        var hold: @MainActor (Bool) -> Bool
        /// It is over: the chat's line, and the one call.
        var over: @MainActor (AwayRecord, AwaySight) -> Void
        var moment: @MainActor () -> LaterMoment = { LaterMoment.now() }
        var pause: @MainActor (Duration) async -> Void = { try? await Task.sleep(for: $0) }
    }
    /// What keeps it from beginning, for the sheet.
    enum Trouble: Equatable {
        case unsaved
        case sleepy
        case end(AwayEnd)
        /// Its program takes long. The sheet waits on, or not.
        case slow

        func words(_ folder: String) -> String {
            switch self {
            case .unsaved: "This could not be written down, so nothing began. Look at the space on your disk."
            case .sleepy: "macOS did not let \(appName) keep the Mac awake, so nothing began."
            case .end(.unkept): "It could not be kept to \(folder), so nothing was sent."
            case .end(.online): "It could not be kept off the internet, so nothing was sent."
            case .end(.unsent(let why)): why.prefix(1).uppercased() + why.dropFirst() + ", so nothing was sent."
            case .end(let end): end.words()
            case .slow: "Its program hasn’t started yet."
            }
        }
    }

    /// How often the chat is looked at, and how often a step is.
    static let step = Duration.seconds(2), brisk = Duration.milliseconds(250)
    /// How often an engine that is away is asked, and how often the time is written down.
    static let engineStep: TimeInterval = 10, beat: TimeInterval = 60
    /// How long the sheet waits for the proofs before it says so, and how long a program that has started may be without them.
    static let soon: TimeInterval = 60, starting: TimeInterval = 120

    nonisolated let id: UUID
    private(set) var record: AwayRecord
    /// The limits hold for the program that is there.
    private(set) var counts = false
    private(set) var trouble: Trouble?
    /// It is on its way, and the sheet has closed.
    private(set) var begun = false
    /// Until when it waits for its engine, while that is away.
    private(set) var engineUntil: Date?

    @ObservationIgnored private let chat: any AwayChat
    @ObservationIgnored private let port: Port
    @ObservationIgnored private let names: (harness: String, engine: String, kept: Bool)
    @ObservationIgnored private var watch: AwayWatch
    @ObservationIgnored private let start: LaterMoment
    @ObservationIgnored private var before: Int?
    /// What went wrong on the way to a message, for the next look.
    @ObservationIgnored private var fault: AwayEnd?
    @ObservationIgnored private var limiting: Task<AwayEnd?, Never>?
    @ObservationIgnored private var waitsFrom: TimeInterval = 0
    @ObservationIgnored private var beaten: TimeInterval = 0
    /// The app stopped the turn for a start in the middle, and its word to go on hasn't gone. And that the person pressed Stop.
    @ObservationIgnored private var between = false
    @ObservationIgnored private var stopped = false
    /// Since when its program has been starting.
    @ObservationIgnored private var startsFrom: TimeInterval?

    /// `kept`: the chat is to be kept to its folder, by these limits or anyway.
    init(_ record: AwayRecord, chat: any AwayChat, harness: String, engine: String, kept: Bool, port: Port) {
        id = record.id
        self.record = record
        self.chat = chat
        self.port = port
        names = (harness, engine, kept)
        let now = port.moment()
        start = now
        watch = AwayWatch(until: record.until, limits: record.limits, kept: kept, counts: false, harness: harness, engine: engine, folder: record.project, at: now)
    }

    var on: Bool { record.end == nil }
    var until: Date { record.until }

    // MARK: From Go On

    /// Begins. Returns once the chat is on its own, and true: its message went, or its turn goes on. False: it is not, and `trouble`
    /// says why; everything is as it was, but for limits that were switched on by then.
    func begin() async -> Bool {
        do { try port.save(record) } catch {
            trouble = .unsaved
            record.end = .person
            return false
        }
        guard port.hold(true) else { return await fail(.sleepy, .person) }
        // One that doesn't ask now, and is to ask while nobody is there, does so at once.
        if !record.limits.unasked { await chat.unask() }
        // Of a turn that runs the program was started without the limits: they come at its end, or at its first card. A program that
        // only starts has none: taken for a turn, what stands in the composer would wait there all night.
        let runs = !chat.starting && Self.runs(chat.sight(after: nil).sight.doing)
        if !runs || !chat.owes {
            if chat.owes { if let end = await limit() { return await fail(.end(end), end) } } else if record.limits.unasked { await chat.unask() }
            guard on else { return false }
            if !runs || names.kept || record.limits.blocked {
                if let end = await prove(Self.soon, asks: true) { return await fail(.end(end), end) }
            }
            guard on else { return false }
            hold()
        }
        if !runs {
            before = chat.turns
            guard await chat.say(.begin) else { return await fail(.end(unsent), unsent) }
            guard on else { return false }
        }
        trouble = nil
        begun = true
        Task { await follow() }
        return true
    }
    /// Keep Waiting in the sheet.
    func waitOn() {
        waitsFrom = port.moment().awake
        if trouble == .slow { trouble = nil }
    }
    private func fail(_ trouble: Trouble, _ end: AwayEnd) async -> Bool {
        guard on else { return false }
        self.trouble = trouble
        await finish(end, quietly: true)
        return false
    }
    private static func runs(_ doing: LaterSight.Doing) -> Bool {
        switch doing { case .working, .checking, .asking: true; case .waiting, .resting, .gone: false }
    }
    private func hold() {
        counts = true
        watch.counts = true
    }
    private func limit() async -> AwayEnd? {
        if let limiting { return await limiting.value }
        let task = Task { [chat] in await chat.limit() }
        limiting = task
        defer { limiting = nil }
        return await task.value
    }

    /// Before each message of the chat's, whoever sends it: first what is still to be switched on, then, once its program is there, both
    /// proofs. Why it must not go, else nil. The queue goes on by itself at a turn's end, and so comes through here too.
    func beforeStart() async {
        guard on, chat.owes, fault == nil, !late else { return }
        if let end = await limit() { fault = end }
    }
    func beforeMessage() async -> String? {
        guard on else { return nil }
        if fault == nil, !late {
            fault = await prove(Self.starting, asks: false)
            if fault == nil { hold() } else if fault == .person { fault = nil }
        }
        // A turn that ends after the hour, or as the Mac wakes past it, has the queue go before anybody looks.
        if on, fault == nil, late { return "The hour you set has passed, so nothing was sent." }
        return fault.map { Trouble.end($0).words(record.project) }
    }

    private var slow: String { "\(names.harness) had not started after \(Int(Self.starting / 60)) min" }
    /// Whether its program has been starting for too long, as at a question behind the lock screen. It is ended then, so that nothing that waits
    /// for it goes hours later, and so is this.
    private func hangs() async -> Bool {
        guard AwayRule.start.holds, chat.starting else { startsFrom = nil; return false }
        let now = port.moment().awake, from = startsFrom ?? now
        startsFrom = from
        guard now - from >= Self.starting else { return false }
        await finish(.unsent(slow), quits: true)
        return true
    }
    /// Has the app's word go, and looks at the start it waits for meanwhile. Nil: it is over.
    private func goes(_ word: AwayWord) async -> Bool? {
        var said: Bool?
        Task { [chat] in
            let went = await chat.say(word)
            said = went
            if !went, !on { chat.letGo() }
        }
        let from = port.moment().awake
        while said == nil {
            await port.pause(Self.brisk)
            if said == nil, await hangs() { return nil }
            guard on else { return nil }
            // It started, and takes no message: whether a turn begins is for the looks to say, which see the hour too.
            if port.moment().awake - from >= 2 * Self.starting { return true }
        }
        return said
    }
    private var late: Bool { AwayRule.gate.holds && watch.past(port.moment()) }

    /// Why a message of the app's own did not go: most often the program did not start for it.
    private var unsent: AwayEnd { .unsent(chat.sight(after: nil).over ? "\(names.harness) did not start" : "its message did not go") }

    /// Waits until macOS says that everything wanted holds for the very process that is there. No way around it.
    private func prove(_ limit: TimeInterval, asks: Bool) async -> AwayEnd? {
        guard AwayRule.proof.holds else { return nil }
        waitsFrom = port.moment().awake
        var failed = 0
        while on {
            let now = chat.sight(after: nil)
            let kept = !names.kept || now.sight.proof == .holds, shut = !record.limits.blocked || now.sight.blocked && now.sight.proof != .nothing
            if kept, shut { return nil }
            // The fence's own refusal ends the start too. Any other start that fails is no word against the fence, and its card says why.
            if now.over { return names.kept && !now.failed ? .unkept(record.project) : .unsent("\(names.harness) did not start") }
            failed = now.sight.proof == .fails ? failed + 1 : 0
            if !asks, port.moment().date >= record.until { return .hour }
            // A program that has only just begun may be seen a moment before its fence is.
            if failed >= 12 { return names.kept ? .unkept(record.project) : .online }
            if port.moment().awake - waitsFrom >= limit {
                guard asks else { return names.kept ? .unkept(record.project) : .online }
                if trouble == nil { trouble = .slow }
                // Nobody waits for it at the sheet any more: the Mac may sleep.
                if AwayRule.start.holds, port.moment().awake - waitsFrom >= Self.starting { return .unsent(slow) }
            }
            await port.pause(Self.brisk)
        }
        return .person
    }

    // MARK: On its own

    private func follow() async {
        var askedAt: TimeInterval?
        while on {
            await port.pause(Self.step)
            guard on else { return }
            if let fault { return await finish(fault) }
            if await hangs() { return }
            let now = port.moment()
            var answers: Bool?
            if watch.waitsForEngine {
                if now.awake - (askedAt ?? now.awake) >= Self.engineStep { answers = await port.answers(); askedAt = port.moment().awake } else if askedAt == nil { askedAt = now.awake }
                guard on else { return }
            } else { askedAt = nil }
            let sight = chat.sight(after: before)
            note(sight, at: now)
            let next = watch.look(sight, waiting: chat.waiting, answers: answers, mac: port.mac(), at: port.moment())
            let waits = watch.waitsForEngine ? engineUntil ?? min(now.date + AwayWatch.enginePatience, record.until) : nil
            if waits != engineUntil { engineUntil = waits }
            switch next {
            case .nothing: break
            case .end(let end): return await finish(end, seen: sight)
            case .tell(let line) where Self.runs(sight.sight.doing):
                // It goes into the turn, after its step. One that doesn't is seen as that, once it goes in circles again.
                _ = await chat.say(.tell(line))
            case .resend, .tell:
                before = chat.turns
                let word: AwayWord = if case .tell(let line) = next { .tell(line) } else { .again }
                guard let went = await goes(word) else { return }
                guard went else { if late, fault == nil { continue }; return await finish(fault ?? unsent) }
            case .restart:
                // Interrupted first, so that the harness writes down where it was; then the start, the proofs, and only then the app's word.
                between = true
                await chat.cut()
                let end = await limit()
                if !AwayRule.between.holds, let end { return await finish(end) }
                // The person came back in these seconds. The app stopped the turn, so the app has it go on, but not after their Stop.
                guard on else {
                    if record.end == .person, !stopped, await chat.say(.seen) { return }
                    return chat.letGo()
                }
                if let end { return await finish(end) }
                before = chat.turns
                let said = await goes(.goOn)
                between = false
                guard let said else { return }
                guard said else { if late, fault == nil { continue }; return await finish(fault ?? unsent) }
            }
        }
    }
    /// Writes down what a crash would take: the conversation's name, what it asks, and that it was still at it.
    private func note(_ sight: AwaySight, at now: LaterMoment) {
        var next = record
        next.session = chat.session ?? next.session
        next.question = sight.sight.doing == .asking ? sight.sight.asks.map { TerminalText.plain($0, limit: 300) } : nil
        next.told = told
        let beat = now.awake - beaten >= Self.beat
        guard next != record || beat else { return }
        beaten = now.awake
        (next.seen, next.lasted, next.slept) = (now.date, now.clock - start.clock, watch.slept)
        record = next
        try? port.save(record)
    }

    // MARK: Its end

    /// The person is back, or has done something with the chat that ends it: the bar, Stop, another mode, a switch taken off.
    func back(stopped: Bool = false) {
        if stopped { self.stopped = true }
        Task { await ends() }
    }
    func ends() async { await finish(.person) }
    /// The app quits. Called before its chats are ended, whose ends are then no ends of theirs.
    func close() {
        guard on else { return }
        stamp(.closed)
        try? port.save(record)
        _ = port.hold(false)
    }

    private var told: [AloneTold]? { watch.tries.told.isEmpty ? nil : watch.tries.told }
    private func stamp(_ end: AwayEnd) {
        let now = port.moment()
        (record.end, record.ended, record.seen, record.lasted, record.slept) = (end, now.date, now.date, now.clock - start.clock, watch.slept)
        record.session = chat.session ?? record.session
        record.told = told
    }
    /// `quietly`: it never began, and the sheet says why. `quits`: its program is ended too, whatever the end.
    private func finish(_ end: AwayEnd, seen: AwaySight? = nil, quietly: Bool = false, quits: Bool = false) async {
        guard on else { return }
        let sight = seen ?? chat.sight(after: before)
        engineUntil = nil
        stamp(end)
        // The mode first: from here on the chat asks as it did, whatever still runs.
        chat.backToMode()
        try? port.save(record)
        if end.keeps { chat.keepQueue() } else if !between, AwayRule.between.holds { chat.letGo() }
        if end.stops { await chat.halt() }
        if end.quits || quits { await chat.quit() }
        _ = port.hold(false)
        if !quietly || record.fenced || record.blocked { port.over(record, sight) }
    }

    #if TESTING
    /// For the pictures: a chat that is on its own, with nothing that runs.
    func pretend(_ record: AwayRecord, counts: Bool, trouble: Trouble? = nil) {
        (self.record, self.counts, self.trouble, begun) = (record, counts, trouble, true)
    }
    #endif
}
