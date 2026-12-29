import AppKit
import SwiftUI

// How the window goes into the First Steps, through them and out of them (see FirstSteps.swift). They stand over the page of the chats
// without a project: what is chosen in them is chosen there, by the same ways, and is that of new projects too.

extension PickerState {
    /// The step the window shows. Whatever opens a folder, a chat or a task meanwhile, from the Finder, a notification or a key, has
    /// the window at once: the steps are never over something else, nor does anything act behind them.
    var firstStep: FirstStep? {
        firstSteps.open && LooseChats.is(path) && terminals.shownID == nil && laterTask == nil ? firstSteps.at : nil
    }
    /// The step that the card in the sidebar offers to go on with. Nil after a repeat, and once they are through or put away.
    var firstStepsCard: FirstStep? { firstStep == nil && !firstSteps.again ? firstSteps.at.map { firstStepsFlow.contains($0) ? $0 : after($0) } : nil }
    /// Whether they can be opened now. A sheet or a question in the window is answered first.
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
    var firstPlace: ChatSurface { ChatSurface.begins(tool) ? newChats : .terminal }
    /// Why the chats that were chosen can't be kept off the internet. Nil where they can.
    enum FirstOutside: Equatable { case harness(String), model(String, host: String) }
    var firstOutside: FirstOutside? {
        // Where the model runs weighs more than what its harness can do: that is where one's words go.
        if let model = chosen, let host = model.remote { return .model(model.id, host: host) }
        if let host = NetEngine.elsewhere(engine) { return .model(chosen?.id ?? engine.name, host: host) }
        return NetworkBlock.unheld[tool] != nil ? .harness(harness.name) : nil
    }
    /// What Claude Code's own settings do that sends its chats to another server, in two sentences. Nil where they don't.
    var firstElsewhere: String? {
        guard tool == Harness.standard else { return nil }
        return claudeOverrides.first(where: \.leaves).map { $0.line + ". " + $0.effect(engine.name) }
    }

    // MARK: Into them

    /// Before the window reads anything: somebody new sees the first step, and who left them half way has the card.
    func beginFirstSteps() {
        let record = store.firstSteps
        firstSteps.model = record?.model
        guard FirstStepsDesk.wanted else { return }
        if let record { return firstSteps.at = record.at }
        guard store.isNew else { return }
        firstSteps.clear()
        path = LooseChats.folder
        (firstSteps.at, firstSteps.open, firstSteps.again) = (.model, true, false)
        // Written as they open: after a crash there is the card, and never all of it again.
        markFirstSteps()
    }
    /// Help › First Steps…: where they were left, else from the first on.
    func openFirstSteps() { firstStepsCard == nil ? repeatFirstSteps() : resumeFirstSteps() }
    /// Go On, in the card.
    func resumeFirstSteps() {
        guard opensFirstSteps, let step = firstStepsCard else { return }
        clearForFirstSteps()
        // What new projects have was perhaps set in Settings since. Only what is changed here from now on is theirs.
        firstSteps.basis = FirstStepsDesk.Basis(engine: projectEngine, harness: tool)
        (firstSteps.at, firstSteps.open) = (step, true)
        // What was there may have come or gone meanwhile.
        Task { await survey() }
    }
    /// Show Again… in Settings › General › First Steps: from the first on, with what is set now.
    func repeatFirstSteps() {
        guard opensFirstSteps, firstStep == nil else { return }
        let from = (path, terminals.shownID)
        if firstSteps.at != nil { save(firstSteps: FirstStepsRecord(at: nil, model: firstSteps.model)) }
        clearForFirstSteps()
        firstSteps.clear()
        firstSteps.from = from
        firstSteps.basis = FirstStepsDesk.Basis(engine: projectEngine, harness: tool)
        (firstSteps.at, firstSteps.open, firstSteps.again) = (.model, true, true)
        Task { await survey() }
    }
    private func clearForFirstSteps() {
        search = ""
        searching = false
        laterShown = nil
        terminals.show(nil)
        path = LooseChats.folder
    }

    // MARK: Through them

    func nextFirstStep() {
        guard let step = firstStep, step != .begin else { return }
        keepFirstSteps()
        firstSteps.at = after(step)
        markFirstSteps()
    }
    func previousFirstStep() {
        guard let step = firstStep, let before = before(step) else { return }
        keepFirstSteps()
        firstSteps.at = before
        markFirstSteps()
    }

    // MARK: Out of them

    /// Later, or Close after a repeat. What was chosen holds.
    func leaveFirstSteps() {
        guard firstSteps.open else { return }
        keepFirstSteps()
        let (again, from) = (firstSteps.again, firstSteps.from)
        (firstSteps.open, firstSteps.from, drafts.panels.open) = (false, nil, nil)
        guard again else { return markFirstSteps() }
        (firstSteps.at, firstSteps.again) = (nil, false)
        // Back to where one was, unless something else has the window already.
        guard LooseChats.is(path), terminals.shownID == nil, let from else { return }
        if let chat = terminals.chats.first(where: { $0.id == from.chat }) { show(chat, focus: true) } else { path = from.path }
    }
    /// Something was opened over them: a folder, a chat, a task. It is as Later, but for the folder that the last step asked for.
    func firstStepsGiveWay() {
        guard firstSteps.open else { return }
        firstSteps.ending ? endFirstSteps() : leaveFirstSteps()
    }
    /// Start Chatting.
    func chatFromFirstSteps() {
        guard firstStep != nil else { return }
        endFirstSteps()
        chatWithoutProject()
    }
    /// Open Folder…: the usual panel. Cancelled, or with a folder that can't be opened, one is still here.
    func folderFromFirstSteps() {
        guard firstStep != nil else { return }
        firstSteps.ending = true
        firstSteps.ask(self)
        if firstSteps.open { firstSteps.ending = false }
    }
    private func endFirstSteps() {
        keepFirstSteps()
        (firstSteps.at, firstSteps.open, firstSteps.again, firstSteps.ending, firstSteps.from, drafts.panels.open) = (nil, false, false, false, nil, nil)
        markFirstSteps()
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
        let rows = FirstStepsLists.harnesses(here.filter(\.usable), first: firstSteps.topHarness ?? tool).prefix(FirstStepsLists.most)
        return (Array(rows), max(0, harnesses.count - rows.count))
    }
    /// The harnesses the engine finds, or without an engine those that the app finds itself.
    var firstStepsFound: [Harness]? { listed ?? (absent ? firstSteps.found : nil) }
    var stepModels: (rows: [Model], more: Int) {
        let known = firstSteps.order[engine.kind] ?? []
        let all = FirstStepsLists.models(catalog, first: firstSteps.topModel[engine.kind] ?? chosen?.id, known: known)
        // What stood there keeps its place also while it is away for a moment.
        firstSteps.order[engine.kind] = known + all.map(\.id).filter { !known.contains($0) }
        let rows = all.prefix(FirstStepsLists.most)
        return (Array(rows), all.count - rows.count)
    }
    /// One that is here and takes a model of this Mac's, where the chosen one takes none.
    var firstOther: Harness? {
        let limits = catalog.models.filter { !$0.cloud && catalog.fits($0) }.map { $0.limit ?? .max }
        guard catalog.state == .ready, let limit = limits.max() else { return nil }
        return (listed ?? []).first { $0.usable && $0.id != tool && limit >= ($0.minimum ?? 0) }
    }

    /// Chooses what the person has not: the harness of new projects, and the model that the app would take. With each answer of the
    /// engine, and never after a repeat, which changes nothing by itself.
    func settleFirstSteps() {
        guard let step = firstStep else { return }
        let folder = path
        if firstSteps.topHarness == nil, uses[folder] != nil || firstStepsFound != nil { firstSteps.topHarness = tool }
        if !firstSteps.again, uses[folder] == nil, firstStepsFound?.contains(where: { $0.id == tool && $0.usable }) == true {
            let tool = tool
            uses[folder] = tool
            enqueue { [self] in try? await save { try $0.assign(folder, harness: tool) } }
        }
        // The engine can't serve the chosen one, as a server that speaks only the way of OpenCode and Pi can't Claude Code: one that it can.
        if !firstSteps.again, step == .model, let found = firstStepsFound, !found.contains(where: { $0.id == tool && $0.usable }), let other = found.first(where: \.usable) {
            firstSteps.topHarness = other.id
            return pickHarness(other.id)
        }
        guard catalog.state == .ready else { return }
        if let id = saved[folder], catalog.model(id) == nil, step == .model { firstSteps.gone = id }
        if !firstSteps.again, chosen.map({ $0.blocked || saved[folder] == nil && !catalog.fits($0) }) ?? true, let own = FirstStepsLists.own(catalog) {
            if firstSteps.topModel[engine.kind] == nil || chosen == nil { firstSteps.topModel[engine.kind] = own.id }
            return pickModel(own.id)
        }
        if firstSteps.topModel[engine.kind] == nil { firstSteps.topModel[engine.kind] = chosen?.id }
    }
    /// After a choice in the app's own panel: what is not among the rows comes before them.
    func bringFirst() {
        if let rows = stepHarnesses?.rows, !rows.contains(where: { $0.id == tool }) { firstSteps.topHarness = tool }
        if let chosen, !stepModels.rows.contains(where: { $0.id == chosen.id }) { firstSteps.topModel[engine.kind] = chosen.id }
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
        // The chats without a project may have an engine of their own.
        if engineChoices[path] != nil { pickEngine(kind) }
        setDefaultEngine(kind)
    }

    /// What was chosen on the first step is that of new projects too, and the model is the first folder's. After a repeat only what the
    /// person changed there.
    func keepFirstSteps() {
        guard LooseChats.is(path) else { return }
        let kind = projectEngine, tool = tool, basis = firstSteps.basis
        // One that is changed back is a change too.
        if basis?.engine != kind { setDefaultEngine(kind); firstSteps.basis?.engine = kind }
        if basis?.harness != tool, firstStepsFound?.contains(where: { $0.id == tool && $0.usable }) == true { setDefaultHarness(tool); firstSteps.basis?.harness = tool }
        guard !firstSteps.again, catalog.state == .ready, let chosen, !chosen.blocked else { return }
        firstSteps.model = FirstStepsRecord.Model(engine: engine.kind, id: chosen.id)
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
        if absent, engine.kind == .omlx {
            // Its launcher finds the harnesses. Without it the app's helper does, as for any other engine.
            let other = engines(.ollama, store), values = ChatEnvironment.make(setup.environment, version: setup.release)
            let found = await services.harnesses([setup.shell.path] + setup.shell.arguments(other.runner + ["launch", "list"]), values)
            if firstSteps.found != found { firstSteps.found = found }
        } else if firstSteps.awaited != nil || listed?.contains(where: \.usable) == false {
            await survey()
        }
        if let id = firstSteps.awaited, firstStepsFound?.contains(where: { $0.id == id && $0.usable }) == true {
            firstSteps.awaited = nil
            // It was fetched to be used.
            pickHarness(id)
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

    /// The commands of the menus that work while a step is open: each shows something else, which has the window then, or is not about
    /// what the window shows. The others are off.
    static let besideFirstSteps: Set<Command> = [.openFolder, .looseChat, .goTo, .nextChat, .previousChat, .nextNeeding, .settings, .reload, .close,
                                                 .biggerText, .smallerText, .defaultText]
}
