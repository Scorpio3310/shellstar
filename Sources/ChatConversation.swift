import Foundation
import AppKit

// What the Chat view makes of a conversation before it draws it: the blocks in the reading column, which of them are
// open, what each tool call's line says, and what the composer and the cards send. Nothing here draws, so the checks
// read it as it is.

/// One thing in the reading column. The model's tool calls that come one after another make one group.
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
    /// What a finished turn changed, file by file, when the harness says it as a whole or it was more than one file.
    case changes(turn: String, [DiffModel])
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

    var id: String {
        switch self {
        case .user(let item, _), .text(let item, _), .thinking(let item, _), .approval(let item, _), .question(let item, _),
             .plan(let item, _), .notice(let item, _), .compaction(let item, _), .proposal(let item, _, _),
             .planned(let item, _): item.id
        case .tools(let items): "tools:" + (items.first?.id ?? "")
        case .changes(let turn, _): "changes:" + turn
        case .footer(let turn, _): "footer:" + turn
        case .problem(let turn, _): "problem:" + turn
        }
    }

    /// A block and the turn it is in.
    struct Placed: Identifiable, Equatable {
        var block: ChatBlock
        var turn: String
        var id: String { block.id }
    }

    /// The conversation's turns as blocks. What a subagent does stays inside the call that started it, but for what it
    /// asks the person, and words that are only white space are left out.
    static func of(_ turns: [ChatTurn]) -> [ChatBlock] { placed(turns).map(\.block) }

    /// The blocks, each with its turn.
    static func placed(_ turns: [ChatTurn]) -> [Placed] {
        var placed: [Placed] = []
        for turn in turns {
            var blocks: [ChatBlock] = []
            of(turn, into: &blocks)
            placed += blocks.map { Placed(block: $0, turn: turn.id) }
        }
        return placed
    }

    /// Claude Code's call that puts a plan to the person, whose input holds the plan.
    static let proposing = "ExitPlanMode"

    private static func of(_ turn: ChatTurn, into blocks: inout [ChatBlock]) {
        var group: [ChatItem] = []
        func flush() {
            if !group.isEmpty { blocks.append(.tools(group)) }
            group = []
        }
        // A plan's call that has its card is shown by the card alone.
        let carded = Set(turn.items.compactMap { item -> String? in
            guard case .approval(let approval) = item.content, approval.plan != nil else { return nil }
            return approval.tool
        })
        for item in turn.items {
            if item.parent != nil {
                // A subagent's approval or question is the person's to answer, in the column: its card names the agent.
                switch item.content {
                case .approval(let approval): flush(); blocks.append(.approval(item, approval))
                case .question(let question): flush(); blocks.append(.question(item, question))
                default: break
                }
                continue
            }
            if case .tool(let call) = item.content {
                if carded.contains(item.id) { continue }
                if call.name == proposing, let plan = (call.arguments?["plan"] as? String), !plan.isEmpty {
                    flush(); blocks.append(.proposal(item, plan: plan, call)); continue
                }
                group.append(item); continue
            }
            switch item.content {
            case .user(let message):
                flush(); blocks.append(.user(item, message))
            case .assistant(let text):
                guard text.streaming || !text.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { continue }
                flush(); blocks.append(ChatText.isPlan(item.id) ? .planned(item, text) : .text(item, text))
            case .thinking(let thinking):
                guard thinking.streaming || !thinking.text.isEmpty || !(thinking.summary ?? "").isEmpty else { continue }
                flush(); blocks.append(.thinking(item, thinking))
            case .approval(let approval):
                // An approval comes after the call it is about, which then waits in its group.
                flush(); blocks.append(.approval(item, approval))
            case .question(let question):
                flush(); blocks.append(.question(item, question))
            case .plan(let todos):
                guard !todos.isEmpty else { continue }
                // A plan that changes is shown once, where it is now.
                blocks.removeAll { if case .plan(let old, _) = $0 { old.id == item.id } else { false } }
                flush(); blocks.append(.plan(item, todos))
            case .notice(let note):
                flush(); blocks.append(.notice(item, note))
            case .compaction(let compaction):
                flush(); blocks.append(.compaction(item, compaction))
            case .tool:
                break
            }
        }
        flush()
        let files = ChatChanges.of(turn)
        if turn.stop != nil, !files.isEmpty, !turn.diffs.isEmpty || files.count > 1 {
            blocks.append(.changes(turn: turn.id, files))
        }
        if turn.stop != nil, let words = ChatCopy.reply(turn) { blocks.append(.footer(turn: turn.id, words: words)) }
        problem(of: turn, after: &blocks)
    }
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
                case .user(let message) where !message.text.isEmpty:
                    parts.append("**You:**\n\n" + message.text.split(separator: "\n", omittingEmptySubsequences: false).map { "> " + $0 }.joined(separator: "\n"))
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

/// What is open in the reading column. A group of tool calls has one call open at most: the one the person looks at,
/// else the one that matters by itself (one that runs, else one that failed, else an edit). Thinking starts closed,
/// a summary of reasoning open, and a turn's list of changes without its diffs.
struct ChatFolds: Equatable, Sendable {
    /// The tool call the person opened.
    private(set) var looked: String?
    /// Calls the person closed, which would open by themselves.
    private(set) var shut: Set<String> = []
    /// Blocks the person opened or closed against how they start.
    private(set) var flipped: Set<String> = []

    /// The call that opens by itself in a group, while nobody has chosen.
    static func standard(_ group: [ChatItem], shut: Set<String> = []) -> String? {
        let calls = group.compactMap { item -> (String, ChatToolCall)? in
            guard case .tool(let call) = item.content, !shut.contains(item.id) else { return nil }
            return (item.id, call)
        }
        if let running = calls.last(where: { $0.1.status == .running && $0.1.kind == .execute && !$0.1.output.isEmpty }) { return running.0 }
        // A failure shows until a later call of its kind goes well, as a run of the tests after the fix does.
        if let failed = calls.lastIndex(where: { $0.1.status == .failed && !$0.1.output.isEmpty }),
           !calls[(failed + 1)...].contains(where: { $0.1.kind == calls[failed].1.kind && $0.1.status == .done }) {
            return calls[failed].0
        }
        // An edit of one file shows its short diff; one of several, as Codex makes them, says its counts and opens when asked.
        if let edit = calls.last(where: { $0.1.kind == .edit && $0.1.diffs.count == 1 && $0.1.status != .failed }) { return edit.0 }
        return nil
    }

    func opens(_ id: String, in group: [ChatItem]) -> Bool {
        if let looked, group.contains(where: { $0.id == looked }) { return looked == id }
        return Self.standard(group, shut: shut) == id
    }

    /// Opens the call, which closes the one open beside it, or closes it. A group the person closed something in opens
    /// nothing by itself again.
    mutating func toggle(_ id: String, in group: [ChatItem]) {
        if opens(id, in: group) {
            if looked == id { looked = nil }
            shut.formUnion(group.map(\.id))
        } else {
            looked = id
            shut.remove(id)
        }
    }

    func shows(_ id: String, standard: Bool) -> Bool { flipped.contains(id) != standard }
    mutating func flip(_ id: String) {
        if flipped.contains(id) { flipped.remove(id) } else { flipped.insert(id) }
    }

    /// Thinking starts closed; a summary of reasoning, which is short and written to be read, starts open.
    static func opensThinking(_ thinking: ChatThinking) -> Bool { !(thinking.summary ?? "").isEmpty }
}

/// What a tool call's line says at its end, in a colour of its own.
struct ChatToolSummary: Equatable, Sendable {
    enum Tone: Equatable, Sendable { case plain, good, bad }
    var text: String
    var tone: Tone

    static func of(_ call: ChatToolCall, harness: String) -> ChatToolSummary? {
        switch call.status {
        case .pending, .running: return nil
        case .cancelled: return ChatToolSummary(text: "Stopped", tone: .plain)
        case .done, .failed: break
        }
        let failed = call.status == .failed
        if call.kind == .edit, !call.diffs.isEmpty, !failed { return nil }
        if call.kind == .execute || call.kind == .other, let tests = tests(call.output) { return tests }
        if failed { return ChatToolSummary(text: "Failed", tone: .bad) }
        let lines = lineCount(call.output)
        switch call.kind {
        case .execute: return harness == "codex" ? ChatToolSummary(text: "exit 0", tone: .good) : nil
        case .read: return lines > 0 ? ChatToolSummary(text: lines == 1 ? "1 line" : "\(lines) lines", tone: .plain) : nil
        case .search: return ChatToolSummary(text: lines == 1 ? "1 result" : "\(lines) results", tone: .plain)
        case .edit, .fetch, .other: return nil
        }
    }

    /// "1 failed" or "12 passed", from what a test runner printed last.
    static func tests(_ output: String) -> ChatToolSummary? {
        let tail = output.split(separator: "\n").suffix(40).joined(separator: "\n")
        func count(_ word: String) -> Int? {
            guard let found = tail.ranges(of: try! Regex("([0-9]+) \(word)")).last else { return nil }
            return Int(tail[found].prefix(while: \.isNumber))
        }
        if let failed = count("failed"), failed > 0 { return ChatToolSummary(text: "\(failed) failed", tone: .bad) }
        if let passed = count("passed"), passed > 0 { return ChatToolSummary(text: "\(passed) passed", tone: .good) }
        return nil
    }

    static func lineCount(_ text: String) -> Int {
        text.split(separator: "\n", omittingEmptySubsequences: true).count
    }
}

/// The words of a tool call's line.
enum ChatToolWords {
    /// Claude Code's own name for the tool, or what Codex's call did.
    static func verb(_ call: ChatToolCall) -> String {
        if let first = call.name.first, first.isUppercase { return call.name }
        // One that waits to be allowed has not started.
        if call.status == .pending, call.kind == .execute || call.kind == .edit { return call.kind == .execute ? "Run" : change(call) }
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
        case .fetch: return done ? "Fetched" : "Fetching"
        case .other: return call.name.isEmpty ? "Tool" : call.name
        }
    }

    /// What a change does to its files: makes them ("Add"), deletes them ("Delete"), or else changes them ("Edit").
    static func change(_ call: ChatToolCall) -> String {
        if !call.diffs.isEmpty, call.diffs.allSatisfy(\.created) { return "Add" }
        if !call.diffs.isEmpty, call.diffs.allSatisfy(\.deleted) { return "Delete" }
        return "Edit"
    }

    /// What it was about, with the project's folder left off a path in it.
    static func title(_ call: ChatToolCall, folder: String) -> String {
        short(call.title.isEmpty ? (call.locations.first?.path ?? "") : call.title, folder: folder)
    }

    static func short(_ text: String, folder: String) -> String {
        let base = folder.hasSuffix("/") ? folder : folder + "/"
        return text.replacingOccurrences(of: base, with: "")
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

    /// The command of a call that runs one, as its input says it. Codex's input has it inside the shell that runs it
    /// (`/bin/zsh -lc '…'`), and its title as it was written, which is what is shown.
    static func command(_ call: ChatToolCall?, harness: String = "claude") -> String? {
        guard let call else { return nil }
        if harness == "codex", call.kind == .execute, !call.title.isEmpty { return call.title }
        guard let arguments = call.arguments else { return nil }
        return (arguments["command"] as? String).flatMap { $0.isEmpty ? nil : $0 }
    }
    /// What the model said a call is for, where its input says (Claude Code's Bash does).
    static func purpose(_ call: ChatToolCall?) -> String? {
        guard let call, let arguments = call.arguments else { return nil }
        return (arguments["description"] as? String).flatMap { $0.isEmpty ? nil : $0 }
    }
}

/// The words of an approval card and of its answers. What is remembered says where: Claude Code keeps an always-rule
/// in the project's `.claude/settings.local.json`; Codex's for this chat is that exact command until the chat ends, and
/// its always-rule a rule for commands that start like this one in `~/.codex/rules/default.rules`, which every project
/// and every new chat follows.
enum ChatApprovalWords {
    static func title(_ option: ChatApproval.Option, harness: String) -> String {
        switch option {
        case .once: "Allow Once"
        case .session: "Allow for This Chat"
        case .always: harness == "codex" ? "Allow in All Projects" : "Allow in This Project"
        case .deny: "Deny"
        }
    }

    /// Where an answer that is remembered is kept, and for how long. Nil for one that is not.
    static func keeps(_ option: ChatApproval.Option, harness: String, kind: ChatToolCall.Kind = .execute) -> String? {
        // Pi's for this chat is the app's extension letting the whole tool through from then on (`PiChat`).
        if harness == "pi", option == .session {
            return kind == .execute ? "Every command, until this chat ends." : "Every call of this tool, until this chat ends."
        }
        return switch (option, harness == "codex") {
        // Codex remembers a change's files, and a command as it is written.
        case (.session, true): kind == .edit ? "Changes to these files, until this chat ends." : "Only this exact command, until this chat ends."
        // Claude Code's for an edit is its own "allow all edits during this session".
        case (.session, false): kind == .edit ? "Every edit, until this chat ends." : "Calls like this one, until this chat ends."
        case (.always, true): "Codex adds a rule for commands that start like this one to ~/.codex/rules/default.rules, which every project and every new chat follows."
        case (.always, false): "Claude Code keeps a rule for calls like this one in this project’s .claude/settings.local.json."
        default: nil
        }
    }

    /// The line under the card's command: where the answers on the card that are remembered are kept.
    static func note(_ approval: ChatApproval, harness: String) -> String? {
        let remembered = allowing(approval, harness: harness).filter { $0 != .once }
        let words = remembered.compactMap { option in
            keeps(option, harness: harness, kind: approval.kind).map { title(option, harness: harness) + ": " + $0 }
        }
        return words.isEmpty ? nil : words.joined(separator: " ")
    }

    /// What the card says under its command: the approval's paragraphs, without one that the card shows already, such
    /// as the command's purpose beside it.
    static func detail(_ approval: ChatApproval, apart shown: [String?]) -> String? {
        let paragraphs = (approval.detail ?? "").components(separatedBy: "\n\n").filter { paragraph in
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

    static func headline(_ approval: ChatApproval) -> String {
        switch approval.kind {
        case .execute: "Run a command?"
        case .edit: "Make this change?"
        case .read: "Read this file?"
        case .search: "Look through these files?"
        case .fetch: "Fetch this page?"
        case .other: "Allow this?"
        }
    }

    /// The buttons at the right end of the card, the one that allows least last: it is the default. Two at most: of
    /// remembering for this chat and for good, Claude Code's card offers the rule it would keep and Codex's this chat,
    /// as each does in its terminal. The other goes in the card's menu (`more`).
    static func allowing(_ approval: ChatApproval, harness: String) -> [ChatApproval.Option] {
        let all = approval.options.filter { $0 != .deny }
        guard all.contains(.session), all.contains(.always) else { return all.reversed() }
        return all.filter { $0 != (harness == "codex" ? .always : .session) }.reversed()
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
    static func answers(_ approval: ChatApproval, harness: String) -> Answers {
        let choices = approval.offered
        func made(_ choice: ChatApprovalChoice) -> Answer {
            let kept = choice.option == .deny || choice.option == .once ? nil : keeps(choice.option, harness: harness, kind: approval.kind)
            let title = choice.label ?? title(choice.option, harness: harness)
            let help = choice.label ?? kept ?? (choice.option == .deny ? "Don’t let it" : "Only this time")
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
    /// is written, ⌘↩ denies with it and nothing else takes a key: the note is never dropped by an answer that allows.
    static func key(_ answer: Answer, of answers: Answers, first: Bool, note: String, finding: Bool) -> ChatCardKey {
        guard first else { return .none }
        let isDeny = answer.id == answers.deny?.id
        if !note.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return isDeny ? .command : .none }
        if isDeny { return answers.deniesOnce && !finding ? .escape : .none }
        if answer.id == answers.once?.id { return .command }
        if answer.id == answers.remembered?.id { return .optionCommand }
        return .none
    }
    /// The same for a plan's answers: ⌘↩ Accept Edits, ⌥⌘↩ Ask Before Edits, Esc Keep Planning; with what to change
    /// written, ⌘↩ keeps planning with it, and the rest take none.
    static func planKey(_ option: ChatApproval.Option, first: Bool, feedback: String, finding: Bool) -> ChatCardKey {
        guard first else { return .none }
        if !feedback.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return option == .deny ? .command : .none }
        switch option {
        case .deny: return finding ? .none : .escape
        case .session: return .command
        case .once: return .optionCommand
        case .always: return .none
        }
    }

    /// The harness by its name, for "tell Claude Code what to do instead".
    static func name(_ harness: String) -> String { Harness.named(harness).name }

    /// A plan's answers, in the order of its card: Keep Planning at the left; Ask Before Edits, and Accept Edits last,
    /// which is the default as in Claude Code's own terminal. Each names the mode the work goes on in.
    static func planning(_ approval: ChatApproval) -> [ChatApproval.Option] {
        [.deny, .once, .session].filter(approval.options.contains)
    }
    static func plan(_ option: ChatApproval.Option) -> String {
        switch option {
        case .session, .always: "Accept Edits"
        case .once: "Ask Before Edits"
        case .deny: "Keep Planning"
        }
    }
    /// What starting on the plan does, for its button's help.
    static func planHelp(_ option: ChatApproval.Option, harness: String) -> String {
        switch option {
        case .session, .always: "Start on the plan, and make its changes without asking"
        case .once: "Start on the plan, and ask before each change"
        case .deny: "Tell \(harness == "claude" ? "Claude" : "the model") what to change, and plan on"
        }
    }
    /// One line for a plan that has been answered, with what the person wrote when they asked for more planning.
    static func planned(_ approval: ChatApproval, feedback: String? = nil) -> String {
        switch approval.resolution {
        case .chosen(.session), .chosen(.always): return "Started on the plan, accepting edits"
        case .chosen(.once): return "Started on the plan, asking before edits"
        case .chosen(.deny):
            let words = (feedback ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            return words.isEmpty ? "Kept planning" : "Kept planning: " + words
        case .cancelled: return "Plan not answered"
        case nil: return "Waiting"
        }
    }
    /// One line for a plan in the records, by how its call ended.
    static func planned(_ call: ChatToolCall) -> String {
        switch call.status {
        case .done: "Plan accepted"
        case .failed: "Kept planning"
        case .pending, .running: "Plan"
        case .cancelled: "Plan not answered"
        }
    }

    /// One line for an approval that has been answered.
    static func resolved(_ approval: ChatApproval, harness: String) -> String {
        switch approval.resolution {
        case .chosen(.once): "Allowed once"
        case .chosen(.session): "Allowed for this chat"
        case .chosen(.always): harness == "codex" ? "Allowed in all projects" : "Allowed in this project"
        case .chosen(.deny): "Denied"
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
        if question.parts[part].multiple {
            if let index = chosen[part].firstIndex(of: label) { chosen[part].remove(at: index) } else { chosen[part].append(label) }
        } else {
            chosen[part] = [label]
            writing[part] = false
        }
    }

    /// "Other…" chosen or not. In a part that takes one answer it takes the place of the choices.
    mutating func write(_ part: Int, _ on: Bool = true) {
        writing[part] = on
        if on, !question.parts[part].multiple { chosen[part] = [] }
    }

    /// The labels chosen, in the order the card has them, and the words written last.
    var answers: [[String]] {
        question.parts.indices.map { index in
            let labels = question.parts[index].choices.map(\.label).filter { chosen[index].contains($0) }
            let words = other[index].trimmingCharacters(in: .whitespacesAndNewlines)
            return labels + (writing[index] && !words.isEmpty ? [words] : [])
        }
    }
    /// Every part has an answer.
    var ready: Bool { answers.allSatisfy { !$0.isEmpty } }
    /// Skip answers nothing to every part.
    static func skipped(_ question: ChatQuestion) -> [[String]] { question.parts.map { _ in [] } }

    /// One line for a question that has been answered.
    static func resolved(_ question: ChatQuestion) -> String {
        switch question.resolution {
        case .answered(let answers):
            let words = answers.flatMap { $0 }
            return words.isEmpty ? "Skipped" : "Answered: " + words.joined(separator: ", ")
        case .cancelled: return "Not answered"
        case nil: return "Waiting"
        }
    }
}

/// A message the person sent while a turn ran. It goes once the turn has ended.
struct ChatQueuedMessage: Equatable, Identifiable, Sendable {
    let id = UUID()
    var text: String
    var attachments: [ChatAttachment] = []
    /// What the person wrote to do instead of a call they refused: it goes once the turn has ended, also when the
    /// refusal ended it, as Pi's may.
    var instead = false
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

/// The modes the composer's menu offers, in each harness's own words.
struct ChatPermissionMode: Equatable, Sendable, Identifiable {
    var permission: ChatPermission
    var title: String
    var note: String?
    var symbol: String
    var id: String { permission.rawValue }

    static let never = "Never asks before it acts"

    static func modes(_ harness: String) -> [ChatPermissionMode] {
        if harness == "codex" {
            return [ChatPermissionMode(permission: .plan, title: "Read Only", note: "Asks before it changes anything", symbol: "eye"),
                    ChatPermissionMode(permission: .ask, title: "Ask First", note: "Asks before each change and each command not known to be safe", symbol: "hand.raised"),
                    ChatPermissionMode(permission: .auto, title: "Auto", note: "Works in the project, asks to go further", symbol: "checkmark.shield"),
                    ChatPermissionMode(permission: .bypass, title: "Full Access", note: never, symbol: "exclamationmark.shield")]
        }
        // Claude Code's modes as Shift-Tab goes through them in its terminal, and as `-p` takes them.
        return [ChatPermissionMode(permission: .ask, title: "Ask Before Edits", symbol: "hand.raised"),
                ChatPermissionMode(permission: .acceptEdits, title: "Accept Edits", symbol: "pencil"),
                ChatPermissionMode(permission: .plan, title: "Plan Mode", symbol: "list.bullet.clipboard"),
                ChatPermissionMode(permission: .auto, title: "Auto Mode", note: "Claude Code decides what needs asking", symbol: "checkmark.shield"),
                ChatPermissionMode(permission: .bypass, title: "Bypass Permissions", note: never, symbol: "exclamationmark.shield")]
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

/// A reasoning effort in words, as the harnesses spell them: "XHigh" for "xhigh", "Max" for "max".
enum ChatEffort {
    static func title(_ effort: String) -> String {
        switch effort.lowercased() {
        case "xhigh": "XHigh"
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
        for item in turn.items.reversed() where item.parent == nil {
            switch item.content {
            case .approval(let approval) where approval.pending: return "Waiting for you"
            case .question(let question) where question.pending: return "Waiting for you"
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

    /// "Writing · 47 tok/s · 0:41". The model's speed only while it writes or thinks.
    static func line(_ doing: String, speed: String?, elapsed: TimeInterval?) -> String {
        let writes = doing == "Writing" || doing == "Thinking"
        return ([doing, writes ? speed : nil] + [elapsed.map(clock)]).compactMap { $0 }.joined(separator: " · ")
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
}

extension ChatSessionController {
    /// Sends what the person wrote, and empties the field. Nothing happens while a turn runs or with nothing to send.
    /// What could not be sent goes back into the field. A message written again in place of an earlier one first takes
    /// the conversation back to before that one (see `edit`).
    func submit() async throws {
        guard ChatComposerAction.of(status, draft: draft, attachments: attachments.count) == .send else { return }
        let text = draft.trimmingCharacters(in: .whitespacesAndNewlines), files = attachments
        draft = ""
        attachments = []
        do {
            if let editing { try await rewind(editing) }
            try await send(text, attachments: files)
        } catch {
            if draft.isEmpty { draft = text }
            if attachments.isEmpty { attachments = files }
            throw error
        }
    }

    /// Return in the composer: sends the message, and while a turn runs queues it for when the turn has ended, as
    /// Claude Code and Codex do in their terminals.
    func enter() async throws {
        if ChatComposerAction.of(status, draft: draft, attachments: attachments.count) == .stop { queue() } else { try await submit() }
    }

    /// Keeps the message for when the turn that runs has ended. Nothing to send keeps nothing.
    func queue() {
        let text = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty || !attachments.isEmpty else { return }
        queued.append(ChatQueuedMessage(text: text, attachments: attachments))
        draft = ""
        attachments = []
    }
    /// Takes a queued message back: it is not sent.
    func unqueue(_ id: UUID) { queued.removeAll { $0.id == id } }

    /// A turn has ended. The queued messages go then as one, as the terminals send them; a turn the person stopped,
    /// or that the program's end cut short, gives them back to the composer instead, to be sent again or not.
    func turnOver(_ stop: ChatTurn.Stop) {
        // A message sent with Send Now goes first, alone, whichever way the turn ended (see `sendNow`).
        if sendJumping() { return }
        guard !queued.isEmpty else { return }
        var waiting = queued
        if stop == .cancelled {
            // What the person said to do instead of a refused call still goes: it is the answer to the refusal.
            waiting = queued.filter(\.instead)
            queued.removeAll(where: \.instead)
            unqueue()
            guard !waiting.isEmpty else { return }
        }
        queued = []
        let text = waiting.map(\.text).filter { !$0.isEmpty }.joined(separator: "\n\n")
        Task {
            do { try await send(text, attachments: waiting.flatMap(\.attachments)) } catch {
                queued = waiting + queued
                unqueue()
                // Why they did not go, where the composer has them back: another program has the conversation open.
                if case ChatEngineError.refused(let why) = error { note(why) }
            }
        }
    }
    /// Gives every queued message back to the composer, before what it holds now.
    func unqueue() {
        guard !queued.isEmpty else { return }
        let words = queued.map(\.text) + [draft.trimmingCharacters(in: .whitespacesAndNewlines)]
        draft = words.filter { !$0.isEmpty }.joined(separator: "\n\n")
        attachments = queued.flatMap(\.attachments) + attachments.filter { file in !queued.contains { $0.attachments.contains(file) } }
        queued = []
    }

    /// The person's answer on a question's card. Skip answers nothing.
    func answer(_ id: String, _ answers: ChatAnswers?, question: ChatQuestion) async throws {
        try await answer(id, with: answers?.answers ?? ChatAnswers.skipped(question))
    }

    /// The person's answer on a plan's card: start on it in a mode, or keep planning, with what to change.
    func decide(_ id: String, _ option: ChatApproval.Option, feedback: String = "") async throws {
        let words = feedback.trimmingCharacters(in: .whitespacesAndNewlines)
        if option == .deny, !words.isEmpty {
            try await respond(id, .deny, saying: words)
            self.feedback[id] = words
        } else if option == .deny {
            try await deny(id)
        } else {
            try await approve(id, option)
        }
    }

    /// The person's answer on an approval's card: one of its choices, with the words they wrote for a refusal. A harness
    /// that takes words with a refusal hears them as its reason; another hears them as the next message, once its turn
    /// has ended. `own`: the choice is one of the harness's own (`ChatApproval.choices`).
    func answer(_ id: String, choosing choice: String, option: ChatApproval.Option, saying words: String = "", own: Bool) async throws {
        let words = option == .deny ? words.trimmingCharacters(in: .whitespacesAndNewlines) : ""
        if own {
            try await approve(id, choosing: choice)
        } else if !words.isEmpty {
            if try await respond(id, .deny, saying: words) {
                feedback[id] = words
                return
            }
        } else if option == .deny {
            try await deny(id)
        } else {
            try await approve(id, option)
        }
        guard !words.isEmpty else { return }
        feedback[id] = words
        if transcript.openTurn == nil { try await send(words) } else { queued.append(ChatQueuedMessage(text: words, instead: true)) }
    }

    /// The subagent that asks for an approval or a question, by what it was set to do: "Explore agent: Find the cart's
    /// total". Nil for the model's own.
    func asker(of id: String) -> String? {
        guard let parent = transcript.item(id)?.parent, case .tool(let call)? = transcript.item(parent)?.content else { return nil }
        let title = ChatToolWords.title(call, folder: folder)
        let kind = (call.arguments?["subagent_type"] as? String).flatMap { $0.isEmpty || $0 == "general-purpose" ? nil : $0 }
        return kind.map { "\($0) agent: \(title)" } ?? "Agent: \(title)"
    }

    /// The newest plan of steps while it matters: the turn that works on it runs, or steps are left. It shows over the
    /// composer then, in place of its card in the column.
    var pinnedPlan: (id: String, todos: [ChatTodo])? {
        for turn in turns.reversed() {
            for item in turn.items.reversed() where item.parent == nil {
                guard case .plan(let todos) = item.content else { continue }
                guard !todos.isEmpty, transcript.openTurn != nil || todos.contains(where: { $0.status != .done }) else { return nil }
                return (item.id, todos)
            }
        }
        return nil
    }
}
