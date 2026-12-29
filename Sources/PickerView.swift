import SwiftUI
import AppKit

struct PickerView: View {
    @Bindable var state: PickerState
    /// What the bar over a chat has room for: where the detail area is in the window, and what `HeaderRoom` found.
    @State private var detail = CGRect(x: SidebarRoom.sidebar.ideal, y: 0, width: SidebarRoom.toolbar, height: 0)
    @State private var found = HeaderRoom.Found()
    @Environment(\.appearsActive) private var active
    /// The sidebar was hidden to make room for the chat beside its pane, and comes back by itself. See `SidebarRoom`.
    @State private var sidebarGaveWay = false
    @Environment(\.browserHub) private var browserHub
    @Environment(\.networkHub) private var networkHub
    @Environment(\.sidebarWidth) private var sidebarWidth
    /// The pane's share of the room beside the chat, as its divider was left.
    @AppStorage(BrowserSplit.key) private var paneShare = BrowserSplit.standard
    /// How wide the sidebar is now, for what stands over it.
    @State private var sidebarSeen: CGFloat?

    /// How tall a sheet over the window may be, for one that gives way (`SheetRoom`).
    private var sheetRoom: CGFloat { detail.height > 0 ? detail.height : .infinity }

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
            guard let item = state.projects.first(where: { $0.path == tag }) ?? tag.flatMap({ LooseChats.is($0) ? Project(path: $0) : nil }) else { return }
            // The list moves its own selection with the arrow keys while it has the keyboard, and they go on through it. A
            // click on a project is to write there.
            let click = [.leftMouseDown, .leftMouseUp].contains(NSApp.currentEvent?.type)
            state.visit(item, click: click)
        })
    }

    private func presented(_ screen: Screen) -> Binding<Bool> {
        Binding(get: { state.screen == screen }, set: { shown in
            if !shown && state.screen == screen { state.show(.projects) }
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
                // Both of these stand before the width: after it, macOS lets the sidebar be dragged into the detail area.
                .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { detail = $0 }
                // Over a chat the bar draws the name itself: it opens a menu, and its line has a lock. See `HeaderTitle`.
                .toolbar(removing: state.terminals.shown == nil ? nil : .title)
                // Room for the chat beside its pane: the sidebar cannot be dragged into it, and gives way in a narrow window.
                .navigationSplitViewColumnWidth(min: SidebarRoom.detail(paneOpen), ideal: SidebarRoom.detail(paneOpen))
                .background(SidebarRoom(open: paneOpen, shown: state.columns != .detailOnly, gaveWay: sidebarGaveWay) { step in
                    state.columns = step == .collapse ? .detailOnly : .all
                    sidebarGaveWay = step == .collapse
                })
                .background { if let chat = state.terminals.shown { headerRoom(chat) } }
                // The window is named after what it shows. The app's name is already in the menu bar.
                .navigationTitle(state.terminals.shown.map(SidebarWords.title) ?? state.selected?.name ?? "Projects")
                .navigationSubtitle(ChatHeader.subtitle(state))
                .toolbar {
                    // The sidebar's bell and New Chat stand before the name while it is hidden.
                    SidebarCorner(state: state)
                    if let chat = state.terminals.shown {
                        let hub = networkHub ?? state.network
                        HeaderToolbar(state: state, chat: chat,
                                      room: HeaderRoom.room(detail: detail, found), again: found.again, capsule: engineCapsule, networkOpen: hub.tabs.contains(chat.id), blocked: hub.blocked.contains(chat.id), pane: paneRoom) { state.reviewed = chat.id }
                    } else if engineCapsule {
                        // Over a project, in the middle while the engine is not ready: what is wrong, with Start or Reload.
                        ToolbarItem(placement: .status) { EngineCapsule(state: state) }
                    }
                }
                // The branch and the changes under the chat's name, again when a reply begins or ends and the window comes in use.
                .task(id: state.placeKey(active)) { if let chat = state.terminals.shown { await state.places.look(chat.folder, state.services) } }
        }
        .modifier(NativeSearch(text: $state.search, focused: $state.searching,
                               placement: .sidebar, prompt: "Search"))
        .sheet(isPresented: presented(.models)) { ModelBrowser(state: state) }
        .modifier(UnloadConfirmation(state: state, screen: .projects))
        .sheet(isPresented: presented(.chats)) { ChatBrowser(state: state, room: sheetRoom) }
        .chatNaming(state, over: .projects)
        .sheet(isPresented: presented(.options)) { LaunchOptionsSheet(state: state) }
        .sheet(isPresented: presented(.worktree)) { WorktreeSheet(state: state) }
        .sheet(isPresented: presented(.instructions)) { InstructionsSheet(state: state) }
        // Commit… in it opens its own sheet once this one has gone.
        .sheet(isPresented: Binding(get: { reviewing != nil }, set: { if !$0 { state.reviewed = nil } }), onDismiss: { state.git.dismissed() }) {
            if let reviewing { ChatReviewSheet(state: state, conversation: reviewing) }
        }
        .sheet(isPresented: presented(.check), onDismiss: { state.closeCheck(); state.laterBack(); state.awayBack() }) {
            if let editor = state.checkEditor {
                CheckSheet(editor: editor, project: URL(fileURLWithPath: editor.path).lastPathComponent, room: sheetRoom,
                           remove: { state.saveCheck(nil) }, cancel: { state.show(.projects) }, save: { state.saveCheck($0) })
            }
        }
        .sheet(item: Binding(get: { state.keeping }, set: { if $0 == nil { state.closeKeeping() } })) { editor in
            KeepTaskSheet(editor: editor, room: sheetRoom, close: { state.closeKeeping() }, openBenchmark: {
                state.closeKeeping()
                state.ownDesk.open()
            })
        }
        .sheet(item: $state.prompting) { editor in KeepPromptSheet(editor: editor, room: sheetRoom) { state.show(kept: $0.command) } }
        .sheet(item: Binding(get: { state.loose.going }, set: { state.loose.going = $0 })) { GoOnSheet(state: state, editor: $0) }
        // The page of the chats without a project came before the engine's answer: the first harness and model come with it.
        .onChange(of: state.looseUnsettled, initial: true) { _, waits in if waits { Task { await state.settleLoose() } } }
        .sheet(isPresented: presented(.later)) { RunLaterSheet(later: state.later, room: sheetRoom, actions: state.laterActions(), fixes: PickerState.laterFixes) }
        .sheet(isPresented: Binding(get: { leaving != nil }, set: { if !$0 { state.leavingAlone = nil } })) {
            if let leaving { AwaySheet(state: state, chat: leaving, room: sheetRoom) }
        }
        // Asked for by a task that needs it. The list comes back after it.
        .sheet(isPresented: $state.fencing, onDismiss: { state.show(.later) }) { FenceSheet(state: state) }
        .modifier(CloseConfirmation(state: state))
        .modifier(MoveConfirmation(state: state))
        .modifier(BlockConfirmation(state: state))
        .modifier(OutsideConfirmation(state: state))
        .modifier(OlderConfirmation(state: state))
        .modifier(GatewayConfirmation(state: state))
        .modifier(UnloadOthersConfirmation(state: state))
        .modifier(InstallNote(state: state))
        .modifier(FirstModelNote(state: state))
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

    /// How much of the bar is the pane's: as much as `BrowserSplitView` gives it of the detail area.
    private var paneRoom: SidePaneShare {
        guard paneOpen, let chat = state.terminals.shown else { return .closed }
        if (browserHub ?? state.browsers).expanded.contains(chat.id), (networkHub ?? state.network).covers[chat.id] == nil { return .over }
        return .beside(BrowserSplit.widths(detail.width, share: state.paneDrag ?? paneShare).pane)
    }

    /// The conversation that Review shows. Nil once its chat is closed or in the terminal.
    private var reviewing: ChatSessionController? { state.terminals.chats.first { $0.id == state.reviewed }?.conversation }
    /// The chat that is to go on without the person. Nil once it is closed or in the terminal.
    private var leaving: OpenChat? { state.terminals.chats.first { $0.id == state.leavingAlone && $0.conversation != nil } }
    private func headerRoom(_ chat: OpenChat) -> some View {
        // The name and what stands beside it change what there is to lay out.
        HeaderRoom(found: $found, detail: $detail,
                   key: "\(chat.id) \(SidebarWords.title(chat)) \(state.headerLine(chat).words) \(chat.wakeful) \(chat.away != nil) \(chat.movesLater) \(engineCapsule) \(state.columns == .detailOnly ? state.callers : -1) \(paneRoom)")
    }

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
