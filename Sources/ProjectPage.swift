import SwiftUI

/// The detail area while no chat is shown: the selected project's page, or the page without one (StartPage.swift), or that a search
/// found nothing.
struct ProjectDetail: View {
    let state: PickerState

    var body: some View {
        if let project = state.selected {
            ProjectPage(state: state, project: project)
        } else if state.filter.isEmpty {
            // No project is chosen: the page for that comes at once.
            Rectangle().fill(ChatColumn.page).onAppear { state.standAtStart() }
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

/// A project's page, where its next chat begins: what it is, the field the first message is written in, on a tray that says what
/// the chat is given and where it works (ProjectTray.swift), one line under it for what is in the way, and the project's chats. It stands in the middle of the window, a
/// little above its middle, and nothing that comes or goes moves it. The project's name and its path are in the window's title.
struct ProjectPage: View {
    let state: PickerState
    let project: Project
    /// The popover of the tray that is open.
    /// The sheet of Keep to This Folder.
    @State private var keeping = false
    /// The sheet of the project's Network.
    @State private var networking = false
    /// The sheet of Keep Chats…
    @State private var saving = false
    @State private var folder: ChatProject?
    @State private var foot: CGFloat?

    /// How wide the field and all that stands under it is at most.
    static let width: CGFloat = 820
    /// How far the words stand in from the field's edge: under its first letter.
    static let inset: CGFloat = 14
    /// The room over the title in a low window, and over a chat without a message.
    static let least: CGFloat = 26
    /// The room under it all.
    static let under: CGFloat = 24
    /// How much stands on the page with five chats: with less room than that and the space over it, that space gives way first.
    static let whole: CGFloat = 510

    /// The room over the title. It goes by the window's height alone, so that nothing moves when the chats have been read,
    /// when words wrap in the field or when a line comes under it.
    static func over(_ height: CGFloat) -> CGFloat { max(least, min((height * 0.26).rounded(), (height - whole).rounded())) }

    /// How wide the field and its tray are in a page of `width`. A Mac that always shows its scroll bars has less room by one.
    static func across(_ width: CGFloat, bars: NSScroller.Style = NSScroller.preferredScrollerStyle) -> CGFloat {
        min(Self.width, width - ChatColumn.margin * 2 - (bars == .legacy ? NSScroller.scrollerWidth(for: .regular, scrollerStyle: .legacy) : 0))
    }

    /// Whether the shown project has chats to list, open or earlier ones.
    static func lists(_ state: PickerState, _ path: String) -> Bool {
        !state.chats.isEmpty || state.sidebar.first { $0.project.path == path }?.chats.isEmpty == false
    }

    private var loose: Bool { LooseChats.is(project.path) }

    var body: some View {
        GeometryReader { room in
            ScrollView {
                VStack(spacing: 0) {
                    if state.available(project.path) { opening(Self.across(room.size.width)) } else {
                        ProjectGone(state: state, project: project).frame(maxWidth: .infinity, alignment: .leading).padding(.bottom, 30)
                    }
                    if state.starts { StartFolder(state: state) } else { chats }
                    if state.screen == .projects, !state.available(project.path) { Feedback(state: state).padding(.top, 18) }
                }
                .frame(maxWidth: Self.width)
                .padding(.horizontal, ChatColumn.margin).padding(.top, Self.over(room.size.height)).padding(.bottom, Self.under)
                .frame(maxWidth: .infinity)
            }
            .scrollBounceBehavior(.basedOnSize)
            .scrollEdgeEffectStyle(.hard, for: .top)
            .safeAreaInset(edge: .bottom, spacing: 0) { if state.starts { StartFoot(state: state) } }
        }
        .background(ChatColumn.page)
        .onGeometryChange(for: CGFloat.self) { $0.frame(in: .global).maxY } action: { foot = $0 }
        .environment(\.chatFoot, foot)
        // As the chat that begins here will have it, Paper's page too.
        .environment(\.chatType, state.chatType)
        // The chat that is written here is the project's as it is now: its harness, its model and its engine.
        .onChange(of: Basis(state), initial: true) { state.settleDraft() }
        .onChange(of: project.path) { state.drafts.choosing = false; state.worktreeFault = "" }
        .task(id: project.path) {
            let path = project.path
            state.refreshInstructions(path)
            folder = await Task.detached { ChatProject.read(path) }.value
        }
        // Again when a chat of the app's has begun or gone, and after a commit or a merge of its own.
        .task(id: Trees(state)) { await state.lookAtTrees() }
        .task(id: Trees(state)) { if let git = state.gitHere { await state.git.look(git) } }
        // Read again for another project or harness: the file may have changed since, by another window or by hand.
        .task(id: project.path + "\n" + state.tool) { state.setFence(project.path) }
        .onChange(of: state.fence(for: project.path).choice) { state.followFence() }
        .sheet(isPresented: $keeping) { FenceSheet(state: state) }
        .sheet(isPresented: $networking) { NetworkSheet(state: state, path: project.path) }
        // Words of the last step, as the line itself has gone then.
        .sheet(isPresented: $saving) { KeepChatsSheet(state: state, shown: project.path) { state.sayKept($0) } }
        // At once, and on: days pass on a page that stays open.
        .task(id: project.path) {
            while !Task.isCancelled {
                await state.lookAtKeeping()
                try? await Task.sleep(for: .seconds(600))
            }
        }
        // The tray says how long the instructions are, and they may have been written in an editor meanwhile.
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            state.refreshInstructions(project.path)
            Task { await state.lookAtKeeping() }
        }
    }

    /// What the page's chat is made of.
    private struct Basis: Equatable {
        let path, tool, model, engine: String
        /// Its folder is there: what waited for it can come back (`PickerState.settleDraft`).
        let there: Bool
        @MainActor init(_ state: PickerState) {
            (path, tool, model, engine) = (state.path, state.tool, state.chosen?.id ?? state.modelID, state.engine.identity)
            there = state.available(state.path)
        }
    }
    /// What a look at the worktrees follows.
    private struct Trees: Equatable {
        let path: String, branch: String?, chats, round: Int, saysFolder: Bool
        @MainActor init(_ state: PickerState) { (path, branch, chats, round, saysFolder) = (state.path, state.repository?.branch, state.terminals.chats.count, state.places.round, state.place.saysFolder) }
    }

    /// `width`: the field's and the tray's.
    @ViewBuilder private func opening(_ width: CGFloat) -> some View {
        let field = ProjectField(loose: loose, terminal: state.opensInTerminal, choosing: Binding { state.drafts.choosing } set: { state.drafts.choosing = $0 }) { if let draft = state.draft { state.begin(draft) } }
        VStack(spacing: 18) {
            if state.starts { StartTitle() } else { ChatOpening.Title(folder: project.path) }
            VStack(alignment: .leading, spacing: 12) {
                ProjectTray(state: state, width: width, open: setting, show: open) {
                    if !state.takesWords || state.draft == nil {
                        ProjectTerminalField(state: state, field: field)
                    } else if let draft = state.draft, let conversation = draft.conversation {
                        ChatComposer(state: state, chat: draft, conversation: conversation, page: field, high: true, aster: state.starts ? AsterPlace(state: state, chat: draft, conversation: conversation, scroll: .page, begun: false) : nil)
                            .coordinateSpace(.named(ChatDock.space))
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
                .zIndex(1)
                // Under the field, which stays where it is.
                if state.takesWords, let conversation = state.draft?.conversation, conversation.folderTrust != nil { ChatFolderTrustCard(conversation: conversation) }
            }
        }
        // Over the line and the chats under it: the lists of commands and files hang down from the field.
        .zIndex(1)
        // A note has its place in the room over the chats, so that they stay where they are.
        notes.padding(.top, 10).padding(.bottom, 10).frame(minHeight: 40, alignment: .top)
    }

    /// Which place of the tray has its popover open. It is one of the page's panels: they have the keys while they are open.
    private var setting: Binding<ProjectSetting.Kind?> {
        Binding { state.drafts.panel?.setting } set: { state.drafts.panel = $0.flatMap(ChoicePanels.Panel.init) }
    }

    /// Opens the panel where what is wrong is chosen: the harness's or the model's.
    private func choose() { state.drafts.panel = state.harness.unavailable.isEmpty ? .model : .harness }

    /// What there is to say, a line each, and none without it: what would keep the chat from beginning, with what helps, and that
    /// what is written leaves this Mac; what became of its worktree, what the app says of the last step, a chat that Claude Code is about to delete, an update of the harness, and a merge that git was stopped in.
    @ViewBuilder private var notes: some View {
        let word = ProjectWord.of(state)
        VStack(alignment: state.starts ? .leading : .center, spacing: 7) {
            if !word.isEmpty { ProjectWordView(state: state, word: word) { choose() } }
            if state.starts { StartOverrides(state: state) }
            // Also where something is in the way: it is to be known before anything is written.
            if word.tone == .warning || word.sign == .busy, let leaves = ProjectWord.leaves(state) { ProjectWordView(state: state, word: leaves) {} }
            if state.worktreeBusy {
                HStack(spacing: 6) { ProgressView().controlSize(.mini); Text("git is checking out the files…") }.accessibilityElement(children: .combine)
            } else if !state.worktreeFault.isEmpty {
                Label(state.worktreeFault, systemImage: "exclamationmark.triangle.fill").foregroundStyle(ChatInk.warning).textSelection(.enabled)
                    .lineLimit(4).fixedSize(horizontal: false, vertical: true)
            }
            if state.screen == .projects { Feedback(state: state) }
            if let going = state.keepingLine {
                KeepChatsLine(going: state.named(going), folder: project.path, now: state.keeper.now, calendar: state.keeper.source.calendar) { saving = true }
            }
            if let note = state.harnessNote(state.upgrade), !note.warns {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Image(systemName: "arrow.down.circle").accessibilityHidden(true)
                    Text("\(state.harness.name) \(note.text)").lineLimit(2).help(state.harnessNoteHelp(note))
                    Button(note.button) { state.act(on: note) }.controlSize(.small).fixedSize().padding(.vertical, -3).help(state.harnessNoteButtonHelp(note))
                }
            }
            if let merge = state.git.pending(in: project.path) { GitPendingCard(merge: merge) { state.git.lookAgain(project.path) }.padding(.top, 5) }
        }
        .font(.system(size: ProjectLineType.size)).foregroundStyle(ChatInk.secondary).padding(.horizontal, Self.inset)
        // Under the question, which begins at the left.
        .frame(maxWidth: .infinity, alignment: state.starts ? .leading : .center)
    }

    /// Opens a setting's own window over this one, once the popover is on its way out: a sheet can't hang on a popover that closes.
    private func open(_ kind: ProjectSetting.Kind) {
        setting.wrappedValue = nil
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
            Text("Reading the chats…").font(.system(size: 13)).foregroundStyle(ChatInk.secondary).padding(.horizontal, Self.inset).frame(maxWidth: .infinity, alignment: .leading)
        } else if !Self.lists(state, project.path) {
            // Chats without a project have nothing to begin with, and no heading over nothing.
            if !loose, let draft = state.draft, let conversation = draft.conversation, let folder, state.takesWords, state.available(project.path) {
                ChatStarters(starters: ChatStarter.all(folder, repository: state.repository, file: ChatCommand.instructions[draft.tool]), conversation: conversation)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        } else {
            ProjectChats(state: state)
        }
    }
}

/// The size of the words on the tray and under it.
enum ProjectLineType { static let size: CGFloat = 12 }

/// The field where a new chat opens in a terminal, or its harness has no Chat view: nothing is written here, and the
/// button at its end opens the terminal, where the first message is written.
struct ProjectTerminalField: View {
    let state: PickerState
    let field: ProjectField

    var body: some View {
        let place = state.chatPlace == .terminal ? "the Terminal app" : "its terminal"
        let ready = state.available(state.path) && state.catalog.state == .ready && !state.launching && !state.worktreeBusy
        VStack(alignment: .leading, spacing: 10) {
            Text("\(state.harness.name) opens in \(place). The first message is written there.")
                .font(.system(size: 14)).foregroundStyle(ChatInk.secondary).fixedSize(horizontal: false, vertical: true)
                .frame(minHeight: 51, alignment: .topLeading)
            HStack(spacing: 2) {
                ChatChoices(state: state, chat: nil, conversation: nil, page: field)
                Spacer(minLength: 8)
                Button("Open in Terminal") { state.beginInTerminal() }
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
