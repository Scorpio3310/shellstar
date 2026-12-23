import SwiftUI

// The model, with the engine it runs on and how hard it thinks, chosen in a panel under its button: on a project's page for
// the project's next chats, and in a chat for its next message.

/// What the panel lists, worked out apart from the views so that the checks can read it.
struct ModelChoices: Equatable {
    struct Tab: Equatable, Identifiable {
        var kind: EngineKind
        /// Whose models are listed.
        var on = false
        /// Whether it answers, as far as that is known.
        var state: Catalog.State?
        /// What the pointer reads: that it is not installed, or has no address.
        var help = ""
        var id: String { kind.rawValue }
    }
    struct Row: Equatable, Identifiable {
        var id: String
        /// What is known of it, in words: "512K · loaded · sees pictures, thinks, calls tools". Or why it can't be had.
        var line: String?
        var chosen = false
        /// Why it can't be chosen. Nil when it can.
        var refusal: String?
        var cloud = false
        /// How each of those is known, for the pointer that rests on it.
        var about = ""
    }
    var engines: [Tab]
    var rows: [Row]
    /// In the place of the models where there are none, and in a chat on another engine what choosing one does.
    var word: String?
    /// The chat runs on another engine than the one looked at: a model of this one starts it again there.
    var moves = false
    var efforts: [ChatEffort.Choice] = []
    /// Under the efforts: what another one costs.
    var cost: String?
    var ultracode: Bool?
    var splits = ""
    /// On a page, of an engine that is looked at: takes it with the model the project had last there, or without one where it lists
    /// none to choose.
    struct Take: Equatable {
        var title: String
        var model: String?
    }
    var take: Take?

    /// On a project's page: its engine, and every model of that, also those that its harness can't use, with the reason. `looked`:
    /// another engine, which the project has only once a model of it is chosen. `last`: the one it had there last.
    @MainActor init(_ state: PickerState, conversation: ChatSessionController?, looked: EngineKind? = nil, last: String? = nil) {
        let kind = looked ?? state.projectEngine, target = looked.map { state.engine($0) } ?? state.engine, moves = kind != state.projectEngine
        self.moves = moves
        let catalog = moves ? state.catalog(of: target, for: state.tool) : state.catalog, harness = state.harness, chosen = moves ? nil : state.chosen?.id
        engines = state.tabs(on: kind, of: target)
        rows = catalog.models.map { model in
            let small = ProjectWord.tooSmall(model, for: harness)
            let row = Self.row(model, conversation, in: catalog, chosen: model.id == chosen)
            guard model.blocked else { return small == nil ? row : Self.said(row, "\(model.context), \(harness.name) needs \(Catalog.size(harness.minimum ?? 0))") }
            return Self.said(row, small ?? model.reason, refusal: small ?? model.reason)
        }
        if rows.isEmpty {
            if !moves, !state.modelID.isEmpty { rows = [Row(id: state.modelID, line: "Chosen last. \(target.name) does not list it now", chosen: true, refusal: "\(target.name) does not list it now")] }
            word = state.engineTitle(kind) == "Custom Endpoint (No Address)" ? "It has no address yet. Engine Settings… takes one."
                : [.checking, .loading].contains(catalog.state) ? "Asking \(target.name)…" : !catalog.need.isEmpty ? catalog.need
                : moves && catalog.state != .ready && !catalog.message.isEmpty ? catalog.message : "\(target.name) lists no model"
        }
        if moves {
            let free = rows.filter { $0.refusal == nil }.map(\.id)
            if !free.isEmpty { word = Self.takes(target.name, state.path) }
            if let last, free.contains(last) { take = Take(title: "Use \(last)", model: last) }
            else if free.isEmpty, ![.checking, .loading].contains(catalog.state) { take = Take(title: "Use \(target.name)") }
            return
        }
        think(conversation, local: state.engine.local && state.chosen?.cloud != true)
    }

    /// In a chat: the models of its engine that it can have, or of the one looked at.
    @MainActor init(_ state: PickerState, chat: OpenChat, conversation: ChatSessionController, looked: EngineKind?) {
        let own = chat.engine ?? state.engine, target = looked.map { state.engine($0, under: chat) } ?? own
        let moves = target.identity != own.identity
        self.moves = moves
        engines = state.tabs(on: target.kind, of: target)
        let catalog = moves ? state.catalog(of: target, for: chat.tool) : state.catalog(of: chat), current = conversation.model
        let refusal = moves ? state.moveRefusal(chat, to: target) : nil
        rows = ChatModelMenu.models(catalog, fenced: state.network.switches(of: chat.id).blocked).map { model in
            var row = Self.row(model, conversation, in: catalog, chosen: !moves && model.id == current)
            row.refusal = refusal
            return row
        }
        if moves {
            let name = state.harness(conversation.harness).name
            word = refusal ?? (rows.isEmpty ? catalog.state == .checking ? "Asking \(target.name)…" : catalog.state == .ready ? "\(target.name) lists no model for \(name)" : catalog.message
                               : "A model from here starts \(name) again on \(target.name). The conversation goes on.")
        } else if let none = ChatModelMenu.unlisted(state, chat, ChatModelMenu.models(state, chat)) {
            if !current.isEmpty { rows = [Row(id: current, chosen: true)] }
            word = none
        }
        // How hard the chat's own model thinks says nothing of another engine's.
        if !moves { think(conversation, local: own.local && catalog.models.first { $0.id == current }?.cloud != true) }
    }

    /// What a model does that is chosen while another engine is looked at on a page.
    static func takes(_ engine: String, _ folder: String) -> String {
        "Once you choose a model here, new chats" + (LooseChats.is(folder) ? "" : " in " + Project(path: folder).name) + " run on \(engine)."
    }

    @MainActor private mutating func think(_ conversation: ChatSessionController?, local: Bool) {
        guard let conversation else { return }
        efforts = conversation.capabilities.effort ? conversation.effortChoices : []
        cost = efforts.count == 1 ? "The others are here once \(Harness.named(conversation.harness).name) runs" : ChatEffort.again(turns: conversation.turns.count, local: local)
        ultracode = conversation.ultracode
        splits = ChatEffort.splits(here: local)
    }
    @MainActor private static func row(_ model: Model, _ conversation: ChatSessionController?, in catalog: Catalog, chosen: Bool) -> Row {
        Row(id: model.id, line: ChatModelMenu.line(model, conversation, in: catalog), chosen: chosen, cloud: model.cloud,
            about: ModelProfile.of(model.id, in: catalog).badges.map(\.help).joined(separator: "\n"))
    }
    private static func said(_ row: Row, _ line: String, refusal: String? = nil) -> Row {
        var row = row
        (row.line, row.refusal) = (line, refusal)
        return row
    }

    /// Where the arrow keys go: up and down from the engines through the models to the efforts and Ultracode, and sideways among
    /// the engines and the efforts. Without a place yet it is the model that is chosen.
    func moved(_ spot: ChoiceSpot?, down: Int = 0, across: Int = 0) -> ChoiceSpot? {
        let models = rows.filter { $0.refusal == nil }.map { ChoiceSpot(area: .model, id: $0.id) }
        let tab = engines.first(where: \.on).map { ChoiceSpot(area: .engine, id: $0.id) }
        let effort = efforts.first(where: \.on).map { ChoiceSpot(area: .effort, id: $0.id ?? "") }
        guard let spot else { return rows.first { $0.chosen && $0.refusal == nil }.map { ChoiceSpot(area: .model, id: $0.id) } ?? models.first ?? tab }
        func beside(_ ids: [String]) -> ChoiceSpot {
            guard let at = ids.firstIndex(of: spot.id) else { return spot }
            return ChoiceSpot(area: spot.area, id: ids[min(max(at + across, 0), ids.count - 1)])
        }
        if across != 0 {
            return switch spot.area {
            case .engine: beside(engines.map(\.id))
            case .effort: beside(efforts.map { $0.id ?? "" })
            default: spot
            }
        }
        // The engines are one step, and so are the efforts.
        let column: [ChoiceSpot] = [tab].compactMap { $0 } + models + [effort].compactMap { $0 } + (ultracode == nil ? [] : [ChoiceSpot(area: .ultracode)])
        guard let at = column.firstIndex(where: { $0.area == spot.area && ([.engine, .effort].contains(spot.area) || $0.id == spot.id) }) else { return moved(nil) }
        return column[min(max(at + down, 0), column.count - 1)]
    }
}

struct ModelPanel: View {
    let state: PickerState
    /// Nil on a project's page: what is chosen is the project's.
    let chat: OpenChat?
    let conversation: ChatSessionController?
    let panels: ChoicePanels
    static let width: CGFloat = 460, tallest: CGFloat = 286

    private var target: any Engine { panels.looked.map { state.engine($0, under: chat) } ?? chat?.engine ?? state.engine }

    var body: some View {
        let choices = chat.flatMap { chat in conversation.map { ModelChoices(state, chat: chat, conversation: $0, looked: panels.looked) } } ?? ModelChoices(state, conversation: conversation, looked: panels.looked, last: panels.last)
        VStack(alignment: .leading, spacing: 0) {
            engines(choices)
            ChoiceLook.line
            models(choices)
            if !choices.efforts.isEmpty || choices.ultracode != nil {
                ChoiceLook.line
                thinking(choices)
            }
            ChoiceLook.line
            foot(choices)
        }
        .font(.system(size: 13))
        .frame(width: Self.width)
        .task { await state.lookAtEngines() }
        // The list of an engine that is only looked at is kept while it is.
        .task(id: panels.looked) {
            guard panels.looked != nil else { return }
            await state.keepList(of: target, for: tool)
        }
    }

    private var tool: String { chat?.tool ?? state.tool }

    private func engines(_ choices: ModelChoices) -> some View {
        let facts = choices.moves ? state.facts(looking: target, for: tool) : chat.map { ChatHeader.Facts(state, of: $0) } ?? ChatHeader.Facts(state)
        return HStack(spacing: 2) {
            ForEach(choices.engines) { tab in
                ChoiceTab(title: tab.kind.name, on: tab.on, dot: Self.dot(tab.state), marked: panels.spot == .init(area: .engine, id: tab.id)) { state.choose(engine: tab.kind, chat, panels) }
                    .help(tab.help)
            }
            Spacer(minLength: 6)
            switch facts.engine {
            case .running: Text("Running").foregroundStyle(ChatInk.secondary)
            case .waiting: ProgressView().controlSize(.mini)
            case .trouble, .unknown:
                Text(facts.action == .start ? "Stopped" : facts.short == facts.name ? facts.status : facts.short).foregroundStyle(ChatInk.warning).help(facts.help)
                if facts.action == .start { Button("Start") { if chat == nil, !choices.moves { state.startServer() } else { state.start(target) } }.controlSize(.small) }
                else if facts.action == .reload {
                    Button("Reload") { if choices.moves { state.listNow(target, for: tool) } else if let chat { state.reload(of: chat) } else { state.perform(.reload) } }.controlSize(.small)
                }
            }
        }
        .font(.system(size: 12.5)).lineLimit(1).padding(.leading, 8).padding(.trailing, 14).frame(height: 44)
        .accessibilityElement(children: .contain).accessibilityLabel("Engine")
    }
    /// Green for one that answers, orange for one that doesn't, and none while nothing is known.
    static func dot(_ state: Catalog.State?) -> Color? {
        switch state {
        case nil, .checking, .loading: nil
        case .ready, .empty: .green
        default: .orange
        }
    }

    private func models(_ choices: ModelChoices) -> some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    if choices.moves, let word = choices.word { said(word).padding(.bottom, 4) }
                    ForEach(choices.rows) { row in
                        ChoiceRow(name: row.id, line: row.line, chosen: row.chosen, grey: row.refusal != nil, off: row.refusal != nil, cloud: row.cloud,
                                  marked: panels.spot == .init(area: .model, id: row.id)) { state.choose(model: row, chat, conversation, panels) }
                            .help(row.refusal ?? (row.about.isEmpty ? row.id : row.id + "\n" + row.about))
                            .id(row.id)
                    }
                    if !choices.moves, let word = choices.word { said(word) }
                }
                .padding(8)
            }
            .scrollBounceBehavior(.basedOnSize)
            .frame(maxHeight: Self.tallest).fixedSize(horizontal: false, vertical: true)
            .onChange(of: panels.spot) { _, now in if let now, now.area == .model { proxy.scrollTo(now.id) } }
            .onAppear { if let chosen = choices.rows.first(where: \.chosen) { proxy.scrollTo(chosen.id, anchor: .center) } }
        }
        .accessibilityElement(children: .contain).accessibilityLabel("Models")
    }
    private func said(_ word: String) -> some View {
        Text(word).font(.system(size: 12)).foregroundStyle(ChatInk.secondary).fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, 8).padding(.vertical, 4)
    }

    @ViewBuilder private func thinking(_ choices: ModelChoices) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            if !choices.efforts.isEmpty {
                ChoiceLook.heading("Effort")
                ChoiceFlow {
                    ForEach(choices.efforts) { effort in
                        ChoiceTab(title: effort.title, on: effort.on, marked: panels.spot == .init(area: .effort, id: effort.id ?? "")) { state.choose(effort: effort.id, conversation) }
                    }
                }
                if let cost = choices.cost { Text(cost).font(.system(size: 11)).foregroundStyle(ChatInk.secondary).padding(.horizontal, 8).padding(.top, 4) }
            }
            // A switch and no level: it is on at any of them. Not there for a harness that doesn't have it.
            if let on = choices.ultracode {
                Toggle(isOn: Binding { on } set: { state.choose(ultracode: $0, conversation) }) {
                    VStack(alignment: .leading, spacing: 1) {
                        Text(ChatEffort.ultracode)
                        Text(choices.splits).font(.system(size: 11)).foregroundStyle(ChatInk.secondary)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .toggleStyle(.switch).controlSize(.mini).padding(.horizontal, 8).padding(.vertical, 4)
                .overlay { if panels.spot?.area == .ultracode { RoundedRectangle(cornerRadius: ChatRadius.row, style: .continuous).strokeBorder(Color.accentColor, lineWidth: 1.5) } }
                .padding(.top, choices.efforts.isEmpty ? 0 : 6)
            }
        }
        .padding(8)
    }

    /// The chosen model's memory with Load or Unload, and under it where more is to be had. A chat on another engine than the
    /// window's has no memory to say: the window knows only its own.
    private func foot(_ choices: ModelChoices) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            if let take = choices.take {
                HStack(spacing: 8) {
                    if take.model != nil { Text("Used here last").foregroundStyle(ChatInk.secondary) }
                    Spacer(minLength: 6)
                    Button(take.title) { state.take(take, panels) }.controlSize(.small).lineLimit(1).truncationMode(.middle)
                }
            }
            if let model = chat == nil ? state.chosen : chat.flatMap({ state.otherEngine(of: $0) == nil ? state.catalog.model(conversation?.model ?? $0.model) : nil }), panels.looked == nil {
                HStack(spacing: 8) {
                    Text(state.loading(model) ? "Loading…" : state.unloading(model) ? "Unloading…" : ([model.cloud || NetEngine.elsewhere(state.engine) != nil ? "What you write leaves this Mac" : model.availability]
                         + (model.cloud || !model.loaded ? [] : [state.catalog.memory(model), model.slowness])).filter { !$0.isEmpty }.joined(separator: ", "))
                        .foregroundStyle(ChatInk.secondary).lineLimit(1).help(ModelStatus.help(state, model))
                    Spacer(minLength: 6)
                    if state.loadable(model), !model.cloud, !state.loading(model), !state.unloading(model) {
                        Button(model.loaded ? "Unload" : "Load") { state.toggleLoaded(model.id) }
                            .controlSize(.small).disabled(!state.canChange(model)).help(state.hint(model))
                    }
                }
            }
            HStack(spacing: 14) {
                // Both are of the project's own engine, and not of one that is looked at.
                if chat == nil, !choices.moves {
                    link("Browse Models…") { state.show(.models) }
                    // The Harness Benchmark, set up for this project's model or harness.
                    if let question = state.harnessesQuestion {
                        Menu("Compare") {
                            Button("Harnesses on \(question.models[0])…") { panels.open = nil; state.compareHarnesses() }
                            if state.modelsQuestion != nil { Button("Models for \(state.harness.name)…") { panels.open = nil; state.compareModels() } }
                        }
                        .menuStyle(.button).buttonStyle(.plain).fixedSize().foregroundStyle(ChatInk.secondary)
                        .help("Gives them the same tasks in the Harness Benchmark")
                    }
                }
                link("Engine Settings…") { state.openSettings(pane: .engine) }
            }
        }
        .font(.system(size: 12)).padding(.horizontal, 16).padding(.vertical, 10).frame(maxWidth: .infinity, alignment: .leading)
    }
    /// The panel goes before something else opens over the window: a sheet can't hang on a popover that closes.
    private func link(_ title: String, _ act: @escaping () -> Void) -> some View {
        Button(title) { panels.open = nil; act() }.buttonStyle(.plain).foregroundStyle(ChatInk.secondary)
    }
}

extension PickerState {
    // MARK: Engines, for the panel

    /// How an engine is that is only looked at: as its list came back.
    func facts(looking target: any Engine, for tool: String) -> ChatHeader.Facts {
        if target.identity == engine.identity { return ChatHeader.Facts(self) }
        let found = catalog(of: target, for: tool).state, starting = startingElsewhere.contains(target.identity), catalog = Catalog(state: found, engine: target.name)
        return ChatHeader.Facts(harness: harness(tool).name, model: "", engine: target.name, startable: target.has(.start), catalog: catalog, starting: starting,
                                unresponsive: false, absent: found == .offline && !present(target), status: starting ? "Starting…" : catalog.message)
    }

    /// The engines at the panel's top. `kind`: the one whose models are listed, `shown`.
    func tabs(on kind: EngineKind, of shown: any Engine) -> [ModelChoices.Tab] {
        EngineKind.allCases.map { each in
            let title = engineTitle(each)
            let known = each == engine.kind ? catalog.state : each == shown.kind ? lists[shown.identity]?.state ?? engineLooks[each] : engineLooks[each]
            return .init(kind: each, on: each == kind, state: title == each.name ? known : nil, help: title == each.name ? "The models of \(each.name)" : title)
        }
    }
    /// The engine of this kind for a chat or the page: the chat's own, the window's, or as the settings have it.
    func engine(_ kind: EngineKind, under chat: OpenChat? = nil) -> any Engine {
        if let own = chat?.engine, own.kind == kind { return own }
        return engine.kind == kind ? engine : engines(kind, store)
    }
    /// What any engine lists for a harness: the window's own, or what the engine said last.
    func catalog(of target: any Engine, for tool: String) -> Catalog {
        if target.identity == engine.identity { return catalog.adapted(to: tool) }
        return lists[target.identity]?.adapted(to: tool) ?? Catalog(state: .checking, engine: target.name)
    }
    /// Keeps the list of an engine that is looked at, as often as that of a chat's.
    func keepList(of target: any Engine, for tool: String) async {
        while !Task.isCancelled, target.identity != engine.identity {
            if attended { await list(target, for: tool) }
            try? await Task.sleep(for: .seconds(startingElsewhere.contains(target.identity) ? 1 : ChatWatch.every))
        }
    }
    func listNow(_ target: any Engine, for tool: String) {
        if target.identity == engine.identity { perform(.reload) } else { Task { await list(target, for: tool) } }
    }

    /// Why a chat can't go on on another engine now. Nil when it can.
    func moveRefusal(_ chat: OpenChat, to target: any Engine) -> String? {
        guard let conversation = chat.conversation else { return "Only a chat in the Chat view can change its engine." }
        let harness = harness(chat.tool)
        if target.identity == engine.identity, !harness.unavailable.isEmpty { return harness.unavailable }
        // oMLX's own launcher starts those it has an integration for.
        if target.identity != engine.identity, !(target.kind == .omlx && Harness.named(chat.tool).integrated), let why = EngineRun.refusal(chat.tool, on: target) { return why }
        if conversation.busy { return "\(harness.name) is at work. Wait for the turn to end, or stop it, to go on on \(target.name)." }
        return nil
    }

    // MARK: What a click or a key in the panel does

    func choose(engine kind: EngineKind, _ chat: OpenChat?, _ panels: ChoicePanels) {
        // A look alone: a chat goes on there with a model of it, and so does a project.
        panels.looked = kind == (chat.map { ($0.engine ?? engine).kind } ?? projectEngine) ? nil : kind
        panels.last = chat == nil && panels.looked != nil ? last(on: kind) : nil
    }
    /// On a page: the engine that is looked at becomes the project's.
    func take(_ take: ModelChoices.Take, _ panels: ChoicePanels) {
        guard let kind = panels.looked else { return }
        (panels.looked, panels.last) = (nil, nil)
        self.take(kind, model: take.model)
    }
    /// A model that is chosen already closes the panel.
    func choose(model row: ModelChoices.Row, _ chat: OpenChat?, _ conversation: ChatSessionController?, _ panels: ChoicePanels) {
        guard row.refusal == nil else { return }
        guard !row.chosen else { panels.open = nil; return }
        guard let chat, let conversation else {
            if panels.looked == nil { pickModel(row.id) } else { take(.init(title: "", model: row.id), panels) }
            return
        }
        guard let looked = panels.looked else { Task { await conversation.asked { try await conversation.setModel(row.id) } }; return }
        let target = engine(looked, under: chat)
        panels.looked = nil
        Task { if let problem = await move(chat, to: row.id, on: target) { conversation.refuse(problem) } }
    }
    func choose(effort: String?, _ conversation: ChatSessionController?) {
        guard let conversation else { return }
        Task { await conversation.asked { try await conversation.setEffort(effort) } }
    }
    func choose(ultracode on: Bool, _ conversation: ChatSessionController?) {
        guard let conversation else { return }
        Task { await conversation.asked { try await conversation.setUltracode(on) } }
    }

    // MARK: Keys

    /// The panels of the field on screen while one of them is open: the shown chat's, or the page's.
    var openPanels: ChoicePanels? {
        guard screen == .projects else { return nil }
        let panels = terminals.shown.map { $0.conversation?.panels } ?? drafts.panels
        return panels?.open == nil ? nil : panels
    }
    /// A key while a panel is open, wherever the keyboard is: its popover is not the window that has it. The arrows go
    /// through it. Return chooses, and closes it on what is chosen already; Escape closes it. False for a key that is not
    /// the panel's.
    func runsKey(_ code: UInt16) -> Bool {
        guard let panels = openPanels, let open = panels.open else { return false }
        if code == 53 { panels.open = nil; return true }
        guard [36, 76, 123, 124, 125, 126].contains(code) else { return false }
        let down = code == 125 ? 1 : code == 126 ? -1 : 0, across = code == 124 ? 1 : code == 123 ? -1 : 0, enter = code == 36 || code == 76
        if open == .harness {
            let choices = HarnessChoices(self)
            guard enter else { if down != 0 { panels.spot = choices.moved(panels.spot, down: down, open: panels.more) }; return true }
            if panels.spot?.area == .more { panels.more.toggle() }
            else if let row = panels.spot.flatMap({ choices.row($0.id) }), !row.chosen { pick(harness: row.id) } else { panels.open = nil }
            return true
        }
        let chat = terminals.shown, conversation = chat?.conversation ?? (chat == nil ? draft?.conversation : nil)
        let choices = chat.flatMap { chat in conversation.map { ModelChoices(self, chat: chat, conversation: $0, looked: panels.looked) } } ?? ModelChoices(self, conversation: conversation, looked: panels.looked, last: panels.last)
        guard enter else { panels.spot = choices.moved(panels.spot, down: down, across: across); return true }
        switch panels.spot?.area {
        case .engine:
            guard let tab = choices.engines.first(where: { $0.id == panels.spot?.id }), !tab.on else {
                // Once more on one that is looked at: with what the project had there last.
                if let take = choices.take { self.take(take, panels) } else { panels.open = nil }
                break
            }
            choose(engine: tab.kind, chat, panels)
        case .model:
            guard let row = choices.rows.first(where: { $0.id == panels.spot?.id }) else { panels.open = nil; break }
            choose(model: row, chat, conversation, panels)
        case .effort:
            guard let effort = choices.efforts.first(where: { ($0.id ?? "") == panels.spot?.id }), !effort.on else { panels.open = nil; break }
            choose(effort: effort.id, conversation)
        case .ultracode: if let on = choices.ultracode { choose(ultracode: !on, conversation) }
        default: panels.open = nil
        }
        return true
    }
}
