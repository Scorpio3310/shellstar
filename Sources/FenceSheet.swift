import SwiftUI
import AppKit

/// The sheet that chooses whether a chat keeps to its folder: Off, keep, or keep and don't ask; the folders also
/// allowed; and a fold that says what works differently. A folder that is or holds the home folder has nothing to keep
/// a chat out of, so only Off is offered, and Save is off. The words here are the approved ones; where the picture and
/// the words differ, the picture wins.
struct FenceSheet: View {
    let state: PickerState
    var onSave: () -> Void = {}
    @Environment(\.dismiss) private var dismiss

    @State private var choice: Fence.Setting.Choice = .off
    @State private var also: [String] = []
    @State private var addError: String?
    @State private var unfolded = false
    @State private var loaded = false

    private var home: Bool { Fence.holdsHome(state.path) }
    private var name: String { state.selected?.name ?? URL(fileURLWithPath: state.path).lastPathComponent }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .firstTextBaseline) {
                Text(home ? "Home Folder" : "Keep to This Folder").font(.title2.bold())
                Spacer()
                Text(name).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
            }
            .padding(.bottom, 14)

            if home {
                Label {
                    Text("This folder holds your home folder, so there is nothing to keep the chat out of.")
                        .fixedSize(horizontal: false, vertical: true)
                } icon: {
                    Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                }
                .padding(.bottom, 14)
            }

            VStack(alignment: .leading, spacing: 12) {
                choiceRow(.off, "Off", "Chats can read and change whatever you can.")
                choiceRow(.keep, "Keep to this folder",
                          "Chats change files only here and in temporary folders. They can't read your keys, your other projects or the rest of your home folder.")
                choiceRow(.keepUnasked, "Keep to this folder, and don't ask",
                          "Edits and commands run without asking, because they can't leave the folder. Plans, questions, web pages and MCP tools still ask. In the Chat view only.")
            }

            if !home {
                alsoAllowed.padding(.top, 16)
                worksDifferently.padding(.top, 8)
            }

            Divider().padding(.vertical, 14)
            HStack {
                Text("Counts from a chat's next start.").font(.subheadline).foregroundStyle(.secondary)
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Save") { save() }.keyboardShortcut(.defaultAction).disabled(home)
            }
        }
        .padding(20)
        .frame(width: 460)
        .task {
            guard !loaded else { return }
            let setting = state.store.fence(for: state.path)
            choice = home ? .off : setting.choice
            also = setting.also
            loaded = true
        }
    }

    private func choiceRow(_ value: Fence.Setting.Choice, _ title: String, _ detail: String) -> some View {
        let dimmed = home && value != .off
        return Button {
            if !dimmed { choice = value }
        } label: {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Image(systemName: choice == value ? "largecircle.fill.circle" : "circle")
                    .foregroundStyle(choice == value ? Color.accentColor : Color.secondary)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                    Text(detail).font(.subheadline).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
                Spacer()
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(dimmed)
        .opacity(dimmed ? 0.4 : 1)
        .accessibilityAddTraits(choice == value ? [.isSelected] : [])
    }

    private var alsoAllowed: some View {
        VStack(alignment: .leading, spacing: 8) {
            ForEach(also, id: \.self) { folder in
                HStack(spacing: 8) {
                    Image(systemName: "folder").foregroundStyle(.secondary).accessibilityHidden(true)
                    Text(shortened(folder)).font(.system(.callout, design: .monospaced)).lineLimit(1).truncationMode(.middle)
                    Spacer(minLength: 8)
                    Button { also.removeAll { $0 == folder } } label: { Image(systemName: "minus.circle") }
                        .buttonStyle(.plain).foregroundStyle(.secondary)
                        .help("Stop allowing \(shortened(folder))")
                }
            }
            HStack {
                if let addError {
                    Label(addError, systemImage: "exclamationmark.triangle").font(.subheadline).foregroundStyle(.orange)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer()
                Button("Add Folder…") { add() }.controlSize(.small)
            }
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 8).fill(Color(nsColor: .quaternarySystemFill)))
        .disabled(choice == .off)
        .opacity(choice == .off ? 0.5 : 1)
    }

    private var worksDifferently: some View {
        DisclosureGroup(isExpanded: $unfolded) {
            VStack(alignment: .leading, spacing: 10) {
                row("Doesn't work", "git push, SSH, gh, sudo and Docker. Git's settings and hooks can't be changed.")
                row("Slower once", "Programs download their packages again the first time.")
                row("Swift packages", "Build only with --disable-sandbox.")
                row("Stays open", "The internet, unless Block Internet is on. Servers on this Mac, such as a database. And what the chat leaves in the folder: it runs with your rights when you run it.")
            }
            .padding(.top, 8)
        } label: {
            Text("What Works Differently").font(.callout)
        }
    }

    private func row(_ head: String, _ body: String) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Text(head).font(.subheadline.weight(.medium)).frame(width: 110, alignment: .leading)
            Text(body).font(.subheadline).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
    }

    private func add() {
        addError = nil
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.prompt = "Allow"
        guard panel.runModal() == .OK, let url = panel.url, let folder = projectFolder(url) else { return }
        // A folder that is or holds the home folder, or that holds the person's keys, cannot be opened to a chat.
        if Fence.holdsHome(folder) || Fence.looksLikeSecrets(folder) {
            addError = "\(URL(fileURLWithPath: folder).lastPathComponent) holds your keys, so it can't be opened to a chat."
            return
        }
        if !also.contains(folder) { also.append(folder) }
    }

    private func save() {
        try? state.store.setFence(state.path, Fence.Setting(choice, also: choice == .off ? [] : also))
        onSave()
        dismiss()
    }
}

extension Fence {
    /// Whether a folder the person would add beside the project is itself one that holds keys or settings the fence
    /// keeps closed — the home folder's `.ssh`, `.aws`, the app's own folders, and the like — so it is refused with a
    /// word rather than opened to a chat. A coarse check on the name; the profile is the true guard.
    static func looksLikeSecrets(_ folder: String) -> Bool {
        let path = real(folder)
        let shut = [".ssh", ".gnupg", ".aws", ".azure", ".kube", ".config/gh", ".config/gcloud", ".config/shellstar",
                    "Library/Keychains", ".omlx", ".codex", ".claude", ".pi", ".gnupg"]
        for home in Set([home, account]) {
            if shut.contains(where: { path == home + "/" + $0 || path.hasPrefix(home + "/" + $0 + "/") }) { return true }
        }
        return path.hasSuffix("/Library") || path.hasSuffix("/Library/Keychains")
    }
}
