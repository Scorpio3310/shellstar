import SwiftUI
import AppKit
import UniformTypeIdentifiers

struct Feedback: View {
    let state: PickerState
    /// Why the chat in front did not do what was asked of it (`ChatSessionController.refusal`), under a chat.
    var refusal: String?
    var body: some View {
        if !state.notice.isEmpty { line(state.notice, undo: state.offersUndo) }
        if let refusal, refusal != state.notice { line(refusal) }
    }
    private func line(_ words: String, undo: Bool = false) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Image(systemName: "info.circle").accessibilityHidden(true)
            // oMLX explains a refused load at some length. The tooltip has what does not fit.
            Text(words).lineLimit(3).help(words)
            if undo {
                Button("Undo") { state.undo() }.buttonStyle(.link)
            }
        }
        .font(.callout).foregroundStyle(.secondary)
        .frame(maxWidth: .infinity, alignment: .center)
    }
}

/// One of Claude Code's settings files sends its chats elsewhere than oMLX: which file, what it sets, and a way to it.
/// Values are never shown, only the names of the variables.
struct ClaudeOverrideRow: View {
    let state: PickerState
    let item: ClaudeOverride
    var body: some View {
        LabeledContent {
            ClaudeOverrideActions(state: state, item: item)
        } label: {
            Label {
                VStack(alignment: .leading, spacing: 2) {
                    Text(item.line).fixedSize(horizontal: false, vertical: true)
                    Text(item.effect(state.engine.name)).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
            } icon: {
                Image(systemName: "exclamationmark.triangle").foregroundStyle(.orange)
            }
        }
        .help(ClaudeOverride.why(state.engine.name))
    }
}

/// Show in Finder and Open, for one of Claude Code's settings files.
struct ClaudeOverrideActions: View {
    let state: PickerState
    let item: ClaudeOverride
    var body: some View {
        HStack(spacing: 8) {
            Button("Show in Finder") { state.revealClaudeSettings(item) }
                .help("Shows \(shortened(item.file)) in Finder")
            Button("Open") { state.openClaudeSettings(item) }
                .help("Opens \(shortened(item.file)) in the app that opens JSON files")
        }
        .fixedSize()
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
        HStack(spacing: 5) {
            if state.loading(model) {
                ProgressView().controlSize(.mini)
                // The estimate counts down, so the line is drawn again every second.
                TimelineView(.periodic(from: .now, by: 1)) { context in
                    Text(state.progress(model, at: context.date)).monospacedDigit()
                }
            } else if state.unloading(model) {
                ProgressView().controlSize(.mini)
                Text("Unloading…")
            } else {
                let facts = Self.facts(state, model)
                Image(systemName: "circle.fill").font(.system(size: 7)).accessibilityHidden(true)
                    .foregroundStyle(model.blocked || facts.first == "Too large" ? .orange
                                     : model.loaded ? .green : Color.secondary)
                // A narrow window leaves out the last facts first: the speed, then the memory.
                ViewThatFits(in: .horizontal) {
                    ForEach((1 ... facts.count).reversed(), id: \.self) { count in
                        Text(facts.prefix(count).joined(separator: " · ")).lineLimit(1)
                    }
                }
                .monospacedDigit()
            }
        }
        .font(.subheadline).foregroundStyle(.secondary)
        .help(Self.help(state, model))
        // One line of text for VoiceOver, also inside the menu's label.
        .accessibilityElement(children: .ignore)
        .accessibilityAddTraits(.isStaticText)
        .accessibilityLabel(state.loading(model) || state.unloading(model) ? "Model status changing"
                            : Self.facts(state, model).joined(separator: ", "))
    }

    /// Whether the model is loaded, the context window the harness gets, the memory and the speed.
    static func facts(_ state: PickerState, _ model: Model) -> [String] {
        var facts = state.facts(model)
        let window = model.limit == nil ? "Context unknown" : "\(model.context) context"
        facts.insert(model.note.isEmpty ? window : "\(model.note.capitalized) · \(window)", at: min(1, facts.count))
        return facts
    }

    static func help(_ state: PickerState, _ model: Model) -> String {
        let window = model.limit.map { "Context window of \($0.formatted()) tokens, managed by \(state.engine.name)" }
            ?? "Context window managed by \(state.engine.name)"
        return state.explanation(model) + " · " + window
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

/// The harnesses the engine cannot set up, at the end of a menu of harnesses: named as not available, and not to be
/// chosen. Where macOS draws a disabled item in a menu as if it could be chosen, choosing one says why it cannot.
struct HarnessesUnavailable: View {
    let state: PickerState
    let except: String
    var body: some View {
        let none = state.harnesses.filter { !$0.unavailable.isEmpty && $0.id != except }
        if !none.isEmpty {
            Divider()
            Section("Not Available on \(state.engine.name)") {
                ForEach(none) { harness in
                    Button(harness.menuTitle) { state.notice = harness.unavailable }.disabled(true)
                }
            }
        }
    }
}

struct ProjectDetail: View {
    let state: PickerState
    /// Whether the whole page fits in the window. Then Continue and New Chat sit right under the chats, as wide as
    /// they are; in a window too short for that, they stay pinned at its foot, and the chats scroll under them.
    @State private var fits = true
    private var ready: Bool { state.catalog.state == .ready }
    private var available: Bool { !state.path.isEmpty && state.available(state.path) }

    /// Whether the page, `content` high under a toolbar `top` high, fits in the window. The buttons under the chats keep
    /// their room either way, and the bar pinned at the foot takes its height from the container and gives it back as the
    /// bottom inset: so the answer is the same with the bar and without, and a window that grows back to where the page
    /// fits has the buttons under the chats again, not only one that grows a bar's height past it.
    nonisolated static func fits(content: CGFloat, top: CGFloat, container: CGFloat, bottom: CGFloat) -> Bool {
        content + top <= container + bottom + 0.5
    }

    var body: some View {
        if let project = state.selected {
            Form {
                Section {
                    engineChoice
                    harnessChoice
                    if !state.harness.unavailable.isEmpty {
                        // The engine cannot set this harness up. Nothing here would change that: another is chosen.
                        VStack(alignment: .leading, spacing: 2) {
                            Label("\(state.harness.name) can't run on \(state.engine.name)", systemImage: "exclamationmark.triangle")
                                .foregroundStyle(ChatInk.warning)
                            Text(state.harness.unavailable)
                                .font(.callout).foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        .accessibilityElement(children: .combine)
                    } else if !state.harness.installed {
                        LabeledContent {
                            Button("How to Install…") { state.showInstall(state.harness) }
                                .help("Shows the command that installs \(state.harness.name)")
                        } label: {
                            Label("\(state.harness.name) is not installed", systemImage: "exclamationmark.triangle")
                                .foregroundStyle(ChatInk.warning)
                        }
                        .help("\(state.engine.name) does not find it. Install it, or choose another harness for this project.")
                    }
                    if state.tool == Harness.standard {
                        ForEach(state.claudeOverrides) { ClaudeOverrideRow(state: state, item: $0) }
                    }
                    modelChoice
                    // A model with less context than the harness needs to start is said here, and the chat still starts.
                    ContextShortNote(state: state)
                    ModelNeed(state: state)
                } header: {
                    if LooseChats.is(project.path) { LooseChatsIdentity { state.revealLoose() } } else { projectIdentity(project) }
                }
                // The second card: what each chat is given and how it is kept. The chats without a project have no
                // instructions and no check: there is no project for them to be about.
                Section {
                    if !LooseChats.is(state.path) { InstructionsRow(state: state) }
                    FenceRow(state: state)
                    // Check After Each Turn: feature f-check adds its row here, not for the chats without a project.
                    launchOptions
                }
                recentChats
            }
            .formStyle(.grouped)
            // The rows' symbols differ in width: their titles start on one line.
            .labelReservedIconWidth(Self.icons)
            .onScrollGeometryChange(for: Bool.self) { geometry in
                Self.fits(content: geometry.contentSize.height, top: geometry.contentInsets.top,
                          container: geometry.containerSize.height, bottom: geometry.contentInsets.bottom)
            } action: { _, now in fits = now }
            // In a short window the chats scroll under the buttons, so the bar fades them out.
            .safeAreaBar(edge: .bottom) {
                if !fits {
                    // As wide as the page's cards in a wide window too, so that Continue and New Chat stay side by side.
                    commands(active: true).frame(maxWidth: Self.cards)
                        .padding(.horizontal, 20).padding(.bottom, 20).padding(.top, 8)
                }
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

    /// The widest a grouped form draws its cards.
    private static let cards: CGFloat = 704
    /// The room for a row's symbol, here and on the welcome page.
    static let icons: CGFloat = 18

    private static let defaultFolder = NSImage(contentsOfFile:
        "/System/Library/CoreServices/CoreTypes.bundle/Contents/Resources/GenericFolderIcon.icns")

    /// The folder, its name, and on one line under the name its path and git branch: one row, so that the choices
    /// below and the recent chats stay in view.
    private func projectIdentity(_ project: Project) -> some View {
        HStack(spacing: 12) {
            if available {
                Button { state.reveal(project) } label: {
                    Image(nsImage: Self.defaultFolder ?? NSWorkspace.shared.icon(for: .folder))
                        .resizable().interpolation(.high).scaledToFit()
                        .frame(width: 52, height: 52)
                }.buttonStyle(.plain)
                    .help("Show in Finder (O)").accessibilityLabel("Show in Finder")
            } else {
                Image(systemName: "externaldrive.badge.exclamationmark")
                    .font(.title).foregroundStyle(.orange).frame(width: 52, height: 52).accessibilityHidden(true)
            }
            VStack(alignment: .leading, spacing: 3) {
                Text(project.name)
                    .font(.title2.bold()).foregroundStyle(.primary)
                    .lineLimit(1).truncationMode(.middle).help(project.name)
                HStack(spacing: 6) {
                    Button { state.reveal(project) } label: {
                        HStack(spacing: 4) {
                            Text(shortened(project.path)).lineLimit(1).truncationMode(.middle)
                            Image(systemName: "arrow.up.right").font(.caption2).accessibilityHidden(true)
                        }
                    }.disabled(!available).buttonStyle(.plain).help(project.path)
                        .accessibilityHint("Shows the folder in Finder")
                    if !available {
                        Text("Folder unavailable").foregroundStyle(ChatInk.warning).fixedSize()
                    } else if let repository = state.repository {
                        Text("·").accessibilityHidden(true)
                        HStack(spacing: 4) {
                            Image(systemName: "arrow.triangle.branch").font(.caption).accessibilityHidden(true)
                            Text(repository.summary).lineLimit(1).truncationMode(.middle)
                        }
                        .layoutPriority(1)
                        .help(repository.detached ? "Detached HEAD at \(repository.branch)" : "Git branch \(repository.branch)")
                        .accessibilityElement(children: .combine)
                        .accessibilityLabel((repository.detached ? "Detached HEAD at " : "Git branch ") + repository.summary)
                    }
                }
                .font(.callout).foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
        }
        .padding(.top, 2).padding(.bottom, 12)
        .textCase(nil)
    }

    /// What runs the models of this project. The harnesses and models below are that engine's.
    private var engineChoice: some View {
        let own = state.engineChoices[state.path] != nil
        return Picker(selection: Binding(get: { state.projectEngine }, set: state.pickEngine)) {
            ForEach(EngineKind.allCases, id: \.self) { Text(state.engineTitle($0)).tag($0) }
        } label: {
            Label("Engine", systemImage: "square.stack.3d.up")
        }
        .pickerStyle(.menu)
        .help(own ? "This project runs on \(state.projectEngine.name), whatever new projects run on"
              : "This project runs on the engine of new projects, chosen in Settings › Engine. Choose one for it alone.")
    }

    /// A row's name with a second, quieter line under it, as the welcome screen's rows have.
    private func titled<Detail: View>(_ title: String, _ symbol: String, @ViewBuilder detail: () -> Detail) -> some View {
        Label {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                detail()
            }
        } icon: {
            Image(systemName: symbol)
        }
    }

    /// A newer version of the project's harness, when it is installed and can run here.
    private var upgrade: Upgrade? {
        state.harness.unavailable.isEmpty && state.harness.installed ? state.upgrade : nil
    }

    /// What runs in the chat. Those oMLX did not find are listed after the others, and choosing one
    /// says how it is installed.
    private var harnessChoice: some View {
        let all = state.harnesses
        return Picker(selection: Binding(get: { state.tool }, set: state.pickHarness)) {
            ForEach(all.filter(\.usable)) { Text($0.name).tag($0.id) }
            // The project's own stays the selection while it cannot start, so that the row says what would start.
            if !state.harness.usable {
                Text(state.harness.name + (state.harness.unavailable.isEmpty ? " (not installed)" : " (not available)")).tag(state.tool)
            }
            let missing = all.filter { !$0.installed && $0.unavailable.isEmpty && $0.id != state.tool }
            if !missing.isEmpty {
                Divider()
                Section("Not Installed") {
                    ForEach(missing) { harness in
                        Button(harness.name + "…") { state.pickHarness(harness.id) }
                    }
                }
            }
            HarnessesUnavailable(state: state, except: state.tool)
            // The project's harness as it is installed: which version, and its own way to a newer one. A program that
            // said no version is not there to update.
            if state.updatable(state.harness), let version = state.installedVersions[state.tool] {
                Divider()
                // The version heads the section, as a line that cannot be chosen.
                Section("Version \(version)") {
                    Button("Update \(state.harness.name)…") { state.requestUpdate() }
                }
            }
            // The Harness Benchmark, set up for this project's model or harness.
            if let question = state.harnessesQuestion {
                Divider()
                Section("Harness Benchmark") {
                    Button("Compare Harnesses on \(question.models[0])…") { state.compareHarnesses() }
                    if state.modelsQuestion != nil {
                        Button("Compare Models for \(state.harness.name)…") { state.compareModels() }
                    }
                }
            }
        } label: {
            // A newer version is said under the name, with Update… beside it, and a version the Chat view can't follow.
            titled("Harness", "terminal") {
                if let note = state.harnessNote(upgrade) {
                    HarnessNoteLine(note: note, help: state.harnessNoteHelp(note), buttonHelp: state.harnessNoteButtonHelp(note)) { state.act(on: note) }
                }
            }
        }
        .pickerStyle(.menu)
        .lineLimit(1).truncationMode(.middle)
        .help("\(state.harness.name) runs in the chat, set up by \(state.engine.kind == .omlx ? "oMLX" : appName) to use the model below"
              + (HarnessChecked.tooltip(state.tool, installed: state.installedVersions[state.tool]).map { ". " + $0 } ?? ""))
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
                // The reason is in the item itself: macOS may draw a disabled item as if it could be chosen.
                ChatModelBadges.title(model.menuTitle, ModelProfile.of(model.id, in: state.catalog).badges, window: true)
                    .tag(model.id).disabled(model.blocked)
            }
            Divider()
            Button("Browse Models…") { state.show(.models) }
            if let question = state.harnessesQuestion {
                Button("Which Harness Suits \(question.models[0])?…") { state.compareHarnesses() }
            }
        } label: {
            // What the model is doing is said under the name: loaded or not, its context window, memory and speed, with
            // Load or Unload beside it, which gives way to a spinner while the model comes in or goes out.
            titled("Model", "cube") {
                if let model = state.chosen {
                    HStack(spacing: 8) {
                        ModelStatus(state: state, model: model)
                        if state.loadable, !state.loading(model), !state.unloading(model) {
                            Button(model.loaded ? "Unload" : "Load") { state.toggleLoaded(model.id) }
                                .controlSize(.mini).disabled(!state.canChange(model))
                                .help(state.hint(model, load: "Load the model now, so that the first reply starts sooner (L)"))
                        }
                    }
                } else if !ready || !state.modelID.isEmpty {
                    // A model chosen earlier is still named beside this when the engine no longer lists any.
                    Text(state.catalog.state == .empty ? (state.modelID.isEmpty ? "None yet" : "Unavailable")
                         : !ready ? "Waiting for \(state.engine.name)" : "Unavailable")
                        .font(.subheadline).foregroundStyle(.secondary)
                }
            }
        }
        .pickerStyle(.menu)
        .lineLimit(1).truncationMode(.middle)
        .help(state.modelID.isEmpty ? "Choose a model (M)" : "\(state.modelID) · Browse models (M)")
    }

    /// How many of the newest chats the page shows: as many as the window's standard size has room for under the
    /// project's choices. The sheet has all of them, with a search.
    static let recentLimit = 6

    // The newest chats of every harness stay in view, so that an earlier conversation is one click away. Each goes
    // on in the harness it ran in, which its tag names, whichever one the project uses now.
    private var recentChats: some View {
        let shown = Array(state.chats.prefix(Self.recentLimit))
        return Section {
            if state.chats.isEmpty {
                Text(state.readingChats ? "Reading the chats…" : "No earlier chats in this folder.").foregroundStyle(.secondary)
            }
            ForEach(shown, id: \.key) { chat in
                let harness = state.harness(chat.harness), blocker = state.blocker(chat)
                Button { state.resume(chat) } label: {
                    ChatRow(chat: chat, oversized: state.oversized(chat), compact: true, harness: harness)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain).disabled(!ready || !available || blocker != nil)
                .help(blocker ?? "Resume “\(chat.title)” in \(harness.name)")
            }
        } header: {
            HStack {
                Text("Recent Chats")
                Spacer()
                if state.chats.count > shown.count {
                    Button("Show All") { state.show(.chats) }
                        .buttonStyle(.link).font(.callout).help("Browse and search all \(state.chats.count) chats (R)")
                }
            }
        } footer: {
            VStack(alignment: .leading, spacing: 8) {
                // Right under the chats: in a large window, buttons in its corners went unseen. Hidden, not gone, while
                // they are pinned at the window's foot instead, so that the page keeps its height.
                commands(active: fits)
                    // As wide as the chats' card, as the pinned bar is: the footer itself is inset like the header's words.
                    .padding(.horizontal, -10).padding(.top, 6).padding(.bottom, 2)
                    .opacity(fits ? 1 : 0).allowsHitTesting(fits).accessibilityHidden(!fits)
                // OpenClaw keeps its chats per agent, and nothing says which folder one ran in.
                if !state.harness.keepsTranscripts {
                    Text("\(state.harness.name) does not record which folder a chat ran in, so its chats are not listed here.")
                        .font(.callout).foregroundStyle(.secondary)
                }
                if state.screen == .projects { Feedback(state: state) }
            }
        }
    }

    /// What Continue goes on with, as far as the list knows.
    private var continueHelp: String {
        let name = state.harness.name
        guard let chat = state.lastChat ?? state.newestOwnChat else { return "Go on with the newest \(name) chat in this folder (C)" }
        return "Go on with the newest \(name) chat in this folder, “\(chat.title)” (C)"
    }

    /// Continue, Worktree… and New Chat. `active`: the copy that is shown, whose Return starts a new chat.
    private func commands(active: Bool) -> some View {
        HStack {
            let harness = state.harness
            // The chats listed above are each one click away. A harness whose chats are not listed has its own list.
            if !harness.keepsTranscripts && !harness.resumes.isEmpty {
                Button("Resume…") { state.perform(.resume) }
                    .help("Choose an earlier chat in \(harness.name)'s own list (R)")
            }
            if state.continues(in: state.path) {
                Button("Continue") { state.continueLast() }
                    .help(continueHelp)
            }
            Spacer()
            // Only a project in a repository can have a worktree.
            if state.repository != nil, !LooseChats.is(state.path) {
                Button("Worktree…", systemImage: "arrow.triangle.branch") { state.perform(.worktreeChat) }
                    .help("Start a new chat on a new branch, in a worktree of its own (⌥⌘N)")
            }
            Button(state.title(.newChat)) { state.launch("new") }
                .buttonStyle(.borderedProminent).keyboardShortcut(.defaultAction)
                .help("Start a new chat (Return)")
        }
        .controlSize(.large).disabled(!ready || !available || !active)
    }
}
