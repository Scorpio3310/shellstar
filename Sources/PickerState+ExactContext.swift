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
    /// The engine's tokens that the newest answer was had at, and the chat's hooks' count then. News that says the same
    /// asks nothing again, and the answer is the newest count while both stay as they were (see `newestExact`).
    var answered = false, answeredAt: ChatUsage?, hooksAt: Int?
    /// The answer is of the run before: it stands until this one has said its own.
    var kept = false
    /// The newest answer, with what the conversation was made of then, for while a turn works (see `PickerState.grown`).
    var last: Last?
    struct Last {
        var report: ContextReport
        var weight: ContextWeight
        var epoch: Int
        /// The model it was counted with, and the engine's tools and MCP servers then.
        var model: String
        var setup: Int?
    }

    init(_ engine: any ChatEngine, after last: ContextCounter? = nil) {
        self.engine = engine
        self.last = last?.last
        guard let last, last.answered else { return }
        (answered, answeredAt, hooksAt, kept) = (true, last.answeredAt, last.hooksAt, true)
    }
}

/// Claude Code's own count of what fills the context, for its chats in the Chat view. Its engine answers the
/// `get_context_usage` request without a turn, so it is asked only while the chat is idle: once the program has started
/// or resumed the conversation, and after each turn. Until it answers, during a turn, when it does not answer in time
/// or cannot, the engine's total is the count (`chatModeTotal`), with the last answer's parts beside the messages (`grown`).
extension PickerState {
    /// Chat mode's engines, each Claude Code engine followed so that its count is asked for when its chat is idle.
    func countingContext(_ host: ChatModeHost) -> ChatModeHost {
        var counting = host
        let make = host.engine
        counting.engine = { [weak self] chat, start in
            let made = try make(chat, start)
            if chat.tool == "claude", let self {
                let counter = ContextCounter(made, after: self.contextCounters[chat.id])
                self.contextCounters[chat.id] = counter
                self.follow(chat, counter)
            }
            return made
        }
        return counting
    }

    /// The Chat view's engine's own total and window, with nothing of what fills them. Codex's window is the model's, as
    /// in its terminal, with the part of it that Codex fills said apart (see `ContextReport.codexWindow`).
    func chatModeTotal(_ chat: OpenChat) -> ContextReport? {
        let usage = chat.conversation?.usage
        guard chat.tool == "codex" else {
            return ContextReport.total(usage?.context ?? 0, window: usage?.window ?? chat.limit, harnessWindow: usage?.window != nil, at: Date())
        }
        let counted = ContextReport.codexWindow(own: usage?.window, listed: listedWindow(chat) ?? chat.limit)
        var report = ContextReport.total(usage?.context ?? 0, window: counted.window, harnessWindow: counted.harness, at: Date())
        report?.usable = counted.usable
        return report
    }

    /// Claude Code's own count of a chat's context in the Chat view while it is the newest count there is: neither the
    /// engine nor the chat's hooks have counted a request since it was had, as after a compact or a resume, when the
    /// engine's last count is of a conversation that is no more. Nil once either has counted since, and without one.
    func newestExact(_ chat: OpenChat) -> ContextReport? {
        guard chat.conversation != nil, let report = chatContext[chat.id], report.source == .claudeCode,
              let counter = contextCounters[chat.id], counter.answered, counter.answeredAt == chat.conversation?.usage,
              counter.hooksAt == chat.usage?.context else { return nil }
        return report
    }

    /// The count carried across the chat's moves to its terminal and back, while it is the newest there is in the Chat
    /// view: the engine has said none, and no turn has ended since (`terminals.turned` lets it go; see `carry`).
    func terminalCount(_ chat: OpenChat) -> ContextReport? {
        guard let conversation = chat.conversation, conversation.usage == nil else { return nil }
        return carriedContext[chat.id]
    }

    /// What fills a chat's context, one count against one window, for everything that says it: the status bar, the
    /// context's popover, the strip over the composer, the chat's row and the Chat view's /status panel. In the Chat view
    /// it is Claude Code's own count while that is the newest (`newestExact`), else the engine's newest total (or the
    /// hooks'), against the window the chat's report or its harness says (`harnessWindow`), else the engine's list's. An
    /// older count of Claude Code's lends only its window: the parts it found are of a conversation that has gone on since.
    /// In the terminal, the report read from the harness's records. Nil while nothing is known.
    /// The window is never more than the engine holds the chat's model to (`engineCap`).
    func shownContext(_ chat: OpenChat) -> ContextReport? {
        uncapped(chat)?.capped(at: engineCap(chat))
    }

    /// The same count with what fills it, for the context's popover alone: nothing of this is worked out while nobody looks.
    /// Claude Code's own count, or its last one with what came since; Codex's rollout; and for every other harness, and
    /// where those have nothing, the app's estimate from the chat's text. The total alone where the app has none of it.
    func filledContext(_ chat: OpenChat) -> ContextReport? {
        guard let count = uncapped(chat) ?? hookedTotal(chat) else { return nil }
        var report = parts(of: count, in: chat) ?? count
        if let unsure = report.unsure, let base = contextBase(of: chat, unsure) { report = report.settled(base) }
        // Mistral Vibe compacts where the app told it to, as it started with this window.
        if chat.tool == "vibe", let window = report.window { report = report.compacting(at: Recipe.vibeCompacts(window), exact: true) }
        return report.capped(at: engineCap(chat))
    }
    /// What the hooks or the records of a harness other than Claude Code and Codex say in its terminal: the total alone.
    private func hookedTotal(_ chat: OpenChat) -> ContextReport? {
        guard !measures(chat), chat.conversation == nil else { return nil }
        return ContextReport.total(StatusItem.tokens(facts: chatFacts[chat.id], usage: chat.usage), window: listedWindow(chat) ?? chat.limit, at: .distantPast)
    }
    private func parts(of count: ContextReport, in chat: OpenChat) -> ContextReport? {
        guard count.source == .total else { return nil }
        guard let conversation = chat.conversation else {
            guard !measures(chat), let weight = contextWeights[chat.id], let base = contextBase(of: chat) else { return nil }
            // One count says nothing of what stays of the thinking (`ContextLedger`): no more of the newest turn's than the texts leave.
            let left = max(0, count.total - base.fixed - weight.tokens * 3 / 4)
            return count.filled(weight, base: base, thinking: min(left, ContextReport.tokens(characters: weight.thinking)))
        }
        if conversation.awaitsCount { return nil }
        if chat.tool == "claude", let grown = grown(count, in: chat, conversation) { return grown }
        if chat.tool == "codex", let read = rolloutContext[chat.id] {
            if read.total == count.total { return read }
            if let grown = read.grown(to: count, since: ContextWeight()) { return grown }
        }
        let base = contextBase(of: chat)
        return count.filled(conversation.weight(beside: base?.fixed ?? 0), base: base, thinking: base.map { conversation.thinking(beside: $0.fixed) } ?? 0)
    }
    /// What the system prompt and the tools take in a chat: as a request near its beginning said it, in this run or in one
    /// the app's record is of; else as in the newest chat of the harness with the same model, in this project first; else what
    /// the harness usually takes. Only what was sure is in the record (`ContextLedger.base`), and what is another chat's is said to be. The
    /// first count alone is not sure of it where much stands beside it: a long chat that is gone on with, a first message with a
    /// table in it, or thinking nobody has told apart. But it says what it can be at all: with a project's own tools and
    /// instructions it is more than usual, and then its own estimate is the better guess.
    func contextBase(of chat: OpenChat, _ told: ContextBase? = nil) -> ContextBase? {
        let conversation = chat.conversation, here = told ?? conversation?.contextBase
        if let here, here.sure { return here }
        let session = conversation?.session ?? chat.session, model = chat.model, most = here?.range.upperBound ?? .max
        let known = viewChatRecord().filter { $0.harness == chat.tool && $0.model == model && ($0.system ?? 0) > 0 }
        if let own = known.first(where: { $0.session == session })?.system, own <= most { return ContextBase(fixed: own, beside: 0, model: model) }
        if let near = known.first(where: { $0.folder == chat.folder })?.system, near <= most { return ContextBase(fixed: near, beside: 0, model: model, doubt: .borrowed) }
        for (fixed, doubt) in [(known.first?.system, .borrowed), (ContextBase.usual[chat.tool], here?.doubt ?? .late)] as [(Int?, ContextBase.Doubt)] {
            if let fixed, here?.range.contains(fixed) != false { return ContextBase(fixed: fixed, beside: 0, model: model, doubt: doubt) }
        }
        return here
    }
    /// Claude Code's last count under a newer total: what it said of the system prompt, the tools, the skills and the memory files
    /// stands while the turn works, without asking it again. Not after a compaction, nor with another model, other
    /// tools or other MCP servers than it was counted with.
    private func grown(_ count: ContextReport, in chat: OpenChat, _ conversation: ChatSessionController) -> ContextReport? {
        guard let counter = contextCounters[chat.id], let last = counter.last, last.epoch == conversation.contextEpoch,
              last.model == conversation.model else { return nil }
        if let had = last.setup, let has = counter.engine.flatMap(contextSetup), had != has { return nil }
        let fixed = last.report.categories.reduce(0) { $0 + ($1.kind.used && ![.messages, .toolResults].contains($1.kind) ? $1.tokens : 0) }
        return last.report.grown(to: count, since: conversation.weight - last.weight, thinking: conversation.thinking(beside: fixed))
    }

    /// The window the engine holds the chat's model to, by its list: oMLX's `max_context_window`, which its settings lower
    /// below the model's own (a model's own setting, the policy cap), and the context Ollama runs the model at. Nil while the
    /// list does not say, for a chat on another engine than the list's, and where the engine only guesses it until it loads
    /// the model, as for `CheckSetup`.
    func engineCap(_ chat: OpenChat) -> Int? {
        guard (chat.engine ?? engine).identity == engine.identity else { return nil }
        let facts = chat.conversation?.facts ?? chatFacts[chat.id]
        guard let model = StatusItem.model(launched: chat.model, facts: facts, catalog: catalog), let limit = model.limit, limit > 0,
              engine.kind == .omlx || !model.estimated || model.loaded else { return nil }
        return limit
    }

    /// The window of a chat in the Chat view whose count is not known, as `shownContext` says it once it is.
    func openWindow(_ chat: OpenChat) -> Int? {
        let window = chatContext[chat.id]?.window ?? harnessWindow(chat)?.size ?? chat.conversation?.usage?.window ?? listedWindow(chat)
        return [window, engineCap(chat)].compactMap { $0 }.filter { $0 > 0 }.min()
    }

    private func uncapped(_ chat: OpenChat) -> ContextReport? {
        guard let conversation = chat.conversation else { return chatContext[chat.id] }
        if let exact = newestExact(chat) { return exact }
        let tokens = StatusItem.tokens(facts: conversation.facts, usage: chat.usage), report = chatContext[chat.id]
        if let report, report.source != .claudeCode, report.total == tokens { return report }
        if tokens == 0, let kept = terminalCount(chat) { return kept }
        // Before any report, Claude Code's window is the one its engine or its records said, as `chatModeTotal` has it.
        let harness = harnessWindow(chat), said = chat.tool == "claude" ? conversation.usage?.window : nil
        return ContextReport.total(tokens, window: report?.window ?? harness?.size ?? said ?? listedWindow(chat),
                                   harnessWindow: report?.harnessWindow ?? harness?.said ?? false,
                                   at: report?.measuredAt ?? conversation.countedAt ?? .distantPast)
    }

    /// The chat's row says that its context is almost full by the count the status bar shows (`shownContext`).
    func markCrowded(_ chat: OpenChat) {
        let shown = shownContext(chat)
        let full = StatusItem.crowded(tokens: shown?.total ?? 0, limit: shown?.window ?? chat.limit)
        if chat.crowded != full { chat.crowded = full }
    }

    /// A Claude Code chat's estimate in its terminal, with the room Claude Code keeps for compacting: from where its own
    /// count in the Chat view last said it begins for the window, else where its rule puts it.
    func compacted(_ report: ContextReport) -> ContextReport {
        guard let window = report.window else { return report }
        if let point = compactPoints[window] { return point > 0 ? report.compacting(at: point, exact: true) : report }
        return ContextReport.claudeCompaction(window: window).map { report.compacting(at: $0, exact: false) } ?? report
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
    /// Its last answer stands under a chat whose program has ended, as the bar does.
    private func follow(_ chat: OpenChat, _ counter: ContextCounter) {
        let id = chat.id
        guard contextCounters[id] === counter, chat.conversation != nil else {
            if contextCounters[id] === counter { contextCounters[id] = nil }
            return
        }
        guard counter.engine != nil, !chat.over else { return }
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
        let usage = chat.conversation?.usage, hooks = chat.usage?.context, id = chat.id, turns = chat.conversation?.turns.count
        if counter.answered, !counter.kept, counter.answeredAt == usage, counter.hooksAt == hooks, chatContext[id]?.source == .claudeCode { return }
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
                if let conversation = chat.conversation {
                    counter.last = .init(report: report, weight: conversation.weight, epoch: conversation.contextEpoch, model: conversation.model,
                                         setup: self.contextSetup(engine))
                }
                (counter.answered, counter.kept) = (true, false)
                (counter.answeredAt, counter.hooksAt) = (usage, hooks)
                if self.chatContext[id] != report { self.chatContext[id] = report }
                // Where it compacts, for the estimates of the chats in their terminal with the same window.
                if answer.window > 0, let point = answer.raw["isAutoCompactEnabled"]?.bool == false ? 0 : report.compactsAt {
                    self.compactPoints[answer.window] = point
                }
            } else {
                // No answer, none in time, or nothing used: the engine's total stands alone, rather than an older count.
                (counter.answered, counter.kept) = (false, false)
                let found = self.chatModeTotal(chat)
                if self.chatContext[id] != found { self.chatContext[id] = found }
            }
            self.markCrowded(chat)
            if counter.again {
                counter.again = false
                self.count(chat, counter)
            }
        }
    }
}
