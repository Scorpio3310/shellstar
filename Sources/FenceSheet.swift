import SwiftUI
import AppKit

/// The sheet that chooses whether a chat keeps to its folder: Off, keep, or keep and don't ask; the folders also
/// allowed; and a fold that says what works differently. A folder that is or holds the home folder has nothing to keep
/// a chat out of, so only Off is offered, and Save is off. The words here are the approved ones; where the picture and
/// the words differ, the picture wins.
struct FenceSheet: View {
    let state: PickerState
    @Environment(\.dismiss) private var dismiss

    /// The project's folder.
    private let path: String, tool: String
    @State private var choice: Fence.Setting.Choice
    @State private var also: [String]
    @State private var addError: String?
    @State private var unfolded: Bool

    /// The others are for the pictures: the sheet is the shown project's, in its harness, and its fold is shut.
    init(state: PickerState, path: String? = nil, tool: String? = nil, unfolded: Bool = false) {
        self.state = state
        self.path = path ?? state.path
        self.tool = tool ?? state.tool
        let setting = state.fence(for: self.path)
        _choice = State(initialValue: Fence.holdsHome(self.path) ? .off : setting.choice)
        _also = State(initialValue: setting.also)
        _unfolded = State(initialValue: unfolded)
    }

    private var home: Bool { Fence.holdsHome(path) }
    private var loose: Bool { LooseChats.is(path) }
    private var name: String { home ? "Home Folder" : URL(fileURLWithPath: path).lastPathComponent }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 0) {
                HStack(alignment: .firstTextBaseline) {
                    Text("Keep to This Folder").font(.title2.bold())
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
                    choiceRow(.off, "Files anywhere", "Chats can read and change whatever you can.")
                    choiceRow(.keep, ProjectSetting.only(loose),
                              "Chats change files only \(loose ? "in the folder that \(appName) keeps for them" : "here") and in temporary folders. They can't read your keys, your \(loose ? "projects" : "other projects") or the rest of your home folder.")
                    choiceRow(.keepUnasked, ProjectSetting.only(loose) + ", and don't ask",
                              "Edits and commands run without asking, because they can't leave the folder. Plans, questions, web pages and MCP tools still ask. In the Chat view only.")
                }

                if !home {
                    if case .firstStart(let what) = Fence.availability(tool), choice != .off {
                        Label {
                            Text(what).fixedSize(horizontal: false, vertical: true)
                        } icon: {
                            Image(systemName: "info.circle").foregroundStyle(.secondary)
                        }
                        .font(.subheadline).padding(.top, 12)
                    }
                    Text("Also Allowed").fontWeight(.semibold).padding(.top, 16).padding(.bottom, 7)
                    alsoAllowed
                    worksDifferently.padding(.top, 14)
                }
            }
            .padding(18)

            Divider()
            HStack(spacing: 8) {
                Text("Counts from a chat's next start.").font(.subheadline).foregroundStyle(.secondary)
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Save") { save() }.keyboardShortcut(.defaultAction).disabled(home)
            }
            .padding(.horizontal, 16).padding(.vertical, 14)
        }
        .frame(width: 538)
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
                HStack(spacing: 9) {
                    Image(systemName: "folder").foregroundStyle(.secondary).accessibilityHidden(true)
                    Text(shortened(folder)).font(.system(.callout, design: .monospaced)).lineLimit(1).truncationMode(.middle)
                    Spacer(minLength: 8)
                    Button { also.removeAll { $0 == folder } } label: { Image(systemName: "minus.circle") }
                        .buttonStyle(.plain).foregroundStyle(.secondary)
                        .help("Stop allowing \(shortened(folder))")
                        .accessibilityLabel("Stop Allowing \(shortened(folder))")
                }
                Divider()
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
        .padding(.horizontal, 11).padding(.vertical, 8)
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
                row("Stays open", (closesInternet ? "Servers" : "The internet, unless Block Internet is on. Servers")
                    + " on this Mac, such as a database. And what the chat leaves in the folder: it runs with your rights when you run it.")
                ForEach(Fence.differences(tool), id: \.head) { row($0.head, $0.body) }
            }
            .padding(.top, 8)
        } label: {
            Text("What Works Differently").fontWeight(.semibold)
        }
    }

    /// The fence keeps this harness off the internet, as its own sandbox does.
    private var closesInternet: Bool { Fence.harnesses[tool]?.offline == true }
    private func row(_ head: String, _ body: String) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Text(head).font(.subheadline).frame(width: 104, alignment: .leading)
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
        if Fence.holdsHome(folder) || Fence.holdsKeys(folder) {
            addError = "\(URL(fileURLWithPath: folder).lastPathComponent) holds your \(Fence.holdsHome(folder) ? "home folder" : "keys"), so it can't be opened to a chat."
            return
        }
        if !also.contains(folder) { also.append(folder) }
    }

    private func save() {
        state.setFence(path, Fence.Setting(choice, also: choice == .off ? [] : also))
        dismiss()
    }
}
