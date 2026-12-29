import SwiftUI
import AppKit

// How a turn shows in time: how long each step takes, what goes on now, and once the turn is over and the person has moved
// on, its work folded into one line over the answer.

// MARK: How long a step takes

/// When each tool call began, how long it took and when it last printed, and since when a card asks, in this app's runs.
/// What shows a time reads it once a second (`TimelineView`), so nothing here is observed but `long`.
@MainActor @Observable
final class ChatStepClock {
    /// The time of a step that has run this long is said.
    static let patience: TimeInterval = 5
    @ObservationIgnored var began: [String: Date] = [:]
    @ObservationIgnored var took: [String: TimeInterval] = [:]
    @ObservationIgnored var printed: [String: Date] = [:]
    @ObservationIgnored var asked: [String: Date] = [:]
    /// The harness runs the calls of a message one after the other, as Claude Code does: one that comes after a call the person is asked
    /// about hasn't begun while they think, though it counts as running.
    @ObservationIgnored var inOrder = false
    /// The turn's calls in the order they were written, each with the agent it is of, and the ones each open question holds up.
    @ObservationIgnored private var written: [(id: String, agent: String?)] = []
    @ObservationIgnored private var behind: [String: [String]] = [:]

    func take(_ event: ChatEvent, at now: Date = Date()) { take(event, of: nil, at: now) }
    private func take(_ event: ChatEvent, of agent: String?, at now: Date) {
        switch event {
        case .child(let agent, let inner): take(inner, of: agent, at: now)
        case .turnStarted: (written, behind) = ([], [:])
        case .toolStarted(let id, _, _, _): if inOrder, !written.contains(where: { $0.id == id }) { written.append((id, agent)) }
        case .toolUpdated(let id, let update):
            // A call's time counts from when it runs, not from when it was written or while it waits to be allowed.
            if update.status == .running { begins(id, at: now) }
            if update.status == .pending { began[id] = nil }
        case .toolOutputDelta(let id, _):
            begins(id, at: now)
            printed[id] = now
        case .toolFinished(let id, _, _): if let since = began[id], took[id] == nil { took[id] = now.timeIntervalSince(since) }
        case .question(let id, _): if asked[id] == nil { asked[id] = now }
        case .approval(let id, let approval):
            if asked[id] == nil { asked[id] = now }
            if inOrder, approval.pending, behind[id] == nil, let place = written.firstIndex(where: { $0.id == approval.tool }) {
                let held = written[(place + 1)...].filter { $0.agent == written[place].agent && began[$0.id] != nil && took[$0.id] == nil && printed[$0.id] == nil }.map(\.id)
                for call in held { began[call] = nil }
                behind[id] = held
            }
        case .approvalResolved(let id, _): for call in behind.removeValue(forKey: id) ?? [] { begins(call, at: now) }
        default: break
        }
    }

    private func begins(_ id: String, at now: Date) {
        guard began[id] == nil, took[id] == nil, !behind.values.contains(where: { $0.contains(id) }) else { return }
        began[id] = now
    }

    /// How long a command that has printed has been quiet, once that is a minute.
    func quiet(_ id: String, at now: Date) -> String? {
        printed[id].map { now.timeIntervalSince($0) }.flatMap { $0 >= 60 ? "nothing printed for " + ChatProgress.clock($0) : nil }
    }
    /// The time on a call's line: while it runs, once that is worth saying, with how long a command that has printed has
    /// been quiet; and afterwards, when it was long.
    func words(_ id: String, running: Bool, at now: Date) -> String? {
        guard running else { return took[id].flatMap { $0 >= 10 ? ChatTimes.length($0) : nil } }
        guard let since = began[id], now.timeIntervalSince(since) >= Self.patience else { return nil }
        return ChatProgress.clock(now.timeIntervalSince(since)) + (quiet(id, at: now).map { " · " + $0 } ?? "")
    }
}

// MARK: The work of a turn, folded

/// The work before a turn's answer, when it was more than a few steps: one line in the column, which opens to all of it.
/// The line says how long it took and how many steps, and what must not be lost with them.
struct ChatWork: Equatable, Sendable {
    /// The tool calls in it.
    var steps = 0
    /// Calls that failed, as the rows under the line count them, where one of them stands. None where a later call of its kind put each
    /// right, and never a to-do list that was not taken: that is said quietly.
    var failed = 0
    /// Calls the person or the mode refused, a subagent's too.
    var denied = 0
    /// Answers that go on being given: for the chat, and for good.
    var forChat = 0
    var always = 0

    /// How a turn's work shows in the column.
    enum Shown: Equatable, Sendable {
        /// As it is, without a line: the turn runs, or ended before the person's eyes.
        case whole
        case folded
        /// Every row under its line.
        case opened
    }

    /// As many steps as this stay as they are: a short turn is read in one look.
    static let few = 3

    static func id(_ turn: String) -> String { "work:" + turn }

    /// A turn's blocks with its work folded, and with every row under the line. Nil for a turn with a few steps.
    static func folded(_ own: [ChatBlock.Placed]) -> (folded: [ChatBlock.Placed], opened: [ChatBlock.Placed])? {
        guard let turn = own.first?.turn else { return nil }
        let blocks = own.map(\.block), end = answer(blocks)
        var work = ChatWork(), calls: [ChatItem] = [], first: Int?, left: [ChatBlock] = []
        for (index, block) in blocks.enumerated() {
            guard index < end, folds(block) else { left.append(block); continue }
            if first == nil { first = left.count }
            switch block {
            case .tools(let items):
                calls += items
                for step in ChatSteps.of(items) {
                    work.steps += 1
                    if step.call.denied { work.denied += 1 }
                    if step.call.status == .failed, !step.call.denied, !ChatToolWords.missed(step.call) { work.failed += 1 }
                    for answer in step.answers { work.count(answer.approval, inner: answer.inner) }
                }
            case .approval(_, let approval): work.count(approval, inner: true)
            default: break
            }
        }
        guard let first, work.steps > few else { return nil }
        if ChatFolds.failures(calls.filter { if case .tool(let call) = $0.content { !ChatToolWords.missed(call) } else { true } }).isEmpty { work.failed = 0 }
        let line = ChatBlock.work(turn: turn, work)
        left.insert(line, at: first)
        var all = blocks
        all.insert(line, at: blocks.firstIndex(where: folds) ?? 0)
        func placed(_ blocks: [ChatBlock], headed: Bool) -> [ChatBlock.Placed] {
            ChatRhythm.placed(blocks, turn: turn).map { entry in
                var entry = entry
                if case .footer = entry.block { entry.headed = headed }
                return entry
            }
        }
        return (placed(left, headed: true), placed(all, headed: true))
    }

    /// Where the answer begins: the turn's last words, with the few steps that may come after them, as a list that is
    /// ticked off. A turn that went on working after its last words has none.
    private static func answer(_ blocks: [ChatBlock]) -> Int {
        guard let words = blocks.lastIndex(where: { if case .text = $0 { true } else { false } }) else { return blocks.count }
        let after = blocks[words...].reduce(0) { count, block in if case .tools(let items) = block { count + ChatSteps.of(items).count } else { count } }
        return after <= few ? words : blocks.count
    }

    /// What is work. What the person said or answered stays in view, and so does what stands at the turn's end, what went
    /// wrong and what the model no longer has.
    private static func folds(_ block: ChatBlock) -> Bool {
        switch block {
        case .text, .thinking, .tools, .plan: true
        case .approval(_, let approval): !approval.pending && approval.plan == nil
        case .notice(_, let note): note.level == .info && !note.lasts
        case .user, .question, .planned, .proposal, .compaction, .changes, .check, .footer, .problem, .work: false
        }
    }

    private mutating func count(_ approval: ChatApproval, inner: Bool) {
        switch approval.resolution {
        case .chosen(.session): forChat += 1
        case .chosen(.always): always += 1
        // The call's own word says that it was denied; one inside a subagent has none.
        case .chosen(.deny) where inner: denied += 1
        default: break
        }
    }

    /// "Worked for 12 min 4 s · 18 steps", or "18 steps" where the time is not known, as for a turn from the records.
    func words(took: TimeInterval?) -> String {
        let steps = steps == 1 ? "1 step" : "\(steps) steps"
        return took.map { "Worked for \(ChatTimes.length($0)) · \(steps)" } ?? steps
    }
    /// What must not be lost with the steps: "1 failed", "2 denied", "1 always allowed".
    func notes(_ harness: String) -> [String] {
        // An answer for this chat is one for good where the app doesn't know that it ends (`ChatApprovalWords.mark`).
        let ends = ChatApprovalWords.own(harness), good = always + (ends ? 0 : forChat)
        return [denied > 0 ? "\(denied) denied" : nil, ends && forChat > 0 ? "\(forChat) allowed for this chat" : nil,
                good > 0 ? "\(good) always allowed" : nil].compactMap { $0 }
    }
}

/// The line a turn's work folds into.
struct ChatWorkLine: View {
    let conversation: ChatSessionController
    let turn: String
    let work: ChatWork
    /// Every row stands under it.
    let open: Bool
    @Environment(\.chatScroll) private var scroll

    var body: some View {
        let words = work.words(took: conversation.took[turn]), notes = work.notes(conversation.harness)
        Button {
            scroll.fold(opens: !open) { conversation.folds.flip(ChatWork.id(turn)) }
        } label: {
            ChatStepLine(symbol: "list.bullet", open: open, holds: true) {
                Text(words).monospacedDigit().lineLimit(1).layoutPriority(1)
                if work.failed > 0 {
                    Text("· \(work.failed) failed").foregroundStyle(ChatColumn.removed).fixedSize().padding(.leading, -4)
                }
                ForEach(notes, id: \.self) { Text("· " + $0).lineLimit(1).padding(.leading, -4) }
            }
        }
        .buttonStyle(.plain)
        .help(open ? "Fold the steps away" : "Show every step")
        .accessibilityLabel(([words, work.failed > 0 ? "\(work.failed) failed" : nil] + notes).compactMap { $0 }.joined(separator: ", "))
        .accessibilityValue(open ? "Expanded" : "Collapsed")
    }
}

// MARK: What it does now

extension ChatProgress {
    /// What the tool calls that run now do, said by what they are: "Running a command", "Editing cart.ts", "Waiting for
    /// its agents", whose number is in their frame. Nil while none runs, and for a tool of no kind the column knows.
    /// `folder`: the chat's.
    static func step(_ turn: ChatTurn?, folder: String? = nil) -> String? {
        let running = (turn?.items.suffix(24) ?? []).compactMap { item -> ChatToolCall? in
            guard item.parent == nil, case .tool(let call) = item.content, call.status == .running else { return nil }
            return call
        }
        guard let last = running.last else { return nil }
        let agents = running.count(where: ChatToolWords.delegated)
        if agents > 0 { return ChatAgentWords.waiting(ChatCrew(working: agents)) }
        // A step in the browser in its own words: "Clicking Add Notebook to Cart".
        if !ChatMCPTool.steps(last, folder: folder).isEmpty, let words = ChatMCPTool.words(last, folder: folder) {
            return ChatMarks.shown(TerminalText.plain(words.title.isEmpty ? words.verb : words.verb + " " + words.title, limit: 70))
        }
        // Another server's tool, whatever kind its harness gives it.
        guard ChatMCPTool.parts(last.name) == nil else { return nil }
        switch last.kind {
        case .execute: return "Running a command"
        case .read: return "Reading a file"
        case .search: return "Searching the project"
        case .fetch: return ChatToolWords.searches.contains(last.name) ? "Searching the web" : "Fetching a page"
        case .edit:
            let path = last.diffs.first?.path ?? last.title
            return path.contains("/") ? "Editing " + ChatMarks.shown((path as NSString).lastPathComponent) : "Editing a file"
        case .other: return nil
        }
    }
}

extension ChatPhaseLine {
    /// What goes on, and one time: "Writing" and "0:41", "Reading your message" and "about 40 s left". While the prompt is read that is
    /// the time left, once it can be told, and otherwise how long the turn has taken. Beside a call's own words it is the call's own, once
    /// that is worth saying (`ran`): the turn's would count what went before it, and how long the person took to allow it.
    static func said(_ phase: ChatTurnPhase, turn: ChatTurn?, left: TimeInterval?, elapsed: TimeInterval?, ran: ((String) -> TimeInterval?)? = nil, thought: ChatThinking? = nil, folder: String = "") -> (now: ChatNow, time: String?) {
        var now = ChatNow(symbol: "ellipsis", words: phase.words), time = elapsed.map(ChatProgress.clock)
        switch phase {
        case .loading(let left):
            now.symbol = "memorychip"
            if let left, left >= 1 { time = nil }
        case .queued: now.symbol = "hourglass"
        case .reading:
            // After the first tool call it reads what the tools gave back, not the person's message.
            let called = turn?.items.contains { if case .tool = $0.content { $0.parent == nil } else { false } } == true
            now = ChatNow(symbol: "ellipsis.bubble", words: called ? "Reading the results" : "Reading your message")
            if let left { time = ChatReadingEnd.words(left) }
        case .thinking: now = ChatNow(symbol: "brain", words: ChatNow.heading(thought) ?? phase.words)
        case .writing: now.symbol = "text.cursor"
        case .other(let doing):
            if let step = ChatNow.of(turn, folder: folder) {
                now = step
                if let ran, let id = step.call, turn?.items.contains(where: { if $0.id == id, case .tool(let call) = $0.content { call.status == .running } else { false } }) == true {
                    time = ran(id).flatMap { $0 >= ChatStepClock.patience ? ChatProgress.clock($0) : nil }
                }
            } else if doing.contains("agent") { now.symbol = "person.2" }
            else if doing == "Working", let heading = ChatNow.heading(thought) { now = ChatNow(symbol: "brain", words: heading) }
        }
        return (now, time)
    }
    /// From the press of Stop until the turn's end: "Stopping", and how long the turn had taken by then.
    static func stopping(at halted: Date, began: Date?) -> (now: ChatNow, time: String?) {
        (ChatNow(symbol: "stop.circle", words: "Stopping"), began.map { ChatProgress.clock(halted.timeIntervalSince($0)) })
    }
    /// The same in one: "Writing · 0:41".
    static func words(_ phase: ChatTurnPhase, turn: ChatTurn?, left: TimeInterval?, elapsed: TimeInterval?, ran: ((String) -> TimeInterval?)? = nil, thought: ChatThinking? = nil, folder: String = "") -> String {
        let said = said(phase, turn: turn, left: left, elapsed: elapsed, ran: ran, thought: thought, folder: folder)
        return [said.now.text, said.time].compactMap { $0 }.joined(separator: " · ")
    }
}

/// What the model thinks or thought, or a summary of it, under its line: quiet, behind a bar that goes down from the
/// line's mark.
struct ChatThoughtText: View {
    let thinking: ChatThinking
    @Environment(\.chatType) private var type

    var body: some View {
        let summary = thinking.summary.flatMap { $0.isEmpty ? nil : $0 }
        ChatMarkdownView(text: summary ?? thinking.text, streaming: thinking.streaming, secondary: true, size: type.step)
            .padding(.leading, ChatStep.indent)
            .overlay(alignment: .leading) { Capsule().fill(ChatColumn.bar).frame(width: 2).padding(.leading, ChatStep.mark / 2 - 1) }
            .padding(.top, 2).padding(.bottom, 8)
    }
}

/// How long a card has waited for the person, once that is more than a minute: "asked 4 min ago".
struct ChatAskedAgo: View {
    let since: Date
    @Environment(\.chatType) private var type

    var body: some View {
        TimelineView(.periodic(from: since, by: 30)) { context in
            if let words = Self.words(context.date.timeIntervalSince(since)) {
                Text(words).font(type.metaFont).foregroundStyle(ChatInk.secondary).monospacedDigit().fixedSize()
            }
        }
    }

    static func words(_ waited: TimeInterval) -> String? {
        guard waited >= 60 else { return nil }
        let minutes = Int(waited / 60)
        return minutes < 60 ? "asked \(minutes) min ago" : "asked \(minutes / 60) h ago"
    }
}

// MARK: Coming back

/// What waits at the column's end for someone who is not there: a card that asks, or how the turn that ended meanwhile
/// went. The button to the latest says it.
enum ChatBelow: Equatable, Sendable {
    /// Nothing they don't know of.
    case plain
    case waiting, done, stopped, failed

    /// `seen`: the turn whose end the person has had in view, once it was over.
    static func of(_ last: ChatTurn?, running: Bool, asks: Bool, seen: String?) -> ChatBelow {
        if asks { return .waiting }
        guard let last, !running, last.id != seen else { return .plain }
        return switch last.stop {
        case nil: .plain
        case .endTurn: .done
        case .cancelled, .maxTokens: .stopped
        case .refusal, .error: .failed
        }
    }

    @MainActor static func of(_ conversation: ChatSessionController) -> ChatBelow {
        of(conversation.turns.last, running: conversation.transcript.openTurn != nil, asks: [.waitingApproval, .waitingQuestion].contains(conversation.status),
           seen: conversation.knownEnd)
    }

    /// The block that a chat opens at: the person's message that its last turn answers, the last of them if they said more in
    /// it. Nil where the end is what one looks for: a turn that was stopped or went wrong, or that said nothing.
    static func start(_ placed: [ChatBlock.Placed], of last: ChatTurn?) -> String? {
        guard let last, last.stop == .endTurn, placed.last?.turn == last.id else { return nil }
        let own = placed.reversed().prefix { $0.turn == last.id }
        guard let words = own.firstIndex(where: { if case .text = $0.block { true } else { false } }) else { return nil }
        return own[words...].first { if case .user = $0.block { true } else { false } }?.id
    }

    var words: String? {
        switch self {
        case .plain: nil
        case .waiting: "Waiting for You"
        case .done: "Done"
        case .stopped: "Stopped"
        case .failed: "Failed"
        }
    }
    var symbol: String {
        switch self {
        case .plain: "arrow.down"
        case .waiting: "bell.fill"
        case .done: "checkmark.circle.fill"
        case .stopped: "stop.circle"
        case .failed: "xmark.octagon.fill"
        }
    }
    var ink: Color {
        switch self {
        case .waiting: ChatInk.warning
        case .failed: ChatInk.critical
        case .done: ChatColumn.added
        case .plain, .stopped: ChatInk.secondary
        }
    }
}
