import SwiftUI

/// Over the Chat view's composer, once the conversation fills most of the model's context (`StatusItem.almostFull`, as
/// the status bar's item turns amber): how full it is, Compact Now, which has the harness compact it, and New Chat from
/// Summary, which goes on in a new chat whose composer holds what this one came to. The × puts it away until the
/// context has grown by another few points.
struct ChatContextStrip: View {
    let state: PickerState
    let chat: OpenChat
    let conversation: ChatSessionController
    /// How full the context was when the person put the strip away.
    @State private var putAway: Double?

    /// The share of the window that brings the strip back once it was put away at `away`.
    static let again = 0.05
    static func shown(_ panel: ContextPanel, putAway away: Double?) -> Bool {
        guard panel.crowded, let fraction = panel.fraction else { return false }
        return away.map { fraction >= $0 + again } ?? true
    }

    var body: some View {
        let panel = state.contextPanel(chat)
        if Self.shown(panel, putAway: putAway), let percent = panel.percent {
            let summary = state.summaryRefusal(chat)
            HStack(spacing: 10) {
                Image(systemName: "gauge.with.dots.needle.67percent")
                    .font(.body.weight(.medium)).foregroundStyle(.orange).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 1) {
                    Text("Context \(percent) full").font(.callout.weight(.medium))
                    Text(conversation.compacts ? "Compact it, or go on in a new chat from a summary." : "Go on in a new chat from a summary.")
                        .font(.caption).foregroundStyle(.secondary)
                }
                .lineLimit(1)
                .layoutPriority(1)
                Spacer(minLength: 4)
                if conversation.compacts {
                    Button("Compact Now") { _ = chat.compactContext() }
                        .disabled(!panel.compact.enabled).help(panel.compact.help)
                }
                Button("New Chat from Summary") { state.newChatFromSummary(chat) }
                    .disabled(summary != nil).help(summary ?? "Opens a new \(chat.harness.name) chat in this folder, in the Chat view, "
                        + "with a summary of this one in its composer to change or send.")
                Button {
                    putAway = panel.fraction
                } label: {
                    Image(systemName: "xmark").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                        .frame(width: 16, height: 16).contentShape(Rectangle())
                }
                .buttonStyle(.plain).help("Hide until the context fills further").accessibilityLabel("Hide")
            }
            .controlSize(.small).buttonStyle(.bordered)
            .padding(.leading, 12).padding(.trailing, 8).padding(.vertical, 7)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.orange.opacity(0.08), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .background(ChatColumn.card, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Color.orange.opacity(0.35)))
            .accessibilityElement(children: .contain)
            .accessibilityLabel("Context \(percent) full")
        }
    }
}

/// What a conversation came to, as the first message of a new chat that goes on from it: made here from what the
/// chat shows, without asking the model. The person reads it in the composer, and changes or sends it.
enum ChatSummary {
    /// At most this many of the person's messages, the newest, and this many characters of each.
    static let asks = 10, askLength = 300
    /// At most this many characters of the last reply, and this many files by name.
    static let replyLength = 1_500, fileCount = 12

    static func text(turns: [ChatTurn], plan: [ChatTodo]?, files: [String], title: String, harness: String) -> String {
        var parts: [String] = []
        let name = title.trimmingCharacters(in: .whitespacesAndNewlines)
        parts.append("This goes on from an earlier \(harness) conversation in this folder" + (name.isEmpty ? "" : ", “\(name)”")
                     + ", whose context was nearly full. What it came to:")
        // The person's own messages, but for the harness's commands.
        let said = turns.flatMap { $0.items.filter { $0.parent == nil } }.compactMap { item -> String? in
            guard case .user(let message) = item.content else { return nil }
            let text = line(message.text)
            return text.isEmpty || text.hasPrefix("/") ? nil : text
        }
        if !said.isEmpty {
            let kept = said.suffix(asks)
            var lines = ["What I asked, in order:"]
            if said.count > kept.count { lines.append("(\(said.count - kept.count) earlier messages left out)") }
            lines += kept.enumerated().map { "\($0.offset + 1). " + cut($0.element, askLength) }
            parts.append(lines.joined(separator: "\n"))
        }
        if let plan, !plan.isEmpty {
            parts.append((["The plan:"] + plan.map { todo in
                let mark = switch todo.status { case .done: "[done]"; case .active: "[in progress]"; case .pending: "[to do]" }
                return "- \(mark) " + line(todo.text)
            }).joined(separator: "\n"))
        }
        if !files.isEmpty {
            let named = files.prefix(fileCount).joined(separator: ", ")
            parts.append("Files changed: " + named + (files.count > fileCount ? ", and \(files.count - fileCount) more" : "") + ".")
        }
        let replies = turns.flatMap { $0.items.filter { $0.parent == nil } }.compactMap { item -> String? in
            guard case .assistant(let text) = item.content else { return nil }
            let words = text.text.trimmingCharacters(in: .whitespacesAndNewlines)
            return words.isEmpty ? nil : words
        }
        if let last = replies.last {
            parts.append("Where it left off, the last reply:\n" + cut(last, replyLength).split(separator: "\n", omittingEmptySubsequences: false)
                .map { "> " + $0 }.joined(separator: "\n"))
        }
        parts.append("Go on from there.")
        return parts.joined(separator: "\n\n")
    }

    /// A message on one line, its runs of white space as one space.
    private static func line(_ text: String) -> String {
        text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }
    /// At most `limit` characters, cut after a word, with an ellipsis where it was cut.
    static func cut(_ text: String, _ limit: Int) -> String {
        guard text.count > limit else { return text }
        let head = text.prefix(limit)
        let end = head.lastIndex(where: \.isWhitespace).map { head[..<$0] } ?? head
        return end.trimmingCharacters(in: .whitespacesAndNewlines) + "…"
    }
}
