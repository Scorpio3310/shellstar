import SwiftUI
import AppKit

struct PickerView: View {
    @Bindable var state: PickerState
    /// How wide the capsule in the middle of the toolbar may be. See `ToolbarRoom`.
    @State private var headerRoom: CGFloat?

    private var selection: Binding<String?> {
        Binding(get: { state.sidebarSelection }, set: { tag in
            if let chat = state.terminals.chats.first(where: { SidebarRow.tag($0.id) == tag }) {
                // A click on a chat is to use it, so the keyboard goes with it.
                state.show(chat, focus: [.leftMouseDown, .leftMouseUp].contains(NSApp.currentEvent?.type))
                return
            }
            // A search finds a project by its chats too, so the project is looked up among all of them.
            guard let item = state.projects.first(where: { $0.path == tag }) else { return }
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
                // The room the capsule has in the toolbar, which the title and the buttons change.
                .background(ToolbarRoom(room: $headerRoom, key: "\(state.terminals.shownID?.uuidString ?? state.path) \(state.browserShown)"))
                // The window is named after what it shows. The app's name is already in the menu bar.
                .navigationTitle(state.terminals.shown?.name ?? state.selected?.name ?? "Projects")
                // Under the chat's folder, where it is: the model, the harness and the engine are in the capsule.
                .navigationSubtitle(state.terminals.shown.map { shortened($0.folder) } ?? "")
                .toolbar {
                    // Chat | Terminal, for a harness that has a Chat view, in a capsule of its own, as far as the toolbar has
                    // room for it beside the harness's capsule, which gives it the room it takes. See `ChatSurfacePicker.fit`.
                    let fit = ChatSurfacePicker.fit(state.terminals.shown, room: headerRoom)
                    if let chat = state.terminals.shown, let fit {
                        ToolbarItem(placement: .status) { ChatSurfacePicker(state: state, chat: chat, compact: fit == .symbols) }
                        ToolbarSpacer(.fixed, placement: .status)
                    }
                    // What the chat runs on, with Start or Reload when the engine is not ready. See `ChatHeader`.
                    ToolbarItem(placement: .status) { ChatHeader(state: state, room: headerRoom.map { ChatSurfacePicker.rest($0, fit) }) }
                    ToolbarItemGroup(placement: .primaryAction) {
                        if let chat = state.terminals.shown {
                            KeepAwakeToggle(state: state, chat: chat).help(KeepAwakeToggle.help)
                        }
                        Button("Open Terminal Menu", systemImage: "terminal") { state.openTerminal() }
                            .help("Open Terminal Menu")
                        // What the chat sends and gets. See `NetworkButton`.
                        if let chat = state.terminals.shown { NetworkButton(state: state, chat: chat) }
                    }
                    // At the trailing end, as the pane it opens is.
                    if state.terminals.shown != nil {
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
