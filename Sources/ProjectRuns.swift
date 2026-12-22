import SwiftUI

// What a project's chats run on: the harness, the model and the engine. They depend on each other, so they are one
// choice: all three names stand in the field of the project's page, and a click opens one panel with all of them. What
// one choice rules out is grey in the other list, with the reason.

/// What the panel lists, worked out apart from the views so that the checks can read it.
struct ProjectRuns: Equatable {
    struct Row: Equatable, Identifiable {
        var id: String
        var name: String
        /// At the right: a model's window, or why the row is grey.
        var note = ""
        var chosen = false
        /// Why it can't be chosen. Nil when it can. One that is not installed can: choosing it shows how it is installed.
        var refusal: String?
        var loaded = false
        var cloud = false
        /// Known not to see pictures.
        var blind = false
        /// What is known of a model, for the pointer that rests on it: "Sees pictures", "Calls tools".
        var about = ""
        var installs = false
        var grey: Bool { refusal != nil || installs }
    }
    struct Group: Equatable, Identifiable {
        var title: String
        var rows: [Row]
        var id: String { title }
    }
    var harnesses: [Group]
    var models: [Row]
    /// The engines, side by side over the two lists.
    var engines: [Row] = []
    /// Every row that can be chosen, for the arrow keys: a column's rows, top to bottom.
    var columns: [[String]] {
        [harnesses.flatMap(\.rows).filter { $0.refusal == nil }.map(\.id), models.filter { $0.refusal == nil }.map(\.id)]
    }

    @MainActor init(_ state: PickerState) {
        let used = Set(state.chats.map(\.harness))
        self.init(harnesses: state.harnesses, chosen: state.tool, used: used, model: state.chosen, catalog: state.catalog, engine: state.engine.name)
        engines = EngineKind.allCases.map { Row(id: $0.rawValue, name: $0.name, chosen: $0 == state.projectEngine) }
        if models.isEmpty, !state.modelID.isEmpty {
            models = [Row(id: state.modelID, name: state.modelID, note: "chosen last", chosen: true, refusal: "\(state.engine.name) does not list it now")]
        }
    }
    /// `used`: the harnesses that ran in the project before. They come first, in the list's order, as the others do.
    init(harnesses all: [Harness], chosen: String, used: Set<String>, model: Model?, catalog: Catalog, engine: String) {
        func row(_ harness: Harness) -> Row {
            var row = Row(id: harness.id, name: harness.name, chosen: harness.id == chosen)
            if !harness.unavailable.isEmpty {
                row.refusal = harness.unavailable
            } else if !harness.installed {
                row.note = "Install…"
                row.installs = true
            } else if harness.id != chosen, let floor = harness.minimum, let model, let limit = model.limit, limit < floor {
                row.note = "needs \(Catalog.size(floor))"
                row.refusal = "\(harness.name) needs a model with \(Catalog.size(floor)), and \(model.id) has \(Catalog.size(limit)). Choose a larger one first."
            }
            return row
        }
        let there = all.filter(\.usable), mine = there.filter { used.contains($0.id) || $0.id == chosen }, others = there.filter { harness in !mine.contains { $0.id == harness.id } }
        // With one harness, or all of them used, a heading of its own would only say so.
        let split = mine.count > 1 && !others.isEmpty
        harnesses = [Group(title: split ? "Used Here" : "Harness", rows: (split ? mine : there).map(row)), Group(title: "Others", rows: split ? others.map(row) : []),
                     Group(title: "Not Installed", rows: all.filter { !$0.installed && $0.unavailable.isEmpty }.map(row)),
                     Group(title: "Not Available on \(engine)", rows: all.filter { !$0.unavailable.isEmpty }.map(row))].filter { !$0.rows.isEmpty }
        let harness = all.first { $0.id == chosen } ?? Harness.named(chosen)
        models = catalog.models.map { item in
            let small = ProjectWord.tooSmall(item, for: harness) != nil, known = ModelProfile.of(item.id, in: catalog).badges
            return Row(id: item.id, name: item.id,
                       note: small ? "\(item.context), \(harness.name) needs \(Catalog.size(harness.minimum ?? 0))" : item.cloud ? Model.elsewhere : item.limit == nil ? "" : item.context,
                       chosen: item.id == model?.id, refusal: item.blocked ? ProjectWord.tooSmall(item, for: harness) ?? item.reason : nil,
                       loaded: item.loaded && !item.cloud, cloud: item.cloud,
                       blind: known.contains { $0.kind == .blind }, about: known.map(\.help).joined(separator: "\n"))
        }
    }

    /// Where the arrows go in the panel: in the harnesses (0) or the models (1), by the row's id, or among the engines (2),
    /// which are one step up from the top of either list.
    struct Spot: Equatable { var column: Int, id: String }
    /// The next row that can be chosen. Without a place yet it is the chosen row of the first column.
    func moved(_ spot: Spot?, down: Int = 0, across: Int = 0) -> Spot? {
        let columns = columns
        func chosen(_ column: Int) -> String? {
            let rows = column == 0 ? harnesses.flatMap(\.rows) : models
            return rows.first { $0.chosen && $0.refusal == nil }?.id ?? columns[column].first
        }
        guard let spot else { return chosen(0).map { Spot(column: 0, id: $0) } ?? chosen(1).map { Spot(column: 1, id: $0) } }
        if spot.column == 2 {
            if down > 0 { return self.moved(nil) }
            guard let at = engines.firstIndex(where: { $0.id == spot.id }) else { return self.moved(nil) }
            return Spot(column: 2, id: engines[min(max(at + across, 0), engines.count - 1)].id)
        }
        if down < 0, spot.id == columns[spot.column].first, let engine = engines.first(where: \.chosen) ?? engines.first { return Spot(column: 2, id: engine.id) }
        if across != 0 {
            let next = min(max(spot.column + across, 0), 1)
            return next == spot.column ? spot : chosen(next).map { Spot(column: next, id: $0) } ?? spot
        }
        let ids = columns[spot.column]
        guard let at = ids.firstIndex(of: spot.id) else { return chosen(spot.column).map { Spot(column: spot.column, id: $0) } }
        return Spot(column: spot.column, id: ids[min(max(at + down, 0), ids.count - 1)])
    }

    /// A model's name without what tells its build apart, as far as its size: "Qwen4-35B" for "Qwen4-35B-A3B-oQ6e-mtp". The
    /// whole name where it has no size, or another of the engine's models would be called the same.
    static func short(_ model: String, among all: [String]) -> String {
        func cut(_ name: String) -> String? {
            let last = name.split(separator: "/").last.map(String.init) ?? name
            guard let size = last.firstMatch(of: /(?i)\d+(\.\d+)?B(?=$|[^A-Za-z0-9])/) else { return nil }
            return String(last[..<size.range.upperBound])
        }
        guard let short = cut(model), short.count < model.count, !all.contains(where: { $0 != model && cut($0) == short }) else { return model }
        return short
    }
}

/// The panel: the engine at the top, the harnesses on the left, the models on the right. A click chooses and leaves the
/// panel open, so that one can go on to the next of the three.
struct ProjectRunsPanel: View {
    let state: PickerState
    /// Before something else opens over the window: a sheet can't hang on a popover that closes.
    let close: () -> Void
    @State private var spot: ProjectRuns.Spot?
    static let width: CGFloat = 520, row: CGFloat = 26

    var body: some View {
        let runs = ProjectRuns(state)
        VStack(alignment: .leading, spacing: 0) {
            engines
            line
            HStack(alignment: .top, spacing: 0) {
                column {
                    ForEach(runs.harnesses) { group in
                        heading(group.title).padding(.top, group.id == runs.harnesses.first?.id ? 0 : 6)
                        ForEach(group.rows) { row in self.row(row, column: 0) { pick(harness: row) } }
                    }
                }
                .frame(width: 204)
                Rectangle().fill(ChatColumn.line).frame(width: 1)
                column {
                    heading("Model")
                    ForEach(runs.models) { row in self.row(row, column: 1) { state.pickModel(row.id) } }
                    if runs.models.isEmpty {
                        Text(state.catalog.state == .checking ? "Asking \(state.engine.name)…" : "\(state.engine.name) lists no model")
                            .foregroundStyle(ChatInk.secondary).padding(.horizontal, 8).frame(height: Self.row)
                    }
                }
            }
            .frame(height: Self.row * 9 + 34)
            line
            foot
        }
        .font(.system(size: 13))
        .frame(width: Self.width)
        .background(ProjectRunsKeys { press($0, runs) })
    }

    /// The arrows go through the lists. Return chooses, and closes the panel on what is chosen already; Escape closes it.
    private func press(_ code: UInt16, _ runs: ProjectRuns) -> Bool {
        switch code {
        case 125: spot = runs.moved(spot, down: 1)
        case 126: spot = runs.moved(spot, down: -1)
        case 123: spot = runs.moved(spot, across: -1)
        case 124: spot = runs.moved(spot, across: 1)
        case 36, 76, 49:
            let rows = switch spot?.column { case 0: runs.harnesses.flatMap(\.rows); case 1: runs.models; default: runs.engines }
            guard let spot, let row = rows.first(where: { $0.id == spot.id }), !row.chosen else { close(); break }
            switch spot.column {
            case 0: pick(harness: row)
            case 1: state.pickModel(row.id)
            default: if let kind = EngineKind(rawValue: row.id) { state.pickEngine(kind) }
            }
        case 53: close()
        default: return false
        }
        return true
    }

    private func pick(harness row: ProjectRuns.Row) {
        // How it is installed is said over the window.
        if row.installs { close() }
        state.pickHarness(row.id)
    }

    private var engines: some View {
        let facts = ChatHeader.Facts(state)
        return HStack(spacing: 2) {
            Text("Engine").font(.system(size: 11, weight: .semibold)).foregroundStyle(ChatInk.secondary).padding(.horizontal, 8)
            ForEach(EngineKind.allCases, id: \.self) { kind in
                let on = kind == state.projectEngine
                Button { state.pickEngine(kind) } label: {
                    Text(kind.name).fontWeight(on ? .semibold : .regular)
                        .padding(.horizontal, 11).frame(height: 24)
                        .background(on ? ChatColumn.well : .clear, in: Capsule()).contentShape(Capsule())
                        .overlay { if spot == .init(column: 2, id: kind.rawValue) { Capsule().strokeBorder(Color.accentColor, lineWidth: 1.5) } }
                }
                .buttonStyle(.plain).foregroundStyle(on ? .primary : ChatInk.secondary)
                .help(state.engineTitle(kind) == kind.name ? "Runs this project's new chats on \(kind.name)" : state.engineTitle(kind))
                .accessibilityAddTraits(on ? .isSelected : [])
            }
            Spacer(minLength: 6)
            switch facts.engine {
            case .running: Circle().fill(.green).frame(width: 7, height: 7).accessibilityHidden(true); Text("Running").foregroundStyle(ChatInk.secondary).padding(.leading, 3)
            case .waiting: ProgressView().controlSize(.mini)
            case .trouble, .unknown:
                Text(facts.action == .start ? "Stopped" : state.absent ? "Not installed" : "Not ready").foregroundStyle(ChatInk.warning).help(facts.help)
                if facts.action == .start { Button("Start") { state.startServer() }.controlSize(.small) }
                else if facts.action == .reload { Button("Reload") { state.perform(.reload) }.controlSize(.small) }
            }
        }
        .font(.system(size: 12.5)).lineLimit(1).padding(.leading, 8).padding(.trailing, 14).frame(height: 44)
        .accessibilityElement(children: .contain).accessibilityLabel("Engine")
    }

    private var foot: some View {
        HStack(spacing: 14) {
            link("Browse Models…") { state.show(.models) }
            // The Harness Benchmark, set up for this project's model or harness.
            if let question = state.harnessesQuestion {
                Menu("Compare") {
                    Button("Harnesses on \(question.models[0])…") { close(); state.compareHarnesses() }
                    if state.modelsQuestion != nil { Button("Models for \(state.harness.name)…") { close(); state.compareModels() } }
                }
                .menuStyle(.button).buttonStyle(.plain).fixedSize().foregroundStyle(ChatInk.secondary)
                .help("Gives them the same tasks in the Harness Benchmark")
            }
            Spacer(minLength: 6)
            if let model = state.chosen {
                Text(state.loading(model) ? "Loading…" : state.unloading(model) ? "Unloading…" : ([model.cloud ? "What you write leaves this Mac" : model.availability]
                     + (model.cloud || !model.loaded ? [] : [state.catalog.memory(model)])).filter { !$0.isEmpty }.joined(separator: ", "))
                    .foregroundStyle(ChatInk.secondary).lineLimit(1).help(ModelStatus.help(state, model))
                if state.loadable, !model.cloud, !state.loading(model), !state.unloading(model) {
                    Button(model.loaded ? "Unload" : "Load") { state.toggleLoaded(model.id) }
                        .controlSize(.small).disabled(!state.canChange(model)).help(state.hint(model))
                }
            }
        }
        .font(.system(size: 12)).padding(.horizontal, 16).frame(height: 38)
    }
    private func link(_ title: String, _ act: @escaping () -> Void) -> some View {
        Button(title) { close(); act() }.buttonStyle(.plain).foregroundStyle(ChatInk.secondary)
    }

    private var line: some View { Rectangle().fill(ChatColumn.line).frame(height: 1).accessibilityHidden(true) }
    private func column<Rows: View>(@ViewBuilder _ rows: () -> Rows) -> some View {
        let rows = rows()
        return ScrollViewReader { proxy in
            ScrollView { VStack(alignment: .leading, spacing: 0) { rows }.padding(8) }
                .scrollBounceBehavior(.basedOnSize)
                .onChange(of: spot) { _, now in if let now { proxy.scrollTo("\(now.column) \(now.id)") } }
        }
    }
    private func heading(_ title: String) -> some View {
        Text(title).font(.system(size: 11, weight: .semibold)).foregroundStyle(ChatInk.secondary).padding(.leading, 8).frame(height: 22)
            .accessibilityAddTraits(.isHeader)
    }
    private func row(_ row: ProjectRuns.Row, column: Int, pick: @escaping () -> Void) -> some View {
        ProjectRunsRow(row: row, kind: column == 0 ? "harness" : "model", marked: spot == .init(column: column, id: row.id)) {
            spot = .init(column: column, id: row.id)
            pick()
        }
        .id("\(column) \(row.id)")
    }
}

/// The panel's keys. A popover's window takes none until something in it has them, and SwiftUI's own focus doesn't stay
/// there: the arrows went to the projects behind it.
private struct ProjectRunsKeys: NSViewRepresentable {
    /// A key by its code. False for one that is not the panel's.
    let press: (UInt16) -> Bool

    func makeNSView(context: Context) -> Taker { Taker() }
    func updateNSView(_ view: Taker, context: Context) { view.press = press }

    final class Taker: NSView {
        var press: (UInt16) -> Bool = { _ in false }
        override var acceptsFirstResponder: Bool { true }
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            // Once the popover is up: its window can be the key one then.
            Task { [weak self] in
                guard let self, let window, window is NSPanel || window.parent != nil else { return }
                window.makeKey()
                window.makeFirstResponder(self)
            }
        }
        override func keyDown(with event: NSEvent) { if !press(event.keyCode) { super.keyDown(with: event) } }
    }
}

/// A row that is a button. One that can't be pressed keeps its ink: it is grey already, and its reason is to be read.
struct ProjectRowStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View { configuration.label.opacity(configuration.isPressed ? 0.7 : 1) }
}

private struct ProjectRunsRow: View {
    let row: ProjectRuns.Row
    let kind: String
    /// The arrow keys are here.
    let marked: Bool
    let pick: () -> Void
    @State private var over = false

    var body: some View {
        Button(action: pick) {
            HStack(spacing: 6) {
                Text(row.name).lineLimit(1).truncationMode(.middle).foregroundStyle(row.grey ? ChatInk.secondary : .primary)
                if row.loaded { Circle().fill(.green).frame(width: 6, height: 6) }
                if row.blind { Image(systemName: "eye.slash").font(.system(size: 11)).foregroundStyle(ChatInk.secondary) }
                if row.cloud { Image(systemName: "cloud").font(.system(size: 11)).foregroundStyle(ChatInk.secondary) }
                Spacer(minLength: 4)
                if !row.note.isEmpty { Text(row.note).font(.system(size: 11.5)).foregroundStyle(ChatInk.secondary).lineLimit(1).layoutPriority(1) }
                if row.chosen { Image(systemName: "checkmark").font(.system(size: 10, weight: .bold)) }
            }
            .padding(.horizontal, 8).frame(height: ProjectRunsPanel.row)
            .background(row.chosen ? AnyShapeStyle(.quaternary) : AnyShapeStyle((over || marked) && row.refusal == nil ? ChatColumn.well : .clear),
                        in: RoundedRectangle(cornerRadius: ChatRadius.row, style: .continuous))
            .overlay { if marked { RoundedRectangle(cornerRadius: ChatRadius.row, style: .continuous).strokeBorder(Color.accentColor, lineWidth: 1.5) } }
            .contentShape(Rectangle())
        }
        .buttonStyle(ProjectRowStyle()).disabled(row.refusal != nil)
        .onHover { over = $0 }
        .help(row.refusal ?? (row.installs ? "Shows the command that installs \(row.name)" : row.about.isEmpty ? row.name : row.name + "\n" + row.about))
        .accessibilityLabel([row.name, kind, row.loaded ? "loaded" : nil, row.blind ? "can't see pictures" : nil, row.refusal ?? (row.note.isEmpty ? nil : row.note)].compactMap { $0 }.joined(separator: ", "))
        .accessibilityAddTraits(row.chosen ? .isSelected : [])
    }
}
