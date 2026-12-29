import SwiftUI
import AppKit

extension EnvironmentValues {
    /// The project whose row the checks' pictures draw as if the pointer were over it.
    @Entry var sidebarPointer: String? = nil
    /// The sidebar's width in the checks' pictures. Nil: as wide as it begins, and as the person drags it.
    @Entry var sidebarWidth: CGFloat? = nil
}

/// The window's sidebar: the projects, each with its open chats under it, in one list. What it lists, and in which
/// order, is `PickerState.sidebar`. Search stays at the top and Open Folder… at the bottom. How many chats need the
/// person, in view or not, the bell over the list says (`SidebarBell`).
struct SidebarList: View {
    let state: PickerState
    let selection: Binding<String?>
    /// Follows which rows are in view. One for the list, for as long as it is there.
    @State private var watch = SidebarWatch()
    @Environment(\.controlActiveState) private var active
    /// Between the chats without a project and the folders.
    static let gap: CGFloat = 9

    var body: some View {
        ScrollViewReader { proxy in
            let groups = state.sidebar, rows = PickerState.rows(of: groups), results = state.laterResults
            let chosen = state.listSelection, lit = watch.keys.lead && active == .key
            let apart = groups.first?.loose == true ? groups.dropFirst().first?.id : nil
            List(selection: selection) {
                ForEach(rows) { row in
                    switch row {
                    case .project(let group):
                        SidebarProjectRow(group: group, available: state.available(group.project.path), chosen: row.id == chosen,
                                          newChat: group.unlisted ? nil : { state.newChat(in: group.project) },
                                          fold: { every in state.fold(group.project.path, !group.folded, every: every) })
                            // The folders stand a little apart from the chats without one. The room is the row's own, not a row.
                            .modifier(SidebarApart(on: group.id == apart))
                            .listRowInsets(group.id == apart ? .vertical : [], 0)
                            .background(SidebarWatchSpot(watch: watch))
                            .environment(\.sidebarLit, lit && row.id == chosen)
                            .listRowBackground(SidebarGround(chosen: row.id == chosen, lit: lit).padding(.top, group.id == apart ? Self.gap : 0))
                            .tag(row.id)
                            .selectionDisabled(group.unlisted)
                    case .chat(let chat, let group):
                        SidebarChatRow(chat: chat, named: state.namesHarness(chat, in: group), chosen: row.id == chosen,
                                       since: state.terminals.waits.since[chat.id], result: results[chat.id]) { state.requestClose(chat) }
                            .environment(\.sidebarLit, lit && row.id == chosen)
                            .listRowBackground(SidebarGround(chosen: row.id == chosen, lit: lit))
                            .tag(row.id)
                    case .task(let task, let group):
                        SidebarLaterRow(task: task, line: state.later.list.line(task.id) ?? "", chosen: row.id == chosen,
                                        named: group.unlisted || task.harness != state.harness(in: group.project.path).id)
                            .environment(\.sidebarLit, lit && row.id == chosen)
                            .listRowBackground(SidebarGround(chosen: row.id == chosen, lit: lit))
                            .tag(row.id)
                    }
                }
                let earlier = state.earlierFound
                if state.filter.isEmpty {
                    if groups.allSatisfy(\.loose), groups.isEmpty || state.starts { SidebarStart().selectionDisabled() }
                } else if groups.isEmpty, state.inside.below != .chats, earlier == nil {
                    Text("No results").foregroundStyle(.secondary).selectionDisabled()
                }
                // The sidebar has the projects and what is open. A chat that isn't is found with the same words in Go To….
                if let earlier {
                    Button(earlier.count.map { $0 == 1 ? "1 Earlier Chat…" : "\(ChatCounts.words($0)) Earlier Chats…" } ?? "Earlier Chats…") { state.openGoTo(state.filter) }
                        .buttonStyle(.link).font(.callout).selectionDisabled()
                }
                ChatSearchRows(search: state.inside, project: projectName, available: state.available, lit: lit, open: state.open(found:)) {
                    Task { await state.inside.showAll() }
                }
            }
            .listStyle(.sidebar)
            .contextMenu(forSelectionType: String.self) { ids in menu(for: ids, rows: rows) } primaryAction: { ids in
                if let hit = state.inside.hits.first(where: { ids.contains($0.tag) }) { return state.open(found: hit) }
                guard let row = rows.first(where: { ids.contains($0.id) }) else { return }
                if let chat = row.chat {
                    state.show(chat, focus: true)
                } else if row.task != nil {
                    state.show(.later)
                } else if !row.group.unlisted {
                    state.visit(row.group.project, click: true)
                }
            }
            .task(id: state.path) {
                await listed()
                guard !Task.isCancelled, !state.path.isEmpty, state.terminals.shownID == nil else { return }
                reveal(state.sidebarSelection ?? state.path, proxy)
            }
            // A chat shown from the menu bar, a notification, the bell or the keys is scrolled to where it is.
            .task(id: state.terminals.shownID) {
                await listed()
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
            // Over that, while the First Steps were left half way: a card to go on with them.
            .safeAreaInset(edge: .bottom, spacing: 0) { if let step = state.firstStepsCard { FirstStepsCard(state: state, step: step) } }
            // Under the list, as Reminders has Add List: a new folder joins the projects here. Beside the chat's own
            // buttons in the toolbar it looked like something to do with that chat. The bar fades the rows that scroll
            // under it.
            .safeAreaBar(edge: .bottom, spacing: 0) {
                HStack {
                    Button(Command.openFolder.title, systemImage: "plus.circle") { state.perform(.openFolder) }
                        .buttonStyle(.borderless).foregroundStyle(.secondary)
                        .help("Open Folder (⌘O)")
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, 14).padding(.vertical, 10)
            }
            // Rows that come, go or fold above the rows in view move them without a scroll: the list is measured again.
            .onChange(of: rows.map(\.id), initial: true) { _, ids in watch.listed(ids) }
            .onChange(of: state.inside.below != .nothing, initial: true) { _, more in watch.more = more }
            .onAppear {
                watch.changed = { span in if state.sidebarSpan != span { state.sidebarSpan = span } }
                state.sidebarKeys = { [weak keys = watch.keys] in keys?.moved() }
                watch.keys.again = { [weak state] in state?.clickedAgain() }
                // The list may have been found before this: it is measured again for the state.
                watch.soon()
            }
        }
    }

    /// Until the list can be asked to scroll: AppKit has finished updating it, and a new one has said which rows are in
    /// view. Asked before, it would move for a row that is there.
    private func listed() async {
        await Task.yield()
        await watch.measured()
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
                    let why = state.goOnRefusal(chat)
                    MenuButton(title: GoOnButton.title, symbol: "arrow.right.circle", note: GoOnButton.note(why, chat), off: why != nil) { state.askGoOn(chat) }
                    Divider()
                }
                Button("Show in Finder", systemImage: "folder") { if LooseChats.is(chat.folder) { state.revealLoose() } else { state.reveal(Project(path: chat.folder)) } }
                KeepAwakeToggle(state: state, chat: chat)
                if chat.mode != .update { AwayItem(state: state, chat: chat, symbol: AwayLineView.symbol) }
                // The Chat view has it in the composer's mode menu.
                if chat.conversation == nil, chat.mode != .update, !chat.over { FenceToggle(state: state, chat: chat, on: chat.fence?.on == true) }
                // What it sent and got, in the Network History window.
                Button("Network…", systemImage: NetworkStatus.symbol) { state.openNetworkHistory(NetworkHistoryChat(chat)) }
                Divider()
                Button("Close Chat", systemImage: "xmark") { state.requestClose(chat) }
            } else if let task = row.task {
                Button("Run Now", systemImage: "play") { state.later.runNow(task.id) }.disabled(state.later.ready[task.id]?.starts != true)
                Button("Open List…", systemImage: "clock") { state.show(.later) }
                Divider()
                Button("Remove", systemImage: "minus.circle") { state.later.remove(task.id) }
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
        // Nothing of the chats without a project is there before the first one.
        let unmade = item == nil && group.loose && group.empty
        if unmade {
            Button("New Chat", systemImage: "plus") { state.newChat(in: group.project) }
            Divider()
        }
        if let item {
            Button("New Chat", systemImage: "plus") { state.newChat(in: item) }
            Button("Change Model…", systemImage: "cube") {
                state.select(item)
                state.show(.models)
            }
            Divider()
        }
        Button("Show in Finder", systemImage: "folder") { if LooseChats.is(path) { state.revealLoose() } else { state.reveal(item ?? group.project) } }
            .disabled(!state.available(path) || unmade)
        if let item {
            Button(state.title(.editor), systemImage: "chevron.left.forwardslash.chevron.right") { state.openInEditor(item) }
                .disabled(state.editor == nil || !state.available(path))
            if !LooseChats.is(path) {
                Button(item.pinned ? "Unpin" : "Pin", systemImage: item.pinned ? "pin.slash" : "pin") { state.edit(item, remove: false) }
            }
        }
        if !group.empty {
            Divider()
            Button(group.folded ? "Expand" : "Collapse", systemImage: group.folded ? "chevron.down" : "chevron.right") {
                state.fold(path, !group.folded)
            }
            // The chats whose program has ended, and those from the last run that were not started again. Never one that runs.
            Button("Close Finished Chats", systemImage: "xmark.circle") { state.closeFinished(in: path) }
                .disabled(finished.isEmpty)
        }
        // The row of the chats without a project stands there always.
        if let item, !group.loose {
            Divider()
            Button("Remove from History", systemImage: "minus.circle") { state.edit(item, remove: true) }
        }
    }
}

/// What stands in the list, under the chats without a project, before there is a project: what will be there.
struct SidebarStart: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text("No projects yet").fontWeight(.medium)
            Text("Folders you open are listed here, with their chats.")
                .font(.callout).foregroundStyle(ChatInk.secondary).lineLimit(3).fixedSize(horizontal: false, vertical: true)
        }
        .padding(.vertical, 6)
        .accessibilityElement(children: .combine)
    }
}

/// The first folder's row: as tall as the list makes a row, with the gap to the chats without a project on top of it. The list alone
/// would fill the gap with what it gives a short row. The heights are the system's for a sidebar's three sizes. They aren't measured: a
/// row that has just come reports one of its animation.
struct SidebarApart: ViewModifier {
    let on: Bool
    @Environment(\.sidebarRowSize) private var size
    static func height(_ size: SidebarRowSize) -> CGFloat {
        switch size { case .small: 24; case .large: 40; default: 32 }
    }
    func body(content: Content) -> some View {
        content.frame(minHeight: on ? Self.height(size) : nil).padding(.top, on ? SidebarList.gap : 0)
    }
}

/// A project's row: its folder, thin and grey, and its name, and on the right while it is folded what goes on in the
/// chats out of sight and how many they are. Under the pointer the right side folds it and offers a new chat in it; the
/// project that is chosen offers that always.
struct SidebarProjectRow: View {
    let group: SidebarGroup
    let available: Bool
    /// It is the row the list has selected.
    var chosen = false
    /// Nil for a folder that is not listed: it is there for its chats.
    let newChat: (() -> Void)?
    /// Folds the project, or opens it. True: every project, as an Option-click asks.
    let fold: (_ every: Bool) -> Void
    @State private var hovering = false
    @Environment(\.sidebarPointer) private var pointer
    @Environment(\.sidebarRowSize) private var size
    @Environment(\.sidebarLit) private var lit

    var body: some View {
        let project = group.project, over = hovering || pointer == project.path
        HStack(spacing: 6) {
            Label {
                Text(project.name).fontWeight(.medium)
                    // One without chats is there to begin one in: it steps back behind those where something goes on.
                    .foregroundStyle(lit ? .white : group.empty && !chosen ? quiet : .primary)
            } icon: {
                Image(systemName: group.loose ? LooseChats.symbol : available ? "folder" : "externaldrive.badge.exclamationmark").fontWeight(.light)
                    .foregroundStyle(available || lit ? quiet : ChatInk.warning)
            }
            .lineLimit(1).truncationMode(.middle)
            // On the folder and its name alone. Over the whole row it was the only tooltip, also over the buttons that
            // come under the pointer, which have their own.
            .help(project.pinned ? shortened(project.path) + " · Pinned" : shortened(project.path))
            Spacer(minLength: 4)
            if over, !group.empty {
                // As Finder's disclosure triangle: Option-click folds or opens every project.
                Button(group.folded ? "Expand" : "Collapse", systemImage: "chevron.right") {
                    fold(NSEvent.modifierFlags.contains(.option))
                }
                .labelStyle(.iconOnly).buttonStyle(.borderless).foregroundStyle(quiet)
                .rotationEffect(.degrees(group.folded ? 0 : 90))
                .help(group.folded ? "Expand (Option-click to expand all)" : "Collapse (Option-click to collapse all)")
            } else if group.hidden > 0 {
                HStack(spacing: 4) {
                    ForEach(group.hiddenMoods, id: \.self) { SidebarSign(mood: $0).imageScale(.small) }
                    Text("\(group.hidden)").fontWeight(.regular).monospacedDigit().foregroundStyle(quiet)
                }
                .font(SidebarText.small(size)).accessibilityHidden(true)
            }
            // At the row's end, so that it stays where it is as the pointer comes.
            if over || chosen, let newChat {
                let title = group.loose ? Command.looseChat.title : "New Chat in \(project.name)"
                Button(title, systemImage: "plus", action: newChat)
                    .labelStyle(.iconOnly).buttonStyle(.borderless).foregroundStyle(lit ? .white : .primary)
                    .help(title)
            }
        }
        .onHover { hovering = $0 }
        .accessibilityElement(children: .combine)
        .accessibilityLabel(project.name)
        .accessibilityValue(words)
        .accessibilityAction(named: group.loose ? Command.looseChat.title : "New Chat") { newChat?() }
        .accessibilityAction(named: group.folded ? "Expand" : "Collapse") { fold(false) }
    }

    private var quiet: Color { SidebarTone.quiet(lit) }

    /// What the row's marks say, for VoiceOver.
    private var words: String {
        var parts: [String] = []
        if !available { parts.append("Folder unavailable") }
        if group.project.pinned { parts.append("Pinned") }
        if group.folded { parts.append(group.hidden == 1 ? "Collapsed, 1 more chat" : "Collapsed, \(group.hidden) more chats") }
        return parts.joined(separator: ", ")
    }
}

/// An open chat, under its project: its sign, when something goes on in it, and its title; on the right the harness,
/// when it isn't the project's usual one. Only a chat that needs the person or is in a worktree has a second line: what
/// it asks or why it stopped and for how long, or its branch.
struct SidebarChatRow: View {
    let chat: OpenChat
    /// Its harness is named: it isn't the one its project uses.
    let named: Bool
    /// It is the row the list has selected.
    var chosen = false
    /// Since when it needs the person. Nil while it does not.
    var since: Date?
    /// What came of it as a task of Run Later. Its sign and words stand where the chat has none of its own.
    var result: LaterResult?
    let close: () -> Void
    @State private var hovering = false
    /// Where the middle of the mark is, from where the chat's words begin under its project's name.
    @State private var markCentre: CGFloat = 0
    @Environment(\.sidebarRowSize) private var size
    @Environment(\.sidebarLit) private var lit

    var body: some View {
        let mood = SidebarMood.of(chat), title = SidebarWords.title(chat), result = mood.over || mood == .running ? result : nil
        let words = result?.words() ?? SidebarWords.words(chat)
        let branch = SidebarWorktree.of(chat.folder)?.branch, small = SidebarText.small(size), quiet = SidebarTone.quiet(lit)
        // What a chat waits for or why it stopped can be longer than the row. The tooltip has all of it. It is on the
        // row's words and mark, not on the whole row, where it would be the only one, also over the close button.
        let help = tooltip(title: title, branch: branch, words: mood.calls || mood == .held || result != nil ? words : nil)
        // The outer label's place for an icon stays empty: it is as wide as a project's folder, so that the chat's mark
        // stands under its project's name, a level in, at every sidebar size.
        Label {
            Label {
                VStack(alignment: .leading, spacing: 1) {
                    HStack(alignment: .firstTextBaseline, spacing: 4) {
                        Text(title).fontWeight(chosen ? .medium : .regular).lineLimit(1).truncationMode(.tail).help(help)
                            // Its program runs no more: it is there to go on with.
                            .foregroundStyle(lit ? .white : mood.over && !chosen ? quiet : .primary)
                        Spacer(minLength: 4)
                        if let away = chat.away {
                            Image(systemName: AwayLineView.symbol).font(small).foregroundStyle(quiet)
                                .help("On its own until " + LaterClock().time(away.until))
                        } else if chat.wakeful {
                            Image(systemName: KeepAwakeToggle.symbol(on: true)).font(small).foregroundStyle(quiet)
                                .help("Keeps the Mac awake while it runs")
                        }
                        if hovering {
                            Button("Close Chat", systemImage: "xmark", action: close)
                                .labelStyle(.iconOnly).buttonStyle(.borderless).foregroundStyle(quiet)
                                .imageScale(.small).help("Close Chat")
                        } else if let right = mood == .held ? SidebarWords.inLine : named ? chat.harness.short : nil {
                            Text(right).font(small).fontWeight(.regular).foregroundStyle(quiet).lineLimit(1).fixedSize().help(help)
                        }
                    }
                    if mood.calls {
                        SidebarAsk(words: SidebarWords.ask(chat), since: since, ink: lit ? .white : SidebarTone.text(mood, chosen: chosen), quiet: quiet)
                            .font(small).help(help)
                            #if TESTING
                            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { SidebarChatRow.room = $0 }
                            #endif
                    } else if let result {
                        // The branch is named after the title, and would say it twice.
                        Text(result.head).fontWeight(.regular).foregroundStyle(quiet).font(small).lineLimit(1).truncationMode(.tail).help(help)
                    } else if let branch {
                        Text("\(Image(systemName: ProjectPlaceMenu.tree)) \(branch)").fontWeight(.regular).foregroundStyle(quiet)
                            .font(small).lineLimit(1).truncationMode(.tail).help(help)
                    }
                }
            } icon: {
                SidebarMark(chat: chat, result: result?.tone)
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
        // Without a kind the row is an unknown element to VoiceOver, and what its value says is lost.
        .accessibilityAddTraits(.isStaticText)
        .accessibilityLabel("\(title), \(chat.harness.name), \(words)")
        .accessibilityValue(chat.away.map { chat.status + ", on its own until " + LaterClock().time($0.until) } ?? (chat.wakeful ? chat.status + ", keeps the Mac awake" : chat.status))
        .accessibilityAction(named: "Close Chat", close)
    }
    private nonisolated static let space = "SidebarChatRow"
    #if TESTING
    /// How wide the last second line was laid out: what its words and the time share.
    @MainActor static var room: CGFloat = 0
    #endif

    private func tooltip(title: String, branch: String?, words: String?) -> String {
        var parts = [title, shortened(chat.folder), chat.harness.name]
        if let branch { parts.append("branch " + branch) }
        if !chat.model.isEmpty { parts.append(chat.model) }
        parts.append(chat.status)
        if let words, words != chat.status { parts.append(words) }
        return parts.joined(separator: " · ")
    }
}

/// What a chat asks or why it stopped, and at the right for how long. Where the two have no room beside each other the time
/// gives way, if the words are whole without it. Words that are cut either way, as a long command's, keep it: their
/// beginning says what is asked.
struct SidebarAsk: View {
    let words: String
    var since: Date?
    var ink = Color.primary
    var quiet = Color.secondary

    var body: some View {
        ViewThatFits(in: .horizontal) {
            timed
            HStack(spacing: 0) { text; Spacer(minLength: 0) }
            timed
        }
        .lineLimit(1)
    }
    private var timed: some View {
        HStack(alignment: .firstTextBaseline, spacing: 4) {
            text
            Spacer(minLength: 4)
            if let since { SidebarAge(since: since).foregroundStyle(quiet) }
        }
    }
    private var text: some View { Text(words).fontWeight(.regular).truncationMode(.tail).foregroundStyle(ink) }
}

/// For how long a chat has needed the person: nothing in the first minute, then "4 min". It looks at the clock twice a
/// minute, as the card in the conversation does (`ChatAskedAgo`), so that the two say the same.
struct SidebarAge: View {
    let since: Date
    /// The room before it, which goes with it: in the first minute there is nothing to say.
    var before: CGFloat = 0

    var body: some View {
        TimelineView(.periodic(from: since, by: 30)) { context in
            if let words = Self.words(context.date.timeIntervalSince(since)) {
                Text(words).fontWeight(.regular).monospacedDigit().lineLimit(1).fixedSize().padding(.leading, before)
            }
        }
    }

    static func words(_ waited: TimeInterval) -> String? {
        let minutes = Int(waited / 60)
        return switch minutes {
        case ..<1: nil
        case ..<60: "\(minutes) min"
        case ..<(24 * 60): "\(minutes / 60) h"
        default: "\(minutes / (24 * 60)) d"
        }
    }
}

/// The colours of the marks and of the words beside them. Plain colours, not the system's: in a sidebar those are drawn
/// with vibrancy, which a picture made off screen leaves out. In light the orange, the green and the grey are darker than
/// the system's, which have 2:1 on a sidebar: a sign needs 3:1.
enum SidebarTone {
    static let green = ChatColumn.tone(rgb(0.11, 0.58, 0.26), rgb(0.2, 0.78, 0.35))
    static let orange = ChatColumn.tone(rgb(0.85, 0.42, 0), rgb(1, 0.58, 0))
    static let red = Color(red: 0.92, green: 0.26, blue: 0.24)
    static let blue = Color(red: 0.04, green: 0.49, blue: 1)
    /// What waits without needing anybody, or has not begun.
    static let grey = ChatColumn.tone(rgb(0.5, 0.5, 0.5), rgb(0.56, 0.56, 0.58))
    /// Quiet words and the folders. White on the blue that a row has while the list has the keyboard.
    static func quiet(_ lit: Bool) -> Color { lit ? .white : ChatInk.secondary }
    /// Words have the window's own inks, which read as text where their mark's colour does not. On the grey of the row
    /// that is chosen they take the stronger pair, which `ChatInk` has for Increase Contrast.
    static func text(_ mood: SidebarMood, chosen: Bool = false) -> Color {
        switch (mood == .stopped, chosen) {
        case (true, false): ChatInk.critical
        case (true, true): ChatColumn.tone(rgb(0.65, 0.08, 0.06), rgb(1, 0.55, 0.52))
        case (false, false): ChatInk.warning
        case (false, true): ChatColumn.tone(rgb(0.52, 0.24, 0), rgb(1, 0.7, 0.25))
        }
    }
    private static func rgb(_ red: CGFloat, _ green: CGFloat, _ blue: CGFloat) -> NSColor { NSColor(srgbRed: red, green: green, blue: blue, alpha: 1) }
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

/// A chat's mark, as its mood has it (`SidebarSign`).
struct SidebarMark: View {
    let chat: OpenChat
    /// What came of it as a task of Run Later, told apart by the list's own signs.
    var result: LaterResult.Tone?
    @Environment(\.sidebarLit) private var lit

    var body: some View {
        if let result {
            // In the same place as a mood's sign, so that the titles line up.
            Image(systemName: "circle.fill").foregroundStyle(.clear)
                .overlay { Image(systemName: LaterRow.symbol(result)).foregroundStyle(lit ? .white : Self.tone(result)).fixedSize() }
        } else {
            SidebarSign(mood: SidebarMood.of(chat), seen: !chat.attention)
        }
    }
    private static func tone(_ result: LaterResult.Tone) -> Color {
        switch result {
        case .good: SidebarTone.green
        case .warning: SidebarTone.orange
        case .bad: SidebarTone.red
        case .plain, .quiet: SidebarTone.grey
        }
    }
}

/// The sign of what goes on in a chat, and none where nothing does. Each has an outline of its own, so that the colour is
/// not the only thing that tells them apart: an orange bell that waits; a red octagon that stopped, filled until it is
/// seen; orange arrows in a circle that may be going in circles; a green dot in a ring at work; a blue check that finished
/// while nobody looked; a grey hourglass whose message waits for the engine; a dotted circle that starts.
struct SidebarSign: View {
    let mood: SidebarMood
    var seen = false
    @Environment(\.sidebarLit) private var lit

    var body: some View {
        // Each sign stands in the middle of the same place, and so does none: the titles line up.
        Image(systemName: "circle.fill").foregroundStyle(.clear).overlay { sign.fixedSize() }
    }
    @ViewBuilder private var sign: some View {
        switch mood {
        case .stopped: Image(systemName: seen ? "exclamationmark.octagon" : "exclamationmark.octagon.fill").foregroundStyle(tone(SidebarTone.red))
        case .waiting: Image(systemName: "bell.badge.fill").foregroundStyle(tone(SidebarTone.orange))
        case .stuck: Image(systemName: StuckWords.symbol).foregroundStyle(tone(SidebarTone.orange))
        case .done: Image(systemName: "checkmark.circle.fill").foregroundStyle(tone(SidebarTone.blue))
        case .working:
            // The dot breathes in its ring, which stays.
            let mark = Image(systemName: "smallcircle.filled.circle").symbolRenderingMode(.palette), green = tone(SidebarTone.green)
            mark.foregroundStyle(.clear, green).overlay { mark.foregroundStyle(green, .clear).breathing() }
        case .held: Image(systemName: "hourglass").foregroundStyle(tone(SidebarTone.grey))
        case .starting: Image(systemName: "circle.dotted").foregroundStyle(tone(SidebarTone.grey))
        case .running, .ended, .dormant: EmptyView()
        }
    }
    /// On the blue that a row has while the list has the keyboard, a sign is white as the row's words are.
    private func tone(_ colour: Color) -> Color { lit ? .white : colour }
}

/// Follows which rows of the sidebar's list are in view: the outline view behind the list, found from a row, is asked
/// whenever it scrolls or changes size, and whenever rows come, go or fold. What it says is the first and the last row in
/// view, by their ids in `PickerState.sidebarRows`. A row partly under the search field or the bar at the bottom counts
/// as in view while a line of it shows, or half of a row of one line.
@MainActor final class SidebarWatch {
    var changed: (SidebarSpan?) -> Void = { _ in }
    /// The list's keyboard, which needs the same outline view.
    let keys = SidebarKeys()
    private weak var table: NSTableView?
    private var observers: [NSObjectProtocol] = []
    private var pending = false
    /// The ids of the list's rows, top to bottom, as the list has been given them.
    private var ids: [String] = []
    /// Rows of In Chats follow under them.
    var more = false { didSet { if more != oldValue { soon() } } }
    /// Measures that wait for the outline view to have the rows it was given, and for its rows to settle.
    private var later: Task<Void, Never>?
    /// It has said which rows are in view, and who waits for the first time it does.
    private var told = false
    private var waiting: [CheckedContinuation<Void, Never>] = []

    /// Until the list has said for the first time which rows are in view.
    func measured() async {
        guard !told else { return }
        await withCheckedContinuation { waiting.append($0) }
    }
    private func tell(_ span: SidebarSpan?) {
        changed(span)
        told = true
        let all = waiting
        waiting = []
        all.forEach { $0.resume() }
    }

    func attach(_ found: NSTableView) {
        keys.attach(found)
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
                // Not at once: on the main thread the block runs in the middle of what posted it, and the outline view must
                // not be asked about its rows while it is putting them in place.
                MainActor.assumeIsolated { self?.soon() }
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
        guard !ids.isEmpty, table.numberOfRows > 0 else { tell(nil); return }
        // The outline view has not been given the rows yet. What was said before still names rows by what they are.
        guard more ? table.numberOfRows >= ids.count : table.numberOfRows == ids.count else { return }
        let clip = scroll.contentView, insets = scroll.contentInsets
        var area = clip.bounds
        // The clip view is flipped as the table is: its top inset is at the top of its bounds.
        area.origin.y += clip.isFlipped ? insets.top : insets.bottom
        area.size.height = max(0, area.height - insets.top - insets.bottom)
        let visible = table.convert(area, from: clip)
        let found = table.rows(in: visible)
        guard found.length > 0 else { tell(nil); return }
        var first = found.location, last = found.location + found.length - 1
        // The second line of a chat that stopped, alone under the search field, is in view: its words are there to read.
        func shows(_ row: Int) -> Bool {
            let rect = table.rect(ofRow: row)
            return rect.height == 0 || rect.intersection(visible).height >= min(rect.height / 2, Self.line)
        }
        if first < last && !shows(first) { first += 1 }
        if last > first && !shows(last) { last -= 1 }
        if more {
            guard first < ids.count else { tell(nil); return }
            last = min(last, ids.count - 1)
        }
        guard first >= 0, last < ids.count else { return }
        tell(SidebarSpan(first: ids[first], last: ids[last]))
    }
    /// How much of a row shows for it to be in view: a line of the smaller words, as a chat's second line has them.
    static let line: CGFloat = 12
    isolated deinit {
        later?.cancel()
        waiting.forEach { $0.resume() }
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
