import SwiftUI
import AppKit

// How a turn shows in time: once it is over and the person has moved on, its work folded into one line over the answer.
// The logic at the top draws nothing, so that the checks read it as it is.

// MARK: The work of a turn, folded

/// The work before a turn's answer, when it was more than a few steps: one line in the column, which opens to all of it.
/// The line says how long it took and how many steps, and what must not be lost with them.
struct ChatWork: Equatable, Sendable {
    /// The tool calls in it.
    var steps = 0
    /// Calls that failed and that no later call of their kind put right.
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
                    for answer in step.answers { work.count(answer.approval, inner: answer.inner) }
                }
            case .approval(_, let approval): work.count(approval, inner: true)
            default: break
            }
        }
        guard let first, work.steps > few else { return nil }
        work.failed = ChatFolds.failures(calls).count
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
        case .notice(_, let note): note.level == .info
        case .user, .question, .planned, .proposal, .compaction, .changes, .footer, .problem, .work: false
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
    /// The column lets go of its end first: what opens is read from here on, not from its last line.
    var letGo: () -> Void = {}

    var body: some View {
        let words = work.words(took: conversation.took[turn]), notes = work.notes(conversation.harness)
        Button {
            letGo()
            withAnimation(ChatMotion.snappy) { conversation.folds.flip(ChatWork.id(turn)) }
        } label: {
            ChatStepLine(symbol: "list.bullet", open: open, holds: true) {
                Text(words).monospacedDigit().lineLimit(1).layoutPriority(1)
                if work.failed > 0 {
                    Text("· \(work.failed) failed").foregroundStyle(ChatColumn.removed).fixedSize().padding(.leading, -3)
                }
                ForEach(notes, id: \.self) { Text("· " + $0).lineLimit(1).padding(.leading, -3) }
            }
        }
        .buttonStyle(.plain)
        .help(open ? "Fold the steps away" : "Show every step")
        .accessibilityLabel(([words, work.failed > 0 ? "\(work.failed) failed" : nil] + notes).compactMap { $0 }.joined(separator: ", "))
        .accessibilityValue(open ? "Expanded" : "Collapsed")
    }
}
