import SwiftUI

// What a project gives each of its chats, and one sets once: Instructions, Keep to This Folder, Network, Check After Each
// Turn and Launch Options. They stand in a popover of the project's page, one line each with what is set, and a click on a line
// opens its sheet over the window.

/// A line of the popover.
struct ProjectSetting: Equatable, Identifiable {
    enum Kind: String, Equatable { case instructions, fence, network, check, options }
    var kind: Kind
    var title: String
    var symbol: String
    var value: String
    /// The value is a command.
    var command = false
    /// A second line: what stands in the way, or what else there is to know.
    var note: String?
    var warns = false
    /// Nothing to open: the harness can't.
    var fixed = false
    var help = ""
    var id: Kind { kind }

    /// The lines for the selected project. The chats without a project have no folder of the person's for instructions and
    /// a check to be about.
    @MainActor static func all(_ state: PickerState) -> [ProjectSetting] {
        let loose = LooseChats.is(state.path)
        let fence = fence(name: state.harness.name, availability: Fence.availability(state.tool), setting: state.fence(for: state.path),
                          terminal: state.chatPlace == .terminal)
        let known = state.networks.of(state.path)
        let network = network(known.network, doubted: known.doubted, blocked: known.network.blocked ?? state.network.newChat.blocked, terminal: state.chatPlace == .terminal)
        return [loose ? nil : instructions(state), fence, loose ? nil : network, loose ? nil : check(state.check(for: state.path)), options(state)].compactMap { $0 }
    }

    @MainActor private static func instructions(_ state: PickerState) -> ProjectSetting {
        let line = state.instructions.summary(state.path).map { InstructionsRow.line($0) }
        return ProjectSetting(kind: .instructions, title: "Instructions", symbol: "doc.text", value: line?.text ?? "", note: line?.note,
                              warns: line?.sign == .misses, help: line?.help ?? "")
    }
    /// `name`: the harness's. `terminal`: new chats open in Terminal.
    static func fence(name: String, availability: Fence.Availability, setting: Fence.Setting, terminal: Bool = false) -> ProjectSetting {
        var row = ProjectSetting(kind: .fence, title: "Keep to This Folder", symbol: Fence.lockSymbol,
                                 value: setting.choice == .off ? "Off" : setting.choice == .keep ? "On" : "On · doesn’t ask",
                                 help: setting.on ? "Chats change files only in this folder and in temporary folders" : "Chats can read and change whatever you can")
        switch availability {
        case .gateway(let why):
            (row.value, row.note, row.fixed, row.help) = ("Not available", "\(name) runs its tools outside the chat", true, why)
        case .pending(let why):
            (row.value, row.note, row.fixed, row.help) = ("Not available", why, true, "\(name) cannot be kept to a folder")
        case .firstStart(let what): if setting.on { (row.note, row.warns) = (what, true) }
        case .available: if setting.on, terminal { (row.note, row.warns) = ("Chats that open in Terminal can’t be kept to a folder", true) }
        }
        return row
    }
    /// `blocked`: new chats start with Block Internet, by the project's word or by Settings'.
    @MainActor static func network(_ network: ProjectNetwork, doubted: Bool = false, blocked: Bool, terminal: Bool = false) -> ProjectSetting {
        let off = network.off.count
        var row = ProjectSetting(kind: .network, title: "Network", symbol: "arrow.up.arrow.down.circle",
                                 value: blocked ? "Blocked" : off == 0 ? "Open" : off == 1 ? "1 site blocked" : "\(off) sites blocked",
                                 help: blocked ? "New chats reach only this Mac and the model on it" : "What new chats can reach")
        if doubted { (row.note, row.warns) = (NetworkWords.doubt.title, true) }
        else if terminal, blocked || off > 0 { (row.note, row.warns) = ("Chats that open in Terminal can’t be kept off the internet or a site", true) }
        return row
    }
    /// Off is a check that was removed.
    static func check(_ check: ProjectCheck?) -> ProjectSetting {
        let runs = check?.on == true
        return ProjectSetting(kind: .check, title: CheckSheet.title, symbol: "checkmark.seal", value: check.map { $0.on ? $0.command : "Off" } ?? "None", command: runs,
                              note: runs && check.map { $0.tries > 0 } == true ? "Sends failures back by itself" : nil,
                              help: runs ? "Runs this command after each turn that changed files" : "A command, such as npm test, that says after each turn whether the project still works")
    }
    @MainActor private static func options(_ state: PickerState) -> ProjectSetting {
        let text = state.optionsText
        return ProjectSetting(kind: .options, title: "Launch Options", symbol: "slider.horizontal.3", value: text.isEmpty ? "None" : text, command: !text.isEmpty,
                              help: text.isEmpty ? "Extra arguments for \(state.harness.name) in this project, such as a permission mode"
                                  : "\(state.harness.name) starts in this project with: \(text)")
    }
}

/// The popover under Project Settings….
struct ProjectSettingsPanel: View {
    let state: PickerState
    /// Closes the popover, then opens the line's sheet: a sheet can't hang on a popover that closes.
    let open: (ProjectSetting.Kind) -> Void

    var body: some View {
        let rows = ProjectSetting.all(state)
        VStack(alignment: .leading, spacing: 0) {
            Text("In every chat of \(state.selected?.name ?? "this project")").font(.system(size: 12, weight: .semibold)).lineLimit(1).truncationMode(.middle)
                .padding(.horizontal, 14).padding(.top, 12).padding(.bottom, 5).accessibilityAddTraits(.isHeader)
            ForEach(rows) { row in
                if row.id != rows.first?.id { Rectangle().fill(ChatColumn.line).frame(height: 1).padding(.horizontal, 14) }
                ProjectSettingRow(row: row) { open(row.kind) }
            }
        }
        .padding(.bottom, 6).frame(width: 400)
        .task(id: state.path) { state.refreshInstructions(state.path) }
    }
}

struct ProjectSettingRow: View {
    let row: ProjectSetting
    let open: () -> Void
    @State private var over = false

    var body: some View {
        Button(action: open) {
            HStack(alignment: .firstTextBaseline, spacing: 9) {
                Image(systemName: row.symbol).foregroundStyle(ChatInk.secondary).frame(width: 18).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text(row.title).fixedSize()
                        Spacer(minLength: 8)
                        Text(row.value).font(row.command ? .system(size: 12.5, design: .monospaced) : .system(size: 13))
                            .foregroundStyle(ChatInk.secondary).lineLimit(1).truncationMode(.middle)
                        Image(systemName: "chevron.right").font(.system(size: 10, weight: .semibold)).foregroundStyle(.tertiary).opacity(row.fixed ? 0 : 1)
                    }
                    if let note = row.note {
                        Text(note).font(.system(size: 11.5)).foregroundStyle(row.warns ? ChatInk.warning : ChatInk.secondary)
                            .multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
            .font(.system(size: 13)).padding(.horizontal, 8).padding(.vertical, 7)
            .background(over && !row.fixed ? ChatColumn.well : .clear, in: RoundedRectangle(cornerRadius: ChatRadius.row, style: .continuous))
            .padding(.horizontal, 6).contentShape(Rectangle())
        }
        .buttonStyle(ProjectRowStyle()).disabled(row.fixed)
        .onHover { over = $0 }
        .help(row.help)
        .accessibilityLabel(row.title).accessibilityValue([row.value, row.note].compactMap { $0 }.joined(separator: ". "))
    }
}
