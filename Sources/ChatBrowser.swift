import SwiftUI

struct ChatRow: View {
    let chat: Chat
    let oversized: Bool
    var compact = false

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
                Text(chat.title).fontWeight(compact ? .regular : .medium).lineLimit(1).truncationMode(.tail)
                if !compact && !details.isEmpty {
                    Text(details).font(.callout).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                }
            }
            Spacer(minLength: 8)
            if oversized {
                Image(systemName: "exclamationmark.triangle").foregroundStyle(.orange)
                    .help("About \(chat.size) tokens, more than the selected model's context window. The chat has to be compacted before the model can go on with it.")
                    .accessibilityLabel("Larger than the context window")
            }
            Text(chat.time, format: .relative(presentation: .numeric, unitsStyle: .narrow))
                .font(compact ? .body : .callout).foregroundStyle(.secondary).monospacedDigit().lineLimit(1)
        }
    }
}

// Claude Code's own picker runs in the terminal. This sheet shows the same chats
// before Terminal opens, with the model and size each one was left at.
struct ChatBrowser: View {
    @Bindable var state: PickerState
    @FocusState private var field: Bool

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
                List(state.chatOptions, selection: selection) { chat in
                    ChatRow(chat: chat, oversized: state.oversized(chat))
                        .padding(.vertical, 4)
                        .tag(chat.id)
                        .help(chat.title)
                }
                .listStyle(.inset)
                .contextMenu(forSelectionType: String.self) { _ in } primaryAction: { ids in
                    if let chat = state.chatOptions.first(where: { ids.contains($0.id) }) { state.resume(chat) }
                }
                .task(id: state.highlightedChat) {
                    // AppKit must finish updating the list before a scroll request.
                    await Task.yield()
                    guard !Task.isCancelled, !state.highlightedChat.isEmpty else { return }
                    proxy.scrollTo(state.highlightedChat)
                }
                .overlay {
                    if state.chatOptions.isEmpty {
                        ContentUnavailableView {
                            Label(state.chatSearch.isEmpty ? "No Earlier Chats" : "No Matching Chats",
                                  systemImage: "bubble.left.and.bubble.right")
                        } description: {
                            Text(!state.chatSearch.isEmpty ? "Try another title, model or branch."
                                 : state.harness.id == Harness.standard
                                 ? "Chats started in this folder appear here. Claude Code removes them after 30 days unless you change cleanupPeriodDays."
                                 : "Chats that \(state.harness.name) started in this folder, in a terminal, appear here.")
                        }
                    }
                }
            }
            Divider()
            if !state.notice.isEmpty { Feedback(state: state).padding(.top, 12) }
            HStack {
                // The harness's own list, for the ones that have one to open.
                if !state.harness.resumes.isEmpty {
                    Button("\(state.harness.name) Picker") { state.show(.projects); state.launch("resume") }
                        .help("Open \(state.harness.name)'s own list in a chat. It can also show chats from other folders.")
                }
                Spacer()
                Button("Cancel") { state.show(.projects) }.keyboardShortcut(.cancelAction)
                Button("Resume") {
                    if let chat = state.chatOptions.first(where: { $0.id == state.highlightedChat }) { state.resume(chat) }
                }.keyboardShortcut(.defaultAction)
                    .disabled(!state.chatOptions.contains { $0.id == state.highlightedChat })
            }.padding(16)
        }
        .frame(width: 560, height: 420)
    }
}
