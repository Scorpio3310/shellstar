import SwiftUI

/// The chats of a project's page: the ones that are open, those that need the person first, then the earlier ones by when
/// they were last used, whichever harness they ran in. Without frames, as the steps of a conversation are.
struct ProjectChats: View {
    let state: PickerState

    /// The most rows the page has. The sheet has all of them, with a search.
    static let most = 8

    /// `open`: the project's open chats, newest first. An earlier chat that is open already is not listed twice.
    /// `more`: there are others than the page shows.
    @MainActor static func entries(open: [OpenChat], earlier: [Chat], most: Int = most) -> (open: [OpenChat], earlier: [Chat], more: Bool) {
        func rank(_ chat: OpenChat) -> Int {
            switch SidebarMood.of(chat) {
            case .waiting: 0
            case .stopped, .stuck: 1
            case .done: 2
            case .working, .held, .starting: 3
            case .running: 4
            case .ended, .dormant: 5
            }
        }
        let open = open.enumerated().sorted { (rank($0.element), $0.offset) < (rank($1.element), $1.offset) }.map(\.element)
        let there = Set(open.compactMap { chat in chat.conversationID.map { chat.tool + "\u{0}" + $0 } })
        let rest = earlier.filter { !there.contains($0.harness + "\u{0}" + $0.id) }
        let listed = Array(rest.prefix(max(3, most - open.count)))
        return (open, listed, rest.count > listed.count)
    }

    var body: some View {
        let shown = Self.entries(open: state.sidebar.first { $0.project.path == state.path }?.chats ?? [], earlier: state.chats)
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .firstTextBaseline) {
                Text("Chats").font(.system(size: 13, weight: .semibold)).accessibilityAddTraits(.isHeader)
                Spacer()
                if shown.more {
                    Button("Show All \(state.chats.count)") { state.show(.chats) }
                        .buttonStyle(.plain).font(.system(size: 12)).foregroundStyle(ChatInk.secondary)
                        .help("Browse and search all \(state.chats.count) chats (⇧⌘O)")
                }
            }
            .padding(.horizontal, ProjectPage.inset).padding(.bottom, 6)
            ForEach(shown.open) { chat in
                let mood = SidebarMood.of(chat)
                ProjectChatRow(title: SidebarWords.title(chat), harness: mood == .held ? SidebarWords.inLine : chat.harness.short, time: time(chat),
                               note: note(chat, mood), since: mood.calls ? state.terminals.waits.since[chat.id] : nil, quiet: mood.over, wakeful: chat.wakeful,
                               mark: { SidebarMark(chat: chat) }, help: mood.calls || mood == .held ? SidebarWords.words(chat) : nil,
                               words: SidebarWords.words(chat)) { state.show(chat, focus: true) }
            }
            if !shown.open.isEmpty, !shown.earlier.isEmpty {
                Text("Earlier").font(.system(size: 11.5, weight: .medium)).foregroundStyle(ChatInk.secondary)
                    .padding(.leading, ProjectPage.inset + 25).padding(.top, 10).padding(.bottom, 2).accessibilityAddTraits(.isHeader)
            }
            ForEach(shown.earlier, id: \.key) { chat in
                let harness = state.harness(chat.harness), blocker = state.blocker(chat), long = state.oversized(chat)
                ProjectChatRow(title: chat.title, harness: harness.short, time: ProjectAge.words(chat.time), note: nil,
                               mark: { if long { Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(ChatInk.warning).accessibilityLabel("Larger than the context window") } },
                               help: blocker ?? (long ? "About \(chat.size) tokens, more than the selected model's context window. The chat has to be compacted before the model can go on with it."
                                                      : "Resume “\(chat.title)” in \(harness.name)"),
                               words: nil) { state.resume(chat) }
                    .disabled(state.catalog.state != .ready || !state.available(state.path) || blocker != nil)
            }
            // OpenClaw keeps its chats per agent, and nothing says which folder one ran in.
            if !state.harness.keepsTranscripts {
                Text("\(state.harness.name) does not record which folder a chat ran in, so its chats are not listed here.")
                    .font(.system(size: 12)).foregroundStyle(ChatInk.secondary).fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, ProjectPage.inset).padding(.top, 10)
            }
        }
    }

    /// When an open chat was last used, as its harness's records have it.
    private func time(_ chat: OpenChat) -> String {
        state.chats.first { $0.id == chat.conversationID && $0.harness == chat.tool }.map { ProjectAge.words($0.time) } ?? ""
    }
    /// What it waits for or why it stopped, in the sidebar's words, else the branch of one in a worktree.
    private func note(_ chat: OpenChat, _ mood: SidebarMood) -> ProjectChatNote? {
        if mood.calls { return .init(text: SidebarWords.ask(chat), ink: SidebarTone.text(mood)) }
        return SidebarWorktree.of(chat.folder).map { .init(text: $0.branch, symbol: "arrow.triangle.branch") }
    }
}

/// What there is to say of a chat under its title.
struct ProjectChatNote { var text: String; var symbol: String?; var ink = ChatInk.secondary }

/// A chat on a project's page: its mark, its title, what there is to say of it, its harness and when it was last used. An
/// open one has the sidebar's marks, words and colours, with room for its harness and its time beside them.
struct ProjectChatRow<Mark: View>: View {
    let title: String
    let harness: String
    let time: String
    let note: ProjectChatNote?
    /// Since when it needs the person.
    var since: Date?
    /// Its program runs no more: it is there to go on with.
    var quiet = false
    var wakeful = false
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
                    HStack(alignment: .firstTextBaseline, spacing: 9) {
                        Text(title).font(.system(size: 13)).foregroundStyle(enabled && !quiet ? .primary : ChatInk.secondary).lineLimit(1)
                        Spacer(minLength: 1)
                        if wakeful { Image(systemName: KeepAwakeToggle.symbol(on: true)).help("Keeps the Mac awake while it runs") }
                        Text(harness).lineLimit(1).fixedSize()
                        Text(time).monospacedDigit().lineLimit(1).fixedSize().frame(width: 46, alignment: .trailing)
                    }
                    if let note {
                        HStack(alignment: .firstTextBaseline, spacing: 9) {
                            (note.symbol.map { Text("\(Image(systemName: $0)) \(note.text)") } ?? Text(note.text))
                                .foregroundStyle(note.ink).lineLimit(1).help(note.text)
                            Spacer(minLength: 1)
                            if let since { SidebarAge(since: since) }
                        }
                        .font(.system(size: 11.5))
                    }
                }
            }
            .font(.system(size: 12)).foregroundStyle(ChatInk.secondary)
            .padding(.horizontal, ProjectPage.inset).padding(.vertical, note == nil ? 7.5 : 6)
            .background(over && enabled ? ChatColumn.well : .clear, in: RoundedRectangle(cornerRadius: ChatRadius.well, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(ProjectRowStyle())
        .onHover { over = $0 }
        .help(help ?? title)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel([title, harness, words, note?.text, time.isEmpty ? nil : time].compactMap { $0 }.joined(separator: ", "))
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
}
