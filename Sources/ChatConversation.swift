import Foundation
import Observation
import AppKit

// What the Chat view makes of a conversation before it draws it: the blocks in the reading column, which of them are
// open, what each tool call's line says, and what the composer and the cards send. Nothing here draws, so the checks
// read it as it is.

/// One thing in the reading column. The model's tool calls that come one after another make one group, each with what the
/// model thought before it and how the person answered it (see `ChatSteps`).
enum ChatBlock: Identifiable, Equatable {
    case user(ChatItem, ChatUserMessage)
    case text(ChatItem, ChatText)
    case thinking(ChatItem, ChatThinking)
    case tools([ChatItem])
    case approval(ChatItem, ChatApproval)
    case question(ChatItem, ChatQuestion)
    case plan(ChatItem, [ChatTodo])
    case notice(ChatItem, ChatNote)
    case compaction(ChatItem, ChatCompaction)
    /// What a finished turn changed, file by file.
    case changes(turn: String, [DiffModel])
    /// The project's check of a turn that has no card with its changes.
    case check(turn: String)
    /// A plan the model put to the person that has no card of its own: Claude Code's ExitPlanMode as its records
    /// have it, with the call, whose end says how it was answered.
    case proposal(ChatItem, plan: String, ChatToolCall)
    /// A plan the model wrote as an item of its own, which asks nothing: Codex's in plan mode (see `ChatText.planID`).
    case planned(ChatItem, ChatText)
    /// The end of a finished turn that said something: its words, to be copied whole, and when it ended.
    case footer(turn: String, words: String)
    /// What went wrong at the end of a turn: an error, a reply cut at its longest, a refusal. With the program's end,
    /// the turn is `ChatProblemCard.program` (see `ending`).
    case problem(turn: String, ChatProblem)
    /// The line that the work of a turn folds into, once the person has moved on (see `ChatWork`).
    case work(turn: String, ChatWork)

    var id: String {
        switch self {
        case .user(let item, _), .text(let item, _), .thinking(let item, _), .approval(let item, _), .question(let item, _),
             .plan(let item, _), .notice(let item, _), .compaction(let item, _), .proposal(let item, _, _),
             .planned(let item, _): item.id
        case .tools(let items): "tools:" + (items.first?.id ?? "")
        case .changes(let turn, _): "changes:" + turn
        case .check(let turn): "check:" + turn
        case .footer(let turn, _): "footer:" + turn
        case .problem(let turn, _): "problem:" + turn
        case .work(let turn, _): ChatWork.id(turn)
        }
    }

    /// A block and the turn it is in.
    struct Placed: Identifiable, Equatable {
        var block: ChatBlock
        var turn: String
        /// The room over it (see `ChatRhythm`).
        var above: CGFloat = 0
        /// The turn's time is said over its answer already, by the line of its work.
        var headed = false
        var id: String { block.id }
    }

    /// The conversation's turns as blocks. What a subagent does stays inside the call that started it, but for what it
    /// asks the person, and words that are only white space are left out.
    static func of(_ turns: [ChatTurn]) -> [ChatBlock] { placed(turns).map(\.block) }

    /// The blocks, each with its turn. With a folder, a turn's changes card leaves out the harness's own files
    /// (`ChatChanges.of(_:in:)`) and the parts the person took back (`reverted`); a file outside the project stays.
    /// `undoable` are the turns that can be undone, which have the card whatever their harness said of them, and `checked`
    /// the ones that the project's check ran after. `emptied`: all that these changed was taken back in Review, by the pictures.
    /// `kept` has the blocks of the turns before the one that runs: the column asks at every word that comes, and only a turn that
    /// is not as it was is gone through again. `work` says how the work of a turn that is over shows.
    static func placed(_ turns: [ChatTurn], folder: String? = nil, reverted: Set<String> = [], undoable: Set<String> = [], checked: Set<String> = [], emptied: Set<String> = [],
                       kept: Kept? = nil, work: (String) -> ChatWork.Shown = { _ in .whole }) -> [Placed] {
        kept?.match(folder, reverted, undoable, checked, emptied, turns)
        var placed: [Placed] = []
        // The parts of the changes so far, counted only once something was taken back (see `ChatRevert.keyed`).
        var parts: [String: Int] = [:]
        /// A turn's first block stands from the end of the turn before it.
        func add(_ own: [Placed]) {
            let first = placed.count, before = placed.last.map { ChatRhythm.part($0.block) }
            placed += own
            if placed.count > first { placed[first].above = ChatRhythm.gap(before, ChatRhythm.part(placed[first].block)) }
        }
        for turn in turns {
            // A turn that has not changed shares its items' storage with the one kept, and is told from it at once.
            if let known = kept?.turns[turn.id], known.turn == turn {
                add(known.shown(work(turn.id)))
                parts = known.parts
                continue
            }
            var blocks: [ChatBlock] = []
            of(turn, folder: folder, reverted: reverted, undoable: undoable.contains(turn.id), emptied: emptied.contains(turn.id), checked: checked.contains(turn.id), parts: &parts, into: &blocks)
            let own = ChatRhythm.placed(blocks, turn: turn.id)
            kept?.made += 1
            // The turn that runs is another one at every word, and its work stays as it is.
            if turn.open, turn.id == turns.last?.id { add(own); continue }
            let made = Kept.Made(turn: turn, placed: own, parts: parts)
            kept?.turns[turn.id] = made
            add(made.shown(work(turn.id)))
        }
        return placed
    }
    /// The blocks of a conversation's finished turns, as `placed` last made them.
    final class Kept {
        /// A turn's blocks, and the same with its work folded, made when that is first asked for.
        fileprivate final class Made {
            let turn: ChatTurn
            let placed: [Placed]
            /// The parts of the changes up to its end.
            let parts: [String: Int]
            private lazy var work = ChatWork.folded(placed)

            init(turn: ChatTurn, placed: [Placed], parts: [String: Int]) {
                self.turn = turn
                self.placed = placed
                self.parts = parts
            }
            func shown(_ shown: ChatWork.Shown) -> [Placed] {
                switch shown {
                case .whole: placed
                case .folded: work?.folded ?? placed
                case .opened: work?.opened ?? placed
                }
            }
        }
        fileprivate var turns: [String: Made] = [:]
        private var folder: String?, reverted: Set<String> = [], undoable: Set<String> = [], checked: Set<String> = [], emptied: Set<String> = []
        /// How many times a turn was gone through, for the checks.
        fileprivate(set) var made = 0

        /// Drops what was made for another folder, with other parts taken back, or of turns that are gone, and of a turn
        /// that can be undone since, or no longer, or has its check: that is known only a moment after its end.
        fileprivate func match(_ folder: String?, _ reverted: Set<String>, _ undoable: Set<String>, _ checked: Set<String>, _ emptied: Set<String>, _ now: [ChatTurn]) {
            for id in undoable.symmetricDifference(self.undoable).union(checked.symmetricDifference(self.checked)).union(emptied.symmetricDifference(self.emptied)) { turns[id] = nil }
            self.emptied = emptied
            self.undoable = undoable
            self.checked = checked
            if folder != self.folder || reverted != self.reverted {
                turns = [:]
                self.folder = folder
                self.reverted = reverted
            } else if turns.count > now.count {
                let ids = Set(now.map(\.id))
                turns = turns.filter { ids.contains($0.key) }
            }
        }
    }

    /// Claude Code's call that puts a plan to the person, whose input holds the plan.
    static let proposing = "ExitPlanMode"

    private static func of(_ turn: ChatTurn, folder: String?, reverted: Set<String>, undoable: Bool, emptied: Bool, checked: Bool,
                           parts: inout [String: Int], into blocks: inout [ChatBlock]) {
        // What is thought before a call goes with it, once there is one; the calls stay one group.
        var group: [ChatItem] = [], thoughts: [ChatItem] = [], plan: ChatBlock?, asks: [ChatBlock] = [], warns: [ChatBlock] = []
        func close() {
            if !group.isEmpty { blocks.append(.tools(group)) }
            blocks += warns
            if let plan { blocks.append(plan) }
            blocks += asks
            (group, plan, asks, warns) = ([], nil, [], [])
        }
        func flush() {
            close()
            for item in thoughts { if case .thinking(let thinking) = item.content { blocks.append(.thinking(item, thinking)) } }
            thoughts = []
        }
        // A plan's call that has its card is shown by the card alone.
        let carded = Set(turn.items.compactMap { item -> String? in
            guard case .approval(let approval) = item.content, approval.plan != nil else { return nil }
            return approval.tool
        })
        // An answered approval is a word on its call's line, and goes with it. A subagent's goes with the agent.
        let calls = Set(turn.items.lazy.filter { $0.parent == nil && $0.isTool }.map(\.id))
        var answers: [String: [ChatItem]] = [:], told: Set<String> = [], inner: [String: [ChatItem]] = [:]
        // What an agent did goes with its call, whose line says its newest step and how many there were.
        for item in turn.items where item.isTool { if let agent = item.parent, calls.contains(agent) { inner[agent, default: []].append(item) } }
        for item in turn.items {
            guard case .approval(let approval) = item.content, !approval.pending, approval.plan == nil,
                  let call = item.parent ?? approval.tool, calls.contains(call), !carded.contains(call) else { continue }
            answers[call, default: []].append(item)
            told.insert(item.id)
        }
        // A call whose card shows all of it has no line while it waits: the card says it.
        for item in turn.items where item.parent == nil {
            guard case .approval(let approval) = item.content, approval.pending, approval.plan == nil, let tool = approval.tool, calls.contains(tool),
                  case .tool(let call)? = turn.items.last(where: { $0.id == tool })?.content, ChatApprovalWords.shows(call, of: approval) else { continue }
            told.insert(tool)
        }
        // What the person committed or merged came after the turn, so it stands under the turn's card.
        var steps: [ChatBlock] = []
        for item in turn.items where !told.contains(item.id) {
            if item.parent != nil {
                // A subagent's approval or question is the person's to answer, in the column: its card names the agent. It
                // stands under all the agents that were started together, also under one that was started since.
                switch item.content {
                case .approval(let approval): asks.append(.approval(item, approval))
                case .question(let question): asks.append(.question(item, question))
                default: break
                }
                continue
            }
            if case .tool(let call) = item.content {
                if carded.contains(item.id) || ChatToolWords.asides.contains(call.name) { continue }
                if call.name == proposing, let plan = (call.arguments?["plan"] as? String), !plan.isEmpty {
                    flush(); blocks.append(.proposal(item, plan: plan, call)); continue
                }
                group += thoughts
                thoughts = []
                group.append(item)
                group += inner[item.id] ?? []
                group += answers[item.id] ?? []
                continue
            }
            switch item.content {
            case .user(let message):
                flush(); blocks.append(.user(item, message))
            case .assistant(let text):
                // Nor is white space that still comes: many models write a line break before each call.
                guard text.text.contains(where: { !$0.isWhitespace }) else { continue }
                // What was thought after the last call and before the words is the end of that work.
                if !group.isEmpty { (group, thoughts) = (group + thoughts, []) }
                flush(); blocks.append(ChatText.isPlan(item.id) ? .planned(item, text) : .text(item, text))
            case .thinking(let thinking):
                guard thinking.streaming || !thinking.text.isEmpty || !(thinking.summary ?? "").isEmpty else { continue }
                thoughts.append(item)
            case .approval(let approval):
                // One that waits comes after the call it is about, or was about no call the column has.
                flush(); blocks.append(.approval(item, approval))
            case .question(let question):
                flush(); blocks.append(.question(item, question))
            case .plan(let todos):
                guard !todos.isEmpty else { continue }
                // A plan that changes is shown once, where it is now: after the steps it was changed among, which stay one group.
                blocks.removeAll { if case .plan(let old, _) = $0 { old.id == item.id } else { false } }
                if group.isEmpty { blocks.append(.plan(item, todos)) } else { plan = .plan(item, todos) }
            case .notice(let note) where note.lasts: steps.append(.notice(item, note))
            // What the harness only tells in the middle of the work goes with the steps. A warning has its row under them, and the steps
            // stay one group.
            case .notice(let note) where !group.isEmpty: if note.tells { group.append(item) } else { warns.append(.notice(item, note)) }
            case .notice(let note):
                flush(); blocks.append(.notice(item, note))
            case .compaction(let compaction):
                flush(); blocks.append(.compaction(item, compaction))
            case .tool:
                break
            }
        }
        flush()
        let files = folder.map { ChatChanges.of(turn, in: $0) } ?? ChatChanges.of(turn)
        // A file taken back in Review is no longer what the turn changed; a card left with none goes.
        // The same change made again in a later turn is another one, and stays.
        let left = ChatRevert.remaining(files, reverted: reverted, seen: &parts)
        if turn.stop != nil, !emptied, undoable || !left.isEmpty {
            blocks.append(.changes(turn: turn.id, left))
        } else if turn.stop != nil, checked {
            blocks.append(.check(turn: turn.id))
        }
        blocks += steps
        // A turn the person stopped says so under what it got to, said or not (see `ChatReplyFooter`).
        if turn.stop != nil, let words = ChatCopy.reply(turn) ?? (turn.stop == .cancelled ? "" : nil) {
            blocks.append(.footer(turn: turn.id, words: words))
        }
        problem(of: turn, after: &blocks)
    }
}

/// The steps of a group (`ChatBlock.tools`): each call with what goes with it.
enum ChatSteps {
    struct Step: Identifiable, Equatable {
        var item: ChatItem
        var call: ChatToolCall
        /// What the model thought since the step before it.
        var thoughts: [ChatItem] = []
        /// The calls of the subagent it started.
        var inner: [ChatToolCall] = []
        /// How the person answered it when it asked, and what a subagent it started asked.
        var answers: [Answer] = []
        /// What the harness said since the step before it, that needs nothing of the person (`ChatNote.tells`).
        var notes: [ChatItem] = []
        var id: String { item.id }
    }
    struct Answer: Equatable {
        var id: String
        var approval: ChatApproval
        /// A subagent's, for a call inside it.
        var inner = false
    }

    static func of(_ group: [ChatItem]) -> [Step] {
        var steps: [Step] = [], thoughts: [ChatItem] = [], notes: [ChatItem] = []
        for item in group {
            switch item.content {
            case .thinking: thoughts.append(item)
            case .notice: notes.append(item)
            case .tool(let call) where item.parent == nil || steps.isEmpty:
                steps.append(Step(item: item, call: call, thoughts: thoughts, notes: notes))
                (thoughts, notes) = ([], [])
            case .tool(let call): steps[steps.count - 1].inner.append(call)
            case .approval(let approval) where !steps.isEmpty:
                steps[steps.count - 1].answers.append(Answer(id: item.id, approval: approval, inner: item.parent != nil))
            default: break
            }
        }
        return steps
    }

    /// What was thought after the group's last step.
    static func after(_ group: [ChatItem]) -> [ChatItem] { rest(group).filter { if case .thinking = $0.content { true } else { false } } }
    /// What the harness said after it.
    static func notes(_ group: [ChatItem]) -> [ChatItem] { rest(group).filter { if case .notice = $0.content { true } else { false } } }
    private static func rest(_ group: [ChatItem]) -> ArraySlice<ChatItem> {
        let last = group.lastIndex { switch $0.content { case .thinking, .notice: false; default: true } }
        return group[(last.map { $0 + 1 } ?? group.count)...]
    }

    /// A thought shorter than this has no line of its own among the steps: it is in the step after it, opened.
    static let brief: TimeInterval = 5
    /// Whether a thought is that short. One that comes in or was opened is not hidden, nor one whose time nobody knows, nor
    /// a summary, which is written to be read.
    static func tucks(_ thinking: ChatThinking, seconds: TimeInterval?, opened: Bool) -> Bool {
        !thinking.streaming && !opened && !ChatFolds.opensThinking(thinking) && (seconds.map { $0 < brief } ?? false)
    }
}

private extension ChatItem {
    var isTool: Bool { if case .tool = content { true } else { false } }
}

extension ChatText {
    /// The id of words that are a plan the model put forward as an item of its own, rather than a reply: Codex's plan
    /// items in plan mode. The column shows them as a plan.
    static func planID(_ id: String) -> String { planPrefix + id }
    static func isPlan(_ id: String) -> Bool { id.hasPrefix(planPrefix) }
    private static let planPrefix = "plan-item:"
}

/// What the column's Copy buttons put on the pasteboard: Markdown, as the model wrote it and the person typed it.
enum ChatCopy {
    /// What the model said in a turn, its words one after another. Nil when it said nothing.
    static func reply(_ turn: ChatTurn) -> String? {
        let words = turn.items.compactMap { item -> String? in
            guard item.parent == nil, case .assistant(let text) = item.content else { return nil }
            let trimmed = text.text.trimmingCharacters(in: .whitespacesAndNewlines)
            return trimmed.isEmpty ? nil : trimmed
        }
        return words.isEmpty ? nil : words.joined(separator: "\n\n")
    }

    /// The whole conversation as Markdown: the person's messages as quotes under "You", each reply after them.
    static func conversation(_ turns: [ChatTurn]) -> String {
        var parts: [String] = []
        for turn in turns {
            for item in turn.items where item.parent == nil {
                switch item.content {
                case .user(let message) where !ChatMidway.plain(message.text).isEmpty:
                    parts.append("**You:**\n\n" + ChatMidway.plain(message.text).split(separator: "\n", omittingEmptySubsequences: false).map { "> " + $0 }.joined(separator: "\n"))
                case .assistant(let text) where !text.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty:
                    parts.append(text.text.trimmingCharacters(in: .whitespacesAndNewlines))
                default:
                    break
                }
            }
        }
        return parts.joined(separator: "\n\n")
    }

    /// Puts `text` on the general pasteboard.
    @MainActor static func put(_ text: String) {
        let board = NSPasteboard.general
        board.clearContents()
        board.setString(text, forType: .string)
    }
}

/// How far a block stands from the one before it. What belongs together is close: the steps of the work are a list, and
/// what is said stands apart from them; a message of the person's begins the next part, with the most room over it.
enum ChatRhythm {
    enum Part { case person, words, step, card, foot }

    static func part(_ block: ChatBlock) -> Part {
        switch block {
        case .user: .person
        case .text: .words
        case .thinking, .tools, .proposal, .notice, .work: .step
        case .approval(_, let approval): approval.pending ? .card : .step
        case .question(_, let question): question.pending ? .card : .step
        case .plan, .planned, .changes, .check, .problem, .compaction: .card
        case .footer: .foot
        }
    }

    static func gap(_ before: Part?, _ after: Part) -> CGFloat {
        switch (before, after) {
        case (nil, _), (.step, .step): 0
        case (.foot, .person): 18
        case (_, .person): 28
        case (.person, _): 14
        case (_, .foot): 6
        case (.words, .words), (.card, .card): 10
        default: 12
        }
    }

    /// Gives the program's end, which comes after the turns' blocks (`ChatBlock.ending`), its room.
    static func settle(_ placed: inout [ChatBlock.Placed]) {
        guard placed.count > 1 else { return }
        let last = placed.count - 1
        if placed[last].above == 0 { placed[last].above = gap(part(placed[last - 1].block), part(placed[last].block)) }
    }

    /// The room over the line of what the turn does now: right under the steps it is the next of them.
    static func live(after block: ChatBlock?) -> CGFloat { gap(block.map(part), .step) }

    /// The turn's blocks, each with its room. A plan of steps is passed over, as it may be the one that shows over the
    /// composer instead (`ChatSessionController.pinnedPlan`): the steps around it are one list then.
    static func placed(_ blocks: [ChatBlock], turn: String) -> [ChatBlock.Placed] {
        var before: Part?
        return blocks.map { block in
            let part = part(block), above = gap(before, part)
            if case .plan = block {} else { before = part }
            return ChatBlock.Placed(block: block, turn: turn, above: above)
        }
    }
}

/// What is open in the reading column. Every tool call is a line, also one that failed and one that ran for long: none opens by
/// itself, and what the person opened stays open. Thinking starts closed, a summary of reasoning open, and a turn's list of changes
/// without its diffs.
struct ChatFolds: Equatable, Sendable {
    /// The calls the person opened or closed.
    private(set) var chosen: [String: Bool] = [:]
    /// Blocks the person opened or closed against how they start.
    private(set) var flipped: Set<String> = []
    /// The turns that ran while the column showed: what failed in them keeps its row until the person has moved on (`settle`).
    private(set) var watched: Set<String> = []
    /// The steps that the person opened where they stood. Such a one keeps its row, and goes into no line with the others while
    /// they may be looking, or for as long as it is open (`ChatRuns`).
    private(set) var kept: Set<String> = []

    mutating func keep(_ step: String) { kept.insert(step) }
    /// Whether the line of several steps that this one is in stands open. It is said of any of them: a line that grows stays as it
    /// was. `sort`: that of all the steps, or of those that failed, were stopped or denied.
    func runs(_ step: String, _ sort: ChatRuns.Sort = .run) -> Bool { flipped.contains(sort.rawValue + ":" + step) }
    /// Opens the line of these steps, or closes it.
    mutating func run(_ steps: [String], open: Bool, _ sort: ChatRuns.Sort = .run) {
        for step in steps { flipped.remove(sort.rawValue + ":" + step) }
        if open, let first = steps.first { flipped.insert(sort.rawValue + ":" + first) }
    }

    /// The failures that no later call of their kind put right, the last first. A step in the browser is put right only by the same
    /// on the same element or page, and a command only by one of the same program: to the harness they are all of one kind, and a
    /// click on something else, or a `sleep` after a test that failed, puts nothing right.
    static func failures(_ group: [ChatItem]) -> [(id: String, output: String)] {
        guard let first = group.firstIndex(where: { if $0.parent == nil, case .tool(let call) = $0.content { broke(call) } else { false } }) else { return [] }
        func deeds(_ call: ChatToolCall) -> [String] { ChatMCPTool.deeds(call) ?? ChatShellWords.deeds(call) ?? [call.kind.rawValue] }
        var right: Set<String> = [], failures: [(id: String, output: String)] = []
        for item in group[first...].reversed() where item.parent == nil {
            guard case .tool(let call) = item.content else { continue }
            if call.status == .done { right.formUnion(deeds(call)) }
            if broke(call), !right.contains(deeds(call)[0]) { failures.append((item.id, call.output)) }
        }
        return failures
    }
    /// It failed, and not because it was refused.
    private static func broke(_ call: ChatToolCall) -> Bool { call.status == .failed && !call.denied }

    func opens(_ id: String) -> Bool { chosen[id] ?? false }
    /// Opens the call, or closes it. The others stay as they are.
    mutating func toggle(_ id: String) { chosen[id] = !opens(id) }

    /// Has the work of a turn open under its line.
    mutating func unfold(_ turn: String) { if !flipped.contains(ChatWork.id(turn)) { flipped.insert(ChatWork.id(turn)) } }

    /// A turn runs before the person's eyes.
    mutating func watch(_ turn: String) { if !watched.contains(turn) { watched.insert(turn) } }
    /// The person's newest message, where the last turn has one.
    static func newest(_ turns: [ChatTurn]) -> String? {
        turns.last?.items.last { if case .user = $0.content { $0.parent == nil } else { false } }?.id
    }
    /// The person has moved on: they sent a message, or opened the chat again. The turn that runs (`open`) stays as it is.
    mutating func settle(but open: String?) {
        let left = watched.filter { $0 == open }
        if left != watched { watched = left }
    }

    func shows(_ id: String, standard: Bool) -> Bool { flipped.contains(id) != standard }
    mutating func flip(_ id: String) {
        if flipped.contains(id) { flipped.remove(id) } else { flipped.insert(id) }
    }

    /// The turns and their items have other names now, as a harness says them again: what was open in them stays open. Some are kept with
    /// a word and a colon before the name.
    mutating func rename(_ names: [String: String]) {
        guard !names.isEmpty, self != ChatFolds() else { return }
        func named(_ id: String) -> String {
            if let name = names[id] { return name }
            guard let colon = id.firstIndex(of: ":"), let name = names[String(id[id.index(after: colon)...])] else { return id }
            return id[...colon] + name
        }
        let now = ChatFolds(chosen: Dictionary(chosen.map { (named($0.key), $0.value) }) { $1 }, flipped: Set(flipped.map(named)), watched: Set(watched.map(named)),
                            kept: Set(kept.map(named)))
        if now != self { self = now }
    }

    /// Thinking starts closed; a summary of reasoning, which is short and written to be read, starts open.
    static func opensThinking(_ thinking: ChatThinking) -> Bool { !(thinking.summary ?? "").isEmpty }
}

/// What a tool call's line says at its end, in a colour of its own.
struct ChatToolSummary: Equatable, Sendable {
    enum Tone: Equatable, Sendable { case plain, good, bad }
    var text: String
    var tone: Tone

    static func of(_ call: ChatToolCall) -> ChatToolSummary? {
        switch call.status {
        case .pending, .running: return nil
        case .cancelled: return ChatToolSummary(text: call.unanswered ? "Not run" : "Stopped", tone: .plain)
        case .runsOn: return ChatToolSummary(text: "Still running", tone: .plain)
        case .ranOn: return ChatToolSummary(text: "Was still running", tone: .plain)
        case .done, .failed: break
        }
        let failed = call.status == .failed
        // Refused is not broken: it says so quietly.
        if failed, call.denied { return ChatToolSummary(text: "Denied", tone: .plain) }
        // A to-do list that was not taken says so in its own words.
        if failed, ChatToolWords.lists.contains(call.name) { return nil }
        if call.kind == .edit, !call.diffs.isEmpty, !failed { return nil }
        // What a page says is no test's word.
        if call.kind == .execute || call.kind == .other, let tests = tests(call.output), ChatMCPTool.steps(call).isEmpty { return tests }
        if failed { return ChatToolSummary(text: "Failed", tone: .bad) }
        let lines = lineCount(call.output)
        switch call.kind {
        // A command that went well says nothing more; one that failed says so above.
        case .execute: return nil
        case .read: return lines > 0 ? ChatToolSummary(text: lines == 1 ? "1 line" : "\(lines) lines", tone: .plain) : nil
        case .search: return ChatToolSummary(text: lines == 1 ? "1 result" : "\(lines) results", tone: .plain)
        case .edit, .fetch, .other: return nil
        }
    }

    /// "1 failed" or "12 passed", from what a test runner printed last.
    static func tests(_ output: String) -> ChatToolSummary? {
        let tail = output.split(separator: "\n").suffix(40).joined(separator: "\n")
        func count(_ word: String) -> Int? {
            counts(of: word, in: tail).last.flatMap { Int(tail[$0].prefix(while: \.isNumber)) }
        }
        // Node's own runner says it the other way round: "ℹ fail 2", and "# fail 2" where nobody looks on.
        var node: [Substring: Int] = [:]
        for line in tail.split(separator: "\n") { if let found = line.wholeMatch(of: /\s*[ℹ#] (pass|fail) ([0-9]{1,9})\s*/) { node[found.1] = Int(found.2) } }
        if let failed = node["fail"], let passed = node["pass"], failed + passed > 0 {
            return failed > 0 ? ChatToolSummary(text: "\(failed) failed", tone: .bad) : ChatToolSummary(text: "\(passed) passed", tone: .good)
        }
        if let failed = count("failed"), failed > 0 { return ChatToolSummary(text: "\(failed) failed", tone: .bad) }
        if let passed = count("passed"), passed > 0 { return ChatToolSummary(text: "\(passed) passed", tone: .good) }
        return nil
    }

    /// Where a test runner says how many: "12 failed", for `word` "failed". The word is looked for first, and then the
    /// digits before it. The other way round, each digit of a long number began a look of its own to the number's end:
    /// 8,000 digits in a tool's output kept the app busy for over four seconds.
    static func counts(of word: String, in text: String) -> [Range<String.Index>] {
        text.ranges(of: " " + word).compactMap { found in
            var start = found.lowerBound
            while start > text.startIndex, case let before = text.index(before: start), ("0" ... "9").contains(text[before]) { start = before }
            return start < found.lowerBound ? start ..< found.upperBound : nil
        }
    }

    static func lineCount(_ text: String) -> Int {
        text.split(separator: "\n", omittingEmptySubsequences: true).count
    }
}

/// The words of a tool call's line.
enum ChatToolWords {
    /// The second line of a call that started a subagent: its newest step while it works, and what it came back with, by
    /// its first words, once it is done. Of a step in the browser, what came of it. Nil for any other call.
    static func under(_ step: ChatSteps.Step, folder: String, plan: [ChatTodo]? = nil) -> String? {
        // A step in the browser is done by no one else: under it stands what came of it, where that says more.
        let browser = step.inner.isEmpty ? ChatMCPTool.steps(step.call, folder: folder) : []
        if let only = browser.first {
            guard browser.count == 1, ChatMCPTool.alone(step.call), let news = ChatBrowserReply.news(only.command, step.call),
                  ChatMCPTool.words(step.call, folder: folder)?.title.contains(news) != true else { return nil }
            return ChatMarks.shown(news)
        }
        guard delegated(step.call) || !step.inner.isEmpty else { return why(step.call, plan: plan) }
        switch step.call.status {
        case .pending, .running:
            return step.inner.last.map { verb($0, folder: folder) + " " + title($0, folder: folder) } ?? (step.call.status == .running ? "Starting" : nil)
        case .done, .failed, .cancelled, .runsOn, .ranOn:
            let first = step.call.output.prefix(2_000).split(whereSeparator: \.isNewline).first { $0.contains(where: \.isLetter) }
            return first.map { ChatMarks.shown($0.trimmingCharacters(in: CharacterSet(charactersIn: " #*->")).replacing("**", with: "").replacing("`", with: "")) }
        }
    }

    /// Why a call failed, for the line under its row: the last thing that it printed, or what the browser said first. Of tests, whose count stands in the
    /// row, the name of one that failed. Nil for a call that went well or was refused, and for tests that name none.
    /// `plan`: the one that shows over the composer. A list that the harness did not take is in it all the same, as the app reads
    /// the call itself.
    static func why(_ call: ChatToolCall, plan: [ChatTodo]?) -> String? {
        guard call.status == .failed, !call.denied else { return nil }
        if let wrong = misfilled(call) {
            guard lists.contains(call.name) else { return wrong }
            let shown = plan != nil && (try? JSONDecoder().decode(AcpJSON.self, from: Data(call.input.utf8))).flatMap { AcpHarness.todos(tool: call.name, input: $0) } == plan
            return listFault(call) + (shown ? " The plan below shows it all the same." : "")
        }
        // The browser says why first, and then what the page has: its last line is one of the page's.
        if ChatMCPTool.alone(call), let said = ChatBrowserReply.reason(call) { return ChatMarks.shown(said) }
        let lines = String(decoding: call.output.utf8.suffix(4_000), as: UTF8.self).replacing(/\u{1B}\[[0-9;?]*[A-Za-z]/, with: "").split(whereSeparator: \.isNewline)
        // An edit that didn't go in: the reason comes first, and then the words that were looked for.
        func says(_ line: Substring) -> Bool { line.contains { $0.isLetter || $0.isNumber } }
        let said = fell(call) != nil ? lines.last { failing($0) } : call.kind == .edit ? lines.first(where: says) : lines.last(where: says)
        return said.flatMap { line in
            let words = TerminalText.plain(String(line), limit: 200).trimmingCharacters(in: .whitespaces)
            return words.isEmpty ? nil : ChatMarks.shown(words)
        }
    }
    static func why(_ call: ChatToolCall) -> String? { why(call, plan: nil) }
    /// What was wrong with a call that the harness did not run, as the model had not filled in the tool as it wants it: in plain
    /// words, by what the harness says of it (Mistral Vibe's "tool arguments do not satisfy the declared input schema"). Nil for
    /// any other failure.
    static func misfilled(_ call: ChatToolCall) -> String? {
        guard call.status == .failed, let at = call.output.range(of: "do not satisfy the declared input schema") else { return nil }
        let said = String(call.output[at.upperBound...].prefix(2_000))
        if let field = said.firstMatch(of: /"([A-Za-z0-9_\-]{1,40})" is a required property/) { return "The model left out \(field.1)." }
        if let field = said.firstMatch(of: /\('([A-Za-z0-9_\-]{1,40})' was unexpected\)/) { return "The model gave \(field.1), which the tool does not take." }
        if let field = said.firstMatch(of: /at \/([A-Za-z0-9_\-]{1,40})/) { return "The model gave \(field.1) in the wrong form." }
        return "The model did not fill in the tool as it should."
    }
    /// The same of a to-do list, whose harness says only that it fits none of its forms: by the list itself.
    private static func listFault(_ call: ChatToolCall) -> String {
        guard let input = call.arguments, let given = input["todos"], !(given is NSNull) else { return misfilled(call) ?? "" }
        if given is String { return "It came as a text." }
        guard let items = given as? [[String: Any]] else { return "It is no list of steps." }
        if items.contains(where: { $0["id"] == nil }) { return "Its items have no id." }
        if items.contains(where: { !($0["id"] is String) }) { return "Its items have a number for an id." }
        if let status = items.lazy.compactMap({ $0["status"] as? String }).first(where: { !["pending", "in_progress", "completed", "cancelled"].contains($0) }) {
            return "“\(ChatMarks.shown(TerminalText.plain(status, limit: 30)))” is no state that it knows."
        }
        return input["action"] == nil ? "It does not say whether to read or to write." : "It is not in the form that the harness takes."
    }
    /// A to-do list that the harness did not take. Only of such a call is the plan over the composer asked for: that is another with
    /// each word that comes, and the rows of what is over are not drawn again for it.
    static func missed(_ call: ChatToolCall) -> Bool { call.status == .failed && !call.denied && lists.contains(call.name) }
    /// What a to-do list that was not taken says of itself.
    static func unlisted(_ call: ChatToolCall) -> String { misfilled(call) != nil ? "To-do list in the wrong form" : "To-do list not updated" }
    /// How many tests failed in a call that did, as its row says it: "1 failed".
    static func fell(_ call: ChatToolCall) -> String? { ChatToolSummary.of(call).map(\.text).flatMap { call.status == .failed && $0.hasSuffix(" failed") ? $0 : nil } }
    /// Whether a test runner names a failed test here: Vitest, Jest, Mocha, Playwright, pytest, Go, TAP and cargo.
    private static func failing(_ line: Substring) -> Bool {
        let words = line.trimmingPrefix { $0 == " " || $0 == "\t" }
        return ["\u{2717} ", "\u{D7} ", "\u{2715} ", "\u{2716} ", "\u{2718} ", "\u{25CF} ", "FAIL ", "FAILED ", "--- FAIL: ", "not ok "].contains { words.hasPrefix($0) }
            || words.hasPrefix("test ") && words.hasSuffix(" ... FAILED")
    }

    /// What the call did, in the same verbs for every harness: Ran, Read, Edited, Searched, Fetched, Delegated.
    static func verb(_ call: ChatToolCall) -> String { verb(call, folder: nil) }
    /// `folder`: the chat's, as for `title`.
    static func verb(_ call: ChatToolCall, folder: String?) -> String {
        // An MCP server's tool, the app's own browser among them, whatever kind its harness gives it.
        if let words = ChatMCPTool.words(call, folder: folder) { return words.verb }
        if missed(call) { return unlisted(call) }
        if guessed(call) { return call.name == call.title ? "Tool" : named(call.name) }
        // It never ran.
        if call.kind == .execute, misfilled(call) != nil { return "Run" }
        // One that waits to be allowed has not started.
        if call.status == .pending, call.kind == .execute || call.kind == .edit { return call.kind == .execute ? "Run" : change(call) }
        // Nor did one the person denied, or never answered: it says what it would have done, as a card asks it.
        if call.denied || call.unanswered {
            switch call.kind {
            case .execute: return "Run"
            case .edit: return change(call)
            case .search: return "Search"
            case .fetch: return searches.contains(call.name) ? "Search" : "Fetch"
            case .other where delegates.contains(call.name): return "Delegate"
            case .read, .other: break
            }
        }
        let done = call.status != .pending && call.status != .running
        switch call.kind {
        case .execute: return done ? "Ran" : "Running"
        case .edit:
            // A change that only makes files, or only deletes them, says so, as Codex's own terminal does; one that was
            // refused or failed was not made.
            if call.status == .failed { return change(call) }
            switch change(call) {
            case "Add": return done ? "Added" : "Adding"
            case "Delete": return done ? "Deleted" : "Deleting"
            default: return done ? "Edited" : "Editing"
            }
        case .read: return "Read"
        case .search: return done ? "Searched" : "Searching"
        // A web search goes by what it looked for.
        case .fetch where searches.contains(call.name): return done ? "Searched" : "Searching"
        case .fetch: return done ? "Fetched" : "Fetching"
        case .other where delegates.contains(call.name): return done ? "Delegated" : "Delegating"
        // An agent that names a call by its title alone, as OpenCode's "2 todos": the title follows, once.
        case .other where !call.title.isEmpty && call.name == call.title: return "Tool"
        case .other: return named(call.name)
        }
    }
    /// Tools that look something up on the web, and tools that start a subagent.
    static let searches: Set<String> = ["WebSearch", "web_search", "websearch"]
    static let delegates: Set<String> = ["Task", "Agent", "task", "agent", "spawn_agent", "subagent", "agents.spawn", "delegate_task"]
    /// The tools that write or read the to-do list, as each harness names its own.
    static let lists: Set<String> = ["TodoWrite", "TodoRead", "todo_write", "todo_read", "todowrite", "todoread", "todo", "update_todo", "vibe.todo", "todo__todo_write", "todo__todo_read"]
    /// The harnesses' own tools that run a command, read, search or fetch. Another server's tool can have any other name, and
    /// whatever kind its harness gives it.
    private static let tools: Set<String> = [
        "Bash", "BashOutput", "KillShell", "KillBash", "PowerShell", "bash", "shell", "exec", "terminal", "run", "command", "execute", "exec_command", "commandExecution", "local_shell",
        "run_shell_command", "developer__shell", "Read", "NotebookRead", "LS", "read", "read_file", "read_many_files", "read_image", "view", "cat", "Glob", "Grep", "grep", "glob", "find", "ls",
        "list", "rg", "search", "tree", "grep_search", "search_file_content", "search_files", "list_directory", "list_files", "WebFetch", "WebSearch", "webSearch", "web_search", "web_fetch",
        "websearch", "webfetch", "web_extract", "fetch", "browse",
    ]
    /// A harness's own tool, by its exact name.
    static func known(_ name: String) -> Bool { tools.contains(name) || lists.contains(name) || edits.contains(name) }
    /// Whether a call is one of the harness's own tools, by its exact name, which may have what it is about after it ("read_file:
    /// notes.txt"). An agent that gives no name says what the call is about instead, as Copilot CLI's "Viewing /p/cart.js": then
    /// its input has to say so too.
    static func own(_ call: ChatToolCall) -> Bool {
        let name = call.name
        if tools.contains(name) { return true }
        for joint in [": ", " · "] { if let cut = name.range(of: joint), tools.contains(String(name[..<cut.lowerBound])) { return true } }
        guard !name.contains("__") else { return false }
        let about = about(call)
        return isWord(name) ? about.contains { $0 == name || ($0 as NSString).lastPathComponent == name } : !about.isEmpty
    }
    /// Could be a tool's name: one word, as no command with an argument is, and no path.
    private static func isWord(_ name: String) -> Bool { name.wholeMatch(of: /[A-Za-z0-9_\-]+/) != nil }
    /// What a call's input names of what its kind is about: the command, the file, the words looked for, the page.
    private static func about(_ call: ChatToolCall) -> [String] {
        let input = call.arguments
        func said(_ keys: String...) -> [String] { keys.compactMap { input?[$0] as? String }.filter { !$0.isEmpty } }
        return switch call.kind {
        case .execute: said("command", "cmd", "code")
        case .read, .edit: said("path", "file_path", "filePath", "absolute_path", "fileName") + call.locations.map(\.path)
        case .search: said("pattern", "query", "regex", "glob", "path")
        case .fetch: said("url", "uri", "query")
        case .other: []
        }
    }
    /// Another server's tool in the spelling of a harness that joins the two, `asana-create_todo`, whose kind is only a guess: the
    /// row says its own name, and not that something was read or edited.
    static func guessed(_ call: ChatToolCall) -> Bool {
        call.kind != .other && call.diffs.isEmpty && isWord(call.name) && call.name.contains { $0 == "-" || $0 == "_" } && !own(call) && !edits.contains(call.name) && about(call).isEmpty
    }
    private static let edits: Set<String> = ["write_file", "edit_file", "apply_patch", "multi_edit", "text_editor", "str_replace"]
    /// Calls that only wait for agents, whose own lines say how they get on: they have no line.
    static let asides: Set<String> = ["self.wait"]

    /// A tool of no kind the column knows by its own name, an MCP server's (`mcp__server__tool`) by the tool's: its
    /// line says the server.
    static func named(_ name: String) -> String {
        let parts = name.components(separatedBy: "__")
        if parts.count >= 3, parts[0] == "mcp" { return parts[2...].joined(separator: "__") }
        return name.isEmpty ? "Tool" : name
    }

    /// Whether the call set a subagent to work.
    static func delegated(_ call: ChatToolCall) -> Bool { call.kind == .other && delegates.contains(call.name) }
    /// Whether the call's line is said in words rather than a command or a path: what a subagent was set to do, or a step in
    /// the browser.
    static func prose(_ call: ChatToolCall) -> Bool { prose(call, folder: nil) }
    static func prose(_ call: ChatToolCall, folder: String?) -> Bool { misfilled(call) != nil || delegated(call) || call.name == "Workflow" || !ChatMCPTool.steps(call, folder: folder).isEmpty }

    /// What a change does to its files: makes them ("Add"), deletes them ("Delete"), or else changes them ("Edit").
    static func change(_ call: ChatToolCall) -> String {
        if !call.diffs.isEmpty, call.diffs.allSatisfy(\.created) { return "Add" }
        if !call.diffs.isEmpty, call.diffs.allSatisfy(\.deleted) { return "Delete" }
        return "Edit"
    }

    /// What it was about, with the project's folder left off a path in it, and characters that do not show marked. Of a
    /// command, what goes without saying is left out (`ChatShellWords`).
    static func title(_ call: ChatToolCall, folder: String) -> String {
        if let words = ChatMCPTool.words(call, folder: folder) { return ChatMarks.shown(short(words.title, folder: folder)) }
        if missed(call) { return "" }
        // The harness gives such a call no title, as what it is about was not in it.
        if call.title.isEmpty, call.locations.isEmpty, misfilled(call) != nil { return call.kind == .execute ? "a command" : [.read, .edit].contains(call.kind) ? "a file" : "" }
        let title = call.title.isEmpty ? (call.locations.first?.path ?? "") : runs(call) ? ChatShellWords.row(call.title, tool: call.name, folder: folder) : told(call)
        return ChatMarks.shown(short(title, folder: folder))
    }
    /// A title without the verb that its row has already: Mistral Vibe's "Reading src/cart.js", Copilot CLI's "Viewing
    /// ...store/src/cart.js", which is cut besides and gives way to the file that the call names. A file whose own name
    /// begins so keeps it.
    private static func told(_ call: ChatToolCall) -> String {
        let title = call.title
        guard let verbs = verbs[call.kind], let space = title.firstIndex(of: " "), verbs.contains(title[..<space].lowercased()) else { return title }
        var rest = title[space...].drop { $0 == " " }
        if call.kind == .search, rest.hasPrefix("for ") { rest = rest.dropFirst(4).drop { $0 == " " } }
        let path = call.locations.first?.path ?? call.arguments.flatMap { input in ["file_path", "path", "filePath"].lazy.compactMap { input[$0] as? String }.first }
        guard !rest.isEmpty, path.map({ $0 != title && !$0.hasSuffix("/" + title) }) ?? true else { return title }
        if rest.hasPrefix("...") || rest.hasPrefix("…"), let path, (path as NSString).lastPathComponent == (String(rest) as NSString).lastPathComponent { return path }
        return String(rest)
    }
    private static let verbs: [ChatToolCall.Kind: Set<String>] = [.read: ["reading", "viewing"], .edit: ["editing", "writing", "creating", "updating"],
                                                                  .search: ["searching", "finding"], .fetch: ["fetching"]]
    /// The whole command, for the row that is open, where its line says it otherwise, or may cut it for want of room.
    static func whole(_ call: ChatToolCall, harness: String, folder: String) -> String? {
        guard runs(call), let command = command(call, harness: harness)?.trimmingCharacters(in: .whitespacesAndNewlines), !command.isEmpty else { return nil }
        return command.count <= 36 && title(call, folder: folder) == command ? nil : command
    }

    /// The text with the project's folder left off the paths in it. Only where a path begins: in `/backup/Users/me/app/x`
    /// the folder `/Users/me/app` is another one. The folder alone is `./`, so that `rm -rf` still says of what.
    static func short(_ text: String, folder: String) -> String {
        let base = folder.hasSuffix("/") ? folder : folder + "/"
        guard base.count > 1, text.contains(base) else { return text }
        func named(_ character: Character) -> Bool { character.isLetter || character.isNumber || "/._-~+%@".contains(character) }
        var out = "", rest = text[...]
        while let found = rest.range(of: base) {
            out += rest[..<found.lowerBound]
            let begins = found.lowerBound == text.startIndex || !named(text[text.index(before: found.lowerBound)])
            let goesOn = found.upperBound < text.endIndex && !text[found.upperBound].isWhitespace && !"\"'`;&|)".contains(text[found.upperBound])
            out += !begins ? base : goesOn ? "" : "./"
            rest = rest[found.upperBound...]
        }
        return out + rest
    }

    /// A step in the browser has the browser's mark, however its harness takes it.
    static func symbol(_ call: ChatToolCall, folder: String) -> String {
        symbol(ChatMCPTool.steps(call, folder: folder).isEmpty ? call.kind : .fetch)
    }
    static func symbol(_ kind: ChatToolCall.Kind) -> String {
        switch kind {
        case .read: "doc.text"
        case .edit: "pencil"
        case .execute: "apple.terminal"
        case .search: "magnifyingglass"
        case .fetch: "globe"
        case .other: "wrench.and.screwdriver"
        }
    }

    /// Whether the call has anything to show when opened.
    /// Every call with something to show opens: its output, its diff, or at least its input as the model wrote it.
    static func opens(_ call: ChatToolCall) -> Bool {
        !call.output.isEmpty || !call.diffs.isEmpty || call.inputState != .streaming && !call.input.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    /// The file a call is about, with its line where it says one: where it read, edited or found something.
    static func file(_ call: ChatToolCall, folder: String) -> (url: URL, line: Int?)? {
        let arguments = call.arguments
        let named = call.locations.first.map { ($0.path, $0.line) }
            ?? ["file_path", "path", "notebook_path", "filePath"].lazy.compactMap { arguments?[$0] as? String }.first.map { ($0, nil as Int?) }
        guard let (path, line) = named, let url = ChatFiles.resolve(path, folder: folder) else { return nil }
        return (url, line)
    }

    /// Whether the call runs a command for the shell. Codex says of one that only reads or lists files that it does that, and it
    /// is asked about and run as any other.
    static func runs(_ call: ChatToolCall) -> Bool { call.kind == .execute || call.name == "commandExecution" }
    /// The command of a call that runs one, as its input says it. Codex's input has it inside the shell that runs it
    /// (`/bin/zsh -lc '…'`), and its title as it was written, which is what is shown.
    static func command(_ call: ChatToolCall?, harness: String = "claude") -> String? {
        guard let call else { return nil }
        if harness == "codex", runs(call), !call.title.isEmpty { return call.title }
        guard let arguments = call.arguments else { return nil }
        return ["command", "code"].lazy.compactMap { arguments[$0] as? String }.first { !$0.isEmpty }
    }
    /// The same as the card that asks about it shows it: after a prompt, or for a program as it is.
    static func shown(_ command: String, of call: ChatToolCall?) -> String {
        (call?.arguments?["command"] as? String)?.isEmpty == false || call?.arguments?["code"] == nil ? "$ " + command : command
    }
    /// What the model said a call is for, where its input says (Claude Code's Bash does).
    static func purpose(_ call: ChatToolCall?) -> String? {
        guard let call, let arguments = call.arguments else { return nil }
        return (arguments["description"] as? String).flatMap { $0.isEmpty ? nil : $0 }
    }
    /// What about how a call would run is not in its command: outside the harness's own sandbox, in the background, or in
    /// another folder than the project's. In sentences, for the card that asks about it.
    static func circumstances(_ call: ChatToolCall?, harness: String, folder: String) -> String? {
        guard let arguments = call?.arguments else { return nil }
        var said: [String] = []
        if let place = arguments["cwd"] as? String, !place.isEmpty,
           ChatFolderTrust.spellings(place).allSatisfy({ !ChatFolderTrust.spellings(folder).contains($0) }) {
            said.append("Runs in \(ChatMarks.shown(shortened(place))).")
        }
        if arguments["dangerouslyDisableSandbox"] as? Bool == true { said.append("Runs outside \(ChatApprovalWords.name(harness))’s sandbox.") }
        if arguments["run_in_background"] as? Bool == true { said.append("Keeps running in the background.") }
        // An edit's diff has one place, and none of what a file holds that is written whole.
        if call?.kind == .edit, arguments["replace_all"] as? Bool == true { said.append("Changes every place that has the old text.") }
        if let diffs = call?.diffs, diffs.contains(where: \.overwritten) || call?.name == "Write" && diffs.contains(where: { !$0.created && $0.removed == 0 }) {
            said.append("Writes the whole file, over what it holds now.")
        }
        return said.isEmpty ? nil : said.joined(separator: " ")
    }
}

/// The words of an approval card and of its answers. An answer that is remembered says in its label what it lets
/// through and for how long, as each harness keeps it: Claude Code a rule for calls like this one, for this chat or in the
/// project's `.claude/settings.local.json`; Codex this exact command for this chat, and a rule for commands that start
/// like this one in `~/.codex/rules/default.rules`, which every project follows; Pi every command until the chat ends.
/// The ACP agents name their own answers; one they leave unnamed is said plainly, with no claim about where it is kept.
enum ChatApprovalWords {
    static func title(_ option: ChatApproval.Option, harness: String, kind: ChatToolCall.Kind = .execute) -> String {
        let what = what(option, harness: harness, kind: kind)
        switch option {
        case .once: return "Allow Once"
        case .deny: return "Deny"
        case _ where !own(harness): return "Always Allow \(what)"
        case .session: return "Allow \(what) for This Chat"
        case .always: return "Allow \(what) " + (harness == "codex" ? "in All Projects" : "in This Project")
        }
    }

    /// Whether the app knows how the harness keeps an answer that is remembered: Claude Code's, Codex's and Pi's.
    static func own(_ harness: String) -> Bool { ["claude", "codex", "pi"].contains(harness) }

    /// What an answer that is remembered lets through, in a title's words: "This Command", "All Commands".
    static func what(_ option: ChatApproval.Option, harness: String, kind: ChatToolCall.Kind) -> String {
        switch (harness, option, kind) {
        // Pi's for this chat is the app's extension letting the whole tool through from then on (`PiChat`).
        case ("pi", .session, .execute): "All Commands"
        case ("pi", .session, _): "This Tool"
        // Codex remembers a command as it is written, and a change's files.
        case ("codex", .session, .execute): "This Command"
        case ("codex", .session, .edit): "Edits to These Files"
        // Claude Code's for an edit is its own "allow all edits during this session".
        case ("claude", .session, .edit): "All Edits"
        case (_, _, .execute): "Commands Like This"
        case (_, _, .edit): "Edits Like This"
        default: "Calls Like This"
        }
    }

    /// Where an answer that is remembered is kept, and for how long, for its help. Nil for one that is not.
    static func keeps(_ option: ChatApproval.Option, harness: String, kind: ChatToolCall.Kind = .execute) -> String? {
        switch (option, harness) {
        case (.once, _), (.deny, _): nil
        case _ where !own(harness): "\(name(harness)) remembers this answer from now on."
        case (.session, _): "Until this chat ends."
        case (.always, "codex") where kind == .other: "Saves the tool in ~/.codex/config.toml, which every project follows."
        case (.always, "codex"): "Saves a rule in ~/.codex/rules/default.rules, which every project follows."
        case (.always, "claude"): "Saves a rule in .claude/settings.local.json."
        default: "\(name(harness)) remembers this answer from now on."
        }
    }

    /// The rule an answer that is remembered saves or lets through, in the harness's own words: what "Commands Like This"
    /// are. Nil for an answer without one, and where the harness does not say. Claude Code's rules are the same for this
    /// chat and for good; Codex's is for good only, and for a command only.
    static func rule(_ option: ChatApproval.Option, _ approval: ChatApproval, harness: String) -> String? {
        guard !approval.rules.isEmpty, option == .session || option == .always else { return nil }
        switch harness {
        case "codex":
            guard option == .always, approval.kind == .execute else { return nil }
            return "commands that start with " + approval.rules.map { "“" + ChatMarks.shown($0) + "”" }.joined(separator: " or ")
        case "claude" where option == .session && approval.kind == .edit: return nil
        default: return approval.rules.map(ChatMarks.shown).joined(separator: ", ")
        }
    }
    /// Under the command, what the answers on the card that are remembered let through from then on.
    static func ruled(_ approval: ChatApproval, answers: Answers, harness: String) -> String? {
        guard let rule = (answers.buttons + answers.more).lazy.compactMap({ rule($0.option, approval, harness: harness) }).first else { return nil }
        return switch approval.kind {
        case .execute where harness == "codex": "Commands like this" + rule.dropFirst("commands that".count)
        case .execute: "Commands like this: \(rule)"
        case .edit: "Edits like this: \(rule)"
        default: "Calls like this: \(rule)"
        }
    }
    /// Whether an answer writes down what was asked, or lets the harness do so: not Codex's for this chat, nor Pi's.
    private static func records(_ option: ChatApproval.Option, harness: String) -> Bool {
        switch option {
        case .once, .deny: false
        case .session: harness != "codex" && harness != "pi"
        case .always: true
        }
    }
    /// Whether the card leaves out the answers that would write the command down, as it holds a key or a password
    /// (`ChatSecrets`). Not where nothing but such an answer allows it.
    static func withheld(_ approval: ChatApproval, harness: String, command: String?) -> Bool {
        guard approval.kind == .execute || approval.kind == .fetch || approval.kind == .other,
              approval.offered.contains(where: { $0.option == .once }),
              approval.offered.contains(where: { records($0.option, harness: harness) }) else { return false }
        return ([command, approval.summary, approval.detail].compactMap { $0 } + approval.rules).contains(where: ChatSecrets.held)
    }
    static let withheldWords = "This looks as if it holds a key or a password. It can be allowed once only, as an answer that is remembered would save it in a file."

    /// What an engine says of a question that isn't the main conversation's.
    static let asked = "A subagent asks."

    /// What the card says under its command: the approval's paragraphs, without one that the card shows already, such
    /// as the command's purpose beside it. `named`: the card names the subagent that asks.
    static func detail(_ approval: ChatApproval, apart shown: [String?], named: Bool = false) -> String? {
        var said = approval.detail ?? ""
        if named, said.hasPrefix(asked) { said = said.dropFirst(asked.count).trimmingCharacters(in: .whitespacesAndNewlines) }
        let paragraphs = said.components(separatedBy: "\n\n").filter { paragraph in
            let words = paragraph.trimmingCharacters(in: .whitespacesAndNewlines)
            return !words.isEmpty && !shown.contains { $0?.trimmingCharacters(in: .whitespacesAndNewlines) == words }
        }
        return paragraphs.isEmpty ? nil : paragraphs.joined(separator: "\n\n")
    }

    /// What the call asked to do, in a line: the harness's words, with a change that only makes or deletes files said
    /// as such ("Add draft.txt", where Codex says it would edit it).
    static func summary(_ approval: ChatApproval, call: ChatToolCall?) -> String {
        guard approval.kind == .edit, approval.summary.hasPrefix("Edit "), let call, call.kind == .edit else { return approval.summary }
        let word = ChatToolWords.change(call)
        return word == "Edit" ? approval.summary : word + approval.summary.dropFirst(4)
    }

    /// The files' changes that a card asks about, where it can show them whole. Nil for a file that is not text, for a
    /// change nobody told the lines of, and for more lines than a card takes.
    static func change(_ call: ChatToolCall?, of approval: ChatApproval) -> [DiffModel]? {
        guard approval.kind == .edit, let call, call.kind == .edit, !call.diffs.isEmpty,
              call.diffs.allSatisfy({ !$0.binary && !$0.hunks.isEmpty }),
              call.diffs.reduce(0, { $0 + $1.hunks.reduce(0) { $0 + $1.lines.count } }) <= most else { return nil }
        return call.diffs
    }
    /// What a card says that asks for a change it can't show whole. `beside`: the call has its line over the card.
    static func elsewhere(_ approval: ChatApproval, call: ChatToolCall?, beside: Bool) -> String? {
        guard approval.kind == .edit, let call, change(call, of: approval) == nil else { return nil }
        return "This card can’t show the whole change." + (beside && ChatToolWords.opens(call) ? " Open its line above to read it." : "")
    }
    /// The most lines of a change that a card shows.
    static let most = 5_000
    /// What the input of a command's call may have for the card to show all of it: the command itself, what
    /// `ChatToolWords.circumstances` and `purpose` say, and how long it may take.
    private static let said: Set<String> = ["command", "code", "description", "cwd", "dangerouslyDisableSandbox", "run_in_background", "timeout"]
    /// Whether the card shows all of the call it asks about: then the call has no line beside it.
    static func shows(_ call: ChatToolCall, of approval: ChatApproval) -> Bool {
        if approval.kind == .execute || approval.summary == program, ChatToolWords.runs(call), ChatToolWords.command(call) != nil, let input = call.arguments {
            return said.isSuperset(of: input.keys)
        }
        return change(call, of: approval) != nil
    }

    /// What an answered approval leaves on its call's line. Allowed once is what the line says by having run; an answer
    /// that goes on being given is said, in short, as nothing else in the column tells of it.
    static func mark(_ approval: ChatApproval, harness: String) -> String? {
        switch approval.resolution {
        case .chosen(.session): own(harness) ? "allowed for this chat" : "always allowed"
        case .chosen(.always): "always allowed"
        default: nil
        }
    }
    /// The answer whole, for the line's help: "Allowed commands like this in this project", or the harness's own words.
    static func answered(_ approval: ChatApproval, harness: String) -> String {
        approval.taken?.label ?? resolved(approval, harness: harness)
    }

    /// What an approval of a program that the model wrote is about. The card shows the program.
    static let program = "Run a program"
    static func headline(_ approval: ChatApproval) -> String {
        switch approval.kind {
        case _ where approval.summary == program: "Run this program?"
        case .execute: "Run this command?"
        case .edit: "Make this change?"
        case .read: "Read this file?"
        case .search: "Look through these files?"
        case .fetch: "Fetch this page?"
        case .other: "Allow this?"
        }
    }

    /// The buttons at the right end of the card, the one that allows least last: it is the default. Two at most: of two
    /// answers that are remembered, the narrower stands out and the wider goes in the card's menu (`more`), so that one
    /// press never allows something in every project: Qwen Code's is this project, and Codex's, Mistral Vibe's and Hermes
    /// Agent's this chat. Claude Code's wider one is for this project alone, and is the one that lasts.
    static func allowing(_ approval: ChatApproval, harness: String) -> [ChatApproval.Option] {
        // The widest first, whichever the agent names first: Qwen Code names Allow Once after the ones it remembers.
        let all = [ChatApproval.Option.always, .session, .once].filter(approval.options.contains)
        guard all.contains(.session), all.contains(.always) else { return all }
        return all.filter { $0 != (harness == "claude" ? .session : .always) }
    }
    static func more(_ approval: ChatApproval, harness: String) -> [ChatApproval.Option] {
        let shown = allowing(approval, harness: harness)
        return approval.options.filter { $0 != .deny && !shown.contains($0) }
    }

    /// One answer of an approval's card: one of the harness's choices in its own words, or one of the app's options.
    struct Answer: Identifiable, Equatable, Sendable {
        /// The choice's id, by which it is answered: the option's name where the harness has no choices of its own.
        var id: String
        var option: ChatApproval.Option
        var title: String
        var help: String
        /// Where an answer that is remembered is kept, for the menu.
        var keeps: String?
        /// Its kind: only the ones for this once take ⌘↩ and Esc.
        var kind: ChatApprovalChoice.Kind = .allowOnce
    }
    /// The card's answers: Deny at the left, the buttons at the right with the one that allows least last, and the
    /// rest in the card's menu.
    struct Answers: Equatable, Sendable {
        var deny: Answer?
        var buttons: [Answer]
        var more: [Answer]
        /// The default, which ⌘↩ gives: an answer for this once, never one that is remembered.
        var once: Answer? { buttons.last { $0.kind == .allowOnce } }
        /// Whether Deny is for this once, and so takes Esc.
        var deniesOnce: Bool { deny?.kind == .rejectOnce }
        /// The answer that is remembered, which ⌥⌘↩ gives.
        var remembered: Answer? { buttons.first { $0.option != .once && $0.id != once?.id } }
    }
    static func answers(_ approval: ChatApproval, harness: String, command: String? = nil) -> Answers {
        let withheld = withheld(approval, harness: harness, command: command)
        let choices = approval.offered.filter { !withheld || !records($0.option, harness: harness) }
        func made(_ choice: ChatApprovalChoice) -> Answer {
            var kept = choice.option == .deny || choice.option == .once ? nil : keeps(choice.option, harness: harness, kind: approval.kind)
            if let place = kept, let rule = rule(choice.option, approval, harness: harness) {
                kept = (place.hasSuffix(".") ? String(place.dropLast()) : place) + ": " + rule
            }
            let title = choice.label ?? title(choice.option, harness: harness, kind: approval.kind)
            let help = choice.label ?? kept ?? (choice.option == .deny ? "Don’t let it. To say what to do instead, write it in the message field and press Return" : "Only this time")
            return Answer(id: choice.id, option: choice.option, title: title, help: help, keeps: choice.label == nil ? kept : nil,
                          kind: choice.kind)
        }
        var buttons: [Answer] = [], used: Set<String> = []
        for option in allowing(approval, harness: harness) {
            guard let choice = choices.first(where: { $0.option == option && !used.contains($0.id) }) else { continue }
            buttons.append(made(choice))
            used.insert(choice.id)
        }
        // Deny is the refusal for this once where the harness has one; one that is remembered goes in the menu.
        let deny = (choices.first { $0.kind == .rejectOnce } ?? choices.first { $0.option == .deny }).map(made)
        if let deny { used.insert(deny.id) }
        return Answers(deny: deny, buttons: buttons, more: choices.filter { !used.contains($0.id) }.map(made))
    }
    /// The key an answer's button takes on the first card that waits (`first`). ⌘↩ gives the answer for this once,
    /// ⌥⌘↩ the one that is remembered, and Esc a refusal for this once, while find's bar does not have it. Once a note
    /// is written in the composer, ⌘↩ denies with it and nothing else takes a key: the note is never dropped by an
    /// answer that allows. Until the end of what is asked has been in view (`seen`), no answer that allows takes one.
    static func key(_ answer: Answer, of answers: Answers, first: Bool, note: String, finding: Bool, seen: Bool = true) -> ChatCardKey {
        guard first else { return .none }
        let isDeny = answer.id == answers.deny?.id
        guard isDeny || seen else { return .none }
        if !note.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return isDeny ? .command : .none }
        if isDeny { return answers.deniesOnce && !finding ? .escape : .none }
        if answer.id == answers.once?.id { return .command }
        if answer.id == answers.remembered?.id { return .optionCommand }
        return .none
    }
    /// The same for a plan's answers: ⌘↩ Start, in the mode chosen beside it, and Esc Keep Planning; with what to
    /// change written in the composer, ⌘↩ keeps planning with it, and Start takes none. Without a plan (`planless`)
    /// nothing starts by a key.
    static func planKey(_ option: ChatApproval.Option, first: Bool, feedback: String, finding: Bool, planless: Bool = false) -> ChatCardKey {
        guard first else { return .none }
        if !feedback.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return option == .deny ? .command : .none }
        switch option {
        case .deny: return finding ? .none : .escape
        case .session, .once: return planless ? .none : .command
        case .always: return .none
        }
    }

    /// The harness by its name, for "tell Claude Code what to do instead".
    static func name(_ harness: String) -> String { Harness.named(harness).name }

    /// A plan's answers, in the order of its card: Keep Planning at the left, then the modes Start can go on in, Ask
    /// First and Accept Edits, which is the default as in Claude Code's own terminal.
    static func planning(_ approval: ChatApproval) -> [ChatApproval.Option] {
        [.deny, .once, .session].filter(approval.options.contains)
    }
    /// The modes a plan's Start can go on in, and the one chosen until the person picks another: Ask First where no plan came.
    static func starts(_ approval: ChatApproval) -> [ChatApproval.Option] { planning(approval).filter { $0 != .deny } }
    static func start(_ approval: ChatApproval) -> ChatApproval.Option? {
        let starts = starts(approval)
        return starts.contains(.session) && !approval.planless ? .session : starts.first
    }
    /// An answer of a plan's card in words: the mode that the work goes on in, by the names of the composer's menu.
    static func plan(_ option: ChatApproval.Option) -> String {
        switch option {
        case .session, .always: ChatPermissionMode.acceptEdits
        case .once: ChatPermissionMode.askFirst
        case .deny: "Keep Planning"
        }
    }
    /// What the card of a plan asks, its refusal and its start. Without a plan it asks for none to be started on.
    static func planTitle(_ approval: ChatApproval, harness: String) -> String { approval.planless ? "\(name(harness)) sent no plan" : "Start on this plan?" }
    static func planRefusal(_ approval: ChatApproval) -> String { approval.planless ? "Ask for the Plan" : plan(.deny) }
    static func planStart(_ approval: ChatApproval) -> String { approval.planless ? "Start Anyway" : "Start" }
    /// In the plan's place where none came: a model that can't write its file gives the plan in its reply.
    static let noPlan = "It asks to start all the same. If the plan isn’t in its reply above, ask for it, or write below what to do instead."
    /// What an answer of a plan does, for its help.
    static func planHelp(_ option: ChatApproval.Option, harness: String, planless: Bool = false) -> String {
        if planless {
            switch option {
            case .session, .always: return "Start with no plan shown, and make changes without asking"
            case .once: return "Start with no plan shown, and ask before each change"
            case .deny: return "Ask \(name(harness)) for the plan, and start nothing"
            }
        }
        return switch option {
        case .session, .always: "Start on the plan, and make its changes without asking"
        case .once: "Start on the plan, and ask before each change"
        case .deny: "Plan on. To say what to change, write it in the message field and press Return"
        }
    }
    /// One line for a plan that has been answered, with what the person wrote when they asked for more planning.
    static func planned(_ approval: ChatApproval, feedback: String? = nil) -> String {
        switch approval.resolution {
        case .chosen(.session), .chosen(.always): return approval.planless ? "Started without a plan, accepting edits" : "Started on the plan, accepting edits"
        case .chosen(.once): return approval.planless ? "Started without a plan, asking first" : "Started on the plan, asking first"
        case .chosen(.deny):
            let words = (feedback ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            return words.isEmpty ? approval.planless ? "Asked for the plan" : "Kept planning" : "Kept planning: " + words
        case .cancelled: return "Plan not answered"
        case nil: return "Waiting"
        }
    }
    /// One line for a plan in the records, by how its call ended.
    static func planned(_ call: ChatToolCall) -> String {
        switch call.status {
        case .done: "Plan accepted"
        case .failed: "Kept planning"
        case .pending, .running, .runsOn, .ranOn: "Plan"
        case .cancelled: "Plan not answered"
        }
    }

    /// One line for an approval that has been answered: "Allowed this command for this chat".
    static func resolved(_ approval: ChatApproval, harness: String) -> String {
        switch approval.resolution {
        case .chosen(.once): approval.unasked ? "Allowed in this folder" : "Allowed once"
        case .chosen(let option) where option != .deny:
            title(option, harness: harness, kind: approval.kind).hasPrefix("Always Allow ")
                ? "Always allowed" + title(option, harness: harness, kind: approval.kind).dropFirst("Always Allow".count).lowercased()
                : "Allowed" + title(option, harness: harness, kind: approval.kind).dropFirst("Allow".count).lowercased()
        case .chosen: "Denied"
        case .cancelled: "Not answered"
        case nil: "Waiting"
        }
    }
}

/// What the person has chosen on a question's card, part by part, and the answer it makes.
struct ChatAnswers: Equatable, Sendable {
    private(set) var chosen: [[String]]
    /// The words written in each part's "Other…" field.
    var other: [String]
    /// Whether "Other…" is chosen in each part.
    private(set) var writing: [Bool]
    /// The parts the person has chosen or written something in.
    private var touched: Set<Int> = []
    let question: ChatQuestion

    /// A part that takes one answer comes with the choice the model recommends chosen, as its label says.
    init(_ question: ChatQuestion) {
        self.question = question
        chosen = question.parts.map { part in
            guard !part.multiple, let recommended = part.choices.first(where: { $0.label.hasSuffix("(Recommended)") }) else { return [] }
            return [recommended.label]
        }
        other = question.parts.map { _ in "" }
        writing = question.parts.map { _ in false }
    }

    func picked(_ part: Int, _ label: String) -> Bool { chosen[part].contains(label) }

    /// One choice of a part. A part that takes one answer keeps only this one, and leaves "Other…".
    mutating func choose(_ part: Int, _ label: String) {
        touched.insert(part)
        if question.parts[part].multiple {
            if let index = chosen[part].firstIndex(of: label) { chosen[part].remove(at: index) } else { chosen[part].append(label) }
        } else {
            chosen[part] = [label]
            writing[part] = false
        }
    }

    /// "Other…" chosen or not. In a part that takes one answer it takes the place of the choices.
    mutating func write(_ part: Int, _ on: Bool = true) {
        touched.insert(part)
        writing[part] = on
        if on, !question.parts[part].multiple { chosen[part] = [] }
    }

    /// The labels chosen, in the order the card has them, and the words written last.
    var answers: [[String]] {
        question.parts.indices.map { index in
            question.parts[index].choices.map(\.label).filter { chosen[index].contains($0) } + own(index)
        }
    }
    /// The person's own words, in the parts where "Other…" is chosen.
    var words: [String] { question.parts.indices.flatMap(own) }
    private func own(_ part: Int) -> [String] {
        let words = other[part].trimmingCharacters(in: .whitespacesAndNewlines)
        return writing[part] && !words.isEmpty ? [words] : []
    }
    /// Every part has an answer.
    var ready: Bool { answers.allSatisfy { !$0.isEmpty } }
    /// What the person chose or wrote on the card themselves, part by part: a choice that came chosen, as the model
    /// recommends it, is no answer of theirs until they answer with it.
    var ticked: [[String]] { answers.enumerated().map { touched.contains($0.offset) ? $0.element : [] } }

    /// Each question that has an answer, with it.
    static func chosen(_ questions: [String], _ answers: [[String]]) -> [(question: String, answer: String)] {
        zip(questions, answers).compactMap { question, answer in
            let words = answer.filter { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
            return words.isEmpty ? nil : (question, words.joined(separator: ", "))
        }
    }
    /// The person's own words, after what they had chosen, for a model that is to read both in one: `"Which size?"="Large"`,
    /// as Claude Code writes answers itself.
    static func said(_ words: String, with chosen: [(question: String, answer: String)]) -> String { before(chosen) + words }
    /// The words alone again.
    static func own(_ said: String, with chosen: [(question: String, answer: String)]) -> String {
        said.hasPrefix(before(chosen)) ? String(said.dropFirst(before(chosen).count)) : said
    }
    private static func before(_ chosen: [(question: String, answer: String)]) -> String {
        chosen.isEmpty ? "" : chosen.map { "\"\($0.question)\"=\"\($0.answer)\"" }.joined(separator: ", ") + "\n\n"
    }

    /// Skip answers nothing to every part.
    static func skipped(_ question: ChatQuestion) -> [[String]] { question.parts.map { _ in [] } }

    /// One line for a question that has been answered.
    static func resolved(_ question: ChatQuestion) -> String {
        switch question.resolution {
        case .answered(let answers):
            let words = answers.flatMap { $0 }
            return words.isEmpty ? "Skipped" : "Answered: " + words.joined(separator: ", ")
        case .said(let ticked):
            let chosen = ticked.flatMap { $0 }
            return "Answered in your own words" + (chosen.isEmpty ? "" : " · chose " + chosen.joined(separator: ", "))
        case .cancelled: return "Not answered"
        case nil: return "Waiting"
        }
    }
}

/// A message the person sent while a turn ran. The model reads it after the step under way, or it goes once the turn has ended.
struct ChatQueuedMessage: Equatable, Identifiable, Sendable {
    let id = UUID()
    var text: String
    var attachments: [ChatAttachment] = []
    /// What the person wrote to do instead of a call they refused: it goes once the turn has ended, also when the
    /// refusal ended it, as Pi's may.
    var instead = false
    /// It waited in a composer that a quit or a move to the terminal closed: it goes when the person says so, and not by
    /// itself (see `ChatSessionController.resting`).
    var kept = false
    /// When it is read (ChatMidway.swift).
    var when = ChatWhen.end
    /// The engine has it for the turn that runs, under this id. Empty while it is on its way there.
    var given: String? = nil
    /// The harness begins the next turn with it, should this one end before it is read.
    var stays = false
    var written = ContinuousClock.now
    /// The same by the clock on the wall, for the records.
    var at = Date()
    /// What was known of one that is kept as the composer closed: whether the harness had it then.
    var left: KeptComposer.Message.Left?
    /// Why it waits for the person though it was given: "OpenCode answered with an error".
    var why: String?
    /// The harness had it as the app went, and nothing says whether the model read it.
    var doubted = false
    /// The id under which the harness may have begun with it after all: it waits no more once the harness says so.
    var had: String?
    /// The model may have it, or didn't take it twice: only the person's own Send gives it again, never another message's.
    var unsure: Bool { kept && (doubted || why != nil) }
    /// The turn is stopped for it, and it says so to the model.
    var stopped = false
    /// The chat is on its own and went in circles: once the model has read this, what it repeats counts afresh (`ChatSessionController.tellAlone`).
    var afresh = false
    /// The app's own: a failure of the project's check that goes back (`CheckMessage`).
    var returned: Bool { CheckMessage.isOne(text) }
    /// What the person wrote, on lines in Review too: by that it is found in the records.
    var asked: String { ChatLineNote.asked(text, attachments) }
    /// No words of the person's: that, or what has the harness go on while nobody is there (`AwayWords.goOn`).
    var own: Bool { returned || AwayWords.isOne(text) }
    /// The app's line for a chat on its own that went wrong (`AloneSlip`).
    var tells: Bool { AloneSlip.of(text) != nil }
    /// A message of the person's that goes by itself after the step under way.
    var next: Bool { when == .step && !kept && !own }
}

/// The key that answers a card's button, if any (see `ChatApprovalWords.key`).
enum ChatCardKey: Equatable, Sendable {
    case none, command, optionCommand, escape

    /// The key for a button's help.
    var hint: String {
        switch self {
        case .none: ""
        case .command: " (⌘↩)"
        case .optionCommand: " (⌥⌘↩)"
        case .escape: " (Esc)"
        }
    }
}

/// The button at the end of the composer: Send while nothing runs, Stop while a turn does.
enum ChatComposerAction: Equatable, Sendable {
    case send
    /// Send, but there is nothing to send.
    case empty
    case stop

    static func of(_ status: ChatSession.Status, draft: String, attachments: Int = 0) -> ChatComposerAction {
        switch status {
        case .working, .waitingApproval, .waitingQuestion, .retrying: return .stop
        case .starting, .idle, .ended: break
        }
        return draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && attachments == 0 ? .empty : .send
    }
}

/// What Return does with the words in the composer, and the button beside them: while a turn runs they wait for its
/// end, and while a card waits that can be refused they answer it.
enum ChatComposerSend: Equatable, Sendable {
    case send, queue
    /// The model reads it after the step under way.
    case add
    /// Refuses the card, with the words as what to do instead.
    case deny
    /// Plans on, with the words as what to change.
    case revise
    /// Answers a question with the words, in place of its choices.
    case answer
    /// Writes the kept prompt that is named into the field, and sends nothing.
    case insert

    /// Nil with nothing to send. `card`: the approval that what is written answers (`ChatSessionController.answering`).
    /// `question`: it answers a question (`ChatSessionController.questioned`).
    static func of(_ status: ChatSession.Status, draft: String, attachments: Int = 0, card: ChatApproval? = nil, question: Bool = false, adds: Bool = false) -> ChatComposerSend? {
        if draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, attachments == 0 { return nil }
        if let card { return card.plan != nil ? .revise : .deny }
        if question { return .answer }
        return ChatComposerAction.of(status, draft: draft, attachments: attachments) == .stop ? adds ? .add : .queue : .send
    }

    /// What the button says beside its arrow, where it does something else than send. Nil for Send.
    var word: String? {
        switch self {
        case .send: nil
        case .queue: "Queue"
        case .add: "Add"
        case .deny: "Deny with This"
        case .revise: "Keep Planning"
        case .answer: "Reply with This"
        case .insert: "Insert"
        }
    }
    /// It answers a card that waits. The message can be queued on purpose then, to go once the turn has ended.
    var answers: Bool { [.deny, .revise, .answer].contains(self) }

    func help(_ name: String) -> String {
        switch self {
        case .send: "Send (Return)"
        case .queue: "Queue (Return): it is sent when \(name) finishes"
        case .add: "Add to what \(name) does (Return): it reads this after its step, and goes on"
        case .deny: "Deny, and tell \(name) this instead (Return)"
        case .revise: "Keep planning, with this changed (Return)"
        case .answer: "Answer \(name) with this, in place of the choices (Return)"
        case .insert: "Write the prompt into the field (Return). It isn’t sent."
        }
    }
}

/// The modes the composer's menu offers. A mode that means the same in every harness has the same name in each, and
/// the harness's own name under it; a mode of one harness's own keeps its name.
struct ChatPermissionMode: Equatable, Sendable, Identifiable {
    var permission: ChatPermission
    var title: String
    var note: String?
    var symbol: String
    /// A symbol after its name that stays where only the mode's own has room, as the lock of one that keeps to a folder.
    var mark: String?
    /// Why it asks now, although it is Don't Ask in This Folder.
    var asks: String?
    var id: String { permission.rawValue }

    /// The names that every harness's modes share.
    static let askFirst = "Ask First"
    static let acceptEdits = "Accept Edits"
    static let plan = "Plan"
    static let auto = "Auto"
    static let neverAsk = "Never Ask"
    /// The line over a chat from last time that comes back in Never Ask.
    static let stillNeverAsk = "This chat is still in Never Ask, as it was left: its tools run without asking."
    static let never = "Never asks before it acts"

    static func modes(_ harness: String) -> [ChatPermissionMode] {
        if harness == "codex" {
            return [ChatPermissionMode(permission: .plan, title: "Read Only", note: "Asks before it changes anything", symbol: "eye"),
                    ChatPermissionMode(permission: .ask, title: askFirst, note: "Asks before changes and unfamiliar commands", symbol: "hand.raised"),
                    ChatPermissionMode(permission: .auto, title: auto, note: "Works in the project, asks to go further", symbol: "checkmark.shield"),
                    ChatPermissionMode(permission: .bypass, title: neverAsk, note: "Full Access: never asks, and has no sandbox", symbol: "exclamationmark.shield")]
        }
        // Claude Code's modes as Shift-Tab goes through them in its terminal, and as `-p` takes them.
        return [ChatPermissionMode(permission: .ask, title: askFirst, note: "Asks before each edit and each command", symbol: "hand.raised"),
                ChatPermissionMode(permission: .acceptEdits, title: acceptEdits, note: "Edits files without asking, asks before commands", symbol: "pencil"),
                ChatPermissionMode(permission: .plan, title: plan, note: "Reads and plans, and changes nothing", symbol: "list.bullet.clipboard"),
                ChatPermissionMode(permission: .auto, title: auto, note: "Claude Code decides what needs asking", symbol: "checkmark.shield"),
                ChatPermissionMode(permission: .bypass, title: neverAsk, note: "Bypass Permissions: " + never.lowercased(), symbol: "exclamationmark.shield")]
    }

    /// The app's own mode of a chat that is kept to its folder, with its lock while macOS says that the fence holds. `asks`: why
    /// it doesn't hold all of the chat now. The mode asks then, and is not called by a name that says otherwise.
    static func inFolder(held: Bool, asks: String? = nil) -> ChatPermissionMode {
        ChatPermissionMode(permission: .inFolder, title: asks == nil ? "Don’t Ask in This Folder" : "Asks for Now",
                           note: asks.map(FenceWords.asks) ?? "Edits and commands run, web pages and MCP ask",
                           symbol: asks == nil ? "hand.raised.slash" : "hand.raised", mark: held && asks == nil ? Fence.lockMark : nil, asks: asks)
    }

    static func named(_ permission: ChatPermission, harness: String) -> ChatPermissionMode {
        // Codex has no mode of its own for Accept Edits: the engine runs it as Auto.
        modes(harness).first { $0.permission == permission }
            ?? (harness == "codex" && permission == .acceptEdits ? modes(harness).first { $0.permission == .auto } : nil)
            ?? ChatPermissionMode(permission: permission, title: title(permission.rawValue), symbol: "shield")
    }

    /// A mode the menu has no item for, in words: Claude Code's "dontAsk" is "Don't Ask", and Codex's "on-failure
    /// workspace-write" is "On Failure, Workspace Write".
    static func title(_ word: String) -> String {
        if word == "dontAsk" { return "Don't Ask" }
        return word.split(separator: " ").map { part in
            var spaced = ""
            for character in part {
                if character.isUppercase, let last = spaced.last, last.isLowercase { spaced.append(" ") }
                spaced.append(character == "-" || character == "_" ? " " : character)
            }
            return spaced.split(separator: " ").map { $0.prefix(1).uppercased() + $0.dropFirst() }.joined(separator: " ")
        }.joined(separator: ", ")
    }
}

/// A reasoning effort in words. "xhigh" is the harnesses' name for it in commands and settings; menus call it Extra High.
enum ChatEffort {
    /// What a harness says of its effort.
    struct Standing: Equatable, Sendable {
        /// The level the next message goes with. Nil where the harness doesn't say.
        var now: String?
        /// The harness's own level, which it goes by until another is chosen. Nil where that isn't known.
        var own: String?
        /// The harness can be told to go by its own level again, also where it doesn't say which that is.
        var returns = false
    }

    /// A line of the model menu's Effort.
    struct Choice: Equatable, Identifiable {
        /// The level. Nil is the harness's own, which it doesn't name.
        var id: String?
        var title: String
        /// The next message goes with it.
        var on: Bool
        /// It is the one the harness goes by until another is chosen.
        var usual = false
    }

    /// The levels, least first, with a mark on exactly one: what the next message goes with, as the harness says it, else as
    /// it was chosen. The harness's own is marked as the usual one. While it goes by one that it doesn't say, or where its own
    /// isn't known, there is a Default instead, marked while nothing was chosen, and there to go back to.
    static func choices(_ efforts: [String], chosen: String?, standing: Standing) -> [Choice] {
        guard !efforts.isEmpty else { return [] }
        // Some harnesses list their own as a level of its own, at the end.
        let mark = standing.now ?? chosen ?? (efforts.contains(own) ? own : nil)
        var levels = efforts.filter { $0 == own } + efforts.filter { $0 != own }
        // A level from the harness's settings, or from its terminal, may be none of those it is asked for here.
        for level in [mark, standing.own].compactMap({ $0 }) where !levels.contains(level) { levels.insert(level, at: level == own ? 0 : levels.count) }
        let unnamed = mark == nil || standing.own == nil && standing.returns && !levels.contains(own)
        return (unnamed ? [Choice(id: nil, title: title(own), on: mark == nil, usual: true)] : [])
            + levels.map { Choice(id: $0, title: title($0), on: $0 == mark, usual: !unnamed && $0 == (levels.contains(own) ? own : standing.own)) }
    }
    static let own = "default"

    /// The words the harnesses have for how much a model thinks, least first.
    private static let scale = ["off", "none", "minimal", "low", "medium", "high", "xhigh", "max", "ultra"]
    /// What stands at the end of each level's row: that it is the usual one, and at the two ends that they are the quickest and
    /// the slowest. Those only where the harness's words are steps of one scale, and the model thinks at all (`thinks`).
    static func notes(_ choices: [Choice], thinks: Bool) -> [String] {
        let named = choices.indices.filter { ![nil, own].contains(choices[$0].id) }
        let steps = named.map { choices[$0].id.flatMap { scale.firstIndex(of: $0.lowercased()) } ?? -1 }
        let ends = thinks && steps.count > 2 && !steps.contains(-1) && zip(steps, steps.dropFirst()).allSatisfy(<)
        return choices.indices.map { at in
            choices[at].usual ? "usual" : !ends ? "" : at == named.first ? "quickest" : at == named.last ? "slowest" : ""
        }
    }

    /// What each harness last said its own effort is, for each model. Claude Code's records, Pi's and an agent's have the level
    /// of each reply and not whether it was chosen, and none of them says its own in a chat that goes on at a level: without
    /// this every chat from last time would read as one where an effort was chosen. The app keeps it; the checks don't.
    /// Observed: a page that stands open learns of it as a chat elsewhere hears it.
    @MainActor @Observable final class Owns {
        static let shared = Owns()
        static let key = "ChatOwnEfforts", levelsKey = "ChatEffortLevels", splitsKey = "ChatUltracode"
        /// Nil: for as long as the app runs.
        var defaults: UserDefaults? {
            didSet {
                said = defaults?.dictionary(forKey: Self.key) as? [String: String] ?? [:]
                offered = defaults?.dictionary(forKey: Self.levelsKey) as? [String: [String]] ?? [:]
                splitting = Set(defaults?.stringArray(forKey: Self.splitsKey) ?? [])
            }
        }
        private var said: [String: String] = [:]
        /// Which efforts it offered, so that one can be chosen before a chat begins. An empty list: it ran with the model and
        /// offered none.
        private var offered: [String: [String]] = [:]
        /// Where it has Ultracode.
        private var splitting: Set<String> = []

        /// Stands in the place of a model for all those that a harness treats alike.
        private static let every = "*"
        /// A name of Claude Code's own models, an alias of one, or what may be either: those have levels of their own there.
        static func claudes(_ model: String) -> Bool {
            let low = model.lowercased()
            return ["default", "best"].contains(low) || ["claude", "opus", "sonnet", "haiku", "fable", "mythos"].contains(where: low.contains)
        }
        /// Whether what the harness says of its levels with one model holds for the others as well, as its program has it (read in
        /// December 2026). Claude Code 2.1.353 gives every model it doesn't know the levels of its default
        /// (`ClaudeStreamModel.find`). Codex is asked for the same three with any (`CodexAppServerEngine.levels`). Mistral Vibe
        /// 3.2.4 has one list for a model whose settings name none, as the app's recipe does, and Hermes Agent 1.0.4 one for
        /// all. Pi 1.10.0 goes by whether the model was registered as one that thinks (`Recipe.piModel`). Oh My Pi and OpenCode
        /// go by the model's name, and of the others nothing is known: what they said holds for that model alone.
        private static func alike(_ harness: String, _ model: String, thinks: Bool?) -> Bool {
            switch harness {
            case "codex", "vibe", "hermes": true
            case "claude": !claudes(model)
            case "pi": thinks == true
            default: false
            }
        }
        /// What was said last where that holds for the model too, then what was said of the model itself. What an earlier version
        /// of the app kept has only the models: there it holds where all of them say the same.
        private func known<Value: Hashable>(_ kept: [String: Value], _ harness: String, _ model: String, thinks: Bool?) -> Value? {
            guard Self.alike(harness, model, thinks: thinks) else { return kept[harness + " " + model] }
            if let last = kept[harness + " " + Self.every] ?? kept[harness + " " + model] { return last }
            let others = Set(kept.filter { $0.key.hasPrefix(harness + " ") && Self.alike(harness, String($0.key.dropFirst(harness.count + 1)), thinks: true) && $0.value as? [String] != [] }.values)
            return others.count == 1 ? others.first : nil
        }
        /// Where what it says of this model is written: for the model, and for those it treats alike.
        private static func places(_ harness: String, _ model: String, thinks: Bool?) -> [String] {
            [harness + " " + model] + (alike(harness, model, thinks: thinks) ? [harness + " " + every] : [])
        }

        func splits(_ harness: String, _ model: String) -> Bool {
            guard !model.isEmpty else { return false }
            return Self.places(harness, model, thinks: nil).contains(where: splitting.contains)
                || Self.alike(harness, model, thinks: nil) && splitting.contains { $0.hasPrefix(harness + " ") && Self.alike(harness, String($0.dropFirst(harness.count + 1)), thinks: nil) }
        }
        func keepSplits(_ harness: String, _ model: String) {
            guard !model.isEmpty else { return }
            let places = Self.places(harness, model, thinks: nil)
            guard !places.allSatisfy(splitting.contains) else { return }
            splitting.formUnion(places)
            defaults?.set(splitting.sorted(), forKey: Self.splitsKey)
        }
        /// The levels the harness has for a model, as far as that is certain before it runs with it. `thinks`: whether the model
        /// does, which some go by.
        func levels(_ harness: String, _ model: String, thinks: Bool? = nil) -> [String]? {
            if harness == "codex" { return CodexAppServerEngine.levels }
            guard !model.isEmpty, !lacks(harness, model, thinks: thinks) else { return nil }
            return known(offered, harness, model, thinks: thinks).flatMap { $0.isEmpty ? nil : $0 }
        }
        /// Whether a first chat with any model like this one says it for this one too.
        static func anyTells(_ harness: String, _ model: String, thinks: Bool?) -> Bool { alike(harness, model, thinks: thinks) }
        /// Whether it is known that the harness has none for this model: it ran with it and offered none. Pi says so of every
        /// model that is registered as one that doesn't think.
        func lacks(_ harness: String, _ model: String, thinks: Bool? = nil) -> Bool {
            offered[harness + " " + model] == [] || harness == "pi" && thinks == false
        }
        func keep(levels: [String], _ harness: String, _ model: String, thinks: Bool? = nil) {
            guard !model.isEmpty else { return }
            // That it offered none is said of this model alone.
            let places = levels.isEmpty ? [harness + " " + model] : Self.places(harness, model, thinks: thinks)
            guard places.contains(where: { offered[$0] != levels }) else { return }
            for place in places { offered[place] = levels }
            defaults?.set(offered, forKey: Self.levelsKey)
        }

        /// The harness's own level. Pi keeps one for each model in its settings, the others one for all.
        func own(_ harness: String, _ model: String) -> String? { known(said, harness, model, thinks: nil) }
        func keep(_ level: String?, _ harness: String, _ model: String) {
            guard !model.isEmpty else { return }
            let places = Self.places(harness, model, thinks: nil)
            guard places.contains(where: { said[$0] != level }) else { return }
            for place in places { said[place] = level }
            defaults?.set(said, forKey: Self.key)
        }
    }

    static func title(_ effort: String) -> String {
        switch effort.lowercased() {
        case "xhigh": "Extra High"
        case "": "Default"
        default: effort.prefix(1).uppercased() + effort.dropFirst()
        }
    }
}

/// The line under a turn at work: what it does, how fast and for how long.
enum ChatProgress {
    /// What the open turn does now, in a word.
    static func doing(_ turn: ChatTurn?) -> String {
        guard let turn else { return "Starting" }
        // What waits for the person says so first, a subagent's too, whose card is in the column.
        let waits = turn.items.contains { item in
            switch item.content {
            case .approval(let approval): approval.pending
            case .question(let question): question.pending
            default: false
            }
        }
        if waits { return "Waiting for you" }
        for item in turn.items.reversed() where item.parent == nil {
            switch item.content {
            case .thinking(let thinking) where thinking.streaming: return "Thinking"
            case .assistant(let text) where text.streaming: return "Writing"
            case .tool(let call) where call.status == .running || call.status == .pending:
                return call.kind == .execute ? "Running a command" : "Working"
            case .compaction(let compaction) where !compaction.done: return "Compacting"
            default: return "Working"
            }
        }
        return "Working"
    }

    /// "0:41", "12:05", "1:02:03".
    static func clock(_ seconds: TimeInterval) -> String {
        let whole = max(0, Int(seconds)), hours = whole / 3600, minutes = whole / 60 % 60, rest = whole % 60
        return hours > 0 ? String(format: "%d:%02d:%02d", hours, minutes, rest) : String(format: "%d:%02d", minutes, rest)
    }

    /// "Thought for 9 s", "Thought for 1 min 5 s", or "Thinking…" while it goes on.
    static func thought(_ thinking: ChatThinking, seconds: TimeInterval?) -> String {
        if thinking.streaming { return "Thinking…" }
        guard let seconds else { return "Thought" }
        let whole = max(1, Int(seconds.rounded()))
        return whole < 60 ? "Thought for \(whole) s" : "Thought for \(whole / 60) min" + (whole % 60 > 0 ? " \(whole % 60) s" : "")
    }
}

/// A short diff's lines with the numbers the column shows beside them: the new file's for a line that is there,
/// the old one's for a line that went.
struct ChatDiffLine: Equatable, Identifiable {
    var id: Int
    var number: Int?
    var line: DiffModel.Line?

    /// The lines of every hunk, a gap between hunks, at most `limit` of them.
    static func lines(_ diff: DiffModel, limit: Int = 80) -> (lines: [ChatDiffLine], more: Int) {
        var lines: [ChatDiffLine] = [], total = 0
        for (index, hunk) in diff.hunks.enumerated() {
            if index > 0 {
                if lines.count < limit { lines.append(ChatDiffLine(id: lines.count, number: nil, line: nil)) }
            }
            var old = hunk.oldStart, new = hunk.newStart
            for line in hunk.lines {
                total += 1
                let number: Int
                switch line.kind {
                case .context: number = new; old += 1; new += 1
                case .removed: number = old; old += 1
                case .added: number = new; new += 1
                }
                if lines.count < limit { lines.append(ChatDiffLine(id: lines.count, number: diff.numbered ? number : nil, line: line)) }
            }
        }
        return (lines, max(0, total - lines.filter { $0.line != nil }.count))
    }

    /// All that a card shows of a change, as text: each file's path and its lines.
    static func whole(_ diffs: [DiffModel]) -> String { diffs.map { $0.path + "\n" + text($0) }.joined(separator: "\n") }

    /// The change as text, each line behind its sign and the parts under "@@" as `diff -u` has them: what Copy copies.
    static func text(_ diff: DiffModel) -> String {
        diff.hunks.map { hunk in
            let head = diff.numbered ? "@@ -\(hunk.oldStart),\(hunk.oldCount) +\(hunk.newStart),\(hunk.newCount) @@\n" : ""
            return head + hunk.lines.map { ($0.kind == .added ? "+" : $0.kind == .removed ? "-" : " ") + $0.text }.joined(separator: "\n")
        }.joined(separator: "\n")
    }
}

extension ChatSessionController {
    /// Sends what the person wrote, and empties the field. Nothing happens while a turn runs or with nothing to send.
    /// What could not be sent goes back into the field. A message written again in place of an earlier one first takes
    /// the conversation back to before that one (see `edit`).
    func submit() async throws {
        guard ChatComposerAction.of(status, draft: draft, attachments: attachments.count) == .send else { return }
        // Behind the messages that were kept, in their order: one that goes alone would overtake them.
        if resting, editing == nil {
            queue()
            return sendResting(all: false)
        }
        var text = draft.trimmingCharacters(in: .whitespacesAndNewlines), files = attachments
        draft = ""
        attachments = []
        sends += 1
        // While its program starts, the message waits in the queue, where it shows and can be changed or taken out, and
        // goes once the program is ready: a message that left the composer and showed nowhere looked lost.
        if runningEngine == nil, editing == nil {
            let waiting = ChatQueuedMessage(text: text, attachments: files)
            // The first of them stands in the conversation from now on (ChatWay.swift), and only the others over the composer.
            if way == nil, held == nil, queued.isEmpty { stand(waiting, fresh: true) }
            queued.append(waiting)
            do { _ = try await ready() } catch {
                // It stays there, with a card that says why. A program that could not start gives every other message that waited for
                // it back to the composer, in the order sent and before what is written there now: the first to hear of it lost the
                // others (code review 2).
                if !stumbled(over: error) {
                    opening = false
                    unqueue()
                }
                throw error
            }
            // Taken out, changed or sent with Send Now meanwhile. The messages sent while it started go in the order
            // sent: the first now, the rest as a turn's queue goes, once the turn the first began has ended. Each one
            // waited on its own, and the one that woke first was not always the first sent (QA round 4, N1). One that a
            // quit had left in the queue goes before them: it kept this one from ever going.
            guard queued.contains(where: { $0.id == waiting.id }), !opening else { return }
            release(all: false)
            let first = queued[queued.firstIndex { !$0.kept } ?? 0]
            leaves([first], as: first)
            (text, files) = (first.text, first.attachments)
            opening = true
        }
        do {
            if let editing {
                between = ChatQueuedMessage(text: text, attachments: files)
                defer { between = nil }
                try await rewind(editing)
            }
            try await send(text, attachments: files)
        } catch {
            // What did not go comes back first, with what still waited after it, before what is written now. The one that stands in the
            // conversation stays there.
            opening = false
            if way?.failed != nil { throw error }
            queued.insert(ChatQueuedMessage(text: text, attachments: files), at: 0)
            unqueue()
            throw error
        }
    }

    /// Return in the composer: sends the message, and while a turn runs adds it to what the model does: it is read after the step
    /// under way, as in the terminals of most harnesses. While a card waits, what the composer holds answers it (see `reply`).
    func enter() async throws {
        let text = draft.trimmingCharacters(in: .whitespacesAndNewlines), files = attachments
        if answering != nil || questioned != nil, !text.isEmpty || !files.isEmpty {
            draft = ""
            attachments = []
            if answering == nil { sends += 1 }
            do { try await reply(ChatQueuedMessage(text: text, attachments: files)) } catch {
                giveBack(text, files)
                throw error
            }
        } else if held != nil || underway != nil || ChatComposerAction.of(status, draft: draft, attachments: attachments.count) == .stop {
            // Behind what waits for the engine too: it would overtake it.
            queue(adds ? .step : .end)
        } else {
            try await submit()
        }
    }

    /// The card the composer answers while it waits: the first approval that can be refused, or a plan. The card has
    /// no field of its own: what to do instead is written in the composer.
    var answering: (id: String, approval: ChatApproval)? {
        guard editing == nil, let waiting = transcript.pendingApproval else { return nil }
        if waiting.approval.plan != nil { return waiting.approval.options.contains(.deny) ? waiting : nil }
        return ChatApprovalWords.answers(waiting.approval, harness: harness).deny == nil ? nil : waiting
    }
    /// What Escape does with the keys in the composer, once nothing of the composer's own is open.
    enum Escape: Equatable {
        /// Closes find's bar, as it does wherever the keys are.
        case find
        /// Refuses the first card that waits, for this once: its Deny, or its Keep Planning, says so.
        case refuse(String, ChatApproval)
        /// A card waits, and its refusal does not take the key: it is one for good, or words for it are written.
        case nothing
        /// Stops the turn, as in the harness's own terminal and as ⌘. does.
        case stop
    }
    /// The card has the key as its button says it, by the same rules. While one waits it never stops the turn: ⌘. does.
    var escape: Escape {
        if find.shown { return .find }
        guard let card = transcript.pendingApproval else { return .stop }
        let answers = ChatApprovalWords.answers(card.approval, harness: harness), own = answering?.id == card.id, words = own ? note : ""
        let key = card.approval.plan != nil ? ChatApprovalWords.planKey(.deny, first: true, feedback: words, finding: false)
            : answers.deny.map { ChatApprovalWords.key($0, of: answers, first: true, note: words, finding: false) }
        return own && key == .escape ? .refuse(card.id, card.approval) : .nothing
    }
    /// The question the composer answers while it waits, where no such card comes before it.
    var questioned: (id: String, question: ChatQuestion)? {
        guard editing == nil, answering == nil else { return nil }
        return transcript.pendingQuestion
    }

    /// Answers the card that waits with a message of the person's: a refusal has it as what to do instead, a plan is planned
    /// on with it, and a question has it as the answer, in place of its choices and with what was ticked in them. Where the
    /// harness takes no such answer, the question is taken back and the message goes at once, as the next one. False when
    /// no card waits for it.
    @discardableResult
    func reply(_ message: ChatQueuedMessage) async throws -> Bool {
        if let waiting = answering {
            try await refuse(waiting.id, waiting.approval, with: message)
            return true
        }
        guard let asked = questioned, let engine = runningEngine else { return false }
        let ticked = form(of: asked.id, asked.question).ticked
        let one = await outgoing(message.text, message.attachments), files = Self.seen(try await brought(one.files), by: sight)
        if try await !engine.answer(asked.id, saying: ChatUserMessage(text: one.text, attachments: files), with: ticked) {
            var next = message
            next.text = ChatAnswers.said(message.text, with: ChatAnswers.chosen(asked.question.parts.map(\.text), ticked))
            jumping = next
            await takeBack(question: asked.id, with: ticked)
        } else {
            wrote(message.text)
        }
        forms[asked.id] = nil
        return true
    }
    /// What could not go is in the composer again, before what is written there since.
    private func giveBack(_ text: String, _ files: [ChatAttachment]) {
        draft = [text, draft].filter { !$0.isEmpty }.joined(separator: "\n\n")
        attachments = files + attachments.filter { file in !files.contains { $0.id == file.id } }
    }
    /// What the composer holds, as a note on the card it answers: its words, or its files' names.
    var note: String {
        let words = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        return words.isEmpty ? attachments.map(\.title).joined(separator: ", ") : words
    }

    /// What Return does with what the composer holds now. Nothing while the folder waits for the person's trust: nothing
    /// goes before the answer.
    var sending: ChatComposerSend? {
        guard folderTrust == nil else { return nil }
        let does = ChatComposerSend.of(status, draft: draft, attachments: attachments.count, card: answering?.approval, question: questioned != nil, adds: adds)
        return does == .send && (held != nil || onItsWay) ? .queue : does
    }

    /// What the composer's field says while it is empty: what is written there answers a card that waits, or waits
    /// itself for the turn's end. A new chat's says what a message can hold, where that has room on one line: the field
    /// would lose the second with the first key.
    func hint(_ name: String, fits: (String) -> Bool = { _ in true }) -> String {
        if let waiting = answering {
            return waiting.approval.plan != nil && !waiting.approval.planless ? "Tell \(name) what to change in the plan…" : "Tell \(name) what to do instead…"
        }
        if questioned != nil { return "Answer in your own words…" }
        // The same from Return on: what is written before there is a turn waits for its end all the same.
        if ChatComposerAction.of(status, draft: "") == .stop || onItsWay { return (adds || onItsWay && capabilities.adding != .none ? "Add" : "Queue") + " a message for \(name)…" }
        guard loaded, said.isEmpty else { return "Reply to \(name)…" }
        return Self.opening(folder, fits)
    }
    /// The hint of a field for a first message, in a chat and on its project's page.
    static func opening(_ folder: String, _ fits: (String) -> Bool = { _ in true }) -> String {
        if LooseChats.is(folder) { return "Ask anything" }
        let whole = "Write a task, / for commands, @ for files"
        return fits(whole) ? whole : "Write a task…"
    }

    /// Refuses the card `id` with what the composer holds, as what to do instead, and empties the composer; a plan is
    /// planned on with it. The words go back into the composer if the answer could not be given.
    func refuse(_ id: String, _ approval: ChatApproval) async throws {
        let words = draft.trimmingCharacters(in: .whitespacesAndNewlines), files = attachments
        draft = ""
        attachments = []
        do { try await refuse(id, approval, with: ChatQueuedMessage(text: words, attachments: files)) } catch {
            giveBack(words, files)
            throw error
        }
    }
    /// A refusal has no place for files: a message with some goes into the turn beside it where the harness takes one there,
    /// and else as the next, once the turn has ended. Notes on lines are words, and go as such.
    private func refuse(_ id: String, _ approval: ChatApproval, with message: ChatQueuedMessage) async throws {
        let one = await outgoing(message.text, message.attachments)
        var words = one.text, after: ChatQueuedMessage?
        if !one.files.isEmpty {
            let files = Self.seen(try await brought(one.files), by: sight)
            if let engine = runningEngine, try await engine.steer(ChatUserMessage(text: one.text, attachments: files)) {
                wrote(message.text)
                (words, after) = (Self.beside, nil)
            } else {
                (words, after) = ("", ChatQueuedMessage(text: message.text, attachments: message.attachments, instead: true))
            }
        }
        if approval.plan != nil {
            try await decide(id, .deny, feedback: words)
        } else if let deny = ChatApprovalWords.answers(approval, harness: harness).deny {
            // Words that only name the message are for a harness that hears them with the refusal, and never a message.
            if words == Self.beside { try await respond(id, .deny, saying: words) } else {
                try await answer(id, choosing: deny.id, option: .deny, saying: words, own: !approval.choices.isEmpty, of: message)
            }
        }
        if words == Self.beside { feedback[id] = nil }
        guard let after else { return }
        if transcript.openTurn == nil {
            line?.pass()
            try await send(after.text, attachments: after.attachments)
        } else {
            queued.append(after)
        }
    }
    static let beside = "What to do instead is in the message that comes with this."

    /// Keeps the message for when the turn that runs has ended, or for the end of its step. Nothing to send keeps nothing.
    func queue(_ when: ChatWhen = .end) {
        let text = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty || !attachments.isEmpty else { return }
        var message = ChatQueuedMessage(text: text, attachments: attachments)
        // A command is the harness's to run, and it takes none before the turn's end.
        if when == .step, command(in: message) == nil { message.when = .step }
        queued.append(message)
        arrange()
        draft = ""
        attachments = []
        give()
    }
    /// Takes a queued message back: it is not sent.
    func unqueue(_ id: UUID) {
        let returned = queued.contains { $0.id == id && $0.returned }
        queued.removeAll { $0.id == id }
        if returned { checker?.withdrawn() }
    }

    /// A turn has ended. The queued messages go then as one, as the terminals send them; a turn the person stopped,
    /// or that the program's end cut short, gives them back to the composer instead, to be sent again or not.
    /// They wait there while another chat goes first (see ChatTurns.swift). `pressed`: the person had pressed Stop, however the turn
    /// ended then: it may have come to its end by itself in that moment, or with an error.
    func turnOver(_ stop: ChatTurn.Stop, pressed: Bool = false) {
        // What waits is kept as it was when the app began to go, and is not sent on the way out.
        guard !leaving else { return }
        opening = false
        line?.leave()
        givenBack(stop)
        // The app stopped it to start it again (`cut`), or it failed while nobody is there: the queue stays as it is.
        if cutting || stop != .endTurn && stop != .cancelled && jumping == nil && staysAfterFailure?() == true { holdsBack = true; return }
        wasStopped = pressed && jumping == nil
        // A message sent with Send Now goes first, alone, whichever way the turn ended (see `sendNow`).
        if sendJumping() { return }
        // What was kept from before waits for the person's word, also after a turn.
        guard !queued.allSatisfy(\.kept) else { return }
        if stop == .cancelled || pressed {
            // One that the harness begins the next turn with, or that is on its way there: it says so, or it stays here.
            let has = stop == .cancelled ? [] : queued.filter { $0.given != nil }
            queued.removeAll { $0.given != nil && stop != .cancelled }
            let unsure = queued.filter(\.unsure)
            queued.removeAll(where: \.unsure)
            // What the person said to do instead of a refused call still goes: it is the answer to the refusal.
            let instead = queued.filter(\.instead)
            queued.removeAll(where: \.instead)
            // A command among words would be lost in them, or take them for its own: it stays, for the person to send.
            var commands = queued.filter { command(in: $0) != nil }
            if queued.count == 1, draft.isEmpty { commands = [] }
            queued.removeAll { message in commands.contains { $0.id == message.id } }
            unqueue()
            queued = has + instead + unsure + commands.map { var kept = $0; kept.kept = true; return kept }
            guard !instead.isEmpty else { return }
        }
        // The next turn begins with one the harness has, and its end sends the rest.
        guard !queued.contains(where: { $0.given != nil }) else { return }
        // The answer to a card goes on at once, as the turn would have.
        if queued.contains(where: \.instead) { line?.pass() } else if line?.enter(self) == false { return }
        goOn()
    }
    /// Gives every queued message back to the composer, before what it holds now. One that the model may have stays, and says so.
    func unqueue() {
        let unsure = queued.filter(\.unsure), queued = queued.filter { !$0.unsure }
        guard !queued.isEmpty else { return }
        // A failure that the check was to send back is not the person's to go on with.
        if queued.contains(where: \.returned) { checker?.withdrawn() }
        let words = queued.filter { !$0.own }.map { ChatMidway.plain($0.text) } + [draft.trimmingCharacters(in: .whitespacesAndNewlines)]
        draft = words.filter { !$0.isEmpty }.joined(separator: "\n\n")
        attachments = queued.flatMap(\.attachments) + attachments.filter { file in !queued.contains { $0.attachments.contains(file) } }
        self.queued = unsure
    }

    /// The person's answer on a question's card. Skip answers nothing.
    func answer(_ id: String, _ answers: ChatAnswers?, question: ChatQuestion) async throws {
        try await answer(id, with: answers?.answers ?? ChatAnswers.skipped(question))
        forms[id] = nil
    }
    /// What the question's card holds. Another question that came by the same id starts anew.
    func form(of id: String, _ question: ChatQuestion) -> ChatAnswers {
        forms[id].flatMap { $0.question.parts == question.parts ? $0 : nil } ?? ChatAnswers(question)
    }
    /// The person's own words on the cards of questions that wait. A quit ends the questions, and the composer keeps the
    /// words (`KeptComposer`).
    var answerWords: [String] {
        (transcript.openTurn?.items ?? []).flatMap { item -> [String] in
            guard case .question(let question) = item.content, question.pending else { return [] }
            return form(of: item.id, question).words
        }
    }

    /// The person's answer on a plan's card: start on it in a mode, or keep planning, with what to change.
    func decide(_ id: String, _ option: ChatApproval.Option, feedback: String = "") async throws {
        let words = feedback.trimmingCharacters(in: .whitespacesAndNewlines)
        if option == .deny, !words.isEmpty {
            try await respond(id, .deny, saying: words)
            self.feedback[id] = ChatUndo.parted(words).brief
        } else if option == .deny {
            try await deny(id)
        } else {
            try await approve(id, option)
        }
    }

    /// The person's answer on an approval's card: one of its choices, with the words they wrote for a refusal. A harness
    /// that takes words with a refusal hears them as its reason; another hears them as the next message, once its turn
    /// has ended. `own`: the choice is one of the harness's own (`ChatApproval.choices`). `message`: what the words are of, with its
    /// notes still apart.
    func answer(_ id: String, choosing choice: String, option: ChatApproval.Option, saying words: String = "", own: Bool, of message: ChatQueuedMessage? = nil) async throws {
        let words = option == .deny ? words.trimmingCharacters(in: .whitespacesAndNewlines) : ""
        if own {
            try await approve(id, choosing: choice)
        } else if !words.isEmpty {
            if try await respond(id, .deny, saying: words) {
                feedback[id] = ChatUndo.parted(words).brief
                return
            }
        } else if option == .deny {
            try await deny(id)
        } else {
            try await approve(id, option)
        }
        guard !words.isEmpty else { return }
        feedback[id] = ChatUndo.parted(words).brief
        let next = ChatQueuedMessage(text: message?.text ?? words, attachments: message?.attachments ?? [], instead: true)
        if transcript.openTurn == nil {
            line?.pass()
            try await send(next.text, attachments: next.attachments)
        } else {
            queued.append(next)
        }
    }

    /// The subagent that asks for an approval or a question, by what it was set to do: "Explore agent: Find the cart's
    /// total". Nil for the model's own.
    func asker(of id: String) -> String? {
        let item = transcript.item(id)
        let said: ChatAsker? = switch item?.content { case .approval(let approval)?: approval.asker; case .question(let question)?: question.asker; default: nil }
        if let said {
            // A name only where it is sure whose question it is.
            guard case .agent(let id) = said, let agent = agents.all.first(where: { $0.id == id }) else { return Self.someAgent }
            return "Agent" + (agent.name.map { " " + $0 } ?? "") + ": " + ChatAgentWords.brief(agent.task)
        }
        guard let parent = item?.parent, case .tool(let call)? = transcript.item(parent)?.content else { return nil }
        // Not one that this agent started, which stands with the same call.
        let one = agents.of(parent).first { $0.by == nil }, title = ChatAgentWords.brief(one?.task ?? ChatAgentWords.task(call))
        // With the name the model gave it, as its row has it: several may have the same task.
        if let name = one?.name ?? ChatAgentWords.name(call) { return "Agent \(name): \(title)" }
        let kind = (call.arguments?["subagent_type"] as? String).flatMap { $0.isEmpty || $0 == "general-purpose" ? nil : $0 }
        return kind.map { "\($0) agent: \(title)" } ?? "Agent: \(title)"
    }
    static let someAgent = "An agent asks"

    /// The newest plan of steps while it matters: the turn that works on it runs, steps are left, or the person has it
    /// open. It shows over the composer then, in place of its card in the column.
    var pinnedPlan: (id: String, todos: [ChatTodo])? {
        let turns = turns, open = transcript.openTurn == nil ? nil : turns.last?.id
        for turn in turns.reversed() {
            for item in turn.items.reversed() where item.parent == nil {
                guard case .plan(let todos) = item.content else { continue }
                guard !todos.isEmpty, turn.id == open || todos.contains(where: { $0.status != .done })
                        || ChatPlanStrip.open(self) else { return nil }
                return (item.id, todos)
            }
        }
        return nil
    }
}
