import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// What the Harness Benchmark window shows and remembers: the choices for a new run, the history, and the run under way.
@MainActor @Observable
final class BenchWindowModel {
    enum Selection: Hashable { case new, result(String) }
    enum SuiteChoice: String, CaseIterable, Identifiable {
        case quick, core
        var id: String { rawValue }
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
    private(set) var history: [BenchResult] = []
    var selection = Selection.new
    var model = ""
    var chosen: Set<String> = Set(BenchHarness.supported.map(\.id))
    var suiteChoice = SuiteChoice.core
    var repeats = 1
    var patience = 1.0
    var unloadOthers = true
    /// The sheet that says what a run will do, before it does.
    var confirming = false
    /// The run whose detail is open.
    var detail: BenchRun?
    var notice = ""
    private(set) var toolchains: BenchToolchains?
    @ObservationIgnored weak var state: PickerState?
    /// Reads the engine again before a start. The app sets it.
    @ObservationIgnored var refresh: () -> Void = {}
    /// Puts text in a file the person chooses. The checks replace it: they never show a panel.
    @ObservationIgnored var exporter: @MainActor (_ text: String, _ name: String, _ type: UTType) -> Void = BenchWindowModel.savePanel

    init(coordinator: BenchCoordinator, archive: BenchArchive, suites: [BenchSuite], state: PickerState?) {
        self.coordinator = coordinator
        self.archive = archive
        self.suites = suites
        self.state = state
        history = archive.all()
        coordinator.saved = { [weak self] result in self?.saved(result) }
    }

    func reload() { history = archive.all() }
    private func saved(_ result: BenchResult) {
        if let index = history.firstIndex(where: { $0.id == result.id }) { history[index] = result } else { history.insert(result, at: 0) }
        state?.noteBenchmark(history)
        state?.measureBenchmark(root: coordinator.runner.root)
    }
    /// Measures the run folders, and asks the account's shell once which programs the tasks can use.
    func look() async {
        state?.measureBenchmark(root: coordinator.runner.root)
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
    var models: [Model] { (state?.catalog.models ?? []).filter { !$0.id.isEmpty } }
    var chosenModel: Model? { models.first { $0.id == model } ?? models.first { $0.loaded } ?? models.first }
    var core: BenchSuite? { suites.first { $0.id == "core" } ?? suites.first }
    var suite: BenchSuite? {
        guard let core else { return nil }
        return suiteChoice == .quick ? core.quick() : core
    }
    func title(_ choice: SuiteChoice) -> String {
        switch choice {
        case .quick: "Quick (\(core?.quick().tasks.count ?? 3) tasks)"
        case .core: "Core (\(core?.tasks.count ?? 8) tasks)"
        }
    }

    /// The harnesses the benchmark runs, those that can run here first, the others greyed with why.
    var offers: [Offer] {
        let window = chosenModel?.limit
        return BenchHarness.supported.map { bench in
            let harness = state?.harness(bench.id) ?? Harness.named(bench.id)
            var reason: String?
            if let engine = state?.engine, engine.kind != .omlx, let why = EngineRun.refusal(bench.id, on: engine) { reason = why }
            else if !harness.installed { reason = "Not installed" }
            else if let minimum = harness.minimum, let window, window < minimum { reason = "Needs \(Catalog.size(minimum)) context" }
            return Offer(id: bench.id, name: harness.name, reason: reason)
        }
        .sorted { a, b in
            func rank(_ offer: Offer) -> (Int, Int) {
                (offer.available ? 0 : 1, BenchHarness.supported.firstIndex { $0.id == offer.id } ?? 99)
            }
            return rank(a) < rank(b)
        }
    }
    /// The harnesses this Mac lists that the benchmark can't run yet, in a sentence. Empty when there are none.
    var others: String {
        let listed = (state?.harnesses ?? Harness.known).filter { !Harness.apps.contains($0.id) && BenchHarness.named($0.id) == nil }
        guard !listed.isEmpty else { return "" }
        return BenchAdvisor.list(listed.map(\.name)) + (listed.count == 1 ? " is" : " are") + " not in the benchmark yet."
    }
    var harnesses: [BenchHarness] {
        let open = Set(offers.filter(\.available).map(\.id))
        return BenchHarness.supported.filter { chosen.contains($0.id) && open.contains($0.id) }
    }
    var skipped: Set<String> {
        guard let toolchains, let suite else { return [] }
        return Set(suite.tasks.filter { toolchains.reason(for: $0) != nil }.map(\.id))
    }

    var plan: BenchPlan? {
        guard let suite, let model = chosenModel, !harnesses.isEmpty else { return nil }
        let others = loadable ? models.filter { $0.loaded && $0.id != model.id }.map(\.id) : []
        return BenchPlan(suite: suite, harnesses: harnesses, model: model.id, window: model.limit, sizeBytes: model.size,
                         repeats: repeats, patience: patience, others: others, unloadOthers: unloadOthers,
                         keeping: keeping)
    }
    /// Why Start is not there to press, in a sentence. Empty when it is.
    var blocker: String {
        if coordinator.phase.busy { return "A benchmark is running." }
        if state?.engine.local == false { return BenchCoordinator.remote(engine) }
        if suites.isEmpty { return "The benchmark's tasks are missing from the app." }
        if models.isEmpty { return "\(engine) lists no model. Start \(engine), or download a model in it." }
        if harnesses.isEmpty { return "Choose at least one harness that can run." }
        if chatsWorking { return "A chat is working. Start when it is done: both would share \(engine)." }
        if let suite, skipped.count == suite.tasks.count { return toolchains.flatMap { tools in suite.tasks.first.flatMap(tools.reason) } ?? "" }
        return ""
    }
    var chatsWorking: Bool { state?.terminals.chats.contains { $0.activity == .working } ?? false }
    var estimate: String {
        guard let plan else { return "" }
        return "About " + BenchFormat.duration(plan.estimate(history: history, skipping: skipped)).replacingOccurrences(of: " 00 min", with: "")
    }
    /// What will happen, said before it does.
    var summary: String {
        guard let plan else { return "" }
        var parts = ["Loads \(plan.model)."]
        if plan.unloadOthers && loadable && !plan.others.isEmpty { parts.append("Unloads " + BenchAdvisor.list(plan.others) + ".") }
        let cells = plan.cells(run: "", skipping: skipped).count
        parts.append("Runs \(BenchAdvisor.list(plan.harnesses.map(\.name))) on \(plan.suite.tasks.count - skipped.count) tasks"
            + (plan.repeats > 1 ? ", \(plan.repeats) times each" : "") + ": \(cells) runs, one at a time, after a warm-up of each.")
        let folder = (BenchSandbox.root.path as NSString).abbreviatingWithTildeInPath
        parts.append("Each agent works with every permission, but inside a copy in \(folder), with no network beyond \(engine).")
        parts.append("The Mac stays awake. \(estimate).")
        return parts.joined(separator: " ")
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
        guard result.state != .finished, result.state != .failed || !result.runs.isEmpty, !running(result) else { return false }
        return BenchPlan.resuming(result, suites: suites) != nil && result.done < result.planned
    }
    func running(_ result: BenchResult) -> Bool { coordinator.phase.busy && coordinator.result?.id == result.id }
    func resume(_ result: BenchResult) {
        guard resumable(result), let plan = BenchPlan.resuming(result, suites: suites) else { return }
        refresh()
        coordinator.resume(result, plan: plan)
        selection = .result(result.id)
    }
    func runAgain(_ result: BenchResult) {
        if models.contains(where: { $0.id == result.setup.model }) { model = result.setup.model }
        chosen = Set(result.harnesses.map(\.id))
        suiteChoice = result.suite.tasks.count < (core?.tasks.count ?? 8) ? .quick : .core
        repeats = result.settings.repeats
        patience = result.settings.patience
        selection = .new
    }
    func delete(_ result: BenchResult) {
        guard !running(result) else { return }
        archive.delete(result.id)
        history.removeAll { $0.id == result.id }
        if selection == .result(result.id) { selection = .new }
        state?.noteBenchmark(history)
    }
    func export(_ result: BenchResult, as kind: BenchExport.Kind) {
        let type: UTType = switch kind {
        case .csv: .commaSeparatedText
        case .json: .json
        case .markdown: UTType(filenameExtension: "md") ?? .plainText
        }
        exporter(BenchExport.text(result, as: kind), "Harness Benchmark \(result.setup.model) \(result.id.prefix(10)).\(kind.fileExtension)", type)
    }
    static func savePanel(_ text: String, _ name: String, _ type: UTType) {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = name.replacingOccurrences(of: "/", with: "-").replacingOccurrences(of: ":", with: "-")
        panel.allowedContentTypes = [type]
        panel.canCreateDirectories = true
        guard panel.runModal() == .OK, let url = panel.url else { return }
        try? Data(text.utf8).write(to: url, options: .atomic)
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
        return values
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
                                      select: { model.detail = $0 })
                    } else {
                        BenchResultView(result: result, installed: model.installed, select: { model.detail = $0 })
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
        .navigationSubtitle(model.shown.map { $0.setup.model } ?? "")
        .toolbar { toolbar }
        .sheet(isPresented: $model.confirming) { BenchStartSheet(model: model) }
        .sheet(item: $model.detail) { run in BenchRunDetail(run: run, result: model.shown, close: { model.detail = nil }) }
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
                Menu("Export", systemImage: "square.and.arrow.up") {
                    ForEach(BenchExport.Kind.allCases, id: \.self) { kind in
                        Button(kind.title + "…") { model.export(result, as: kind) }
                    }
                }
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
                ForEach(model.history) { result in
                    BenchHistoryRow(result: result, running: model.running(result), stale: !BenchAdvisor.advise(result, installed: model.installed)
                        .filter { $0.kind == .stale }.isEmpty)
                        .tag(BenchWindowModel.Selection.result(result.id))
                        .contextMenu {
                            if model.resumable(result) { Button("Resume") { model.resume(result) } }
                            Menu("Export") {
                                ForEach(BenchExport.Kind.allCases, id: \.self) { kind in Button(kind.title + "…") { model.export(result, as: kind) } }
                            }
                            Button("Run Again…") { model.runAgain(result) }
                            Divider()
                            Button("Delete", role: .destructive) { model.delete(result) }.disabled(model.running(result))
                        }
                }
            }
        }
        .listStyle(.sidebar)
        // Under the list, as the projects' window has Open Folder: what the runs' copies take, and a way to clear them.
        .safeAreaInset(edge: .bottom, spacing: 0) { BenchFoldersBar(model: model) }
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

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(result.setup.model).lineLimit(1).truncationMode(.middle)
            Text(line).font(.caption).foregroundStyle(.secondary).lineLimit(1)
        }
        .opacity(stale && !running ? 0.6 : 1)
        .help(stale ? "Something changed since this result. Run it again to compare." : "")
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
        return "\(state) · \(result.suite.title) · \(count == 1 ? result.harnesses[0].name : "\(count) harnesses")"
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
            Section("Model") {
                Picker("Model", selection: Binding(get: { model.chosenModel?.id ?? "" }, set: { model.model = $0 })) {
                    ForEach(model.models) { item in
                        Text(item.id + "  " + modelNote(item)).tag(item.id)
                    }
                }
                if model.loadable {
                    Toggle("Unload other models first", isOn: $model.unloadOthers)
                        .help("Headroom changes speed. The models are unloaded before the first run.")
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
                    ForEach(BenchWindowModel.SuiteChoice.allCases) { Text(model.title($0)).tag($0) }
                }
                Picker("Repeats", selection: $model.repeats) {
                    ForEach(BenchPlan.repeatChoices, id: \.self) { Text("\($0)").tag($0) }
                }
                .pickerStyle(.segmented)
                .help("Each task runs this many times with each harness. Three tell success rates apart far better than one.")
                Picker("Patience", selection: $model.patience) {
                    ForEach(BenchPlan.patienceChoices, id: \.self) { Text(String(format: "%g×", $0)).tag($0) }
                }
                .pickerStyle(.segmented)
                .help("Multiplies each task's time limit, for a slow model or Mac.")
                Picker("Keep run folders", selection: $model.keeping) {
                    ForEach(BenchSandbox.Keeping.allCases, id: \.self) { Text($0.title).tag($0) }
                }
                .help("How long each run's copy of its task stays, for its detail. Results stay either way.")
            } header: {
                Text("Tasks")
            }
            Section {
                HStack(alignment: .firstTextBaseline) {
                    if model.blocker.isEmpty {
                        Text(model.estimate + (model.skipped.isEmpty ? "." : ". \(model.skipped.count) of the tasks need a program this Mac lacks."))
                            .foregroundStyle(.secondary)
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

/// Each cell of the run as a mark: not yet, under way, or how it ended.
struct BenchCellMark: View {
    var outcome: BenchOutcome?
    var running = false

    var body: some View {
        Group {
            if running {
                ProgressView().controlSize(.mini)
            } else if let outcome {
                Image(systemName: Self.symbol(outcome)).foregroundStyle(Self.colour(outcome))
            } else {
                Image(systemName: "circle").foregroundStyle(.tertiary)
            }
        }
        .frame(width: 16, height: 16)
        .accessibilityLabel(running ? "Running" : outcome?.title ?? "Not yet")
        .help(running ? "Running" : outcome?.title ?? "Not yet")
    }
    static func symbol(_ outcome: BenchOutcome) -> String {
        switch outcome {
        case .passed: "checkmark.circle.fill"
        case .failed: "xmark.circle.fill"
        case .timeout: "clock.badge.exclamationmark.fill"
        case .crashed: "exclamationmark.octagon.fill"
        case .memory: "memorychip.fill"
        case .infra: "wrench.and.screwdriver.fill"
        }
    }
    static func colour(_ outcome: BenchOutcome) -> Color {
        switch outcome {
        case .passed: .green
        case .failed: .red
        case .timeout: .orange
        case .crashed: .purple
        case .memory: .pink
        case .infra: .gray
        }
    }
}

/// The tasks down, each harness's repeats across: what has run and how it ended.
struct BenchGrid: View {
    let result: BenchResult
    var current: BenchRunner.Cell?
    var select: (BenchRun) -> Void = { _ in }

    /// A cell's run: the one that counts when a setup problem was tried again, else the last.
    static func run(_ result: BenchResult, _ task: String, _ harness: String, _ number: Int) -> BenchRun? {
        let runs = result.runs.filter { $0.task == task && $0.harness == harness && $0.repeat == number }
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
                GridRow {
                    Text(task).lineLimit(1)
                    ForEach(result.harnesses, id: \.id) { harness in
                        HStack(spacing: 4) {
                            ForEach(1 ... max(result.settings.repeats, 1), id: \.self) { number in
                                let run = BenchGrid.run(result, task, harness.id, number)
                                let running = current?.task.id == task && current?.harness.id == harness.id && current?.repeat == number
                                Button { if let run { select(run) } } label: {
                                    BenchCellMark(outcome: result.skipped.contains { $0.task == task } ? nil : run?.outcome, running: running)
                                }
                                .buttonStyle(.plain)
                                .disabled(run == nil)
                            }
                        }
                    }
                }
                .opacity(result.skipped.contains { $0.task == task } ? 0.45 : 1)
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
    var select: (BenchRun) -> Void = { _ in }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                VStack(alignment: .leading, spacing: 6) {
                    Text(headline).font(.title3.weight(.semibold))
                    ProgressView(value: Double(result.done), total: Double(max(result.planned - result.skipped.count * result.harnesses.count * result.settings.repeats, 1)))
                    Text("\(result.done) of \(result.planned - result.skipped.count * result.harnesses.count * result.settings.repeats) runs" + (pausing ? " · pauses after this run" : ""))
                        .font(.subheadline).foregroundStyle(.secondary)
                }
                HStack(alignment: .top, spacing: 28) {
                    GroupBox("Progress") { BenchGrid(result: result, current: current, select: select).padding(6) }
                    GroupBox(current.map { "\($0.task.title) · \($0.harness.name)" } ?? "Steps") {
                        VStack(alignment: .leading, spacing: 10) {
                            HStack(spacing: 22) {
                                figure("Time", BenchFormat.duration(live.elapsed))
                                figure("Model Calls", live.calls.map(String.init) ?? "–")
                                figure("Harness Memory", BenchFormat.memory(live.harnessMemory))
                            }
                            Divider()
                            if live.steps.isEmpty {
                                Text(phase == .running ? "Waiting for the first step…" : "No steps yet.").foregroundStyle(.secondary)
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
        switch phase {
        case .checking: "Checking the Mac and the sandbox"
        case .loading: "Loading \(result.setup.model)"
        case .warming(let name): "Warming up \(name)"
        case .waiting: "Waiting for \(result.setup.engine) to finish other requests"
        case .running: current.map { "Running \($0.task.title) with \($0.harness.name)" } ?? "Running"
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
                Text("· " + step.result).foregroundStyle(step.failed ? Color.red : Color.secondary).lineLimit(1)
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
    @State private var order = [KeyPathComparator(\BenchRow.passedKey, order: .reverse)]

    var body: some View {
        let advice = BenchAdvisor.advise(result, installed: installed)
        let rows = BenchSummary.make(result).map(BenchRow.init).sorted(using: order)
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                header
                if !advice.isEmpty { BenchAdviceCard(advice: advice) }
                VStack(alignment: .leading, spacing: 8) {
                    Text("Summary").font(.headline)
                    BenchSummaryTable(rows: rows, best: BenchRow.best(rows), order: $order)
                        .frame(height: CGFloat(rows.count) * 26 + 34)
                    Text(note).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
                VStack(alignment: .leading, spacing: 8) {
                    Text("Tasks").font(.headline)
                    BenchGrid(result: result, select: select)
                    Text("Click a mark for the run's steps, its tests' output and its folder.").font(.caption).foregroundStyle(.secondary)
                }
            }
            .padding(24)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(result.setup.model).font(.title2.weight(.semibold))
            Text(facts).foregroundStyle(.secondary)
            if let problem = result.problem, result.state != .finished {
                Label(problem, systemImage: "exclamationmark.triangle").foregroundStyle(.secondary)
            }
        }
    }
    private var facts: String {
        var parts = ["\(result.suite.title) v\(result.suite.version)",
                     "\(result.settings.repeats) \(result.settings.repeats == 1 ? "repeat" : "repeats")",
                     result.started.formatted(date: .abbreviated, time: .shortened),
                     "\(result.mac.chip), \(result.mac.memoryGB) GB"]
        if result.state == .paused { parts.append("Paused") }
        if result.state == .stopped { parts.append("Stopped") }
        if result.state == .running { parts.append("Interrupted") }
        if result.hot { parts.append("The Mac ran hot") }
        return parts.joined(separator: " · ")
    }
    private var note: String {
        var text = "Times are medians per task over passed runs. Tokens and requests are \(result.setup.engine)'s own count."
        if !result.setup.missing.isEmpty { text += " \(result.setup.engine) does not give " + BenchAdvisor.list(result.setup.missing) + "." }
        if result.settings.repeats == 1 { text += " With one repeat, success rates are rough: the bar shows the 95% interval." }
        return text
    }
}

/// One row of the table, with keys it sorts by: an unknown figure sorts last.
struct BenchRow: Identifiable {
    let summary: BenchSummary
    var id: String { summary.harness }
    init(_ summary: BenchSummary) { self.summary = summary }

    var name: String { summary.name }
    var passedKey: Double { summary.rate ?? -1 }
    var timeKey: Double { summary.medianPassed ?? .infinity }
    var promptKey: Double { summary.prompt ?? .infinity }
    var requestsKey: Double { summary.requests ?? .infinity }
    var toolsKey: Double { (summary.invalid ?? 0) + (summary.editFailed ?? 0) }
    var coldKey: Double { summary.coldStart?.seconds ?? .infinity }
    var memoryKey: Double { summary.modelPeak.map(Double.init) ?? .infinity }

    /// Malformed calls and edits that did not apply, per task, in a few characters: "None", "2 · 1".
    static func errors(_ summary: BenchSummary) -> String {
        guard let invalid = summary.invalid else { return "–" }
        let edits = summary.editFailed ?? 0
        guard invalid > 0 || edits > 0 else { return "None" }
        func short(_ value: Double) -> String { value.rounded() == value ? String(Int(value)) : String(format: "%.1f", value) }
        return short(invalid) + " · " + short(edits)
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
        if let top = rows.max(by: { $0.passedKey < $1.passedKey }), rows.filter({ $0.passedKey == top.passedKey }).count == 1 { best["passed"] = top.id }
        lowest("time", \.timeKey)
        lowest("prompt", \.promptKey)
        lowest("requests", \.requestsKey)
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
                .width(min: 75, ideal: 85)
            TableColumn("Passed", value: \.passedKey) { row in
                HStack(spacing: 8) {
                    Text("\(row.summary.passed)/\(row.summary.total)").monospacedDigit().fontWeight(mark("passed", row))
                    BenchIntervalBar(rate: row.summary.rate, interval: row.summary.interval)
                }
            }
            .width(min: 95, ideal: 105)
            TableColumn("Time", value: \.timeKey) { row in cell(BenchFormat.duration(row.summary.medianPassed), "time", row) }
                .width(min: 60, ideal: 70)
            TableColumn("Tokens", value: \.promptKey) { row in
                cell(row.summary.prompt == nil ? "–" : BenchFormat.tokens(row.summary.prompt) + " · " + BenchFormat.tokens(row.summary.completion), "prompt", row)
                    .help("Per task: the prompt tokens the model read, and the tokens it wrote")
            }
            .width(min: 75, ideal: 90)
            TableColumn("Requests", value: \.requestsKey) { row in cell(row.summary.requests.map { String(format: "%.0f", $0) } ?? "–", "requests", row) }
                .width(min: 60, ideal: 65)
            TableColumn("Tool Errors", value: \.toolsKey) { row in
                cell(BenchRow.errors(row.summary), "tools", row)
                    .help("Per task: malformed tool calls, and edits that did not apply")
            }
            .width(min: 70, ideal: 80)
            TableColumn("Cold Start", value: \.coldKey) { row in
                cell(BenchFormat.duration(row.summary.coldStart?.seconds), "cold", row)
                    .help(row.summary.firstPrompt.map { "The first prompt's time. The harness sent \(BenchFormat.tokens($0)) tokens before any task." }
                          ?? "The first prompt's time")
            }
            .width(min: 65, ideal: 75)
            TableColumn("Memory", value: \.memoryKey) { row in
                // A mark says the Mac was short of memory in some of the runs: the figures may be slower for it.
                HStack(spacing: 4) {
                    cell(BenchFormat.memory(row.summary.modelPeak), "memory", row)
                    let pressure = row.summary.pressure
                    if pressure != "normal" {
                        Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(pressure == "critical" ? .red : .orange)
                            .accessibilityLabel("Memory pressure: \(pressure)")
                    }
                }
                .help("The model's peak in the engine"
                      + (row.summary.pressure == "normal" ? "" : ". The Mac's memory pressure was \(row.summary.pressure) in some runs."))
            }
            .width(min: 65, ideal: 75)
        }
        // No stripes: the table's height is reckoned from its rows, and stripes would draw an empty row in what is left.
        .tableStyle(.inset(alternatesRowBackgrounds: false))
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

    var body: some View {
        GroupBox {
            VStack(alignment: .leading, spacing: 10) {
                ForEach(advice) { item in
                    HStack(alignment: .firstTextBaseline, spacing: 10) {
                        Image(systemName: symbol(item.kind)).foregroundStyle(.secondary).frame(width: 18)
                        Text(item.text).fixedSize(horizontal: false, vertical: true)
                        Spacer(minLength: 0)
                        if let confidence = item.confidence, item.kind == .best {
                            Text(confidence.rawValue.capitalized).font(.caption.weight(.medium))
                                .padding(.horizontal, 6).padding(.vertical, 2)
                                .background(confidence == .tie ? AnyShapeStyle(.quaternary) : AnyShapeStyle(Color.accentColor.opacity(0.2)), in: Capsule())
                                .help(confidence == .tie ? "The runs can't tell these apart." : "How sure the paired runs make it.")
                        }
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(6)
        } label: {
            Label("What the Results Say", systemImage: "lightbulb")
        }
    }
    private func symbol(_ kind: BenchAdvice.Kind) -> String {
        switch kind {
        case .best: "trophy"
        case .crashes: "exclamationmark.octagon"
        case .overhead: "text.alignleft"
        case .tools: "wrench.and.screwdriver"
        case .memory: "memorychip"
        case .limits: "timer"
        case .stale: "arrow.triangle.2.circlepath"
        }
    }
}

// MARK: One run

struct BenchRunDetail: View {
    let run: BenchRun
    let result: BenchResult?
    let close: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .firstTextBaseline) {
                BenchCellMark(outcome: run.outcome)
                Text("\(run.task) · \(result?.name(of: run.harness) ?? run.harness)" + ((result?.settings.repeats ?? 1) > 1 ? " · Run \(run.repeat)" : ""))
                    .font(.headline)
                Spacer()
                Text(run.outcome.title).foregroundStyle(BenchCellMark.colour(run.outcome))
            }
            Grid(alignment: .leading, horizontalSpacing: 16, verticalSpacing: 6) {
                row("Tests", run.verdict.total.map { "\(run.verdict.tests ?? 0) of \($0) passed" + (run.verdict.editedTests ? ", its tests were edited" : "") } ?? "No score")
                // Requests at once, as OpenCode's title beside its work, add up to more than the run took.
                row("Time", BenchFormat.duration(run.wall) + (run.modelSeconds.map { model in
                    model >= run.wall * 0.95 ? ", nearly all of it waiting for the model" : ", \(BenchFormat.duration(model)) in the model"
                } ?? ""))
                row("Tokens", run.server.map { "\(BenchFormat.tokens($0.prompt)) in (\(BenchFormat.tokens($0.cached)) cached), \(BenchFormat.tokens($0.completion)) out, " + BenchRunDetail.count($0.requests, "request") } ?? "Unknown")
                row("Tools", tools)
                if let diff = run.diff { row("Changes", BenchRunDetail.count(diff.files, "file") + ", +\(diff.added) −\(diff.removed)") }
                // A failed run's problem is often its score again, which the Tests row says already. A crash always says why.
                if let error = run.error, error != run.verdict.problem || run.outcome == .crashed { row("Ended", error) }
            }
            .font(.callout)
            GroupBox("Steps") {
                ScrollView {
                    VStack(alignment: .leading, spacing: 6) {
                        if run.steps.isEmpty { Text("The harness reported no steps.").foregroundStyle(.secondary) }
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
                Button("Reveal Folder") { NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: run.files.folder)]) }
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
