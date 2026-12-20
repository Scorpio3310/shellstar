import Foundation
import Observation

/// A Claude Code chat's engine in the Chat view, held for as long as it runs, which is asked for Claude Code's own count
/// of what fills the context when the chat has started and after each turn (see `PickerState.countingContext`).
@MainActor
final class ContextCounter {
    weak var engine: (any ChatEngine)?
    /// The chat was idle in the Chat view at the last look: running, and neither at work nor waiting for the person.
    var idle = false
    /// A question is out, and news came while it was, for which it is asked once more after.
    var asking = false, again = false
    /// The engine's tokens that the newest answer was had at. News that says the same asks nothing again.
    var answered = false, answeredAt: ChatUsage?

    init(_ engine: any ChatEngine) { self.engine = engine }
}

/// Claude Code's own count of what fills the context, for its chats in the Chat view. Its engine answers the
/// `get_context_usage` request without a turn, so it is asked only while the chat is idle: once the program has started
/// or resumed the conversation, and after each turn. Until it answers, during a turn, when it does not answer in time
/// or cannot, and for Codex, the engine's total stands alone (`chatModeTotal`).
extension PickerState {
    /// Chat mode's engines, each Claude Code engine followed so that its count is asked for when its chat is idle.
    func countingContext(_ host: ChatModeHost) -> ChatModeHost {
        var counting = host
        let make = host.engine
        counting.engine = { [weak self] chat, start in
            let made = try make(chat, start)
            if chat.tool == "claude", let self {
                let counter = ContextCounter(made)
                self.contextCounters[chat.id] = counter
                self.follow(chat, counter)
            }
            return made
        }
        return counting
    }

    /// The Chat view's engine's own total and window, with nothing of what fills them.
    func chatModeTotal(_ chat: OpenChat) -> ContextReport? {
        let usage = chat.conversation?.usage
        return ContextReport.total(usage?.context ?? 0, window: usage?.window ?? chat.limit, harnessWindow: usage?.window != nil, at: Date())
    }

    /// News of a chat in the Chat view while it is idle asks Claude Code for its count. False when there is none to ask.
    func countsContext(_ chat: OpenChat) -> Bool {
        guard let counter = contextCounters[chat.id], counter.engine != nil, idleInChat(chat) else { return false }
        count(chat, counter)
        return true
    }

    private func idleInChat(_ chat: OpenChat) -> Bool { chat.conversation != nil && chat.running && !ContextPanel.busy(chat.activity) }

    /// Looks at the chat again whenever it starts, ends, or begins or ends a turn, and asks for the count each time it has
    /// become idle. It stops once the chat has left the Chat view, its program has ended, or another run took its place.
    private func follow(_ chat: OpenChat, _ counter: ContextCounter) {
        let id = chat.id
        guard contextCounters[id] === counter, counter.engine != nil, chat.conversation != nil, !chat.over else {
            if contextCounters[id] === counter { contextCounters[id] = nil }
            return
        }
        let idle = withObservationTracking { idleInChat(chat) } onChange: { [weak self, weak chat] in
            Task { @MainActor in
                guard let self else { return }
                guard let chat else {
                    if self.contextCounters[id] === counter { self.contextCounters[id] = nil }
                    return
                }
                self.follow(chat, counter)
            }
        }
        if idle, !counter.idle { count(chat, counter) }
        counter.idle = idle
    }

    /// Asks the engine, away from the main actor, and keeps the answer if the chat is still idle in the Chat view when it
    /// comes, with no turn and no tokens since it was asked: an answer from before a turn began says nothing of the
    /// turn, even once the chat is idle again. Asked again then.
    private func count(_ chat: OpenChat, _ counter: ContextCounter) {
        let usage = chat.conversation?.usage, id = chat.id, turns = chat.conversation?.turns.count
        if counter.answered, counter.answeredAt == usage, chatContext[id]?.source == .claudeCode { return }
        guard !counter.asking else { counter.again = true; return }
        guard let engine = counter.engine else { return }
        counter.asking = true
        let ask = askContext
        Task { [weak self, weak chat] in
            let answer = try? await ask(engine)
            counter.asking = false
            guard let self, let chat, self.contextCounters[id] === counter, self.idleInChat(chat) else { return }
            guard chat.conversation?.turns.count == turns, chat.conversation?.usage == usage else {
                counter.again = false
                self.count(chat, counter)
                return
            }
            if let answer, let report = ContextReport.claudeCode(answer, at: Date()) {
                counter.answered = true
                counter.answeredAt = usage
                if self.chatContext[id] != report { self.chatContext[id] = report }
            } else {
                // No answer, none in time, or nothing used: the engine's total stands alone, rather than an older count.
                counter.answered = false
                let found = self.chatModeTotal(chat)
                if self.chatContext[id] != found { self.chatContext[id] = found }
            }
            if counter.again {
                counter.again = false
                self.count(chat, counter)
            }
        }
    }
}
