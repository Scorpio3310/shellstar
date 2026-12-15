import Foundation
import Synchronization

/// What a benchmark is asked to do: one model, the harnesses, the tasks, how many times each.
struct BenchPlan: Equatable, Sendable {
    var suite: BenchSuite
    var harnesses: [BenchHarness]
    var model: String
    var window: Int?
    var sizeBytes: Int?
    var repeats = 1
    var patience = 1.0
    /// Loaded models to unload first: headroom changes speed.
    var others: [String] = []
    var unloadOthers = true
    var keeping = BenchSandbox.Keeping.week

    static let repeatChoices = [1, 3, 5]
    static let patienceChoices = [1.0, 2.0, 4.0]

    /// Every cell in the order it runs: task by task, each task's repeats together, and the harnesses' order turned one
    /// step for each task and each repeat (A B C, then B C A, then C A B). Thermal drift, a warming cache and other
    /// load are then spread over the harnesses instead of landing on one.
    func cells(run: String, skipping skipped: Set<String> = []) -> [BenchRunner.Cell] {
        var cells: [BenchRunner.Cell] = []
        let tasks = suite.tasks.filter { !skipped.contains($0.id) }
        for (index, task) in tasks.enumerated() {
            for number in 1 ... max(repeats, 1) {
                let turn = harnesses.isEmpty ? 0 : (index + number - 1) % harnesses.count
                for harness in harnesses[turn...] + harnesses[..<turn] {
                    cells.append(BenchRunner.Cell(run: run, task: task, harness: harness, model: model, window: window, repeat: number,
                                                  order: cells.count + 1, patience: patience))
                }
            }
        }
        return cells
    }

    /// Seconds the whole run should take: what earlier runs of the same model and harness took on each task, else a
    /// third of the task's time. Warm-ups, scoring and the engine's bookkeeping are added.
    func estimate(history: [BenchResult] = [], skipping skipped: Set<String> = []) -> Double {
        let earlier = history.filter { $0.setup.model == model }
        func past(_ task: String, _ harness: String) -> Double? {
            BenchStats.median(earlier.flatMap { $0.counted.filter { $0.task == task && $0.harness == harness }.map(\.wall) })
        }
        var total = 0.0
        for cell in cells(run: "estimate", skipping: skipped) {
            total += (past(cell.task.id, cell.harness.id) ?? Double(cell.task.timeout) * patience / 3) + 15
        }
        for harness in harnesses {
            total += BenchStats.median(earlier.compactMap { $0.harnesses.first { $0.id == harness.id }?.coldStart?.seconds }) ?? 120
        }
        return total
    }

    /// A plan that goes on with a result that was paused, stopped or left by a quit: the same suite, harnesses and settings.
    static func resuming(_ result: BenchResult, suites: [BenchSuite]) -> BenchPlan? {
        guard let found = suites.first(where: { $0.id == result.suite.id && $0.version == result.suite.version }) else { return nil }
        var suite = found
        suite.tasks = result.suite.tasks.compactMap { id in found.tasks.first { $0.id == id } }
        let harnesses = result.harnesses.compactMap { BenchHarness.named($0.id) }
        guard suite.tasks.count == result.suite.tasks.count, harnesses.count == result.harnesses.count else { return nil }
        return BenchPlan(suite: suite, harnesses: harnesses, model: result.setup.model, window: result.setup.window,
                         sizeBytes: result.setup.sizeBytes, repeats: result.settings.repeats, patience: result.settings.patience,
                         unloadOthers: false, keeping: result.settings.keeping)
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

    @ObservationIgnored var runner: BenchRunner
    @ObservationIgnored let archive: BenchArchive
    /// Whether one of the app's chats is working: the engine would then serve two masters.
    @ObservationIgnored var chatsBusy: @MainActor () -> Bool = { false }
    @ObservationIgnored var toolchains: @Sendable () async -> BenchToolchains = { await BenchToolchains.look() }
    @ObservationIgnored var versions: @Sendable (String) async -> String? = { _ in nil }
    /// Where the self-test tries to connect, which must fail.
    @ObservationIgnored var outside: (host: String, port: Int) = ("1.1.1.1", 443)
    /// How long to wait for the engine to finish other requests before each cell, and how often to look.
    @ObservationIgnored var idlePatience: Duration = .seconds(300)
    @ObservationIgnored var idleStep: Duration = .seconds(2)
    /// Told when a result has been written: the window's history reads it again.
    @ObservationIgnored var saved: @MainActor (BenchResult) -> Void = { _ in }
    @ObservationIgnored private let stopping = BenchSwitch()
    @ObservationIgnored private let awake = KeepAwake(reason: "Shellstar: a harness benchmark is running")
    @ObservationIgnored private var work: Task<Void, Never>?

    init(runner: BenchRunner, archive: BenchArchive = BenchArchive()) {
        self.runner = runner
        self.archive = archive
    }

    var holdingAwake: Bool { awake.holding }

    #if TESTING
    /// For the pictures: a run under way as the window shows it, with nothing running.
    func pretend(_ result: BenchResult, phase: Phase, current: BenchRunner.Cell?, live: BenchLive) {
        self.result = result
        self.phase = phase
        self.current = current
        self.live = live
    }
    #endif

    /// Why an engine on another computer is not benchmarked: its sandbox lets a run reach this Mac alone, and the
    /// engine's port here may be another program's.
    static func remote(_ engine: String) -> String {
        "\(engine) is on another computer. The benchmark runs harnesses only against an engine on this Mac."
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

    /// Goes on with a result that was paused, stopped, or left behind when the app quit.
    func resume(_ earlier: BenchResult, plan: BenchPlan) {
        guard !phase.busy else { return }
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
        begin(plan, resuming: earlier)
    }

    /// Ends the run after the cell under way, which is kept. Resume goes on with the next.
    func pauseAfterThisRun() { if phase.busy { pausing = true } }
    /// Ends the cell under way at once, without a score, and the run with it.
    func stop() {
        guard phase.busy else { return }
        stopping.set(true)
        phase = .stopping
    }

    private func begin(_ plan: BenchPlan, resuming earlier: BenchResult?) {
        stopping.set(false)
        pausing = false
        live = BenchLive()
        phase = .checking
        var runner = runner
        runner.keeping = plan.keeping
        work = Task { [weak self] in
            await self?.perform(plan, earlier: earlier, runner: runner)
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
        pausing = false
        guard store(value) else { return }
        switch state {
        case .failed: phase = .failed(problem ?? "The benchmark stopped.")
        case .paused: phase = .paused
        default: phase = .finished
        }
    }

    private func perform(_ plan: BenchPlan, earlier: BenchResult?, runner: BenchRunner) async {
        let engine = runner.engine
        var value: BenchResult
        if let earlier {
            value = earlier
            value.state = .running
            value.finished = nil
            value.problem = nil
        } else {
            let id = BenchResult.identifier()
            var records: [BenchHarnessRecord] = []
            for harness in plan.harnesses {
                let words = harness.arguments(prompt: "<prompt>", model: engine.reference(harness.id, plan.model), turns: plan.suite.tasks.first?.maxTurns ?? 80)
                records.append(BenchHarnessRecord(id: harness.id, name: harness.name, version: await versions(harness.id), args: words))
            }
            value = BenchResult(
                id: id, started: Date(), mac: BenchMac.current(),
                setup: BenchSetup(engine: engine.name, version: await engine.version(), model: plan.model, window: plan.window,
                                  sizeBytes: plan.sizeBytes, unloadedOthers: plan.unloadOthers && !plan.others.isEmpty),
                suite: .init(id: plan.suite.id, version: plan.suite.version, title: plan.suite.title, tasks: plan.suite.tasks.map(\.id)),
                settings: .init(repeats: plan.repeats, patience: plan.patience, maxTurns: plan.suite.tasks.map(\.maxTurns).max() ?? 80,
                                keeping: plan.keeping),
                harnesses: records)
        }
        result = value

        // The Mac first: the programs the tasks need, and the sandbox. Nothing runs if the sandbox does not hold.
        let found = await toolchains()
        value.skipped = plan.suite.tasks.compactMap { task in found.reason(for: task).map { BenchSkip(task: task.id, reason: $0) } }
        let check = await BenchSandbox.selfTest(port: engine.port, outside: outside, hidden: runner.hidden, root: runner.root)
        guard check.ok else { return finish(value, state: .failed, problem: check.problem) }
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
        if case .failed(let why) = await engine.load(plan.model) {
            return finish(value, state: .failed, problem: "Can't load \(plan.model): \(why)")
        }

        for harness in plan.harnesses {
            guard let index = value.harnesses.firstIndex(where: { $0.id == harness.id }), value.harnesses[index].coldStart?.ok != true else { continue }
            if stopping.on { return finish(value, state: .stopped) }
            phase = .warming(harness.name)
            await idle(engine)
            var cold = await runner.warmUp(harness, model: plan.model, window: plan.window, run: value.id, patience: plan.patience,
                                           stop: { [stopping] in stopping.on })
            if cold.setup && !stopping.on { cold = await runner.warmUp(harness, model: plan.model, window: plan.window, run: value.id,
                                                                     patience: plan.patience, stop: { [stopping] in stopping.on }) }
            value.harnesses[index].coldStart = cold
            guard store(value) else { awake.hold(false); return }
        }

        let skipped = Set(value.skipped.map(\.task))
        for cell in plan.cells(run: value.id, skipping: skipped) {
            let key = "\(cell.task.id)/\(cell.harness.id)/\(cell.repeat)"
            // A cell already scored is not run again; one that met a setup problem gets one more try.
            var tries = value.runs.filter { $0.id == key && $0.outcome == .infra }.count
            if value.runs.contains(where: { $0.id == key && $0.outcome.counts }) || tries >= 2 { continue }
            while tries < 2 {
                if stopping.on { return finish(value, state: .stopped) }
                if pausing { return finish(value, state: .paused) }
                phase = .waiting
                await idle(engine)
                if stopping.on { return finish(value, state: .stopped) }
                phase = .running
                current = cell
                live = BenchLive()
                var numbered = cell
                numbered.order = value.runs.count + 1
                let run = await runner.run(numbered, stop: { [stopping] in stopping.on }, live: { [weak self] update in
                    Task { @MainActor in self?.live = update }
                })
                if stopping.on { return finish(value, state: .stopped) }
                value.runs.append(run)
                if ["serious", "critical"].contains(run.thermal) { value.hot = true }
                guard store(value) else { awake.hold(false); return }
                tries = run.outcome == .infra ? tries + 1 : 2
            }
        }
        await BenchSandbox.prune(root: runner.root, keep: [value.id])
        finish(value, state: .finished)
    }

    /// Waits until the engine answers nothing else, for a while. Another client's requests would slow the run and
    /// count against it; a run that met them anyway is marked contended.
    private func idle(_ engine: BenchEngine) async {
        let clock = ContinuousClock(), began = clock.now
        while clock.now - began < idlePatience, !stopping.on {
            guard let busy = await engine.busy(), busy > 0 else { return }
            try? await Task.sleep(for: idleStep)
        }
    }

    /// Waits for the run to end, for the checks.
    func settle() async { await work?.value }
}
