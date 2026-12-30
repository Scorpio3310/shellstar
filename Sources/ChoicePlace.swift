import Foundation

// For which folder a harness, an engine and a model are chosen, and by which window. The main window chooses for the folder it shows. The
// First Steps choose for the chats without a project, in a window of their own, while the main one goes on showing what it shows, perhaps
// a chat of a project on another engine. So what hangs on the folder on show in `PickerState` hangs here on the place's own.

/// The window that asked for something: a question, a sheet or a word of what went wrong comes up over that one, and over no other. It
/// goes along with the work that was begun for it, as a `Task` takes it along: a question that comes a moment later still knows whose it is.
enum Asker: Equatable, Sendable {
    case main, steps, settings
    @TaskLocal static var now = Asker.main
}

@MainActor struct ChoicePlace {
    let state: PickerState
    let folder: String
    let asker: Asker
    let engine: any Engine

    init(_ state: PickerState, _ folder: String, _ asker: Asker) {
        (self.state, self.folder, self.asker) = (state, folder, asker)
        engine = asker == .main ? state.engine : state.engine(state.engineChoices[folder] ?? state.defaultEngine)
    }

    /// It is the main window's own engine: what the window hears of it holds here too.
    var shared: Bool { engine.identity == state.engine.identity }
    private var own: Bool { asker == .main }
    /// What the steps heard of an engine by themselves, or the window before it went over to another.
    private var looked: FirstStepsDesk.Looked? { own ? nil : state.firstSteps.looked[engine.identity] }

    // MARK: What is chosen, and what there is

    var kind: EngineKind { state.engineChoices[folder] ?? state.defaultEngine }
    var tool: String { state.uses[folder] ?? state.fallbackTool }
    var harness: Harness { harness(tool) }
    func harness(_ id: String) -> Harness { listed?.first { $0.id == id } ?? Harness.named(id) }
    var listed: [Harness]? { shared ? state.listed ?? looked?.listed : looked?.listed }
    var absent: Bool { shared && (state.listed != nil || looked == nil) ? state.absent : looked?.absent ?? false }
    /// The harnesses to choose from. The one that is chosen is among them even when the engine does not list it.
    var harnesses: [Harness] {
        let all = listed ?? Harness.known
        return all.contains { $0.id == tool } ? all : [harness] + all
    }
    var catalog: Catalog {
        if own { return state.catalog }
        let now = state.catalog(of: engine, for: tool)
        // The window has only just gone over to this engine: what it listed before stands until it says more.
        guard now.state == .checking, let known = state.lists[engine.identity] else { return now }
        return known.adapted(to: tool)
    }
    /// The model that is kept for the folder on this engine.
    var kept: String? { engine.kind == state.engine.kind ? state.saved[folder] : state.firstSteps.saved[engine.kind] }
    var modelID: String { kept ?? (engine.kind == state.engine.kind ? state.fallback : engine.kind == .omlx ? state.firstSteps.fallback : "") }
    var chosen: Model? { catalog.model(modelID) }
    var starting: Bool { shared ? state.starting : state.startingElsewhere.contains(engine.identity) }
    /// Claude Code's settings files that send its chats from here elsewhere.
    var overrides: [ClaudeOverride] { own || LooseChats.is(state.path) ? state.claudeOverrides : state.firstSteps.overrides }
    /// The harnesses that ran in the folder before, as far as the window has read it.
    var used: Set<String> { own || LooseChats.is(state.path) ? Set(state.chats.map(\.harness)) : [] }
    /// What a chat needs before it can begin: the engine, a harness, a model.
    var requirements: [Requirement] {
        Requirement.list(catalog: catalog, starting: starting, absent: absent, listed: listed, standard: harness(state.fallbackTool),
                         overrides: overrides, startable: engine.has(.start))
    }
    /// The engine is oMLX, which is not on this Mac, and this one is.
    var instead: EngineKind? {
        guard engine.kind == .omlx, absent, [.offline, .invalid].contains(catalog.state) else { return nil }
        return state.ollamaThere ? .ollama : state.splashThere ? .splash : nil
    }
    var lacksOnlyOMLX: Bool { instead != nil }
    /// What is said of a first model while there is none. Only of the window's own engine: on another one somebody has had models before.
    var firstModel: FirstModel.Said? { shared ? state.firstModel : nil }
    /// There is no project yet: what is chosen here is that of new projects too.
    var starts: Bool { state.unmade(folder) && state.projects.isEmpty }
    /// What went wrong with something that was asked for here.
    var notice: String { asker == .steps ? state.firstSteps.notice : state.notice }

    // MARK: Harness Benchmark questions

    /// "Compare Harnesses on <model>…" and "Which Harness Suits <model>?…": every harness on the folder's model, Quick.
    var harnessesQuestion: BenchPreset? {
        guard !own || state.selected != nil, !modelID.isEmpty else { return nil }
        return BenchPreset(models: [modelID], harnesses: nil, project: folder)
    }
    /// "Compare Models for <harness>…": the folder's harness on its model and up to two others that suit it, Quick.
    /// The others are the favourites first, then those nearest the folder's model in size, that the harness can use.
    var modelsQuestion: BenchPreset? {
        guard !own || state.selected != nil, !modelID.isEmpty, BenchHarness.named(tool) != nil else { return nil }
        let minimum = harness.minimum ?? 0, catalog = catalog
        let size = chosen?.size ?? 0
        let others = catalog.models
            .filter { $0.id != modelID && !$0.blocked && !$0.cloud && ($0.limit ?? Int.max) >= minimum }
            .sorted { a, b in
                if a.favorite != b.favorite { return a.favorite }
                return abs((a.size ?? 0) - size) < abs((b.size ?? 0) - size)
            }
            .prefix(2).map(\.id)
        return BenchPreset(models: [modelID] + others, harnesses: [tool], project: folder)
    }
    func compareHarnesses() { if let preset = harnessesQuestion { state.openBenchmarkPreset(preset) } }
    func compareModels() { if let preset = modelsQuestion { state.openBenchmarkPreset(preset) } }

    // MARK: Choosing

    /// Does something for this place's window: what comes of it is said and asked there.
    func asks<Result>(_ act: () -> Result) -> Result { Asker.$now.withValue(asker, operation: act) }

    func pickHarness(_ id: String) {
        guard !own || state.selected != nil else { return }
        asks { state.pickHarness(id, for: self) }
    }
    /// A harness chosen in the panel, which closes with it. How one that is missing is installed is said over the window.
    func pick(harness id: String, _ panels: ChoicePanels) {
        panels.open = nil
        let first = starts && harness(id).usable
        pickHarness(id)
        // Before there is a project the choice is that of new projects too.
        if first { asks { state.setDefaultHarness(id, for: self) } }
    }
    func pickModel(_ id: String) {
        if own { return state.pickModel(id) }
        guard let model = catalog.models.first(where: { $0.id == id }) else { return }
        asks { model.blocked ? state.say(model.reason) : state.keep(model: id, for: self) }
    }
    /// Another engine for the folder, together with a model of it.
    func take(_ kind: EngineKind, model id: String?) {
        guard !own || state.selected != nil else { return }
        asks { state.take(kind, model: id, for: self) }
    }
    /// The app's whole list of the engine's models, as a sheet over the window.
    func browse() {
        if own { return state.show(.models) }
        let browser = FirstBrowser(chosen.flatMap { $0.blocked ? nil : $0.id } ?? catalog.models.first { !$0.blocked }?.id ?? "")
        state.firstSteps.browser = browser
    }
    func start() { asks { state.startServer(of: self) } }
    func reload() {
        if shared { return asks { state.perform(.reload) } }
        Task { await state.followFirstSteps(again: true) }
    }
}

extension PickerState {
    /// What the main window's page chooses for: the folder on show.
    var page: ChoicePlace { ChoicePlace(self, path, .main) }
    /// What the First Steps choose for, whatever the main window shows: the chats without a project.
    var steps: ChoicePlace { ChoicePlace(self, LooseChats.folder, .steps) }

    /// The window that work was begun for, or the main one once the First Steps have closed: what comes of it then is said and asked there.
    var asker: Asker { heard(.now) }
    private func heard(_ asker: Asker) -> Asker { asker == .steps && !firstSteps.open ? .main : asker }
    /// A word to the person, in the window that it is for.
    func say(_ words: String, to asker: Asker = .now) {
        if heard(asker) == .steps { if firstSteps.notice != words { firstSteps.notice = words } } else { notice = words }
    }
    /// Keeps a model for the steps' folder. No launch waits for it, as for one chosen in the main window (`assign`), and no sheet there
    /// closes with it.
    func keep(model id: String, for place: ChoicePlace) {
        let target = place.folder, kind = place.engine.kind
        enqueue { [self] in
            do {
                try await save { try $0.assign(target, model: id, engine: kind) }
                if engine.kind == kind { saved[target] = id }
                firstSteps.saved[kind] = id
                say("")
                start(id, on: place.engine, for: place.tool, asks: true)
            } catch { say(explain(error, "Could not save this model.")) }
        }
    }
}

/// The list of all models over the First Steps, while it is up: the search in it and where one is. The main window's has its own.
@MainActor @Observable final class FirstBrowser {
    var search = ""
    var searching = false
    var highlighted: String
    init(_ highlighted: String) { self.highlighted = highlighted }
}
