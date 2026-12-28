import SwiftUI

/// Over the Chat view's composer, once the conversation fills most of the model's context (`StatusItem.almostFull`, as
/// the status bar's item turns amber) and its turn is over: how full it is, Compact Now, which has the harness compact
/// it, and New Chat from Summary, which goes on in a new chat whose composer holds what this one came to. The × puts it
/// away until the context has grown by another few points.
struct ChatContextStrip: View {
    let state: PickerState
    let chat: OpenChat
    let conversation: ChatSessionController
    /// Puts the strip away, with how full the context is.
    let close: (Double?) -> Void

    /// The share of the window that brings the strip back once it was put away at `away`.
    static let again = 0.05
    static func shown(_ panel: ContextPanel, putAway away: Double?) -> Bool {
        guard panel.crowded, let fraction = panel.fraction else { return false }
        return away.map { fraction >= $0 + again } ?? true
    }

    var body: some View {
        let panel = state.contextPanel(chat, filled: false)
        if let percent = panel.percent {
            let summary = state.summaryRefusal(chat)
            ChatBanner(symbol: "exclamationmark.triangle.fill", title: "Context \(percent) full",
                       text: conversation.compacts ? "Compact it, or go on in a new chat from a summary." : "Go on in a new chat from a summary.",
                       tone: .warning, close: { close(panel.fraction) }, closeHelp: "Hide until the context fills further") {
                // The main step last: Compact Now where the harness compacts, else the new chat.
                if conversation.compacts {
                    fresh(summary) { Button($0, action: $1).disabled(summary != nil) }
                    ChatMainButton(title: "Compact Now", conversation: conversation, enabled: panel.compact.enabled) { _ = chat.compactContext() }
                        .help(panel.compact.help)
                } else {
                    fresh(summary) { ChatMainButton(title: $0, conversation: conversation, enabled: summary == nil, action: $1) }
                }
            }
        }
    }

    private func fresh(_ refusal: String?, _ button: (String, @escaping () -> Void) -> some View) -> some View {
        button("New Chat from Summary") { state.newChatFromSummary(chat) }
            .help(refusal ?? "Opens a new \(chat.harness.name) chat in this folder, in the Chat view, "
                + "with a summary of this one in its composer to change or send.")
    }
}

/// What a conversation came to, as the first message of a new chat that goes on from it: made here from what the
/// chat shows, without asking the model. The person reads it in the composer, and changes or sends it.
enum ChatSummary {
    /// At most this many of the person's messages, the newest, and this many characters of each.
    static let asks = 10, askLength = 300
    /// At most this many characters of the last reply, and this many files by name.
    static let replyLength = 1_500, fileCount = 12

    /// `opening`: another first sentence, for a chat that goes on elsewhere. `copied`: what to say of the files instead.
    static func text(turns: [ChatTurn], plan: [ChatTodo]?, files: [String], title: String, harness: String,
                     opening: String? = nil, copied: String? = nil) -> String {
        var parts: [String] = []
        let name = title.trimmingCharacters(in: .whitespacesAndNewlines)
        parts.append(opening ?? "This goes on from an earlier \(harness) conversation in this folder" + (name.isEmpty ? "" : ", “\(name)”")
                     + ", whose context was nearly full. What it came to:")
        // The person's own messages, but for the harness's commands.
        let said = turns.flatMap { $0.items.filter { $0.parent == nil } }.compactMap { item -> String? in
            guard case .user(let message) = item.content else { return nil }
            let text = line(ChatMidway.plain(message.text))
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
        if let copied {
            parts.append(copied)
        } else if !files.isEmpty {
            parts.append("Files changed: \(list(files)).")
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

    /// Files by name, the first few.
    static func list(_ files: [String]) -> String {
        files.prefix(fileCount).joined(separator: ", ") + (files.count > fileCount ? ", and \(files.count - fileCount) more" : "")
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
