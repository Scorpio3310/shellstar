import Foundation

// STEP 2, what joins this to the app. Each line is a file, a function, and what goes there. To be taken out with it.
//  - PickerState.swift, `init`: `later = RunLater.open(store.file(LaterFile.name), port: laterPort())`, in a file of its
//    own, PickerState+RunLater.swift. `facts`: `LaterFacts.look`, with `store.fence(for:)`, the project's check, the folder's
//    trust and `engine.local`. `ground` and `changed`: `LaterGround()`.
//    `answers`: as `PickerState.answers` asks. `awake`: a `KeepAwake(reason: RunLater.reason)` of its own.
//  - PickerState+ChatMode.swift, `openInChat`: `quietly: true` does not show the chat, and leaves its notifications out;
//    the permission is `.inFolder`, the fence `.kept`, `NetSwitches` as `blocked` says. One that can't be kept throws.
//  - The chat's side of `LaterChat`, in the same file. `proof`: `chat.fence` over or not there yet is `.nothing`, else
//    `proves()`. `waiting`: `conversation.held`. `asking`: `SidebarMood.of(chat) == .waiting`, before anything else.
//    `checking`: the checker runs. `working`: busy, opening, a queue, or `checker.loop.going`. `resting` only without all of
//    these, with the turn that followed the message. `person`: a message that did not come through `send`.
//  - OpenChat.swift: `var circles: StuckFinding? { watch.shown }`. `stuck` is nil where Notice Stuck Chats is off, and a
//    task must not depend on that.
//  - ChatChecker.swift: `var standing: CheckRun? { owed || running ? nil : newest.flatMap { runs[$0] } }`, the only run that
//    may become `Rest.check`; and in a task's chat the check has `RunLater.tries` where it has none.
//  - ChatTurns.swift: `Fact.later`, true for a task's chat. In `ChatWaiter.order` it comes last, also when it was passed over
//    twice, as the person's own chats go before it.
//  - The app's quit (Launcher.swift, `agreed` and what follows): `later.quit()` before the chats are ended, and the
//    question names the list while it runs or is set for a time. SoftwareUpdate.swift: no relaunch then.
//    BenchCoordinator.swift, `start`: refused while it runs.
//  - ChatFolderTrust.swift: a worktree made here is asked about as a new folder, and then no task of a project with
//    settings of its own starts. Whether the project's yes counts for its last commit is the owner's to say.
//  - ChatComposer.swift, Commands.swift, Sidebar.swift, SidebarView.swift, ChatNotifier.swift: the Send button's menu and
//    ⌥⌘Return, Run Later in Chat and File, the rows (`LaterList.line`) with a click that shows `LaterTaskCard` with
//    `.id(task.id)`, and one notification with an id of its own that opens `RunLaterSheet`.

/// The chat a task runs in, as the list works with it. It can write to it, look at it and end its program, and that is
/// all: there is no way here to answer a question, so none is ever answered because nobody came.
@MainActor protocol LaterChat: AnyObject {
    /// The conversation, by its harness's own name for it, once that is known.
    var session: String? { get }
    /// How the chat is now. What it says of the proofs is asked of macOS at this moment, not remembered.
    func sight() -> LaterSight
    /// Hands the task's message over. True: the harness has it, or it waits for its turn on the engine. The project's
    /// check follows its turn, with `RunLater.tries` tries where the project has none of its own.
    func send(_ message: String, _ files: [KeptComposer.File]) async -> Bool
    /// Ends the turn and the harness's program. The chat stays in the sidebar, at rest. False: something of it still runs.
    func end() async -> Bool
    /// The chat is the person's from now on, as it asks them something or they wrote in it: it calls them as any other.
    func handOver()
}

/// The list Run Later, and its work: one task after the other, each as a chat in a worktree of its own, until the list is
/// done or something stops it.
///
/// It is told of the app by its `Port` alone. Everything it waits for has a limit of its own, counted by the clock that
/// stands still while the Mac sleeps, so that no night hangs on one step. It writes the list down before each step that
/// something could go wrong in: a list that can't be written is not run.
@MainActor @Observable
final class RunLater {
    /// The app's side. Nothing has a value of its own where forgetting it would run something that must not run.
    struct Port {
        /// What the task needs is there, looked at now.
        var facts: @MainActor (LaterTask) async -> LaterFacts
        /// Makes the task's worktree from the project's last commit (`LaterGround`).
        var ground: @MainActor (LaterTask) async throws(LaterFault) -> LaterTask.Work
        /// Opens a new chat in the worktree and starts its harness: kept to the worktree, in Don't Ask in This Folder, with
        /// Block Internet when `blocked`. Not shown to the person, and without notifications of its own. Nothing is sent.
        /// A chat that can't be kept throws.
        var open: @MainActor (_ task: LaterTask, _ work: LaterTask.Work, _ blocked: Bool) async throws(LaterFault) -> any LaterChat
        /// The files that differ from the commit the task began on. Nil when that can't be told.
        var changed: @MainActor (LaterTask.Work) async -> [String]?
        /// Whether the task's engine answers.
        var answers: @MainActor (LaterTask) async -> Bool
        var mac: @MainActor (_ folders: [String]) -> LaterMac
        /// Keeps the Mac awake, or no longer.
        var awake: @MainActor (Bool) -> Void
        var save: @MainActor (LaterList) throws -> Void
        /// The one notification at the end.
        var tell: @MainActor (_ title: String, _ text: String) -> Void
        var moment: @MainActor () -> LaterMoment = { LaterMoment.now() }
        var pause: @MainActor (Duration) async -> Void = { try? await Task.sleep(for: $0) }
    }
    /// The task at work, for its row.
    struct Live: Equatable {
        var id: UUID
        var doing: LaterSight.Doing?
        var worked: TimeInterval = 0
    }

    /// How often a failed check goes back in a project that sends none back by itself.
    static let tries = ProjectCheck.standardTries
    /// Why the Mac is awake, in `pmset -g assertions`.
    static let reason = "Shellstar: Run Later keeps the Mac awake until its list is done"
    /// How often a chat is looked at, and how often a step is.
    static let step = Duration.seconds(2), brisk = Duration.milliseconds(250)
    /// A start that is missed by more than this, as the Mac slept, is not made up for: the person is there again.
    static let lateness: TimeInterval = 1_800
    /// The limits of the steps around a task's own time, in seconds.
    static let looking: TimeInterval = 60, making: TimeInterval = 900, opening: TimeInterval = 300, ending: TimeInterval = 60
    /// How long an engine that does not answer may take to come back, and how often it is asked while a task runs.
    static let enginePatience: TimeInterval = 300, engineStep: TimeInterval = 60, engineMisses = 4

    private(set) var list: LaterList
    private(set) var live: Live?
    /// What each waiting task needs, as of the last look.
    private(set) var ready: [UUID: LaterReadiness] = [:]
    /// The last change could not be written down.
    private(set) var unsaved = false

    @ObservationIgnored private let port: Port
    @ObservationIgnored private var night: LaterNight?
    /// The tasks that could start when Start was pressed: the person counts on them.
    @ObservationIgnored private var counted: [UUID] = []
    /// The chats that asked something nobody has answered yet.
    @ObservationIgnored private var asking: [UUID: any LaterChat] = [:]
    @ObservationIgnored private var following = false
    @ObservationIgnored private var closed = false
    @ObservationIgnored private var macAt: TimeInterval?
    @ObservationIgnored private var looks = 0

    /// `list`: as the app found it, with nothing in it that still runs (`LaterList.recovered`).
    init(_ list: LaterList, port: Port) {
        self.list = list.recovered()
        self.port = port
    }
    /// Reads the list and puts it in order after a quit or a crash. Nothing starts.
    static func open(_ file: URL, port: Port) -> RunLater {
        let (list, whole) = LaterFile.read(file)
        if !whole { LaterFile.setAside(file) }
        let later = RunLater(list, port: port)
        if later.list != list || !whole { later.save() }
        return later
    }

    var running: Bool { night != nil }
    var armed: Date? { list.armed }
    /// How many tasks Start starts.
    var starting: Int { list.waiting.count { ready[$0.id]?.starts == true } }

    // MARK: What the person does with the list

    /// False: it could not be written down, and is not in the list. The composer keeps the words then.
    @discardableResult
    func add(_ task: LaterTask) -> Bool {
        guard task.sound, !closed, list[task.id] == nil else { return false }
        var task = task
        task.state = .waiting
        task.work = nil
        list.tasks.append(task)
        guard save() else {
            list[task.id] = nil
            return false
        }
        look()
        return true
    }
    func edit(_ id: UUID, message: String) {
        guard var task = list[id], task.waiting else { return }
        task.message = message
        guard task.sound else { return }
        change { $0[id] = task }
    }
    /// Takes it off the list. Its worktree and its chat stay as they are.
    func remove(_ id: UUID) {
        guard let task = list[id], !task.running else { return }
        asking[id] = nil
        change { $0[id] = nil }
    }
    /// Puts a task that waits in the place of another one that does.
    func move(_ id: UUID, to other: UUID) {
        guard id != other, let from = list.tasks.firstIndex(where: { $0.id == id }), let to = list.tasks.firstIndex(where: { $0.id == other }),
              list.tasks[from].waiting, list.tasks[to].waiting else { return }
        change { list in list.tasks.insert(list.tasks.remove(at: from), at: to) }
    }
    /// One place up or down among those that wait.
    func move(_ id: UUID, by step: Int) {
        let waiting = list.waiting
        guard let place = waiting.firstIndex(where: { $0.id == id }), waiting.indices.contains(place + step) else { return }
        move(id, to: waiting[place + step].id)
    }
    /// The settings stand while the list runs or is about to: the person started it with them.
    func set(_ settings: LaterSettings) {
        guard !running, armed == nil else { return }
        change { $0.settings = settings }
    }
    /// Takes the results off the list. The worktrees and the chats stay.
    func clear() {
        for task in list.finished { asking[task.id] = nil }
        change { list in
            list.tasks.removeAll { $0.result != nil }
            list.word = nil
        }
    }
    /// Puts a task that is over back among those that wait. What it did stays where it is, and the next try has a worktree
    /// of its own.
    func runAgain(_ id: UUID) {
        guard let task = list[id], let result = task.result, result.actions.contains(.runAgain) else { return }
        change { list in
            list[id]?.state = .waiting
            if task.work?.used == true { list[id]?.work = nil }
        }
        look()
    }

    /// Looks again at what each waiting task needs: as the sheet opens, and after something changed there.
    func look() {
        looks += 1
        let mine = looks
        Task {
            for task in list.waiting {
                let facts = await port.facts(task)
                guard mine == looks, !closed else { return }
                ready[task.id] = LaterReadiness(facts, harness: task.harness, project: task.project)
            }
        }
    }

    /// Start, or Start at 23:00. Nothing happens while the list runs, or when none of its tasks can start.
    func start(at date: Date? = nil) {
        guard !running, armed == nil, !closed, starting > 0 else { return }
        counted = list.waiting.filter { ready[$0.id]?.starts == true }.map(\.id)
        guard let date, date > port.moment().date else { return begin(LaterNight(tasks: counted)) }
        change { list in
            list.armed = date
            list.word = nil
        }
        // What is not written down does not start: after a crash nobody could say why nothing ran.
        guard !unsaved else { return list.armed = nil }
        hold()
        Task { await wait(for: date) }
    }
    /// Run Now: this task alone, by the same rules. While the list runs it is the next one.
    func runNow(_ id: UUID) {
        guard let task = list[id], task.waiting, !closed else { return }
        guard running else { return begin(LaterNight(only: id)) }
        night?.join(id)
        list.night = night?.tasks
        if let first = list.waiting.first, first.id != id { move(id, to: first.id) } else { save() }
    }
    /// Stop the List, and Don't Start. The task at work ends; the others wait on.
    func stop() {
        if armed != nil {
            change { $0.armed = nil }
            hold()
        }
        night?.halt(.person)
    }
    /// The app quits. Called before its chats are ended, whose ends are then no ends of tasks.
    func quit() {
        guard !closed else { return }
        closed = true
        let before = list
        list = list.recovered()
        if list != before { save() }
        night = nil
        live = nil
        port.awake(false)
    }
    /// The app stays after all, as it does when its window is asked for on the way out. What ran is over.
    func stay() { closed = false }

    // MARK: The night

    private func wait(for date: Date) async {
        var last = port.moment()
        while !closed, armed == date {
            let now = port.moment(), slept = now.clock - last.clock - (now.awake - last.awake) >= LaterWatch.nap
            last = now
            // A task that runs by itself (Run Now) comes to its end first.
            if now.date >= date, !running {
                list.armed = nil
                // The person's clock may be set to another time, and that is no sleep.
                if slept, now.date.timeIntervalSince(date) > Self.lateness {
                    list.word = .missed(date, closed: false)
                    save()
                    return hold()
                }
                return begin(LaterNight(tasks: counted))
            }
            await port.pause(.seconds(10))
        }
    }

    private func begin(_ night: LaterNight) {
        self.night = night
        list.night = night.tasks
        list.word = nil
        guard save() else {
            self.night = nil
            list.night = nil
            list.word = .stopped(.unsaved, after: 0)
            return hold()
        }
        hold()
        macAt = nil
        Task { await run() }
    }

    private func run() async {
        lookAtMac()
        while !closed, let task = night?.next(in: list) {
            await perform(task)
        }
        finish()
    }

    /// One task, from what it needs to what came of it.
    private func perform(_ task: LaterTask) async {
        let id = task.id
        live = Live(id: id)
        let outcome = await attempt(task)
        live = nil
        guard !closed else { return }
        guard var result = outcome else {
            // It stays in the list: it was not ready and nobody counted on it, or the person stopped the list before it began.
            if list[id]?.running == true { list[id]?.state = .waiting }
            save()
            return
        }
        result.ended = port.moment().date
        list[id]?.state = .over(result)
        let fault: LaterFault? = switch result.kind {
        case .fault(let fault), .unstarted(.fault(let fault)): fault
        default: nil
        }
        night?.took(fault)
        if !save() { night?.halt(.unsaved) }
    }

    private func attempt(_ task: LaterTask) async -> LaterResult? {
        let id = task.id, name = Harness.named(task.harness).name, blocked = list.settings.blocked
        func unstarted(_ fault: LaterFault) -> LaterResult { LaterResult(kind: .unstarted(.fault(fault))) }
        /// The list stopped before the task's message went.
        func halted() -> LaterResult? {
            guard let stop = night?.stop, stop != .person else { return nil }
            return LaterResult(kind: .unstarted(.halted(stop)))
        }
        var over: Bool { closed || night?.stop != nil }

        // What it needs, as it is now: hours may have passed since the person looked.
        let facts = await bounded(Self.looking) { [port] in await port.facts(task) }
        if over { return halted() }
        let needs = facts.map { LaterReadiness($0, harness: task.harness, project: task.project) } ?? LaterReadiness(.needs, "its project could not be looked at")
        ready[id] = needs
        guard needs.starts else {
            guard night?.planned(id) == true else {
                night?.pass(id)
                return nil
            }
            return LaterResult(kind: .unstarted(.needs(needs.refusal)))
        }
        // An engine that is away for a moment, as after an update, comes back.
        let from = port.moment().awake
        while await bounded(Self.looking, { [port] in await port.answers(task) }) != true {
            if over { return halted() }
            if port.moment().awake - from >= Self.enginePatience { return unstarted(.engine(task.engineName)) }
            await tick(.seconds(10))
        }
        if over { return halted() }

        night?.begin(id)
        list.night = night?.tasks
        list[id]?.state = .running(since: port.moment().date)
        guard save() else {
            night?.halt(.unsaved)
            return halted()
        }
        var work: LaterTask.Work
        switch await bounded(Self.making, { [port] in await Self.caught { () async throws(LaterFault) in try await port.ground(task) } }) {
        case .success(let made)?: work = made
        case .failure(let fault)?: return unstarted(fault)
        case nil: return over ? halted() : unstarted(.worktree("git did not finish in time"))
        }
        list[id]?.work = work
        save()
        if over { return halted() }

        let chat: any LaterChat
        // One that opens after all has nothing to do any more.
        let opened = await bounded(Self.opening, late: { (late: Result<any LaterChat, LaterFault>) in
            if case .success(let chat) = late { Task { _ = await chat.end() } }
        }, { [port] in await Self.caught { () async throws(LaterFault) in try await port.open(task, work, blocked) } })
        switch opened {
        case .success(let made)?: chat = made
        case .failure(let fault)?: return unstarted(fault)
        case nil: return over ? halted() : unstarted(.start(name, nil))
        }
        // Both proofs, for the process that is there now. No way around them.
        let since = port.moment().awake
        while let fault = Self.unproved(chat.sight(), blocked: blocked) {
            let doing = chat.sight().doing, waited = port.moment().awake - since
            // It asks before it starts, as whether the folder is trusted. That is the person's to say, and no failed fence.
            let asks = doing == .asking && waited >= LaterWatch.patience
            if doing == .gone || asks || waited >= Self.opening || over {
                await end(chat, name)
                if doing == .gone { return LaterResult(kind: .stopped) }
                return over ? halted() : asks ? LaterResult(kind: .unstarted(.needs("\(name) asked something before it could start"))) : unstarted(fault)
            }
            await tick(Self.brisk)
        }
        if over {
            await end(chat, name)
            return halted()
        }
        work.used = true
        work.session = chat.session
        list[id]?.work = work
        guard save() else {
            night?.halt(.unsaved)
            await end(chat, name)
            return halted()
        }
        // The last look before the message goes.
        if let fault = Self.unproved(chat.sight(), blocked: blocked) {
            await end(chat, name)
            return unstarted(fault)
        }
        let sent = await bounded(Self.opening) { await chat.send(task.words, task.files(in: work)) }
        guard sent == true else {
            await end(chat, name)
            guard !over else { return stopped() }
            return unstarted(.start(name, "its message did not go"))
        }
        return await follow(task, work, chat, name, blocked: blocked)
    }

    /// Looks at the chat until its task is over, and says what came of it.
    private func follow(_ task: LaterTask, _ work: LaterTask.Work, _ chat: any LaterChat, _ name: String, blocked: Bool) async -> LaterResult? {
        let id = task.id
        var watch = LaterWatch(minutes: list.settings.minutes, blocked: blocked, harness: name, at: port.moment()), end: LaterWatch.End?
        let engine = Pulse(at: port.moment().awake)
        while end == nil {
            await tick(Self.step)
            guard !closed else { return nil }
            let sight = chat.sight(), now = port.moment()
            end = watch.look(sight, at: now)
            live = Live(id: id, doing: sight.doing, worked: watch.worked)
            if let session = chat.session, list[id]?.work?.session != session {
                list[id]?.work?.session = session
                save()
            }
            if end != nil || night?.stop != nil { break }
            engine.ask(now.awake) { [port] in await port.answers(task) }
            if engine.misses >= Self.engineMisses { end = .fault(.engine(task.engineName)) }
        }
        guard let end else {
            await self.end(chat, name)
            return stopped(files: await changes(work)?.count, seconds: watch.worked, slept: watch.slept)
        }
        if end == .asks {
            asking[id] = chat
            followAsking()
        }
        if end.ends { await self.end(chat, name) } else { chat.handOver() }
        guard !closed else { return nil }
        let changed = await changes(work)
        let kind: LaterResult.Kind = switch end {
        case .rest(let rest): await outcome(rest, task, work, changed)
        case .asks: .asks
        case .late(let minutes): .late(minutes: minutes)
        case .circles(let what): .circles(what)
        case .yours: .yours
        case .gone: .stopped
        case .fault(let fault): .fault(fault)
        }
        return LaterResult(kind: kind, files: changed?.count, seconds: watch.worked, slept: watch.slept)
    }
    private func outcome(_ rest: LaterSight.Rest, _ task: LaterTask, _ work: LaterTask.Work, _ changed: [String]?) async -> LaterResult.Kind {
        // A turn that ended in an error, as its engine went away: the engine is what the person has to look at.
        if case .error = rest.stop, await bounded(Self.looking, through: true, { [port] in await port.answers(task) }) != true {
            return .fault(.engine(task.engineName))
        }
        return LaterResult.of(rest, changed: changed, folder: work.folder)
    }
    private func changes(_ work: LaterTask.Work) async -> [String]? {
        await bounded(Self.looking, through: true) { [port] in await port.changed(work) } ?? nil
    }
    /// The task was at work as the list stopped.
    private func stopped(files: Int? = nil, seconds: TimeInterval = 0, slept: [LaterResult.Sleep] = []) -> LaterResult? {
        night?.stop.map { LaterResult(kind: $0 == .person ? .stopped : .halted($0), files: files, seconds: seconds, slept: slept) }
    }

    private func finish() {
        guard !closed, let night else { return }
        if let stop = night.stop {
            for task in list.waiting where stop != .person && night.planned(task.id) {
                list[task.id]?.state = .over(LaterResult(kind: .unstarted(.halted(stop)), ended: port.moment().date))
            }
            list.word = .stopped(stop, after: night.count)
        }
        self.night = nil
        list.night = nil
        live = nil
        save()
        hold()
        // The person who stopped it is there.
        guard night.stop != .person else { return }
        let mine = list.tasks.filter { night.planned($0.id) && $0.result != nil }
        if let word = list.word { port.tell("Run Later", word.words()) } else if !mine.isEmpty { port.tell("Run Later is done", LaterList.count(mine)) }
    }

    // MARK: Its steps

    /// What keeps the message from going. Nil: macOS says that the process is kept, and off the internet if it is to be.
    private static func unproved(_ sight: LaterSight, blocked: Bool) -> LaterFault? {
        sight.proof != .holds ? .fence : blocked && !sight.blocked ? .online : nil
    }
    /// Ends a chat's program. One that nothing ends would work on beside the next task, so the list stops.
    private func end(_ chat: any LaterChat, _ name: String) async {
        if await bounded(Self.ending, through: true, { await chat.end() }) != true, !closed { night?.halt(.unended(name)) }
    }
    private func hold() { port.awake(armed != nil || running) }

    /// Waits a moment, and looks at the Mac now and then.
    private func tick(_ time: Duration) async {
        await port.pause(time)
        lookAtMac()
    }
    private func lookAtMac() {
        guard night != nil, !closed else { return }
        let now = port.moment()
        guard macAt.map({ now.awake - $0 >= 5 }) ?? true else { return }
        macAt = now.awake
        night?.look(port.mac(Array(Set(list.tasks.map { $0.work?.top ?? $0.folder }))), at: now.date)
    }

    private final class Slot<Value> {
        var value: Value?
        var left = false
    }
    /// The answer of a step, or nil when it takes longer than `limit`, or the list stops meanwhile. `through`: it does not
    /// matter that the list stops. `late` gets an answer that nobody waits for any more.
    private func bounded<Value>(_ limit: TimeInterval, through: Bool = false, late: (@MainActor (Value) -> Void)? = nil,
                                _ work: @escaping @MainActor () async -> Value) async -> Value? {
        let slot = Slot<Value>(), from = port.moment().awake
        Task {
            let value = await work()
            if slot.left { late?(value) } else { slot.value = value }
        }
        while slot.value == nil {
            await tick(Self.brisk)
            guard slot.value == nil else { break }
            if closed || !through && night?.stop != nil || port.moment().awake - from >= limit {
                slot.left = true
                return nil
            }
        }
        return slot.value
    }
    private static func caught<Value>(_ work: @MainActor () async throws(LaterFault) -> Value) async -> Result<Value, LaterFault> {
        do throws(LaterFault) { return .success(try await work()) } catch { return .failure(error) }
    }

    /// Asks now and then whether the engine still answers, one question at a time.
    private final class Pulse {
        private(set) var misses = 0
        private var asked: TimeInterval, out = false
        init(at now: TimeInterval) { asked = now }
        @MainActor func ask(_ now: TimeInterval, _ answers: @escaping @MainActor () async -> Bool) {
            guard !out, now - asked >= RunLater.engineStep else { return }
            out = true
            asked = now
            Task {
                misses = await answers() ? 0 : misses + 1
                out = false
            }
        }
    }

    // MARK: Those that wait for an answer

    /// A question that was answered, or a chat that was closed, is no longer one that waits.
    private func followAsking() {
        guard !following else { return }
        following = true
        Task {
            while !closed, !asking.isEmpty {
                await port.pause(.seconds(5))
                lookAtAsking()
            }
            following = false
        }
    }
    func lookAtAsking() {
        guard !closed else { return }
        for (id, chat) in asking {
            // Its result is written a moment after it began to wait.
            guard let result = list[id]?.result else { continue }
            guard result.kind == .asks else { asking[id] = nil; continue }
            let sight = chat.sight()
            guard sight.doing != .asking || sight.person else { continue }
            asking[id] = nil
            change { list in
                var result = result
                result.kind = sight.doing == .gone ? .stopped : .yours
                list[id]?.state = .over(result)
            }
        }
    }

    // MARK: Writing it down

    private func change(_ change: (inout LaterList) -> Void) {
        guard !closed else { return }
        change(&list)
        save()
    }
    @discardableResult
    private func save() -> Bool {
        do {
            try port.save(list)
            unsaved = false
        } catch { unsaved = true }
        return !unsaved
    }

    #if TESTING
    /// For the pictures: the list as it is at a moment, with nothing running.
    func pretend(_ list: LaterList, ready: [UUID: LaterReadiness], live: Live? = nil) {
        self.list = list
        self.ready = ready
        self.live = live
        night = list.night.map { LaterNight(tasks: $0) }
    }
    #endif
}

// MARK: Where a task works

/// Makes the worktree a task works in, and says later what changed there. Git is all it uses, and only to add a worktree
/// with a branch of its own and to look: the project's own files, index, branch and settings stay as they are.
struct LaterGround: Sendable {
    var tool = Git.tool()
    var shell = ChatShell.account
    var environment = env
    /// Takes along what git leaves out and the project's check needs.
    var needs: @Sendable (_ project: String, _ copy: String) async -> Void = LaterGround.take

    /// `node_modules` and its like (`ProjectNeeds`), without any file whose name says that it holds a secret. What can't
    /// be copied stays behind, and the check then says what it misses.
    @concurrent static func take(_ project: String, _ copy: String) async {
        for name in await ProjectNeeds.find(in: project) { _ = try? ProjectNeeds.take(name, from: project, to: copy) }
    }

    @concurrent func make(_ task: LaterTask) async throws(LaterFault) -> LaterTask.Work {
        // The last try made one, and nothing ran in it.
        if let work = task.work, !work.used, folder(work.folder), await head(work.top) == work.base, await head(task.folder) == work.base,
           await changed(work) == [] { return work }
        var fault = "no name for its branch is free"
        var names = task.branches[...]
        while let branch = names.popFirst() {
            let plan: WorktreePlan
            do { plan = try Git.plan(for: task.folder, branch: branch) } catch {
                fault = (error as? WorktreePlan.Fault)?.text ?? error.localizedDescription
                if fault.hasSuffix("is there already.") { continue }
                throw .worktree(fault)
            }
            if let why = await Git.addWorktree(plan, tool: tool, shell: shell, environment: environment) {
                // A branch named `later` leaves no room for one named `later/…`.
                if branch.hasPrefix("later/"), why.contains("refs/heads/later'") {
                    names = task.branches.map { $0.replacingOccurrences(of: "later/", with: "later-") }[...]
                    continue
                }
                throw .worktree(why)
            }
            guard let base = await head(plan.folder), folder(plan.project) else { throw .worktree("its commit is not known") }
            await needs(task.folder, plan.project)
            return LaterTask.Work(top: plan.folder, folder: plan.project, branch: plan.branch, base: base)
        }
        throw .worktree(fault)
    }

    /// The commit a folder is on.
    @concurrent func head(_ folder: String) async -> String? {
        guard let said = await ask(["rev-parse", "--verify", "HEAD"], in: folder)?.trimmingCharacters(in: .whitespacesAndNewlines),
              [40, 64].contains(said.count), said.allSatisfy(\.isHexDigit) else { return nil }
        return said
    }
    /// The files that differ from the commit the task began on, whether it committed them or not, and those that are new.
    /// Without what git ignores. By their paths in the worktree.
    @concurrent func changed(_ work: LaterTask.Work) async -> [String]? {
        guard let known = await ask(["diff", "--name-only", "-z", "--no-renames", "--no-ext-diff", "--no-textconv", "--ignore-submodules=dirty", work.base, "--"], in: work.top),
              let new = await ask(["ls-files", "-z", "--others", "--exclude-standard"], in: work.top) else { return nil }
        var seen = Set<String>()
        return (known + new).split(separator: "\0").map(String.init).filter { seen.insert($0).inserted }
    }
    /// Those of the paths, or the files in them, that the last commit has otherwise than the folder does. One that git does
    /// not have is no part of a copy. When git can't say, that is found out in the copy itself.
    @concurrent func uncommitted(_ paths: [String], in top: String) async -> [String] {
        guard !paths.isEmpty, let said = await ask(["diff", "--name-only", "-z", "--no-renames", "--no-ext-diff", "--no-textconv", "HEAD", "--"]
            + paths.map { ":(top,literal)" + $0 }, in: top) else { return [] }
        return said.split(separator: "\0").map(String.init)
    }
    /// Nil when git fails, or says more than there is room for.
    private func ask(_ words: [String], in folder: String) async -> String? {
        guard let tool else { return nil }
        let most = 8 << 20
        let values = ["HOME": environment["HOME"] ?? home, "PATH": "/usr/bin:/bin:/usr/sbin:/sbin", "GIT_TERMINAL_PROMPT": "0", "GIT_NO_LAZY_FETCH": "1"]
        let command = [tool, "-C", folder, "-c", "core.fsmonitor=false", "-c", "core.hooksPath=/dev/null", "--no-optional-locks"] + words
        guard let result = await BenchProcess.run(command, environment: values, directory: "/", patience: .seconds(30), limit: most),
              result.ending.status == 0, !result.ending.timedOut, result.output.utf8.count < most else { return nil }
        return result.output
    }
}

extension LaterFacts {
    /// Looks at a task's project. What the app keeps of it comes in: this reads the project's folder and changes nothing.
    /// `distrust`: what the person said of the project (`LaterTrust.project`). `covered`: a copy beside it is trusted anyway.
    @concurrent static func look(_ task: LaterTask, keeping: Fence.Setting, check: ProjectCheck?, distrust: LaterTrust.Refusal?, covered: Bool, host: String?,
                                 home: String = Fence.home, harnesses: [String: FenceHarness] = Fence.harnesses, tool: String? = Git.tool()) async -> LaterFacts {
        var facts = LaterFacts(there: folder(task.folder), view: ChatSurface.begins(task.harness),
                               fence: Fence.availability(task.harness, home: home, harnesses: harnesses), keeping: keeping, distrust: distrust, check: check, host: host)
        guard facts.there else { return facts }
        facts.fenceable = !Fence.holdsHome(task.folder, home: home) && !Fence.holdsKeys(task.folder, home: home)
        facts.repository = Git.place(for: task.folder) != nil
        guard facts.repository else { return facts }
        do { _ = try Git.plan(for: task.folder, branch: "later/" + UUID().uuidString) } catch {
            facts.commit = (error as? WorktreePlan.Fault)?.text.contains("has no commit yet") != true
        }
        facts.uncommitted = await Git.changes(task.folder, tool: tool) ?? 0
        // What a task's copy will not have as the project has it, told in the evening and not in the morning.
        if facts.distrust == nil, !covered, let top = Git.place(for: task.folder)?.top.path,
           let file = await LaterGround(tool: tool).uncommitted(LaterTrust.names(task.harness, folder: URL(fileURLWithPath: task.folder).standardizedFileURL.path, top: top), in: top).first {
            facts.distrust = .uncommitted(file)
        }
        return facts
    }
}
