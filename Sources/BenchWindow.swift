import AppKit
import Charts
import SwiftUI
import UniformTypeIdentifiers

/// A question asked from a project's rows, which the window sets itself up for: the models, the harnesses and the tier.
struct BenchPreset: Equatable {
    /// The models, the project's first.
    var models: [String]
    /// The harnesses. Nil for every one the benchmark can run here.
    var harnesses: [String]?
    var tier = BenchTask.Tier.quick
    /// The project it was asked from: "Use <harness> for <project>" sets that project's harness.
    var project: String?
}

/// What the Harness Benchmark window shows and remembers: the choices for a new run, the history, and the run under way.
@MainActor @Observable
final class BenchWindowModel {
    enum Selection: Hashable { case new, result(String) }
    /// The tasks a run takes: a tier of the suite of work, or another suite whole.
    enum SuiteChoice: String, CaseIterable, Identifiable {
        /// The tiers are nested: Standard holds Quick's tasks, Full holds Standard's.
        case quick, standard, full
        /// The suite of tasks that a local model often fails, to tell harnesses apart by what they solve.
        case hard
        /// The suite of before, kept for one release as Classic. Without a suite of tiers, Quick is three of its tasks.
        case core
        /// The person's own tasks (BenchOwn.swift).
        case own
        var id: String { rawValue }
        var tier: BenchTask.Tier? {
            switch self {
            case .quick: .quick
            case .standard: .standard
            case .full: .full
            case .hard, .core, .own: nil
            }
        }
        init(_ tier: BenchTask.Tier) {
            switch tier {
            case .quick: self = .quick
            case .standard: self = .standard
            case .full: self = .full
            }
        }
    }
    /// One harness as the window offers it: chosen, or greyed with the reason.
    struct Offer: Identifiable, Equatable {
        var id: String
        var name: String
        var reason: String?
        var available: Bool { reason == nil }
    }

    let coordinator: BenchCoordinator
    let archive: BenchArchive
    let suites: [BenchSuite]
    /// The person's own tasks, read when the window shows and after each change. Nil where the window has none, as in the
    /// checks that don't give it any.
    let own: BenchOwn?
    var listing = BenchOwn.Listing()
    /// What is asked about one of them, and how trying one again goes (BenchWindow+Own.swift).
    var asked: OwnQuestion?
    var again: OwnAgain?
    var trial: CheckStop?
    private(set) var history: [BenchResult] = []
    /// How many results in the folder can't be read, as after going back to an older version of the app.
    private(set) var unread = 0
    var selection = Selection.new
    /// The model, the first of a run on several.
    var model = ""
    /// The models a run adds after the first, to compare models as well as harnesses.
    var more: [String] = []
    var chosen: Set<String> = Set(BenchHarness.supported.map(\.id))
    var suiteChoice = SuiteChoice.core
    var repeats = 1
    var patience = 1.0
    var unloadOthers = true
    /// The project the window was opened for from its rows, if it was.
    var project: String?
    /// The sheet that says what a run will do, before it does.
    var confirming = false
    /// The run whose detail is open.
    var detail: BenchRun?
    /// A result that could not go to the Trash, until the person says whether it goes for good.
    var undisposed: BenchResult?
    var notice = ""
    private(set) var toolchains: BenchToolchains?
    @ObservationIgnored weak var state: PickerState?
    /// Reads the engine again before a start. The app sets it.
    @ObservationIgnored var refresh: () -> Void = {}
    /// Puts text in a file the person chooses. The checks replace it: they never show a panel.
    @ObservationIgnored var exporter: @MainActor (_ text: String, _ name: String, _ type: UTType) -> Void = BenchWindowModel.savePanel
    /// Puts files in a folder the person chooses, by their paths in it, for Harbor's job folder. The checks replace it too.
    @ObservationIgnored var folderExporter: @MainActor (_ files: [String: Data], _ name: String) -> Void = BenchWindowModel.saveFolder
    /// Whether this Mac has a lid. The checks replace it.
    @ObservationIgnored var lid = BenchMac.lid
    /// The hashes of the suites in this app, once read: `sha256:<suite>` and `sha256:<suite>/<task>`.
    private(set) var hashes: [String: String] = [:]

    init(coordinator: BenchCoordinator, archive: BenchArchive, suites: [BenchSuite], state: PickerState?, own: BenchOwn? = nil) {
        self.coordinator = coordinator
        self.own = own
        self.archive = archive
        self.suites = suites
        self.state = state
        reload()
        suiteChoice = defaultChoice
        coordinator.saved = { [weak self] result in self?.saved(result) }
    }

    func reload() {
        history = archive.all()
        unread = max(0, archive.count - history.count)
        readOwn()
    }
    private func saved(_ result: BenchResult) {
        if let index = history.firstIndex(where: { $0.id == result.id }) { history[index] = result } else { history.insert(result, at: 0) }
        state?.noteBenchmark(history)
        state?.measureBenchmark(root: coordinator.runner.root)
    }
    /// Measures the run folders, and asks the account's shell once which programs the tasks can use.
    func look() async {
        state?.measureBenchmark(root: coordinator.runner.root)
        // A custom endpoint not yet asked which ways it answers refuses every harness: look at it now, as a chat does.
        state?.examineEndpointIfNeeded()
        // The suites' hashes, for whether a result is Standard and its tasks the same as this app's.
        if hashes.isEmpty { hashes = await BenchProvenance.shipped(suites) }
        guard toolchains == nil else { return }
        toolchains = await coordinator.toolchains()
    }

    // MARK: Choices

    /// How long run folders stay. The app keeps the choice for every benchmark, and Reset to Defaults puts it back.
    var keeping: BenchSandbox.Keeping {
        get { state?.benchmarkKeeping ?? .week }
        set { state?.setBenchmarkKeeping(newValue) }
    }
    /// What the run folders take on the disk, once measured.
    var folders: Int? { state?.benchmarkFolders }
    /// Deletes every run folder but those of a run under way. Results stay.
    func deleteFolders() { state?.deleteBenchmarkFolders(keep: state?.benchmarkRunning() ?? [], root: coordinator.runner.root) }

    /// The engine's name, as the window says it.
    var engine: String { state?.engine.name ?? EngineKind.standard.name }
    /// Whether the engine loads and unloads models when asked.
    var loadable: Bool { state?.loadable ?? true }
    /// The models a benchmark can run on: those of this Mac. One that the engine only passes requests on to, as Ollama
    /// does with its cloud models, would send every task out and measure somebody else's computer.
    var models: [Model] { (state?.catalog.models ?? []).filter { !$0.id.isEmpty && !$0.cloud } }
    /// Whether a result, made before cloud models were left out, ran on one: it is shown, and does not go on.
    private func away(_ result: BenchResult) -> Bool { state?.catalog.models.contains { $0.cloud && result.models.contains($0.id) } ?? false }
    var chosenModel: Model? { models.first { $0.id == model } ?? models.first { $0.loaded } ?? models.first }
    /// The models a run takes, in their order: the one chosen, then those added, as the engine lists them.
    var lineup: [Model] {
        guard let first = chosenModel else { return [] }
        return [first] + models.filter { more.contains($0.id) && $0.id != first.id }
    }
    /// Adds a model to the run, or takes it out.
    func include(_ id: String, _ on: Bool) {
        var picked = Set(more)
        if on { picked.insert(id) } else { picked.remove(id) }
        more = models.map(\.id).filter { picked.contains($0) && $0 != chosenModel?.id }
    }

    /// The suite of work, with its tiers: the one marked the default, else the first with tiers.
    var work: BenchSuite? { suites.first { $0.default && !$0.tiers.isEmpty } ?? suites.first { !$0.tiers.isEmpty } }
    /// The suite of before. Without a suite of work, whatever suite there is.
    var core: BenchSuite? { suites.first { $0.id == BenchResult.Suite.classic } ?? (work == nil ? suites.first : nil) }
    /// The suite of hard tasks, where the app has it.
    var hard: BenchSuite? { suites.first { $0.id == BenchResult.Suite.hard } }
    /// The choices of tasks the window offers: the suite of work's tiers, Hard, then Classic.
    var choices: [SuiteChoice] {
        let tiers = work?.tiers.map(SuiteChoice.init) ?? [], hard: [SuiteChoice] = hard == nil ? [] : [.hard]
        guard core != nil else { return tiers + hard }
        return (tiers.isEmpty ? [.quick] : tiers) + hard + [.core]
    }
    /// Quick, where there is a suite of work. The suite of before alone, as a Mac without the new tasks has it, is run whole.
    var defaultChoice: SuiteChoice {
        guard let work else { return .core }
        return work.tiers.contains(.quick) ? .quick : work.tiers.first.map(SuiteChoice.init) ?? .core
    }
    func suite(_ choice: SuiteChoice) -> BenchSuite? {
        if let tier = choice.tier, let work, work.tiers.contains(tier) {
            // The tier's tasks under the suite's own name: the result says the tier apart.
            var picked = work.tier(tier)
            picked.title = work.title
            return picked
        }
        if choice == .own { return ownSuite }
        if choice == .hard { return hard }
        guard let core else { return nil }
        return choice == .quick ? core.quick() : core
    }
    var suite: BenchSuite? { suite(suiteChoice) }
    /// A choice's name: "Quick", "Hard", "Classic".
    func name(_ choice: SuiteChoice) -> String {
        if choice == .own { return BenchOwn.title }
        if choice == .hard { return hard?.title ?? "Hard" }
        if choice == .core { return work == nil ? "Core" : "Classic" }
        return choice.tier?.title ?? "Quick"
    }
    /// A choice's name and its count of tasks: "Quick (4 tasks)".
    func title(_ choice: SuiteChoice) -> String {
        let count = suite(choice)?.tasks.count ?? 0
        return "\(name(choice)) (\(count) \(count == 1 ? "task" : "tasks"))"
    }
    /// A choice's count of tasks and how long it would take with the models and harnesses chosen: "4 tasks · about 1 h 05 min".
    func detail(_ choice: SuiteChoice) -> String {
        let count = suite(choice)?.tasks.count ?? 0
        var text = "\(count) \(count == 1 ? "task" : "tasks")"
        if count > 0, let plan = plan(for: choice) {
            text += " · about " + BenchWindowModel.rounded(plan.estimate(history: history, skipping: skipped(plan.suite), speeds: speeds))
        }
        if previewed(choice) { text += " · Preview" }
        return text
    }
    /// Whether a choice's tasks are still being checked against real models.
    private func previewed(_ choice: SuiteChoice) -> Bool { (choice == .hard ? hard : choice.tier == nil ? nil : work)?.preview == true }
    /// What the window says of a suite whose tasks are still being checked against real models.
    var preview: String {
        guard previewed(suiteChoice) else { return "" }
        if suiteChoice == .hard {
            return "Preview: tasks a local model is meant to fail about half the time, to tell harnesses apart by what they solve and not only "
                + "by their time. How hard they are is still being checked against real models, so read its results as a first look."
        }
        guard let work else { return "" }
        return "Preview: the \(work.title) suite is new, and how hard its tasks are is still being checked against real models. "
            + "Read its results as a first look. Classic is the suite of before."
    }
    /// What the engine measured of each model's speed, for the estimates.
    var speeds: [String: Speed] { state?.speeds ?? [:] }
    /// A duration as an estimate says it: "1 h 05 min" without seconds, and whole hours without minutes.
    static func rounded(_ seconds: Double) -> String {
        let minutes = seconds >= 3600 ? (seconds / 300).rounded() * 300 : seconds >= 600 ? (seconds / 60).rounded() * 60 : seconds
        return BenchFormat.duration(minutes).replacingOccurrences(of: " 00 min", with: "")
    }

    /// The harnesses the benchmark runs, those that can run here first, the others greyed with why.
    var offers: [Offer] {
        // The smallest window of the models a run takes: a harness must fit every one.
        let smallest = lineup.filter { $0.limit != nil }.min { $0.limit! < $1.limit! }
        let window = smallest?.limit ?? chosenModel?.limit
        return BenchHarness.supported.map { bench in
            let harness = state?.harness(bench.id) ?? Harness.named(bench.id)
            var reason: String?
            // A harness the benchmark starts itself is one the app's list of another engine can't say is installed:
            // the account's shell says, as it says of the tasks' programs.
            var installed = harness.installed
            if let engine = state?.engine, engine.kind != .omlx, bench.starts, let toolchains { installed = toolchains.has(bench.id) }
            if let engine = state?.engine, engine.kind != .omlx,
               let why = BenchEngine.refusal(bench.id, on: engine, benchmark: !BenchEngine.direct) { reason = why }
            else if !installed { reason = "Not installed" }
            else if let minimum = harness.minimum, let window, window < minimum {
                reason = "Needs \(Catalog.size(minimum)) context" + (lineup.count > 1 ? ", more than \(smallest?.id ?? "a model") has" : "")
            }
            return Offer(id: bench.id, name: harness.name, reason: reason)
        }
        .sorted { a, b in
            func rank(_ offer: Offer) -> (Int, Int) {
                (offer.available ? 0 : 1, BenchHarness.supported.firstIndex { $0.id == offer.id } ?? 99)
            }
            return rank(a) < rank(b)
        }
    }
    /// The harnesses this Mac lists that the benchmark can't run, with why (see `BenchHarness.reason`). Empty when there
    /// are none.
    var others: String {
        let listed = (state?.harnesses ?? Harness.known).filter { !Harness.apps.contains($0.id) && BenchHarness.named($0.id) == nil }
        return BenchHarness.reason(listed.map(\.id))
    }
    var harnesses: [BenchHarness] {
        let open = Set(offers.filter(\.available).map(\.id))
        return BenchHarness.supported.filter { chosen.contains($0.id) && open.contains($0.id) }
    }
    var skipped: Set<String> { suite.map(skipped) ?? [] }
    /// Every task of the suites, by name, for the kind and language the grid says beside each.
    var tasks: [String: BenchTask] {
        Dictionary(all.flatMap(\.tasks).map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
    }
    /// The tasks of a suite this Mac lacks a program for.
    func skipped(_ suite: BenchSuite) -> Set<String> {
        guard let toolchains else { return [] }
        return Set(suite.tasks.filter { toolchains.reason(for: $0) != nil }.map(\.id))
    }

    var plan: BenchPlan? { plan(for: suiteChoice) }
    func plan(for choice: SuiteChoice) -> BenchPlan? {
        guard let suite = suite(choice), let model = chosenModel, !harnesses.isEmpty else { return nil }
        // The models after the first are unloaded too, to give the first its headroom. Each is loaded in its turn.
        let others = loadable ? models.filter { $0.loaded && $0.id != model.id }.map(\.id) : []
        var plan = BenchPlan(suite: suite, harnesses: harnesses, model: model.id, window: model.limit, sizeBytes: model.size,
                             repeats: repeats, patience: patience, others: others, unloadOthers: unloadOthers,
                             keeping: keeping)
        let lineup = self.lineup
        if lineup.count > 1 { plan.models = lineup.map { BenchSetup.Model(id: $0.id, window: $0.limit, sizeBytes: $0.size) } }
        if let tier = choice.tier, work?.tiers.contains(tier) == true { plan.tier = tier }
        return plan
    }
    /// Why Start is not there to press, in a sentence. Empty when it is.
    var blocker: String {
        if coordinator.phase.busy { return "A benchmark is running." }
        if trial != nil { return "One of your tasks is being tried." }
        if state?.engine.local == false { return BenchCoordinator.remote(engine) }
        if suites.isEmpty { return "The benchmark's tasks are missing from the app." }
        if models.isEmpty, state?.catalog.models.contains(where: \.cloud) == true {
            return "\(engine) has only cloud models, and a benchmark runs on this Mac. Download a model in it."
        }
        if models.isEmpty { return "\(engine) lists no model. Start \(engine), or download a model in it." }
        if suiteChoice == .own, listing.tasks.isEmpty { return OwnTasksList.empty }
        if harnesses.isEmpty { return "Choose at least one harness that can run." }
        if chatsWorking { return "A chat is working. Start when it is done: both would share \(engine)." }
        if let suite, skipped.count == suite.tasks.count { return toolchains.flatMap { tools in suite.tasks.first.flatMap(tools.reason) } ?? "" }
        return ""
    }
    var chatsWorking: Bool { state?.terminals.chats.contains { $0.activity == .working } ?? false }
    var estimate: String {
        guard let plan else { return "" }
        return "About " + BenchWindowModel.rounded(plan.estimate(history: history, skipping: skipped, speeds: speeds))
    }
    /// What will happen, said before it does.
    var summary: String {
        guard let plan else { return "" }
        let lineup = plan.lineup
        var parts: [String] = []
        if lineup.count == 1 {
            parts.append("Loads \(plan.model).")
        } else {
            parts.append("Runs on \(lineup.count) models, one after another: loads \(lineup[0].id), then " + BenchAdvisor.list(lineup.dropFirst().map(\.id))
                         + ", each in its turn, unloading the one before.")
        }
        if plan.unloadOthers && loadable && !plan.others.isEmpty {
            parts.append("Unloads " + BenchAdvisor.list(plan.others) + (lineup.count > 1 ? " first." : "."))
        }
        let cells = plan.cells(run: "", skipping: skipped).count
        let each = lineup.count > 1 ? " on each model" : ""
        parts.append("Runs \(BenchAdvisor.list(plan.harnesses.map(\.name))) on \(plan.suite.tasks.count - skipped.count) tasks"
            + (plan.repeats > 1 ? ", \(plan.repeats) times each" : "") + each + ": \(cells) runs, one at a time, after a warm-up of each" + each + ".")
        let folder = (BenchSandbox.root.path as NSString).abbreviatingWithTildeInPath
        parts.append("Each agent works with every permission, but inside a copy in \(folder), with no network beyond \(engine).")
        parts.append("The Mac stays awake" + (lid ? ". If it sleeps with its lid closed, the benchmark waits until it wakes, and that time is not counted" : "")
                     + ". \(estimate)" + (lineup.count > 1 ? ", the models' times added up." : "."))
        return parts.joined(separator: " ")
    }
    /// Where a run would have too few tasks to call a gap in success, the plain words for it. Empty otherwise. The test
    /// is over tasks, so repeats do not help.
    var weak: String {
        guard let plan, plan.harnesses.count > 1 || plan.lineup.count > 1 else { return "" }
        let tasks = plan.suite.tasks.count - skipped.count
        guard tasks > 0, tasks < BenchStats.fewestTasks else { return "" }
        if suiteChoice == .own { return OwnNote.text(tasks) }
        return "With \(tasks) \(tasks == 1 ? "task" : "tasks"), no gap in success can be called, however often each runs: that takes at least "
            + "\(BenchStats.fewestTasks) tasks that one solved more often than the other. It tells time, tokens, broken tests and tool fit. "
            + "To tell success apart, choose Standard or Full."
    }
    /// The smallest gap in success the plan can tell from chance, in one line, where it compares something and has
    /// enough tasks to call one at all. From the spread of earlier results of the suite on this Mac, else the defaults.
    var power: String {
        guard let plan, weak.isEmpty, plan.harnesses.count > 1 || plan.lineup.count > 1 else { return "" }
        let tasks = plan.suite.tasks.count - skipped.count
        guard tasks > 0 else { return "" }
        return BenchStats.power(tasks: tasks, repeats: max(plan.repeats, 1), variances: BenchStats.variances(history, suite: plan.suite.id))
    }
    /// What may make the figures less telling, said before the start.
    var cautions: [String] {
        var found: [String] = []
        let mac = BenchMac.current()
        if mac.power == "battery" { found.append("The Mac runs on battery: it may slow down, and sleeps if its lid is closed.") }
        if mac.lowPower { found.append("Low Power Mode is on: runs will be slower than they could be.") }
        if let toolchains, let suite {
            for task in suite.tasks { if let reason = toolchains.reason(for: task) { found.append("\(task.title) is left out: \(reason).") } }
        }
        if !weak.isEmpty { found.append(weak) }
        return found
    }

    // MARK: Actions

    func start() {
        guard let plan, blocker.isEmpty else { return }
        confirming = false
        refresh()
        coordinator.start(plan)
        if let id = coordinator.result?.id { selection = .result(id) }
        Task { [weak self] in
            // The coordinator names its result once it has asked the harnesses their versions.
            for _ in 0 ..< 100 {
                guard let self else { return }
                if let id = self.coordinator.result?.id { self.selection = .result(id); return }
                try? await Task.sleep(for: .milliseconds(50))
            }
        }
    }
    /// Whether a result can go on: paused, stopped, or left when the app quit, and its tasks are still the same.
    func resumable(_ result: BenchResult) -> Bool {
        guard result.state != .finished, result.state != .failed || !result.runs.isEmpty, !running(result), !away(result) else { return false }
        // A task whose hash is not the one it ran with changed since: the runs to come would not compare.
        if let tasks = result.provenance?.tasks, !hashes.isEmpty,
           tasks.contains(where: { task in hashes["sha256:\(result.suite.id)/\(task.id)"].map { $0 != task.sha256 } ?? false }) { return false }
        return BenchPlan.resuming(result, suites: all) != nil && result.done < result.planned
    }
    func running(_ result: BenchResult) -> Bool { coordinator.phase.busy && coordinator.result?.id == result.id }
    func resume(_ result: BenchResult) {
        guard resumable(result), let plan = BenchPlan.resuming(result, suites: all) else { return }
        refresh()
        coordinator.resume(result, plan: plan)
        selection = .result(result.id)
    }
    /// The answer that a result goes on although a harness or the engine is another version now.
    func goOn(_ change: BenchChange) {
        refresh()
        coordinator.resume(change.result, plan: change.plan, mixing: true)
        selection = .result(change.result.id)
    }
    func runAgain(_ result: BenchResult) {
        let listed = result.models.filter { id in models.contains { $0.id == id } }
        if let first = listed.first { model = first }
        more = Array(listed.dropFirst())
        chosen = Set(result.harnesses.map(\.id))
        suiteChoice = choice(for: result)
        repeats = result.settings.repeats
        patience = result.settings.patience
        selection = .new
    }
    /// The choice of tasks a result ran: its tier, or the suite of before, whose Quick is offered only without a suite of tiers.
    func choice(for result: BenchResult) -> SuiteChoice {
        if result.suite.own, own != nil { return .own }
        if let tier = result.suite.tier, work?.id == result.suite.id, work?.tiers.contains(tier) == true { return SuiteChoice(tier) }
        if result.suite.id == hard?.id { return .hard }
        if result.suite.id == core?.id {
            return work == nil && result.suite.tasks.count < (core?.tasks.count ?? 8) ? .quick : .core
        }
        return defaultChoice
    }
    /// Sets the window up for a question asked from a project's rows: its models, its harnesses, the tier, once each.
    func apply(_ preset: BenchPreset) {
        let listed = preset.models.filter { id in models.contains { $0.id == id } }
        if let first = listed.first { model = first }
        more = Array(listed.dropFirst())
        chosen = Set(preset.harnesses ?? BenchHarness.supported.map(\.id))
        let tier = SuiteChoice(preset.tier)
        suiteChoice = choices.contains(tier) ? tier : defaultChoice
        repeats = 1
        project = preset.project
        detail = nil
        selection = .new
    }

    /// The project "Use <harness> for <project>" sets: the one the window was opened for, else the one shown.
    var target: Project? {
        if let project, let found = state?.projects.first(where: { $0.path == project }) { return found }
        return state?.selected
    }
    /// "Use Pi for shellstar", where Pi can start and is not that project's harness yet. Nil otherwise.
    func useTitle(_ harness: String) -> String? {
        guard let state, let target else { return nil }
        let choice = state.harness(harness)
        guard state.harness(in: target.path).id != harness, choice.installed, choice.unavailable.isEmpty else { return nil }
        return "Use \(choice.name) for \(target.name)"
    }
    /// Makes a harness the project's, as choosing it on the project's page does.
    func use(_ harness: String) {
        guard let state, let target, useTitle(harness) != nil else { return }
        state.useHarness(harness, for: target.path)
        notice = "\(target.name) now uses \(state.harness(harness).name)."
    }

    /// Whether a finished result can run its close calls again: it has some, and has not run them again yet.
    func closable(_ result: BenchResult) -> Bool { !coordinator.phase.busy && !away(result) && BenchPlan.closing(result, suites: all) != nil }
    /// Runs the close calls of a finished result twice more, into the same result.
    func repeatCloseCalls(_ result: BenchResult) {
        guard closable(result), let plan = BenchPlan.closing(result, suites: all) else { return }
        refresh()
        coordinator.resume(result, plan: plan)
        selection = .result(result.id)
    }
    /// Whether a finished result can run each of its tasks once more: fewer than five runs of each so far.
    func repeatable(_ result: BenchResult) -> Bool { !coordinator.phase.busy && !away(result) && BenchPlan.everyTask(result, suites: all) != nil }
    /// Runs every task of a finished result once more with every harness on every model, into the same result.
    func repeatEveryTask(_ result: BenchResult) {
        guard repeatable(result), let plan = BenchPlan.everyTask(result, suites: all) else { return }
        refresh()
        coordinator.resume(result, plan: plan)
        selection = .result(result.id)
    }
    /// Move to Trash. Where there is no Trash, the window asks before it deletes the result for good.
    func trash(_ result: BenchResult) {
        guard !running(result) else { return }
        guard archive.trash(result.id) else { undisposed = result; return }
        forget(result)
    }
    /// The answer to that question. A file that can't be removed keeps its row.
    func delete(_ result: BenchResult) {
        guard !running(result), (try? archive.delete(result.id)) != nil else { return }
        forget(result)
    }
    private func forget(_ result: BenchResult) {
        history.removeAll { $0.id == result.id }
        if selection == .result(result.id) { selection = .new }
        state?.noteBenchmark(history)
    }
    func export(_ result: BenchResult, as kind: BenchExport.Kind) {
        // A kind that would hold the person's code is not in the menu, and makes no file either.
        if result.suite.own, OwnExport.text(result, as: kind) == nil { return }
        let name = "Harness Benchmark \(result.setup.model) \(result.id.prefix(10))"
        let type: UTType = switch kind {
        case .csv: .commaSeparatedText
        case .json, .swebench: .json
        case .markdown: UTType(filenameExtension: "md") ?? .plainText
        case .harbor: .folder
        }
        if kind.folder { return folderExporter(BenchExport.files(result, as: kind, installed: installed), name + " Harbor") }
        exporter(BenchExport.text(result, as: kind, installed: installed), name + (kind == .swebench ? " SWE-bench" : "") + ".\(kind.fileExtension)", type)
    }
    /// What changed since a result, for its row in the history: nil when nothing did.
    func changed(_ result: BenchResult) -> String? {
        let stale = BenchAdvisor.advise(result, installed: installed).filter { $0.kind == .stale }
        return stale.isEmpty ? nil : stale.map(\.text).joined(separator: " ")
    }
    static func savePanel(_ text: String, _ name: String, _ type: UTType) {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = name.replacingOccurrences(of: "/", with: "-").replacingOccurrences(of: ":", with: "-")
        panel.allowedContentTypes = [type]
        panel.canCreateDirectories = true
        guard panel.runModal() == .OK, let url = panel.url else { return }
        try? Data(text.utf8).write(to: url, options: .atomic)
    }
    static func saveFolder(_ files: [String: Data], _ name: String) {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = name.replacingOccurrences(of: "/", with: "-").replacingOccurrences(of: ":", with: "-")
        panel.canCreateDirectories = true
        guard panel.runModal() == .OK, let url = panel.url else { return }
        BenchExport.write(files, to: url)
    }

    /// The result shown: the run under way as it goes, else the one chosen in the history.
    var shown: BenchResult? {
        guard case .result(let id) = selection else { return nil }
        if coordinator.result?.id == id, let current = coordinator.result { return current }
        return history.first { $0.id == id }
    }
    /// What each harness and the engine are now, for what changed since a result.
    var installed: [String: String] {
        var values = state?.installedVersions ?? [:]
        if let core { values["suite"] = String(core.version) }
        for suite in all { values["suite:" + suite.id] = String(suite.version) }
        for suite in suites where suite.preview { values["preview:" + suite.id] = String(suite.version) }
        return values.merging(hashes) { $1 }
    }
}

// MARK: The window

@MainActor
enum BenchWindow {
    static let title = "Harness Benchmark"
    static let size = CGSize(width: 1080, height: 720)
    static let minimum = CGSize(width: 860, height: 560)
    static let autosave = "ShellstarBenchmark"
    static let shortcut = (key: "b", modifiers: NSEvent.ModifierFlags([.command, .shift]))

    static func make(model: BenchWindowModel) -> NSWindow {
        let window = LauncherWindow.make(root: BenchmarkView(model: model), size: size, minimum: minimum)
        window.title = title
        window.collectionBehavior.insert(.fullScreenPrimary)
        window.center()
        window.setFrameAutosaveName(autosave)
        return window
    }
}

struct BenchmarkView: View {
    let model: BenchWindowModel
    @State private var columns = NavigationSplitViewVisibility.all

    var body: some View {
        @Bindable var model = model
        NavigationSplitView(columnVisibility: $columns) {
            BenchHistoryList(model: model)
                .navigationSplitViewColumnWidth(min: 200, ideal: 230, max: 320)
        } detail: {
            Group {
                if let result = model.shown {
                    if model.running(result) {
                        BenchLiveView(result: result, phase: model.coordinator.phase, current: model.coordinator.current,
                                      live: model.coordinator.live, pausing: model.coordinator.pausing,
                                      model: model.coordinator.model, select: { model.detail = $0 })
                    } else {
                        BenchResultView(result: result, installed: model.installed, select: { model.detail = $0 },
                                        useTitle: model.useTitle, use: model.use, tasks: model.tasks, origins: model.origins(of: result))
                    }
                } else {
                    BenchSetupView(model: model)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        // SwiftUI sets the window's smallest size from its content, over the one the window was made with.
        .frame(minWidth: BenchWindow.minimum.width, minHeight: BenchWindow.minimum.height)
        .navigationTitle(BenchWindow.title)
        .navigationSubtitle(model.shown.map { BenchFormat.models($0.models) } ?? "")
        .toolbar { toolbar }
        .alert(model.coordinator.changed?.title ?? "", isPresented: Binding(get: { model.coordinator.changed != nil }, set: { if !$0 { model.coordinator.changed = nil } }),
               presenting: model.coordinator.changed) { change in
            Button("Run Again…") { model.runAgain(change.result) }.keyboardShortcut(.defaultAction)
            if change.engine == nil { Button("Go On") { model.goOn(change) } }
            Button("Cancel", role: .cancel) {}
        } message: { change in
            Text(change.text)
        }
        .sheet(isPresented: $model.confirming) { BenchStartSheet(model: model) }
        .modifier(OwnQuestions(model: model))
        .sheet(item: $model.detail) { run in BenchRunDetail(run: run, result: model.shown, tasks: model.tasks, close: { model.detail = nil }) }
        .task { await model.look() }
    }

    @ToolbarContentBuilder private var toolbar: some ToolbarContent {
        let coordinator = model.coordinator
        if let result = model.shown, model.running(result) {
            ToolbarItemGroup(placement: .primaryAction) {
                Button(coordinator.pausing ? "Pausing…" : "Pause After This Run", systemImage: "pause.circle") { coordinator.pauseAfterThisRun() }
                    .disabled(coordinator.pausing || coordinator.phase == .stopping)
                    .help("Ends the benchmark once the run under way is scored. Resume goes on from there.")
                Button("Stop", systemImage: "stop.circle") { coordinator.stop() }
                    .disabled(coordinator.phase == .stopping)
                    .help("Ends the run under way now, without a score.")
            }
        } else if let result = model.shown {
            ToolbarItemGroup(placement: .primaryAction) {
                if model.resumable(result) {
                    Button("Resume", systemImage: "play.circle") { model.resume(result) }
                        .disabled(!model.blocker.isEmpty && model.blocker != "Choose at least one harness that can run.")
                        .help("Goes on with the runs that are left.")
                }
                if model.closable(result) {
                    let count = BenchStats.closeCalls(result).count
                    Button("Repeat the Close Calls", systemImage: "repeat") { model.repeatCloseCalls(result) }
                        .help("Runs the \(count == 1 ? "task" : "\(count) tasks") where the harnesses disagreed or a run solved part twice more, "
                              + "into this result. The tasks all solved, or none, add nothing to a comparison. Each task still weighs the same in the rates.")
                }
                if model.repeatable(result) {
                    Button("Repeat Every Task", systemImage: "repeat.circle") { model.repeatEveryTask(result) }
                        .help("Runs every task once more with every harness" + (result.matrix ? " on every model" : "")
                              + ", into this result, so that each task has as many runs as the others. Published comparisons use 5 runs of each task, "
                              + "as Terminal-Bench asks.")
                }
                Menu("Export", systemImage: "square.and.arrow.up") { BenchExportItems(result: result) { model.export(result, as: $0) } }
                .help("Saves the result as a file. Nothing is uploaded.")
                // Without it, VoiceOver names the toolbar's icon after its symbol: Share.
                .accessibilityLabel("Export")
                Button("Run Again…", systemImage: "arrow.clockwise") { model.runAgain(result) }
                    .help("Sets up a new benchmark with the same model, harnesses and tasks.")
            }
        } else {
            ToolbarItem(placement: .primaryAction) {
                Button("Start…", systemImage: "play.fill") { model.confirming = true }
                    .disabled(!model.blocker.isEmpty)
                    .help(model.blocker.isEmpty ? "Says what will happen, then starts." : model.blocker)
            }
        }
    }
}

// MARK: History

struct BenchHistoryList: View {
    let model: BenchWindowModel

    var body: some View {
        @Bindable var model = model
        List(selection: Binding<BenchWindowModel.Selection?>(get: { model.selection }, set: { model.selection = $0 ?? .new })) {
            Label("New Benchmark", systemImage: "plus.circle").tag(BenchWindowModel.Selection.new)
            Section("History") {
                if model.history.isEmpty {
                    Text("Results are listed here.").foregroundStyle(.secondary)
                }
                if model.unread > 0 {
                    Text(model.unread == 1 ? "1 result can't be read." : "\(model.unread) results can't be read.").foregroundStyle(.secondary)
                        .help("This version of Shellstar can't read them. They stay in " + (model.archive.folder.path as NSString).abbreviatingWithTildeInPath + ".")
                }
                ForEach(model.history) { result in
                    let changed = model.changed(result)
                    BenchHistoryRow(result: result, running: model.running(result), stale: changed != nil, reason: changed)
                        .tag(BenchWindowModel.Selection.result(result.id))
                        .contextMenu {
                            if model.resumable(result) { Button("Resume") { model.resume(result) } }
                            if model.closable(result) { Button("Repeat the Close Calls") { model.repeatCloseCalls(result) } }
                            if model.repeatable(result) { Button("Repeat Every Task") { model.repeatEveryTask(result) } }
                            Menu("Export") { BenchExportItems(result: result) { model.export(result, as: $0) } }
                            Button("Run Again…") { model.runAgain(result) }
                            Divider()
                            Button("Move to Trash") { model.trash(result) }.disabled(model.running(result))
                        }
                }
            }
        }
        .listStyle(.sidebar)
        // Under the list, as the projects' window has Open Folder: what the runs' copies take, and a way to clear them.
        .safeAreaInset(edge: .bottom, spacing: 0) { BenchFoldersBar(model: model) }
        .alert("Delete this result for good?", isPresented: Binding(get: { model.undisposed != nil }, set: { if !$0 { model.undisposed = nil } }),
               presenting: model.undisposed) { result in
            Button("Delete", role: .destructive) { model.delete(result) }
            Button("Cancel", role: .cancel) {}
        } message: { result in
            Text("\(BenchFormat.models(result.models)), \(BenchFormat.day(result.started)). It can't be moved to the Trash on this disk, and there is no way to bring it back.")
        }
    }
}

/// Deletes the run folders, after asking: each run's copy of its task, its steps and its tests' output go with them.
struct BenchFoldersBar: View {
    let model: BenchWindowModel
    @State private var asking = false

    var body: some View {
        HStack {
            Button("Delete Run Folders…", systemImage: "trash") { asking = true }
                .buttonStyle(.borderless).foregroundStyle(.secondary)
                .disabled((model.folders ?? 0) == 0)
                .help("Deletes each run's copy of its task. Results stay.")
            Spacer(minLength: 4)
            if let size = model.folders, size > 0 {
                Text(BenchFormat.bytes(size)).monospacedDigit().foregroundStyle(.tertiary)
            }
        }
        .padding(.horizontal, 14).padding(.vertical, 10)
        .alert("Delete the run folders?", isPresented: $asking) {
            Button("Delete", role: .destructive) { model.deleteFolders() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Each run's copy of its task, its steps and its tests' output go. Results stay, with their figures. A run under way keeps its own.")
        }
    }
}

struct BenchHistoryRow: View {
    let result: BenchResult
    var running = false
    var stale = false
    /// What changed, in words: a harness, the suite's version, or its tasks' hashes.
    var reason: String? = nil

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(BenchFormat.models(result.models)).lineLimit(1).truncationMode(.middle)
            Text(line).font(.caption).foregroundStyle(.secondary).lineLimit(1)
        }
        .opacity(stale && !running ? 0.6 : 1)
        .help(stale ? reason ?? "Something changed since this result. Run it again to compare." : "")
    }
    private var line: String {
        let state: String
        if running { state = "Running" } else {
            switch result.state {
            case .finished: state = BenchFormat.day(result.started)
            case .paused: state = "Paused"
            case .stopped: state = "Stopped"
            case .failed: state = "Did not run"
            case .running: state = "Interrupted"
            }
        }
        let count = result.harnesses.count
        return "\(state) · \(result.suite.label) · \(count == 1 ? result.harnesses[0].name : "\(count) harnesses")"
    }
}

// MARK: Setting up

struct BenchSetupView: View {
    let model: BenchWindowModel

    var body: some View {
        @Bindable var model = model
        Form {
            Section {
                Text("Runs coding harnesses on the same model and the same tasks, one at a time, and compares what each solved, how long it took, the tokens it used and how its tool calls went.")
                    .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            Section {
                Picker("Model", selection: Binding(get: { model.chosenModel?.id ?? "" }, set: { model.model = $0; model.include($0, false) })) {
                    ForEach(model.models) { item in
                        Text(item.id + "  " + modelNote(item)).tag(item.id)
                    }
                }
                if model.models.count > 1 {
                    LabeledContent("Compare With") {
                        Menu {
                            ForEach(model.models.filter { $0.id != model.chosenModel?.id }) { item in
                                Toggle(item.id + "  " + modelNote(item),
                                       isOn: Binding(get: { model.more.contains(item.id) }, set: { model.include(item.id, $0) }))
                            }
                        } label: {
                            Text(moreTitle)
                        }
                        .fixedSize()
                    }
                    .help("Runs the same harnesses and tasks on each model, one model at a time: harnesses as rows, models as columns.")
                }
                if model.loadable {
                    Toggle("Unload Other Models First", isOn: $model.unloadOthers)
                        .help("Headroom changes speed. The models are unloaded before the first run.")
                }
            } header: {
                Text(model.lineup.count > 1 ? "Models" : "Model")
            } footer: {
                if model.lineup.count > 1 {
                    Text("Each model is loaded in its turn, with the one before unloaded, and every harness is warmed up on it. The time adds up over the models.")
                        .font(.subheadline).foregroundStyle(.secondary)
                }
            }
            Section {
                ForEach(model.offers) { offer in
                    Toggle(isOn: Binding(get: { offer.available && model.chosen.contains(offer.id) },
                                         set: { on in if on { model.chosen.insert(offer.id) } else { model.chosen.remove(offer.id) } })) {
                        VStack(alignment: .leading, spacing: 1) {
                            Text(offer.name)
                            if let reason = offer.reason { Text(reason).font(.caption).foregroundStyle(.secondary) }
                        }
                    }
                    .help(offer.reason ?? "")
                    .disabled(!offer.available)
                }
            } header: {
                Text("Harnesses")
            } footer: {
                if !model.others.isEmpty { Text(model.others).font(.subheadline).foregroundStyle(.secondary) }
            }
            Section {
                Picker("Tasks", selection: $model.suiteChoice) {
                    ForEach(model.choices) { choice in
                        Text("\(model.name(choice))   \(Text(model.detail(choice)).foregroundStyle(.secondary))").tag(choice)
                    }
                }
                .pickerStyle(.radioGroup)
                .labelsHidden()
                .help("The tiers are nested: Standard has Quick's tasks and more, Full has Standard's. Hard is a suite of its own, of tasks a local model often fails. Classic is the suite of before, for comparing with its results.")
                if model.own != nil { OwnTasksRows(model: model) }
                if !model.preview.isEmpty {
                    Label(model.preview, systemImage: "flask")
                        .font(.subheadline).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
                if !model.weak.isEmpty {
                    Label(model.weak, systemImage: "info.circle")
                        .font(.subheadline).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
                Picker("Repeats", selection: $model.repeats) {
                    ForEach(BenchPlan.repeatChoices, id: \.self) { Text("\($0)").tag($0) }
                }
                .pickerStyle(.segmented)
                .help("Each task runs this many times with each harness. Repeats narrow each task's rate; more tasks narrow a comparison more. "
                      + "Published comparisons use 5.")
                Picker("Patience", selection: $model.patience) {
                    ForEach(BenchPlan.patienceChoices, id: \.self) { Text(String(format: "%g×", $0)).tag($0) }
                }
                .pickerStyle(.segmented)
                .help("Multiplies each task's time limit, for a slow model or Mac.")
                Picker("Keep Run Folders", selection: $model.keeping) {
                    ForEach(BenchSandbox.Keeping.allCases, id: \.self) { Text($0.title).tag($0) }
                }
                .help("How long each run's copy of its task stays, for its detail. Results stay either way.")
            } header: {
                Text("Tasks")
            }
            Section {
                HStack(alignment: .firstTextBaseline) {
                    if model.blocker.isEmpty {
                        VStack(alignment: .leading, spacing: 3) {
                            Text(model.estimate + (model.skipped.isEmpty ? "." : ". \(model.skipped.count) of the tasks need a program this Mac lacks."))
                                .foregroundStyle(.secondary)
                            // How small a gap the run can tell from chance: unobtrusive, under the time.
                            if !model.power.isEmpty {
                                Text(model.power).font(.caption).foregroundStyle(.tertiary).fixedSize(horizontal: false, vertical: true)
                                    .help("The smallest gap in success this many tasks and runs tell from chance four times in five, at p < 0.05, from the "
                                          + "spread of earlier results of these tasks on this Mac, or usual figures before there are some.")
                            }
                        }
                    } else {
                        Label(model.blocker, systemImage: "exclamationmark.triangle").foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button("Start…") { model.confirming = true }
                        .buttonStyle(.borderedProminent)
                        .disabled(!model.blocker.isEmpty)
                }
            }
        }
        .formStyle(.grouped)
    }

    /// The models added to the run, in a few words: "None", "Qwen3-8B", "2 models".
    private var moreTitle: String {
        let added = model.lineup.dropFirst().map(\.id)
        switch added.count {
        case 0: return "None"
        case 1: return added[0]
        default: return "\(added.count) models"
        }
    }

    private func modelNote(_ item: Model) -> String {
        var parts: [String] = []
        // The main window's units: memory in binary units, as oMLX gives it, and the window as the model lists it.
        if let size = item.size { parts.append(Catalog.bytes(size)) }
        if let limit = item.limit { parts.append(Catalog.size(limit) + " context") }
        if item.loaded { parts.append("loaded") }
        return parts.joined(separator: " · ")
    }
}

struct BenchStartSheet: View {
    let model: BenchWindowModel

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Start the benchmark?").font(.headline)
            Text(model.summary).fixedSize(horizontal: false, vertical: true)
            ForEach(model.cautions, id: \.self) { caution in
                Label(caution, systemImage: "exclamationmark.triangle").foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            Text("Chats should wait until it is done: they would share \(model.engine). Pause After This Run and Stop are in the window's toolbar.")
                .font(.subheadline).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            HStack {
                Spacer()
                Button("Cancel", role: .cancel) { model.confirming = false }.keyboardShortcut(.cancelAction)
                Button("Start") { model.start() }.keyboardShortcut(.defaultAction).disabled(!model.blocker.isEmpty)
            }
        }
        .padding(20)
        .frame(width: 480)
    }
}

// MARK: While it runs

/// Each cell of the run as a mark: not yet, under way, or how it ended. A run that failed but solved part of what was
/// asked is half filled.
struct BenchCellMark: View {
    var outcome: BenchOutcome?
    var running = false
    var partial = false
    /// More than the outcome, for the tooltip: "Failed · target 3/8, keep 10/10".
    var detail: String?

    var body: some View {
        Group {
            if running {
                ProgressView().controlSize(.mini)
            } else if let outcome {
                Image(systemName: partial && outcome == .failed ? "circle.lefthalf.filled" : Self.symbol(outcome)).foregroundStyle(Self.colour(outcome))
            } else {
                Image(systemName: "circle").foregroundStyle(.tertiary)
            }
        }
        .frame(width: 16, height: 16)
        .accessibilityLabel(running ? "Running" : detail ?? outcome?.title ?? "Not yet")
        .help(running ? "Running" : detail ?? outcome?.title ?? "Not yet")
    }
    /// A run's outcome with its tests' groups, or its score: "Failed · target 3/8, keep 10/10".
    static func detail(_ run: BenchRun) -> String {
        var text = run.outcome.title
        if run.verdict.tampered != nil {
            text += " · its tests were tampered with"
        } else if let groups = run.verdict.groups, !groups.isEmpty {
            text += " · " + groups.map { "\($0.name) \($0.tests)/\($0.total)" }.joined(separator: ", ")
        } else if let tests = run.verdict.tests, let total = run.verdict.total, run.outcome != .passed {
            text += " · \(tests) of \(total) tests"
        }
        if let broke = run.regression, broke > 0 { text += " · broke \(broke) \(broke == 1 ? "test" : "tests") that passed before" }
        return text
    }
    static func symbol(_ outcome: BenchOutcome) -> String {
        switch outcome {
        case .passed: "checkmark.circle.fill"
        case .failed: "xmark.circle.fill"
        case .timeout: "clock.badge.exclamationmark.fill"
        case .crashed: "exclamationmark.octagon.fill"
        case .memory: "memorychip.fill"
        case .infra: "wrench.and.screwdriver.fill"
        case .unstarted: "power.circle.fill"
        }
    }
    static func colour(_ outcome: BenchOutcome) -> Color {
        switch outcome {
        case .passed: .green
        case .failed: .red
        case .timeout: .orange
        case .crashed, .unstarted: .purple
        case .memory: .pink
        case .infra: .gray
        }
    }
}

/// The tasks down, each harness's repeats across: what has run and how it ended. In a result of several models, one
/// model's runs.
struct BenchGrid: View {
    let result: BenchResult
    var current: BenchRunner.Cell?
    /// The model whose runs it shows, in a result of several. Nil for every run, as in a result of one.
    var model: String?
    /// The tasks of the suites, for their kind and language. A task not among them shows its name alone.
    var tasks: [String: BenchTask] = [:]
    var select: (BenchRun) -> Void = { _ in }

    /// "Bug · TypeScript", "Python": what a task is, under its name.
    /// A task as a person knows it: the app's own by their names, one of theirs by the name they gave it.
    static func name(_ task: String, _ tasks: [String: BenchTask]) -> String {
        BenchOwn.valid(task) ? tasks[task]?.title ?? "A task that was deleted" : task
    }
    static func label(_ task: BenchTask) -> String {
        let language = ["python": "Python", "javascript": "JavaScript", "typescript": "TypeScript", "sh": "Shell", "go": "Go", "rust": "Rust",
                        "swift": "Swift"][task.language] ?? task.language.capitalized
        return (task.kind.map { $0.rawValue.capitalized + " · " } ?? "") + language
    }

    /// A cell's run: the one that counts when a setup problem was tried again, else the last.
    static func run(_ result: BenchResult, _ task: String, _ harness: String, _ number: Int, model: String? = nil) -> BenchRun? {
        let runs = result.runs.filter { $0.task == task && $0.harness == harness && $0.repeat == number && (model == nil || result.model(of: $0) == model) }
        return runs.last { $0.outcome != .infra } ?? runs.last
    }

    var body: some View {
        Grid(alignment: .leading, horizontalSpacing: 18, verticalSpacing: 8) {
            GridRow {
                Text("Task").foregroundStyle(.secondary)
                ForEach(result.harnesses, id: \.id) { Text($0.name).foregroundStyle(.secondary).gridColumnAlignment(.center) }
            }
            .font(.subheadline)
            Divider()
            ForEach(result.suite.tasks, id: \.self) { task in
                let skip = result.skipped.first { $0.task == task }, left = skip != nil
                GridRow {
                    HStack(spacing: 6) {
                        VStack(alignment: .leading, spacing: 0) {
                            Text(BenchGrid.name(task, tasks)).lineLimit(1)
                            // A task this Mac could not run says why, where its kind would be.
                            if let skip {
                                Text("Not run · " + skip.reason).font(.caption2).foregroundStyle(.secondary).lineLimit(1)
                            } else if let info = tasks[task], !BenchOwn.valid(task) {
                                Text(BenchGrid.label(info)).font(.caption2).foregroundStyle(.secondary).lineLimit(1)
                            }
                        }
                        if result.settings.closeCalls?.contains(task) == true {
                            Image(systemName: "repeat").font(.caption).foregroundStyle(.secondary)
                                .help("A close call: run \(result.repeats(of: task)) times").accessibilityLabel("Close call")
                        }
                    }
                    ForEach(result.harnesses, id: \.id) { harness in
                        HStack(spacing: 4) {
                            ForEach(1 ... result.repeats(of: task), id: \.self) { number in
                                let run = BenchGrid.run(result, task, harness.id, number, model: model)
                                let running = current?.task.id == task && current?.harness.id == harness.id && current?.repeat == number
                                    && (model == nil || current?.model == model)
                                Button { if let run { select(run) } } label: {
                                    BenchCellMark(outcome: left ? nil : run?.outcome, running: running,
                                                  partial: run.map(BenchStats.partial) ?? false,
                                                  detail: skip.map { "Not run: " + $0.reason } ?? run.map(BenchCellMark.detail))
                                }
                                .buttonStyle(.plain)
                                .disabled(run == nil)
                            }
                        }
                    }
                }
                .opacity(left ? 0.45 : 1)
            }
        }
    }
}

struct BenchLiveView: View {
    let result: BenchResult
    let phase: BenchCoordinator.Phase
    let current: BenchRunner.Cell?
    let live: BenchLive
    var pausing = false
    /// The model under way, in a run on several.
    var model: String?
    var select: (BenchRun) -> Void = { _ in }

    /// The model whose cells the grid shows: the one under way, in a run on several.
    private var shownModel: String? {
        guard result.matrix else { return nil }
        return current?.model ?? model ?? result.models.first
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                VStack(alignment: .leading, spacing: 6) {
                    Text(headline).font(.title3.weight(.semibold))
                    ProgressView(value: Double(result.done), total: Double(max(result.runnable, 1)))
                    Text("\(result.done) of \(result.runnable) runs" + (result.matrix ? " on \(result.models.count) models" : "")
                         + (pausing ? " · pauses after this run" : ""))
                        .font(.subheadline).foregroundStyle(.secondary)
                }
                HStack(alignment: .top, spacing: 28) {
                    GroupBox(shownModel.map { "Progress on \($0)" } ?? "Progress") {
                        BenchGrid(result: result, current: current, model: shownModel, select: select).padding(6)
                    }
                    GroupBox(current.map { "\($0.task.title) · \($0.harness.name)" } ?? "Steps") {
                        VStack(alignment: .leading, spacing: 10) {
                            HStack(spacing: 22) {
                                figure("Time", BenchFormat.duration(live.elapsed))
                                figure("Model Calls", live.calls.map(String.init) ?? "–")
                                figure("Harness Memory", BenchFormat.memory(live.harnessMemory))
                            }
                            Divider()
                            if live.steps.isEmpty {
                                Text(phase != .running ? "No steps yet."
                                     : current?.harness.summarizes == true ? "\(current?.harness.name ?? "It") says what it did only as it ends."
                                     : "Waiting for the first step…").foregroundStyle(.secondary)
                            }
                            ForEach(Array(live.steps.enumerated()), id: \.offset) { _, step in BenchStepRow(step: step) }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(6)
                    }
                    .frame(minWidth: 320)
                }
                Text("\(result.setup.engine) is reserved for the benchmark while it runs. The window can be closed: the run goes on.")
                    .font(.subheadline).foregroundStyle(.secondary)
            }
            .padding(24)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
    private var headline: String {
        let on = shownModel.map { " on \($0)" } ?? ""
        return switch phase {
        case .checking: "Checking the Mac and the sandbox"
        case .loading: "Loading \(model ?? result.setup.model)"
        case .warming(let name): "Warming up \(name)" + on
        case .waiting: "Waiting for \(result.setup.engine) to finish other requests"
        case .running: current.map { "Running \($0.task.title) with \($0.harness.name)" + on } ?? "Running"
        case .stopping: "Stopping"
        default: "Benchmark"
        }
    }
    private func figure(_ title: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(.caption).foregroundStyle(.secondary)
            Text(value).font(.body.monospacedDigit())
        }
    }
}

struct BenchStepRow: View {
    let step: BenchStep

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Image(systemName: symbol).foregroundStyle(step.failed ? Color.red : Color.secondary).frame(width: 16)
            Text(step.text).lineLimit(1).truncationMode(.tail)
            if !step.result.isEmpty {
                Text("· " + step.result).foregroundStyle(step.failed ? ChatInk.critical : Color.secondary).lineLimit(1)
            }
        }
        .font(.callout)
    }
    private var symbol: String {
        switch step.kind {
        case .ran: "terminal"
        case .edited: "pencil"
        case .read: "doc.text"
        case .searched: "magnifyingglass"
        case .tool: "wrench"
        case .error: "exclamationmark.triangle"
        }
    }
}

// MARK: Results

struct BenchResultView: View {
    let result: BenchResult
    var installed: [String: String] = [:]
    var select: (BenchRun) -> Void = { _ in }
    /// "Use <harness> for <project>": the button's title where the harness can be the project's, and what it does.
    var useTitle: (String) -> String? = { _ in nil }
    var use: (String) -> Void = { _ in }
    /// The tasks of the suites, for their kind and language beside each in the grid.
    var tasks: [String: BenchTask] = [:]
    /// Which chats the person's own tasks came from, under their result.
    var origins: String?
    @State private var order = [KeyPathComparator(\BenchRow.passedKey, order: .reverse)]
    /// The model whose summary and tasks are shown, in a result of several.
    @State private var picked: String?

    private var model: String? {
        guard result.matrix else { return nil }
        return picked.flatMap { result.models.contains($0) ? $0 : nil } ?? result.models[0]
    }

    var body: some View {
        let advice = BenchAdvisor.advise(result, installed: installed)
        let rows = BenchSummary.make(result, model: model).map(BenchRow.init).sorted(using: order)
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                header
                if result.suite.own { OwnResultNote(result: result) }
                if !advice.isEmpty { BenchAdviceCard(advice: advice, models: result.matrix ? result.models : [], useTitle: useTitle, use: use).id(result.id) }
                if result.matrix {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("Harnesses and Models").font(.headline)
                        BenchMatrixView(result: result)
                        Text("Each cell: the share solved, the mean over tasks of each task's runs solved, with the 95% interval, and the time per task "
                             + "solved, counting the runs that failed."
                             + (compares ? " Bold is the most solved on a model, over the tasks every harness ran there; tinted are the pairs that no other beats at both." : ""))
                            .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    }
                }
                VStack(alignment: .leading, spacing: 8) {
                    HStack(alignment: .firstTextBaseline) {
                        Text("Summary").font(.headline)
                        Spacer()
                        if result.matrix {
                            Picker("Model", selection: Binding(get: { model ?? "" }, set: { picked = $0 })) {
                                ForEach(result.models, id: \.self) { Text($0).tag($0) }
                            }
                            .pickerStyle(.segmented).labelsHidden().fixedSize()
                            .help("The model whose figures and tasks are shown")
                        }
                    }
                    BenchSummaryTable(rows: rows, best: compares ? BenchRow.best(rows) : [:], order: $order)
                        .frame(height: CGFloat(rows.count) * 26 + 34)
                    Text(note).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    if let origins { Text(origins).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true) }
                }
                // The pictures set one beside the other: not for tasks too few to say who is better.
                let plotted = compares ? BenchSummary.make(result).filter { $0.perSolved != nil } : []
                // Where every harness solved the same share of the same runs, success says nothing between them: time alone does.
                if plotted.count > 1, Set(plotted.map { "\(BenchFormat.share($0.rate)) \($0.passed)/\($0.total)" }).count == 1, let first = plotted.first {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("Time per Task Solved").font(.headline)
                        BenchTimeBars(rows: plotted)
                        Text("Every " + (result.matrix ? "pair" : "harness") + " solved \(first.passed) of \(first.total) runs, so time alone sets them apart: "
                             + "the time of every run over the tasks solved. Shorter is better.")
                            .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    }
                } else if plotted.count > 1 {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("Success Against Time").font(.headline)
                        BenchScatter(rows: plotted, front: Set(BenchStats.front(BenchSummary.make(result)).map(\.id)), models: result.matrix)
                        Text("Each dot is a harness" + (result.matrix ? " on a model" : "") + ": the share it solved, the mean over tasks, with the 95% interval, against its minutes per task solved. "
                             + "Up and to the left is better; the large dots are those no other beats at both.")
                            .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    }
                }
                VStack(alignment: .leading, spacing: 8) {
                    Text(model.map { "Tasks on \($0)" } ?? "Tasks").font(.headline)
                    BenchGrid(result: result, model: model, tasks: tasks, select: select)
                    Text("Click a mark for the run's steps, its tests' output and its folder. A half-filled mark failed but solved part of what was asked.")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            .padding(24)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    /// Whether the result may set one harness or model against another: not one of a few tasks of the person's own.
    private var compares: Bool { !result.suite.own || OwnNote.compares(result) }
    private var header: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(result.matrix ? BenchAdvisor.list(result.models) : result.setup.model).font(.title2.weight(.semibold))
                .lineLimit(2).fixedSize(horizontal: false, vertical: true)
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(facts).foregroundStyle(.secondary)
                if let standing = BenchProvenance.standing(result, installed: installed) { BenchStandingMark(standing: standing) }
            }
            if result.suite.isPreview(installed: installed) {
                Label("Preview: how hard these tasks are is still being checked against real models. Read this as a first look.",
                      systemImage: "flask")
                    .foregroundStyle(.secondary)
            }
            if let problem = result.problem, result.state != .finished {
                Label(problem, systemImage: "exclamationmark.triangle").foregroundStyle(.secondary)
            }
        }
    }
    private var facts: String {
        // Tasks this Mac could not run are not in the figures: say how many did.
        let ran = result.suite.tasks.count - Set(result.skipped.map(\.task)).intersection(result.suite.tasks).count
        let tasks = ran < result.suite.tasks.count ? "\(ran) of \(result.suite.tasks.count) tasks" : "\(result.suite.tasks.count) tasks"
        var parts = ["\(result.suite.label) · \(tasks)" + (result.suite.own ? "" : " · v\(result.suite.version)")
                        + (result.suite.isPreview(installed: installed) ? " · Preview" : ""),
                     "\(result.settings.repeats) \(result.settings.repeats == 1 ? "repeat" : "repeats")"
                        + (result.settings.closeCalls.map { " (close calls \(result.settings.repeats + BenchPlan.closeCallRepeats), \($0.count) tasks)" } ?? ""),
                     result.started.formatted(date: .abbreviated, time: .shortened),
                     "\(result.mac.chip), \(result.mac.memoryGB) GB"]
        if result.state == .paused { parts.append("Paused") }
        if result.state == .stopped { parts.append("Stopped") }
        if result.state == .running { parts.append("Interrupted") }
        if result.hot { parts.append("The Mac ran hot") }
        return parts.joined(separator: " · ")
    }
    private var note: String {
        let rows = BenchSummary.make(result, model: model).filter { $0.total > 0 }
        var text = "Solved is the mean over tasks of the share of each task's runs that solved it"
        if let fewest = rows.map(\.fewestRuns).min(), let most = rows.map(\.mostRuns).max(), let tasks = rows.map(\.tasks).max() {
            let runs = BenchFormat.runs(fewest: fewest, most: most)
            text += ", over \(tasks) \(tasks == 1 ? "task" : "tasks") with \(runs) \(runs == "1" ? "run" : "runs") each"
        }
        text += "; the bar is its 95% interval, with the runs of a task taken together, not as if each were a task of its own. "
        text += "Per solved is the time, or the tokens, of every run over the tasks solved. Time is the median over passed runs. "
            + "Tokens are \(result.setup.engine)'s own count."
        if !result.setup.missing.isEmpty { text += " \(result.setup.engine) does not give " + BenchAdvisor.list(result.setup.missing) + "." }
        let left = rows.map(\.setup).reduce(0, +)
        if left > 0 { text += " \(left) \(left == 1 ? "run was" : "runs were") left out for setup problems: each row's tooltip says whose." }
        return text
    }
}

/// Harnesses down, models across: in each cell what the harness solved on the model, with the 95% interval, and its
/// time per task solved. The most solved on each model is bold, and the pairs no other beats at both are tinted.
struct BenchMatrixView: View {
    let result: BenchResult

    var body: some View {
        let rows = BenchSummary.make(result)
        let compares = !result.suite.own || OwnNote.compares(result), front = compares ? Set(BenchStats.front(rows).map(\.id)) : []
        Grid(alignment: .leading, horizontalSpacing: 8, verticalSpacing: 6) {
            GridRow {
                Text("Harness").foregroundStyle(.secondary)
                ForEach(result.models, id: \.self) { model in
                    Text(model).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                        .frame(maxWidth: 230, alignment: .leading).padding(.leading, 10).help(model)
                }
            }
            .font(.subheadline)
            ForEach(result.harnesses, id: \.id) { harness in
                GridRow {
                    Text(harness.name).fontWeight(.medium).padding(.trailing, 12)
                    ForEach(result.models, id: \.self) { model in
                        let mine = rows.filter { $0.model == model }
                        let row = mine.first { $0.harness == harness.id }
                        BenchMatrixCell(row: row, best: compares && BenchMatrixView.best(mine) == harness.id, front: row.map { front.contains($0.id) } ?? false)
                    }
                }
            }
        }
    }
    /// The harness that solved the most on a model, over the tasks every harness ran there, when one did alone.
    static func best(_ rows: [BenchSummary]) -> String? {
        let common = BenchStats.common(rows)
        let rates = rows.map { ($0, $0.rate(over: common) ?? 0) }
        guard let top = rates.map(\.1).max(), top > 0, rates.filter({ abs($0.1 - top) < 1e-9 }).count == 1 else { return nil }
        return rates.first { abs($0.1 - top) < 1e-9 }?.0.harness
    }
}

struct BenchMatrixCell: View {
    let row: BenchSummary?
    var best = false
    var front = false

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 8) {
                Text(row.map { $0.total > 0 ? BenchFormat.share($0.rate) : "–" } ?? "–").monospacedDigit().fontWeight(best ? .bold : .regular)
                BenchIntervalBar(rate: row?.rate, interval: row?.interval)
            }
            Text(line).font(.caption).foregroundStyle(.secondary).monospacedDigit()
        }
        .padding(.horizontal, 10).padding(.vertical, 7)
        .frame(minWidth: 150, maxWidth: 230, alignment: .leading)
        .background(front ? AnyShapeStyle(Color.accentColor.opacity(0.14)) : AnyShapeStyle(.quinary), in: RoundedRectangle(cornerRadius: 8))
        .accessibilityElement(children: .combine)
        .help(help)
    }
    /// What the share is over, its interval and what was left out; and whether no other pair beats it.
    private var help: String {
        guard let row, row.total > 0 else { return "" }
        var text = BenchSummaryTable.solvedHelp(row)
        if front { text += ". No other pair solved more in less time per task solved" }
        return text
    }
    private var line: String {
        guard let row, row.total > 0 else { return "Not run" }
        guard let time = row.perSolved else { return "None solved" }
        return BenchFormat.duration(time) + " per solved"
    }
}

/// Success against minutes per task solved: a dot per harness, or per harness and model, with its 95% interval.
/// The pairs no other beats at both are larger.
struct BenchScatter: View {
    let rows: [BenchSummary]
    let front: Set<String>
    /// Whether the dots are of several models: their shape then says the model.
    var models = false

    var body: some View {
        Chart {
            ForEach(rows) { row in
                let minutes = (row.perSolved ?? 0) / 60
                if let interval = row.interval {
                    RuleMark(x: .value("Minutes per solved", minutes), yStart: .value("Low", interval.low * 100), yEnd: .value("High", interval.high * 100))
                        .foregroundStyle(by: .value("Harness", row.name))
                        .lineStyle(StrokeStyle(lineWidth: 3, lineCap: .round))
                        .opacity(0.3)
                }
                if models {
                    PointMark(x: .value("Minutes per solved", minutes), y: .value("Solved", (row.rate ?? 0) * 100))
                        .foregroundStyle(by: .value("Harness", row.name))
                        .symbol(by: .value("Model", row.model ?? ""))
                        .symbolSize(front.contains(row.id) ? 160 : 60)
                } else {
                    PointMark(x: .value("Minutes per solved", minutes), y: .value("Solved", (row.rate ?? 0) * 100))
                        .foregroundStyle(by: .value("Harness", row.name))
                        .symbolSize(front.contains(row.id) ? 160 : 60)
                }
            }
        }
        .chartYScale(domain: 0 ... 100)
        .chartXScale(domain: 0 ... max(1, (rows.compactMap(\.perSolved).max() ?? 60) / 60 * 1.15))
        .chartXAxisLabel("Minutes per task solved")
        .chartYAxisLabel("Solved, %")
        .chartLegend(position: .trailing, alignment: .top)
        .frame(height: 210)
        .accessibilityLabel("Success against minutes per task solved")
    }
}

/// Time per task solved, a bar per harness, the quickest first: the chart where success does not tell them apart.
/// Plain rows, not a chart: a name, a bar from zero, and the time, which is all it has to say.
struct BenchTimeBars: View {
    let rows: [BenchSummary]

    var body: some View {
        let sorted = rows.sorted { ($0.perSolved ?? .infinity) < ($1.perSolved ?? .infinity) }
        let longest = max(1, sorted.compactMap(\.perSolved).max() ?? 1)
        Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 9) {
            ForEach(sorted) { row in
                let quickest = row.id == sorted.first?.id
                GridRow {
                    Text(Self.label(row)).fontWeight(quickest ? .semibold : .regular).lineLimit(1)
                    GeometryReader { space in
                        Capsule().fill(Color.accentColor.opacity(quickest ? 1 : 0.55))
                            .frame(width: max(4, space.size.width * (row.perSolved ?? 0) / longest), height: 10)
                            .frame(maxHeight: .infinity)
                    }
                    .frame(height: 16)
                    Text(BenchFormat.duration(row.perSolved)).monospacedDigit().foregroundStyle(.secondary)
                        .fontWeight(quickest ? .semibold : .regular)
                        .gridColumnAlignment(.trailing)
                }
                .accessibilityElement(children: .combine)
            }
        }
        .font(.callout)
        .padding(.vertical, 4)
    }
    static func label(_ row: BenchSummary) -> String { row.model.map { "\(row.name) · \($0)" } ?? row.name }
}

/// One row of the table, with keys it sorts by: an unknown figure sorts last.
struct BenchRow: Identifiable {
    let summary: BenchSummary
    var id: String { summary.id }
    init(_ summary: BenchSummary) { self.summary = summary }

    var name: String { summary.name }
    var passedKey: Double { summary.rate ?? -1 }
    var timeKey: Double { summary.medianPassed ?? .infinity }
    var perSolvedKey: Double { summary.perSolved ?? .infinity }
    var tokensKey: Double { summary.tokensPerSolved ?? .infinity }
    var promptKey: Double { summary.prompt ?? .infinity }
    var requestsKey: Double { summary.requests ?? .infinity }
    /// The share of runs that broke a test that passed before.
    var brokeKey: Double { summary.measured > 0 ? Double(summary.regressions) / Double(summary.measured) : .infinity }
    /// The share of runs that ran the tests, less, so that more sorts first as the lowest of the others do.
    var testsKey: Double { summary.testKnown > 0 ? -Double(summary.tested * 1000 + summary.green) / Double(summary.testKnown) : .infinity }
    var toolsKey: Double { (summary.invalid ?? 0) + (summary.editFailed ?? 0) }
    /// A warm-up that failed took no measure of a cold start: OpenCode's, ended in a second on a file it could not
    /// write, would otherwise be the quickest.
    var coldKey: Double { summary.coldStart.flatMap { $0.ok ? $0.seconds : nil } ?? .infinity }
    /// The cold start in the table: "Failed" for a warm-up that failed, its time otherwise.
    static func cold(_ summary: BenchSummary) -> String {
        guard let cold = summary.coldStart else { return "–" }
        return cold.ok ? BenchFormat.duration(cold.seconds) : "Failed"
    }
    var memoryKey: Double { summary.harnessPeak.map(Double.init) ?? summary.modelPeak.map(Double.init) ?? .infinity }

    /// Malformed calls and edits that did not apply, over all its runs, in a few words: "None", "1 failed edit",
    /// "3 calls, 1 edit": both kinds say less, so as to fit the column, whose title and tooltip say the rest. The
    /// column sorts by the same per task, so harnesses with fewer runs compare fairly.
    static func errors(_ summary: BenchSummary) -> String {
        guard summary.invalid != nil else { return "–" }
        let (calls, edits) = errorCounts(summary)
        guard calls > 0 || edits > 0 else { return "None" }
        let both = calls > 0 && edits > 0
        var parts: [String] = []
        if calls > 0 { parts.append("\(calls) \(both ? "" : "bad ")\(calls == 1 ? "call" : "calls")") }
        if edits > 0 { parts.append("\(edits) \(both ? "" : "failed ")\(edits == 1 ? "edit" : "edits")") }
        return parts.joined(separator: ", ")
    }
    /// The same in a sentence, for the tooltip: "In 4 runs: no malformed tool calls, 1 edit that did not apply."
    static func errorsHelp(_ summary: BenchSummary) -> String {
        guard summary.invalid != nil else { return "Its streams do not say how its tool calls went" }
        let (calls, edits) = errorCounts(summary)
        let runs = "In \(summary.total) \(summary.total == 1 ? "run" : "runs"): "
        return runs + (calls == 0 ? "no malformed tool calls" : "\(calls) malformed tool \(calls == 1 ? "call" : "calls")") + ", "
            + (edits == 0 ? "no edits that did not apply" : "\(edits) \(edits == 1 ? "edit" : "edits") that did not apply") + "."
    }
    /// The counts over its runs, from the figures per task.
    private static func errorCounts(_ summary: BenchSummary) -> (Int, Int) {
        let runs = Double(summary.total)
        return (Int(((summary.invalid ?? 0) * runs).rounded()), Int(((summary.editFailed ?? 0) * runs).rounded()))
    }
    /// The harness's peak memory, which tells harnesses apart; else the model's in the engine, as results without it said.
    static func memory(_ summary: BenchSummary) -> String { BenchFormat.memory(summary.harnessPeak ?? summary.modelPeak) }
    static func memoryHelp(_ summary: BenchSummary) -> String {
        var parts: [String] = []
        if let harness = summary.harnessPeak { parts.append("The harness and what it started took up to \(BenchFormat.memory(harness))") }
        if let model = summary.modelPeak { parts.append("the model took up to \(BenchFormat.memory(model)) in the engine") }
        guard !parts.isEmpty else { return "Memory was not measured" }
        let text = parts.joined(separator: "; ")
        return text.prefix(1).uppercased() + text.dropFirst()
    }
    /// The best of each column, marked in the table.
    static func best(_ rows: [BenchRow]) -> [String: String] {
        guard rows.count > 1 else { return [:] }
        var best: [String: String] = [:]
        func lowest(_ key: String, _ value: (BenchRow) -> Double) {
            let values = rows.map(value).filter(\.isFinite)
            guard let low = values.min(), values.filter({ $0 == low }).count == 1, let row = rows.first(where: { value($0) == low }) else { return }
            best[key] = row.id
        }
        // Solved, over the tasks every row ran.
        let common = BenchStats.common(rows.map(\.summary))
        let rates = rows.map { ($0.id, $0.summary.rate(over: common) ?? -1) }
        if let top = rates.map(\.1).max(), rates.filter({ abs($0.1 - top) < 1e-9 }).count == 1 { best["passed"] = rates.first { abs($0.1 - top) < 1e-9 }?.0 }
        lowest("perSolved", \.perSolvedKey)
        lowest("time", \.timeKey)
        lowest("tokens", \.tokensKey)
        lowest("prompt", \.promptKey)
        lowest("requests", \.requestsKey)
        lowest("broke", \.brokeKey)
        lowest("tests", \.testsKey)
        lowest("tools", \.toolsKey)
        lowest("cold", \.coldKey)
        lowest("memory", \.memoryKey)
        return best
    }
}

struct BenchSummaryTable: View {
    let rows: [BenchRow]
    let best: [String: String]
    @Binding var order: [KeyPathComparator<BenchRow>]

    var body: some View {
        Table(rows, sortOrder: $order) {
            TableColumn("Harness", value: \.name) { Text($0.name).fontWeight(.medium) }
                .width(min: 70, ideal: 80)
            TableColumn("Solved", value: \.passedKey) { row in
                HStack(spacing: 8) {
                    // The share is never cut short, and the bars line up: "100%" in bold, the widest, is about 38 points.
                    Text(row.summary.total > 0 ? BenchFormat.share(row.summary.rate) : "–").monospacedDigit().fontWeight(mark("passed", row))
                        .lineLimit(1).fixedSize().frame(minWidth: 40, alignment: .leading)
                    BenchIntervalBar(rate: row.summary.rate, interval: row.summary.interval)
                }
                .help(Self.solvedHelp(row.summary))
            }
            .width(min: 104, ideal: 110)
            TableColumn("Per Solved", value: \.perSolvedKey) { row in
                cell(BenchFormat.duration(row.summary.perSolved), "perSolved", row)
                    .help("The time of every run, those that failed too, over the tasks solved")
            }
            .width(min: 64, ideal: 72)
            TableColumn("Time", value: \.timeKey) { row in
                cell(BenchFormat.duration(row.summary.medianPassed), "time", row)
                    .help("The median time of a run that passed")
            }
            .width(min: 64, ideal: 72)
            TableColumn("Tokens", value: \.tokensKey) { row in
                cell(BenchFormat.tokens(row.summary.tokensPerSolved), "tokens", row)
                    .help(tokensHelp(row.summary))
            }
            .width(min: 46, ideal: 52)
            TableColumn("Broke", value: \.brokeKey) { row in
                cell(BenchFormat.broke(row.summary), "broke", row)
                    .help(row.summary.measured == 0 ? "These tasks' tests do not say what a run broke"
                          : "Runs that broke tests that passed before: \(row.summary.brokenTests) \(row.summary.brokenTests == 1 ? "test" : "tests") in all")
            }
            .width(min: 46, ideal: 52)
            TableColumn("Ran Tests", value: \.testsKey) { row in
                cell(BenchFormat.tested(row.summary), "tests", row)
                    .help(row.summary.testKnown == 0 ? "Its streams do not say how it used the project's tests"
                          : "Runs that ran the project's tests, and that ended with them passing"
                            + (row.summary.doneWhileRed > 0 ? ". In \(row.summary.doneWhileRed) it said it was done while its own last test run was red." : ""))
            }
            .width(min: 72, ideal: 88)
            TableColumn("Tool Errors", value: \.toolsKey) { row in
                cell(BenchRow.errors(row.summary), "tools", row)
                    .help(BenchRow.errorsHelp(row.summary))
            }
            .width(min: 64, ideal: 110)
            TableColumn("Cold Start", value: \.coldKey) { row in
                cell(BenchRow.cold(row.summary), "cold", row)
                    .help(row.summary.coldStart.flatMap { $0.ok ? nil : "The warm-up failed: " + ($0.error ?? "it ended without a result.") }
                          ?? row.summary.firstPrompt.map { "The first prompt's time. The harness sent \(BenchFormat.tokens($0)) tokens before any task." }
                          ?? "The first prompt's time")
            }
            .width(min: 52, ideal: 62)
            TableColumn("Memory", value: \.memoryKey) { row in
                // A mark says the Mac was short of memory in some of the runs: the figures may be slower for it.
                HStack(spacing: 4) {
                    cell(BenchRow.memory(row.summary), "memory", row)
                    let pressure = row.summary.pressure
                    if pressure != "normal" {
                        Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(pressure == "critical" ? .red : .orange)
                            .accessibilityLabel("Memory pressure: \(pressure)")
                    }
                }
                .help(BenchRow.memoryHelp(row.summary)
                      + (row.summary.pressure == "normal" ? ""
                         : ". The Mac's memory pressure was up to \(row.summary.pressure) in \(row.summary.pressed) of \(row.summary.total) runs, which may be slower for it."))
            }
            .width(min: 60, ideal: 70)
        }
        // No stripes: the table's height is reckoned from its rows, and stripes would draw an empty row in what is left.
        .tableStyle(.inset(alternatesRowBackgrounds: false))
    }
    /// The share solved and what it is over, its interval, pass^k and pass@k, what was left out and why runs failed:
    /// "100% of 11 tasks, 3 runs each (33 of 33 runs). 95% interval, by task: 88–100%. …"
    static func solvedHelp(_ summary: BenchSummary) -> String {
        guard summary.total > 0 else { return "No run counted" + (summary.setup > 0 ? ": " + BenchFormat.leftOut(summary) : "") }
        var text = "\(BenchFormat.share(summary.rate)) of \(BenchFormat.scope(summary)) (\(summary.passed) of \(summary.total) runs). "
        text += summary.interval.map { _ in "95% interval, by task: \(BenchFormat.interval(summary))" } ?? "No interval: one task, run more than once"
        if let all = summary.passK {
            text += ". Solved in all \(all.k) of \(all.k) runs (pass^\(all.k)): \(BenchFormat.share(all.all))"
            if all.any - all.all > 0.005 { text += "; in at least one (pass@\(all.k)): \(BenchFormat.share(all.any))" }
        } else if let note = summary.passKNote {
            text += ". " + note.prefix(1).uppercased() + note.dropFirst()
        }
        if summary.setup > 0 { text += ". " + BenchFormat.leftOut(summary).prefix(1).uppercased() + BenchFormat.leftOut(summary).dropFirst() }
        if !summary.failed.isEmpty { text += ". Why the others failed: " + summary.failed }
        return text
    }
    private func tokensHelp(_ summary: BenchSummary) -> String {
        guard summary.prompt != nil else { return "Tokens per task solved: the engine's count is missing for some runs" }
        return "Tokens read and written over every run, per task solved. Per task: \(BenchFormat.tokens(summary.prompt)) read, "
            + "\(BenchFormat.tokens(summary.completion)) written, \(summary.requests.map { String(format: "%.0f", $0) } ?? "–") requests"
    }
    private func mark(_ key: String, _ row: BenchRow) -> Font.Weight { best[key] == row.id ? .bold : .regular }
    private func cell(_ text: String, _ key: String, _ row: BenchRow) -> some View {
        Text(text).monospacedDigit().fontWeight(mark(key, row)).foregroundStyle(text == "–" ? .secondary : .primary)
    }
}

/// A success rate with its 95% interval: the bar is the interval, the mark the rate.
struct BenchIntervalBar: View {
    let rate: Double?
    let interval: (low: Double, high: Double)?

    var body: some View {
        GeometryReader { box in
            ZStack(alignment: .leading) {
                Capsule().fill(.quaternary)
                if let interval {
                    Capsule().fill(Color.accentColor.opacity(0.35))
                        .frame(width: max(4, box.size.width * (interval.high - interval.low)))
                        .offset(x: box.size.width * interval.low)
                }
                if let rate {
                    Rectangle().fill(Color.accentColor).frame(width: 2).offset(x: max(0, box.size.width * rate - 1))
                }
            }
        }
        .frame(width: 50, height: 6)
        .accessibilityLabel(interval.map { String(format: "Between %.0f and %.0f percent", $0.low * 100, $0.high * 100) } ?? "Unknown")
    }
}

struct BenchAdviceCard: View {
    let advice: [BenchAdvice]
    /// The result's models, when it has several: each heads the items about it, so that no line repeats its name.
    var models: [String] = []
    /// "Use <harness> for <project>" where a sentence recommends a harness that can be the project's.
    var useTitle: (String) -> String? = { _ in nil }
    var use: (String) -> Void = { _ in }
    /// Every item, not only the few that decide.
    @State var all = false

    var body: some View {
        let groups = BenchAdvisor.groups(advice, models: models, all: all)
        let offers = Self.offers(groups)
        GroupBox {
            VStack(alignment: .leading, spacing: 8) {
                ForEach(Array(groups.enumerated()), id: \.element.id) { index, group in
                    if models.count > 1 {
                        Text(group.model ?? (models.count == 2 ? "Both Models" : "All Models"))
                            .font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                            .padding(.top, index == 0 ? 0 : 6)
                    }
                    ForEach(group.items) { item in row(item, offered: offers.contains(item.id)) }
                }
                if BenchAdvisor.lead(advice).count < advice.count {
                    Button(all ? "Show Fewer" : "Show All (\(advice.count))") { withAnimation(.snappy) { all.toggle() } }
                        .buttonStyle(.link).padding(.leading, 28).padding(.top, 2)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(6)
        } label: {
            Label("What the Results Say", systemImage: "lightbulb")
        }
    }

    private func row(_ item: BenchAdvice, offered: Bool) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Image(systemName: symbol(item.kind)).foregroundStyle(.secondary).frame(width: 18)
            Text(item.line ?? item.text).fixedSize(horizontal: false, vertical: true)
                .help(item.line == nil ? "" : item.text)
            Spacer(minLength: 0)
            if let confidence = item.confidence, item.kind == .best {
                Text(confidence.rawValue.capitalized).font(.caption.weight(.medium))
                    .padding(.horizontal, 6).padding(.vertical, 2)
                    .background(confidence == .tie ? AnyShapeStyle(.quaternary) : AnyShapeStyle(Color.accentColor.opacity(0.2)), in: Capsule())
                    .help(confidence == .tie ? "The runs can't tell these apart." : "How sure the paired runs make it.")
            }
            if offered, let harness = item.harness, let title = useTitle(harness) {
                Button(title) { use(harness) }
                    .controlSize(.small).fixedSize()
                    .help("Makes it the harness the project starts with, as choosing it on the project's page does")
            }
        }
    }

    /// The items that offer "Use <harness>": the first shown that recommends each harness, so that a harness the
    /// winner on two models is offered once.
    static func offers(_ groups: [BenchAdviceGroup]) -> Set<String> {
        var harnesses = Set<String>(), ids = Set<String>()
        for item in groups.flatMap(\.items) {
            if let harness = item.harness, harnesses.insert(harness).inserted { ids.insert(item.id) }
        }
        return ids
    }
    private func symbol(_ kind: BenchAdvice.Kind) -> String {
        switch kind {
        case .best: "trophy"
        case .cost: "gauge.with.needle"
        case .models: "square.grid.3x3"
        case .pair: "star"
        case .power: "info.circle"
        case .repeats: "repeat"
        case .reliability: "checkmark.seal"
        case .health: "stethoscope"
        case .regressions: "exclamationmark.arrow.triangle.2.circlepath"
        case .tests: "testtube.2"
        case .crashes: "exclamationmark.octagon"
        case .overhead: "text.alignleft"
        case .tools: "wrench.and.screwdriver"
        case .memory: "memorychip"
        case .limits: "timer"
        case .stale: "arrow.triangle.2.circlepath"
        case .conditions: "thermometer.medium"
        case .mixed: "arrow.triangle.branch"
        }
    }
}

// MARK: One run

struct BenchRunDetail: View {
    let run: BenchRun
    let result: BenchResult?
    /// The tasks by their ids, for the names of the person's own.
    var tasks: [String: BenchTask] = [:]
    let close: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .firstTextBaseline) {
                BenchCellMark(outcome: run.outcome)
                Text(headline).font(.headline)
                Spacer()
                Text(run.outcome.title).foregroundStyle(BenchCellMark.colour(run.outcome))
            }
            Grid(alignment: .leading, horizontalSpacing: 16, verticalSpacing: 6) {
                row("Tests", tests)
                if let regression = run.regression {
                    row("Broke", regression == 0 ? "No test that passed before"
                        : BenchRunDetail.count(regression, "test") + " that passed before" + (run.verdict.tests == 0 ? ": no test passed at all" : ""))
                }
                if let use = run.testUse {
                    row("Its Tests", use.runs == 0 ? "Never ran them"
                        : "Ran them " + (use.runs == 1 ? "once" : "\(use.runs) times")
                          + (use.endedGreen.map { $0 ? ", ending green" : ", ending red" } ?? "")
                          + (use.doneWhileRed ? ", and said it was done while they were red" : ""))
                }
                // Requests at once, as OpenCode's title beside its work, add up to more than the run took.
                row("Time", BenchFormat.duration(run.wall) + (run.modelSeconds.map { model in
                    model >= run.wall * 0.95 ? ", nearly all of it waiting for the model" : ", \(BenchFormat.duration(model)) in the model"
                } ?? ""))
                row("Tokens", run.server.map { "\(BenchFormat.tokens($0.prompt)) in (\(BenchFormat.tokens($0.cached)) cached), \(BenchFormat.tokens($0.completion)) out, " + BenchRunDetail.count($0.requests, "request") } ?? "Unknown")
                row("Tools", tools)
                if let diff = run.diff { row("Changes", BenchRunDetail.count(diff.files, "file") + ", +\(diff.added) −\(diff.removed)") }
                // A failed run's problem is often its score again, which the Tests row says already. A crash always says why.
                if let error = run.error, error != run.verdict.problem || run.outcome.crash { row("Ended", error) }
                if let sampling = run.sampling, let said = BenchSampling.detail(sampling) { row("Sampling", said) }
                if let counted = BenchRunDetail.counted(run) { row("Counted", counted) }
                if let conditions = BenchRunDetail.conditions(run) { row("Conditions", conditions) }
            }
            .font(.callout)
            GroupBox("Steps") {
                ScrollView {
                    VStack(alignment: .leading, spacing: 6) {
                        if run.steps.isEmpty { Text("The harness reported no steps.").foregroundStyle(.secondary) }
                        if let harness = BenchHarness.named(run.harness), harness.summarizes, !run.steps.isEmpty {
                            Text("\(harness.name) says only which tools it used, as it ends, not each call.").foregroundStyle(.secondary)
                        }
                        ForEach(Array(run.steps.enumerated()), id: \.offset) { _, step in BenchStepRow(step: step) }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .frame(height: 150)
            }
            GroupBox("Tests' Output") {
                ScrollView {
                    Text(verifyLog).font(.system(.caption, design: .monospaced)).textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .frame(height: 110)
            }
            HStack {
                Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: run.files.folder)]) }
                    .help(run.files.folder)
                    .disabled(!FileManager.default.fileExists(atPath: run.files.folder))
                Button("Open Event Log") { NSWorkspace.shared.open(URL(fileURLWithPath: run.files.events)) }
                    .disabled(!FileManager.default.fileExists(atPath: run.files.events))
                Spacer()
                Button("Done", action: close).keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .frame(width: 620)
    }
    static func count(_ n: Int, _ noun: String) -> String { "\(n) \(noun)\(n == 1 ? "" : "s")" }

    /// "js-ttl-cache · Pi · Run 2 · Qwen3-8B": the model where the result ran on several, the run where a task ran more
    /// than once, and the harness's version where its runs are of more than one.
    private var headline: String { Self.headline(run, in: result, tasks: tasks) }
    static func headline(_ run: BenchRun, in result: BenchResult?, tasks: [String: BenchTask] = [:]) -> String {
        var text = "\(BenchGrid.name(run.task, tasks)) · \(result?.name(of: run.harness) ?? run.harness)"
        if let result, result.versions(of: run.harness).count > 1, let version = result.version(of: run) { text += " \(version)" }
        if (result?.repeats(of: run.task) ?? 1) > 1 { text += " · Run \(run.repeat)" }
        if let result, result.matrix { text += " · " + result.model(of: run) }
        return text
    }
    /// The hidden tests' score, by group where they print groups: "Target 3 of 8, keep 10 of 10 passed".
    private var tests: String {
        let edited = run.verdict.editedTests ? ", its tests were edited" : ""
        if let tampered = run.verdict.tampered {
            return "None counted: they were tampered with, " + BenchVerdict.short(tampered)
        }
        if let groups = run.verdict.groups, !groups.isEmpty {
            let text = groups.map { "\($0.name) \($0.tests) of \($0.total)" }.joined(separator: ", ")
            return text.prefix(1).uppercased() + text.dropFirst() + " passed" + edited
        }
        return run.verdict.total.map { "\(run.verdict.tests ?? 0) of \($0) passed" + edited } ?? "No score"
    }
    /// The calls, then only the kinds of failure there were.
    private var tools: String {
        let tools = run.tools
        let failures = [(tools.invalid, "malformed"), (tools.editFailed, tools.editFailed == 1 ? "edit not applied" : "edits not applied"),
                        (tools.commandFailed, tools.commandFailed == 1 ? "command failed" : "commands failed"), (tools.denied, "denied")]
            .filter { $0.0 > 0 }.map { "\($0.0) \($0.1)" }
        return BenchRunDetail.count(tools.calls, "call") + (failures.isEmpty ? "" : ": " + failures.joined(separator: ", "))
    }
    private var verifyLog: String {
        guard let text = try? String(contentsOfFile: run.files.verify, encoding: .utf8) else { return "The folder is gone." }
        return String(text.suffix(6000))
    }
    private func row(_ title: String, _ value: String) -> some View {
        GridRow {
            Text(title).foregroundStyle(.secondary)
            Text(value).fixedSize(horizontal: false, vertical: true).frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}
