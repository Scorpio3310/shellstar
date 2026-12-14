import SwiftUI
import AppKit
import UniformTypeIdentifiers

struct Feedback: View {
    let state: PickerState
    var body: some View {
        if !state.notice.isEmpty {
            HStack(spacing: 6) {
                Image(systemName: "info.circle").accessibilityHidden(true)
                // oMLX explains a refused load at some length. The tooltip has what does not fit.
                Text(state.notice).lineLimit(3).help(state.notice)
                if state.notice.contains("undo") {
                    Button("Undo") { state.undo() }.buttonStyle(.link)
                }
            }
            .font(.callout).foregroundStyle(.secondary)
            .frame(maxWidth: .infinity, alignment: .center)
        }
    }
}

/// One tier model that is too small blocks every model. Say so wherever a model is chosen.
struct TierIssue: View {
    let text: String
    var body: some View {
        if !text.isEmpty {
            Label(text, systemImage: "exclamationmark.triangle")
                .font(.callout).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

/// A model's state, memory and speed, with the button that loads or unloads it.
struct ModelStatus: View {
    let state: PickerState
    let model: Model

    var body: some View {
        HStack(spacing: 8) {
            if state.loading(model) {
                ProgressView().controlSize(.small)
                // The estimate counts down, so the line is drawn again every second.
                TimelineView(.periodic(from: .now, by: 1)) { context in
                    Text(state.progress(model, at: context.date)).monospacedDigit()
                }
            } else if state.unloading(model) {
                ProgressView().controlSize(.small)
                Text("Unloading…")
            } else {
                let facts = state.facts(model)
                HStack(spacing: 5) {
                    Image(systemName: "circle.fill").font(.caption2).accessibilityHidden(true)
                        .foregroundStyle(model.blocked || facts.first == "Too large" ? .orange
                                         : model.loaded ? .green : Color.secondary)
                    ViewThatFits(in: .horizontal) {
                        ForEach((1 ... facts.count).reversed(), id: \.self) { count in
                            Text(facts.prefix(count).joined(separator: " · ")).lineLimit(1)
                        }
                    }
                    .monospacedDigit()
                }
                .help(state.explanation(model))
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(facts.joined(separator: ", "))
                // The button is a little taller than the row's text. The row keeps the height of its neighbours.
                Button(model.loaded ? "Unload" : "Load") { state.toggleLoaded(model.id) }
                    .controlSize(.small).padding(.vertical, -2).disabled(!state.canChange(model))
                    .help(state.hint(model, load: "Load the model now, so that the first reply starts sooner (L)"))
            }
        }
    }
}

/// Asks before an unload that would stop a reply. The window and the model list each carry one,
/// so that the question appears over whichever of them asked.
struct UnloadConfirmation: ViewModifier {
    let state: PickerState
    let screen: Screen
    /// The question fades out after it has been answered. It keeps its title until then.
    @State private var name = ""

    func body(content: Content) -> some View {
        content
            .onChange(of: state.unloadRequest?.id, initial: true) { _, id in if let id { name = id } }
            .alert("Unload \(state.unloadRequest?.id ?? name)?", isPresented: Binding(
                get: { state.unloadRequest != nil && state.screen == screen },
                set: { if !$0 { state.cancelUnload() } }), presenting: state.unloadRequest) { request in
                // The button hands back the request it was shown for: closing the question may reach
                // the window before the button does.
                Button("Unload", role: .destructive) { state.confirmUnload(request) }
                Button("Cancel", role: .cancel) { state.cancelUnload() }
            } message: { request in
                Text(request.message)
            }
    }
}

struct ProjectDetail: View {
    let state: PickerState
    private var ready: Bool { state.catalog.state == .ready }
    private var available: Bool { !state.path.isEmpty && state.available(state.path) }

    var body: some View {
        if let project = state.selected {
            Form {
                Section {
                    harnessChoice
                    if !state.harness.installed {
                        LabeledContent {
                            Button("How to Install…") { state.showInstall(state.harness) }
                                .help("Shows the command that installs \(state.harness.name)")
                        } label: {
                            Label("\(state.harness.name) is not installed", systemImage: "exclamationmark.triangle")
                                .foregroundStyle(.orange)
                        }
                        .help("oMLX does not find it. Install it, or choose another harness for this project.")
                    } else if let upgrade = state.upgrade {
                        LabeledContent {
                            Button("Update…") { state.requestUpdate() }
                                .help("Runs “\(upgrade.harness.update.joined(separator: " "))” in this window")
                        } label: {
                            Label("\(upgrade.harness.name) \(upgrade.newest) is available", systemImage: "arrow.down.circle")
                        }
                        .help("You have \(upgrade.installed). A harness that oMLX starts does not update itself.")
                    }
                    modelChoice
                    LabeledContent {
                        if let model = state.chosen {
                            Text(model.note.isEmpty ? model.context : "\(model.note.capitalized) · \(model.context)")
                                .monospacedDigit()
                        } else {
                            Text("Automatic")
                        }
                    } label: {
                        Label("Context Window", systemImage: "rectangle.expand.vertical")
                    }
                    .help(state.chosen?.limit.map { "\($0.formatted()) tokens · Managed by oMLX" } ?? "Managed by oMLX")
                    LabeledContent {
                        if let model = state.chosen {
                            ModelStatus(state: state, model: model)
                        } else {
                            Text(!ready ? "Waiting for oMLX" : state.modelID.isEmpty ? "No model selected" : "Unavailable")
                        }
                    } label: {
                        Label("Model Status", systemImage: "memorychip")
                    }
                    launchOptions
                    TierIssue(text: state.catalog.issue)
                } header: {
                    projectIdentity(project)
                } footer: {
                    if state.screen == .projects && !state.harness.keepsTranscripts { Feedback(state: state) }
                }
                if state.harness.keepsTranscripts { recentChats }
            }
            .formStyle(.grouped)
            // In a short window the chats scroll under the buttons, so the bar fades them out.
            .safeAreaBar(edge: .bottom) {
                commands.padding(.horizontal, 20).padding(.bottom, 20).padding(.top, 8)
            }
        } else {
            if state.filter.isEmpty {
                GetStarted(state: state)
            } else {
                ContentUnavailableView {
                    Label("No Matching Projects", systemImage: "magnifyingglass")
                } description: {
                    Text("Try another name or folder path.")
                } actions: {
                    Button("Clear Search") { state.search = ""; state.searching = false }
                    Feedback(state: state)
                }
            }
        }
    }

    private static let defaultFolder = NSImage(contentsOfFile:
        "/System/Library/CoreServices/CoreTypes.bundle/Contents/Resources/GenericFolderIcon.icns")

    private func projectIdentity(_ project: Project) -> some View {
        VStack(spacing: 5) {
            if available {
                Button { state.reveal(project) } label: {
                    Image(nsImage: Self.defaultFolder ?? NSWorkspace.shared.icon(for: .folder))
                        .resizable().interpolation(.high).scaledToFit()
                        .frame(width: 92, height: 92)
                }.buttonStyle(.plain)
                    .help("Show in Finder (O)").accessibilityLabel("Show in Finder")
            } else {
                Image(systemName: "externaldrive.badge.exclamationmark")
                    .font(.largeTitle).foregroundStyle(.orange).frame(height: 78).accessibilityHidden(true)
            }
            Text(project.name)
                .font(.title.bold()).foregroundStyle(.primary)
                .lineLimit(1).truncationMode(.middle).help(project.name)
            Button { state.reveal(project) } label: {
                HStack(spacing: 4) {
                    Text(shortened(project.path)).lineLimit(1).truncationMode(.middle)
                    Image(systemName: "arrow.up.right").font(.caption2).accessibilityHidden(true)
                }.font(.body).foregroundStyle(.secondary)
            }.disabled(!available).buttonStyle(.plain).help(project.path)
                .accessibilityHint("Shows the folder in Finder")
            if !available { Text("Folder unavailable").font(.callout).foregroundStyle(.orange) }
            else if let repository = state.repository {
                HStack(spacing: 4) {
                    Image(systemName: "arrow.triangle.branch").font(.caption).accessibilityHidden(true)
                    Text(repository.summary).lineLimit(1).truncationMode(.middle)
                }
                .font(.callout).foregroundStyle(.secondary)
                .help(repository.detached ? "Detached HEAD at \(repository.branch)" : "Git branch \(repository.branch)")
                .accessibilityElement(children: .combine)
                .accessibilityLabel((repository.detached ? "Detached HEAD at " : "Git branch ") + repository.summary)
            }
        }
        .frame(maxWidth: .infinity)
        // The git line takes half of its height from the space under the header, so the rows move little.
        .padding(.top, 6).padding(.bottom, available && state.repository != nil ? 10 : 20)
        .textCase(nil)
    }

    /// What runs in the chat. Those oMLX did not find are listed after the others, and choosing one
    /// says how it is installed.
    private var harnessChoice: some View {
        let all = state.harnesses
        return Picker(selection: Binding(get: { state.tool }, set: state.pickHarness)) {
            ForEach(all.filter(\.installed)) { Text($0.name).tag($0.id) }
            // The project's own stays the selection while it is not installed, so that the row says what would start.
            if !state.harness.installed { Text(state.harness.name + " (not installed)").tag(state.tool) }
            let missing = all.filter { !$0.installed && $0.id != state.tool }
            if !missing.isEmpty {
                Divider()
                Section("Not Installed") {
                    ForEach(missing) { harness in
                        Button(harness.name + "…") { state.pickHarness(harness.id) }
                    }
                }
            }
            // The project's harness as it is installed: which version, and its own way to a newer one.
            if state.harness.installed && !state.harness.update.isEmpty {
                Divider()
                // The version heads the section, as a line that cannot be chosen.
                Section(state.installedVersions[state.tool].map { "Version \($0)" } ?? "") {
                    Button("Update \(state.harness.name)…") { state.requestUpdate() }
                }
            }
        } label: {
            Label("Harness", systemImage: "terminal")
        }
        .pickerStyle(.menu)
        .lineLimit(1).truncationMode(.middle)
        .help("\(state.harness.name) runs in the chat, set up by oMLX to use the model below")
    }

    /// The extra words this project starts its harness with. They are typed in a sheet, which has
    /// room to say where each word goes.
    private var launchOptions: some View {
        let text = state.optionsText
        return LabeledContent {
            HStack(spacing: 8) {
                if text.isEmpty { Text("None") } else {
                    Text(text).font(.body.monospaced()).lineLimit(1).truncationMode(.tail)
                }
                Button("Edit…") { state.show(.options) }
                    .controlSize(.small).padding(.vertical, -2)
                    .help("Change the extra arguments \(state.harness.name) starts with in this project")
            }
        } label: {
            Label("Launch Options", systemImage: "slider.horizontal.3")
        }
        .help(text.isEmpty ? "Extra arguments for \(state.harness.name) in this project, such as a permission mode"
              : "\(state.harness.name) starts in this project with: \(text)")
    }

    private var modelChoice: some View {
        Picker(selection: Binding(get: { state.chosen?.id ?? "" }, set: state.pickModel)) {
            if state.chosen == nil {
                Text(state.modelID.isEmpty ? "Choose Model…" : state.modelID).tag("").disabled(true)
                Divider()
            }
            ForEach(state.catalog.models) { model in
                Text(model.id).tag(model.id).disabled(model.blocked)
            }
            Divider()
            Button("Browse Models…") { state.show(.models) }
        } label: {
            Label("Model", systemImage: "cpu")
        }
        .pickerStyle(.menu)
        .lineLimit(1).truncationMode(.middle)
        .help(state.modelID.isEmpty ? "Choose a model (M)" : "\(state.modelID) · Browse models (M)")
    }

    // The newest chats stay in view so an earlier conversation is one click away.
    private var recentChats: some View {
        Section {
            if state.chats.isEmpty {
                Text("No earlier chats in this folder").foregroundStyle(.secondary)
            }
            ForEach(state.chats.prefix(3)) { chat in
                Button { state.resume(chat) } label: {
                    ChatRow(chat: chat, oversized: state.oversized(chat), compact: true)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain).disabled(!ready || !available)
                .help("Resume “\(chat.title)”")
            }
        } header: {
            HStack {
                Text("Recent Chats")
                Spacer()
                if state.chats.count > 3 {
                    Button("Show All") { state.show(.chats) }
                        .buttonStyle(.link).font(.callout).help("Browse all chats (R)")
                }
            }
        } footer: {
            if state.screen == .projects { Feedback(state: state) }
        }
    }

    private var commands: some View {
        HStack {
            let harness = state.harness
            if harness.lists {
                Button("Resume…") { state.perform(.resume) }
                    .help(harness.keepsTranscripts ? "Choose an earlier chat (R)" : "Choose an earlier chat in \(harness.name)'s own list (R)")
            }
            if !harness.continues.isEmpty {
                Button("Continue") { state.launch("continue") }
                    .help(state.chats.first.map { "Continue “\($0.title)” (C)" } ?? "Continue last chat (C)")
            }
            Spacer()
            // Only a project in a repository can have a worktree.
            if state.repository != nil {
                Button("Worktree…", systemImage: "arrow.triangle.branch") { state.perform(.worktreeChat) }
                    .help("Start a new chat on a new branch, in a worktree of its own (⌥⌘N)")
            }
            Button(state.title(.newChat)) { state.launch("new") }
                .buttonStyle(.borderedProminent).keyboardShortcut(.defaultAction)
                .help("Start a new chat (Return)")
        }
        .controlSize(.large).disabled(!ready || !available)
    }
}

/// The status bar in Settings: whether it shows, and a checkbox for each fact on it. The chat's facts
/// are in the first two columns and the Mac's in the third, in the bar's own order.
/// The status bar's switch, and beside it a menu of what the bar shows, with the same choices as the bar's own
/// right-click menu. A menu rather than a box of checkboxes, so that the Settings window still fits a screen
/// 900 points high.
struct StatusBarSettingsRow: View {
    let state: PickerState

    static let help = "One line under a running chat: what the chat runs on, how fast oMLX works and how busy the Mac is. Right-click it to choose what it shows."
    static let itemsHelp = "What the status bar shows: of the chat, its model, effort, context, speed, prefill and the model's memory in oMLX; of the Mac, how busy its CPU and GPU are and how much of its memory is in use."

    var body: some View {
        LabeledContent("Show Status Bar Under a Chat") {
            HStack(spacing: 10) {
                Menu(Self.summary(state.statusItems)) {
                    StatusBarMenu(chosen: state.statusItems, choose: state.setStatusItem)
                }
                .fixedSize()
                .disabled(!state.statusBar)
                .help(Self.itemsHelp)
                // Without it the menu would read as nothing more than a menu button.
                .accessibilityValue(Self.summary(state.statusItems))
                Toggle("Show Status Bar Under a Chat", isOn: Binding(get: { state.statusBar }, set: state.setStatusBar))
                    .labelsHidden()
                    .toggleStyle(.switch)
                    .help(Self.help)
            }
        }
    }

    /// The menu's title: how much of the bar is chosen.
    static func summary(_ kinds: [StatusItem.Kind]) -> String {
        switch kinds.count {
        case StatusItem.Kind.allCases.count: "All Items"
        case 0: "No Items"
        case 1: "1 Item"
        case let count: "\(count) Items"
        }
    }
}

/// The content of the Settings window. Changes apply as they are made, so there is nothing to confirm.
struct SettingsView: View {
    let state: PickerState

    var body: some View {
        VStack(spacing: 0) {
            Form {
                Section {
                    Picker("Open Chats In", selection: Binding(get: { state.chatPlace }, set: state.setChatPlace)) {
                        ForEach(ChatPlace.allCases, id: \.self) { place in
                            Text(place.name).tag(place)
                        }
                    }
                    .help("This Window runs the chat beside the project list. Terminal hands the chat to Terminal and quits.")
                    Toggle("Notify When a Chat Is Waiting", isOn: Binding(get: { state.notifications }, set: state.setNotifications))
                        .help("Shows a notification when the harness asks for permission, has a question or has finished in a chat that you are not looking at. The mark in the sidebar and the number on the Dock icon show either way.")
                    Toggle("Reopen Chats After Quitting", isOn: Binding(get: { state.restoresChats }, set: state.setRestoresChats))
                        .help("Chats that are open when \(appName) quits are listed again at its next start. Nothing runs until you continue one, and where the harness keeps records, the same conversation goes on.")
                    Toggle("Show in Menu Bar", isOn: Binding(get: { state.menuBar }, set: state.setMenuBar))
                        .help("Keeps \(appName) in the menu bar, where it shows whether a chat is working and how many wait for you. Closing the window then leaves the chats running, and Quit ends them.")
                    Picker("Launcher", selection: Binding(get: { state.terminal }, set: state.setMode)) {
                        Text("Project Window").tag(false)
                        Text("Terminal Menu").tag(true)
                    }
                    .help("What opens when the app starts: this window, or the same list as a menu in Terminal. The two share recent projects, pins and model choices. Press comma in the Terminal menu to switch back.")
                    Picker("Appearance", selection: Binding(get: { state.appearance }, set: state.setAppearance)) {
                        ForEach(Appearance.allCases, id: \.self) { item in
                            Text(item.name).tag(item)
                        }
                    }
                    Picker("Terminal Font", selection: Binding(get: { state.terminals.fontFamily }, set: state.setFontFamily)) {
                        Text("System Monospaced").tag(TerminalFont.system)
                        Divider()
                        // A font that was chosen and has been removed since stays in the list, and says so.
                        let chosen = state.terminals.fontFamily, families = state.fontFamilies
                        if chosen != TerminalFont.system && !families.contains(chosen) {
                            Text(TerminalFont.usable(chosen) ? chosen : chosen + " (not installed)").tag(chosen)
                        }
                        ForEach(families, id: \.self) { family in
                            Text(family).tag(family)
                        }
                    }
                    .help("The font of the built-in terminal, for every chat. Only fonts whose letters are all one width are listed. View › Bigger and Smaller change its size.")
                    Picker("Default Harness", selection: Binding(get: { state.fallbackTool }, set: state.setDefaultHarness)) {
                        let all = state.harnesses, standard = state.harness(state.fallbackTool)
                        ForEach(all.filter(\.installed)) { Text($0.name).tag($0.id) }
                        if !standard.installed { Text(standard.name + " (not installed)").tag(standard.id) }
                    }
                    .help("What a project starts with until you choose a harness for it. A project's own choice is in its Harness row.")
                    Toggle("Check for Harness Updates", isOn: Binding(get: { state.updateChecks }, set: state.setUpdateChecks))
                        .help("Once a day, asks the npm registry which version of your project's harness is the newest, and says so in the project when yours is older. The request names the package and nothing else. Nothing is installed until you choose Update.")
                    StatusBarSettingsRow(state: state)
                }
                BrowserSettingsSection(state: state)
                Section("Context Window") {
                    Text("oMLX manages context automatically. Claude Code uses the smallest limit across the selected models. An estimate can change after loading.")
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .formStyle(.grouped)
            Text(state.settingsNotice.isEmpty ? "Shellstar \(version)" : state.settingsNotice)
                .font(.callout).foregroundStyle(.secondary).lineLimit(1).padding(.bottom, 18)
        }
        .frame(width: LauncherLayout.settings.width, height: LauncherLayout.settings.height)
    }
}
