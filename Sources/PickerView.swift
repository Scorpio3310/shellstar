import SwiftUI
import AppKit

struct PickerView: View {
    @Bindable var state: PickerState
    /// The room between the window's title and the chat's tools, for Chat | Terminal. See `ToolbarRoom`.
    @State private var headerRoom: CGFloat?
    /// The sidebar was hidden to make room for the chat beside its pane, and comes back by itself. See `SidebarRoom`.
    @State private var sidebarGaveWay = false
    @Environment(\.browserHub) private var browserHub
    @Environment(\.networkHub) private var networkHub
    @Environment(\.sidebarWidth) private var sidebarWidth
    /// How wide the sidebar is now, for what stands over it.
    @State private var sidebarSeen: CGFloat?

    private var selection: Binding<String?> {
        Binding(get: { state.listSelection }, set: { tag in
            // A row of In Chats is only chosen here: the click that opens it is the row's own.
            if let hit = state.inside.hits.first(where: { $0.tag == tag }) { state.inside.chosen = hit.id; return }
            state.inside.chosen = nil
            if let chat = state.terminals.chats.first(where: { SidebarRow.tag($0.id) == tag }) {
                // A click on a chat is to use it, so the keyboard goes with it.
                state.show(chat, focus: [.leftMouseDown, .leftMouseUp].contains(NSApp.currentEvent?.type))
                return
            }
            if let task = state.later.list.waiting.first(where: { SidebarRow.tag(later: $0.id) == tag }) { return state.show(task) }
            // A search finds a project by its chats too, so the project is looked up among all of them.
            guard let item = state.projects.first(where: { $0.path == tag }) else { return }
            // The list moves its own selection with the arrow keys while it has the keyboard, and they go on through it. A
            // click on a project is to write there.
            let click = [.leftMouseDown, .leftMouseUp].contains(NSApp.currentEvent?.type)
            state.drafts.passing = click ? nil : item.path
            state.select(item)
            if click { state.drafts.focus = item.path }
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
                .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { sidebarSeen = $0 }
                // Over the list, beside the button that hides it.
                .toolbar { if state.columns != .detailOnly { SidebarTools(state: state, width: sidebarSeen) } }
                // The last: a column takes its width from the outermost view alone.
                .navigationSplitViewColumnWidth(min: sidebarWidth ?? SidebarRoom.sidebar.least, ideal: sidebarWidth ?? SidebarRoom.sidebar.ideal,
                                              max: sidebarWidth ?? SidebarRoom.sidebar.most)
        } detail: {
            // An open chat brings its own terminal. Nothing here makes one or keeps one.
            Group {
                if let chat = state.terminals.shown { ChatDetail(state: state, chat: chat) }
                else if let task = state.laterTask { LaterTaskPage(state: state, id: task.id).id(task.id) }
                else { ProjectDetail(state: state) }
            }
                .safeAreaInset(edge: .top, spacing: 0) {
                    if let refusal = state.loose.refusal {
                        LooseChatsBanner(refusal: refusal) { state.loose.refusal = nil }.padding(.horizontal, 20).padding(.vertical, 8)
                    }
                }
                // Room for the chat beside its pane: the sidebar cannot be dragged into it, and gives way in a narrow window.
                .navigationSplitViewColumnWidth(min: SidebarRoom.detail(paneOpen), ideal: SidebarRoom.detail(paneOpen))
                .background(SidebarRoom(open: paneOpen, shown: state.columns != .detailOnly, gaveWay: sidebarGaveWay) { step in
                    state.columns = step == .collapse ? .detailOnly : .all
                    sidebarGaveWay = step == .collapse
                })
                // The room left of the chat's tools in the toolbar, which the title, the tools and the engine's capsule change.
                .background(ToolbarRoom(room: $headerRoom, key: "\(state.terminals.shownID?.uuidString ?? state.path) \(state.browserShown) \(engineCapsule) \(corner)"))
                // The window is named after what it shows. The app's name is already in the menu bar.
                .navigationTitle(state.terminals.shown?.name ?? state.selected?.name ?? "Projects")
                // Under the chat's name: its harness and where its folder is. The status bar says the engine and the model.
                .navigationSubtitle(ChatHeader.subtitle(state))
                .toolbar {
                    SidebarCorner(state: state)
                    // In the middle while the engine is not ready: what is wrong, with Start or Reload. See `EngineCapsule`.
                    if engineCapsule {
                        ToolbarItem(placement: .status) { EngineCapsule(state: state) }
                    }
                    if let chat = state.terminals.shown {
                        // Chat | Terminal, for a harness that has a Chat view, in a capsule of its own before the tools, in
                        // words or symbols as far as the toolbar has room for it. See `ChatSurfacePicker.fit`.
                        if let fit = ChatSurfacePicker.fit(chat, room: headerRoom) {
                            ToolbarItem(placement: .primaryAction) { ChatSurfacePicker(state: state, chat: chat, compact: fit == .symbols) }
                            ToolbarSpacer(.fixed, placement: .primaryAction)
                        }
                        // The chat's switches, one group: Keep Mac Awake, what the chat sends and gets (`NetworkButton`),
                        // and the browser, at the trailing end as the pane it opens is. Open Terminal Menu is in the File menu.
                        ToolbarItemGroup(placement: .primaryAction) {
                            KeepAwakeButton(state: state, chat: chat)
                            NetworkButton(state: state, chat: chat)
                            BrowserToggle(state: state)
                        }
                    }
                }
        }
        .modifier(NativeSearch(text: $state.search, focused: $state.searching,
                               placement: .sidebar, prompt: "Search"))
        .sheet(isPresented: presented(.models)) { ModelBrowser(state: state) }
        .modifier(UnloadConfirmation(state: state, screen: .projects))
        .sheet(isPresented: presented(.chats)) { ChatBrowser(state: state) }
        .sheet(isPresented: presented(.options)) { LaunchOptionsSheet(state: state) }
        .sheet(isPresented: presented(.worktree)) { WorktreeSheet(state: state) }
        .sheet(isPresented: presented(.instructions)) { InstructionsSheet(state: state) }
        .sheet(isPresented: presented(.check), onDismiss: { state.closeCheck(); state.laterBack() }) {
            if let editor = state.checkEditor {
                CheckSheet(editor: editor, project: URL(fileURLWithPath: editor.path).lastPathComponent,
                           remove: { state.saveCheck(nil) }, cancel: { state.show(.projects) }, save: { state.saveCheck($0) })
            }
        }
        .sheet(item: Binding(get: { state.loose.going }, set: { state.loose.going = $0 })) { GoOnSheet(state: state, editor: $0) }
        .sheet(isPresented: presented(.later)) { RunLaterSheet(later: state.later, actions: state.laterActions(), fixes: PickerState.laterFixes) }
        .sheet(item: $state.laterReview, onDismiss: { state.git.dismissed() }) { chat in
            if let conversation = chat.conversation { ChatReviewSheet(state: state, conversation: conversation) }
        }
        // Asked for by a task that needs it. The list comes back after it.
        .sheet(isPresented: $state.fencing, onDismiss: { state.show(.later) }) { FenceSheet(state: state) }
        .modifier(CloseConfirmation(state: state))
        .modifier(MoveConfirmation(state: state))
        .modifier(BlockConfirmation(state: state))
        .modifier(UnloadOthersConfirmation(state: state))
        .modifier(InstallNote(state: state))
        .modifier(UpdateConfirmation(state: state))
        .gitDesk(state.git)
        .dropDestination(for: URL.self) { urls, _ in state.open(urls) }
        // Shown again, by the person or by `SidebarRoom`, the sidebar is the person's to hide.
        .onChange(of: state.columns) { _, columns in if columns != .detailOnly { sidebarGaveWay = false } }
    }

    /// Whether the shown chat has the browser or the Network tab open beside it.
    private var paneOpen: Bool {
        guard let chat = state.terminals.shown else { return false }
        return NetworkTab.open(chat.id, network: networkHub ?? state.network, browsers: browserHub ?? state.browsers)
    }

    /// What stands before the title while the sidebar is hidden: its width moves the title. See `SidebarCorner`.
    private var corner: Int { state.columns == .detailOnly ? state.callers : -1 }

    /// Whether the toolbar has the engine's capsule. See `EngineCapsule.shown`.
    /// A project's page says it under its field, beside what else its next chat waits for.
    private var engineCapsule: Bool {
        (state.terminals.shown != nil || state.selected == nil) && EngineCapsule.shown(ChatHeader.Facts(state), starting: state.starting)
    }

    /// One list of the projects with their chats under them. See `SidebarList`.
    private var sidebar: some View { SidebarList(state: state, selection: selection) }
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
