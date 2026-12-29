import SwiftUI

// The harness of a project's next chats, chosen in a panel under its button.

/// What the panel lists, worked out apart from the views so that the checks can read it.
struct HarnessChoices: Equatable {
    struct Row: Equatable, Identifiable {
        var id: String
        var name: String
        /// At the end of the row: "Install…", or what it needs.
        var note = ""
        /// Under the name: why it can't be had here.
        var line: String?
        var chosen = false
        /// Why it can't be chosen. Nil when it can. One that is not installed can: choosing it shows how it is installed.
        var refusal: String?
        var installs = false
        var grey: Bool { refusal != nil || installs }
    }
    struct Group: Equatable, Identifiable {
        var title: String
        var rows: [Row]
        var id: String { title }
    }
    /// Those that are there. The ones used in the project come first.
    var groups: [Group]
    /// Behind More Harnesses…: not installed, and what can't run on the engine.
    var more: [Group]
    /// "6 to install", at the end of More Harnesses…
    var count: String {
        let new = more.flatMap(\.rows).filter(\.installs).count
        return new > 0 ? "\(new) to install" : more.isEmpty ? "" : "\(more.flatMap(\.rows).count) not available"
    }

    @MainActor init(_ state: PickerState) {
        self.init(harnesses: state.harnesses, chosen: state.tool, used: Set(state.chats.map(\.harness)), model: state.chosen, engine: state.engine.name)
    }
    /// `used`: the harnesses that ran in the project before. They come first, in the list's order, as the others do.
    init(harnesses all: [Harness], chosen: String, used: Set<String>, model: Model?, engine: String) {
        func row(_ harness: Harness) -> Row {
            var row = Row(id: harness.id, name: harness.name, chosen: harness.id == chosen)
            if !harness.unavailable.isEmpty {
                (row.refusal, row.line) = (harness.unavailable, harness.unavailable)
            } else if !harness.installed {
                (row.note, row.installs) = ("Install…", true)
            } else if harness.id != chosen, let floor = harness.minimum, let model, let limit = model.limit, limit < floor {
                row.note = "needs \(Catalog.size(floor))"
                row.refusal = "\(harness.name) needs a model with \(Catalog.size(floor)), and \(model.id) has \(Catalog.size(limit)). Choose a larger one first."
            }
            return row
        }
        let there = all.filter { $0.usable || $0.id == chosen }, mine = there.filter { used.contains($0.id) || $0.id == chosen }
        let others = there.filter { harness in !mine.contains { $0.id == harness.id } }
        // With one harness, or all of them used, a heading of its own would only say so.
        let split = mine.count > 1 && !others.isEmpty
        groups = [Group(title: split ? "Used Here" : "Harness", rows: (split ? mine : there).map(row)), Group(title: "Others", rows: split ? others.map(row) : [])].filter { !$0.rows.isEmpty }
        let left = all.filter { harness in !there.contains { $0.id == harness.id } }
        more = [Group(title: "Not Installed", rows: left.filter { !$0.installed && $0.unavailable.isEmpty }.map(row)),
                Group(title: "Not Available on \(engine)", rows: left.filter { !$0.unavailable.isEmpty }.map(row))].filter { !$0.rows.isEmpty }
    }

    /// The next row that can be chosen, for the arrow keys. Without a place yet it is the chosen one.
    func moved(_ spot: ChoiceSpot?, down: Int, open: Bool) -> ChoiceSpot? {
        func spots(_ groups: [Group]) -> [ChoiceSpot] { groups.flatMap(\.rows).filter { $0.refusal == nil }.map { ChoiceSpot(area: .harness, id: $0.id) } }
        let all = spots(groups) + (more.isEmpty ? [] : [ChoiceSpot(area: .more)]) + (open ? spots(more) : [])
        guard let spot, let at = all.firstIndex(of: spot) else {
            return groups.flatMap(\.rows).first { $0.chosen && $0.refusal == nil }.map { ChoiceSpot(area: .harness, id: $0.id) } ?? all.first
        }
        return all[min(max(at + down, 0), all.count - 1)]
    }
    func row(_ id: String) -> Row? { (groups + more).flatMap(\.rows).first { $0.id == id } }
}

/// The panel. A click chooses and closes it, as a menu does.
struct HarnessPanel: View {
    let state: PickerState
    let panels: ChoicePanels
    static let width: CGFloat = 300

    /// That the choice is the project's, under the list.
    static func holds(_ folder: String, starts: Bool = false) -> String {
        starts ? "New projects begin with it too." : LooseChats.is(folder) ? "The next new chat begins with it too." : "The next new chat in \(Project(path: folder).name) begins with it too."
    }

    var body: some View {
        let choices = HarnessChoices(state)
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 0) {
                list(choices.groups)
                if !choices.more.isEmpty {
                    ChoiceLook.line.padding(.vertical, 5).padding(.horizontal, 8)
                    ChoiceRow(name: panels.more ? "Fewer Harnesses" : "More Harnesses…", note: panels.more ? "" : choices.count, marked: panels.spot?.area == .more) { panels.more.toggle() }
                    if panels.more { list(choices.more).padding(.top, 4) }
                }
            }
            .padding(8)
            Text(Self.holds(state.path, starts: state.starts)).font(.system(size: 11.5)).foregroundStyle(ChatInk.secondary).fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, 16).padding(.bottom, 12)
        }
        .font(.system(size: 13))
        .frame(width: Self.width, alignment: .leading)
        .accessibilityElement(children: .contain).accessibilityLabel("Harness")
    }

    private func list(_ groups: [HarnessChoices.Group]) -> some View {
        ForEach(groups) { group in
            ChoiceLook.heading(group.title).padding(.top, group.id == groups.first?.id ? 0 : 6)
            ForEach(group.rows) { row in
                ChoiceRow(name: row.name, line: row.line, note: row.note, chosen: row.chosen, grey: row.grey, off: row.refusal != nil,
                          marked: panels.spot == .init(area: .harness, id: row.id)) { state.pick(harness: row.id) }
                    .help(row.refusal ?? (row.installs ? "Shows the command that installs \(row.name)" : row.name))
            }
        }
    }
}

extension PickerState {
    /// A harness chosen in the panel, which closes with it. How one that is missing is installed is said over the window.
    func pick(harness id: String) {
        drafts.panels.open = nil
        let first = starts && harness(id).usable
        pickHarness(id)
        // Before there is a project the choice is that of new projects too.
        if first { setDefaultHarness(id) }
    }
}
