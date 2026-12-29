import Foundation

// Go On Without Me: the chat that is open goes on while nobody is there, in the folder it is in, until it is done or
// something ends it, and one line in the chat says afterwards how long it was on its own and why it stopped.
//
// This file has the values: what the person switched on for the time away, what is written down of it, how it can end, every
// word of the line, and the plain machine that says when it is over (`AwayWatch`). They do nothing and ask nothing, so that
// the checks drive whole nights through them. `AwayRunner.swift` does what they say, `AwaySheet.swift` draws the sheet, and
// `PickerState+Away.swift` is the app's side.
//
// Nobody sees it, so these rules hold:
//  - Nothing is allowed that the person did not allow in the sheet or before it. Not asking is off unless they switch it on.
//  - What was allowed for the time away ends with it: the chat goes back to the mode it had. What is kept with it for a crash is the
//    stricter of that mode and the one it is in: a looser one comes back only at an end, or by the person's hand.
//  - What was limited stays until the person takes it off. The app opens no fence and no internet by itself.
//  - A question is never answered in the person's place, not with yes and not with no.
//  - What went wrong it is told once, in the app's own line, before it ends for it (OneMoreTry.swift).
//  - No message goes under these limits before macOS has said of that very process that they hold (`LaterProof`).

/// The rules that a check has to fall without, one by one. Only the checks' program reads which are off.
enum AwayRule: String, CaseIterable {
    /// The proofs before a message goes, and while a turn runs.
    case proof
    /// The mode from before counts in what is kept with the chat, and is what it goes back to.
    case mode
    /// It ends at the hour, by the Mac's clock and by the time that has passed.
    case hour
    /// A question waits for two minutes and then ends it.
    case patience
    /// A turn is not stopped at a card while an agent of the chat is at work.
    case agents
    /// A chat in Plan stays there.
    case plan
    /// What waits is not sent after a turn that failed.
    case queue
    /// The messages that wait at the hour stay where they are.
    case kept
    /// Nothing calls the person while it is on.
    case silent
    /// Only a lost connection is tried again, and only so often.
    case connection
    /// What the person is still writing stays in the composer.
    case draft
    /// What was limited stays.
    case limits
    /// The mode from before comes back only once it is over, its turn stopped.
    case over
    /// Nor while a card waits, which a mode that doesn't ask would answer.
    case card
    /// From its end on what is kept with the chat is the mode that its composer shows.
    case shown
    /// Back in the seconds of a start in the middle: the turn goes on, and nothing of the queue is left standing.
    case between
    /// Nothing goes once the hour has come, whatever is proved.
    case gate
    /// A program that is still starting after two minutes ends it.
    case start
    /// The program that is on its way out has no say in the mode that the next one begins in.
    case next
    /// What a press begins is read at the press, and not brought along from a drawing.
    case press
    /// While it is on its own, the stricter of that one and the one from before is kept.
    case stricter
    /// It is told once what went wrong before it ends for it, in a task of Run Later too.
    case oneMore
    /// A turn whose last tool call stands in the reply as text isn't done.
    case unrun

    #if TESTING
    nonisolated(unsafe) static var off = Set((ProcessInfo.processInfo.environment["SHELLSTAR_AWAY_WITHOUT"] ?? "").split(separator: ",").compactMap { AwayRule(rawValue: String($0)) })
    var holds: Bool { !Self.off.contains(self) }
    #else
    var holds: Bool { true }
    #endif
}

// MARK: What the person switched on

/// The two switches of the sheet.
struct AwayLimits: Equatable, Sendable, Codable {
    /// Don't ask in the project's folder: the chat is in Don't Ask in This Folder, kept to it.
    var unasked = false
    var blocked = true
}

/// When it stops at the latest. A length follows the clock while the sheet is open; 07:00 is 07:00.
enum AwayUntil: Hashable, Sendable {
    case after(hours: Int)
    case at(hour: Int)

    static let lengths = [1, 2, 4, 8, 12]
    static let morning = 7
    /// The evening and the night, when the morning is what a person means: from 18:00 until before 03:00.
    static func evening(_ now: Date, _ calendar: Calendar) -> Bool {
        let hour = calendar.component(.hour, from: now)
        return hour >= 18 || hour < 3
    }
    /// How the sheet opens: at 07:00 in the evening, else 8 hours from now.
    static func opening(_ now: Date, _ calendar: Calendar = .current) -> AwayUntil { evening(now, calendar) ? .at(hour: morning) : .after(hours: 8) }

    /// The moment. An hour that is more than half a day and an hour ahead is not the next morning any more, as in a sheet that was
    /// left open until after it: then it is 8 hours from now.
    func date(_ now: Date, _ calendar: Calendar = .current) -> Date {
        switch self {
        case .after(let hours): return now + TimeInterval(hours) * 3_600
        case .at(let hour):
            guard let next = LaterSettings.next(hour, after: now, calendar: calendar), next.timeIntervalSince(now) <= 13 * 3_600 else { return now + 8 * 3_600 }
            return next
        }
    }
    /// What is offered, the soonest first. `chosen` stays in the list while it is what is chosen.
    static func choices(_ now: Date, chosen: AwayUntil, _ calendar: Calendar = .current) -> [AwayUntil] {
        var all = lengths.map { AwayUntil.after(hours: $0) }
        if evening(now, calendar) || chosen == .at(hour: morning) { all.append(.at(hour: morning)) }
        return all.sorted { $0.date(now, calendar) < $1.date(now, calendar) }
    }
    /// "In 8 Hours, at 06:41", "At 07:00".
    func title(_ now: Date, _ clock: LaterClock) -> String {
        let time = clock.time(date(now, clock.calendar))
        return switch self { case .after(let hours): "In \(hours) Hour\(hours == 1 ? "" : "s"), at " + time; case .at: "At " + time }
    }
}

// MARK: What is written down

/// One time away, as `away.json` has it: written before anything is switched, so that after a crash the chat's line can say
/// what happened.
struct AwayRecord: Identifiable, Equatable, Sendable, Codable {
    var id = UUID()
    var folder: String
    var harness: String
    /// The conversation, by its harness's own name for it, once that is known.
    var session: String?
    var since: Date
    var until: Date
    /// The mode the chat was in, which it goes back to.
    var before: String
    var limits = AwayLimits()
    /// What was not on before, and stays on afterwards until the person puts it back.
    var fenced = false, blocked = false
    /// Keep to This Folder was off for this chat alone, whatever its project says: so it is again once it is put back.
    var apart = false
    /// The person has gone on with the chat since: its line needs not come again. What is still on from it stays offered.
    var passed: Bool?
    /// When the chat was last looked at. After a crash nobody knows more.
    var seen: Date
    var end: AwayEnd?
    var ended: Date?
    var slept: [LaterResult.Sleep] = []
    /// What it asked, while that waits.
    var question: String?
    /// What it was told once, and went on.
    var told: [AloneTold]?

    var project: String { Project(path: folder).name }
    /// How long it was on, by a clock that nobody can put forward or back. The Mac's sleep counts.
    var lasted: TimeInterval = 0

    /// Whether the app could have written it.
    var sound: Bool {
        folder.hasPrefix("/") && printable(folder) && Harness.valid(harness) && (session.map(KeptChat.named) ?? true)
            && !before.isEmpty && before.count <= 100 && printable(before)
    }
    /// The same as the app finds it when it starts: whatever was on ran in another process. Nothing goes on by itself.
    func recovered() -> AwayRecord {
        guard end == nil else { return self }
        var record = self
        record.end = .closed
        record.ended = max(seen, since)
        return record
    }
}

/// `away.json`. Only the person's own account can read it: a question may have anything in it.
enum AwayFile {
    static let name = "away.json"
    /// No more than this many chats' lines are kept.
    static let most = 50

    private struct Raw: Decodable {
        struct Entry: Decodable {
            var record: AwayRecord?
            init(from decoder: Decoder) throws { record = try? AwayRecord(from: decoder) }
        }
        var records: [Entry]
    }
    private struct Whole: Encodable { var records: [AwayRecord] }

    /// What makes no sense in it is left out, and one that can't be read at all is put aside. Nothing here starts anything.
    static func read(_ file: URL) -> [AwayRecord] {
        guard fm.fileExists(atPath: file.path) else { return [] }
        guard let data = try? Data(contentsOf: file), let raw = try? JSONDecoder().decode(Raw.self, from: data) else {
            Store(file.deletingLastPathComponent()).putAside(file.lastPathComponent)
            return []
        }
        var seen = Set<UUID>()
        return raw.records.compactMap(\.record).filter { $0.sound && seen.insert($0.id).inserted }.suffix(most).map {
            var record = $0
            record.question = $0.question.map { TerminalText.plain($0, limit: 300) }
            return record
        }
    }
    static func write(_ records: [AwayRecord], to file: URL) throws { try LaterFile.put(Whole(records: Array(records.suffix(most))), to: file, name: name) }
}

// MARK: How it ends

/// What the project's check says of the work at its end.
enum AwayCheck: Equatable, Sendable, Codable {
    /// It ran after the last change and passed, and the tests were left alone.
    case passed(String)
    case testsChanged(String)
    /// It ended well, and its own output speaks against it.
    case doubtful(String)
    case failing(String, tries: Int)
    /// No check says whether it works.
    case none

    /// `since`: a run from before says nothing of this work.
    static func of(_ rest: LaterSight.Rest, since: Date) -> AwayCheck {
        guard let run = rest.check, run.began.map({ $0 >= since }) ?? true else { return .none }
        let name = run.check.name
        switch run.state {
        case .passed: return !run.tests.isEmpty ? .testsChanged(name) : run.contradicted || !run.clean ? .doubtful(name) : .passed(name)
        case .failed: return .failing(name, tries: rest.tries)
        default: return .none
        }
    }
    var words: String {
        switch self {
        case .passed(let name): "Done, and \(name) passed."
        case .testsChanged(let name): "\(name) passed, but tests changed."
        case .doubtful(let name): "\(name) passed, but its output speaks against it."
        case .failing(let name, 0): "\(name) fails."
        case .failing(let name, let tries): "\(name) still fails after \(tries == 1 ? "1 try" : "\(tries) tries")."
        case .none: "Done, not checked."
        }
    }
}

/// Why the chat is no longer on its own.
enum AwayEnd: Equatable, Sendable, Codable {
    /// Its turn ended well, nothing waits, and its check is over.
    case done(AwayCheck)
    /// It asked, and nobody answered. The card is there. `because`: why it asked at all, where something of it was not kept.
    case asks(because: String?)
    /// The hour the person set.
    case hour
    /// As much time had passed as there was until then, and the Mac's clock says another hour: it was put back meanwhile.
    case time(minutes: Int)
    /// The Mac slept past it, and until when.
    case slept(Date)
    case circles(String)
    /// The engine did not answer for so many minutes, or went away again and again.
    case engine(String, minutes: Int)
    case engineAgain(String, times: Int)
    /// The turn ended in another error: its card's own title.
    case error(String)
    /// The last tool call stands in the reply as text, once more: nothing of it ran.
    case unrun
    /// The harness's program went by itself.
    case ended(String)
    case mac(LaterStop)
    /// macOS did not say that it is kept to its folder, or off the internet.
    case unkept(String)
    case online
    /// Its message did not begin a turn, or did not go: why, in a sentence's end.
    case unsent(String)
    /// The app quit, or crashed.
    case closed
    /// The person was back, or closed the chat.
    case person

    func words(_ clock: LaterClock = LaterClock()) -> String {
        switch self {
        case .done(let check): check.words
        case .asks(nil): "Then it had to ask you."
        case .asks(let why?): "Then it had to ask, as \(why)."
        case .hour: "Stopped at the hour you set."
        case .time(let minutes): "Stopped after the \(LaterClock.length(TimeInterval(minutes * 60))) you set."
        case .slept(let date): "Then the Mac slept until \(clock.time(date)), past the hour you set."
        case .circles(let what): "Stopped: \(what)."
        case .engine(let name, let minutes): "Stopped: \(name) did not answer for \(minutes) min."
        case .engineAgain(let name, let times): "Stopped: \(name) went away \(times) times."
        case .error(let title): "Stopped: \(title.hasSuffix(".") ? String(title.dropLast()) : title)."
        case .unrun: "Stopped: \(AloneSlip.unrunEnd)."
        case .ended(let name): "\(name) ended by itself."
        case .mac(let stop): "Stopped: \(stop.words(clock))."
        case .unkept(let folder): "It did not go on: it could not be kept to \(folder)."
        case .online: "It did not go on: it could not be kept off the internet."
        case .unsent(let why): "It did not go on: \(why)."
        case .closed: "Then \(appName) was closed."
        case .person: ""
        }
    }
    /// Its turn is stopped, as by Stop.
    var stops: Bool {
        switch self { case .hour, .time, .slept, .circles, .engine, .mac, .unkept, .online: true; default: false }
    }
    /// Its program is ended too: it is not held as the person was told.
    var quits: Bool { self == .online || { if case .unkept = self { true } else { false } }() }
    /// What waits in the queue stays there until the person sends it.
    var keeps: Bool {
        switch self {
        case .hour, .time, .slept, .circles, .mac, .unkept, .online, .engine, .engineAgain, .error, .unrun, .unsent: true
        case .done, .asks, .ended, .closed, .person: false
        }
    }
    /// Whether it calls the person, once.
    var calls: Bool { self != .person && self != .closed }

    #if TESTING
    /// One of each, for the checks and the pictures: a new one can't be forgotten there.
    static let samples: [AwayEnd] = [.done(.passed("npm test")), .done(.testsChanged("npm test")), .done(.doubtful("npm test")), .done(.failing("npm test", tries: 3)), .done(.none), .asks(because: nil),
                                     .asks(because: "vite runs outside its folder"), .hour, .slept(Date(timeIntervalSince1970: 1_798_005_720)), .circles("the same failing command 5 times"), .engine("oMLX", minutes: 30),
                                     .engineAgain("oMLX", times: 4), .error("The prompt is too long for this Mac's memory"), .ended("Claude Code"), .mac(.unplugged(Date(timeIntervalSince1970: 1_797_980_000))),
                                     .unkept("coffee-store"), .online, .unsent("its turn did not begin"), .closed, .person,
                                     .time(minutes: 480), .unrun]
    var sample: Int {
        switch self {
        case .done(.passed): 0; case .done(.testsChanged): 1; case .done(.doubtful): 2; case .done(.failing): 3; case .done(.none): 4
        case .asks(nil): 5; case .asks: 6; case .hour: 7; case .slept: 8; case .circles: 9; case .engine: 10; case .engineAgain: 11; case .error: 12
        case .ended: 13; case .mac: 14; case .unkept: 15; case .online: 16; case .unsent: 17; case .closed: 18; case .person: 19; case .time: 20; case .unrun: 21
        }
    }
    #endif
}

/// The words of the line at the end of the conversation.
enum AwayWords {
    /// "On its own from 22:41 to 02:14. Then it had to ask you." Nil when it was on for less than a minute and nothing went wrong.
    static func line(_ record: AwayRecord, _ clock: LaterClock = LaterClock()) -> String? {
        guard let end = record.end, let ended = record.ended else { return nil }
        let why = end.words(clock)
        guard record.lasted >= 60 || { if case .slept = end { true } else { false } }() else {
            // How long is known to the minute only: a crash leaves the last time that was written down.
            return end == .closed ? "On its own from \(clock.time(record.since)). " + why : end.stops || end.keeps ? why : nil
        }
        // It slept over the hour: until then it was at work, and not until it woke.
        var to = ended, naps = record.slept
        if case .slept = end, let last = naps.popLast() { to = last.from }
        var words = "On its own from \(clock.time(record.since)) to \(clock.time(to))."
        if !naps.isEmpty { words += " The Mac slept from " + naps.map { clock.time($0.from) + " to " + clock.time($0.to) }.joined(separator: " and from ") + "." }
        for one in record.told ?? [] { words += " " + one.words(clock) + "." }
        if !why.isEmpty { words += " " + why }
        if end == .closed, let asked = record.question { words += " It had asked: “\(asked)”" }
        return words
    }
    /// "Still kept to coffee-store, internet blocked." Nil when nothing that was added is still on. After a start of which macOS did not
    /// say that it holds, only that it is set.
    static func still(kept folder: String?, blocked: Bool, after end: AwayEnd? = nil) -> String? {
        if end == .online || { if case .unkept = end { true } else { false } }() {
            let set = (folder.map { ["kept to \($0)"] } ?? []) + (blocked ? ["internet blocked"] : [])
            return set.isEmpty ? nil : "Still set: " + set.joined(separator: ", ") + "."
        }
        return switch (folder, blocked) {
        case (let folder?, true): "Still kept to \(folder), internet blocked."
        case (let folder?, false): "Still kept to \(folder)."
        case (nil, true): "The internet is still blocked."
        case (nil, false): nil
        }
    }
    static let putBack = "Put Back"
    /// Under the pointer in the bar, while it is on. `counts`: what was switched on holds already.
    static func bar(_ record: AwayRecord, counts: Bool, folder: String, _ clock: LaterClock = LaterClock()) -> String {
        let until = "Works without you until \(clock.time(record.until)). "
        // One that didn't ask before, or asks as its harness decides, does so again: by the mode's own meaning, as each harness has its name for it.
        let before = ChatPermission(rawValue: record.before), modes = record.harness == "pi" ? PiChat.modes : AcpHarness.modes(record.harness)
        let asks = AcpHarness.reach(before, in: modes, harness: record.harness).map { AcpHarness.reaches[$0] }.map { [.ask, .acceptEdits, .plan].contains($0) } ?? false
        let back = !record.limits.unasked || before == .inFolder ? nil : asks ? "it asks again" : "it’s in \(AcpHarness.modeName(before, in: modes, harness: record.harness)) again"
        guard !counts else { return until + "Click when you’re back: " + (back.map { $0 + ", and the Mac may sleep." } ?? "the Mac may sleep then.") }
        let limits = [record.fenced ? "kept to \(folder)" : nil, record.blocked ? "without the internet" : nil].compactMap { $0 }.joined(separator: " and ")
        return until + (back != nil && asks ? "This turn still asks; after it" : "This turn goes on as it is; after it") + " the chat starts again, \(limits). Click to call it off."
    }

    // MARK: To the model

    /// The app's own message after a start in the middle of a turn, and after an engine that came back.
    static let again = "You were stopped only so that you could be started again. Nothing was refused. Go on from where you stopped."
    static var goOn: String { again + "\n\n" + LaterTask.alone }
    /// Whether a message is that one, or tells what went wrong (`AloneSlip`): nobody wrote it. Other lines of the app's may stand after it, as
    /// of servers that ended.
    static func isOne(_ text: String) -> Bool { (text.hasPrefix(again) || AloneSlip.of(text) != nil) && ChatUndo.parted(text).text.isEmpty }
    /// Whether a line is one of these, for the bubble (`ChatUndo.parted`), and what the bubble says of it.
    static func tells(_ line: Substring) -> Bool { line == again || line == LaterTask.alone || AloneSlip.lines[String(line)] != nil }
    static func caption(_ lines: Substring) -> String? {
        lines.hasPrefix(again) ? "\(appName) told it to go on" : lines == LaterTask.alone ? "Told that nobody can answer" : AloneSlip.of(String(lines))?.caption()
    }
    /// The person's message with the line that nobody can answer.
    static func told(_ text: String) -> String { text.isEmpty ? LaterTask.alone : text + "\n\n" + LaterTask.alone }
}

// MARK: The chat on its own

/// The chat at one moment, as Run Later sees one, and what only this needs to know.
struct AwaySight: Equatable, Sendable {
    var sight: LaterSight
    /// The card that waits is one that Don't Ask in This Folder would answer.
    var allowed = false
    /// An agent of the chat is still at work; and the card is an agent's own.
    var agents = false, agentAsks = false
    /// The last turn ended because the engine did not answer, and for nothing else.
    var lost = false
    /// The turn runs, and the last its harness said is that the engine did not answer and that it tries again.
    var retries = false
    /// The program has gone. `failed`: it did not start, and not because of its fence.
    var over = false, failed = false
    /// The last turn's error, as its card's title says it.
    var problem: String?
    /// A message of the person's waits, and would be read before a word of the app's.
    var waits = false

    init(_ sight: LaterSight, allowed: Bool = false, agents: Bool = false, agentAsks: Bool = false, lost: Bool = false, retries: Bool = false, over: Bool = false, problem: String? = nil) {
        self.sight = sight
        self.allowed = allowed
        self.agents = agents
        self.agentAsks = agentAsks
        self.lost = lost
        self.retries = retries
        self.over = over
        self.problem = problem
    }
}

/// Says when the chat is no longer on its own, and what has to be done before. A plain value: it is shown the chat every two
/// seconds, with the clocks, and answers with the first reason it finds. The order is the order of the questions: gone, the
/// proofs, the hour, the Mac, circles, what it asks, the engine, done.
struct AwayWatch: Equatable, Sendable {
    enum Step: Equatable, Sendable {
        case nothing
        /// The turn stands at a card that the limits would answer, and they count from a start: it is stopped there, where nothing
        /// of the step has run, and started again.
        case restart
        /// The engine is back: the work goes on.
        case resend
        /// It is told what went wrong, this once, with this line (`AloneSlip`).
        case tell(String)
        case end(AwayEnd)
    }
    /// How long a question waits for a person who may still be there.
    static let patience = LaterWatch.patience
    /// How long the engine may be away, in time awake, and how often it may come back.
    static let enginePatience: TimeInterval = 1_800
    static let returns = 3
    static var engineMinutes: Int { Int(enginePatience / 60) }

    let until: Date
    let limits: AwayLimits
    let harness: String, engine: String, folder: String
    /// The chat is to be kept to its folder, by these limits or anyway.
    let kept: Bool
    /// The limits hold for the program that is there: their proofs are asked with every look.
    var counts: Bool
    private(set) var slept: [LaterResult.Sleep] = []
    private(set) var tries = AloneTries()
    private(set) var back = 0
    private let began: LaterMoment
    private var last: LaterMoment
    private var doing: LaterSight.Doing?
    private var asked: TimeInterval = 0, idle: TimeInterval = 0, absent: TimeInterval = 0
    /// Since when the engine has been away, by the time awake.
    private var away: TimeInterval?
    /// The last look could not prove the limits.
    private var doubt: AwayEnd?
    private var mac = LaterNight(tasks: [])

    init(until: Date, limits: AwayLimits, kept: Bool, counts: Bool, harness: String, engine: String, folder: String, at now: LaterMoment) {
        (self.until, self.limits, self.kept, self.counts) = (until, limits, kept, counts)
        (self.harness, self.engine, self.folder) = (harness, engine, folder)
        (began, last) = (now, now)
    }

    /// The hour has come: by the Mac's clock, whatever its time zone, or because as much time has passed as there was until then. A
    /// clock that is put forward ends it, and one that is put back does not make the night longer.
    private func due(_ now: LaterMoment, slept from: Date?) -> AwayEnd? {
        guard AwayRule.hour.holds else { return nil }
        let length = until.timeIntervalSince(began.date)
        guard now.date >= until else { return now.clock - began.clock >= length ? .time(minutes: Int((length / 60).rounded())) : nil }
        return from.map { $0 < until } == true ? .slept(now.date) : .hour
    }

    /// Whether the hour has come. The next look says so, and with which words.
    func past(_ now: LaterMoment) -> Bool { due(now, slept: nil) != nil }

    /// `waiting`: how many messages wait and go by themselves. `answers`: whether the engine does, where that was asked.
    mutating func look(_ seen: AwaySight, waiting: Int, answers: Bool?, mac now: LaterMac, at moment: LaterMoment) -> Step {
        let sight = seen.sight, passed = max(0, moment.awake - last.awake), before = doing
        let napped = moment.clock - last.clock - passed >= LaterWatch.nap ? last.date : nil
        if let napped { slept.append(.init(from: napped, to: moment.date)) }
        asked = before == .asking && sight.doing == .asking ? asked + passed : 0
        absent = before != nil && counts && sight.proof == .nothing && Self.busy(sight.doing) ? absent + passed : 0
        last = moment
        doing = sight.doing
        tries.look(sight, at: moment.date)

        if sight.doing == .gone { return .end(.person) }
        // Twice, as a program that has just ended may still be listed.
        let wrong: AwayEnd? = !counts || !AwayRule.proof.holds ? nil : kept && sight.proof == .fails ? .unkept(folder) : limits.blocked && !sight.blocked ? .online : nil
        if let wrong, doubt != nil { return .end(wrong) }
        doubt = wrong
        if let end = due(moment, slept: napped) { return .end(end) }
        mac.look(now, at: moment.date)
        if let stop = mac.stop { return .end(.mac(stop)) }
        // One that asks is told nothing: its question waits, as any other.
        if let stuck = sight.stuck, stuck.ends, sight.doing != .asking || !tries.open(.circles) {
            guard let line = AloneSlip.line(stuck), tries.takes(.circles, yours: seen.waits, at: moment.date) else { return .end(.circles(LaterWatch.words(stuck))) }
            return .tell(line)
        }
        if sight.doing == .asking {
            let starts = limits.unasked && !counts && seen.allowed
            if starts, !seen.agents || !AwayRule.agents.holds { return .restart }
            // The agents end first. One that asks itself would never end.
            if starts, !seen.agentAsks { return .nothing }
            return asked >= Self.patience && AwayRule.patience.holds ? .end(.asks(because: sight.because)) : .nothing
        }
        if absent >= LaterWatch.gap { return .end(.ended(harness)) }
        guard case .resting(let rest) = sight.doing else {
            idle = 0
            // A harness may try its engine again by itself for hours. That is waited for as long as for a turn that was lost.
            guard seen.retries, answers != true, AwayRule.connection.holds else { away = nil; return .nothing }
            let since = away ?? moment.awake
            away = since
            return moment.awake - since >= Self.enginePatience ? .end(.engine(engine, minutes: Self.engineMinutes)) : .nothing
        }
        // At rest in two looks: between a turn, its check and what goes on there may be a moment with nothing in it.
        let twice = before == sight.doing && wrong == nil
        if seen.over { return twice ? .end(.ended(harness)) : .nothing }
        guard rest.turn != nil else {
            idle += passed
            return idle >= LaterWatch.gap ? .end(.unsent("its turn did not begin")) : .nothing
        }
        idle = 0
        switch rest.stop {
        case .error where seen.lost || !AwayRule.connection.holds:
            let since = away ?? moment.awake
            away = since
            if answers == true {
                guard back < Self.returns || !AwayRule.connection.holds else { return .end(.engineAgain(engine, times: back + 1)) }
                back += 1
                away = nil
                return .resend
            }
            return moment.awake - since >= Self.enginePatience ? .end(.engine(engine, minutes: Self.engineMinutes)) : .nothing
        case .error, .maxTokens, .refusal:
            guard twice else { return .nothing }
            if rest.stop == .maxTokens, tries.takes(.cut, yours: seen.waits, at: moment.date) { return .tell(AloneSlip.cutLine) }
            return .end(.error(seen.problem ?? "the turn ended in an error"))
        // Nobody of the app's stopped it: whoever did is there.
        case .cancelled: return twice ? .end(.person) : .nothing
        case .endTurn:
            guard twice, waiting == 0, !seen.agents else { return .nothing }
            guard AloneSlip.of(rest) == .unrun else { return .end(.done(.of(rest, since: began.date))) }
            return tries.takes(.unrun, at: moment.date) ? .tell(AloneSlip.unrunLine) : .end(.unrun)
        }
    }
    /// Whether the engine has to be asked: the last turn was lost with it, or this one stands at trying it again.
    var waitsForEngine: Bool { away != nil }

    private static func busy(_ doing: LaterSight.Doing) -> Bool {
        switch doing { case .working, .checking: true; default: false }
    }
}
