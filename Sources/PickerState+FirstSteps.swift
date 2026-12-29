import AppKit
import SwiftUI

// How one goes into the First Steps, through them and out of them (see FirstSteps.swift). They have a window of their own, and choose for
// the chats without a project (`steps`), whatever the main window shows meanwhile: what is chosen in them is chosen there, by the same
// ways, and is that of new projects too.

extension PickerState {
    /// The step their window shows, while it is open. What the main window shows, or opens meanwhile, is nothing to it.
    var firstStep: FirstStep? { firstSteps.open ? firstSteps.at : nil }
    /// The step on the card in the sidebar, which goes on with them, or while they are open brings them forward. Nil in a repeat, and once
    /// they are through or put away.
    var firstStepsCard: FirstStep? { firstSteps.again ? nil : firstSteps.at.map { firstStepsFlow.contains($0) ? $0 : after($0) } }
    /// Whether they can be opened now. A sheet or a question in the main window is answered first: the last step leads there.
    var opensFirstSteps: Bool { enabled(.openFolder) }

    // MARK: Which there are

    /// A terminal has no Plain or Colour, so how it looks is only asked for the Chat view. And where the harness or the model can't be
    /// kept off the internet there is nothing to switch, but to switch it off.
    var firstStepsFlow: [FirstStep] {
        FirstStep.allCases.filter { step in
            switch step {
            case .look: firstPlace == .chat
            case .network: firstOutside == nil || network.newChat.blocked
            default: true
            }
        }
    }
    /// "2 of 5" and "3 of 5 left", counting this one.
    func firstStepsPlace(_ step: FirstStep) -> (at: Int, of: Int, left: Int) {
        let flow = firstStepsFlow, at = flow.count { $0.rawValue <= step.rawValue }
        return (at, flow.count, flow.count { $0.rawValue >= step.rawValue })
    }
    private func after(_ step: FirstStep) -> FirstStep { firstStepsFlow.first { $0.rawValue > step.rawValue } ?? .begin }
    private func before(_ step: FirstStep) -> FirstStep? { firstStepsFlow.last { $0.rawValue < step.rawValue } }
    /// Where new chats begin: in the terminal also where the harness has no Chat view, whatever is set.
    var firstPlace: ChatSurface { ChatSurface.begins(steps.tool) ? newChats : .terminal }
    /// Why the chats that were chosen can't be kept off the internet. Nil where they can.
    enum FirstOutside: Equatable { case harness(String), model(String, host: String) }
    var firstOutside: FirstOutside? {
        let place = steps, chosen = place.chosen
        // Where the model runs weighs more than what its harness can do: that is where one's words go.
        if let chosen, let host = chosen.remote { return .model(chosen.id, host: host) }
        if let host = NetEngine.elsewhere(place.engine) { return .model(chosen?.id ?? place.engine.name, host: host) }
        return NetworkBlock.unheld[place.tool] != nil ? .harness(place.harness.name) : nil
    }
    /// What Claude Code's own settings do that sends its chats to another server, in two sentences. Nil where they don't.
    var firstElsewhere: String? {
        let place = steps
        guard place.tool == Harness.standard else { return nil }
        return place.overrides.first(where: \.leaves).map { $0.line + ". " + $0.effect(place.engine.name) }
    }

    // MARK: Into them

    /// Whether somebody new is here, who sees them by themselves. Asked before the main window is made, which is larger then.
    var bringsFirstSteps: Bool { FirstStepsDesk.wanted && store.firstSteps == nil && store.isNew }
    /// Before the window reads anything: somebody new sees the first step, and who left them half way has the card.
    func beginFirstSteps() {
        let record = store.firstSteps
        firstSteps.model = record?.model
        guard FirstStepsDesk.wanted else { return }
        if let record { return firstSteps.at = record.at }
        guard store.isNew else { return }
        firstSteps.clear()
        // Without a project that is the page the main window comes to.
        path = LooseChats.folder
        // Written as they open: after a crash there is the card, and never all of it again.
        (firstSteps.at, firstSteps.again) = (.model, false)
        markFirstSteps()
        openSteps()
    }
    /// Help › First Steps…: where they were left, else from the first on. Open already, their window comes forward.
    func openFirstSteps() { firstStepsCard == nil ? repeatFirstSteps() : resumeFirstSteps() }
    /// Go On, in the card.
    func resumeFirstSteps() {
        if firstSteps.open { return firstSteps.show() }
        guard opensFirstSteps, let step = firstStepsCard else { return }
        // What new projects have was perhaps set in Settings since. Only what is changed here from now on is theirs.
        let place = steps
        firstSteps.basis = FirstStepsDesk.Basis(engine: place.kind, harness: place.tool)
        firstSteps.at = step
        openSteps()
        Task { await lookAgain() }
    }
    /// Show Again… in Settings › General › First Steps: from the first on, with what is set now.
    func repeatFirstSteps() {
        if firstSteps.open { return firstSteps.show() }
        guard opensFirstSteps else { return }
        if firstSteps.at != nil { save(firstSteps: FirstStepsRecord(at: nil, model: firstSteps.model)) }
        firstSteps.clear()
        let place = steps
        firstSteps.basis = FirstStepsDesk.Basis(engine: place.kind, harness: place.tool)
        (firstSteps.at, firstSteps.again) = (.model, true)
        openSteps()
        Task { await lookAgain() }
    }
    private func openSteps() {
        readSteps()
        firstSteps.open = true
        readStepsSettings()
    }
    /// What was there may have come or gone meanwhile.
    func lookAgain() async {
        if steps.shared { await survey() } else { await followFirstSteps(again: true) }
    }
    /// What is kept for the chats without a project on engines other than the main window's. With each reading of the settings folder, too.
    func readSteps() {
        let saved = Dictionary(uniqueKeysWithValues: EngineKind.allCases.compactMap { kind in store.savedModels(kind)?[LooseChats.folder].map { (kind, $0) } })
        if firstSteps.saved != saved { firstSteps.saved = saved }
        let fallback = store.config["MODEL"] ?? ""
        if firstSteps.fallback != fallback { firstSteps.fallback = fallback }
    }
    /// Claude Code's settings files, for the chats without a project while the main window has another folder.
    func readStepsSettings() {
        firstSteps.reading?.cancel()
        guard firstSteps.open, !LooseChats.is(path), steps.tool == Harness.standard else { return firstSteps.overrides = [] }
        let scan = services.claudeSettings, folder = LooseChats.folder
        firstSteps.reading = Task { [weak self] in
            let found = await Task.detached(priority: .utility) { scan(folder) }.value
            if let self, !Task.isCancelled, firstSteps.overrides != found { firstSteps.overrides = found }
        }
    }
    /// Where the main window is on another engine nobody else asks the steps' one: for its models, and for its harnesses the first time or
    /// `again`. On the same engine what the window hears is theirs too.
    func followFirstSteps(again: Bool = false) async {
        let place = steps, id = place.engine.identity
        guard firstSteps.open, !place.shared else { return }
        await list(place.engine, for: place.tool)
        guard again || firstSteps.looked[id] == nil else { return }
        let found = await harnesses(of: place.engine)
        guard firstSteps.open else { return }
        firstSteps.looked[id] = FirstStepsDesk.Looked(listed: found.listed, absent: found.absent)
    }

    // MARK: Through them

    func nextFirstStep() {
        guard let step = firstStep, step != .begin else { return }
        keepFirstSteps()
        (firstSteps.at, firstSteps.notice) = (after(step), "")
        markFirstSteps()
    }
    func previousFirstStep() {
        guard let step = firstStep, let before = before(step) else { return }
        keepFirstSteps()
        (firstSteps.at, firstSteps.notice) = (before, "")
        markFirstSteps()
    }

    // MARK: Out of them

    /// Later, or Close in a repeat, and the window's red button and ⌘W. What was chosen holds, and the main window stays as it is.
    func leaveFirstSteps() {
        guard firstSteps.open else { return }
        keepFirstSteps()
        markFirstSteps()
        if firstSteps.again { (firstSteps.at, firstSteps.again) = (nil, false) }
        shutSteps()
    }
    /// Start Chatting: in the main window, which comes forward.
    func chatFromFirstSteps() {
        guard firstStep != nil, opensFirstSteps else { return }
        keepFirstSteps()
        endFirstSteps()
        chatWithoutProject()
    }
    /// Open Folder…: the usual panel. Cancelled, or with a folder that can't be opened, one is still here.
    func folderFromFirstSteps() {
        guard firstStep != nil, opensFirstSteps else { return }
        // Before the folder comes, which gets the model.
        keepFirstSteps()
        let said = notice
        (firstSteps.ending, notice) = (true, "")
        firstSteps.ask(self)
        guard firstSteps.open else { return }
        // Why it can't be is said where it was asked for.
        firstSteps.ending = false
        (firstSteps.notice, notice) = (notice, said)
    }
    /// The folder that the last step asked for is on show.
    func folderCameFromFirstSteps() { if firstSteps.open, firstSteps.ending { endFirstSteps() } }
    /// Folders that are dropped on their window open in the main one, which comes forward. For the steps it is as Later.
    func dropOnFirstSteps(_ urls: [URL]) -> Bool {
        guard open(urls) else { return false }
        leaveFirstSteps()
        firstSteps.leads()
        return true
    }
    private func endFirstSteps() {
        let again = firstSteps.again
        (firstSteps.at, firstSteps.again) = (nil, false)
        if !again { markFirstSteps() }
        shutSteps()
        firstSteps.leads()
    }
    /// Their window goes, and with it what it asks.
    private func shutSteps() {
        (firstSteps.ending, firstSteps.panels.open, firstSteps.browser, firstSteps.notice) = (false, nil, nil, "")
        dropQuestions(of: .steps)
        (firstSteps.looked, firstSteps.overrides) = ([:], [])
        firstSteps.open = false
    }
    /// The card's ×.
    func forgetFirstSteps() {
        guard !firstSteps.open else { return }
        firstSteps.at = nil
        markFirstSteps()
    }

    private func markFirstSteps() {
        guard !firstSteps.again else { return }
        save(firstSteps: FirstStepsRecord(at: firstSteps.at, model: firstSteps.model))
    }
    private func save(firstSteps record: FirstStepsRecord) {
        // Without a word when it can't be: the steps go on, and at the worst they are offered once more.
        enqueue { [self] in try? await save { try $0.setFirstSteps(record) } }
    }

    // MARK: The harness and the model

    /// The rows of the first step, and how many harnesses there are beside them. Nil while the engine has not said which are here.
    var stepHarnesses: (rows: [Harness], more: Int)? {
        guard let here = firstStepsFound else { return nil }
        let place = steps
        let rows = FirstStepsLists.harnesses(here.filter(\.usable), first: firstSteps.topHarness ?? place.tool).prefix(FirstStepsLists.most)
        return (Array(rows), max(0, place.harnesses.count - rows.count))
    }
    /// The harnesses the engine finds, or without an engine those that the app finds itself.
    var firstStepsFound: [Harness]? { let place = steps; return place.listed ?? (place.absent ? firstSteps.found : nil) }
    var stepModels: (rows: [Model], more: Int) {
        let place = steps, catalog = place.catalog, kind = place.engine.kind, known = firstSteps.order[kind] ?? []
        let all = FirstStepsLists.models(catalog, first: firstSteps.topModel[kind] ?? catalog.model(place.modelID)?.id, known: known)
        // What stood there keeps its place also while it is away for a moment.
        firstSteps.order[kind] = known + all.map(\.id).filter { !known.contains($0) }
        let rows = all.prefix(FirstStepsLists.most)
        return (Array(rows), all.count - rows.count)
    }
    /// One that is here and takes a model of this Mac's, where the chosen one takes none.
    var firstOther: Harness? {
        let place = steps, catalog = place.catalog, limits = catalog.models.filter { !$0.cloud && catalog.fits($0) }.map { $0.limit ?? .max }
        guard catalog.state == .ready, let limit = limits.max() else { return nil }
        return (place.listed ?? []).first { $0.usable && $0.id != place.tool && limit >= ($0.minimum ?? 0) }
    }

    /// Chooses what the person has not: the harness of new projects, and the model that the app would take. With each answer of the
    /// engine, and never after a repeat, which changes nothing by itself.
    func settleFirstSteps() {
        guard let step = firstStep else { return }
        let place = steps, folder = place.folder, tool = place.tool, kind = place.engine.kind
        if firstSteps.topHarness == nil, uses[folder] != nil || firstStepsFound != nil { firstSteps.topHarness = tool }
        if !firstSteps.again, uses[folder] == nil, firstStepsFound?.contains(where: { $0.id == tool && $0.usable }) == true {
            uses[folder] = tool
            enqueue { [self] in try? await save { try $0.assign(folder, harness: tool) } }
        }
        // The engine can't serve the chosen one, as a server that speaks only the way of OpenCode and Pi can't Claude Code: one that it can.
        if !firstSteps.again, step == .model, let found = firstStepsFound, !found.contains(where: { $0.id == tool && $0.usable }), let other = found.first(where: \.usable) {
            firstSteps.topHarness = other.id
            return place.pickHarness(other.id)
        }
        let catalog = place.catalog, kept = place.kept, chosen = catalog.model(place.modelID)
        guard catalog.state == .ready else { return }
        if let kept, catalog.model(kept) == nil, step == .model { firstSteps.gone = kept }
        if !firstSteps.again, chosen.map({ $0.blocked || kept == nil && !catalog.fits($0) }) ?? true, let own = FirstStepsLists.own(catalog) {
            if firstSteps.topModel[kind] == nil || chosen == nil { firstSteps.topModel[kind] = own.id }
            return place.pickModel(own.id)
        }
        if firstSteps.topModel[kind] == nil { firstSteps.topModel[kind] = chosen?.id }
    }
    /// After a choice in the app's own panel: what is not among the rows comes before them.
    func bringFirst() {
        let place = steps
        if let rows = stepHarnesses?.rows, !rows.contains(where: { $0.id == place.tool }) { firstSteps.topHarness = place.tool }
        if let chosen = place.chosen, !stepModels.rows.contains(where: { $0.id == chosen.id }) { firstSteps.topModel[place.engine.kind] = chosen.id }
    }
    /// A choice on the first step, by whatever way, is kept at once, as Settings keeps one: a folder that is dropped on the window, or ⌘Q,
    /// takes nothing of it away.
    func choseFirst() {
        bringFirst()
        guard firstStep == .model else { return }
        keepFirstSteps()
        markFirstSteps()
    }
    /// The address that was asked for is there.
    func takeFirstServer() {
        guard firstSteps.awaitsServer, firstStep == .model, endpoint?.address != nil else { return }
        firstSteps.awaitsServer = false
        pickFirst(.endpoint)
    }
    func pickFirst(_ kind: EngineKind) {
        let place = steps
        place.asks {
            // The chats without a project may have an engine of their own.
            if engineChoices[place.folder] != nil { pickEngine(kind, for: place) }
            setDefaultEngine(kind)
            // The main window asks only where it goes over to that engine as well.
            if kind == .endpoint { enqueue { [self] in askAboutEndpoint(of: steps.engine) } }
        }
    }

    /// Chosen for the chats without a project on their page in the main window, while the steps are open: it is those chats' alone, and none
    /// that the steps keep for new projects.
    func choseBeside(_ place: ChoicePlace, harness: String? = nil, engine: EngineKind? = nil) {
        guard firstSteps.open, place.asker != .steps, LooseChats.is(place.folder) else { return }
        if let harness { firstSteps.basis?.harness = harness }
        if let engine { firstSteps.basis?.engine = engine }
    }
    /// What was chosen on the first step is that of new projects too, and the model is the first folder's. After a repeat only what the
    /// person changed there.
    func keepFirstSteps() {
        let place = steps, kind = place.kind, tool = place.tool, basis = firstSteps.basis
        place.asks {
            // One that is changed back is a change too.
            if basis?.engine != kind { setDefaultEngine(kind); firstSteps.basis?.engine = kind }
            if basis?.harness != tool, firstStepsFound?.contains(where: { $0.id == tool && $0.usable }) == true { setDefaultHarness(tool, for: place); firstSteps.basis?.harness = tool }
        }
        guard !firstSteps.again, place.catalog.state == .ready, let chosen = place.chosen, !chosen.blocked else { return }
        firstSteps.model = FirstStepsRecord.Model(engine: place.engine.kind, id: chosen.id)
    }
    /// The first folder that is opened gets the model of the steps, whenever that is, and no other after it.
    func giveFirstModel(to folder: String) {
        guard let first = firstSteps.model, !LooseChats.is(folder) else { return }
        firstSteps.model = nil
        save(firstSteps: FirstStepsRecord(at: firstSteps.again ? nil : firstSteps.at))
        guard !projects.contains(where: { $0.path != folder && !LooseChats.is($0.path) }), saved[folder] == nil, engine.kind == first.engine else { return }
        saved[folder] = first.id
        enqueue { [self] in try? await save { try $0.assign(folder, model: first.id, engine: first.engine) } }
    }

    /// While the first step is open: a harness that was installed is found, and those that are here say their versions. Only programs of
    /// this Mac are asked, never npm.
    func lookForFirstSteps() async {
        let place = steps
        if place.absent, place.engine.kind == .omlx {
            // Its launcher finds the harnesses. Without it the app's helper does, as for any other engine.
            let other = engines(.ollama, store), values = ChatEnvironment.make(setup.environment, version: setup.release)
            let found = await services.harnesses([setup.shell.path] + setup.shell.arguments(other.runner + ["launch", "list"]), values)
            if firstSteps.found != found { firstSteps.found = found }
        } else if firstSteps.awaited != nil || place.listed?.contains(where: \.usable) == false {
            await lookAgain()
        }
        if let id = firstSteps.awaited, firstStepsFound?.contains(where: { $0.id == id && $0.usable }) == true {
            firstSteps.awaited = nil
            // It was fetched to be used.
            steps.pickHarness(id)
        }
        for harness in stepHarnesses?.rows ?? [] where installedVersions[harness.id] == nil {
            guard firstStep == .model else { return }
            await checkVersion(of: harness, registry: false)
        }
    }
    func copyInstall(_ harness: Harness) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(harness.install, forType: .string)
        firstSteps.awaited = harness.id
    }

    // MARK: What may go online

    /// Settings' own switch: Block Internet in New Chats.
    func setFirstBlock(_ on: Bool) {
        var policy = network.policy
        policy.blockNewChats = on
        setNetworkPolicy(policy, saysNewChats: true)
    }

    // MARK: Keys

    /// A key in their window, or in the list of all models over it (`listed`). A panel of theirs has the arrows, Return and Escape. Else
    /// Return is the blue button's, and Escape closes nothing, nor does it beep.
    func stepsKey(_ event: NSEvent, focus: KeyFocus = .window, listed: Bool = false) -> Bool {
        guard focus != .composing else { return false }
        if listed { return browserKey(event, focus) }
        guard event.modifierFlags.intersection([.command, .option, .control]).isEmpty else { return false }
        return firstSteps.panels.open == nil ? event.keyCode == 53 : runsKey(event.keyCode, for: steps)
    }
    /// The keys of that list, as the main window's has them.
    private func browserKey(_ event: NSEvent, _ focus: KeyFocus) -> Bool {
        guard let browser = firstSteps.browser, unloadRequest == nil else { return false }
        let key = event.charactersIgnoringModifiers?.lowercased(), place = steps, held = event.isARepeat
        if event.modifierFlags.contains(.command) {
            if key == "w" { firstSteps.browser = nil } else if key == "f" { browser.searching = true } else { return false }
            return true
        }
        let ids = ModelBrowser.found(browser.search, in: place.catalog).filter { !$0.blocked }.map(\.id)
        switch event.keyCode {
        case 53:
            if held {} else if browser.search.isEmpty { firstSteps.browser = nil } else { (browser.search, browser.searching) = ("", false) }
        case 125, 126:
            guard !ids.isEmpty, focus != .control else { return false }
            browser.highlighted = ids[((ids.firstIndex(of: browser.highlighted) ?? 0) + (event.keyCode == 125 ? 1 : -1) + ids.count) % ids.count]
        case 36, 76:
            guard focus != .control else { return false }
            if !held, ids.contains(browser.highlighted) { takeFromBrowser(browser.highlighted) }
        default:
            guard !browser.searching, focus == .window, event.modifierFlags.intersection([.option, .control]).isEmpty else { return false }
            if key == "/" { browser.searching = true }
            else if key == "l", !held { place.asks { toggleLoaded(browser.highlighted, on: place.engine, for: place.tool) } }
            else { return false }
        }
        return true
    }
    func takeFromBrowser(_ id: String) {
        firstSteps.browser = nil
        steps.pickModel(id)
    }
}
