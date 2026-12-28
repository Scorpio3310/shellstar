import SwiftUI

struct ChatRow: View {
    let chat: Chat
    let oversized: Bool
    var compact = false
    /// The harness it ran in. A list of several harnesses' chats names it beside each one.
    var harness: Harness?
    /// A chat in the sidebar runs this conversation now.
    var running = false

    private var details: String {
        var parts: [String] = []
        if !chat.model.isEmpty { parts.append(chat.model) }
        if !chat.branch.isEmpty && chat.branch != "HEAD" { parts.append(chat.branch) }
        if chat.tokens > 0 { parts.append("\(chat.size) tokens") }
        return parts.joined(separator: " · ")
    }

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "bubble.left").foregroundStyle(.secondary).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: chat.name).fontWeight(compact ? .regular : .medium).lineLimit(1).truncationMode(.tail)
                if !compact && !details.isEmpty {
                    Text(details).font(.callout).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                }
            }
            Spacer(minLength: 8)
            if oversized {
                Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                    .help("About \(chat.size) tokens, more than the selected model's context window. The chat has to be compacted before the model can go on with it.")
                    .accessibilityLabel("Larger than the context window")
            }
            if running { Text("Running").font(.callout).foregroundStyle(.secondary).help("A chat in the sidebar runs this conversation now") }
            if let harness { HarnessTag(harness: harness) }
            if chat.pinned { ChatPin().foregroundStyle(.secondary) }
            Text(chat.time, format: .relative(presentation: .numeric, unitsStyle: .narrow))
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

// Every harness whose records the launcher reads has its earlier chats here, the newest first, with the harness,
// model and size each one was left at. Each goes on in the harness it ran in.
struct ChatBrowser: View {
    @Bindable var state: PickerState
    @FocusState private var field: Bool

    /// The highlighted chat, by its `Chat.key`.
    private var selection: Binding<String?> {
        Binding(get: { state.highlightedChat.isEmpty ? nil : state.highlightedChat },
                set: { if let id = $0 { state.highlightedChat = id } })
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text("Resume Chat").font(.title2.bold())
                Spacer()
                Text(state.selected?.name ?? "").lineLimit(1).truncationMode(.middle).foregroundStyle(.secondary)
            }.padding([.top, .horizontal], 18)
            SheetSearchField(text: $state.chatSearch, prompt: "Search Chats")
                .focused($field)
                .onChange(of: state.chatSearching) { _, value in field = value }
                .onChange(of: field) { _, value in state.chatSearching = value }
                .padding(.horizontal, 16).padding(.vertical, 12)
            Divider()
            ScrollViewReader { proxy in
                List(state.chatOptions, id: \.key, selection: selection) { chat in
                    ChatRow(chat: chat, oversized: state.oversized(chat), harness: state.harness(chat.harness), running: state.runs(chat) != nil)
                        .padding(.vertical, 4)
                        .tag(chat.key)
                        .help(state.blocker(chat) ?? "\(chat.name) · \(state.harness(chat.harness).name)")
                }
                .listStyle(.inset)
                .contextMenu(forSelectionType: String.self) { keys in
                    if let chat = state.chatOptions.first(where: { keys.contains($0.key) }) { ChatRowMenu(state: state, chat: NotedChat(chat, folder: state.path), folder: state.path) }
                } primaryAction: { keys in
                    if let chat = state.chatOptions.first(where: { keys.contains($0.key) }), state.blocker(chat) == nil { state.resume(chat) }
                }
                .task(id: state.highlightedChat) {
                    // AppKit must finish updating the list before a scroll request.
                    await Task.yield()
                    guard !Task.isCancelled, !state.highlightedChat.isEmpty else { return }
                    proxy.scrollTo(state.highlightedChat)
                }
                .overlay {
                    if state.chatOptions.isEmpty, state.readingChats {
                        HStack(spacing: 8) {
                            ProgressView().controlSize(.small)
                            Text("Reading the chats…").foregroundStyle(.secondary)
                        }
                        .accessibilityElement(children: .combine)
                    } else if state.chatOptions.isEmpty {
                        ContentUnavailableView {
                            Label(state.chatSearch.isEmpty ? "No Earlier Chats" : "No Matching Chats",
                                  systemImage: "bubble.left.and.bubble.right")
                        } description: {
                            Text(!state.chatSearch.isEmpty ? "Try another title, model, branch or harness."
                                 : "Chats started in this folder appear here, whichever harness they ran in. "
                                 + ClaudeKeeping.sentence(state.keeper.state ?? .standard))
                        }
                    }
                }
            }
            Divider()
            if !state.notice.isEmpty { Feedback(state: state).padding(.top, 12) }
            HStack {
                // The harness's own list, for the ones that have one to open.
                if !state.harness.resumes.isEmpty {
                    Button("\(state.harness.name) Picker") { state.resumeInPicker() }
                        .help("Open \(state.harness.name)'s own list in a chat. It can also show chats from other folders.")
                }
                Spacer()
                Button("Cancel") { state.show(.projects) }.keyboardShortcut(.cancelAction)
                let highlighted = state.chatOptions.first { $0.key == state.highlightedChat }
                Button("Resume") {
                    if let highlighted { state.resume(highlighted) }
                }.keyboardShortcut(.defaultAction)
                    .disabled(highlighted.map { state.blocker($0) != nil } ?? true)
                    .help(highlighted.map { state.blocker($0) ?? "Go on with it in \(state.harness($0.harness).name)" } ?? "")
            }.padding(16)
        }
        .frame(width: 560, height: 420)
        .chatNaming(state, over: .chats)
    }
}
