import SwiftUI
import AppKit

// What stands over the sidebar, beside the button that hides it: the bell with the number of chats that need the person,
// and New Chat. Both keep their places whatever the list under them shows or how far it is scrolled.

extension PickerState {
    /// The chats the bell counts: those that wait for the person, that stopped, and that may be going in circles. A turn
    /// that finished unseen has its blue check and is not among them: it waits for nobody.
    var calling: [OpenChat] { terminals.chats.filter { SidebarMood.of($0).calls } }

    /// How many they are, as `ChatWaits` has them: it says so only when a chat comes or goes, and not at every change of one.
    /// With them the list Run Later, once it has ended with nobody there.
    var callers: Int { terminals.waits.since.count + (later.list.news == nil ? 0 : 1) }

    /// The bell's click: the next of the chats it counts, after the one shown and round again. A search that hides them
    /// all is cleared.
    func answerBell() {
        guard closeRequest == nil, moveRequest == nil else { return }
        // The night's list first: it says what its chats need.
        if later.list.news != nil { return show(.later) }
        func next() -> OpenChat? { nextChat { SidebarMood.of($0).calls } }
        if next() == nil, !filter.isEmpty { search = "" }
        // The only one is the one shown: the keyboard goes there.
        guard let chat = next() ?? terminals.shown.flatMap({ SidebarMood.of($0).calls ? $0 : nil }) else { return }
        show(chat, focus: true)
    }

    /// Starts a chat in a project, whatever is shown now.
    func newChat(in project: Project) {
        select(project)
        launch("new")
    }
    /// Where New Chat begins one: where the chat that is shown runs, else in the project that is selected. Nil without a
    /// project, and among the chats that have none.
    var newChatPlace: Project? {
        let place = terminals.shown.map { Project(path: $0.folder) } ?? selected
        return place.flatMap { LooseChats.is($0.path) ? nil : $0 }
    }
    /// What New Chat's click does: a chat where the person is. Before there is a project, one without a project, or where
    /// that can't begin yet, a folder first.
    var newChatCommand: Command {
        if newChatPlace != nil { return .newChat }
        return terminals.shown == nil && selected == nil && !enabled(.looseChat) ? .openFolder : .looseChat
    }
    /// The other projects its menu offers, the one used last first. A worktree's folder is not one of them.
    var newChatPlaces: [Project] {
        let here = newChatPlace?.path
        return Array(recentFolders.lazy.filter {
            $0.path != here && !LooseChats.is($0.path) && self.available($0.path) && self.sidebarPlace(of: $0.path) == $0.path
        }.prefix(Self.newChatOffers))
    }
    static let newChatOffers = 8
}

/// The bell and New Chat over the sidebar, in one capsule. Where the sidebar is too narrow for both beside the window's own
/// buttons, the bell goes first: New Chat is also ⌘N and the + of the project that is chosen.
struct SidebarTools: ToolbarContent {
    let state: PickerState
    /// How wide the sidebar is. Nil: they stand in the window's bar, which has the room.
    var width: CGFloat?
    var placement = ToolbarItemPlacement.automatic

    enum Shown: Equatable { case newChat, bell, both }
    /// How wide the sidebar must be for both: the window's buttons and the sidebar's own take 147 points with their gaps, New
    /// Chat 37 and the bell 47, or 55 with two digits.
    static func both(_ count: Int) -> CGFloat { count > 9 ? 240 : 232 }
    static func shown(_ count: Int, width: CGFloat?) -> Shown {
        count == 0 ? .newChat : (width ?? .infinity) >= both(count) ? .both : .bell
    }

    var body: some ToolbarContent {
        // An item of its own for each: the toolbar keeps an item's width while the divider is dragged, and what came into it
        // then lay over the sidebar's button.
        switch Self.shown(state.callers, width: width) {
        case .newChat: ToolbarItem(placement: placement) { capsule { SidebarNewChat(state: state) } }
        case .bell: ToolbarItem(placement: placement) { capsule { SidebarBell(state: state) } }
        case .both:
            ToolbarItem(placement: placement) {
                capsule {
                    SidebarBell(state: state)
                    SidebarNewChat(state: state)
                }
            }
        }
    }
    private func capsule<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        HStack(spacing: 0, content: content).fixedSize().background(ToolbarMarker(kind: .sidebar))
    }
}

/// The same at the start of the window's bar while the sidebar is hidden, after the button that shows it again: what needs
/// the person is said there too. Nothing while the sidebar is shown.
struct SidebarCorner: ToolbarContent {
    let state: PickerState

    var body: some ToolbarContent {
        if state.columns == .detailOnly { SidebarTools(state: state, placement: .navigation) }
    }
}

/// How many chats need the person, and whether the list Run Later has ended without them. It is there only while one does.
struct SidebarBell: View {
    let state: PickerState

    var body: some View {
        let count = state.callers, news = state.later.list.news
        if count > 0 {
            Button { state.answerBell() } label: {
                HStack(spacing: 3) {
                    Image(systemName: "bell.badge.fill").foregroundStyle(SidebarTone.orange)
                    Text("\(count)").font(.callout.weight(.semibold)).monospacedDigit().foregroundStyle(ChatInk.warning)
                }
                .padding(.horizontal, 2)
            }
            .help(Self.words(count, news: news) + (news == nil ? ". Click to show the next one." : ". Click to open the list."))
            .accessibilityLabel(Self.words(count, news: news))
            .accessibilityHint(news == nil ? "Shows the next one" : "Opens the list")
        }
    }
    static func words(_ count: Int, news: String? = nil) -> String {
        let chats = news == nil ? count : count - 1
        return [news, chats == 0 ? nil : chats == 1 ? "1 chat needs you" : "\(chats) chats need you"].compactMap { $0 }.joined(separator: ". ")
    }
}

/// New Chat. A click begins one where the person is; its menu, on a longer press, asks where.
struct SidebarNewChat: View {
    let state: PickerState

    var body: some View {
        Menu {
            if let place = state.newChatPlace {
                Button("In \(place.name)", systemImage: "folder") { state.perform(.newChat) }.disabled(!state.enabled(.newChat))
                Button("In a New Worktree…", systemImage: "arrow.triangle.branch") { state.perform(.worktreeChat) }
                    .disabled(!state.enabled(.worktreeChat))
            }
            Button("Without a Project", systemImage: LooseChats.symbol) { state.perform(.looseChat) }.disabled(!state.enabled(.looseChat))
            let others = state.newChatPlaces
            if !others.isEmpty {
                Divider()
                ForEach(others) { project in
                    Button(project.name, systemImage: "folder") { state.newChat(in: project) }
                }
            }
            Divider()
            Button(Command.openFolder.title, systemImage: "folder.badge.plus") { state.perform(.openFolder) }
        } label: {
            Label(Command.newChat.title, systemImage: "square.and.pencil")
        } primaryAction: {
            state.perform(state.newChatCommand)
        }
        .menuIndicator(.hidden)
        // The symbol alone would be read as "compose".
        .accessibilityLabel(Command.newChat.title)
        .disabled(!state.enabled(state.newChatCommand))
        .help(state.newChatPlace.map { "New Chat in \($0.name) (⌘N). Hold to choose where." }
              ?? (state.newChatCommand == .openFolder ? "Open a folder to begin a chat in" : "New Chat Without a Project. Hold to choose where."))
    }
}

/// Whether the row that is chosen has the accent colour: only while keys move the selection. The list takes the keyboard
/// with every click, as any list does, and AppKit would draw the row in the accent colour for that alone; so the list
/// draws no selection of its own (`selectionHighlightStyle`), and `SidebarGround` stands behind the row.
@MainActor @Observable final class SidebarKeys {
    /// Keys have moved the selection since the last click, and the list still has the keyboard.
    private(set) var lead = false
    @ObservationIgnored private weak var table: NSTableView?
    @ObservationIgnored private var monitor: Any?
    @ObservationIgnored private var responder: NSKeyValueObservation?
    /// A click on the row that is chosen already, of which the list says nothing. It is seen here, before the list has it: a
    /// gesture on the row takes the click from the list, and no other row could be chosen any more (macOS 26.6).
    @ObservationIgnored var again: () -> Void = {}

    func attach(_ found: NSTableView) {
        // SwiftUI may set the style again as it updates the list, so this is asked at each of its updates.
        if found.selectionHighlightStyle != .none { found.selectionHighlightStyle = .none }
        // A letter finds no row: it would bring another chat, and what follows it would be written there.
        if found.allowsTypeSelect { found.allowsTypeSelect = false }
        guard found !== table else { return }
        table = found
        responder = found.window?.observe(\.firstResponder) { [weak self] window, _ in
            MainActor.assumeIsolated {
                guard let self, self.lead, window.firstResponder !== self.table else { return }
                self.lead = false
            }
        }
        guard monitor == nil else { return }
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] event in
            MainActor.assumeIsolated { self?.pressed(event.window); self?.clicked(event) }
            return event
        }
    }
    /// A click: from now on the pointer chooses.
    func pressed(_ window: NSWindow?) {
        if lead, window === table?.window { lead = false }
    }
    /// A click in the list takes the keyboard there, and it goes on to what is on show: also from the row that is chosen
    /// already, of which the list says nothing.
    func clicked(_ event: NSEvent) {
        guard event.type == .leftMouseDown, let window = event.window, window === table?.window, let clip = table?.enclosingScrollView?.contentView,
              clip.bounds.contains(clip.convert(event.locationInWindow, from: nil)) else { return }
        WritingField.clicked(in: window)
        if let table, case let row = table.row(at: table.convert(event.locationInWindow, from: nil)), row >= 0, row == table.selectedRow { again() }
    }
    /// A key moves the selection. Where nothing in the window has the keyboard, the list gets it, so that Page Up, Page
    /// Down, Home and End go to it as well.
    func moved() {
        guard let table, let window = table.window else { return }
        if window.firstResponder === window { window.makeFirstResponder(table) }
        if window.firstResponder === table, !lead { lead = true }
    }
    isolated deinit {
        if let monitor { NSEvent.removeMonitor(monitor) }
    }
}

extension PickerState {
    /// A click on the row of the chat on show leads to what it asks, wherever its column stands.
    func clickedAgain() {
        guard closeRequest == nil, let chat = terminals.shown, listSelection == SidebarRow.tag(chat.id), chat.conversation?.question != nil else { return }
        show(chat, focus: true)
    }
}

/// What stands behind a row: nothing, or for the one that is chosen a soft grey, and the accent colour while keys lead.
struct SidebarGround: View {
    let chosen: Bool
    let lit: Bool
    static let grey = ChatColumn.tone(NSColor(white: 0, alpha: 0.1), NSColor(white: 1, alpha: 0.13),
                                      contrast: (NSColor(white: 0, alpha: 0.18), NSColor(white: 1, alpha: 0.24)))

    var body: some View {
        RoundedRectangle(cornerRadius: 8, style: .continuous)
            .fill(!chosen ? Color.clear : lit ? Color(nsColor: .selectedContentBackgroundColor) : Self.grey)
            .padding(.horizontal, 10)
    }
}

extension EnvironmentValues {
    /// The row is on the accent colour, where its words and signs are white.
    @Entry var sidebarLit = false
}
