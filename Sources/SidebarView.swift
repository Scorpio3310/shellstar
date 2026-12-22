import SwiftUI
import AppKit

extension EnvironmentValues {
    /// The project whose row the checks' pictures draw as if the pointer were over it.
    @Entry var sidebarPointer: String? = nil
}

/// The window's sidebar: the projects, each with its open chats under it, in one list. What it lists, and in which
/// order, is `PickerState.sidebar`. Search stays at the top and Open Folder… at the bottom. When a chat that waits or
/// stopped is out of view, a capsule over Open Folder… says so, and which way it is.
struct SidebarList: View {
    let state: PickerState
    let selection: Binding<String?>
    /// Follows which rows are in view. One for the list, for as long as it is there.
    @State private var watch = SidebarWatch()

    var body: some View {
        ScrollViewReader { proxy in
            let groups = state.sidebar, rows = PickerState.rows(of: groups)
            let edges = PickerState.outOfView(rows, inView: PickerState.inView(state.sidebarSpan, rows: rows))
            List(selection: selection) {
                ForEach(rows) { row in
                    switch row {
                    case .project(let group):
                        SidebarProjectRow(group: group, available: state.available(group.project.path),
                                          newChat: group.unlisted ? nil : { newChat(in: group.project) },
                                          fold: { every in state.fold(group.project.path, !group.folded, every: every) })
                            .background(SidebarWatchSpot(watch: watch))
                            .tag(row.id)
                            .selectionDisabled(group.unlisted)
                    case .chat(let chat, _):
                        SidebarChatRow(chat: chat) { state.requestClose(chat) }
                            .tag(row.id)
                    }
                }
                if groups.isEmpty, state.inside.below != .chats {
                    Text(state.filter.isEmpty ? "No projects" : "No results")
                        .foregroundStyle(.secondary).selectionDisabled()
                }
                ChatSearchRows(search: state.inside, project: projectName, available: state.available, open: state.open(found:)) {
                    Task { await state.inside.showAll() }
                }
            }
            .listStyle(.sidebar)
            .contextMenu(forSelectionType: String.self) { ids in menu(for: ids, rows: rows) } primaryAction: { ids in
                if let hit = state.inside.hits.first(where: { ids.contains($0.tag) }) { return state.open(found: hit) }
                guard let row = rows.first(where: { ids.contains($0.id) }) else { return }
                if let chat = row.chat {
                    state.show(chat, focus: true)
                } else if !row.group.unlisted {
                    newChat(in: row.group.project)
                }
            }
            .task(id: state.path) {
                // AppKit must finish updating the list before a scroll request.
                await Task.yield()
                guard !Task.isCancelled, !state.path.isEmpty, state.terminals.shownID == nil else { return }
                reveal(state.sidebarSelection ?? state.path, proxy)
            }
            // A chat shown from the menu bar, a notification, the capsule or the keys is scrolled to where it is.
            .task(id: state.terminals.shownID) {
                await Task.yield()
                guard !Task.isCancelled, let id = state.terminals.shownID else { return }
                reveal(SidebarRow.tag(id), proxy)
            }
            // The arrows went to a row of In Chats.
            .task(id: state.inside.chosen) {
                await Task.yield()
                guard !Task.isCancelled, let id = state.inside.chosen else { return }
                proxy.scrollTo(ChatHit.tag(id))
            }
            .sheet(isPresented: Binding(get: { state.inside.all != nil }, set: { if !$0 { state.inside.closeAll() } })) {
                ChatSearchAll(search: state.inside, project: projectName, available: state.available, open: state.open(found:)) { state.inside.closeAll() }
            }
            // Under the list, as Reminders has Add List: a new folder joins the projects here. Beside the chat's own
            // buttons in the toolbar it looked like something to do with that chat. The bar fades the rows that scroll
            // under it. The capsules are in it, over Open Folder…: there one takes its room without moving a row, and
            // covers none in view. Floating under the search field, the capsule for chats above covered the first row's
            // title; in a bar of its own there, it pushed every row down under the pointer as it came.
            .safeAreaBar(edge: .bottom, spacing: 0) {
                VStack(spacing: 0) {
                    if edges.above.any {
                        SidebarCapsule(tally: edges.above, up: true) { reach(edges.above.nearest) }
                            .padding(.top, 6)
                    }
                    if edges.below.any {
                        SidebarCapsule(tally: edges.below, up: false) { reach(edges.below.nearest) }
                            .padding(.top, edges.above.any ? 4 : 6)
                    }
                    HStack {
                        Button(Command.openFolder.title, systemImage: "plus.circle") { state.perform(.openFolder) }
                            .buttonStyle(.borderless).foregroundStyle(.secondary)
                            .help("Open Folder (⌘O)")
                        Spacer(minLength: 0)
                    }
                    .padding(.horizontal, 14).padding(.vertical, 10)
                }
            }
            // Rows that come, go or fold above the rows in view move them without a scroll: the list is measured again.
            .onChange(of: rows.map(\.id), initial: true) { _, ids in watch.listed(ids) }
            .onChange(of: state.inside.below != .nothing, initial: true) { _, more in watch.more = more }
            .onAppear {
                watch.changed = { span in if state.sidebarSpan != span { state.sidebarSpan = span } }
                // The list may have been found before this: it is measured again for the state.
                watch.soon()
            }
        }
    }

    /// Scrolls a row into the middle of the list, unless it is in view already. The list's own scrolling would leave a
    /// row at its edge under the bar at the bottom, and the list would move under the pointer for a row that is there.
    private func reveal(_ id: String, _ proxy: ScrollViewProxy) {
        let rows = state.sidebarRows
        if let index = rows.firstIndex(where: { $0.id == id }), PickerState.inView(state.sidebarSpan, rows: rows)?.contains(index) == true { return }
        proxy.scrollTo(id, anchor: .center)
    }

    /// A folder's project, as its row is called.
    private func projectName(_ path: String) -> String {
        state.projects.first { $0.path == path }?.name ?? (path as NSString).lastPathComponent
    }

    private func newChat(in project: Project) {
        state.select(project)
        state.launch("new")
    }

    /// The capsule's click: the chat it counts that is nearest to the rows in view is shown, and scrolled to.
    private func reach(_ id: OpenChat.ID?) {
        guard let chat = state.terminals.chats.first(where: { $0.id == id }) else { return }
        state.show(chat, focus: true)
    }

    @ViewBuilder
    private func menu(for ids: Set<String>, rows: [SidebarRow]) -> some View {
        if let hit = state.inside.hits.first(where: { ids.contains($0.tag) }) {
            Button("Open Chat", systemImage: "bubble.left") { state.open(found: hit) }
            Button("Show in Finder", systemImage: "folder") { state.reveal(Project(path: hit.folder)) }
                .disabled(!state.available(hit.folder))
        } else if let row = rows.first(where: { ids.contains($0.id) }) {
            if let chat = row.chat {
                GitMenuItems(desk: state.git, chat: state.gitChat(chat))
                if LooseChats.is(chat.folder) {
                    Button(GoOnButton.title, systemImage: "arrow.right.circle") { state.askGoOn(chat) }.disabled(state.goOnRefusal(chat) != nil)
                    Divider()
                }
                Button("Show in Finder", systemImage: "folder") { if LooseChats.is(chat.folder) { state.revealLoose() } else { state.reveal(Project(path: chat.folder)) } }
                KeepAwakeToggle(state: state, chat: chat)
                // The Chat view has it in the composer's mode menu.
                if chat.conversation == nil, chat.mode != .update, !chat.over { FenceToggle(state: state, chat: chat, on: chat.fence?.on == true) }
                // What it sent and got, in the Network History window.
                Button("Network…", systemImage: NetworkStatus.symbol) { state.openNetworkHistory(NetworkHistoryChat(chat)) }
                Divider()
                Button("Close Chat", systemImage: "xmark") { state.requestClose(chat) }
            } else {
                projectMenu(row.group)
            }
        } else {
            Button("Open Folder…", systemImage: "folder.badge.plus") { state.chooseFolder() }
        }
    }

    @ViewBuilder
    private func projectMenu(_ group: SidebarGroup) -> some View {
        let item = state.projects.first { $0.path == group.project.path }
        let path = group.project.path, finished = state.finishedChats(in: path)
        if let item {
            Button("New Chat", systemImage: "plus") { newChat(in: item) }
            Button("Change Model…", systemImage: "cube") {
                state.select(item)
                state.show(.models)
            }
            Divider()
        }
        Button("Show in Finder", systemImage: "folder") { if LooseChats.is(path) { state.revealLoose() } else { state.reveal(item ?? group.project) } }
            .disabled(!state.available(path))
        if let item {
            Button(state.title(.editor), systemImage: "chevron.left.forwardslash.chevron.right") { state.openInEditor(item) }
                .disabled(state.editor == nil || !state.available(path))
            if !LooseChats.is(path) {
                Button(item.pinned ? "Unpin" : "Pin", systemImage: item.pinned ? "pin.slash" : "pin") { state.edit(item, remove: false) }
            }
        }
        if !group.chats.isEmpty {
            Divider()
            Button(group.folded ? "Expand" : "Collapse", systemImage: group.folded ? "chevron.down" : "chevron.right") {
                state.fold(path, !group.folded)
            }
            // The chats whose program has ended, and those from the last run that were not started again. Never one that runs.
            Button("Close Finished Chats", systemImage: "xmark.circle") { state.closeFinished(in: path) }
                .disabled(finished.isEmpty)
        }
        if let item {
            Divider()
            Button("Remove from History", systemImage: "minus.circle") { state.edit(item, remove: true) }
        }
    }
}

/// A project's row: its folder and name, and on the right a pin when it is pinned and, while it is folded, how many of
/// its chats are out of sight. Under the pointer the right side offers a new chat in it, and folds it.
struct SidebarProjectRow: View {
    let group: SidebarGroup
    let available: Bool
    /// Nil for a folder that is not listed: it is there for its chats.
    let newChat: (() -> Void)?
    /// Folds the project, or opens it. True: every project, as an Option-click asks.
    let fold: (_ every: Bool) -> Void
    @State private var hovering = false
    @Environment(\.sidebarPointer) private var pointer
    @Environment(\.sidebarRowSize) private var size

    var body: some View {
        let project = group.project, over = hovering || pointer == project.path
        HStack(spacing: 4) {
            Label(project.name, systemImage: group.loose ? LooseChats.symbol : available ? "folder" : "externaldrive.badge.exclamationmark")
                .lineLimit(1).truncationMode(.middle)
                // On the folder and its name alone. Over the whole row it was the only tooltip, also over the buttons
                // that come under the pointer, which have their own.
                .help(shortened(project.path))
            Spacer(minLength: 4)
            if over {
                if let newChat {
                    Button("New Chat in \(project.name)", systemImage: "plus", action: newChat)
                        .labelStyle(.iconOnly).buttonStyle(.borderless)
                        .help("New Chat in \(project.name)")
                }
                if !group.chats.isEmpty {
                    // As Finder's disclosure triangle: Option-click folds or opens every project.
                    Button(group.folded ? "Expand" : "Collapse", systemImage: "chevron.right") {
                        fold(NSEvent.modifierFlags.contains(.option))
                    }
                    .labelStyle(.iconOnly).buttonStyle(.borderless).foregroundStyle(.secondary)
                    .rotationEffect(.degrees(group.folded ? 0 : 90))
                    .help(group.folded ? "Expand (Option-click to expand all)" : "Collapse (Option-click to collapse all)")
                }
            } else {
                if group.hidden > 0 {
                    Text("\(group.hidden)").font(SidebarText.small(size)).monospacedDigit().foregroundStyle(.secondary)
                        .accessibilityHidden(true)
                }
                if project.pinned, !group.loose {
                    Image(systemName: "pin").font(SidebarText.small(size)).foregroundStyle(.secondary).accessibilityHidden(true)
                }
            }
        }
        .onHover { hovering = $0 }
        .accessibilityElement(children: .combine)
        .accessibilityLabel(project.name)
        .accessibilityValue(words)
        .accessibilityAction(named: "New Chat") { newChat?() }
        .accessibilityAction(named: group.folded ? "Expand" : "Collapse") { fold(false) }
    }

    /// What the row's marks say, for VoiceOver.
    private var words: String {
        var parts: [String] = []
        if !available { parts.append("Folder unavailable") }
        if group.project.pinned { parts.append("Pinned") }
        if group.folded { parts.append(group.hidden == 1 ? "Collapsed, 1 more chat" : "Collapsed, \(group.hidden) more chats") }
        return parts.joined(separator: ", ")
    }
}

/// An open chat, under its project: its mark and title, the harness on the right, and only for a chat that waits, for the
/// person or for the engine, that stopped or that is in a worktree, a second line that says what it waits for, why it
/// stopped, or its branch.
struct SidebarChatRow: View {
    let chat: OpenChat
    let close: () -> Void
    @State private var hovering = false
    /// Where the middle of the mark is, from where the chat's words begin under its project's name.
    @State private var markCentre: CGFloat = 0
    @Environment(\.sidebarRowSize) private var size

    var body: some View {
        let mood = SidebarMood.of(chat), title = SidebarWords.title(chat), words = SidebarWords.words(chat)
        let branch = SidebarWorktree.of(chat.folder)?.branch, small = SidebarText.small(size)
        // What a chat waits for or why it stopped can be longer than the row. The tooltip has all of it. It is on the
        // row's words and mark, not on the whole row, where it would be the only one, also over the close button.
        let help = tooltip(title: title, branch: branch, words: mood.needs || mood == .stuck ? words : nil)
        // The outer label's place for an icon stays empty: it is as wide as a project's folder, so that the chat's mark
        // stands under its project's name, a level in, at every sidebar size.
        Label {
            Label {
                VStack(alignment: .leading, spacing: 1) {
                    HStack(alignment: .firstTextBaseline, spacing: 4) {
                        Text(title).lineLimit(1).truncationMode(.tail).help(help)
                        Spacer(minLength: 4)
                        if chat.wakeful {
                            Image(systemName: KeepAwakeToggle.symbol(on: true)).font(small).foregroundStyle(.secondary)
                                .help("Keeps the Mac awake while it runs")
                        }
                        if hovering {
                            Button("Close Chat", systemImage: "xmark", action: close)
                                .labelStyle(.iconOnly).buttonStyle(.borderless).foregroundStyle(.secondary)
                                .imageScale(.small).help("Close Chat")
                        } else {
                            Text(chat.harness.short).font(small).foregroundStyle(.secondary).lineLimit(1).fixedSize().help(help)
                        }
                    }
                    if let second = second(mood, branch: branch) {
                        second.font(small).lineLimit(1).truncationMode(.tail).help(help)
                    }
                }
            } icon: {
                SidebarMark(chat: chat)
                    .help(help)
                    // In whole points, and only for a real change: the shift itself moves the mark by a fraction of a
                    // pixel, and following that would lay the row out again and again.
                    .onGeometryChange(for: CGFloat.self) { $0.frame(in: .named(SidebarChatRow.space)).midX } action: { centre in
                        if abs(centre - markCentre) > 0.75 { markCentre = centre.rounded() }
                    }
            }
            .coordinateSpace(.named(SidebarChatRow.space))
            // The place for a label's icon is wider than the mark, and the mark would stand a step further in than its
            // project's name. It stands under the name's first letter, and the title has the room.
            .padding(.leading, -markCentre)
        } icon: {
            Image(systemName: "folder").hidden()
        }
        .onHover { hovering = $0 }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(title), \(chat.harness.name), \(words)")
        .accessibilityValue(chat.wakeful ? chat.status + ", keeps the Mac awake" : chat.status)
        .accessibilityAction(named: "Close Chat", close)
    }
    private nonisolated static let space = "SidebarChatRow"

    private func tooltip(title: String, branch: String?, words: String?) -> String {
        var parts = [title, shortened(chat.folder), chat.harness.name]
        if let branch { parts.append("branch " + branch) }
        if !chat.model.isEmpty { parts.append(chat.model) }
        parts.append(chat.status)
        if let words { parts.append(words) }
        return parts.joined(separator: " · ")
    }

    /// What it waits for or repeats in orange, why it stopped in red, and in grey for whom its message waits, or for a chat
    /// in a worktree its branch. Nothing for the others: a sidebar's rows are one line.
    private func second(_ mood: SidebarMood, branch: String?) -> Text? {
        if mood.needs || mood == .stuck { return Text(SidebarWords.line(chat)).foregroundStyle(SidebarTone.text(mood)) }
        // Grey: nothing is needed from the person.
        if mood == .held { return Text(SidebarWords.line(chat)).foregroundStyle(.secondary) }
        if let branch { return Text("\(Image(systemName: "arrow.triangle.branch")) \(branch)").foregroundStyle(.secondary) }
        return nil
    }
}

/// The colours of the marks and of the words beside them. Plain colours, not the system's: in a sidebar those are drawn
/// with vibrancy, which a picture made off screen leaves out.
enum SidebarTone {
    static let green = Color(red: 0.2, green: 0.78, blue: 0.35)
    static let orange = Color(red: 1, green: 0.58, blue: 0)
    static let red = Color(red: 0.92, green: 0.26, blue: 0.24)
    static let blue = Color(red: 0.04, green: 0.49, blue: 1)
    /// What has ended or not started: a mark that says nothing is going on.
    static let grey = Color(red: 0.56, green: 0.56, blue: 0.58)
    /// Words have the window's own inks, which read as text where their mark's colour does not.
    static func text(_ mood: SidebarMood) -> Color { mood == .stopped ? ChatInk.critical : ChatInk.warning }
}

/// The text a step smaller than a row's own, for second lines, harness names and counts, at each of the sidebar sizes
/// that System Settings › Appearance offers.
enum SidebarText {
    static func small(_ size: SidebarRowSize) -> Font {
        switch size {
        case .small: .caption
        case .large: .body
        default: .subheadline
        }
    }
}

/// A chat's mark. Each state has a shape of its own, so that the colour is not the only thing that tells them apart: a
/// green dot that runs, with a ring while it works; an orange bell that waits; orange arrows in a circle that may be
/// going in circles; a red exclamation mark that stopped, filled until it is seen; a blue check that finished while
/// nobody looked; a grey clock whose message waits for the engine.
struct SidebarMark: View {
    let chat: OpenChat

    var body: some View {
        switch SidebarMood.of(chat) {
        case .stopped:
            Image(systemName: chat.attention ? "exclamationmark.circle.fill" : "exclamationmark.circle").foregroundStyle(SidebarTone.red)
        case .waiting:
            Image(systemName: "bell.badge.fill").foregroundStyle(SidebarTone.orange)
        case .stuck:
            Image(systemName: StuckWords.symbol).foregroundStyle(SidebarTone.orange)
        case .done:
            Image(systemName: "checkmark.circle.fill").foregroundStyle(SidebarTone.blue)
        case .working:
            // The dot breathes in its ring, which stays.
            let mark = Image(systemName: "smallcircle.filled.circle").symbolRenderingMode(.palette)
            mark.foregroundStyle(.clear, SidebarTone.green)
                .overlay { mark.foregroundStyle(SidebarTone.green, .clear).breathing() }
        case .running:
            // As wide as the other marks, so that the titles line up: only what it draws is smaller.
            Image(systemName: "circle.fill").scaleEffect(0.5).foregroundStyle(SidebarTone.green)
        case .held:
            Image(systemName: "clock").foregroundStyle(SidebarTone.grey)
        case .starting:
            Image(systemName: "circle.dotted").foregroundStyle(SidebarTone.grey)
        case .ended:
            Image(systemName: "checkmark.circle").foregroundStyle(SidebarTone.grey)
        case .dormant:
            Image(systemName: "clock.arrow.circlepath").foregroundStyle(SidebarTone.grey)
        }
    }
}

/// What is over Open Folder… while chats that wait or stopped are out of view above or below the rows in view: "1 waiting ·
/// 1 stopped", with a chevron that points that way. A click shows the nearest of them.
struct SidebarCapsule: View {
    let tally: PickerState.OutOfView
    let up: Bool
    let action: () -> Void
    @Environment(\.sidebarRowSize) private var size

    var body: some View {
        Button(action: action) {
            HStack(spacing: 5) {
                Image(systemName: up ? "chevron.up" : "chevron.down").foregroundStyle(.secondary)
                if tally.waiting > 0 { Text("\(tally.waiting) waiting").foregroundStyle(SidebarTone.text(.waiting)) }
                if tally.waiting > 0 && tally.stopped > 0 { Text("·").foregroundStyle(.secondary) }
                if tally.stopped > 0 { Text("\(tally.stopped) stopped").foregroundStyle(SidebarTone.text(.stopped)) }
            }
            .font(SidebarText.small(size).weight(.semibold))
            .padding(.horizontal, 10).padding(.vertical, 4)
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        // A control that floats over the list, in glass of its own, as Apple's guide has it for such controls.
        .modifier(BrowserGlass(shape: Capsule()))
        .help(up ? "Show the chat above that needs you" : "Show the chat below that needs you")
        .accessibilityLabel(words)
    }

    private var words: String {
        var parts: [String] = []
        if tally.waiting > 0 { parts.append("\(tally.waiting) waiting") }
        if tally.stopped > 0 { parts.append("\(tally.stopped) stopped") }
        return parts.joined(separator: ", ") + (up ? " above" : " below")
    }
}

/// Follows which rows of the sidebar's list are in view: the outline view behind the list, found from a row, is asked
/// whenever it scrolls or changes size, and whenever rows come, go or fold. What it says is the first and the last row in
/// view, by their ids in `PickerState.sidebarRows`. A row partly under the search field or the bar at the bottom counts
/// as in view while a line of it shows, or half of a row of one line.
@MainActor final class SidebarWatch {
    var changed: (SidebarSpan?) -> Void = { _ in }
    private weak var table: NSTableView?
    private var observers: [NSObjectProtocol] = []
    private var pending = false
    /// The ids of the list's rows, top to bottom, as the list has been given them.
    private var ids: [String] = []
    /// Rows of In Chats follow under them.
    var more = false { didSet { if more != oldValue { soon() } } }
    /// Measures that wait for the outline view to have the rows it was given, and for its rows to settle.
    private var later: Task<Void, Never>?

    func attach(_ found: NSTableView) {
        guard found !== table else { soon(); return }
        for observer in observers { NotificationCenter.default.removeObserver(observer) }
        observers = []
        table = found
        guard let scroll = found.enclosingScrollView else { return }
        scroll.contentView.postsBoundsChangedNotifications = true
        found.postsFrameChangedNotifications = true
        scroll.postsFrameChangedNotifications = true
        let watched: [(Notification.Name, NSView)] = [(NSView.boundsDidChangeNotification, scroll.contentView),
                                                     (NSView.frameDidChangeNotification, found), (NSView.frameDidChangeNotification, scroll)]
        for (name, view) in watched {
            observers.append(NotificationCenter.default.addObserver(forName: name, object: view, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.measure() }
            })
        }
        soon()
    }
    /// The list's rows have changed. A row that comes or goes above the rows in view moves them, and a list shorter than
    /// its view changes no frame that would say so: it is measured now, and again once the outline view has caught up.
    func listed(_ next: [String]) {
        guard next != ids else { return }
        ids = next
        soon()
        settle()
    }
    /// Measures once the list has finished what it is doing. Several asks in one turn are one measure.
    func soon() {
        guard !pending else { return }
        pending = true
        Task { @MainActor [weak self] in
            guard let self else { return }
            pending = false
            measure()
        }
    }
    /// Measures a few times over the next moments, while rows that came or went are put in place.
    private func settle() {
        later?.cancel()
        later = Task { @MainActor [weak self] in
            for delay in [50, 150, 350] {
                try? await Task.sleep(for: .milliseconds(delay))
                guard !Task.isCancelled else { return }
                self?.measure()
            }
        }
    }
    func measure() {
        guard let table, let scroll = table.enclosingScrollView else { return }
        guard !ids.isEmpty, table.numberOfRows > 0 else { changed(nil); return }
        // The outline view has not been given the rows yet. What was said before still names rows by what they are.
        guard more ? table.numberOfRows >= ids.count : table.numberOfRows == ids.count else { return }
        let clip = scroll.contentView, insets = scroll.contentInsets
        var area = clip.bounds
        // The clip view is flipped as the table is: its top inset is at the top of its bounds.
        area.origin.y += clip.isFlipped ? insets.top : insets.bottom
        area.size.height = max(0, area.height - insets.top - insets.bottom)
        let visible = table.convert(area, from: clip)
        let found = table.rows(in: visible)
        guard found.length > 0 else { changed(nil); return }
        var first = found.location, last = found.location + found.length - 1
        // The second line of a chat that stopped, alone under the search field, is in view: its words are there to read,
        // and a capsule must not count it as out of view.
        func shows(_ row: Int) -> Bool {
            let rect = table.rect(ofRow: row)
            return rect.height == 0 || rect.intersection(visible).height >= min(rect.height / 2, Self.line)
        }
        if first < last && !shows(first) { first += 1 }
        if last > first && !shows(last) { last -= 1 }
        if more {
            guard first < ids.count else { changed(nil); return }
            last = min(last, ids.count - 1)
        }
        guard first >= 0, last < ids.count else { return }
        changed(SidebarSpan(first: ids[first], last: ids[last]))
    }
    /// How much of a row shows for it to be in view: a line of the smaller words, as a chat's second line has them.
    static let line: CGFloat = 12
    isolated deinit {
        later?.cancel()
        for observer in observers { NotificationCenter.default.removeObserver(observer) }
    }
}

/// An empty view in a row of the sidebar that finds the list's outline view above it, for `SidebarWatch`.
struct SidebarWatchSpot: NSViewRepresentable {
    let watch: SidebarWatch

    func makeNSView(context: Context) -> Spot {
        let spot = Spot()
        spot.watch = watch
        return spot
    }
    func updateNSView(_ spot: Spot, context: Context) {
        spot.watch = watch
        spot.find()
    }

    final class Spot: NSView {
        weak var watch: SidebarWatch?
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            find()
        }
        func find() {
            guard window != nil else { return }
            var view = superview
            while let current = view {
                if let table = current as? NSTableView { watch?.attach(table); return }
                view = current.superview
            }
        }
        // It takes no clicks: the row's own controls and the list have them.
        override func hitTest(_ point: NSPoint) -> NSView? { nil }
    }
}
