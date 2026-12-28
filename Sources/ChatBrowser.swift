import SwiftUI

struct ChatRow: View {
    let chat: Chat
    let oversized: Bool
    var compact = false
    /// The harness it ran in. A list of several harnesses' chats names it beside each one.
    var harness: Harness?
    /// It, where it is open in the sidebar: its row says what Go To… says of it.
    var open: OpenChat?
    /// When it was last used, as the project's page has it: of an open one by its own last turn too.
    var time: Date { open.flatMap { ProjectChats.used($0, chat) } ?? chat.time }
    /// The project it is in, in a list of every project's chats, and the branch of the worktree it works in.
    var project: String?
    var tree: String?

    @Environment(\.backgroundProminence) private var prominence
    private var details: String {
        var parts: [String] = []
        if let project { parts.append(project) }
        if !chat.model.isEmpty { parts.append(chat.model) }
        if let tree { parts.append(tree) } else if !chat.branch.isEmpty && chat.branch != "HEAD" { parts.append(chat.branch) }
        if chat.tokens > 0 { parts.append("\(chat.size) tokens") }
        return parts.joined(separator: " · ")
    }

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "bubble.left").foregroundStyle(.secondary).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: chat.name).fontWeight(compact ? .regular : .medium).foregroundStyle(chat.hidden ? .secondary : .primary).lineLimit(1).truncationMode(.tail)
                if !compact && !details.isEmpty {
                    Text(verbatim: details).font(.callout).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                }
            }
            Spacer(minLength: 8)
            if oversized {
                Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                    .help("About \(chat.size) tokens, more than the selected model's context window. The chat has to be compacted before the model can go on with it.")
                    .accessibilityLabel("Larger than the context window")
            }
            if let open { OpenChatWord(chat: open, lit: prominence == .increased).font(.callout).foregroundStyle(.secondary).help("This chat is open in the sidebar") }
            if let harness { HarnessTag(harness: harness) }
            if chat.pinned { ChatPin().foregroundStyle(.secondary) }
            // In the words of the project's page and of Go To…, and it goes on while the list is up.
            TimelineView(.periodic(from: .now, by: 20)) { Text(ProjectAge.words(time, now: $0.date)).accessibilityLabel(ProjectAge.spoken(time, now: $0.date)) }
                .font(compact ? .body : .callout).foregroundStyle(.secondary).monospacedDigit().lineLimit(1)
                // The times line up in a column, so that the tags beside them do too.
                .frame(minWidth: compact ? 64 : 58, alignment: .trailing)
        }
    }
}

/// Which harness a chat runs or ran in, as a small tag beside it: one list holds the chats of several harnesses,
/// and each goes on in its own. Secondary text on a quiet capsule, which a selected row's colours take over.
struct HarnessTag: View {
    let harness: Harness

    var body: some View {
        Text(harness.short)
            .font(.caption.weight(.medium)).foregroundStyle(.secondary)
            .lineLimit(1).fixedSize()
            .padding(.horizontal, 7).padding(.vertical, 2)
            .background(.quaternary.opacity(0.7), in: Capsule())
            .help(harness.name)
            .accessibilityLabel(harness.name)
    }
}

/// Which chats Show All lists, in which order and under which headings: the project's, those in its worktrees too, or every
/// project's; without the hidden ones unless they are asked for; and with words in the search the ones that have them, in the
/// order of Go To…. Worked out once for everything it depends on, as the keys, the buttons and the list all ask for it.
@MainActor @Observable final class ChatShelf {
    var everywhere = false
    var showsHidden = false

    struct Group { let title: String?; let rows: [RolledChat] }
    struct Made {
        var groups: [Group] = []
        var rows: [RolledChat] = []
        /// How many of the chats that could be here are hidden.
        var hidden = 0
    }
    private struct Basis: Equatable {
        let roll, labels: Int, everywhere, hidden: Bool, path: String, listed: [Chat], open: [String]
    }
    @ObservationIgnored private var ready: (basis: Basis, rows: [RolledChat], words: [GoToWords], hidden: Int)?
    @ObservationIgnored private var last: (asked: GoToQuestion?, made: Made)?

    /// The sheet opens: on its project, whatever was chosen the last time.
    func open(_ state: PickerState) {
        (everywhere, showsHidden) = (false, false)
        state.roll.look()
    }
    func row(_ key: String) -> RolledChat? { last?.made.rows.first { $0.id == key } }

    func made(_ state: PickerState, now: Date = Date()) -> Made {
        let asked = GoToQuestion(state.chatSearch), open = state.terminals.chats.compactMap { chat in chat.conversationID.map { chat.tool + "/" + $0 } }
        // The page's own list says that it changed by what it shows.
        _ = state.chats
        let basis = Basis(roll: state.roll.version, labels: state.labels.version, everywhere: everywhere, hidden: showsHidden, path: state.path,
                          listed: state.chatsListed.isEmpty ? state.chats : state.chatsListed, open: open)
        if ready?.basis != basis { prepare(state, basis); last = nil }
        guard let ready else { return Made() }
        if let last, last.asked == asked { return last.made }
        var made = Made(hidden: ready.hidden)
        if let asked {
            let running = Set(open)
            made.rows = ready.rows.indices.compactMap { index in ready.words[index].fit(asked).map { (fit: $0 * 2 + (running.contains(ready.rows[index].id) ? 0 : 1), index: index) } }
                .sorted { ($0.fit, $0.index) < ($1.fit, $1.index) }.map { ready.rows[$0.index] }
            made.groups = made.rows.isEmpty ? [] : [Group(title: nil, rows: made.rows)]
        } else {
            made.rows = ready.rows
            made.groups = Self.groups(ready.rows, now: now)
        }
        last = (asked, made)
        return made
    }

    /// The chats there are, the pinned ones first and then the newest.
    private func prepare(_ state: PickerState, _ basis: Basis) {
        let path = basis.path
        var rows = everywhere ? state.roll.chats : state.roll.chats.filter { $0.place == path || $0.folder == path }
        // The page has read its own folder's newest already, with more of each than the look at a database says, and it has them before
        // the list of all chats is read for the first time.
        var own = Dictionary(basis.listed.map { ($0.key, $0) }) { first, _ in first }
        for index in rows.indices where rows[index].folder == path {
            if let chat = own.removeValue(forKey: rows[index].id) { rows[index].chat = chat }
        }
        let left = basis.listed.filter { own[$0.key] != nil }
        if !left.isEmpty {
            let tree = SidebarWorktree.of(path), place = state.sidebarPlace(of: path)
            rows += left.map { RolledChat(chat: $0, folder: path, place: place, branch: place == path ? nil : tree?.branch, stamp: "", words: GoToWords()) }
        }
        let noted = state.labels.noted(rows.map(\.chat))
        for index in rows.indices { rows[index].chat = noted[index] }
        let hidden = rows.count(where: \.chat.hidden)
        if !showsHidden { rows.removeAll(where: \.chat.hidden) }
        rows.sort { a, b in
            if a.chat.pinned != b.chat.pinned { return a.chat.pinned }
            return a.chat.time != b.chat.time ? a.chat.time > b.chat.time : a.id < b.id
        }
        ready = (basis, rows, rows.map(Self.words), hidden)
    }
    /// What the search looks in: its name, and beside it its harness's, the project, the branch, the model and the harness.
    private static func words(_ row: RolledChat) -> GoToWords {
        GoToWords(name: row.chat.name, beside: [row.chat.named == nil ? "" : row.chat.title, Project(path: row.place).name, row.branch ?? row.chat.branch, row.chat.model,
                                               Harness.named(row.chat.harness).name])
    }

    /// Pinned, Today, Yesterday, This Week, then the months, with the year where it is another.
    static func groups(_ rows: [RolledChat], now: Date, calendar: Calendar = .current) -> [Group] {
        var groups: [(title: String, rows: [RolledChat])] = []
        for row in rows {
            let title = row.chat.pinned ? "Pinned" : day(row.chat.time, now: now, calendar: calendar)
            if groups.last?.title == title { groups[groups.count - 1].rows.append(row) } else { groups.append((title, [row])) }
        }
        return groups.map { Group(title: $0.title, rows: $0.rows) }
    }
    static func day(_ time: Date, now: Date, calendar: Calendar = .current) -> String {
        if time >= now || calendar.isDate(time, inSameDayAs: now) { return "Today" }
        if let before = calendar.date(byAdding: .day, value: -1, to: now), calendar.isDate(time, inSameDayAs: before) { return "Yesterday" }
        if calendar.isDate(time, equalTo: now, toGranularity: .weekOfYear) { return "This Week" }
        let style = Date.FormatStyle(locale: Locale(identifier: "en_US"), calendar: calendar, timeZone: calendar.timeZone).month(.wide)
        return time.formatted(calendar.isDate(time, equalTo: now, toGranularity: .year) ? style : style.year())
    }
}

extension PickerState {
    /// Resume in Show All, on a chat that isn't in the project's own list: a worktree's, another project's, or a hidden one. Its
    /// project is selected first, and it goes on there.
    func resume(_ row: RolledChat) {
        guard folder(row.folder) else { notice = LauncherError.missing.rawValue; return }
        guard row.folder != path else { return goOn(with: row.chat) }
        show(.projects)
        if let project = projects.first(where: { $0.path == row.folder }) { select(project) } else { choose(row.folder) }
        guard path == row.folder else { return }
        guard !row.chat.inView, [.loading, .checking].contains(catalog.state) else { return goOn(with: row.chat) }
        // That project runs on another engine, which is asked for its models first.
        let asked = touched
        Task {
            for _ in 0 ..< 100 where [.loading, .checking].contains(catalog.state) { try? await Task.sleep(for: .milliseconds(100)) }
            guard touched == asked, path == row.folder else { return }
            goOn(with: row.chat)
        }
    }
}

/// Show All, and Resume…: every harness whose records the app reads has its earlier chats here, by day and month, with the
/// harness, model and size each one was left at. Each goes on in the harness it ran in.
struct ChatBrowser: View {
    @Bindable var state: PickerState
    /// How tall the sheet may be (`PickerView.sheetRoom`).
    var room: CGFloat = .infinity
    @FocusState private var field: Bool

    /// The highlighted chat, by its `Chat.key`.
    private var selection: Binding<String?> {
        Binding(get: { state.highlightedChat.isEmpty ? nil : state.highlightedChat },
                set: { if let id = $0 { state.highlightedChat = id } })
    }

    var body: some View {
        let made = state.shelf.made(state)
        VStack(spacing: 0) {
            HStack(spacing: 16) {
                Text("Chats").font(.title2.bold())
                Spacer()
                Picker("Show", selection: Binding(get: { state.shelf.everywhere }, set: { state.shelf.everywhere = $0; keep() })) {
                    Text(verbatim: state.selected?.name ?? "This Project").tag(false)
                    Text("All Projects").tag(true)
                }
                .pickerStyle(.segmented).labelsHidden().fixedSize().frame(maxWidth: 320, alignment: .trailing)
                .accessibilityLabel("Chats of")
            }.padding([.top, .horizontal], 18)
            SheetSearchField(text: $state.chatSearch, prompt: "Search Chats")
                .focused($field)
                .onChange(of: state.chatSearching) { _, value in field = value }
                .onChange(of: field) { _, value in state.chatSearching = value }
                .padding(.horizontal, 16).padding(.vertical, 12)
            Divider()
            ScrollViewReader { proxy in
                List(selection: selection) {
                    ForEach(made.groups, id: \.title) { group in
                        if let title = group.title { Section(title) { rows(group.rows) } } else { rows(group.rows) }
                    }
                }
                .listStyle(.inset)
                .contextMenu(forSelectionType: String.self) { keys in
                    if let row = made.rows.first(where: { keys.contains($0.id) }) { ChatRowMenu(state: state, chat: noted(row), folder: row.folder) }
                } primaryAction: { keys in
                    if let row = made.rows.first(where: { keys.contains($0.id) }), state.blocker(row.chat) == nil { state.resume(row.chat) }
                }
                .task(id: state.highlightedChat) {
                    // AppKit must finish updating the list before a scroll request.
                    await Task.yield()
                    guard !Task.isCancelled, !state.highlightedChat.isEmpty else { return }
                    proxy.scrollTo(state.highlightedChat)
                }
                .overlay { if made.rows.isEmpty { empty } }
            }
            Divider()
            if !state.notice.isEmpty { Feedback(state: state).padding(.top, 12) }
            HStack {
                if made.hidden > 0 {
                    Button(state.shelf.showsHidden ? "Leave Out Hidden" : "Show \(made.hidden) Hidden") { state.shelf.showsHidden.toggle(); keep() }
                        .help("Chats you hid are in no list or search of \(appName)’s. Their harnesses still have them.")
                }
                // The harness's own list, for the ones that have one to open.
                if !state.harness.resumes.isEmpty {
                    Button("\(state.harness.name) Picker") { state.resumeInPicker() }
                        .help("Open \(state.harness.name)'s own list in a chat. It can also show chats from other folders.")
                }
                if let reading = state.roll.reading {
                    Text("Reading \(ChatCounts.words(reading.done)) of \(ChatCounts.words(reading.of))").font(.callout).monospacedDigit().foregroundStyle(.secondary).lineLimit(1)
                }
                Spacer()
                Button("Cancel") { state.show(.projects) }.keyboardShortcut(.cancelAction)
                let highlighted = made.rows.first { $0.id == state.highlightedChat }?.chat
                Button("Resume") {
                    // The one that is highlighted at the press: Return may have the action of an earlier drawing.
                    if let chat = state.shelf.made(state).rows.first(where: { $0.id == state.highlightedChat })?.chat, state.blocker(chat) == nil { state.resume(chat) }
                }.keyboardShortcut(.defaultAction)
                    .disabled(highlighted.map { state.blocker($0) != nil } ?? true)
                    .help(highlighted.map { state.blocker($0) ?? "Go on with it in \(state.harness($0.harness).name)" } ?? "")
            }.padding(16)
        }
        .frame(minWidth: 560, idealWidth: 640, maxWidth: 1_000, minHeight: min(420, room), idealHeight: min(520, room), maxHeight: max(420, room))
        .chatNaming(state, over: .chats)
    }

    private func rows(_ rows: [RolledChat]) -> some View {
        ForEach(rows) { row in
            ChatRow(chat: row.chat, oversized: state.oversized(row.chat), harness: state.harness(row.chat.harness), open: state.opened(row.chat),
                    project: state.shelf.everywhere ? Project(path: row.place).name : nil, tree: row.branch)
                .padding(.vertical, 4)
                .tag(row.id)
                .help(state.blocker(row.chat) ?? "\(row.chat.name) · \(state.harness(row.chat.harness).name)")
                .accessibilityElement(children: .combine)
                .accessibilityActions { ChatRowMenu(state: state, chat: noted(row), folder: row.folder) }
        }
    }
    /// An open one can be named in the bar, and is at hand: here it can be pinned.
    private func noted(_ row: RolledChat) -> NotedChat {
        var chat = NotedChat(row.chat, folder: row.folder)
        chat.open = state.runs(row.chat) != nil
        return chat
    }
    /// What is highlighted stays while it is listed.
    private func keep() {
        let rows = state.chatOptions
        if !rows.contains(where: { $0.key == state.highlightedChat }) { state.highlightedChat = (rows.first { state.runs($0) == nil } ?? rows.first)?.key ?? "" }
    }

    @ViewBuilder private var empty: some View {
        if state.readingChats || state.roll.busy {
            HStack(spacing: 8) {
                ProgressView().controlSize(.small)
                Text("Reading the chats…").foregroundStyle(.secondary)
            }
            .accessibilityElement(children: .combine)
        } else {
            ContentUnavailableView {
                Label(state.chatSearch.isEmpty ? "No Earlier Chats" : "No Matching Chats", systemImage: "bubble.left.and.bubble.right")
            } description: {
                Text(!state.chatSearch.isEmpty ? "Try another title, model, branch or harness."
                     : "Chats started in \(state.shelf.everywhere ? "your projects" : "this folder") appear here, whichever harness they ran in. "
                     + ClaudeKeeping.sentence(state.keeper.state ?? .standard))
            }
        }
    }
}
