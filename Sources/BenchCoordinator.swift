import Foundation
import Synchronization

/// What a benchmark is asked to do: one model or several, the harnesses, the tasks, how many times each.
struct BenchPlan: Equatable, Sendable {
    var suite: BenchSuite
    var harnesses: [BenchHarness]
    /// The model, or the first of `models`.
    var model: String
    var window: Int?
    var sizeBytes: Int?
    var repeats = 1
    var patience = 1.0
    /// Loaded models to unload first: headroom changes speed.
    var others: [String] = []
    var unloadOthers = true
    var keeping = BenchSandbox.Keeping.week
    /// Every model it runs on, in order, where it runs on more than one: each is loaded in its turn, the one before
    /// it unloaded, and every harness warmed up on it before its runs. Empty for `model` alone.
    var models: [BenchSetup.Model] = []
    /// The tier of the suite it runs, where the suite has tiers: `suite` holds that tier's tasks.
    var tier: BenchTask.Tier?
    /// Tasks that run `closeCallRepeats` more times than `repeats`: the close calls of a result, run again.
    var closeCalls: [String] = []
    /// Whether each model's Patience goes by its own speed on this Mac (`fit`). Else `patience`, which the person chose,
    /// is every model's.
    var bySpeed = false
    /// How many times slower than the reference speed each model is, by its id, as far as that is known. A model that is
    /// not in it is measured once it is loaded.
    var slowness: [String: Double] = [:]
    /// Runs also what a failed warm-up or a model that calls no tool would leave out: Run It Anyway.
    var anyway = false

    /// Up to five: what published comparisons use, as Terminal-Bench asks.
    static let repeatChoices = [1, 3, 5]
    /// The most runs of each task Repeat Every Task goes to.
    static let mostRepeats = 5
    static let patienceChoices = [1.0, 2.0, 4.0]
    /// How many more times Repeat the Close Calls runs each of them: with the first, three.
    static let closeCallRepeats = 2

    /// The models in their order: `models`, or `model` alone.
    var lineup: [BenchSetup.Model] {
        models.isEmpty ? [BenchSetup.Model(id: model, window: window, sizeBytes: sizeBytes)] : models
    }
    /// How many times a task runs with each harness on each model.
    func repeats(of task: String) -> Int { max(repeats, 1) + (closeCalls.contains(task) ? Self.closeCallRepeats : 0) }

    /// The folder a model's runs go in, inside the run's: the first model's are the run's own, as with one model,
    /// and the second's are in "2", the third's in "3". A task's name begins with a letter, so none is ever one of these.
    static func folder(_ run: String, model place: Int) -> String { place == 0 ? run : run + "/" + String(place + 1) }

    /// Every cell in the order it runs: model by model, each loaded once; on each, task by task, each task's repeats
    /// together, and the harnesses' order turned one step for each task and each repeat (A B C, then B C A, then C A B).
    /// Thermal drift, a warming cache and other load are then spread over the harnesses instead of landing on one.
    func cells(run: String, skipping skipped: Set<String> = []) -> [BenchRunner.Cell] {
        var cells: [BenchRunner.Cell] = []
        let tasks = suite.tasks.filter { !skipped.contains($0.id) }
        for (place, chosen) in lineup.enumerated() {
            for (index, task) in tasks.enumerated() {
                for number in 1 ... repeats(of: task.id) {
                    let turn = harnesses.isEmpty ? 0 : (index + number - 1) % harnesses.count
                    for harness in harnesses[turn...] + harnesses[..<turn] {
                        cells.append(BenchRunner.Cell(run: Self.folder(run, model: place), task: task, harness: harness, model: chosen.id,
                                                      window: chosen.window, repeat: number, order: cells.count + 1, patience: patience(of: chosen.id)))
                    }
                }
            }
        }
        return cells
    }

    /// The speed a task's `minutes` are reckoned at: a 30B-A3B model at 4 bits on a Max-class Mac, warm.
    static let reference = Speed(generation: 70, prompt: 1500)
    /// How many times longer than at the reference speed a model takes. An agent's time goes about half to reading
    /// prompts and half to writing, so both speeds count where both are known. Nil when neither is.
    static func slowness(_ speed: Speed?) -> Double? {
        guard let speed, speed.generation > 0, speed.generation.isFinite else { return nil }
        var parts = [reference.generation / speed.generation]
        if let prompt = speed.prompt, prompt > 0, prompt.isFinite, let base = reference.prompt { parts.append(base / prompt) }
        return min(max(parts.reduce(0, +) / Double(parts.count), 0.5), 6)
    }
    /// A model's speed as the engine counted it in earlier runs: what it wrote over its time writing, and what it read
    /// of prompts, not from its cache, over its time reading. Nil when no run of it was counted.
    static func speed(of model: String, in history: [BenchResult]) -> Speed? {
        // A run that ended on its time limit before cut replies were counted has the last one's time without its tokens.
        let served = history.flatMap { result in
            result.counted.filter { result.model(of: $0) == model && !($0.limit == "time" && $0.server?.streamed == nil) }.compactMap(\.server)
        }
        let written = served.filter { $0.generation > 0 }, read = served.filter { $0.reading > 0 }
        guard !written.isEmpty else { return nil }
        let generation = Double(written.map(\.completion).reduce(0, +)) / written.map(\.generation).reduce(0, +)
        let prompt = read.isEmpty ? nil : Double(read.map { max(0, $0.prompt - $0.cached) }.reduce(0, +)) / read.map(\.reading).reduce(0, +)
        return generation > 0 ? Speed(generation: generation, prompt: prompt) : nil
    }

    /// Seconds the whole run should take. Each run is what earlier runs of the same model, harness and task took;
    /// else the task's `minutes` at the model's measured speed (`speeds`, else earlier runs); else, for a task that
    /// gives no minutes, a third of its time limit. Warm-ups, scoring and the engine's bookkeeping are added, and the
    /// loading of every model after the first. `made`: a result under way, whose runs and warm-ups are behind it.
    func estimate(history: [BenchResult] = [], skipping skipped: Set<String> = [], speeds: [String: Speed] = [:],
                  after made: BenchResult? = nil) -> Double {
        let done = made.map { made in Set(made.counted.map(made.cell(of:))) } ?? []
        func out(_ harness: String, _ model: String) -> Bool { !anyway && made?.leftOut(harness, on: model) == true }
        let all = cells(run: "estimate", skipping: skipped).filter { !done.contains(BenchCoordinator.key($0)) && !out($0.harness.id, $0.model) }
        var total = 0.0
        for (place, chosen) in lineup.enumerated() {
            if made != nil, !all.contains(where: { $0.model == chosen.id }) { continue }
            let earlier = history.filter { $0.models.contains(chosen.id) }
            // A crash says nothing of how long the next run takes: OpenCode's ended in a second, where it could not
            // write `~/.opencode`, and would have made the next estimate far too short. Nor does a warm-up that failed.
            func past(_ task: String, _ harness: String) -> Double? {
                BenchStats.median(earlier.flatMap { result in
                    result.counted.filter { result.model(of: $0) == chosen.id && $0.task == task && $0.harness == harness && !$0.outcome.crash }
                        .map(\.wall)
                })
            }
            let slow = Self.slowness(speeds[chosen.id] ?? Self.speed(of: chosen.id, in: history)) ?? 1
            for cell in all where cell.model == chosen.id {
                let task = cell.task
                // No run takes longer than its time limit: a slow model's minutes, scaled up to six times, often would.
                let limit = Double(task.timeout) * cell.patience
                total += min(past(task.id, cell.harness.id) ?? task.minutes.map { $0 * 60 * slow } ?? limit / 3, limit) + 15
            }
            for harness in harnesses where made?.coldStart(of: harness.id, model: chosen.id)?.ok != true && !out(harness.id, chosen.id) {
                total += BenchStats.median(earlier.compactMap { $0.coldStart(of: harness.id, model: chosen.id) }.filter(\.ok).compactMap(\.seconds)) ?? 120
            }
            // oMLX's own estimate of a load is about 2.5 s a gigabyte.
            if place > 0 { total += chosen.sizeBytes.map { Double($0) / 1_000_000_000 * 2.5 } ?? 60 }
        }
        return total
    }

    /// A plan that goes on with a result that was paused, stopped or left by a quit: the same suite, harnesses, models
    /// and settings.
    static func resuming(_ result: BenchResult, suites: [BenchSuite]) -> BenchPlan? {
        guard let found = suites.first(where: { $0.id == result.suite.id && $0.version == result.suite.version }) else { return nil }
        var suite = found
        suite.tasks = result.suite.tasks.compactMap { id in found.tasks.first { $0.id == id } }
        let harnesses = result.harnesses.compactMap { BenchHarness.named($0.id) }
        guard suite.tasks.count == result.suite.tasks.count, harnesses.count == result.harnesses.count else { return nil }
        var plan = BenchPlan(suite: suite, harnesses: harnesses, model: result.setup.model, window: result.setup.window,
                             sizeBytes: result.setup.sizeBytes, repeats: result.settings.repeats, patience: result.settings.patience,
                             unloadOthers: false, keeping: result.settings.keeping)
        if result.matrix { plan.models = result.setup.models ?? [] }
        plan.tier = result.suite.tier
        plan.closeCalls = result.settings.closeCalls ?? []
        // The limits its runs had, not those a speed measured since would give.
        plan.bySpeed = result.bySpeed
        if plan.bySpeed { for id in result.models { plan.slowness[id] = result.facts(of: id).slowness } }
        return plan
    }

    /// A plan that also runs what a result left out, because a warm-up failed or its model called no tool. Nil where it
    /// left out nothing.
    static func anyway(_ result: BenchResult, suites: [BenchSuite]) -> BenchPlan? {
        guard result.leftOut, var plan = resuming(result, suites: suites) else { return nil }
        plan.anyway = true
        return plan
    }

    /// A plan that runs a finished result's close calls twice more, on every model and harness: the tasks where the
    /// harnesses disagreed or a run solved part. The tasks all solved, or none, add nothing to the test over tasks, so
    /// this narrows the gaps that matter at a fraction of the time of full repeats. Each task still weighs the same in
    /// the rates. Nil when there are none, or they ran again already.
    static func closing(_ result: BenchResult, suites: [BenchSuite]) -> BenchPlan? {
        guard result.state == .finished, result.settings.closeCalls == nil else { return nil }
        let close = BenchStats.closeCalls(result)
        guard !close.isEmpty, var plan = resuming(result, suites: suites) else { return nil }
        plan.closeCalls = close
        return plan
    }
    /// A plan that runs every task of a finished result once more, with every harness on every model, into the same
    /// result: each task keeps as many runs as the others, so pass^k follows. Nil past `mostRepeats` runs of each.
    static func everyTask(_ result: BenchResult, suites: [BenchSuite]) -> BenchPlan? {
        guard result.state == .finished, result.settings.repeats < mostRepeats, var plan = resuming(result, suites: suites) else { return nil }
        plan.repeats = result.settings.repeats + 1
        return plan
    }
}

/// What is not as it was when a result's runs were made, asked about before more runs join them.
struct BenchChange: Equatable, Identifiable {
    var result: BenchResult
    var plan: BenchPlan
    /// The shown project's engine, where it is another than the result's: the result can't go on then.
    var engine: String?
    /// Each harness, and the engine, whose version changed.
    struct Version: Equatable {
        /// The harness's id. Nil for the engine.
        var harness: String?
        var name: String
        var then: String
        var now: String
    }
    var versions: [Version] = []
    var id: String { result.id }

    var title: String { engine == nil ? "Go on with other versions?" : "This result ran on \(result.setup.engine)" }
    var text: String {
        if let engine {
            return "The project shown runs on \(engine), and runs on two engines can't be compared as one result. "
                + "Show a project that runs on \(result.setup.engine) to go on with it, or run it again on \(engine)."
        }
        return BenchAdvisor.list(versions.map { "\($0.name) is now \($0.now), and was \($0.then) in this result" }) + ". "
            + "If you go on, the new runs are marked, but the figures are of both versions together. Run it again to measure the new one alone."
    }
}

/// A switch that the main thread sets and a run reads from its own.
final class BenchSwitch: Sendable {
    private let value = Mutex(false)
    var on: Bool { value.withLock { $0 } }
    func set(_ on: Bool) { value.withLock { $0 = on } }
}

/// Runs a benchmark: checks the Mac and the sandbox, loads the model, warms each harness up, then runs one cell at a
/// time, writes the result after each, and keeps the Mac awake meanwhile. It refuses to start while a chat works.
@MainActor @Observable
final class BenchCoordinator {
    enum Phase: Equatable {
        case idle, checking, loading, warming(String), waiting, running, paused, stopping, finished, failed(String)

        var busy: Bool {
            switch self {
            case .checking, .loading, .warming, .waiting, .running, .stopping: true
            default: false
            }
        }
    }

    private(set) var phase = Phase.idle
    private(set) var result: BenchResult?
    /// The cell under way, and what it has done so far.
    private(set) var current: BenchRunner.Cell?
    private(set) var live = BenchLive()
    /// Whether the run pauses once the cell under way is done.
    private(set) var pausing = false
    private(set) var plan: BenchPlan?
    /// The model being loaded, warmed up on or run, for a run on several models.
    private(set) var model: String?
    /// What changed since the result that was to go on, until the person has said whether it goes on all the same.
    var changed: BenchChange?

    @ObservationIgnored var runner: BenchRunner
    @ObservationIgnored let archive: BenchArchive
    /// Whether one of the app's chats is working: the engine would then serve two masters.
    @ObservationIgnored var chatsBusy: @MainActor () -> Bool = { false }
    /// Whether one of them works on the benchmark's own engine: one in its terminal, or one sent all the same while it
    /// runs. The next run waits for it, also while its model is idle for a moment (see `ChatTurns`).
    @ObservationIgnored var chatWorks: @MainActor () -> Bool = { false }
    @ObservationIgnored var toolchains: @Sendable () async -> BenchToolchains = { await BenchToolchains.look() }
    @ObservationIgnored var versions: @Sendable (String) async -> String? = { _ in nil }
    /// The places that hold the answers of the person's own tasks, for the ones a plan has. The app sets it: without it
    /// none of their tasks runs.
    @ObservationIgnored var places: @MainActor ([OwnTask]) async -> OwnPlaces.Found? = { _ in nil }
    /// Where the self-test tries to connect, which must fail.
    @ObservationIgnored var outside: (host: String, port: Int) = ("1.1.1.1", 443)
    /// How long to wait for an engine that went away to come back, as it does after an update, before the run pauses.
    @ObservationIgnored var enginePatience: Duration = .seconds(120)
    /// How long to wait for the engine to finish other requests before each cell, and how often to look.
    @ObservationIgnored var idlePatience: Duration = .seconds(300)
    @ObservationIgnored var idleStep: Duration = .seconds(2)
    /// Told when a result has been written: the window's history reads it again.
    @ObservationIgnored var saved: @MainActor (BenchResult) -> Void = { _ in }
    @ObservationIgnored private let stopping = BenchSwitch()
    @ObservationIgnored private let awake = KeepAwake(reason: "Shellstar: a harness benchmark is running")
    @ObservationIgnored private var work: Task<Void, Never>?
    /// What the rest was reckoned to take, at which run, and when.
    @ObservationIgnored private var rest: (of: String, seconds: Double, at: Date)?

    init(runner: BenchRunner, archive: BenchArchive = BenchArchive()) {
        self.runner = runner
        self.archive = archive
    }

    var holdingAwake: Bool { awake.holding }

    #if TESTING
    /// For the pictures: a run under way as the window shows it, with nothing running.
    func pretend(_ result: BenchResult, phase: Phase, current: BenchRunner.Cell?, live: BenchLive, model: String? = nil, plan: BenchPlan? = nil) {
        self.result = result
        self.plan = plan
        self.phase = phase
        self.current = current
        self.live = live
        self.model = model
    }
    #endif

    /// Why an engine on another computer is not benchmarked: its sandbox lets a run reach this Mac alone, and the
    /// engine's port here may be another program's.
    static func remote(_ engine: String) -> String {
        "\(engine) is on another computer. The benchmark runs harnesses only against an engine on this Mac."
    }
    /// About how many seconds the run still takes, for the chats that wait for it. Nil while none is under way. Reckoned
    /// once for each run done, and less with the time that passes since.
    func left(history: [BenchResult], speeds: [String: Speed], now: Date = Date()) -> Double? {
        guard phase.busy, let plan, let result else { return nil }
        let of = "\(result.id) \(result.runs.count) \(result.harnesses.count { $0.coldStart != nil })"
        if rest?.of != of {
            let skipped = Set(result.skipped.map(\.task))
            rest = (of, plan.estimate(history: history.filter { $0.id != result.id } + [result], skipping: skipped, speeds: speeds, after: result), now)
        }
        return rest.map { max($0.seconds - now.timeIntervalSince($0.at), 0) }
    }
    /// Starts a new benchmark. Nothing happens while one runs.
    func start(_ plan: BenchPlan) {
        guard !phase.busy else { return }
        guard runner.engine.local else {
            phase = .failed(BenchCoordinator.remote(runner.engine.name))
            return
        }
        guard !chatsBusy() else {
            phase = .failed("A chat is working. When it is done, start the benchmark again: both would share \(runner.engine.name).")
            return
        }
        guard !plan.harnesses.isEmpty, !plan.suite.tasks.isEmpty else {
            phase = .failed("Choose at least one harness and one task.")
            return
        }
        self.plan = plan
        result = nil
        begin(plan, resuming: nil)
    }

    /// Goes on with a result that was paused, stopped, or left behind when the app quit, or adds runs to one that is
    /// done. Where a harness or the engine is another version than the result's runs were made with, it asks first,
    /// in `changed`; `mixing` is the answer that it goes on all the same.
    func resume(_ earlier: BenchResult, plan: BenchPlan, mixing: Bool = false) {
        guard !phase.busy else { return }
        changed = nil
        guard runner.engine.name == earlier.setup.engine else {
            changed = BenchChange(result: earlier, plan: plan, engine: runner.engine.name)
            return
        }
        guard runner.engine.local else {
            phase = .failed(BenchCoordinator.remote(runner.engine.name))
            return
        }
        guard !chatsBusy() else {
            phase = .failed("A chat is working. When it is done, resume the benchmark: both would share \(runner.engine.name).")
            return
        }
        self.plan = plan
        result = earlier
        begin(plan, resuming: earlier, mixing: mixing)
    }

    /// Ends the run after the cell under way, which is kept. Resume goes on with the next.
    func pauseAfterThisRun() { if phase.busy { pausing = true } }
    /// Ends the cell under way at once, without a score, and the run with it.
    func stop() {
        guard phase.busy else { return }
        stopping.set(true)
        phase = .stopping
    }

    private func begin(_ plan: BenchPlan, resuming earlier: BenchResult?, mixing: Bool = false) {
        stopping.set(false)
        pausing = false
        live = BenchLive()
        phase = .checking
        var runner = runner
        runner.keeping = plan.keeping
        work = Task { [weak self] in
            await self?.perform(plan, earlier: earlier, mixing: mixing, runner: runner)
        }
    }

    /// Writes the result and tells the window. A result that cannot be written stops the run: what is not written
    /// would be lost to a quit.
    @discardableResult
    private func store(_ value: BenchResult) -> Bool {
        result = value
        do {
            try archive.save(value)
            saved(value)
            return true
        } catch {
            phase = .failed("Can't save the result: \(error.localizedDescription)")
            return false
        }
    }

    private func finish(_ value: BenchResult, state: BenchResult.State, problem: String? = nil) {
        var value = value
        value.state = state
        value.problem = problem ?? value.problem
        if state != .paused { value.finished = Date() }
        awake.hold(false)
        current = nil
        model = nil
        pausing = false
        guard store(value) else { return }
        switch state {
        case .failed: phase = .failed(problem ?? "The benchmark stopped.")
        case .paused: phase = .paused
        default: phase = .finished
        }
    }

    /// A cell's name with its model, as `BenchResult.cell(of:)` names a run's.
    fileprivate nonisolated static func key(_ cell: BenchRunner.Cell) -> String { "\(cell.model)|\(cell.task.id)/\(cell.harness.id)/\(cell.repeat)" }
    /// What is another version now than in the last runs of a result: harnesses update themselves, and the engine may
    /// have been updated since. A version that was not known then, or is not now, says nothing.
    static func versions(since earlier: BenchResult, harnesses: [String: String], engine: String?) -> [BenchChange.Version] {
        var found: [BenchChange.Version] = []
        for harness in earlier.harnesses {
            guard let now = harnesses[harness.id], let then = earlier.runs.last(where: { $0.harness == harness.id }).flatMap(earlier.version(of:)) ?? harness.version,
                  now != then else { continue }
            found.append(.init(harness: harness.id, name: harness.name, then: then, now: now))
        }
        if let engine, let then = earlier.runs.last.flatMap(earlier.engineVersion(of:)) ?? earlier.setup.version, engine != then {
            found.append(.init(harness: nil, name: earlier.setup.engine, then: then, now: engine))
        }
        return found
    }

    private func perform(_ asked: BenchPlan, earlier: BenchResult?, mixing: Bool, runner given: BenchRunner) async {
        var plan = asked, runner = given
        let engine = runner.engine
        var now: [String: String] = [:]
        for harness in plan.harnesses { now[harness.id] = await versions(harness.id) }
        let engineNow = await engine.version()
        // The harnesses whose version is not the one the result's runs were made with: warmed up again below.
        var renewed: Set<String> = []
        var value: BenchResult
        if let earlier {
            // Of the harnesses that have runs to come: another's new version changes nothing here.
            let made = Set(earlier.counted.map(earlier.cell(of:))), skipped = Set(earlier.skipped.map(\.task))
            let open = Set(plan.cells(run: earlier.id, skipping: skipped).filter { !made.contains(Self.key($0)) }.map(\.harness.id))
            let versions = Self.versions(since: earlier, harnesses: now.filter { open.contains($0.key) }, engine: engineNow)
            // Asked before anything of the result changes: it stays as it is until the person has answered.
            guard mixing || versions.isEmpty || stopping.on else {
                phase = .idle
                changed = BenchChange(result: earlier, plan: plan, versions: versions)
                return
            }
            renewed = Set(versions.compactMap(\.harness))
            value = earlier
            value.state = .running
            value.finished = nil
            value.problem = nil
        } else {
            let id = BenchResult.identifier()
            if plan.bySpeed { plan.patience = plan.lineup.map { plan.patience(of: $0.id) }.max() ?? 1 }
            var records: [BenchHarnessRecord] = []
            for harness in plan.harnesses {
                let words = harness.arguments(prompt: "<prompt>", model: engine.reference(harness.id, plan.model), turns: plan.suite.tasks.first?.maxTurns ?? 80)
                records.append(BenchHarnessRecord(id: harness.id, name: harness.name, version: now[harness.id], args: words))
            }
            let first = plan.lineup[0]
            value = BenchResult(
                id: id, started: Date(), mac: BenchMac.current(),
                setup: BenchSetup(engine: engine.name, version: engineNow, model: first.id, window: first.window,
                                  sizeBytes: first.sizeBytes, unloadedOthers: plan.unloadOthers && !plan.others.isEmpty,
                                  models: plan.lineup.count > 1 ? plan.lineup : nil),
                suite: .init(id: plan.suite.id, version: plan.suite.version, title: plan.suite.title, tasks: plan.suite.tasks.map(\.id),
                             tier: plan.tier, preview: plan.suite.preview ? true : nil),
                settings: .init(repeats: plan.repeats, patience: plan.patience, maxTurns: plan.suite.tasks.map(\.maxTurns).max() ?? 80,
                                keeping: plan.keeping, patienceBy: plan.bySpeed ? "speed" : nil),
                harnesses: records)
            // What is known of each model's speed before it is loaded.
            if plan.bySpeed {
                for id in value.models where plan.slowness[id] != nil {
                    value.note(id) { $0.slowness = plan.slowness[id]; $0.patience = plan.patience(of: id) }
                }
            }
        }
        // Repeat the Close Calls goes on with a finished result: its close calls run twice more. Repeat Every Task runs
        // each task once more.
        if !plan.closeCalls.isEmpty { value.settings.closeCalls = plan.closeCalls }
        if plan.repeats > value.settings.repeats { value.settings.repeats = plan.repeats }
        result = value
        runner.notes = { [archive, id = value.id] in archive.keep($0, of: $1, in: id) }

        // The Mac first: the programs the tasks need, and the sandbox. Nothing runs if the sandbox does not hold.
        let found = await toolchains()
        value.skipped = plan.suite.tasks.compactMap { task in found.reason(for: task).map { BenchSkip(task: task.id, reason: $0) } }
        let check = await BenchSandbox.selfTest(port: engine.port, outside: outside, hidden: runner.hidden, root: runner.root)
        guard check.ok else { return finish(value, state: .failed, problem: check.problem) }
        // The person's own tasks have their answers on this Mac, in the project itself: shut, and tried whether they are.
        if plan.suite.id == BenchOwn.suite {
            let tasks = plan.suite.tasks.compactMap { try? OwnTask.read($0.folder) }
            guard tasks.count == plan.suite.tasks.count else { return finish(value, state: .failed, problem: "One of your tasks can't be read. Nothing was run.") }
            guard let places = await places(tasks) else { return finish(value, state: .failed, problem: "Where the answers to your tasks are is not known. Nothing was run.") }
            runner.hidden += places.all
            if let problem = await OwnSeal.test(places.tried, hidden: runner.hidden, root: runner.root).problem {
                return finish(value, state: .failed, problem: problem)
            }
        }
        // Where the tasks came from, as their hashes say now. A result begun before its tasks changed can't go on with
        // the new ones; one from before hashes were recorded goes on without them, so it is never taken for Standard.
        let provenance = plan.suite.id == BenchOwn.suite ? nil : await BenchProvenance.make(plan.suite, patience: plan.patience, proxy: engine.proxy != nil)
        if let then = value.provenance, let provenance, !then.changed(provenance).isEmpty {
            let changed = then.changed(provenance)
            return finish(value, state: .failed, problem: "The tasks changed since this result began: \(BenchAdvisor.list(changed)). "
                          + "Start a new run to compare them.")
        }
        if earlier == nil { value.provenance = provenance }
        var missing: [String] = []
        if engine.usage(Date()) == nil { missing.append("its count of tokens") }
        if await engine.memory() == nil { missing.append("the model's memory") }
        value.setup.missing = missing
        guard store(value), !stopping.on else { return finish(value, state: .stopped) }
        awake.hold(true)

        phase = .loading
        if plan.unloadOthers {
            for other in plan.others where other != plan.model { _ = await engine.unload(other) }
        }

        // Model by model: each is loaded once, the one before unloaded first, and every harness warmed up on it.
        let skipped = Set(value.skipped.map(\.task))
        let cells = plan.cells(run: value.id, skipping: skipped)
        let several = plan.lineup.count > 1
        var loaded: String?
        /// The cells given up after two setup problems. A result that is gone on with tries them again: what was wrong
        /// then may be right now.
        var given: Set<String> = []
        /// How many cells in a row were given up.
        var lost = 0
        /// The harnesses left out in this go, each with its model. A result that is gone on with tries them again first.
        var out: Set<String> = []
        func left(_ cell: BenchRunner.Cell) -> Bool {
            // A cell already scored is not run again, nor one of a harness that was left out on its model.
            !given.contains(Self.key(cell)) && !out.contains(cell.model + "|" + cell.harness.id)
                && !value.runs.contains { $0.outcome.counts && value.cell(of: $0) == Self.key(cell) }
        }
        /// Writes down that a harness's tasks on a model are not run, and why. Its earlier runs there stay.
        func leave(_ harness: BenchHarness, _ model: String, _ cold: BenchColdStart) {
            var cold = cold
            cold.leftOut = true
            value.warm(harness.id, model, cold)
            out.insert(model + "|" + harness.id)
        }
        for (place, chosen) in plan.lineup.enumerated() {
            let mine = cells.filter { $0.model == chosen.id }
            // A model whose cells are all done, as when a result is resumed, is not loaded again.
            guard mine.contains(where: left) else { continue }
            if stopping.on { return finish(value, state: .stopped) }
            model = several ? chosen.id : nil
            phase = .loading
            if let loaded, loaded != chosen.id { _ = await engine.unload(loaded) }
            if case .failed(let why) = await engine.load(chosen.id) {
                return finish(value, state: value.runs.isEmpty ? .failed : .paused, problem: "Can't load \(chosen.id): \(why)")
            }
            loaded = chosen.id
            let began = Date()
            // What the model does when a harness asks for no effort: one model at two efforts does as differently as two.
            if value.facts(of: chosen.id).effort == nil, let thinks = await engine.catalog("pi").model(chosen.id)?.traits.unasked {
                value.note(chosen.id) { $0.effort = thinks ? "on" : "off" }
            }

            // One tool call, asked of each model before its runs: a harness works by them, and a model that makes none would
            // fail every task of the night the same way. Only a plain no counts, given twice: a slow answer, one cut off as it
            // thought, or an engine that refused the question say nothing of the model.
            if value.facts(of: chosen.id).toolCheck != "called", let question = engine.question {
                await idle(engine)
                if stopping.on { return finish(value, state: .stopped) }
                var word = Self.word(of: await question(chosen.id))
                if let first = word, first != "called", !stopping.on { word = Self.word(of: await question(chosen.id)) }
                value.note(chosen.id) { $0.toolCheck = word }
                if let word, word != "called", !plan.anyway {
                    let why = BenchPlan.noTools(chosen.id, text: word == "text", engine: engine.name)
                    for harness in plan.harnesses { leave(harness, chosen.id, BenchColdStart(harness: harness.id, error: why)) }
                    guard store(value) else { awake.hold(false); return }
                }
            }
            // A model whose speed isn't known yet: how fast it writes, now that it has answered once. Its warm-ups go by that,
            // and one that couldn't be timed has time to spare for them, as it may be slow, and able all the same.
            let known = !plan.bySpeed || plan.slowness[chosen.id] != nil
            var writing: Double?
            if !known, let pace = engine.pace, plan.harnesses.contains(where: { !out.contains(chosen.id + "|" + $0.id) }) {
                await idle(engine)
                if stopping.on { return finish(value, state: .stopped) }
                writing = await pace(chosen.id)
            }
            let ready = known ? plan.patience(of: chosen.id) : writing.map { BenchPlan.patience(slowness: BenchPlan.slowness(Speed(generation: $0))) } ?? 4

            for harness in plan.harnesses where !out.contains(chosen.id + "|" + harness.id) {
                guard value.coldStart(of: harness.id, model: chosen.id)?.ok != true || renewed.contains(harness.id) else { continue }
                if stopping.on { return finish(value, state: .stopped) }
                phase = .warming(harness.name)
                await idle(engine)
                let folder = BenchPlan.folder(value.id, model: place)
                func warm() async -> BenchColdStart {
                    await runner.warmUp(harness, model: chosen.id, window: chosen.window, run: folder, patience: ready,
                                        stop: { [stopping] in stopping.on })
                }
                var cold = await warm()
                // One that ran out of its time would do so again; any other failure is tried once more.
                if cold.setup || cold.leftOut == true && cold.error != BenchColdStart.late, !stopping.on { cold = await warm() }
                if stopping.on { return finish(value, state: .stopped) }
                if cold.leftOut == true, !plan.anyway {
                    leave(harness, chosen.id, cold)
                } else {
                    cold.leftOut = nil
                    value.warm(harness.id, chosen.id, cold)
                }
                guard store(value) else { awake.hold(false); return }
            }

            // Its speed, now that it has answered: its tasks' limits go by it. A model that has runs already keeps theirs.
            if !known, !value.counted.contains(where: { value.model(of: $0) == chosen.id }) {
                let slow = BenchPlan.slowness(BenchPlan.speed(writing: writing, warm: engine.usage(began)))
                plan.slowness[chosen.id] = slow
                value.note(chosen.id) { $0.slowness = slow; $0.patience = plan.patience(of: chosen.id) }
                let longest = value.settings.patience
                plan.patience = longest
                value.provenance?.patience = longest
                self.plan = plan
                guard store(value) else { awake.hold(false); return }
            }

            for cell in mine where left(cell) {
                // A cell that met a setup problem gets one more try.
                var tries = 0
                while tries < 2 {
                    if stopping.on { return finish(value, state: .stopped) }
                    if pausing { return finish(value, state: .paused) }
                    phase = .waiting
                    await idle(engine)
                    if stopping.on { return finish(value, state: .stopped) }
                    phase = .running
                    var numbered = cell
                    numbered.order = value.runs.count + 1
                    numbered.patience = plan.patience(of: chosen.id)
                    current = numbered
                    live = BenchLive()
                    var run = await runner.run(numbered, stop: { [stopping] in stopping.on }, live: { [weak self] update in
                        Task { @MainActor in self?.live = update }
                    })
                    if stopping.on { return finish(value, state: .stopped) }
                    if run.model == nil { run.model = cell.model }
                    run.version = now[cell.harness.id]
                    run.engineVersion = engineNow
                    // An engine that went away during a run failed it, not the harness. Once: an engine that goes away
                    // at the same task again may do so for what the harness asks of it.
                    let gone = run.outcome != .passed ? await Self.gone(engine) : false
                    if gone, run.outcome.counts, !value.runs.contains(where: { $0.outcome == .infra && value.cell(of: $0) == Self.key(cell) }) {
                        run.error = "\(engine.name) stopped answering during the run." + (run.error.map { " " + $0 } ?? "")
                        run.outcome = .infra
                    }
                    value.runs.append(run)
                    if ["serious", "critical"].contains(run.thermal) { value.hot = true }
                    guard store(value) else { awake.hold(false); return }
                    if gone {
                        // It is waited for a while, as it comes back by itself after an update; then the run pauses, so that
                        // the cells that are left are not used up on an engine that is not there.
                        phase = .waiting
                        current = nil
                        guard await back(engine) else {
                            return stopping.on ? finish(value, state: .stopped)
                                : finish(value, state: .paused, problem: "\(engine.name) stopped answering. Start it, then choose Resume to go on.")
                        }
                        if case .failed(let why) = await engine.load(chosen.id) {
                            return finish(value, state: .paused, problem: "\(engine.name) went away and can't load \(chosen.id): \(why)")
                        }
                    }
                    if run.outcome != .infra { lost = 0; break }
                    tries += 1
                    guard tries == 2 else { continue }
                    given.insert(Self.key(cell))
                    lost += 1
                    // Two in a row: whatever is wrong is not of one task, and the rest would go the same way.
                    if lost == 2, mine.contains(where: left) {
                        return finish(value, state: .paused, problem: "Two runs in a row could not \(run.verdict.unchecked == true ? "be checked" : "start"): \(BenchFormat.sentence(run.error ?? "a setup problem")) "
                                      + "When that is right again, choose Resume to go on.")
                    }
                }
            }
        }
        await BenchSandbox.prune(root: runner.root, keep: [value.id])
        // Nothing ran at all: that is no result, and the reason is what there is to say.
        if value.counted.isEmpty, let why = BenchAdvisor.leftOut(value).first {
            return finish(value, state: .paused, problem: "No task was run. " + why.text)
        }
        finish(value, state: .finished)
    }
    /// What a result keeps of the answer to the tool question: "called", or "none" and "text" where it made no call that
    /// the engine could read. Nil where the answer says neither.
    private nonisolated static func word(of result: ToolProbe.Result) -> String? {
        switch result {
        case .called: "called"
        case .noCall: "none"
        case .text: "text"
        case .malformed, .truncated, .refused, .timeout, .unreachable: nil
        }
    }

    /// Waits until the engine answers nothing else and no chat of the app works on it, for a while. Another client's requests would slow the run and
    /// count against it; a run that met them anyway is marked contended.
    private func idle(_ engine: BenchEngine) async {
        let clock = SuspendingClock(), began = clock.now
        while clock.now - began < idlePatience, !stopping.on {
            let busy = await engine.busy() ?? 0
            guard busy > 0 || chatWorks() else { return }
            try? await Task.sleep(for: idleStep)
        }
    }
    /// Whether nothing answers where the engine is.
    private static func gone(_ engine: BenchEngine) async -> Bool { !Catalog.answered(await engine.catalog("claude").state) }
    /// Waits for an engine that went away. False when it did not come back in time, or the run was stopped or paused.
    private func back(_ engine: BenchEngine) async -> Bool {
        let clock = SuspendingClock(), began = clock.now
        while clock.now - began < enginePatience, !stopping.on, !pausing {
            try? await Task.sleep(for: idleStep)
            if await !Self.gone(engine) { return true }
        }
        return false
    }

    /// Waits for the run to end, for the checks.
    func settle() async { await work?.value }
}
