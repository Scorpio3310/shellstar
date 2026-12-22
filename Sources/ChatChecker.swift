import Foundation

/// Joins a project's check to one conversation: runs it after a turn that changed files, keeps what came of it by turn,
/// and sends failures back while the loop says so (`CheckLoop`). One for each conversation in the Chat view.
///
/// It knows of the conversation only what its `Port` says, so that the checks drive it without a harness. The
/// conversation tells it that a turn ended (`turnEnded`), that the person sent something (`personSent`), that a message of
/// the app's was taken back before it went (`withdrawn`), that a turn was undone (`undone`), and that it closed (`close`).
@MainActor @Observable
final class ChatChecker {
    /// What the conversation says and does for its check. Nothing has a value of its own where forgetting it would run
    /// something that must not run.
    struct Port {
        /// The project's check as it is saved now, also one that is off.
        var check: @MainActor () -> ProjectCheck?
        var folder: @MainActor () -> String
        /// Whether the person trusts the folder. Where they don't yet, nothing runs.
        var trusted: @MainActor () -> Bool
        /// What holds the chat, for its check to run inside too.
        var fence: @MainActor () async -> CheckFence
        /// Whether a turn is at work: the files change under a check that begins now.
        var busy: @MainActor () -> Bool
        /// What of the person's stands in the way of a message by itself, asked as a failure comes in.
        var held: @MainActor () -> CheckLoop.Hold?
        /// Sends the app's own message. False when it could not go. `asked`: the person pressed for it, and a program that is
        /// not there starts for it as for any message of theirs. By itself none does.
        var send: @MainActor (_ text: String, _ asked: Bool) async -> Bool
        /// Stops the turn that runs.
        var interrupt: @MainActor () -> Void
        /// A run has ended: the moment for the picture of what the check itself wrote, which belongs to the turn.
        var after: @MainActor (_ turn: String) async -> Void = { _ in }
        /// The end of a turn that was held back (see `turnEnded`) can be told now. With a reason, the loop ended.
        var settled: @MainActor (CheckLoop.End?) -> Void = { _ in }
        /// The person ran it by hand and it passed: what was told of an earlier failure is no longer so.
        var passed: @MainActor () -> Void = {}
    }
    /// A turn that has just ended.
    struct Turn {
        var id: String
        var stop: ChatTurn.Stop
        /// The files it changed, by their paths. Empty when it changed none, and while they are not known yet.
        var changed: [String] = []
        /// It only planned.
        var plan = false
        /// A message of the person's waits and goes now.
        var waits = false
        /// The harness still has something at work in the background.
        var background = false
        /// The chat may be going in circles.
        var stuck = false
    }

    private(set) var runs: [String: CheckRun] = [:]
    /// The turn with the newest run. Only its line has buttons: a run is about the folder as it is now, and an older
    /// turn's card would say something of files that have changed since.
    private(set) var newest: String?
    private(set) var loop = CheckLoop()
    /// How the last loop ended, until the person puts it away or goes on.
    private(set) var ended: CheckLoop.End?

    @ObservationIgnored private let port: Port
    @ObservationIgnored private let runner: CheckRunner
    /// Ends the run that is at work.
    private var stop: CheckStop?
    /// Turns that have ended and whose files are not known yet, and messages with a failure that are about to go.
    private var looking = 0
    private var sending = 0
    /// Counts the person's messages. What was begun before the last one no longer sends anything.
    @ObservationIgnored private var story = 0
    /// Files changed, and no check has seen them yet: the one after that turn did not run, or was stopped by a message.
    @ObservationIgnored private var owed = false
    /// A turn was undone, and no check has run since.
    @ObservationIgnored private var outdated = false
    /// The tests changed since the person's last message. A turn that weakened them and failed is followed by one that
    /// passes, and that pass is not green either.
    @ObservationIgnored private var tests: [String] = []
    /// The end of a turn waits to be told until the check has been.
    @ObservationIgnored private var holding = false
    @ObservationIgnored private var closed = false
    /// Which try each message was, by its text.
    private var sent: [String: (number: Int, of: Int)] = [:]
    /// The turns whose failure went back by itself.
    private var returned: Set<String> = []
    /// How many runs each turn's line has had.
    private var count: [String: Int] = [:]
    /// The ids that turns have now, by the ones they had when something of theirs began (see `renamed`).
    @ObservationIgnored private var names: [String: String] = [:]

    init(port: Port, runner: CheckRunner) {
        self.port = port
        self.runner = runner
    }

    // MARK: What the conversation says

    /// A turn ended, and what it changed is known only a moment later: `changed` waits for it. The answer is as for a turn
    /// whose files are known, and stands until they are: a turn that changed nothing is told as any other then.
    @discardableResult
    func turnEnded(_ turn: Turn, changed: @escaping @MainActor () async -> [String]) -> Bool {
        guard !closed else { return false }
        guard let check = port.check(), check.sound, check.on else { return over(.gone) }
        let story = story
        /// What is known of its files counts also where no check follows: the one after the next turn sees to them.
        func note(_ files: [String]) { self.note(files, check) }
        looking += 1
        if let why = Self.reason(turn) {
            Task {
                note(await changed())
                looking -= 1
            }
            return over(why)
        }
        holding = (loop.going ? loop.tries : check.tries) > 0 && loop.end == nil
        Task { [weak self] in
            let files = await changed()
            guard let self else { return }
            looking -= 1
            guard !closed else { return }
            // The person wrote meanwhile, or the harness went on by itself: this turn is not the last any more.
            guard story == self.story, !port.busy() else { return note(files) }
            let held = holding
            var turn = turn
            turn.changed = files
            if !turnEnded(turn), held { port.settled(ended) }
        }
        return holding
    }
    private func note(_ files: [String], _ check: ProjectCheck) {
        if !files.isEmpty { owed = true }
        for path in CheckTests.among(files, folder: port.folder(), command: check.command) where !tests.contains(path) { tests.append(path) }
    }
    /// Why nothing runs after a turn, whatever it changed.
    private static func reason(_ turn: Turn) -> CheckLoop.End? {
        if turn.waits { return .queued }
        switch turn.stop {
        case .endTurn: break
        case .cancelled: return .stopped
        case .maxTokens, .refusal, .error: return .turnFailed
        }
        return turn.plan ? .unchanged : turn.background ? .background : nil
    }

    /// A turn ended. Runs the check when it is due. True: the end of the turn is not to be told yet, neither as a mark
    /// nor as a notification, because a failure would go back by itself. `Port.settled` says when.
    @discardableResult
    func turnEnded(_ turn: Turn) -> Bool {
        guard !closed else { return false }
        guard let check = port.check(), check.sound, check.on else {
            if !turn.changed.isEmpty { owed = true }
            return over(.gone)
        }
        note(turn.changed, check)
        if let why = Self.reason(turn) { return over(why) }
        guard owed else { return over(.unchanged) }
        // Its check runs all the same, but nothing follows from it by itself.
        if turn.stuck { over(.stuck) }
        if !loop.going, loop.end == nil, loop.sent == 0 { loop.begin(tries: check.tries) }
        start(check, on: turn.id, byPerson: false)
        holding = loop.tries > 0 && loop.end == nil
        return holding
    }

    /// The person sent a message of their own. A check at work ends, since the files are about to change under it, and
    /// runs after that turn. Not for the messages that go through `Port.send`.
    func personSent() {
        story += 1
        if stop != nil {
            stop?.set(.message)
            owed = true
        }
        if !owed { tests = [] }
        loop.begin(tries: port.check().map { $0.on ? $0.tries : 0 } ?? 0)
        ended = nil
        holding = false
    }

    /// A failure that was to go back stood in the queue, as another chat had the engine, and was taken out of it.
    func withdrawn() {
        guard loop.going else { return }
        if loop.finish(.stopped) { ended = .stopped }
        settle(.stopped)
    }
    /// The program has gone, with a turn or between two. Nothing goes back by itself to one that is not there.
    func lost() { over(.turnFailed) }
    /// The files of a turn are as they were before it: what the check said, or says next, is not about them any more.
    func undone() {
        outdated = true
        story += 1
        stop?.set(.person)
        loop.finish(.stopped)
        ended = nil
        settle(nil)
    }

    /// The harness said the turns again as it started again, under other ids: each line goes with its turn.
    func renamed(_ places: [String: String]) {
        func now(_ id: String) -> String { places[id] ?? id }
        guard places.contains(where: { $0.key != $0.value }) else { return }
        runs = Dictionary(runs.map { (now($0.key), $0.value) }) { one, _ in one }
        count = Dictionary(count.map { (now($0.key), $0.value) }) { one, _ in one }
        returned = Set(returned.map(now))
        newest = newest.map(now)
        names = names.mapValues(now).merging(places) { mine, _ in mine }
    }

    /// The chat closed, or the app quits. Nothing begins again by itself.
    func close() {
        closed = true
        stop?.set(.closed)
        loop.finish(.gone)
        holding = false
    }

    // MARK: What the person does

    var running: Bool { stop != nil }
    /// Nothing of the check is under way or still to come: every turn's files are known, no check runs or waits for its
    /// place, and no failure is on its way back or being worked on.
    var resting: Bool { !running && looking == 0 && sending == 0 && !loop.going }
    /// The newest run, only where it saw the last change that the chat knows of and has given its answer.
    var seen: CheckRun? { running || looking > 0 ? nil : last.flatMap { $0.stale ? nil : $0.run } }
    /// The newest run, and whether files that it did not see have changed since, as far as the chat knows.
    var last: (run: CheckRun, stale: Bool)? { newest.flatMap { runs[$0] }.map { ($0, owed || outdated) } }
    /// Whether there is something to run now.
    var ready: Bool { !closed && !running && !port.busy() && port.check().map { $0.sound && $0.on } == true }
    /// Run Check in the menu, and Run Again: the check on the folder as it is now, in the line of `turn`. What
    /// comes of it goes nowhere by itself, as the person is looking at it.
    func run(on turn: String) {
        guard ready, let check = port.check() else { return }
        start(check, on: turn, byPerson: true)
    }
    /// Stop in the check's line.
    func stopRun() { stop?.set(.person) }
    /// Stop in the banner: the loop, and whatever of it is at work now.
    func stopLoop() {
        guard loop.finish(.stopped) else { return }
        if running { stopRun() } else { port.interrupt() }
    }
    /// Send Failure Back, and Keep Going: the newest failure goes to the model. With tries set, a new round begins.
    func sendBack() {
        guard !closed, !running, !port.busy(), let newest, let run = runs[newest], case .send(let number) = loop.goOn(with: run) else { return }
        ended = nil
        send(run, number, asked: true)
    }
    func putAway() { ended = nil }

    // MARK: What the column shows

    /// Whether the line is open before anyone pressed it: a failure is, but for one that went back by itself, as the next
    /// result comes soon.
    func opens(_ turn: String) -> Bool { runs[turn]?.failed == true && !returned.contains(turn) }
    /// The line's name among the conversation's folds (`ChatFolds`). A new run in the same line has a name of its own, so
    /// that what the person did with the last one does not count for it.
    func fold(_ turn: String) -> String { "check:\(turn):\(count[turn] ?? 0)" }
    /// Whether the line of a turn has its buttons.
    func acts(_ turn: String) -> Bool { turn == newest && !running && !port.busy() && !loop.going }
    /// "try 2 of 3" beside a message that the app sent. Nil for one it did not send in this run of the app, and for one
    /// that the person sent on without a loop.
    func tries(of message: String) -> (number: Int, of: Int)? {
        sent[ChatUndo.parted(message).text].flatMap { $0.of > 0 ? $0 : nil }
    }

    /// What stands over the composer.
    struct Banner: Equatable {
        enum Action: Equatable { case stop, keepGoing, sendBack }
        var title: String
        var text: String?
        var warning = false
        var action: Action?
    }
    /// Whether a line has Send Failure Back: not where the banner has it, or has something that does the same.
    var sends: Bool { banner?.action == nil }
    var banner: Banner? {
        guard let newest, let check = runs[newest]?.check else { return nil }
        if loop.going { return Banner(title: "Fixing until \(check.name) passes", text: "Try \(loop.sent) of \(loop.tries)", action: .stop) }
        return ended.flatMap { Self.banner($0, check: check, sent: loop.sent, tests: !(runs[newest]?.tests.isEmpty ?? true), blocked: runs[newest]?.blocked) }
    }
    /// What a notification about a chat out of sight says of the end of a loop, in the place of "is done". Nil where the
    /// turn's own end says it.
    func call(_ end: CheckLoop.End) -> ChatCall? {
        guard let newest, let run = runs[newest] else { return nil }
        if let banner = Self.banner(end, check: run.check, sent: loop.sent, tests: !run.tests.isEmpty, blocked: run.blocked) { return ChatCall(headline: banner.title, stopped: banner.warning, command: banner.title.hasPrefix(run.check.name + " ")) }
        // The person ended it, and is there.
        if [.stopped, .message].contains(end) { return nil }
        // The line says it, to one who looks at the chat. "Is done" would tell another that all is well.
        switch run.state {
        case .failed: return ChatCall(headline: "\(run.check.name) failed", stopped: true, command: true)
        case .late, .missing, .unstarted: return ChatCall(headline: "\(run.check.name) gave no answer", stopped: true, command: true)
        case .running, .passed, .stopped: return nil
        }
    }
    /// The endings that are told. The others are plain to see: the line says it, or the person did it.
    /// `blocked`: the newest run's hosts (`CheckRun.blocked`).
    static func banner(_ end: CheckLoop.End, check: ProjectCheck, sent: Int, tests: Bool, blocked: [String]? = nil) -> Banner? {
        let tries = sent == 1 ? "1 try" : "\(sent) tries"
        switch end {
        case .passed: return Banner(title: "\(check.name) passed after \(tries)")
        case .doubtful: return tests ? Banner(title: "Passed, but tests changed") : nil
        case .tries: return Banner(title: "Still failing after \(tries)", text: "The last failure is above.", warning: true, action: .keepGoing)
        case .same:
            return Banner(title: "Stopped: same failure twice", text: "Tell the chat what you know about it.", warning: true, action: .sendBack)
        case .unchanged:
            return Banner(title: "Stopped: the chat changed nothing", text: "The last failure stands. Tell the chat what you know about it.", warning: true, action: .sendBack)
        case .blocked:
            return blocked.map { hosts in
                let words = CheckRun.unreached(hosts)
                return Banner(title: check.name + " " + words.prefix(1).lowercased() + words.dropFirst(), text: "Blocked for this chat, so the failure was not sent back.", warning: true)
            }
        case .message, .queued, .typing, .stopped, .turnFailed, .stuck, .background, .late, .unstarted, .unsent, .gone: return nil
        }
    }

    // MARK: Its work

    /// The loop ends for a reason other than a run. The turn's end is told as any other.
    @discardableResult
    private func over(_ why: CheckLoop.End) -> Bool {
        if loop.finish(why) { ended = why }
        holding = false
        return false
    }

    private func start(_ check: ProjectCheck, on turn: String, byPerson: Bool) {
        let turn = names[turn] ?? turn
        stop?.set(.closed)
        let stop = CheckStop(), story = story, folder = port.folder(), runner = runner, port = port
        self.stop = stop
        owed = false
        outdated = false
        newest = turn
        runs[turn] = CheckRun(check, tests: tests)
        returned.remove(turn)
        count[turn, default: 0] += 1
        Task { [weak self] in
            var done = CheckRun(check, state: .unstarted(.untrusted))
            if port.trusted() {
                let fence = await port.fence()
                done = await runner.run(check, folder: folder, fence: fence, stop: stop) { [weak self] date in
                    await self?.began(date, on: turn, stop)
                }
            }
            // What it wrote is the turn's. Later, the files that changed since may be the person's own as well.
            if !byPerson { await port.after(self?.names[turn] ?? turn) }
            self?.finished(done, on: turn, stop, story: story, byPerson: byPerson)
        }
    }
    private func began(_ date: Date, on turn: String, _ stop: CheckStop) {
        if self.stop === stop { runs[names[turn] ?? turn]?.began = date }
    }
    private func finished(_ done: CheckRun, on turn: String, _ stop: CheckStop, story: Int, byPerson: Bool) {
        // Another run has begun in the meantime, and it is that one's line now.
        guard self.stop === stop else { return }
        self.stop = nil
        let turn = names[turn] ?? turn
        var run = done
        run.tests = runs[turn]?.tests ?? []
        runs[turn] = run
        guard !closed else { return }
        // Told whoever ran it: the line alone would look like the code's own failure.
        if run.blocked != nil, story == self.story { ended = .blocked }
        guard !byPerson, story == self.story else {
            // The person ran it again and it passed: what the banner says is no longer so.
            if byPerson, run.state == .passed {
                ended = nil
                port.passed()
            }
            return
        }
        switch loop.take(run, held: port.held()) {
        case .send(let number):
            returned.insert(turn)
            send(run, number)
        case .end(let why):
            ended = why
            settle(why)
        // No round was going. Why none begins is told where the check did not pass.
        case .rest: settle(run.state == .passed ? nil : loop.end)
        }
    }
    private func settle(_ why: CheckLoop.End?) {
        guard holding else { return }
        holding = false
        port.settled(why)
    }
    private func send(_ run: CheckRun, _ number: Int, asked: Bool = false) {
        guard let text = CheckMessage.text(run) else { return }
        sent[text] = (number, loop.tries)
        let story = story
        sending += 1
        Task {
            let went = await port.send(text, asked)
            sending -= 1
            guard !went, story == self.story else { return }
            if loop.finish(.unsent) { ended = .unsent }
            settle(.unsent)
        }
    }
}
