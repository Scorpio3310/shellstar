import SwiftUI

/// The marks of the table and of the pane beside it. The form says what the colour does.
enum BenchTone {
    /// Solved: white on it 4.6:1 in light, black on it in dark.
    static let solved = ChatColumn.tone(NSColor(srgbRed: 0.10, green: 0.50, blue: 0.27, alpha: 1), NSColor(srgbRed: 0.36, green: 0.78, blue: 0.49, alpha: 1),
                                        contrast: (NSColor(srgbRed: 0.05, green: 0.38, blue: 0.19, alpha: 1), NSColor(srgbRed: 0.50, green: 0.90, blue: 0.62, alpha: 1)))
    static let onSolved = ChatColumn.tone(.white, NSColor(white: 0.08, alpha: 1))
    static let ring = ChatColumn.tone(NSColor(white: 0, alpha: 0.48), NSColor(white: 1, alpha: 0.5), contrast: (NSColor(white: 0, alpha: 0.75), NSColor(white: 1, alpha: 0.8)))
}

private struct BenchPie: Shape {
    var share: Double
    func path(in rect: CGRect) -> Path {
        var path = Path()
        let middle = CGPoint(x: rect.midX, y: rect.midY)
        path.move(to: middle)
        path.addArc(center: middle, radius: rect.width / 2, startAngle: .degrees(-90), endAngle: .degrees(-90 + 360 * share), clockwise: false)
        path.closeSubpath()
        return path
    }
}

/// Solved every time: a full disc with a tick. Sometimes: a ring, filled as far as its runs solved it. Never: an empty ring
/// with a cross. An exclamation mark: the harness failed by itself, which says nothing of the model.
struct BenchTileMark: View {
    let tile: BenchTile
    var running = false
    var size: CGFloat = 15

    var body: some View {
        ZStack {
            if running {
                ProgressView().controlSize(.mini)
            } else {
                switch tile.state {
                case .solved:
                    Circle().fill(BenchTone.solved)
                    Image(systemName: "checkmark").font(.system(size: size * 0.5, weight: .bold)).foregroundStyle(BenchTone.onSolved)
                case .sometimes:
                    BenchPie(share: tile.share).fill(BenchTone.solved).padding(size * 0.17)
                    Circle().strokeBorder(BenchTone.solved, lineWidth: 1.4)
                case .never:
                    Circle().strokeBorder(tile.harnessOnly ? ChatInk.warning : BenchTone.ring, lineWidth: 1.2)
                    Image(systemName: tile.harnessOnly ? "exclamationmark" : "xmark").font(.system(size: size * 0.44, weight: .semibold))
                        .foregroundStyle(tile.harnessOnly ? ChatInk.warning : ChatInk.secondary)
                case .none:
                    if tile.left != nil { Text("–").foregroundStyle(ChatInk.secondary) } else { Circle().fill(BenchTone.ring).frame(width: 3.5, height: 3.5) }
                }
            }
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}

/// What the marks mean, once under the table: only those that are in it.
private struct BenchLegend: View {
    let table: BenchTable

    var body: some View {
        let tiles = table.tasks.flatMap { task in table.columns.map { table.tile(task, $0) } }
        let entries: [(BenchTile?, String)] = [(tiles.first { $0.state == .solved }, tiles.contains { $0.runs.count > 1 } ? "Solved every time" : "Solved"), (tiles.first { $0.state == .sometimes }, "Sometimes"),
                                               (tiles.first { $0.state == .never && !$0.harnessOnly }, tiles.contains { $0.runs.count > 1 } ? "Never" : "Not solved"), (tiles.first(where: \.harnessOnly), "The harness failed by itself")]
        HStack(spacing: 14) {
            ForEach(entries.compactMap { entry in entry.0.map { ($0, entry.1) } }, id: \.1) { tile, words in
                HStack(spacing: 5) { BenchTileMark(tile: tile, size: 12); Text(words) }
            }
        }
        .font(.caption).foregroundStyle(ChatInk.secondary)
        .accessibilityHidden(true)
    }
}

/// The run under way, as the tasks' page needs it.
struct BenchNow {
    var phase: BenchCoordinator.Phase
    var current: BenchRunner.Cell?
    var live = BenchLive()
    var pausing = false
    /// The model that is loaded or warmed up, before a cell is under way.
    var model: String?
    /// Seconds the rest will take, about. Nil while that is not known.
    var left: Double?

    static func headline(_ now: BenchNow, _ result: BenchResult, tasks: [String: BenchTask]) -> String {
        let model = now.current?.model ?? now.model
        let on = result.matrix ? model.map { " on \($0)" } ?? "" : ""
        return switch now.phase {
        case .checking: "Checking the Mac and the sandbox"
        case .loading: "Loading \(model ?? result.setup.model)"
        case .warming(let name): "Warming up \(name)" + on
        case .waiting: "Waiting for \(result.setup.engine) to finish other requests"
        case .running: now.current.map { "\($0.harness.name) is at “\(BenchGrid.name($0.task.id, tasks))”" + on } ?? "Running"
        case .stopping: "Stopping"
        default: "Benchmark"
        }
    }
}

/// The page that says where a model solves the tasks and where not: a table of tasks against models or harnesses, and beside
/// it, for the mark that is chosen, why.
struct BenchTasksView: View {
    let result: BenchResult
    var installed: [String: String] = [:]
    var tasks: [String: BenchTask] = [:]
    var now: BenchNow?
    var notes: (BenchRun) -> BenchNotes? = { _ in nil }
    /// Opens a run's sheet, with every figure.
    var select: (BenchRun) -> Void = { _ in }
    var useTitle: (String) -> String? = { _ in nil }
    var use: (String) -> Void = { _ in }
    var origins: String?
    /// Runs what was left out after a warm-up that failed. Nil where nothing was, or can't be.
    var anyway: (() -> Void)?
    var words = BenchTaskHead.standard

    struct Chosen: Equatable { var task: String, column: String }
    @State var by = BenchTable.By.models
    @State var only: String?
    /// Nil: what differs first, and as they run while they do.
    @State var order: BenchTable.Order?
    @State var chosen: Chosen?
    @State var run: String?
    @State private var opened: Set<String> = []
    /// Whether the pane was closed, until the next mark that is chosen.
    @State private var closed = false
    @FocusState private var focused: Bool

    /// One model with several harnesses has a column for each harness: there is only one way to turn it.
    private var columnsAre: BenchTable.By { result.matrix ? by : result.harnesses.count > 1 ? .harnesses : .models }
    private var table: BenchTable { BenchTable(result, by: columnsAre, only: only, order: order ?? (now == nil ? .differ : .suite), words: words) }

    var body: some View {
        let table = table
        GeometryReader { space in
            let found = closed ? nil : picked(table), layout = BenchTasksLayout.make(width: space.size.width, columns: table.columns.count, paned: found != nil)
            // Beside the table it opens by itself. Under it, where it takes the table's room, with the first mark that is chosen.
            let picked = layout.beside || chosen != nil ? found : nil
            // In a low window the pane under the table takes the room of what else stands over it: the chosen row stays in view.
            let tight = picked != nil && !layout.beside && space.size.height < 640
            VStack(alignment: .leading, spacing: 0) {
                head(table, space.size, tight: tight)
                Divider()
                if layout.beside {
                    HStack(alignment: .top, spacing: 0) {
                        list(table, layout, picked, tight: false)
                        Divider()
                        if let picked { pane(table, picked).frame(width: max(BenchTasksLayout.pane, min(420, space.size.width - layout.width(columns: table.columns.count) - BenchTasksLayout.margin * 2 - 24))) }
                    }
                } else {
                    // Under the table, each with its own scroll: a mark at the table's end still shows why at once.
                    list(table, layout, picked, tight: tight).frame(maxHeight: .infinity)
                    if let picked {
                        Divider()
                        pane(table, picked).frame(height: max(150, space.size.height * 0.4))
                    }
                }
            }
        }
        .background(ChatColumn.page)
        .onChange(of: result.id) { chosen = nil; run = nil; opened = []; closed = false; only = nil }
    }

    // MARK: Above the table

    @ViewBuilder private func head(_ table: BenchTable, _ space: CGSize, tight: Bool) -> some View {
        let wide = space.width >= 720
        VStack(alignment: .leading, spacing: 5) {
            if let now {
                Text(BenchNow.headline(now, result, tasks: tasks)).font(.title3.weight(.semibold)).fixedSize(horizontal: false, vertical: true)
                ProgressView(value: Double(min(result.done, result.runnable)), total: Double(max(result.runnable, 1)))
                quiet("\(result.done) of \(result.runnable) runs" + (now.left.map { " · about \(BenchWindowModel.rounded($0)) left" } ?? "") + (now.pausing ? " · pauses after this run" : "")
                      + " · \(result.setup.engine) is reserved meanwhile. The window can be closed.")
            } else {
                if result.suite.own {
                    OwnResultNote(result: result)
                    if let origins { quiet(origins) }
                } else if let best = BenchBest.kept(result) {
                    Text(best.line).font(.title3.weight(.semibold)).fixedSize(horizontal: false, vertical: true)
                    if !best.note.isEmpty, !tight { quiet(best.note) }
                }
                let left = BenchAdvisor.leftOut(result), told = tight ? [] : left.filter(result.says)
                if !tight { BenchFacts(result: result, installed: installed, brief: space.height < 620, anyway: told.isEmpty ? nil : anyway) }
                ForEach(BenchAdvisor.dead(result)) { item in
                    Label(item.line ?? item.text, systemImage: "exclamationmark.triangle").font(.callout).foregroundStyle(ChatInk.warning).fixedSize(horizontal: false, vertical: true)
                        .help(item.text)
                }
                ForEach(left.filter { item in !told.contains { $0.id == item.id } }) { item in
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Label(item.line ?? item.text, systemImage: "minus.circle").font(.callout).foregroundStyle(ChatInk.warning).fixedSize(horizontal: false, vertical: true)
                        // One button runs all that was left out: it stands at the first place that says so.
                        if let anyway, told.isEmpty { BenchAnyway(run: anyway) }
                    }
                }
            }
            controls(table, wide: wide).padding(.top, tight ? 2 : 6)
        }
        .padding(.horizontal, BenchTasksLayout.margin).padding(.top, tight ? 10 : 14).padding(.bottom, tight ? 8 : 12)
    }
    @ViewBuilder private func controls(_ table: BenchTable, wide: Bool) -> some View {
        let several = result.matrix && result.harnesses.count > 1
        HStack(spacing: 10) {
            if several {
                Picker("Columns", selection: Binding(get: { by }, set: { by = $0; only = nil; chosen = nil; run = nil })) {
                    Text("Models").tag(BenchTable.By.models)
                    Text("Harnesses").tag(BenchTable.By.harnesses)
                }
                .pickerStyle(.segmented).labelsHidden().fixedSize()
                .help("What the table's columns are")
                Picker(by == .models ? "Harness" : "Model", selection: Binding(get: { only ?? "" }, set: { only = $0.isEmpty ? nil : $0; run = nil })) {
                    Text(by == .models ? "All Harnesses" : "All Models").tag("")
                    Divider()
                    if by == .models { ForEach(result.harnesses, id: \.id) { Text($0.name).tag($0.id) } } else { ForEach(result.models, id: \.self) { Text($0).tag($0) } }
                }
                .labelsHidden().fixedSize(horizontal: wide, vertical: true)
                .help(by == .models ? "The harness whose runs count" : "The model whose runs count")
            }
            Picker("Order", selection: Binding(get: { order ?? (now == nil ? .differ : .suite) }, set: { order = $0 })) {
                ForEach(BenchTable.Order.allCases.filter { $0 != .ability || !result.suite.own }, id: \.self) { Text($0.title).tag($0) }
            }
            .labelsHidden().fixedSize(horizontal: wide, vertical: true)
            .help("The order of the tasks")
            Spacer(minLength: 0)
        }
    }

    // MARK: The table

    private func visible(_ table: BenchTable) -> [String] { table.groups.filter { !$0.folded || opened.contains($0.id) }.flatMap(\.tasks) }
    /// The mark whose reason is shown: the one chosen, the cell under way, or the hardest that failed.
    private func picked(_ table: BenchTable) -> (task: String, column: BenchTable.Column)? {
        if let chosen, let column = table.columns.first(where: { $0.id == chosen.column }), table.tasks.contains(chosen.task) { return (chosen.task, column) }
        if let cell = now?.current, let column = table.columns.first(where: { $0.id == (columnsAre == .models ? cell.model : cell.harness.id) }) { return (cell.task.id, column) }
        return now == nil ? table.first : nil
    }
    private func running(_ task: String, _ column: BenchTable.Column) -> Bool {
        guard let cell = now?.current, cell.task.id == task else { return false }
        return (column.model == nil || column.model == cell.model) && (column.harness == nil || column.harness == cell.harness.id)
    }

    private func list(_ table: BenchTable, _ layout: BenchTasksLayout, _ picked: (task: String, column: BenchTable.Column)?, tight: Bool) -> some View {
        // The columns' names stay where they are while the rows go by, but where the table also scrolls sideways, with them.
        let pinned = table.columns.count > 1 && !layout.scrolls
        return VStack(alignment: .leading, spacing: 0) {
            if pinned { columns(table, layout, totals: !tight).padding(.horizontal, BenchTasksLayout.margin).padding(.top, 12) }
            rows(table, layout, picked, headed: table.columns.count > 1 && !pinned, tight: tight)
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Tasks against " + (columnsAre == .models ? "models" : "harnesses"))
    }
    private func rows(_ table: BenchTable, _ layout: BenchTasksLayout, _ picked: (task: String, column: BenchTable.Column)?, headed: Bool, tight: Bool) -> some View {
        ScrollViewReader { reader in
            ScrollView(layout.scrolls ? [.vertical, .horizontal] : .vertical) {
                VStack(alignment: .leading, spacing: 0) {
                    if headed { columns(table, layout, totals: !tight) }
                    ForEach(table.groups) { group in
                        title(group)
                        if !group.folded || opened.contains(group.id) {
                            ForEach(group.tasks, id: \.self) { task in row(task, table, layout, picked, group).id(task) }
                        }
                    }
                    BenchLegend(table: table).padding(.top, 14)
                }
                .padding(.horizontal, BenchTasksLayout.margin).padding(.top, headed || table.columns.count == 1 ? 12 : 0).padding(.bottom, 12)
                .frame(maxWidth: layout.scrolls ? nil : .infinity, alignment: .leading)
            }
            .focusable().focused($focused).focusEffectDisabled()
            .onKeyPress(keys: [.upArrow, .downArrow, .leftArrow, .rightArrow]) { press in
                guard let next = Self.step(from: picked.map { Chosen(task: $0.task, column: $0.column.id) }, press.key, rows: visible(table), columns: table.columns.map(\.id)) else { return .ignored }
                choose(next)
                reader.scrollTo(next.task)
                return .handled
            }
            // The pane that opens under the table takes room from it: the row it is about stays in view.
            .onChange(of: chosen) { _, now in
                guard !layout.beside, let task = now?.task else { return }
                Task { @MainActor in reader.scrollTo(task, anchor: .center) }
            }
            .onKeyPress(.escape) {
                guard picked != nil else { return .ignored }
                close()
                return .handled
            }
            .onKeyPress(.return) {
                guard let picked, let run = explained(table.tile(picked.task, picked.column)) else { return .ignored }
                select(run)
                return .handled
            }
        }
    }
    /// The mark an arrow key goes to: the next of its row or column, and none past the table's edge.
    static func step(from: Chosen?, _ key: KeyEquivalent, rows: [String], columns: [String]) -> Chosen? {
        guard !rows.isEmpty, !columns.isEmpty else { return nil }
        guard let from, let row = rows.firstIndex(of: from.task), let column = columns.firstIndex(of: from.column) else { return Chosen(task: rows[0], column: columns[0]) }
        let (down, right) = switch key {
        case .upArrow: (-1, 0)
        case .downArrow: (1, 0)
        case .leftArrow: (0, -1)
        case .rightArrow: (0, 1)
        default: (0, 0)
        }
        guard rows.indices.contains(row + down), columns.indices.contains(column + right), (down, right) != (0, 0) else { return nil }
        return Chosen(task: rows[row + down], column: columns[column + right])
    }
    private func choose(_ next: Chosen) { chosen = next; run = nil; closed = false }
    private func close() { chosen = nil; run = nil; closed = true }

    private func columns(_ table: BenchTable, _ layout: BenchTasksLayout, totals: Bool) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .bottom, spacing: 0) {
                Color.clear.frame(width: layout.name, height: 1)
                ForEach(table.columns) { column in
                    VStack(spacing: 1) {
                        Text(column.top.isEmpty ? " " : column.top).font(.caption).foregroundStyle(ChatInk.secondary).lineLimit(1).minimumScaleFactor(0.75)
                        Text(column.bottom).font(.callout.weight(.semibold)).lineLimit(1).minimumScaleFactor(0.7)
                        if !column.note.isEmpty { Text(column.note).font(.caption).foregroundStyle(ChatInk.secondary).lineLimit(1).minimumScaleFactor(0.75) }
                    }
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(width: layout.cell - 6).frame(width: layout.cell)
                    .help(column.full)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(column.full + ". " + spoken(column, table)).accessibilityAddTraits(.isHeader)
                }
            }
            .padding(.bottom, 7)
            Divider()
            if totals {
                total(table.columns.contains { column in table.tasks.contains { table.tile($0, column).runs.count > 1 } } ? "Solved every time, of \(table.tasks.count)" : "Solved, of \(table.tasks.count)", layout) { column in
                    Text("\(table.solved(column))").font(.callout.weight(.semibold).monospacedDigit())
                } table: { table }
                .padding(.top, 7)
                total("Time per solved task", layout) { column in
                    Text(Self.brief(table.perSolved(column))).font(.caption.monospacedDigit()).foregroundStyle(ChatInk.secondary).lineLimit(1).minimumScaleFactor(0.7)
                } table: { table }
                .help("The time of every run, those that failed too, over the tasks solved")
                .padding(.top, 2).padding(.bottom, 7)
                Divider()
            }
        }
    }
    private func total(_ words: String, _ layout: BenchTasksLayout, @ViewBuilder _ value: @escaping (BenchTable.Column) -> some View, table: () -> BenchTable) -> some View {
        HStack(spacing: 0) {
            Text(words).font(.callout).foregroundStyle(ChatInk.secondary).lineLimit(1).minimumScaleFactor(0.85).frame(width: layout.name, alignment: .leading)
            ForEach(table().columns) { value($0).frame(width: layout.cell) }
        }
        // Each column's heading says it with its name.
        .accessibilityHidden(true)
    }
    private func spoken(_ column: BenchTable.Column, _ table: BenchTable) -> String {
        "Solved \(table.solved(column)) of \(table.tasks.count) tasks" + (table.perSolved(column).map { ", \(BenchFormat.duration($0)) for each" } ?? "")
    }
    /// "7 min", "42 s", "1.4 h": a duration that a narrow column has room for.
    static func brief(_ seconds: Double?) -> String {
        guard let seconds, seconds.isFinite else { return "–" }
        if seconds < 90 { return "\(Int(seconds.rounded())) s" }
        return seconds < 5400 ? "\(Int((seconds / 60).rounded())) min" : String(format: "%.1f h", seconds / 3600)
    }

    @ViewBuilder private func title(_ group: BenchTable.Group) -> some View {
        let folded = group.folded && !opened.contains(group.id), count = "\(group.tasks.count) \(group.tasks.count == 1 ? "task" : "tasks")"
        SwiftUI.Group {
            if group.folded {
                Button { if folded { opened.insert(group.id) } else { opened.remove(group.id) } } label: {
                    HStack(spacing: 5) {
                        Image(systemName: "chevron.right").font(.system(size: 9, weight: .semibold)).rotationEffect(.degrees(folded ? 0 : 90))
                        Text("\(group.title) · \(count)")
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain).accessibilityValue(folded ? "Closed" : "Open")
            } else {
                Text(group.title).accessibilityAddTraits(.isHeader)
            }
        }
        .font(.subheadline.weight(.semibold)).foregroundStyle(ChatInk.secondary).padding(.top, 13).padding(.bottom, 4)
    }

    private func row(_ task: String, _ table: BenchTable, _ layout: BenchTasksLayout, _ picked: (task: String, column: BenchTable.Column)?, _ group: BenchTable.Group) -> some View {
        HStack(spacing: 0) {
            Text(BenchGrid.name(task, tasks)).font(.callout).lineLimit(2).fixedSize(horizontal: false, vertical: true).padding(.vertical, 3)
                .frame(width: layout.name - 10, alignment: .leading).padding(.trailing, 10)
                .help(BenchGrid.name(task, tasks)).accessibilityHidden(true)
            ForEach(table.columns) { column in
                cell(task, column, table.tile(task, column), layout, chosen: picked?.task == task && picked?.column.id == column.id)
            }
            // One column is a list: what a cell can't say stands beside it.
            if table.columns.count == 1, let column = table.columns.first {
                let tile = table.tile(task, column)
                // With the pane beside it there is room for the reason in a few words, and the pane has the sentence.
                let why = tile.runs.count == 1 && !layout.beside ? BenchWhy.line(tile.runs[0]) ?? "" : BenchWhy.reasons(tile.runs)
                Text(table.gone(column) ? "" : tile.left ?? (tile.state == .solved ? Self.brief(BenchStats.median(tile.runs.map(\.wall))) : why.prefix(1).uppercased() + why.dropFirst()))
                    .font(.callout).foregroundStyle(ChatInk.secondary).lineLimit(2).padding(.leading, 6).accessibilityHidden(true)
            }
        }
        .frame(minHeight: 28)
    }
    private func cell(_ task: String, _ column: BenchTable.Column, _ tile: BenchTile, _ layout: BenchTasksLayout, chosen: Bool) -> some View {
        let running = running(task, column), empty = tile.runs.isEmpty && !running
        return Button {
            choose(Chosen(task: task, column: column.id))
            focused = true
        } label: {
            HStack(spacing: 4) {
                BenchTileMark(tile: tile, running: running)
                if layout.counts {
                    Text(empty || running && tile.runs.isEmpty ? "" : tile.count).font(.caption.monospacedDigit()).foregroundStyle(ChatInk.secondary).lineLimit(1).fixedSize().frame(width: 29, alignment: .leading)
                }
            }
            .frame(width: layout.cell - 4, height: 25)
            .background(chosen ? AnyShapeStyle(Color.accentColor.opacity(0.18)) : AnyShapeStyle(.clear), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
            .overlay { if chosen { RoundedRectangle(cornerRadius: 6, style: .continuous).strokeBorder(Color.accentColor.opacity(focused ? 1 : 0.6), lineWidth: focused ? 1.6 : 1.1) } }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain).focusable(false)
        .disabled(empty)
        .frame(width: layout.cell)
        .help(running ? "Running" : column.full + ": " + tile.whole)
        .accessibilityLabel("\(BenchGrid.name(task, tasks)), \(column.full)")
        .accessibilityValue(running ? "Running" : tile.whole)
        .accessibilityAddTraits(chosen ? .isSelected : [])
    }

    // MARK: Why

    /// The run whose reason is shown: the one clicked, else the first that failed, else the first.
    private func explained(_ tile: BenchTile) -> BenchRun? {
        tile.runs.first { result.cell(of: $0) == run } ?? tile.runs.first { $0.outcome != .passed } ?? tile.runs.first
    }

    private func pane(_ table: BenchTable, _ picked: (task: String, column: BenchTable.Column)) -> some View {
        let tile = table.tile(picked.task, picked.column), at = running(picked.task, picked.column), shown = explained(tile)
        return ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                HStack(alignment: .top, spacing: 8) {
                    BenchTaskHead(task: picked.task, tasks: tasks, words: words)
                    Spacer(minLength: 0)
                    Button("Close", systemImage: "xmark", action: close).labelStyle(.iconOnly).buttonStyle(.borderless).foregroundStyle(ChatInk.secondary)
                        .help("Closes this. Click a mark to see why again.")
                }
                Divider()
                if at, let now, run == nil {
                    BenchLiveSteps(now: now)
                    if !tile.runs.isEmpty { Divider() }
                }
                if !tile.runs.isEmpty {
                    VStack(alignment: .leading, spacing: 6) {
                        ViewThatFits(in: .horizontal) {
                            HStack(alignment: .firstTextBaseline) { Text(picked.column.full).font(.headline); Spacer(minLength: 8); Text(tile.words).font(.subheadline).foregroundStyle(ChatInk.secondary) }
                            VStack(alignment: .leading, spacing: 2) { Text(picked.column.full).font(.headline).lineLimit(1).truncationMode(.middle); Text(tile.words).font(.subheadline).foregroundStyle(ChatInk.secondary) }
                        }
                        runs(tile, shown)
                    }
                    if let shown, !(at && run == nil) {
                        BenchExplained(run: shown, notes: notes)
                        HStack {
                            Button("All Figures…") { select(shown) }.help("The run's time, tokens, tools and settings, and its folder")
                            if shown.outcome == .passed, let title = useTitle(shown.harness) { Button(title) { use(shown.harness) } }
                        }
                        .controlSize(.small)
                    }
                }
            }
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .background(ChatColumn.tone(NSColor(white: 0.975, alpha: 1), NSColor(white: 1, alpha: 0.03)))
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Why")
    }
    /// A row for each harness, or each model, with a mark for each of its runs.
    private func runs(_ tile: BenchTile, _ shown: BenchRun?) -> some View {
        let shorts = BenchModelName.shorts(result.models)
        var rows: [(name: String, runs: [BenchRun])] = []
        for run in tile.runs {
            let name = columnsAre == .models ? result.name(of: run.harness) : shorts[result.model(of: run)] ?? result.model(of: run)
            if rows.last?.name == name { rows[rows.count - 1].runs.append(run) } else { rows.append((name, [run])) }
        }
        return VStack(spacing: 1) {
            ForEach(rows, id: \.name) { row in
                let here = shown.map { shown in row.runs.contains { result.cell(of: $0) == result.cell(of: shown) } } ?? false
                HStack(spacing: 8) {
                    Text(row.name).font(.callout.weight(here ? .medium : .regular)).lineLimit(1)
                    Spacer(minLength: 4)
                    Text(BenchFormat.duration(BenchStats.median(row.runs.map(\.wall)))).font(.subheadline.monospacedDigit()).foregroundStyle(ChatInk.secondary)
                    HStack(spacing: 4) {
                        ForEach(row.runs, id: \.repeat) { item in
                            let one = BenchTile(runs: [item]), chosen = shown.map { result.cell(of: $0) == result.cell(of: item) } ?? false
                            Button { run = result.cell(of: item) } label: {
                                BenchTileMark(tile: one, size: 14).overlay { if chosen { Circle().inset(by: -2.2).stroke(Color.accentColor, lineWidth: 1.5) } }.contentShape(Rectangle())
                            }
                            .buttonStyle(.plain).focusable(false)
                            .help(BenchCellMark.detail(item))
                            .accessibilityLabel("\(row.name), run \(item.repeat)").accessibilityValue(item.outcome == .passed ? "Solved" : BenchWhy.line(item) ?? "").accessibilityAddTraits(chosen ? .isSelected : [])
                        }
                    }
                    .frame(minWidth: 50, alignment: .trailing)
                }
                .padding(.horizontal, 7).frame(minHeight: 25)
                .background(here && rows.count > 1 ? AnyShapeStyle(ChatColumn.well) : AnyShapeStyle(.clear), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                .contentShape(Rectangle())
                .onTapGesture { if let item = row.runs.first(where: { $0.outcome != .passed }) ?? row.runs.first { run = result.cell(of: item) } }
            }
        }
        .padding(.horizontal, -7)
    }
    private func quiet(_ words: String) -> some View { Text(words).font(.callout).foregroundStyle(ChatInk.secondary).fixedSize(horizontal: false, vertical: true) }
}

/// A run explained, with what was kept of it read as it is shown.
private struct BenchExplained: View {
    let run: BenchRun
    let notes: (BenchRun) -> BenchNotes?
    @State private var kept: (id: String, notes: BenchNotes?)?

    var body: some View {
        let id = run.id + run.nonce
        BenchRunWhy(run: run, notes: kept?.id == id ? kept?.notes : nil).id(id)
            .onAppear { kept = (id, notes(run)) }
            .onChange(of: id) { kept = (id, notes(run)) }
    }
}

/// The run under way: how long it has worked, and its newest steps.
private struct BenchLiveSteps: View {
    let now: BenchNow

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 7) {
                ProgressView().controlSize(.mini)
                Text("\(now.current?.harness.name ?? "The harness") is at work").font(.headline)
            }
            Text([BenchFormat.duration(now.live.elapsed), now.live.calls.map { BenchWhy.count($0, "request") }, now.live.harnessMemory.map { BenchFormat.memory($0) + " of memory" }].compactMap(\.self).joined(separator: " · "))
                .font(.subheadline.monospacedDigit()).foregroundStyle(ChatInk.secondary)
            if now.live.steps.isEmpty {
                Text(now.current?.harness.summarizes == true ? "\(now.current?.harness.name ?? "It") says what it did only as it ends." : "Waiting for the first step…").font(.callout).foregroundStyle(ChatInk.secondary)
            }
            ForEach(Array(now.live.steps.enumerated()), id: \.offset) { BenchStepRow(step: $0.element) }
        }
    }
}

struct BenchAnyway: View {
    let run: () -> Void
    var body: some View { Button("Run It Anyway", action: run).controlSize(.small).help("Runs its tasks all the same, into this result") }
}

/// The facts of a result in a line or two: its tasks, repeats, day and Mac, whether it ran by the standard rules, and what
/// went wrong with it.
struct BenchFacts: View {
    let result: BenchResult
    var installed: [String: String] = [:]
    /// Without the sentence on what Preview means, which the facts name: in a low window the table needs the room.
    var brief = false
    /// Runs what was left out, where the result's problem is that nothing else ran.
    var anyway: (() -> Void)?

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(facts).foregroundStyle(ChatInk.secondary).fixedSize(horizontal: false, vertical: true)
                if let standing = BenchProvenance.standing(result, installed: installed) { BenchStandingMark(standing: standing) }
            }
            if !brief, result.suite.isPreview(installed: installed) {
                Label("Preview: how hard these tasks are is still being checked against real models. Read this as a first look.", systemImage: "flask")
                    .foregroundStyle(ChatInk.secondary).fixedSize(horizontal: false, vertical: true)
            }
            if let problem = result.problem, result.state != .finished {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Label(problem, systemImage: "exclamationmark.triangle").foregroundStyle(ChatInk.warning).fixedSize(horizontal: false, vertical: true)
                    if let anyway { BenchAnyway(run: anyway) }
                }
            }
        }
        .font(.callout)
    }
    private var facts: String {
        // Tasks this Mac could not run are not in the figures: say how many did.
        let ran = result.suite.tasks.count - Set(result.skipped.map(\.task)).intersection(result.suite.tasks).count
        let tasks = ran < result.suite.tasks.count ? "\(ran) of \(result.suite.tasks.count) tasks" : "\(result.suite.tasks.count) tasks"
        var parts = ["\(result.suite.label) · \(tasks)" + (result.suite.own ? "" : " · v\(result.suite.version)")
                        + (result.suite.isPreview(installed: installed) ? " · Preview" : ""),
                     "\(result.settings.repeats) \(result.settings.repeats == 1 ? "repeat" : "repeats")"
                        + (result.settings.patience == 1 ? "" : " · " + result.patienceWords)
                        + (result.settings.closeCalls.map { " (close calls \(result.settings.repeats + BenchPlan.closeCallRepeats), \($0.count) tasks)" } ?? ""),
                     result.started.formatted(date: .abbreviated, time: .shortened),
                     "\(result.mac.chip), \(result.mac.memoryGB) GB"]
        if result.state == .paused { parts.append("Paused") }
        if result.state == .stopped { parts.append("Stopped") }
        if result.state == .running { parts.append("Interrupted") }
        if result.hot { parts.append("The Mac ran hot") }
        return parts.joined(separator: " · ")
    }
}
