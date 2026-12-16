import SwiftUI
import AppKit

struct PickerView: View {
    @Bindable var state: PickerState

    private var selection: Binding<String?> {
        Binding(get: { state.terminals.shownID.map(OpenChatRow.tag) ?? state.selected?.path }, set: { path in
            if let chat = state.terminals.chats.first(where: { OpenChatRow.tag($0.id) == path }) {
                // A click on a chat is to use it, so the keyboard goes with it.
                state.show(chat, focus: [.leftMouseDown, .leftMouseUp].contains(NSApp.currentEvent?.type))
                return
            }
            guard let item = state.matches.first(where: { $0.path == path }) else { return }
            state.select(item)
        })
    }

    private func presented(_ screen: Screen) -> Binding<Bool> {
        Binding(get: { state.screen == screen }, set: { shown in
            // The sheet that waits for git stays until git is done.
            if !shown && state.screen == screen && !(screen == .worktree && state.worktreeBusy) { state.show(.projects) }
        })
    }

    var body: some View {
        NavigationSplitView(columnVisibility: $state.columns) {
            sidebar
                .navigationSplitViewColumnWidth(min: 190, ideal: 242, max: 310)
        } detail: {
            // An open chat brings its own terminal. Nothing here makes one or keeps one.
            Group {
                if let chat = state.terminals.shown { ChatDetail(state: state, chat: chat) }
                else { ProjectDetail(state: state) }
            }
                // The window is named after what it shows. The app's name is already in the menu bar.
                .navigationTitle(state.terminals.shown?.name ?? state.selected?.name ?? "Projects")
                .navigationSubtitle(state.terminals.shown?.model ?? "")
                .toolbar {
                    ToolbarItem(placement: .status) { serverStatus }
                        .sharedBackgroundVisibility(.hidden)
                    ToolbarItemGroup(placement: .primaryAction) {
                        if let chat = state.terminals.shown {
                            KeepAwakeToggle(state: state, chat: chat).help(KeepAwakeToggle.help)
                        }
                        // There is nothing to start while the engine is not installed, or not one the app starts.
                        // Reload looks again.
                        if !waiting && state.catalog.state == .offline && !state.absent && state.engine.has(.start) {
                            Button("Start \(state.engine.name)", systemImage: "play.fill") { state.startServer() }
                                .help("Start \(state.engine.name)")
                        } else if !waiting && state.catalog.state != .ready {
                            Button("Reload", systemImage: "arrow.clockwise") { state.perform(.reload) }
                                .help("Reload (⌘R)")
                        }
                        Button("Open Terminal Menu", systemImage: "terminal") { state.openTerminal() }
                            .help("Open Terminal Menu")
                    }
                    // At the trailing end, as the pane it opens is.
                    if state.terminals.shown != nil {
                        // Expand Browser before it, while the browser is open: the two share one capsule.
                        if state.browserShown {
                            ToolbarItem(placement: .primaryAction) { BrowserExpandToggle(state: state) }
                        }
                        ToolbarItem(placement: .primaryAction) { BrowserToggle(state: state) }
                    }
                }
        }
        .modifier(NativeSearch(text: $state.search, focused: $state.searching,
                               placement: .sidebar, prompt: "Search Projects"))
        .sheet(isPresented: presented(.models)) { ModelBrowser(state: state) }
        .modifier(UnloadConfirmation(state: state, screen: .projects))
        .sheet(isPresented: presented(.chats)) { ChatBrowser(state: state) }
        .sheet(isPresented: presented(.options)) { LaunchOptionsSheet(state: state) }
        .sheet(isPresented: presented(.worktree)) { WorktreeSheet(state: state) }
        .modifier(CloseConfirmation(state: state))
        .modifier(UnloadOthersConfirmation(state: state))
        .modifier(InstallNote(state: state))
        .modifier(UpdateConfirmation(state: state))
        .dropDestination(for: URL.self) { urls, _ in state.open(urls) }
    }

    private var sidebar: some View {
        ScrollViewReader { proxy in
            let projects = state.matches, open = state.terminals.chats
            let sections = [(title: "Pinned", items: projects.filter(\.pinned)),
                            (title: "Recent", items: projects.filter { !$0.pinned })]
                .filter { !$0.items.isEmpty }
            List(selection: selection) {
                if !open.isEmpty {
                    Section("Open Chats") {
                        ForEach(open) { chat in
                            OpenChatRow(chat: chat) { state.requestClose(chat) }
                                .tag(OpenChatRow.tag(chat.id))
                        }
                    }
                }
                ForEach(sections, id: \.title) { section in
                    Section(section.title) {
                        ForEach(section.items) { project in
                            ProjectRow(project: project, available: state.available(project.path)) {
                                state.edit(project, remove: false)
                            }
                            .tag(project.id)
                        }
                    }
                }
                if projects.isEmpty {
                    Text(state.filter.isEmpty ? "No recent folders" : "No results")
                        .foregroundStyle(.secondary).selectionDisabled()
                }
            }
            .listStyle(.sidebar)
            // AppKit can reenter the outline delegate when a section reappears
            // above the selection. Only rebuild when the set of sections changes.
            .id((open.isEmpty ? [] : ["Open Chats"]) + sections.map(\.title))
            .contextMenu(forSelectionType: String.self) { ids in
                if let chat = open.first(where: { ids.contains(OpenChatRow.tag($0.id)) }) {
                    Button("Show in Finder", systemImage: "folder") { state.reveal(Project(path: chat.folder)) }
                    KeepAwakeToggle(state: state, chat: chat)
                    Divider()
                    Button("Close Chat", systemImage: "xmark") { state.requestClose(chat) }
                } else if let item = state.projects.first(where: { ids.contains($0.id) }) {
                    Button("Change Model…", systemImage: "cpu") {
                        state.select(item)
                        state.show(.models)
                    }
                    Button("Show in Finder", systemImage: "folder") { state.reveal(item) }
                        .disabled(!state.available(item.path))
                    Button(state.title(.editor), systemImage: "chevron.left.forwardslash.chevron.right") {
                        state.openInEditor(item)
                    }
                    .disabled(state.editor == nil || !state.available(item.path))
                    Button(item.pinned ? "Unpin" : "Pin", systemImage: item.pinned ? "pin.slash" : "pin") {
                        state.edit(item, remove: false)
                    }
                    Divider()
                    Button("Remove from History", systemImage: "minus.circle") { state.edit(item, remove: true) }
                } else {
                    Button("Open Folder…", systemImage: "folder.badge.plus") { state.chooseFolder() }
                }
            } primaryAction: { ids in
                if let chat = open.first(where: { ids.contains(OpenChatRow.tag($0.id)) }) {
                    state.show(chat, focus: true)
                } else if let item = state.matches.first(where: { ids.contains($0.id) }) {
                    state.select(item)
                    state.launch("new")
                }
            }
            .task(id: state.path) {
                // AppKit must finish updating the list before a scroll request.
                await Task.yield()
                guard !Task.isCancelled, !state.path.isEmpty else { return }
                proxy.scrollTo(state.path)
            }
            // Under the list, as Reminders has Add List: a new folder joins the projects here. Beside the
            // chat's own buttons in the toolbar it looked like something to do with that chat.
            .safeAreaInset(edge: .bottom, spacing: 0) {
                HStack {
                    Button(Command.openFolder.title, systemImage: "plus.circle") { state.perform(.openFolder) }
                        .buttonStyle(.borderless).foregroundStyle(.secondary)
                        .help("Open Folder (⌘O)")
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, 14).padding(.vertical, 10)
            }
        }
    }

    private var waiting: Bool {
        state.starting || [.checking, .loading].contains(state.catalog.state)
    }

    private var serverStatus: some View {
        HStack(spacing: 5) {
            if waiting {
                ProgressView().controlSize(.small)
            } else {
                Image(systemName: "circle.fill")
                    .font(.caption2).imageScale(.small)
                    .foregroundStyle(state.catalog.state == .ready && !state.unresponsive ? .green : .orange)
            }
            Text(state.status).font(.callout).foregroundStyle(.secondary).lineLimit(1)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(state.engine.name) status")
        .accessibilityValue(state.status)
        .help(state.unresponsive ? "\(state.engine.name) has not answered for a while. It may be busy with a long prompt." : state.catalog.message)
    }
}

private struct ProjectRow: View {
    let project: Project
    let available: Bool
    let togglePin: () -> Void
    @State private var hovering = false

    var body: some View {
        HStack {
            Label(project.name, systemImage: available ? "folder" : "externaldrive.badge.exclamationmark")
                .lineLimit(1).truncationMode(.middle)
                .accessibilityValue(available ? "" : "Folder unavailable")
            Spacer(minLength: 4)
            if hovering || project.pinned {
                Button(project.pinned ? "Unpin" : "Pin", systemImage: project.pinned ? "pin.fill" : "pin",
                       action: togglePin)
                    .labelStyle(.iconOnly).buttonStyle(.borderless).foregroundStyle(.secondary)
                    .help(project.pinned ? "Unpin (F)" : "Pin (F)")
            } else if project.time > 0 {
                let date = Date(timeIntervalSince1970: Double(project.time))
                Text(date, format: .relative(presentation: .numeric, unitsStyle: .narrow))
                    .font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
        }
        .onHover { hovering = $0 }
        .help(shortened(project.path))
    }
}

// Use the system search field and its standard focus, cancel and clear actions.
struct NativeSearch: ViewModifier {
    @Binding var text: String
    @Binding var focused: Bool
    var placement: SearchFieldPlacement
    var prompt: LocalizedStringKey
    @FocusState private var field: Bool

    func body(content: Content) -> some View {
        content.searchable(text: $text, placement: placement, prompt: prompt)
            .searchFocused($field)
            .onChange(of: focused) { _, value in field = value }
            .onChange(of: field) { _, value in focused = value }
    }
}
