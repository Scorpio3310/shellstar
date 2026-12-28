import SwiftUI

/// The chats on a project's page, in two lines each: what it is about, and under it what it waits for, what goes on in it, or
/// the last thing said. First those that ask, then those at work, then those the person pinned, then by when they were last used,
/// whichever harness they ran in. At most five; the sheet has all of them, with a search. Without frames, as the steps of a conversation are.
struct ProjectChats: View {
    let state: PickerState

    static let most = 5

    /// A row: a chat that is open, or an earlier one from its harness's records.
    enum Entry: Identifiable {
        case open(OpenChat, Chat?)
        case earlier(Chat)
        var id: String {
            switch self {
            case .open(let chat, _): chat.id.uuidString
            case .earlier(let chat): chat.key
            }
        }
    }

    /// `open`: the project's open chats, newest first. An earlier chat that is open already is not listed twice. `more`:
    /// whether the list of the earlier ones has one that isn't here. `pinned`: whether the person pinned an open one.
    @MainActor static func entries(open: [OpenChat], earlier: [Chat], most: Int = most, pinned: (OpenChat) -> Bool = { _ in false }) -> (shown: [Entry], more: Bool) {
        func rank(_ chat: OpenChat) -> Int {
            switch SidebarMood.of(chat) {
            case .waiting: 0
            case .stopped, .stuck: 1
            case .working, .held, .starting: 2
            case .done, .running, .ended, .dormant: pinned(chat) ? 3 : 4
            }
        }
        let known = Dictionary(earlier.map { ($0.harness + "\u{0}" + $0.id, $0) }, uniquingKeysWith: { first, _ in first })
        func record(_ chat: OpenChat) -> Chat? { chat.conversationID.flatMap { known[chat.tool + "\u{0}" + $0] } }
        let there = Set(open.compactMap { chat in chat.conversationID.map { chat.tool + "\u{0}" + $0 } })
        // One that is open and that nobody has a record of was begun just now, or is from last time: those come last.
        var rows = open.map { chat in (rank: rank(chat), time: used(chat, record(chat)) ?? (chat.dormant ? .distantPast : chat.began ?? .now), entry: Entry.open(chat, record(chat))) }
        rows += earlier.filter { !there.contains($0.harness + "\u{0}" + $0.id) }.map { ($0.pinned ? 3 : 4, $0.time, .earlier($0)) }
        let sorted = rows.enumerated().sorted { a, b in
            if a.element.rank != b.element.rank { return a.element.rank < b.element.rank }
            return a.element.time != b.element.time ? a.element.time > b.element.time : a.offset < b.offset
        }
        let shown = sorted.prefix(most).map(\.element.entry)
        return (shown, earlier.count > shown.count { if case .open(_, nil) = $0 { false } else { true } })
    }

    /// How long ago each was goes on while the page is open. How often it is looked at, in seconds: the checks don't wait that long.
    var every: TimeInterval = 20
    var body: some View { TimelineView(.periodic(from: .now, by: every)) { chats(now: $0.date) } }

    private func chats(now: Date) -> some View {
        let list = Self.entries(open: state.sidebar.first { $0.project.path == state.path }?.chats ?? [], earlier: state.chats) { state.pinned($0) }
        return VStack(alignment: .leading, spacing: 0) {
            ForEach(list.shown) { entry in
                switch entry {
                case .open(let chat, let record): ProjectOpenChatRow(state: state, chat: chat, record: record, now: now)
                case .earlier(let chat): earlier(chat, now)
                }
            }
            // A chat that is hidden is only shown again from there.
            if list.more || state.labels.of.values.contains(where: { $0.hidden && $0.folder == state.path }) {
                Button("Show All") { state.show(.chats) }
                    .buttonStyle(.plain).font(.system(size: 12)).foregroundStyle(ChatInk.secondary)
                    .padding(.leading, ProjectPage.inset + 25).padding(.top, 9)
                    .help("Browse and search the project’s chats, or those of every project (⇧⌘O)")
            }
            // OpenClaw keeps its chats per agent, and nothing says which folder one ran in.
            if !state.harness.keepsTranscripts {
                Text("\(state.harness.name) does not record which folder a chat ran in, so its chats are not listed here.")
                    .font(.system(size: 12)).foregroundStyle(ChatInk.secondary).fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, ProjectPage.inset).padding(.top, 10)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .contain).accessibilityLabel("Chats")
    }

    private func earlier(_ chat: Chat, _ now: Date) -> some View {
        let harness = state.harness(chat.harness), blocker = state.blocker(chat), long = state.oversized(chat)
        return ProjectChatRow(title: chat.name, harness: chat.harness == state.tool ? nil : harness.short, tree: nil, time: ProjectAge.words(chat.time, now: now), pinned: chat.pinned, note: chat.said.map { .init(text: $0) },
                              mark: { if long { Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(ChatInk.warning).accessibilityLabel("Larger than the context window") } },
                              help: blocker ?? (long ? "About \(chat.size) tokens, more than the selected model's context window. The chat has to be compacted before the model can go on with it."
                                                     : "Resume “\(chat.name)” in \(harness.name)"),
                              words: nil) { state.resume(chat) }
            .disabled(state.catalog.state != .ready || !state.available(state.path) || blocker != nil)
            .chatRowMenu(state, NotedChat(chat, folder: state.path), folder: state.path)
    }

    /// When an open chat was last used: by its record, or by its own last turn, where that is later or the record is another
    /// folder's, as a worktree's is.
    @MainActor static func used(_ chat: OpenChat, _ record: Chat?) -> Date? {
        guard let conversation = chat.conversation, let turn = conversation.turns.last else { return record?.time }
        // Of the app's own run the turn has no time itself, but the conversation has when it saw it and how long it took.
        let began = turn.began ?? conversation.seen[turn.id]
        return [record?.time, turn.ended ?? began?.addingTimeInterval(conversation.took[turn.id] ?? 0)].compactMap { $0 }.max()
    }

    /// What stands under a chat's title: what it asks or why it stopped, in the sidebar's words; what it does now; else the last
    /// thing said, and how many files it changed. Nil where nothing of it is known.
    @MainActor static func note(_ chat: OpenChat, _ record: Chat? = nil) -> ProjectChatNote? {
        let mood = SidebarMood.of(chat)
        if mood.calls { return .init(text: SidebarWords.ask(chat), ink: SidebarTone.text(mood)) }
        switch mood {
        case .held: return .init(text: SidebarWords.inLine)
        case .starting: return .init(text: "Starting")
        case .working:
            let turn = chat.conversation?.turns.last
            return .init(text: ChatProgress.step(turn) ?? (chat.conversation == nil ? "Working" : ChatProgress.doing(turn)))
        default:
            let said = chat.conversation.flatMap(last) ?? record?.said
            let words = [said, changed(chat.conversation)].compactMap { $0 }.joined(separator: " · ")
            return words.isEmpty ? nil : .init(text: words)
        }
    }
    /// How many files the chat changed: the number of the strip over its composer and of Review. Nil while it is not known whole.
    @MainActor static func changed(_ conversation: ChatSessionController?) -> String? { count(conversation?.steadyChanges?.standing.count ?? 0) }
    static func count(_ files: Int) -> String? { files == 0 ? nil : files == 1 ? "1 file" : ChatCounts.words(files) + " files" }
    /// The newest words of the harness's in a conversation, in a line.
    @MainActor private static func last(_ conversation: ChatSessionController) -> String? {
        for turn in conversation.turns.suffix(6).reversed() {
            for item in turn.items.reversed() where item.parent == nil {
                if case .assistant(let text) = item.content, let line = Sessions.line(text.text) { return line }
            }
        }
        return nil
    }
}

/// The row of an open chat. A view of its own: while its reply is written only this row is drawn anew, not the list.
private struct ProjectOpenChatRow: View {
    let state: PickerState
    let chat: OpenChat
    let record: Chat?
    let now: Date

    var body: some View {
        let mood = SidebarMood.of(chat), title = SidebarWords.own(chat) ?? record?.name ?? SidebarWords.title(chat)
        ProjectChatRow(title: title, harness: chat.tool == state.tool ? nil : chat.harness.short, tree: SidebarWorktree.of(chat.folder)?.branch,
                       time: ProjectChats.used(chat, record).map { ProjectAge.words($0, now: now) } ?? "", pinned: state.pinned(chat), note: ProjectChats.note(chat, record), since: mood.calls ? state.terminals.waits.since[chat.id] : nil,
                       wakeful: chat.wakeful, alone: chat.away?.until, mark: { SidebarMark(chat: chat) }, help: mood.calls || mood == .held ? SidebarWords.words(chat) : nil,
                       words: SidebarWords.words(chat)) { state.show(chat, focus: true) }
            .chatRowMenu(state, NotedChat(chat, state), folder: chat.folder)
    }
}

/// The small pin beside the time of a chat that the person pinned.
struct ChatPin: View {
    var body: some View { Image(systemName: "pin").imageScale(.small).help("Pinned").accessibilityHidden(true) }
}

/// What there is to say of a chat under its title.
struct ProjectChatNote: Equatable { var text: String; var ink = ChatInk.secondary }

/// A chat on a project's page: its mark, its title, what there is to say of it, and on the right the branch of its worktree, its
/// harness where that is not the project's, and when it was last used. An open one has the sidebar's marks, words and colours.
struct ProjectChatRow<Mark: View>: View {
    let title: String
    let harness: String?
    let tree: String?
    let time: String
    var pinned = false
    let note: ProjectChatNote?
    /// Since when it needs the person.
    var since: Date?
    var wakeful = false
    /// Until when it goes on without the person.
    var alone: Date?
    @ViewBuilder let mark: Mark
    let help: String?
    /// How it is doing, for VoiceOver.
    let words: String?
    let open: () -> Void
    @State private var over = false
    @Environment(\.isEnabled) private var enabled

    var body: some View {
        Button(action: open) {
            HStack(alignment: .firstTextBaseline, spacing: 9) {
                ZStack { Color.clear; mark }.font(.system(size: 13)).frame(width: 16, height: 16)
                    .alignmentGuide(.firstTextBaseline) { $0[VerticalAlignment.center] + 4.5 }
                VStack(alignment: .leading, spacing: 2) {
                    HStack(alignment: .firstTextBaseline, spacing: 0) {
                        Text(title).font(.system(size: 13)).foregroundStyle(enabled ? .primary : ChatInk.secondary).lineLimit(1)
                        Spacer(minLength: 1)
                        if let alone { Image(systemName: AwayLineView.symbol).help("On its own until " + LaterClock().time(alone)).padding(.leading, 9) } else if wakeful { Image(systemName: KeepAwakeToggle.symbol(on: true)).help("Keeps the Mac awake while it runs").padding(.leading, 9) }
                        if let tree {
                            HStack(spacing: 4) { Image(systemName: ProjectPlaceMenu.tree).imageScale(.small); Text(tree).lineLimit(1).truncationMode(.middle) }
                                .frame(maxWidth: 150, alignment: .trailing).padding(.leading, 9).help("Works in the worktree \(tree)")
                        }
                        if let harness { Text(harness).lineLimit(1).fixedSize().padding(.leading, 9) }
                        if pinned { ChatPin().padding(.leading, 9) }
                        if let since { SidebarAge(since: since, before: 9) } else if !time.isEmpty { Text(time).monospacedDigit().lineLimit(1).fixedSize().padding(.leading, 9) }
                    }
                    if let note { Text(note.text).font(.system(size: 12)).foregroundStyle(note.ink).lineLimit(1).truncationMode(.tail).help(note.text) }
                }
            }
            .font(.system(size: 12)).foregroundStyle(ChatInk.secondary)
            .padding(.horizontal, ProjectPage.inset).padding(.vertical, 6)
            .background(over && enabled ? ChatColumn.well : .clear, in: RoundedRectangle(cornerRadius: ChatRadius.well, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(ProjectRowStyle())
        .onHover { over = $0 }
        .help(help ?? title)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel([title, harness, tree.map { "worktree " + $0 }, pinned ? "pinned" : nil, words, note?.text, time.isEmpty ? nil : time].compactMap { $0 }.joined(separator: ", "))
        .accessibilityAddTraits(.isButton)
        .accessibilityAction { open() }
    }
}

@MainActor enum ProjectAge {
    /// "4 min", "3 h", "2 d", "5 wk": how long ago.
    static func words(_ time: Date, now: Date = Date()) -> String {
        let ago = now.timeIntervalSince(time), days = Int(ago / 86_400)
        return switch days {
        case ..<14: SidebarAge.words(ago) ?? "now"
        case ..<365: "\(days / 7) wk"
        default: "\(days / 365) y"
        }
    }
    /// The same said aloud: "4 min ago", "just now".
    static func spoken(_ time: Date, now: Date = Date()) -> String { let age = words(time, now: now); return age == "now" ? "just now" : age + " ago" }
}
