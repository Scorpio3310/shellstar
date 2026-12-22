import SwiftUI

/// The detail area while no chat is shown: the selected project's page, or what a first start needs, or that a search
/// found nothing.
struct ProjectDetail: View {
    let state: PickerState

    var body: some View {
        if let project = state.selected {
            ProjectPage(state: state, project: project)
        } else if state.filter.isEmpty {
            GetStarted(state: state)
        } else if let found = state.inside.found {
            ChatSearchBeside(found: found) { state.search = ""; state.searching = false }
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

extension PickerState {
    /// Whether the page of a project that comes into view asks for the keyboard by itself: to be there is to write on it.
    /// Not while somebody types in the search, which goes through the projects letter by letter, nor when the arrow keys
    /// went there. What the person asks for is `ProjectDrafts.focus`.
    func asksForKeyboard(_ folder: String) -> Bool {
        drafts.focus == folder || !searching && drafts.passing != folder
    }
}

/// A project's page: the question, the field the next chat's first message is written in, one line that says how that chat
/// would begin, and the project's chats. In the column of the Chat view, whose composer the field is. The project's name,
/// its path and its branch are in the window's title.
struct ProjectPage: View {
    let state: PickerState
    let project: Project
    /// The panel of harness, model and engine, and the popover of the project's settings.
    @State private var setting = false
    /// The sheet of Keep to This Folder.
    @State private var keeping = false
    @State private var networking = false
    @State private var folder: ChatProject?
    @State private var foot: CGFloat?

    /// How far the words stand in from the field's edge: under its first letter.
    static let inset: CGFloat = 14
    /// Whether the shown project has chats to list, open or earlier ones.
    static func lists(_ state: PickerState, _ path: String) -> Bool {
        !state.chats.isEmpty || state.sidebar.first { $0.project.path == path }?.chats.isEmpty == false
    }
    /// The room over the question, here and in a chat without a message.
    static let top: CGFloat = 26

    private var loose: Bool { LooseChats.is(project.path) }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                if state.available(project.path) { opening } else { ProjectGone(state: state, project: project) }
                chats.padding(.top, 26)
                if state.screen == .projects { Feedback(state: state).padding(.top, 18) }
            }
            .frame(maxWidth: ChatColumn.width, alignment: .leading)
            .padding(.horizontal, ChatColumn.margin).padding(.top, Self.top).padding(.bottom, 24)
            .frame(maxWidth: .infinity)
        }
        .scrollBounceBehavior(.basedOnSize)
        .scrollEdgeEffectStyle(.hard, for: .top)
        .background(ChatColumn.page)
        .onGeometryChange(for: CGFloat.self) { $0.frame(in: .global).maxY } action: { foot = $0 }
        .environment(\.chatFoot, foot)
        .environment(\.chatType, .beside(terminal: state.terminals.fontSize))
        // The chat that is written here is the project's as it is now: its harness, its model and its engine.
        .onChange(of: Basis(state), initial: true) { state.settleDraft() }
        .onChange(of: project.path) { state.drafts.choosing = false; setting = false }
        .task(id: project.path) {
            let path = project.path
            state.refreshInstructions(path)
            folder = await Task.detached { ChatProject.read(path) }.value
        }
        // Read again for another project or harness: the file may have changed since, by another window or by hand.
        .task(id: project.path + "\n" + state.tool) { state.setFence(project.path) }
        .onChange(of: state.fence(for: project.path).choice) { state.followFence() }
        .sheet(isPresented: $keeping) { FenceSheet(state: state) }
        .sheet(isPresented: $networking) { NetworkSheet(state: state, path: project.path) }
    }

    /// What the page's chat is made of.
    private struct Basis: Equatable {
        let path, tool, model, engine: String
        @MainActor init(_ state: PickerState) { (path, tool, model, engine) = (state.path, state.tool, state.chosen?.id ?? state.modelID, state.engine.identity) }
    }

    @ViewBuilder private var opening: some View {
        let field = ProjectField(loose: loose, terminal: state.opensInTerminal, choosing: Binding { state.drafts.choosing } set: { state.drafts.choosing = $0 }) { if let draft = state.draft { state.begin(draft) } }
        if let merge = state.git.pending(in: project.path) {
            GitPendingCard(merge: merge) { state.git.lookAgain(project.path) }.padding(.bottom, 18)
        }
        VStack(alignment: .leading, spacing: 12) {
            ChatOpening.QuestionText(words: ChatOpening.question(state.harness.name, folder: project.path))
            if !state.takesWords || state.draft == nil {
                ProjectTerminalField(state: state, field: field)
            } else if let draft = state.draft, let conversation = draft.conversation {
                if conversation.folderTrust != nil { ChatFolderTrustCard(conversation: conversation) }
                ChatComposer(state: state, chat: draft, conversation: conversation, page: field, high: true)
                    // The person asks for it, also before the field is there: then the field hears of it once it is.
                    .onChange(of: state.drafts.focus, initial: true) { _, wanted in
                        guard wanted == project.path else { return }
                        (state.drafts.focus, state.drafts.passing) = (nil, nil)
                        Task { ChatAttachments.focus(conversation) }
                    }
                    // The panel gives the keyboard back.
                    .onChange(of: state.drafts.choosing) { _, open in if !open, state.screen == .projects, !state.searching { ChatAttachments.focus(conversation) } }
                    // Another project's page, in the same place.
                    .onChange(of: project.path) { if state.asksForKeyboard(project.path) { ChatAttachments.focus(conversation) } }
            }
        }
        // Over the line and the chats under it: the lists of commands and files hang down from the field.
        .zIndex(1)
        line.padding(.horizontal, Self.inset).padding(.top, 12)
        if let note = state.harnessNote(state.upgrade), !note.warns {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Image(systemName: "arrow.down.circle").accessibilityHidden(true)
                Text("\(state.harness.name) \(note.text)").lineLimit(2).help(state.harnessNoteHelp(note))
                Button(note.button) { state.act(on: note) }.controlSize(.small).fixedSize().padding(.vertical, -3).help(state.harnessNoteButtonHelp(note))
            }
            .font(.system(size: 12)).foregroundStyle(ChatInk.secondary).padding(.horizontal, Self.inset).padding(.top, 9)
        }
    }

    /// How the next chat would begin, what each chat of the project is given, and the way to that. With less room the last
    /// fact goes first; what is wrong and Project Settings… always stay.
    private var line: some View {
        let word = ProjectWord.of(state)
        return ViewThatFits(in: .horizontal) {
            if word.tone == .quiet { row(word, facts: true) }
            row(word, facts: false)
        }
        .font(.system(size: 12)).foregroundStyle(ChatInk.secondary)
    }
    private func row(_ word: ProjectWord, facts: Bool) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 16) {
            if facts { ProjectWordView(state: state, word: word) { state.drafts.choosing = true }.fixedSize() } else { ProjectWordView(state: state, word: word) { state.drafts.choosing = true } }
            if facts, !loose, let name = state.instructionsName {
                Button { open(.instructions) } label: {
                    HStack(spacing: 5) { Image(systemName: "doc.text").font(.system(size: 11.5)); Text(name) }.fixedSize().contentShape(Rectangle())
                }
                .buttonStyle(.plain).help("Every chat of this project is given these instructions").accessibilityLabel("Instructions, \(name)")
            }
            // What these chats write is in a folder of the app's that nobody would look for.
            if facts, loose {
                Button("Show in Finder") { state.revealLoose() }.buttonStyle(.plain).fixedSize().help(shortened(LooseChats.folder))
            }
            Spacer(minLength: 0)
            Button(loose ? "Settings…" : "Project Settings…") { setting = true }
                .buttonStyle(.plain).fixedSize()
                .panel(isPresented: $setting, arrowEdge: .bottom) { ProjectSettingsPanel(state: state, open: open) }
                .help(loose ? "Keep to This Folder and Launch Options" : "Instructions, Keep to This Folder, Network, Check After Each Turn and Launch Options")
        }
    }

    /// Opens a setting's sheet over the window, once the popover is on its way out.
    private func open(_ kind: ProjectSetting.Kind) {
        setting = false
        switch kind {
        case .instructions: state.showInstructions()
        case .options: state.show(.options)
        case .fence: keeping = true
        case .network: networking = true
        case .check: state.showCheck()
        }
    }

    /// The project's chats; in a project without any, a few things to begin with, as a new chat has them.
    @ViewBuilder private var chats: some View {
        if state.readingChats {
            Text("Reading the chats…").font(.system(size: 13)).foregroundStyle(ChatInk.secondary).padding(.horizontal, Self.inset)
        } else if !Self.lists(state, project.path) {
            // Chats without a project have nothing to begin with, and no heading over nothing.
            if !loose, let draft = state.draft, let conversation = draft.conversation, let folder, state.takesWords, state.available(project.path) {
                ChatStarters(starters: ChatStarter.all(folder, repository: state.repository, file: ChatCommand.instructions[draft.tool]), conversation: conversation)
            }
        } else {
            ProjectChats(state: state)
        }
    }
}

extension PickerState {
    /// The files that tell the agents about the selected project, by name. Nil without any.
    var instructionsName: String? {
        guard let files = instructions.summary(path)?.files else { return nil }
        let names = [files.agents, files.claude].compactMap { $0.map { ($0 as NSString).lastPathComponent } }
        return names.isEmpty ? nil : names.joined(separator: " + ")
    }
}

/// The field where a new chat opens in a terminal, or its harness has no Chat view: nothing is written here, and the
/// button at its end opens the terminal, where the first message is written.
struct ProjectTerminalField: View {
    let state: PickerState
    let field: ProjectField

    var body: some View {
        let place = state.chatPlace == .terminal ? "Terminal" : "its terminal", branch = field.loose ? nil : state.repository?.branch
        let ready = state.can(.newChat)
        VStack(alignment: .leading, spacing: 10) {
            Text("\(state.harness.name) opens in \(place). The first message is written there.")
                .font(.system(size: 14)).foregroundStyle(ChatInk.secondary).fixedSize(horizontal: false, vertical: true)
                .frame(minHeight: 51, alignment: .topLeading)
            HStack(spacing: 2) {
                ProjectRunsButton(state: state, open: field.$choosing, names: ProjectRunsButton.names(state))
                if let branch { ProjectBranchMenu(state: state, branch: branch) }
                Spacer(minLength: 8)
                Button("Open in Terminal") { state.launch("new") }
                    .buttonStyle(.borderedProminent).keyboardShortcut(.defaultAction).disabled(!ready)
                    .help("Start a new chat (Return)")
            }
            .foregroundStyle(ChatInk.secondary).font(.system(size: ChatMenuLabel.size)).padding(.leading, -7)
        }
        .padding(.horizontal, 14).padding(.top, 12).padding(.bottom, 9)
        .frame(maxWidth: .infinity, alignment: .leading)
        .chatLifted(radius: ChatRadius.composer)
    }
}

/// The project's folder is not where it was: nothing can begin here, and what was said can still be read.
struct ProjectGone: View {
    let state: PickerState
    let project: Project

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("\(project.name) isn’t in \(shortened((project.path as NSString).deletingLastPathComponent)) any more")
                .font(.system(size: 20, weight: .semibold)).lineLimit(3).fixedSize(horizontal: false, vertical: true).accessibilityAddTraits(.isHeader)
            Text("Its disk may be away, or the folder was moved or renamed. Put it back, or open it where it is now.")
                .font(.system(size: 13)).foregroundStyle(ChatInk.secondary).fixedSize(horizontal: false, vertical: true).padding(.top, 5)
            HStack(spacing: 8) {
                Button("Open Folder…") { state.chooseFolder() }.buttonStyle(.borderedProminent)
                Button("Look Again") { state.perform(.reload) }
                Button("Remove from History") { state.edit(project, remove: true) }
            }
            .padding(.top, 14)
        }
        .padding(.horizontal, ProjectPage.inset)
    }
}
