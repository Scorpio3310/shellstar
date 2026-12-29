import SwiftUI

// The model, chosen in a panel under its button: on a project's page for the project's next chats, and in a chat for its next
// message. It is one list: what is in memory now, on whichever engine, and then the other models of each engine under its name.
// A click on a row chooses the model, with its engine, and closes the panel. Load and Unload are in the rows, for any model that
// its engine loads on request, and leave it open.

/// What the panel lists, worked out apart from the views so that the checks can read it.
struct ModelChoices: Equatable {
    struct Row: Equatable, Identifiable {
        var kind: EngineKind
        var model: String
        /// What is known of it, in words: "512K · sees pictures, thinks, calls tools". Or why it can't be had.
        var line: String?
        /// Takes the place of the line while the row is pointed at or chosen: what a load of it costs.
        var tight: String?
        var chosen = false
        /// Why it can't be chosen. Nil when it can.
        var refusal: String?
        var cloud = false
        /// How each of those is known, for the pointer that rests on it.
        var about = ""
        /// "29 GB": what it takes, or needs.
        var size = ""
        /// Load, or Unload.
        var memory: Memory?
        /// It loads, or goes.
        var busy: Busy?
        /// Splash has it, and can delete it.
        var deletes = false
        /// The context windows that Splash can be told to give it, and the one that was chosen.
        var contexts: [Int] = [], context: Int?
        /// Two engines may have a model of the same name.
        var id: String { kind.rawValue + " " + model }
    }
    struct Memory: Equatable {
        var unloads: Bool
        /// It has to wait: the engine loads another.
        var off = false
        var help = ""
        var title: String { unloads ? "Unload" : "Load" }
    }
    enum Busy: Equatable { case loading(ModelWord.Loads), unloading }

    /// What is in memory now, on every engine that says so.
    struct Held: Equatable {
        var rows: [Row]
        /// "53 of 75 GB": oMLX's models of the limit it has for them, and what another engine's take apart from that.
        var said = ""
        /// Each loaded model's part of oMLX's limit, and that of one that is loading. None without a limit.
        var parts: [Double] = []
        var coming: Double?
        var bar = false
    }
    var held: Held?

    /// The button of an engine that isn't just there.
    enum Act: Equatable {
        case start, reload, allow, setUp, ask
        var title: String {
            switch self {
            case .start: "Start"
            case .reload: "Reload"
            case .allow: "Allow…"
            case .setUp: "Set Up…"
            case .ask: "Show Models"
            }
        }
    }
    /// An engine, with its models that are not in memory.
    struct Part: Equatable, Identifiable {
        var kind: EngineKind
        var rows: [Row] = []
        /// How it is, where that is more than that it runs: "stopped", "no address yet".
        var state = ""
        var busy = false
        var act: Act?
        var help = ""
        /// Under its name: what choosing one of its models does, or why there is none.
        var word: String?
        /// On a page, of an engine that lists no model to choose: it can be the project's all the same.
        var takes = false
        /// Splash: models can be got here, and those that are on their way.
        var gets = false
        var coming: [Coming] = []
        struct Coming: Equatable { var model: String, words: String, runs: Bool }
        /// The place of that button, for the arrow keys.
        var getsID: String { id + " get" }
        /// More than its own line: models, or a word under it.
        var full: Bool { !rows.isEmpty || word != nil || gets }
        var id: String { kind.rawValue }
    }
    var parts: [Part] = []
    /// What is searched for, and nothing has it in its name.
    var missed: String?

    /// On a project's page or in the First Steps (`place`), or in a chat with its conversation. `last`: the model the project had last on
    /// each engine.
    @MainActor init(_ state: PickerState, chat: OpenChat? = nil, conversation: ChatSessionController?, place: ChoicePlace? = nil, find: String = "", asked: Set<EngineKind> = [], last: [EngineKind: String] = [:]) {
        let place = place ?? state.page, own = chat?.engine ?? place.engine, tool = chat?.tool ?? place.tool, harness = chat == nil ? place.harness : state.harness(tool)
        let current = chat == nil ? place.chosen?.id ?? place.modelID : conversation?.model ?? chat?.model ?? ""
        let words = find.split(whereSeparator: \.isWhitespace).map(String.init)
        func hit(_ row: Row) -> Bool { words.allSatisfy { row.model.localizedCaseInsensitiveContains($0) } }
        // The engine, which no block of the chat's holds back, would send a cloud model's prompts out.
        let fenced = chat.map { state.network.switches(of: $0.id).blocked } ?? false
        var loaded: [Row] = [], figures: [(kind: EngineKind, said: String)] = [], keeps = false, bar: Held?, any = false
        for kind in EngineKind.allCases {
            let target = state.engine(kind, under: chat), moves = target.identity != own.identity
            var part = Part(kind: kind)
            guard state.describe(&part, target, own: !moves, chat: chat, tool: tool, asked: asked.contains(kind)) else {
                // An endpoint without an address has nothing to ask, and its button leads to where one is set.
                part.takes = moves && chat == nil && (kind != .endpoint || state.endpoint?.address != nil)
                if words.isEmpty { parts.append(part) }
                continue
            }
            let catalog = !moves && chat != nil ? state.catalog(of: chat!) : state.catalog(of: target, for: tool)
            let refusal = moves ? chat.flatMap { state.moveRefusal($0, to: target) } : nil
            let starts = moves && chat != nil ? refusal ?? "A model from here starts \(harness.name) again on \(target.name). The conversation goes on." : nil
            let rows = catalog.models.filter { !($0.cloud && fenced) }.map { model in
                var row = Self.row(model, on: target, in: catalog, for: harness, state, moves ? nil : conversation, last: moves && last[kind] == model.id)
                row.chosen = !moves && model.id == current
                if row.refusal == nil { row.refusal = refusal }
                if kind == .splash, let known = SplashShelf.model(model.id, state.splashDesk.site) {
                    row.deletes = state.splashDesk.knows && known.folder == nil && !state.splashDesk.going.contains(model.id)
                    if !model.blocked || !model.estimated { (row.contexts, row.context) = (known.contexts, known.context) }
                }
                if moves, row.refusal == nil { row.about += "\n" + (starts ?? Self.takes(target.name, place.folder)) }
                return row
            }
            /// In memory, and not where an engine says nothing of that: a model that is served is there while its server runs.
            func holds(_ row: Row) -> Bool {
                guard let model = catalog.model(row.model), !model.cloud, !model.served, target.has(.loadUnload) else { return false }
                return model.loaded || row.busy != nil
            }
            for var row in rows where holds(row) {
                row.line = [target.name, row.line].compactMap { $0 }.joined(separator: " · ")
                loaded.append(row)
            }
            part.rows = rows.filter { !holds($0) }
            if catalog.state == .ready, target.has(.loadUnload), catalog.models.contains(where: { !$0.served && !$0.cloud }) {
                keeps = true
                // oMLX says for all of them a little less than for each, and one row under it would say more than the sum.
                let used = catalog.taken
                if let ceiling = catalog.ceiling, ceiling > 0 {
                    figures.append((kind, used > 0 ? Catalog.share(used, of: ceiling) : "0 of " + Catalog.bytes(ceiling)))
                    bar = Self.bar(catalog, ceiling, loading: { state.loading($0, on: target) })
                } else if used > 0 { figures.append((kind, Catalog.bytes(used))) }
            }
            // One that was chosen and that it doesn't list now.
            if !moves, !current.isEmpty, catalog.model(current) == nil, [.ready, .empty].contains(catalog.state) {
                part.rows.insert(chat == nil ? Row(kind: kind, model: current, line: "Chosen last. \(target.name) does not list it now", chosen: true, refusal: "\(target.name) does not list it now")
                                 : Row(kind: kind, model: current, chosen: true), at: 0)
            }
            let free = rows.contains { $0.refusal == nil }
            if rows.isEmpty {
                // The line under its name says it better than a word beside it.
                if catalog.state == .empty { part.state = "" }
                part.word = !catalog.need.isEmpty ? catalog.need : [.ready, .empty].contains(catalog.state) ? "\(target.name) lists no model" + (chat == nil ? "" : " for \(harness.name)")
                    : [.checking, .loading, .offline, .timeout].contains(catalog.state) || part.act == .allow ? nil : catalog.message
            } else if !part.rows.isEmpty { part.word = starts }
            part.takes = moves && chat == nil && !free && ![.checking, .loading].contains(catalog.state)
            if kind == .splash, [.ready, .empty].contains(catalog.state) {
                part.gets = state.splashDesk.knows
                part.coming = state.splashDesk.loads.sorted { $0.key < $1.key }.map { .init(model: $0.key, words: $0.value.words, runs: $0.value.runs) }
                // The button says it, where there is one.
                if part.gets, rows.isEmpty, catalog.state == .empty { (part.word, part.act) = ("No model on this Mac yet", nil) }
            }
            // While something is searched for only what has it is there.
            let found = part.rows.filter(hit)
            any = any || !found.isEmpty
            if !words.isEmpty {
                part.rows = found
                if found.isEmpty { continue }
            }
            // One that runs, and has all its models in memory, has nothing to say here.
            if !part.rows.isEmpty || !part.state.isEmpty || part.word != nil || part.takes || part.gets { parts.append(part) }
        }
        let shown = loaded.filter(hit)
        if !shown.isEmpty || words.isEmpty && keeps {
            var held = bar ?? Held(rows: [])
            held.rows = shown
            held.said = figures.count == 1 ? figures[0].said : figures.map { $0.kind.name + " " + $0.said }.joined(separator: " · ")
            self.held = held
        }
        if !words.isEmpty, shown.isEmpty, !any { missed = find.trimmingCharacters(in: .whitespaces) }
    }

    /// Each model's part of the limit, and at the end what belongs to models that the list leaves out, as an embedding model.
    @MainActor private static func bar(_ catalog: Catalog, _ ceiling: Int, loading: (Model) -> Bool) -> Held {
        let whole = Double(ceiling), taken = catalog.models.filter { $0.loaded && !$0.cloud }.compactMap(\.memory), rest = catalog.used - taken.reduce(0, +)
        let parts = (taken + (rest > ceiling / 100 ? [rest] : [])).map { Double($0) / whole }
        let coming = catalog.models.first { !$0.loaded && loading($0) }.map { Double($0.size ?? ceiling / 20) / whole }
        return Held(rows: [], parts: parts, coming: coming.map { min($0, max(0.02, 1 - parts.reduce(0, +))) }, bar: true)
    }
    @MainActor private static func row(_ model: Model, on target: any Engine, in catalog: Catalog, for harness: Harness, _ state: PickerState, _ conversation: ChatSessionController?, last: Bool) -> Row {
        let profile = ModelProfile.of(model.id, in: catalog)
        var row = Row(kind: target.kind, model: model.id, cloud: model.cloud)
        let theirs = conversation?.models.first { $0.engineModel == model.id && $0.name != model.id }?.name, window = model.limit.map(Catalog.size)
        let about = model.cloud ? ["in the cloud: what you write leaves this Mac"] : [profile.words, model.slowness]
        let line = ([last ? "used here last" : nil, theirs, window] + about).compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · ")
        row.line = line.isEmpty ? nil : line.prefix(1).uppercased() + line.dropFirst()
        row.size = model.cloud ? "" : model.memory.map(Catalog.bytes) ?? ""
        row.busy = state.loading(model, on: target) ? .loading(state.loadTimes(model, on: target, in: catalog)) : state.unloading(model, on: target) ? .unloading : nil
        // The reason stands where what it can do would.
        let small = ProjectWord.tooSmall(model, for: harness)
        if model.blocked {
            (row.line, row.refusal) = (small ?? model.reason, small ?? model.reason)
        } else if !model.loaded, !model.cloud, !catalog.fits(model) {
            (row.line, row.refusal) = ("Too large for this Mac’s memory", state.explanation(model, on: target, in: catalog))
        } else if small != nil {
            row.line = "\(model.context), \(harness.name) needs \(Catalog.size(harness.minimum ?? 0))"
        }
        if target.has(.loadUnload), !model.served, !model.cloud, catalog.state == .ready, row.busy == nil, model.loaded || row.refusal == nil {
            row.memory = Memory(unloads: model.loaded, off: !state.canChange(model, on: target, in: catalog), help: state.hint(model, on: target, in: catalog))
            if !model.loaded, let ceiling = catalog.ceiling, let size = model.size, catalog.used > 0, size > ceiling - catalog.used {
                row.tight = "More than the \(Catalog.bytes(max(0, ceiling - catalog.used))) free: \(target.name) unloads another"
            }
        }
        row.about = ([model.id] + profile.badges.map(\.help) + [model.cloud ? "Runs at \(model.remote ?? ""): every prompt, file and reply of a chat goes there" : state.explanation(model, on: target, in: catalog)])
            .filter { !$0.isEmpty }.joined(separator: "\n")
        return row
    }
    /// What a model of another engine does on a page once it is chosen.
    static func takes(_ engine: String, _ folder: String) -> String {
        "Once you choose it, new chats" + (LooseChats.is(folder) ? "" : " in " + Project(path: folder).name) + " run on \(engine)."
    }

    var rows: [Row] { (held?.rows ?? []) + parts.flatMap(\.rows) }
    func row(_ id: String) -> Row? { rows.first { $0.id == id } }
    func part(_ kind: EngineKind) -> Part? { parts.first { $0.kind == kind } }

    /// Where the arrow keys go: up and down through all rows, an engine that has a button among them, and sideways from a model to
    /// its Load or Unload and back. Without a place yet it is the model that is chosen, or the first that was found. Over the first
    /// is the search field: no place.
    func moved(_ spot: ChoiceSpot?, down: Int = 0, across: Int = 0, finds: Bool = false) -> ChoiceSpot? {
        func spots(_ rows: [Row]) -> [ChoiceSpot] { rows.filter { $0.refusal == nil || $0.memory != nil }.map { ChoiceSpot(area: .model, id: $0.id) } }
        let column = spots(held?.rows ?? []) + parts.flatMap { ($0.act == nil && !$0.takes ? [] : [ChoiceSpot(area: .engine, id: $0.id)]) + spots($0.rows) + ($0.gets && missed == nil ? [ChoiceSpot(area: .engine, id: $0.getsID)] : []) }
        guard let spot, let at = column.firstIndex(where: { $0.id == spot.id }) else {
            return (finds ? nil : rows.first { $0.chosen && $0.refusal == nil }.map { ChoiceSpot(area: .model, id: $0.id) }) ?? column.first
        }
        if across > 0 { return spot.area == .model && row(spot.id)?.memory != nil ? ChoiceSpot(area: .memory, id: spot.id) : spot }
        if across < 0 { return column[at] }
        return at + down < 0 ? nil : column[min(at + down, column.count - 1)]
    }
    /// The model that Return takes from the search field: the only one that can be had.
    var only: Row? {
        let all = rows.filter { $0.refusal == nil }
        return all.count == 1 ? all[0] : nil
    }
}

struct ModelPanel: View {
    let state: PickerState
    /// Nil on a project's page: what is chosen is the project's.
    let chat: OpenChat?
    let conversation: ChatSessionController?
    let panels: ChoicePanels
    /// For the First Steps rather than for the page.
    var steps = false
    static let width: CGFloat = 470, tallest: CGFloat = 470
    @FocusState private var typing: Bool
    /// The row under the pointer.
    @State private var over: String?
    /// What was said before the panel opened: nothing of its.
    @State private var known = ""

    private var place: ChoicePlace { steps ? state.steps : state.page }
    private var choices: ModelChoices { ModelChoices(state, chat: chat, conversation: conversation, place: place, find: panels.find, asked: panels.asked, last: panels.last) }

    var body: some View {
        let choices = choices
        VStack(alignment: .leading, spacing: 0) {
            search
            ChoiceLook.line
            list(choices)
            // The page and the chat say it as well, behind this panel or far from the button that was pressed.
            if tells {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Image(systemName: "exclamationmark.triangle.fill").font(.system(size: 10.5)).accessibilityHidden(true)
                    Text(place.notice).fixedSize(horizontal: false, vertical: true)
                }
                .font(.system(size: 12)).foregroundStyle(ChatInk.warning).padding(.horizontal, 13).padding(.top, 8).accessibilityElement(children: .combine)
            }
            // An engine that is a line alone stands in the middle between two rules, and rows have a little room under them.
            ChoiceLook.line.padding(.top, tells || choices.missed != nil || choices.parts.last.map(\.full) ?? true ? 6 : 0)
            foot
        }
        .font(.system(size: 13))
        .frame(width: Self.width)
        .background(PanelKeys())
        .defaultFocus($typing, true)
        .onAppear {
            (typing, known) = (true, place.notice)
            if chat == nil { panels.last = state.lasts(place.folder) }
        }
        .onChange(of: place.notice) { _, now in if now.isEmpty { known = "" } }
        // The question before an unload stands over the window, and is to be seen.
        .onChange(of: state.unloadRequest?.id) { _, asks in if asks != nil, state.unloadRequest?.asker == place.asker { panels.open = nil } }
        .task { await state.keepLists(chat, panels, for: place) }
    }

    /// Something was said since the panel opened: why a load failed.
    private var tells: Bool { !place.notice.isEmpty && place.notice != known }

    private var search: some View {
        HStack(spacing: 7) {
            Image(systemName: "magnifyingglass").font(.system(size: 12, weight: .medium)).foregroundStyle(ChatInk.secondary).accessibilityHidden(true)
            TextField("Search Models", text: Binding { panels.find } set: { panels.find = $0 }, prompt: Text("Search models").foregroundStyle(ChatInk.secondary))
                .textFieldStyle(.plain).focused($typing).autocorrectionDisabled()
        }
        .padding(.horizontal, 13).frame(height: 36)
    }

    private func list(_ choices: ModelChoices) -> some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    if let held = choices.held { memory(held) }
                    ForEach(Array(choices.parts.enumerated()), id: \.element.id) { index, part in
                        engine(part, ruled: choices.held != nil || index > 0, room: index == 0 || choices.parts[index - 1].full)
                    }
                    if let missed = choices.missed {
                        said("No model has “\(missed)” in its name").padding(.horizontal, 13).padding(.top, 14).padding(.bottom, 12)
                    }
                }
            }
            .scrollBounceBehavior(.basedOnSize)
            .frame(maxHeight: Self.tallest).fixedSize(horizontal: false, vertical: true)
            .onChange(of: panels.spot) { _, now in if let now { proxy.scrollTo(now.id) } }
            .onAppear { if let chosen = choices.rows.first(where: \.chosen), chosen.id != choices.held?.rows.first?.id { proxy.scrollTo(chosen.id) } }
        }
        .accessibilityElement(children: .contain).accessibilityLabel("Models")
    }
    private func said(_ word: String, _ size: CGFloat = 12) -> some View {
        Text(word).font(.system(size: size)).foregroundStyle(ChatInk.secondary).fixedSize(horizontal: false, vertical: true)
    }
    private func title(_ words: String) -> some View {
        Text(words).font(.system(size: 11, weight: .semibold)).foregroundStyle(ChatInk.secondary).accessibilityAddTraits(.isHeader)
    }

    private func memory(_ held: ModelChoices.Held) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 7) {
                title("In memory now")
                Spacer(minLength: 6)
                Text(held.said).font(.system(size: 11)).foregroundStyle(ChatInk.secondary).monospacedDigit()
            }
            .padding(.leading, 12).padding(.trailing, 13).padding(.top, 9).padding(.bottom, 4)
            if held.bar { ModelMemoryBar(held: held).padding(.leading, 12).padding(.trailing, 13).padding(.top, 1).padding(.bottom, 5) }
            if held.rows.isEmpty {
                said("Nothing. A chat loads its model with the first message.").padding(.horizontal, 15).padding(.top, 5).padding(.bottom, 6)
            } else { rows(held.rows) }
        }
    }

    /// `ruled`: something stands over it, and a line sets off an engine that isn't just running.
    /// `room`: rows stand over that line, and not an engine that is a line alone.
    @ViewBuilder private func engine(_ part: ModelChoices.Part, ruled: Bool, room: Bool) -> some View {
        let plain = part.state.isEmpty && part.act == nil && !part.busy, marked = panels.spot == .init(area: .engine, id: part.id)
        // An engine that lists nothing can be the project's all the same. Where something else has to be done first, that shows at the
        // pointer and for the arrow keys.
        let uses = part.takes && (part.act == nil || part.state.isEmpty || over == part.id || marked)
        if !plain, ruled { ChoiceLook.line.padding(.top, room ? 5 : 0) }
        HStack(spacing: 7) {
            // Its help is on its words alone: over the whole row it would be the buttons' as well.
            title(part.kind.name).lineLimit(1).fixedSize().help(part.help)
                .accessibilityActions { if part.takes { Button("Use \(part.kind.name)") { state.take(part.kind, panels, for: place) } } }
            Text(part.state).font(.system(size: 11)).foregroundStyle(ChatInk.secondary).lineLimit(1).help(part.help)
            Spacer(minLength: 6)
            if uses {
                Button("Use \(part.kind.name)") { state.take(part.kind, panels, for: place) }.buttonStyle(ChoiceActStyle(marked: marked && part.act == nil))
                    .help(ModelChoices.uses(part.kind.name, place.folder))
            }
            if part.busy { ProgressView().controlSize(.mini) } else if let act = part.act {
                Button(act.title) { state.run(act, part.kind, chat, panels, for: place) }.buttonStyle(ChoiceActStyle(marked: marked)).help(part.help)
                    .accessibilityLabel(act.title + (act == .setUp ? " " : ", ") + part.kind.name)
            }
        }
        .padding(.leading, 12).padding(.trailing, 13).padding(.top, plain ? 9 : 0).padding(.bottom, plain ? 4 : 0).frame(minHeight: plain ? 0 : 33)
        .contentShape(Rectangle()).onHover { over = $0 ? part.id : over == part.id ? nil : over }
        .id(part.id)
        .accessibilityElement(children: .contain).accessibilityLabel(part.kind.name)
        if let word = part.word { said(word, 11).padding(.horizontal, 12).padding(.bottom, 4) }
        rows(part.rows)
        if panels.find.isEmpty {
            ForEach(part.coming, id: \.model) { coming in
                HStack(spacing: 8) {
                    Group { if coming.runs { ProgressView().controlSize(.mini) } else { Image(systemName: "pause.circle").font(.system(size: 12)).foregroundStyle(ChatInk.secondary).accessibilityHidden(true) } }.frame(width: 14)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(coming.model).lineLimit(1).truncationMode(.middle)
                        said(coming.words, 11.5).lineLimit(2)
                    }
                }
                .padding(.horizontal, 14).padding(.vertical, 4).accessibilityElement(children: .combine)
            }
            if part.gets {
                Button("Get a Model…") { state.getSplashModels() }.buttonStyle(ChoiceActStyle(marked: panels.spot == .init(area: .engine, id: part.getsID))).id(part.getsID)
                    .help("What Splash suggests for this Mac, with the size of each").padding(.leading, 13).padding(.top, 5).padding(.bottom, 6)
            }
        }
    }

    private func rows(_ rows: [ModelChoices.Row]) -> some View {
        ForEach(rows) { row in self.row(row).id(row.id) }.padding(.horizontal, 6)
    }

    private func row(_ row: ModelChoices.Row) -> some View {
        let marked = panels.spot?.id == row.id, shows = row.chosen || marked || over == row.id
        return Group {
            if case .loading(let loads)? = row.busy {
                // The estimate counts down, so the row is drawn again every second.
                TimelineView(.periodic(from: .now, by: 1)) { context in line(row, loads.line(at: context.date), marked) }
            } else { line(row, row.busy == .unloading ? "Unloading…" : shows ? row.tight ?? row.line : row.line, marked) }
        }
        // Beside the row's own button, and not in it: a click on this one chooses nothing.
        .overlay(alignment: .trailing) {
            Group {
                if row.busy != nil { ProgressView().controlSize(.mini).padding(.trailing, 28) }
                else if let memory = row.memory {
                    Button { state.toggleLoaded(row, chat, for: place) } label: {
                        HStack(spacing: 4) {
                            if memory.unloads { Image(systemName: "eject.fill").font(.system(size: 8.5)) }
                            Text(memory.title)
                        }
                    }
                    .buttonStyle(ChoiceActStyle(marked: panels.spot == .init(area: .memory, id: row.id))).disabled(memory.off).help(memory.help)
                    .opacity(memory.unloads || shows ? 1 : 0)
                    .accessibilityLabel("\(memory.title) \(row.model)")
                }
            }
            .padding(.trailing, 9)
        }
        // The button that is not seen yet takes the pointer all the same, and the row with it.
        .onHover { over = $0 ? row.id : over == row.id ? nil : over }
    }
    private func line(_ row: ModelChoices.Row, _ words: String?, _ marked: Bool) -> some View {
        ChoiceLine(name: row.model, line: words, chosen: row.chosen, off: row.refusal != nil, cloud: row.cloud, marked: marked && panels.spot?.area == .model) {
            HStack(spacing: 8) {
                Text(row.size).font(.system(size: 12)).foregroundStyle(ChatInk.secondary).monospacedDigit().lineLimit(1).fixedSize()
                // The room of Load or Unload, which is laid over it.
                Color.clear.frame(width: 71, height: 1)
            }
        } pick: { state.choose(model: row, chat, conversation, panels, for: place) }
            .help([row.refusal, row.about].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: "\n"))
            .accessibilityActions { if let memory = row.memory, !memory.off { Button(memory.title) { state.toggleLoaded(row, chat, for: place) } } }
            .contextMenu {
                if !row.contexts.isEmpty {
                    Picker("Context Window", selection: Binding(get: { row.context ?? 0 }, set: { size in panels.open = nil; place.asks { state.choose(context: size > 0 ? size : nil, for: row.model) } })) {
                        Text("Automatic").tag(0)
                        ForEach(row.contexts + [row.context].compactMap { $0 }.filter { !row.contexts.contains($0) }, id: \.self) { Text(Catalog.size($0)).tag($0) }
                    }
                    .pickerStyle(.menu)
                }
                if row.deletes { Button("Delete…") { panels.open = nil; place.asks { state.askSplashDelete(row.model) } }.disabled(row.busy != nil || row.memory?.unloads == true) }
            }
    }

    private var foot: some View {
        HStack(spacing: 16) {
            // Both are of the project's own engine.
            if chat == nil { link("Manage Models…") { place.browse() }.help("Every model of \(place.engine.name), with its size and its speed") }
            link("Engine Settings…") { state.openSettings(pane: .engine) }
            Spacer(minLength: 6)
            // The Harness Benchmark, set up for this project's model or harness.
            if chat == nil, let question = place.harnessesQuestion {
                Menu("Compare…") {
                    Button("Harnesses on \(question.models[0])…") { panels.open = nil; place.compareHarnesses() }
                    if place.modelsQuestion != nil { Button("Models for \(place.harness.name)…") { panels.open = nil; place.compareModels() } }
                }
                .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize()
                .help("Gives them the same tasks in the Harness Benchmark")
            }
        }
        .font(.system(size: 13)).foregroundStyle(ChatInk.secondary).padding(.horizontal, 13).frame(height: 34)
    }
    /// The panel goes before something else opens over the window: a sheet can't hang on a popover that closes.
    private func link(_ title: String, _ act: @escaping () -> Void) -> some View {
        Button(title) { panels.open = nil; act() }.buttonStyle(.plain)
    }
}

/// How much of the limit the loaded models take, each a part of the bar, and one that is loading in grey.
private struct ModelMemoryBar: View {
    let held: ModelChoices.Held
    @Environment(\.accessibilityReduceMotion) private var still
    @State private var dim = false

    var body: some View {
        GeometryReader { room in
            HStack(spacing: 1) {
                ForEach(Array(held.parts.enumerated()), id: \.offset) { Rectangle().fill(.green).frame(width: room.size.width * min($1, 1)) }
                if let coming = held.coming {
                    Rectangle().fill(Color.primary.opacity(0.34)).frame(width: room.size.width * coming).opacity(dim ? 0.45 : 1)
                        .onAppear { if !still { withAnimation(.easeInOut(duration: 1.2).repeatForever(autoreverses: true)) { dim = true } } }
                }
                Spacer(minLength: 0)
            }
        }
        .frame(height: 5).background(Color.primary.opacity(0.13)).clipShape(Capsule())
        .accessibilityElement().accessibilityLabel("Memory for models").accessibilityValue(held.said)
    }
}

extension ModelChoices {
    /// What Use does, where an engine lists no model to choose.
    static func uses(_ engine: String, _ folder: String) -> String {
        "New chats" + (LooseChats.is(folder) ? "" : " in " + Project(path: folder).name) + " run on \(engine), with a model you choose later."
    }
}

extension PickerState {
    // MARK: Engines, for the panel

    /// How an engine is that isn't the page's or the chat's own: as its list came back.
    func facts(looking target: any Engine, for tool: String) -> ChatHeader.Facts {
        if target.identity == engine.identity { return ChatHeader.Facts(self) }
        let found = catalog(of: target, for: tool).state, starting = startingElsewhere.contains(target.identity), catalog = Catalog(state: found, engine: target.name)
        return ChatHeader.Facts(harness: harness(tool).name, model: "", engine: target.name, startable: target.has(.start), catalog: catalog, starting: starting,
                                unresponsive: false, absent: found == .offline && !present(target), status: starting ? "Starting…" : catalog.message)
    }

    /// How the page's own engine is, or a chat's: as the watch over running chats found it, and for a chat that doesn't run as its list
    /// came back.
    func facts(under chat: OpenChat?) -> ChatHeader.Facts {
        guard let chat else { return ChatHeader.Facts(self) }
        let watched = ChatHeader.Facts(self, of: chat)
        guard watched.engine == .unknown, let own = otherEngine(of: chat) else { return watched }
        return facts(looking: own, for: chat.tool)
    }

    /// Whether the panel asks an engine for its models by itself: one on this Mac, that has an address. One on another computer
    /// is asked once the person says so, as to ask sends something there.
    func asksItself(_ kind: EngineKind, under chat: OpenChat?) -> Bool {
        guard kind == .endpoint else { return true }
        return endpoint?.address != nil && !endpointUnsaid && engine(kind, under: chat).local
    }

    /// Says how an engine is in its part of the panel, and what can be done about it. False where its models aren't known and it
    /// isn't asked for them.
    func describe(_ part: inout ModelChoices.Part, _ target: any Engine, own: Bool, chat: OpenChat?, tool: String, asked: Bool) -> Bool {
        if part.kind == .endpoint {
            if own ? (target as? EndpointEngine).map { $0.settings.address == nil } ?? false : endpoint?.address == nil {
                (part.state, part.act, part.help) = ("no address yet", .setUp, "Engine Settings… takes the address of your server")
                return false
            }
            if endpointUnsaid, !own || (target as? EndpointEngine)?.settings.allowed == false {
                (part.state, part.act, part.help) = ("address not confirmed", .allow, "Asks you whether chats may go to this computer")
                return false
            }
            if !own, !target.local, !asked, lists[target.identity] == nil {
                (part.state, part.act, part.help) = ("on another computer", .ask, "Asks it for its models. Nothing is sent there before")
                return false
            }
        }
        let facts = own && chat != nil ? facts(under: chat) : facts(looking: target, for: tool)
        part.help = facts.help
        switch facts.engine {
        case .running:
            // What is written goes there: said before one of its models is chosen.
            part.state = NetEngine.elsewhere(target) == nil ? "" : "on another computer: what you write leaves this Mac"
            part.help = NetEngine.elsewhere(target).map { "Runs at \($0): every prompt, file and reply of a chat goes there" } ?? ""
        case .waiting: (part.state, part.busy) = (facts.short == "Starting…" ? "starting…" : "asking…", true)
        case .unknown: (part.state, part.act) = ("not asked yet", .reload)
        case .trouble:
            part.state = facts.short.prefix(1).lowercased() + facts.short.dropFirst()
            part.act = facts.action == .start ? .start : facts.action == .reload ? .reload : nil
        }
        return true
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
    /// Keeps the lists of the engines while the panel is open, as often as that of a chat's. The window keeps its own engine's, and
    /// a chat's composer the chat's, so neither is asked twice.
    func keepLists(_ chat: OpenChat?, _ panels: ChoicePanels, for place: ChoicePlace? = nil) async {
        let tool = chat?.tool ?? place?.tool
        await withTaskGroup(of: Void.self) { group in
            for kind in EngineKind.allCases {
                group.addTask {
                    while !Task.isCancelled {
                        let near = await self.askForList(kind, chat, panels, for: tool)
                        try? await Task.sleep(for: .seconds(near ? 1 : ChatWatch.every))
                    }
                }
            }
        }
    }
    /// Asks one of them, where the panel does. True while it starts, which is soon over.
    @discardableResult func askForList(_ kind: EngineKind, _ chat: OpenChat?, _ panels: ChoicePanels, for harness: String? = nil) async -> Bool {
        let target = engine(kind, under: chat), tool = harness ?? chat?.tool ?? tool
        guard target.identity != engine.identity, target.identity != chat?.engine?.identity, asksItself(kind, under: chat) || panels.asked.contains(kind) && !endpointUnsaid else { return false }
        if attended { await list(target, for: tool) }
        return startingElsewhere.contains(target.identity)
    }
    func listNow(_ target: any Engine, for tool: String) {
        if target.identity == engine.identity { perform(.reload) } else { Task { await list(target, for: tool) } }
    }
    /// The model a project had last on each engine.
    func lasts(_ folder: String) -> [EngineKind: String] { Dictionary(uniqueKeysWithValues: EngineKind.allCases.compactMap { kind in last(on: kind, in: folder).map { (kind, $0) } }) }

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

    /// The button of an engine. `place`: the page's, unless the panel is the First Steps'.
    func run(_ act: ModelChoices.Act, _ kind: EngineKind, _ chat: OpenChat?, _ panels: ChoicePanels, for place: ChoicePlace? = nil) {
        let place = place ?? page, target = engine(kind, under: chat), own = target.identity == engine.identity, tool = chat?.tool ?? place.tool
        place.asks {
            switch act {
            case .start: if chat == nil, own { startServer() } else { start(target) }
            case .reload: if let chat, target.identity == chat.engine?.identity { reload(of: chat) } else { listNow(target, for: tool) }
            case .ask:
                panels.asked.insert(kind)
                listNow(target, for: tool)
            // The panel goes before something else opens over the window.
            case .allow: panels.open = nil; askEndpoint()
            case .setUp: panels.open = nil; openSettings(pane: .engine)
            }
        }
    }
    /// On a page: an engine that lists no model becomes the project's all the same.
    func take(_ kind: EngineKind, _ panels: ChoicePanels, for place: ChoicePlace? = nil) {
        panels.open = nil
        (place ?? page).take(kind, model: nil)
    }
    /// Chooses the model, on its engine, and closes the panel.
    func choose(model row: ModelChoices.Row, _ chat: OpenChat?, _ conversation: ChatSessionController?, _ panels: ChoicePanels, for place: ChoicePlace? = nil) {
        guard row.refusal == nil else { return }
        let place = place ?? page
        panels.open = nil
        guard !row.chosen else { return }
        let target = engine(row.kind, under: chat)
        guard let chat, let conversation else {
            if target.identity == place.engine.identity { place.pickModel(row.model) } else { place.take(row.kind, model: row.model) }
            return
        }
        // Splash has the one model: the harness starts again with it, as it knows no other by then.
        guard target.kind == .splash || target.identity != (chat.engine ?? engine).identity else { Task { await conversation.asked { try await conversation.setModel(row.model) } }; return }
        Task { if let problem = await move(chat, to: row.model, on: target) { conversation.refuse(problem) } else { start(row.model, on: target, for: chat.tool, asks: true) } }
    }
    func toggleLoaded(_ row: ModelChoices.Row, _ chat: OpenChat?, for place: ChoicePlace? = nil) {
        let place = place ?? page
        place.asks { toggleLoaded(row.model, on: engine(row.kind, under: chat), for: chat?.tool ?? place.tool) }
    }

    // MARK: Keys

    /// The panels of the field on screen while one of them is open: the shown chat's, or the page's.
    var openPanels: ChoicePanels? {
        guard screen == .projects else { return nil }
        let panels = terminals.shown.map { $0.conversation?.panels } ?? drafts.panels
        return panels?.open == nil ? nil : panels
    }
    /// `runsKey` for a key in the panel's own window. Until an input method commits what is typed in its search field, the keys are its own.
    func runsKey(_ code: UInt16, in window: NSWindow, for place: ChoicePlace? = nil) -> Bool { KeyFocus(window.firstResponder) != .composing && runsKey(code, for: place) }
    /// A key while a panel is open, wherever the keyboard is: its popover is not the window that has it. The arrows go
    /// through it. Return chooses, and closes it on what is chosen already; Escape closes it. False for a key that is not
    /// the panel's. `steps`: the First Steps' place, for the panels of theirs.
    func runsKey(_ code: UInt16, for steps: ChoicePlace? = nil) -> Bool {
        guard let panels = steps == nil ? openPanels : firstSteps.panels, let open = panels.open else { return false }
        if code == 53 { panels.open = nil; return true }
        guard [36, 76, 123, 124, 125, 126].contains(code) else { return false }
        let down = code == 125 ? 1 : code == 126 ? -1 : 0, across = code == 124 ? 1 : code == 123 ? -1 : 0, enter = code == 36 || code == 76
        let place = steps ?? page, chat = steps == nil ? terminals.shown : nil, conversation = chat?.conversation ?? (chat == nil && steps == nil ? draft?.conversation : nil)
        switch open {
        case .harness:
            let choices = HarnessChoices(place)
            guard enter else { if down != 0 { panels.spot = choices.moved(panels.spot, down: down, open: panels.more) }; return true }
            if panels.spot?.area == .more { panels.more.toggle() }
            else if let row = panels.spot.flatMap({ choices.row($0.id) }), !row.chosen { place.pick(harness: row.id, panels) } else { panels.open = nil }
        case .folder:
            let free = ProjectFolderPanel.free(self, path), at = free.firstIndex { ProjectFolderPanel.spot($0) == panels.spot }
            guard enter else { if down != 0 { panels.spot = ProjectFolderPanel.spot(at.map { free[min(max($0 + down, 0), free.count - 1)] } ?? ProjectFolderPanel.chosen(self, path)) }; return true }
            if let at { ProjectFolderPanel.choose(free[at], self, path) }
            panels.open = nil
        // Switches and buttons, for the pointer and for Tab. Neither Return nor an arrow is for what is behind.
        case .network, .check: if enter { panels.open = nil }
        case .effort:
            guard let conversation else { panels.open = nil; return true }
            let choices = EffortChoices(self, conversation, chat: chat)
            guard enter else { if down != 0 { panels.spot = choices.moved(panels.spot, down: down) }; return true }
            if panels.spot?.area == .ultracode { choose(ultracode: choices.ultracode != true, conversation) }
            else if let row = choices.rows.first(where: { $0.id == panels.spot?.id }) { choose(effort: row, conversation, panels) } else { panels.open = nil }
        case .model:
            // In the search field the arrows sideways are the text's.
            if across != 0, panels.spot == nil { return false }
            let choices = ModelChoices(self, chat: chat, conversation: conversation, place: place, find: panels.find, asked: panels.asked, last: panels.last), finds = !panels.find.trimmingCharacters(in: .whitespaces).isEmpty
            guard enter else { panels.spot = choices.moved(panels.spot, down: down, across: across, finds: finds); return true }
            guard let spot = panels.spot else {
                // The only one found is taken. Of several the first is marked, and the next Return takes it.
                if !finds { panels.open = nil } else if let only = choices.only { choose(model: only, chat, conversation, panels, for: place) } else { panels.spot = choices.moved(nil, finds: true) }
                return true
            }
            switch spot.area {
            case .engine where spot.id == ModelChoices.Part(kind: .splash).getsID: getSplashModels()
            case .engine: if let part = choices.parts.first(where: { $0.id == spot.id }) { if let act = part.act { if !part.busy { run(act, part.kind, chat, panels, for: place) } } else { take(part.kind, panels, for: place) } }
            case .memory: if let row = choices.row(spot.id), row.memory?.off == false { toggleLoaded(row, chat, for: place) }
            default: if let row = choices.row(spot.id) { choose(model: row, chat, conversation, panels, for: place) } else { panels.open = nil }
            }
        }
        return true
    }
}
