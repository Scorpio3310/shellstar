import SwiftUI
import AppKit
import Synchronization

/// The conversations that went on in a terminal after the menu moved them there.
@MainActor private final class MenuMoves {
    var resumed: [String] = []
}

/// A Claude Code conversation in the coffee shop's project, as the pictures and the checks of the Chat view have it.
private struct CartScript {
    var folder = "/Users/someone/Sites/coffee-store"
    static let read = (1 ... 84).map { "\($0)\t" + ($0 == 41 ? "  const discount = applyCode(subtotal, cart.code);" : "  // line \($0)") }.joined(separator: "\n")
    static let failing = """
         ✓ src/lib/cart.test.ts > adds shipping under €30
         × takes WELCOME20 off the total
           → expected 15.75 to be 12.6

         Tests  1 failed | 11 passed (12)
        """
    static let passing = """
         ✓ src/lib/cart.test.ts (12 tests) 38ms

         Tests  12 passed (12)
        """
    var edit: DiffModel { DiffModel.replacing("  const discount = applyCode(subtotal, cart.code);\n  return subtotal + shipping(cart);\n",
                                          with: "  const discount = applyCode(subtotal, cart.code);\n  const total = subtotal - discount + shipping(cart);\n  return Math.round(total * 100) / 100;\n",
                                          path: folder + "/src/lib/cart.ts", line: 41) }
    var test: DiffModel { DiffModel.writing("it('takes WELCOME20 off the total', () => {\n  const cart = cartWith(1575, 'WELCOME20');\n  expect(cartTotal(cart)).toBe(12.6);\n})\n",
                                        path: folder + "/src/lib/cart.test.ts", previous: "") }

    /// The first turn: a read, a test that fails, the model's words, an edit, and a command that waits for approval.
    var claude: [ChatEvent] {
        [.thinkingDelta(id: "think-1", "The discount is worked out in cartTotal(), but the total it returns may not use it."),
         .thinking(id: "think-1", text: "The discount is worked out in cartTotal(), but the total it returns may not use it.", summary: nil),
         .toolStarted(id: "read-1", name: "Read", kind: .read, title: folder + "/src/lib/cart.ts"),
         .toolInput(id: "read-1", #"{"file_path":"\#(folder)/src/lib/cart.ts"}"#),
         .toolFinished(id: "read-1", output: Self.read, failed: false),
         .toolStarted(id: "bash-1", name: "Bash", kind: .execute, title: "npm test -- cart"),
         .toolInput(id: "bash-1", #"{"command":"npm test -- cart","description":"Run the cart tests"}"#),
         .toolFinished(id: "bash-1", output: Self.failing, failed: true),
         .text(id: "text-1", "`cartTotal()` works out the discount, then returns `subtotal + shipping`, so the discount never reaches the total. I’ll take it off and round to cents."),
         .toolStarted(id: "edit-1", name: "Edit", kind: .edit, title: folder + "/src/lib/cart.ts"),
         .toolInput(id: "edit-1", #"{"file_path":"\#(folder)/src/lib/cart.ts"}"#),
         .toolUpdated(id: "edit-1", ChatToolUpdate(diffs: [edit])),
         .toolFinished(id: "edit-1", output: "The file has been updated.", failed: false),
         .toolStarted(id: "bash-2", name: "Bash", kind: .execute, title: "npm test -- cart"),
         .toolInput(id: "bash-2", #"{"command":"npm test -- cart","description":"Run the cart tests"}"#),
         .toolUpdated(id: "bash-2", ChatToolUpdate(status: .pending)),
         .approval(id: "ask-1", ChatApproval(tool: "bash-2", kind: .execute, summary: "Run npm test -- cart", detail: "Run the cart tests",
                                             options: [.once, .session, .always, .deny])),
         .usage(ChatUsage(input: 1200, cachedInput: 52_000, output: 310, context: 54 * 1024, window: 128 * 1024))]
    }

    static var question: ChatQuestion {
        ChatQuestion(parts: [ChatQuestion.Part(header: "Who", text: "WELCOME20 is meant for first orders. Should the cart check that?", choices: [
            ChatQuestion.Choice(label: "First orders only (Recommended)", detail: "Checks the customer’s past orders at checkout."),
            ChatQuestion.Choice(label: "Anyone", detail: "Keeps it as it is now: any customer can use it."),
        ])])
    }

    /// Codex's turn: a summary of its reasoning, a command, an edit of two files, its words and the turn's changes.
    /// Claude Code's answer to /context, as 2.1.353 says it, shortened.
    static let context = """
        ## Context Usage

        **Model:** Qwen4-35B-A3B-oQ6e-mtp  
        **Tokens:** 54.2k / 128k (42%)

        ### Estimated usage by category

        | Category | Tokens | Percentage |
        |----------|--------|------------|
        | System prompt | 1.9k | 1.5% |
        | System tools | 9k | 7.0% |
        | Skills | 2.1k | 1.6% |
        | Messages | 41.2k | 32.2% |
        | Free space | 73.8k | 57.7% |
        """
    /// And to /cost, whose columns are spaces.
    static let cost = """
        Estimated cost:        $0.0000 (costs may be inaccurate due to usage of unknown models)
        Total duration (API):  2m 14s
        Total code changes:    6 lines added, 1 line removed
        """

    var codex: [ChatEvent] {
        let summary = "**Finding the total.** `cartTotal()` works out the discount but returns the subtotal.\n\n**Planning the fix.** Subtract the discount, round to cents, add a test."
        return [.thinkingSummaryDelta(id: "rs-1", summary),
                .thinking(id: "rs-1", text: "", summary: summary),
                .toolStarted(id: "cmd-1", name: "commandExecution", kind: .execute, title: "npm test -- cart"),
                .toolFinished(id: "cmd-1", output: "> coffee-store@1.4.0 test\n> vitest run cart\n\n ✓ src/lib/cart.test.ts (13 tests) 41ms", failed: false),
                .toolStarted(id: "fc-1", name: "fileChange", kind: .edit, title: "src/lib/cart.ts, src/lib/cart.test.ts"),
                .toolUpdated(id: "fc-1", ChatToolUpdate(diffs: [edit, test])),
                .toolFinished(id: "fc-1", output: nil, failed: false),
                .text(id: "msg-1", "Fixed: the total takes WELCOME20 off and rounds to cents. The new test covers a cart of €15.75."),
                .turnDiff([edit, test]),
                .turnEnded(.endTurn, usage: ChatUsage(input: 900, cachedInput: 40_000, output: 420, context: 41 * 1024, window: 128 * 1024))]
    }
}

extension Tests {
    /// Whether `done` holds within `limit`, asked every few milliseconds.
    private static func soon(_ limit: Duration = .seconds(5), _ done: () async -> Bool) async -> Bool {
        let clock = ContinuousClock(), end = clock.now + limit
        while await !done() {
            if clock.now >= end { return false }
            try? await Task.sleep(for: .milliseconds(5))
        }
        return true
    }

    /// The Chat view's logic: the blocks of the column, what is open, what a tool call's line says, the cards' answers
    /// and the composer. Part of SHELLSTAR_TEST_ONLY=chatmodel.
    static func chatView(_ root: URL) async throws {
        chatViewBlocks()
        chatViewWords()
        try chatViewProjectChanges(root)
        chatViewRefusals()
        chatStepEnds()
        chatViewCarried()
        chatViewCarriedCalls()
        chatViewUnanswered()
        chatViewKeptTurns()
        chatViewAnswers()
        chatViewMarkdown()
        chatViewReports()
        try await chatTables()
        try await chatViewController()
        try await chatViewMenu(root)
        try await chatViewKeys(root)
        chatReadingType()
        chatReadingSteps()
        chatReadingThoughts()
        await chatRuns()
        try await chatAgents()
        chatReadingAnswers()
        chatReadingWork()
        chatReadingAgents()
        chatReadingNow()
        try await chatReadingBack(root)
        try await chatReadingLong()
        try await chatReadingCard(root)
        try await chatSpeed(root)
        try await chatScrolling(root)
        await chatViewScroll()
        try await chatViewFollows(root)
        try await chatViewStaysUp(root)
        chatViewDiffWidth()
        try await chatViewMove(root)
        try await chatConversation()
    }

    private static func cartTranscript(_ events: [ChatEvent], harness: String = "claude") -> ChatTranscript {
        var chat = ChatTranscript(session: ChatSession(id: "s", harness: harness, folder: CartScript().folder, model: large, permission: .ask))
        chat.apply(.turnStarted(id: "turn-1"))
        chat.apply(.user(id: "user-1", ChatUserMessage(text: "Find out why and fix it, then run the cart tests.")))
        for event in events { chat.apply(event) }
        return chat
    }

    static func chatViewBlocks() {
        let chat = cartTranscript(CartScript().claude)
        let blocks = ChatBlock.of(chat.turns)
        let kinds = blocks.map { block -> String in
            switch block {
            case .user: "user"
            case .text: "text"
            case .thinking: "thinking"
            case .tools(let items): "tools \(items.count)"
            case .approval: "approval"
            case .question: "question"
            case .plan: "plan"
            case .notice: "notice"
            case .compaction: "compaction"
            case .changes(_, let files): "changes \(files.count)"
            case .check: "check"
            case .proposal: "proposal"
            case .planned: "planned"
            case .footer: "footer"
            case .problem: "problem"
            case .work: "work"
            }
        }
        check(kinds == ["user", "tools 3", "text", "tools 1", "approval"],
              "The column: the message, the thinking with the read and the test in one group, the words, the edit, and the approval, which holds the command that waits: \(kinds)")
        guard case .tools(let first) = blocks[1], case .tools(let second) = blocks[3] else { return check(false, "Two groups of tool calls") }
        var folds = ChatFolds()
        check(first.count > 0 && second.count > 0 && !folds.opens("bash-1") && !folds.opens("read-1") && !folds.opens("edit-1"), "Nothing is open by itself, the test that failed neither")
        folds.toggle("bash-1")
        folds.toggle("read-1")
        check(folds.opens("read-1") && folds.opens("bash-1"), "Opening the read leaves the test beside it as it was: nothing else moves")
        folds.toggle("read-1")
        folds.toggle("bash-1")
        check(!folds.opens("read-1") && !folds.opens("bash-1") && !folds.opens("bash-1"), "Closed, they stay closed")
        folds.toggle("edit-1")
        check(folds.opens("edit-1"), "An edit opens")
        check(folds.shows("think-1", standard: false) == false && { var f = folds; f.flip("think-1"); return f.shows("think-1", standard: false) }(),
              "Thinking starts closed and opens")
        check(!ChatFolds.opensThinking(ChatThinking(text: "…", streaming: false)) && ChatFolds.opensThinking(ChatThinking(text: "", summary: "**Plan.**", streaming: false)),
              "A summary of reasoning starts open, thinking itself closed")

        var running = ChatTranscript(session: ChatSession(harness: "claude", folder: "/p", model: large, permission: .ask))
        running.apply(.toolStarted(id: "a", name: "Bash", kind: .execute, title: "npm test"))
        running.apply(.toolFinished(id: "a", output: "boom", failed: true))
        running.apply(.toolStarted(id: "b", name: "Bash", kind: .execute, title: "npm run build"))
        running.apply(.toolOutputDelta(id: "b", "compiling…"))
        check(ChatFolds.failures(running.turns[0].items).map(\.id) == ["a"], "A command that failed stands while the next one runs")
        running.apply(.toolFinished(id: "b", output: "built", failed: false))
        check(ChatFolds.failures(running.turns[0].items).map(\.id) == ["a"], "and when that one went well, which is another")
        running.apply(.toolStarted(id: "c", name: "Bash", kind: .execute, title: "npm test"))
        running.apply(.toolFinished(id: "c", output: "", failed: false))
        check(ChatFolds.failures(running.turns[0].items).isEmpty, "The same one again puts it right")

        let codex = cartTranscript(CartScript().codex, harness: "codex")
        let ends = ChatBlock.of(codex.turns)
        // The reply's actions come under its changes.
        guard case .footer? = ends.last, case .changes(_, let files)? = ends.dropLast().last else { return check(false, "A Codex turn ends with what it changed") }
        check(files.map(\.path) == [CartScript().folder + "/src/lib/cart.ts", CartScript().folder + "/src/lib/cart.test.ts"]
              && files.map(\.added) == [2, 4] && files.map(\.removed) == [1, 0],
              "A finished Codex turn ends with its changes, file by file")
        var one = cartTranscript(CartScript().claude)
        func changes() -> [DiffModel]? { ChatBlock.of(one.turns).lazy.compactMap { if case .changes(_, let files) = $0 { files } else { nil } }.first }
        check(changes() == nil, "A turn that runs has no list of changes yet")
        one.apply(.turnEnded(.endTurn, usage: nil))
        check(changes()?.count == 1, "Once it is over, one file that it edited is said too: the edit itself is a line among the steps")
        // A subagent's steps stay inside the call that started them, and a plan shows once, as it is now.
        var agent = ChatTranscript(session: ChatSession(harness: "claude", folder: "/p", model: large, permission: .ask))
        agent.apply(.toolStarted(id: "task", name: "Task", kind: .other, title: "Look through the tests"))
        agent.apply(.child(of: "task", .toolStarted(id: "inner", name: "Grep", kind: .search, title: "WELCOME20")))
        agent.apply(.plan(id: "todo", [ChatTodo(text: "Read", status: .active)]))
        agent.apply(.text(id: "t", "  \n"))
        agent.apply(.plan(id: "todo", [ChatTodo(text: "Read", status: .done), ChatTodo(text: "Fix", status: .active)]))
        let inside = ChatBlock.of(agent.turns)
        check(inside.count == 2 && inside.last == .plan(agent.item("todo")!, [ChatTodo(text: "Read", status: .done), ChatTodo(text: "Fix", status: .active)])
              && { if case .tools(let items) = inside[0] { ChatSteps.of(items).map(\.id) == ["task"] && ChatSteps.of(items)[0].inner.map(\.title) == ["WELCOME20"] } else { false } }(),
              "A subagent's calls stay inside its own, empty words are left out, and the plan shows once")
    }

    static func chatViewWords() {
        let claude = OpenChat.still(folder: "/p", model: large, tool: "claude", phase: .running), other = OpenChat.still(folder: "/p", model: large, tool: "openclaw", phase: .running)
        check(ChatSurfacePicker.offered(claude) && !ChatSurfacePicker.offered(other), "A harness without a Chat view has no Chat | Terminal")
        let chat = cartTranscript(CartScript().claude)
        func call(_ id: String, _ transcript: ChatTranscript = chat) -> ChatToolCall {
            guard case .tool(let call)? = transcript.item(id)?.content else { fatalError("FAILED: no call \(id)") }
            return call
        }
        check(ChatToolSummary.of(call("bash-1")) == ChatToolSummary(text: "1 failed", tone: .bad)
              && ChatToolSummary.of(call("read-1")) == ChatToolSummary(text: "84 lines", tone: .plain)
              && ChatToolSummary.of(call("edit-1")) == nil && ChatToolSummary.of(call("bash-2")) == nil,
              "A test that failed says how many, a read how many lines, an edit its counts beside it, and a waiting call nothing")
        check(ChatToolSummary.tests(CartScript.passing) == ChatToolSummary(text: "12 passed", tone: .good) && ChatToolSummary.tests("ok") == nil,
              "Passing tests say how many passed")
        let codex = cartTranscript(CartScript().codex, harness: "codex")
        check(ChatToolSummary.of(call("cmd-1", codex)) == nil
              && ChatToolWords.verb(call("cmd-1", codex)) == "Ran" && ChatToolWords.verb(call("fc-1", codex)) == "Edited"
              && ChatToolWords.verb(call("bash-1")) == "Ran" && ChatToolWords.verb(call("read-1")) == "Read",
              "A command that went well says nothing more; every harness's tools say what they did in the same verbs")
        var made = ChatTranscript(session: ChatSession(harness: "codex", folder: "/p", model: large, permission: .ask))
        for (id, created, deleted) in [("add", true, false), ("delete", false, true), ("mixed", true, false), ("mixed", false, false)] {
            made.apply(.toolStarted(id: id, name: "fileChange", kind: .edit, title: "draft.txt"))
            var diff = DiffModel(path: "/p/" + id + ".txt")
            diff.created = created
            diff.deleted = deleted
            var diffs: [DiffModel] = []
            if case .tool(let call)? = made.item(id)?.content { diffs = call.diffs }
            made.apply(.toolUpdated(id: id, ChatToolUpdate(status: .pending, diffs: diffs + [diff])))
        }
        let asked = ChatApproval(tool: "add", kind: .edit, summary: "Edit draft.txt", options: [.once, .deny])
        check(ChatToolWords.verb(call("add", made)) == "Add" && ChatToolWords.verb(call("delete", made)) == "Delete" && ChatToolWords.verb(call("mixed", made)) == "Edit"
              && ChatApprovalWords.summary(asked, call: call("add", made)) == "Add draft.txt"
              && ChatApprovalWords.summary(asked, call: call("mixed", made)) == "Edit draft.txt",
              "A change that only makes a file asks to add it, one that only deletes asks to delete, as Codex's own terminal words them")
        made.apply(.toolFinished(id: "add", output: nil, failed: false))
        made.apply(.toolFinished(id: "delete", output: nil, failed: true))
        check(ChatToolWords.verb(call("add", made)) == "Added" && ChatToolWords.verb(call("delete", made)) == "Delete",
              "Made, it says it added the file; refused or failed, what it would have done")
        check(ChatToolWords.title(call("read-1"), folder: CartScript().folder) == "src/lib/cart.ts"
              && ChatToolWords.command(call("bash-2")) == "npm test -- cart" && ChatToolWords.purpose(call("bash-2")) == "Run the cart tests",
              "A path is shown within the project, and a command with what it is for")
        var wrapped = ChatTranscript(session: ChatSession(harness: "codex", folder: "/p", model: large, permission: .auto))
        wrapped.apply(.toolStarted(id: "c", name: "commandExecution", kind: .execute, title: "npm test -- cart"))
        wrapped.apply(.toolInput(id: "c", #"{"command":"/bin/zsh -lc 'npm test -- cart'"}"#))
        check(ChatToolWords.command(call("c", wrapped), harness: "codex") == "npm test -- cart" && ChatToolWords.verb(call("c", wrapped)) == "Run",
              "Codex's command is shown as it was written, without the shell its input runs it in, and one that waits has not run")
        var cancelled = call("bash-2")
        cancelled.status = .cancelled
        check(ChatToolSummary.of(cancelled)?.text == "Stopped", "A call that never finished says it stopped")

        let both = ChatApproval(tool: nil, kind: .execute, summary: "Run npm test", options: [.once, .session, .always, .deny])
        check(ChatApprovalWords.allowing(both, harness: "claude") == [.always, .once] && ChatApprovalWords.more(both, harness: "claude") == [.session]
              && ChatApprovalWords.allowing(both, harness: "codex") == [.session, .once] && ChatApprovalWords.more(both, harness: "codex") == [.always]
              && ChatApprovalWords.allowing(ChatApproval(tool: nil, kind: .edit, summary: "Edit a", options: [.once, .deny]), harness: "claude") == [.once],
              "Claude Code's card offers the rule it would keep and Allow Once, Codex's this chat and Allow Once, and the other goes in the menu")
        let others = ["codex", "opencode", "hermes", "pi", "vibe", "copilot", "qwen", "omp", "goose"]
        check(others.allSatisfy { ChatApprovalWords.allowing(both, harness: $0) == [.session, .once] && ChatApprovalWords.more(both, harness: $0) == [.always] },
              "Of two answers that are remembered, the wider one never stands out")
        let edit = ChatApproval(tool: nil, kind: .edit, summary: "Edit a", options: [.once, .session, .deny])
        let session = ChatApproval(tool: nil, kind: .execute, summary: "Run ls", options: [.once, .session, .deny])
        check(ChatApprovalWords.allowing(edit, harness: "claude") == [.session, .once] && ChatApprovalWords.more(edit, harness: "claude").isEmpty
              && ChatApprovalWords.title(.session, harness: "claude", kind: .edit) == "Allow All Edits for This Chat"
              && ChatApprovalWords.allowing(session, harness: "codex") == [.session, .once] && ChatApprovalWords.more(session, harness: "codex").isEmpty
              && ChatApprovalWords.title(.session, harness: "codex") == "Allow This Command for This Chat"
              && ChatApprovalWords.title(.session, harness: "pi") == "Allow All Commands for This Chat"
              && ChatApprovalWords.keeps(.session, harness: "codex") == "Until this chat ends." && ChatApprovalWords.keeps(.once, harness: "claude") == nil,
              "The card has the answers the engine gives, three as well as four, and each that is remembered says what it lets through")
        check(ChatApprovalWords.title(.session, harness: "codex", kind: .edit) == "Allow Edits to These Files for This Chat",
              "Codex's card for a change says that it remembers the files, not a command")
        let described = ChatApproval(tool: nil, kind: .execute, summary: "Run ./test.sh",
                                     detail: "Write a greeting to a file\n\nThis command requires approval", options: [.once, .deny])
        check(ChatApprovalWords.detail(described, apart: ["Write a greeting to a file", "./test.sh"]) == "This command requires approval"
              && ChatApprovalWords.detail(described, apart: [nil, nil]) == described.detail
              && ChatApprovalWords.detail(ChatApproval(tool: nil, kind: .execute, summary: "Run ls", detail: "List it", options: [.once]), apart: ["List it", nil]) == nil,
              "Under the command, the card says what it does not show beside it already: Claude Code's purpose is said once")
        check(ChatApprovalWords.title(.always, harness: "claude") == "Allow Commands Like This in This Project"
              && ChatApprovalWords.keeps(.always, harness: "claude") == "Saves a rule in .claude/settings.local.json."
              && ChatApprovalWords.title(.always, harness: "codex") == "Allow Commands Like This in All Projects"
              && ChatApprovalWords.keeps(.always, harness: "codex")?.contains("~/.codex/rules/default.rules, which every project follows") == true
              && ChatApprovalWords.resolved(ChatApproval(tool: nil, kind: .execute, summary: "", resolution: .chosen(.always)), harness: "codex")
                == "Allowed commands like this in all projects",
              "A rule kept for good says where: Claude Code's in the project's settings, Codex's for every project")
        // QA round 3: Qwen's and Vibe's cards said Claude Code keeps the rule in .claude/settings.local.json.
        let acpWords = ["qwen", "vibe", "omp", "goose", "opencode", "copilot", "hermes"].flatMap { harness in
            [ChatApproval.Option.session, .always].flatMap { option in
                [ChatToolCall.Kind.execute, .edit].flatMap { kind in
                    [ChatApprovalWords.title(option, harness: harness, kind: kind), ChatApprovalWords.keeps(option, harness: harness, kind: kind) ?? ""]
                }
            }
        }
        check(acpWords.allSatisfy { !$0.contains(".claude") && !$0.contains("Claude Code") && !$0.contains("This Project") && !$0.contains(".codex") }
              && ChatApprovalWords.keeps(.always, harness: "qwen") == "Qwen Code remembers this answer from now on."
              && ChatApprovalWords.title(.always, harness: "vibe") == "Always Allow Commands Like This"
              && ChatApprovalWords.resolved(ChatApproval(tool: nil, kind: .edit, summary: "", resolution: .chosen(.session)), harness: "qwen")
                == "Always allowed edits like this",
              "Another harness's answer that is remembered names that harness, and claims no file of Claude Code's or Codex's: \(acpWords)")
        let named = ChatApproval(tool: nil, kind: .execute, summary: "Run echo", options: [.once, .session, .always, .deny], choices: [
            ChatApprovalChoice(id: "proceed_once", label: "Allow", kind: .allowOnce, option: .once),
            ChatApprovalChoice(id: "proceed_always_user", label: "Always Allow for user: echo *", kind: .allowAlways, option: .session),
            ChatApprovalChoice(id: "proceed_always_project", label: "Always Allow in project: echo *", kind: .allowAlways, option: .always),
            ChatApprovalChoice(id: "cancel", label: "Reject", kind: .rejectOnce, option: .deny)])
        let qwenAnswers = ChatApprovalWords.answers(named, harness: "qwen")
        let all = [qwenAnswers.deny].compactMap { $0 } + qwenAnswers.buttons + qwenAnswers.more
        check(all.count == 4 && all.allSatisfy { $0.keeps == nil && !$0.help.contains("Claude") && !$0.title.contains("Claude") }
              && all.map(\.title).contains("Always Allow in project: echo *"),
              "Qwen's card has its own answers in its own words, and none says where Claude Code keeps a rule: \(all.map(\.help))")
        check(ChatApprovalWords.headline(both) == "Run this command?" && ChatApprovalWords.title(.session, harness: "claude") == "Allow Commands Like This for This Chat"
              && ChatApprovalWords.resolved(ChatApproval(tool: nil, kind: .execute, summary: "", resolution: .chosen(.deny)), harness: "claude") == "Denied",
              "The card's words")

        check(ChatComposerAction.of(.idle, draft: "  \n") == .empty && ChatComposerAction.of(.idle, draft: "Fix it") == .send
              && ChatComposerAction.of(.ended(error: "gone"), draft: "Again") == .send && ChatComposerAction.of(.idle, draft: "", attachments: 1) == .send
              && [.working, .waitingApproval, .waitingQuestion, .retrying].allSatisfy { ChatComposerAction.of($0, draft: "More") == .stop },
              "The composer sends what was written while nothing runs, and stops the turn while one does")
        let sizes = [10, 13, 18, 24, 99].map { ChatType.beside(terminal: $0) }
        check(ChatType.beside(terminal: TerminalFont.standard) == .standard && sizes.map(\.words) == [11, 14, 19, 25, 25]
              && sizes.map(\.step) == [10, 12, 17, 23, 23] && sizes.map(\.meta) == [9, 11, 16, 22, 22],
              "The Chat view's text is 14 points beside a terminal's 13, and each size grows and shrinks with it: \(sizes)")
        check(ChatProgress.clock(41) == "0:41" && ChatProgress.clock(3723) == "1:02:03"
              && ChatProgress.thought(ChatThinking(text: "", streaming: false), seconds: 9.2) == "Thought for 9 s"
              && ChatProgress.thought(ChatThinking(text: "", streaming: false), seconds: 65) == "Thought for 1 min 5 s"
              && ChatProgress.thought(ChatThinking(text: "", streaming: true), seconds: nil) == "Thinking…"
              && ChatProgress.doing(chat.openTurn) == "Waiting for you",
              "The line under a turn at work, and how long the model thought")
        check(ChatPermissionMode.modes("claude").map(\.title) == ["Ask First", "Accept Edits", "Plan", "Auto", "Never Ask"]
              && ChatPermissionMode.modes("claude").last?.note?.hasPrefix("Bypass Permissions") == true
              && ChatPermissionMode.named(.auto, harness: "claude").title == "Auto"
              && ChatPermissionMode.modes("codex").map(\.title) == ["Read Only", "Ask First", "Auto", "Never Ask"]
              && ChatPermissionMode.named(.auto, harness: "codex").title == "Auto" && ChatPermissionMode.named(.acceptEdits, harness: "codex").title == "Auto",
              "The mode menu has the same names where the modes mean the same, the harness's own under them, and Codex's Read Only its own")
        check(ChatPermissionMode.named(ChatPermission(rawValue: "dontAsk"), harness: "claude").title == "Don't Ask"
              && ChatPermissionMode.named(ChatPermission(rawValue: "on-failure workspace-write"), harness: "codex").title == "On Failure, Workspace Write"
              && ["low", "medium", "high", "xhigh", "max", "minimal"].map(ChatEffort.title) == ["Low", "Medium", "High", "Extra High", "Max", "Minimal"],
              "A mode the menu has no item for, and each effort, read as words")
        let lines = ChatDiffLine.lines(CartScript().edit).lines
        check(lines.map { $0.number ?? 0 } == [41, 42, 42, 43] && lines.map { $0.line?.kind } == [.context, .removed, .added, .added],
              "A short diff numbers a removed line as the old file did and an added one as the new file does")
        let model = Model(id: large, alias: "", loaded: true, loading: false, favorite: false, limit: 128 * 1024, reason: "", blocked: false, estimated: false)
        check(ChatModelMenu.note(model) == "128K · loaded", "The model menu says each model's context, and which is loaded")
        let styled = ChatOutputView.styled(CartScript.failing)
        check(styled.runs.contains { $0.foregroundColor == ChatColumn.removed && String(styled[$0.range].characters).contains("1 failed") }
              && styled.runs.contains { $0.foregroundColor == ChatColumn.added && String(styled[$0.range].characters) == "11 passed" },
              "A test runner's counts are coloured in the output")
    }

    /// QA round 4, N2, and the second code review: Claude Code's plan, in its own folder, is no change of the project's;
    /// a write outside the project stays on the turn's card and in Review, marked so, and is not put back from there.
    /// The paths are compared as the disk has them: "..", links, and /private.
    static func chatViewProjectChanges(_ root: URL) throws {
        let folder = CartScript().folder, plan = ChatChanges.plans() + "/quiet-otter.md"
        let inside = folder + "/src/lib/cart.ts", other = folder + "/src/lib/cart.test.ts"
        var chat = ChatTranscript(session: ChatSession(id: "s", harness: "claude", folder: folder, model: large, permission: .plan))
        chat.apply(.turnStarted(id: "turn-1"))
        chat.apply(.user(id: "user-1", ChatUserMessage(text: "Plan the discount, then make it")))
        for (id, path) in [("plan", plan), ("edit-a", inside), ("edit-b", other), ("hosts", "/etc/hosts")] {
            chat.apply(.toolStarted(id: id, name: "Write", kind: .edit, title: path))
            chat.apply(.toolUpdated(id: id, ChatToolUpdate(diffs: [DiffModel.writing("one\ntwo\n", path: path, previous: "one\n")])))
            chat.apply(.toolFinished(id: id, output: "", failed: false))
        }
        chat.apply(.turnEnded(.endTurn, usage: nil))
        let turn = chat.turns[0]
        check(ChatChanges.of(turn, in: folder).map(\.path) == [inside, other, "/etc/hosts"] && ChatChanges.of(turn).count == 4,
              "Of what the turn wrote, Claude Code's plan is left out, and a file outside the project stays: \(ChatChanges.of(turn, in: folder).map(\.path))")
        let account = ("~/.claude/plans" as NSString).expandingTildeInPath
        check(ChatChanges.own(plan, folder: "") && ChatChanges.own(plan, folder: NSHomeDirectory())
              && ChatChanges.own("~/.claude/plans/a.md", folder: folder, plans: home + "/.claude/plans")
              && !ChatChanges.own("~/.claude/plans/../../.zshrc", folder: folder, plans: home + "/.claude/plans")
              && !ChatChanges.own("~/.claude/settings.json", folder: folder, plans: home + "/.claude/plans")
              && !ChatChanges.own(inside, folder: folder),
              "The plans folder is the harness's own, even for a chat in the home folder; a path that goes out of it with .. is not")
        // QA round 6, S9: Claude Code's folder is CLAUDE_CONFIG_DIR, else .claude in $HOME, which need not be the account's.
        check(ChatChanges.plans(["CLAUDE_CONFIG_DIR": "/x/claude-config/", "HOME": "/x/home"]) == "/x/claude-config/plans"
              && ChatChanges.plans(["CLAUDE_CONFIG_DIR": "", "HOME": "/x/home"]) == "/x/home/.claude/plans"
              && ChatChanges.plans(["HOME": "/x/home"]) == "/x/home/.claude/plans"
              && ChatChanges.plans() == Sessions.root.deletingLastPathComponent().appendingPathComponent("plans").path,
              "The plans are in Claude Code's folder as its transcripts are: \(ChatChanges.plans())")
        check(ChatChanges.own("/x/home/.claude/plans/a.md", folder: folder, plans: "/x/home/.claude/plans")
              && (plan == account + "/quiet-otter.md" || !ChatChanges.own(account + "/a.md", folder: folder)),
              "A plan in the throwaway home's folder is the harness's own, and one in the account's folder is not, where Claude Code's is another")

        // A project with a link out of it, and a link to it, on the disk.
        let base = root.appendingPathComponent("outside-project"), shop = base.appendingPathComponent("shop").path
        let elsewhere = base.appendingPathComponent("elsewhere").path, alias = base.appendingPathComponent("alias").path
        let manager = FileManager.default
        try? manager.removeItem(at: base)
        try manager.createDirectory(atPath: shop + "/src", withIntermediateDirectories: true)
        try manager.createDirectory(atPath: elsewhere, withIntermediateDirectories: true)
        try "a\n".write(toFile: shop + "/src/a.ts", atomically: true, encoding: .utf8)
        try "b\n".write(toFile: elsewhere + "/b.ts", atomically: true, encoding: .utf8)
        try manager.createSymbolicLink(atPath: shop + "/out", withDestinationPath: elsewhere)
        try manager.createSymbolicLink(atPath: alias, withDestinationPath: shop)
        check(!ChatChanges.outside("src/a.ts", folder: shop) && !ChatChanges.outside(shop + "/src/a.ts", folder: shop)
              && !ChatChanges.outside(shop + "/src/new.ts", folder: shop) && !ChatChanges.outside(shop + "/gone/../src/a.ts", folder: shop),
              "A file in the project, written relative or whole, there or not yet, is the project's")
        check(ChatChanges.outside("../elsewhere/b.ts", folder: shop) && ChatChanges.outside(shop + "/../elsewhere/b.ts", folder: shop)
              && ChatChanges.outside("src/../../elsewhere/new.ts", folder: shop) && ChatChanges.outside(shop + "-old/a.ts", folder: shop)
              && ChatChanges.outside("/etc/hosts", folder: shop),
              "A relative path that goes up out of the project with .., and one beside it, are outside it")
        check(ChatChanges.outside(shop + "/out/b.ts", folder: shop) && ChatChanges.outside("out/new.ts", folder: shop)
              && !ChatChanges.outside(alias + "/src/a.ts", folder: shop) && !ChatChanges.outside(shop + "/src/a.ts", folder: alias),
              "A file through a link out of the project is outside it; one through a link to it, or with the folder named by one, is in it")
        check(!ChatChanges.outside("/private/tmp/shop-unmade/a.ts", folder: "/tmp/shop-unmade")
              && !ChatChanges.outside("/tmp/shop-unmade/a.ts", folder: "/private/tmp/shop-unmade/")
              && (!shop.hasPrefix("/var/") || !ChatChanges.outside("/private" + shop + "/src/a.ts", folder: shop))
              && !ChatChanges.outside("/etc/hosts", folder: ""),
              "/tmp and /private/tmp are the same folder, for files there and not; without a folder nothing is outside")
        check(!ChatRevert.inside(URL(fileURLWithPath: shop + "/out/b.ts"), folder: shop)
              && ChatRevert.inside(URL(fileURLWithPath: alias + "/src/a.ts"), folder: shop)
              && !ChatRevert.inside(URL(fileURLWithPath: shop + "/../elsewhere/b.ts"), folder: shop),
              "Revert's own check of the folder agrees: what shows as outside is not written to")
        let hosts = DiffModel.writing("one\ntwo\n", path: "/etc/hosts", previous: "one\n")
        var refused = false
        do { try ChatRevert.revert(hosts.hunks, of: hosts, folder: shop) } catch ChatRevert.Failure.outside(_) { refused = true } catch {}
        check(refused, "Review does not put back a file outside the project")

        func card(_ reverted: Set<String>) -> [String]? {
            for block in ChatBlock.placed(chat.turns, folder: folder, reverted: reverted).map(\.block) {
                if case .changes(_, let files) = block { return files.map(\.path) }
            }
            return nil
        }
        check(card([]) == [inside, other, "/etc/hosts"], "The turn's card lists the file outside the project with the rest: \(String(describing: card([])))")
        // Every part of the files, as Revert File takes them back.
        func parts(_ paths: String...) -> Set<String> {
            Set(ChatChanges.merged(chat.turns.flatMap { ChatChanges.of($0, in: folder) }).filter { paths.contains($0.path) }
                .flatMap { ChatRevert.keyed($0).map(\.key) })
        }
        check(card(parts(other)) == [inside, "/etc/hosts"] && card(parts(other, inside, "/etc/hosts")) == nil,
              "A file taken back in Review leaves the card, and a card left with none goes: \(String(describing: card(parts(other))))")
        let part = ChatRevert.keyed(ChatChanges.of(turn, in: folder)[0])[0].key
        check(card([part]) == [other, "/etc/hosts"], "So does a file whose every part was taken back")
        let files = ChatChanges.of(turn, in: folder), parted = ChatReviewSheet.parted(files, folder: folder)
        check(parted.inside.map(\.path) == [inside, other] && parted.outside.map(\.path) == ["/etc/hosts"]
              && ChatFileBadge.outside(files, folder: folder) == "1 outside the project"
              && ChatFileBadge.outside(parted.outside, folder: folder) == "Outside the project"
              && ChatFileBadge.outside(parted.inside, folder: folder) == nil,
              "Review shows the file outside the project apart, and Revert All leaves it; the strip says how many are outside")
    }

    /// A call the person said no to reads Denied, and one whose question went unanswered because the turn was stopped
    /// reads Not run, both quietly, not Failed in red: live, and read back from the records (QA round 4, N8).
    static func chatViewRefusals() {
        var chat = ChatTranscript(session: ChatSession(id: "s", harness: "claude", folder: "/p", model: large, permission: .ask))
        chat.apply(.turnStarted(id: "turn-1"))
        chat.apply(.user(id: "user-1", ChatUserMessage(text: "Run the tests")))
        chat.apply(.toolStarted(id: "bash-1", name: "Bash", kind: .execute, title: "./test.sh"))
        chat.apply(.toolUpdated(id: "bash-1", ChatToolUpdate(status: .pending)))
        chat.apply(.approval(id: "ask-1", ChatApproval(tool: "bash-1", kind: .execute, summary: "Run ./test.sh")))
        chat.apply(.approvalResolved(id: "ask-1", .chosen(.deny)))
        chat.apply(.toolFinished(id: "bash-1", output: "The tool was refused by the person's own words.", failed: true))
        func call(_ id: String, _ transcript: ChatTranscript) -> ChatToolCall? {
            guard case .tool(let call)? = transcript.item(id)?.content else { return nil }
            return call
        }
        let denied = call("bash-1", chat)
        check(denied.map { $0.status == .failed && $0.denied } == true && denied.flatMap(ChatToolSummary.of) == ChatToolSummary(text: "Denied", tone: .plain),
              "A call the person denied reads Denied, in quiet ink: \(String(describing: denied.flatMap(ChatToolSummary.of)))")
        check(ChatFolds.failures(chat.turns[0].items).isEmpty && denied.flatMap(ChatToolWords.why) == nil, "A denied call is no failure, and has no line that says why")
        chat.apply(.toolStarted(id: "bash-2", name: "Bash", kind: .execute, title: "./build.sh"))
        chat.apply(.approval(id: "ask-2", ChatApproval(tool: "bash-2", kind: .execute, summary: "Run ./build.sh")))
        // The person stops the turn while it asks: the engine says so first, and Claude Code then gives the call back failed.
        chat.apply(.approvalResolved(id: "ask-2", .cancelled))
        chat.apply(.toolFinished(id: "bash-2", output: ClaudeStreamTools.stopped, failed: true))
        chat.apply(.turnEnded(.cancelled, usage: nil))
        check(call("bash-2", chat).map { $0.status == .cancelled } == true && call("bash-2", chat).flatMap(ChatToolSummary.of)?.text == "Not run"
              && call("bash-2", chat).map(ChatToolWords.verb) == "Run", "A call whose question the stop left unanswered never ran, and says so (QA of 1.0.3)")
        // The other way round: failed first, then the turn ends with the question open.
        chat.apply(.turnStarted(id: "turn-2"))
        chat.apply(.toolStarted(id: "bash-3", name: "Bash", kind: .execute, title: "./deploy.sh"))
        chat.apply(.approval(id: "ask-3", ChatApproval(tool: "bash-3", kind: .execute, summary: "Run ./deploy.sh")))
        chat.apply(.toolFinished(id: "bash-3", output: "No.", failed: true))
        chat.apply(.turnEnded(.cancelled, usage: nil))
        check(call("bash-3", chat)?.status == .cancelled && call("bash-3", chat)?.unanswered == true, "Also when the call fails before the turn ends")
        // Nor one whose question is still open as the turn ends. One that went on after its question was taken back has run, and so
        // has one that was asked about while it ran.
        chat.apply(.turnStarted(id: "turn-open"))
        for id in ["open", "went", "types"] { chat.apply(.toolStarted(id: id, name: "Bash", kind: .execute, title: "sleep 9")) }
        chat.apply(.approval(id: "ask-went", ChatApproval(tool: "went", kind: .execute, summary: "Run sleep 9")))
        chat.apply(.approvalResolved(id: "ask-went", .cancelled))
        chat.apply(.toolUpdated(id: "went", ChatToolUpdate(status: .running)))
        var typed = ChatApproval(tool: "types", kind: .execute, summary: "Send input to sleep 9")
        typed.runs = true
        for (id, approval) in [("ask-types", typed), ("ask-open", ChatApproval(tool: "open", kind: .execute, summary: "Run sleep 9"))] { chat.apply(.approval(id: id, approval)) }
        chat.apply(.turnEnded(.cancelled, usage: nil))
        let ends = ["open", "went", "types"].map { id in call(id, chat).map { ChatToolWords.verb($0) + " " + (ChatToolSummary.of($0)?.text ?? "-") } ?? "-" }
        check(ends == ["Run Not run", "Ran Stopped", "Ran Stopped"], "What waited never ran, and what ran was stopped: \(ends)")
        // A failure with nothing asked stays a failure.
        chat.apply(.turnStarted(id: "turn-3"))
        chat.apply(.toolStarted(id: "bash-4", name: "Bash", kind: .execute, title: "false"))
        chat.apply(.toolFinished(id: "bash-4", output: "exit 1", failed: true))
        check(call("bash-4", chat).flatMap(ChatToolSummary.of) == ChatToolSummary(text: "Failed", tone: .bad), "A call that failed still says so in red")

        // One that fails once the person has stopped the turn was stopped; one that failed before that, and one that the
        // person had said no to, stay what they were.
        chat.apply(.turnEnded(.endTurn, usage: nil))
        chat.apply(.turnStarted(id: "turn-4"))
        for id in ["bash-5", "bash-6", "bash-7"] { chat.apply(.toolStarted(id: id, name: "Bash", kind: .execute, title: "sleep 9")) }
        chat.apply(.approval(id: "ask-7", ChatApproval(tool: "bash-7", kind: .execute, summary: "sleep 9")))
        chat.apply(.approvalResolved(id: "ask-7", .chosen(.deny)))
        chat.apply(.toolFinished(id: "bash-5", output: "exit 1", failed: true))
        chat.stop()
        for id in ["bash-6", "bash-7"] { chat.apply(.toolFinished(id: id, output: "Command aborted", failed: true)) }
        check(call("bash-5", chat)?.status == .failed && call("bash-6", chat)?.status == .cancelled && call("bash-7", chat).map { $0.status == .failed && $0.denied } == true,
              "A call that the person's Stop ended reads Stopped, whatever the harness says of it")
        chat.apply(.turnEnded(.cancelled, usage: nil))
        chat.apply(.turnStarted(id: "turn-5"))
        chat.apply(.toolStarted(id: "bash-6b", name: "Bash", kind: .execute, title: "false"))
        chat.apply(.toolFinished(id: "bash-6b", output: "exit 1", failed: true))
        check(call("bash-6b", chat)?.status == .failed, "and in the next turn one that fails has failed")
        check(AcpHistory.aborted("(no output)\n\n<shell_metadata>\nUser aborted the command\n</shell_metadata>") && !AcpHistory.aborted("echo User aborted the command"),
              "OpenCode 1's words for a stopped command are known")
        // The same in what the harnesses keep, as Tests/live/run.sh recorded it: Codex and Pi say that it failed.
        let rollout = ((try? String(contentsOfFile: "Tests/Fixtures/codex-rollout/stopped.jsonl", encoding: .utf8)) ?? "").split(separator: "\n")
        let pi = [#"{"type":"message","id":"a","parentId":null,"message":{"role":"user","content":[{"type":"text","text":"Run it"}]}}"#,
                  #"{"type":"message","id":"b","parentId":"a","message":{"role":"assistant","content":[{"type":"toolCall","id":"call_fake0022","name":"bash","arguments":{"command":"sleep 8"}}],"stopReason":"toolUse"}}"#,
                  #"{"type":"message","id":"c","parentId":"b","message":{"role":"toolResult","toolCallId":"call_fake0022","toolName":"bash","content":[{"type":"text","text":"Command aborted"}],"details":{},"isError":true}}"#,
                  #"{"type":"message","id":"d","parentId":"c","message":{"role":"assistant","content":[],"stopReason":"aborted","errorMessage":"This operation was aborted"}}"#].map { Substring($0) }
        // Codex writes the failed command and what went back to the model in either order.
        let turned = rollout.count == 6 ? Array(rollout[..<3]) + [rollout[4], rollout[3], rollout[5]] : []
        for (name, events) in [("codex", CodexHistory.events(rollout)), ("codex, the other way round", CodexHistory.events(turned)), ("pi", PiHistory.events(pi, folder: "/p").events)] {
            let turns = ChatHistory.of(events, harness: name == "pi" ? "pi" : "codex", folder: "/p").turns
            let calls = turns.flatMap(\.items).compactMap { if case .tool(let call) = $0.content { call } else { nil } }
            check(turns.map(\.stop) == [.cancelled] && calls.map(\.status) == [.cancelled] && calls.allSatisfy { !$0.denied }, "\(name): a stopped command reads Stopped from the records too: \(calls.map(\.status)) \(turns.map(\.stop))")
        }
        // A server that ran on after its turn, and what came of it: ended with the chat, as it was recorded, by itself, by a
        // fault of its own, or nobody knows.
        let outlived = ((try? String(contentsOfFile: "Tests/Fixtures/codex-rollout/outlived.jsonl", encoding: .utf8)) ?? "").split(separator: "\n")
        let last = String(outlived.last ?? ""), whole = last.contains(#""exit_code":-1"#) && last.contains(#""status":"failed""#)
        for (ending, status, words) in [(last, ChatToolCall.Status.cancelled, "Stopped"),
                                        (last.replacing(#""exit_code":-1"#, with: #""exit_code":0"#).replacing(#""status":"failed""#, with: #""status":"completed""#), .done, nil),
                                        (last.replacing(#""exit_code":-1"#, with: #""exit_code":1"#), .failed, "Failed"), ("", .ranOn, "Was still running")] as [(String, ChatToolCall.Status, String?)] {
            let turns = ChatHistory.of(CodexHistory.events(outlived.dropLast() + (ending.isEmpty ? [] : [Substring(ending)])), harness: "codex", folder: "/p").turns
            let server = turns.first?.items.compactMap { if case .tool(let call) = $0.content { call } else { nil } }.last
            check(whole && turns.map(\.stop) == [.endTurn, .cancelled] && server?.status == status && server.flatMap(ChatToolSummary.of)?.text == words,
                  "codex: a command that outlived its turn says what came of it: \(server.map { "\($0.status)" } ?? "none") for \(status), \(turns.map(\.stop))")
        }
        var going = ChatTranscript(session: ChatSession(harness: "codex", folder: "/p", model: "m", permission: .ask))
        for event in [.turnStarted(id: "t"), .toolStarted(id: "s", name: "commandExecution", kind: .execute, title: "npm run dev"), .toolUpdated(id: "s", ChatToolUpdate(status: .runsOn)),
                      .turnEnded(.endTurn, usage: nil)] as [ChatEvent] { going.apply(event) }
        let line = call("s", going)
        check(line.map(ChatToolWords.verb) == "Ran" && line.flatMap(ChatToolSummary.of)?.text == "Still running" && ChatProgress.step(going.turns.last) == nil && going.session.status == .idle,
              "A command that runs on says so on its line, and the chat is idle")
        for (error, status) in [(nil, ChatToolCall.Status.cancelled), ("It crashed", .ranOn)] as [(String?, ChatToolCall.Status)] {
            var gone = going
            gone.apply(.ended(error: error))
            check(call("s", gone)?.status == status, "and goes with its program, or nobody knows: \(status)")
        }
        check(AcpHistory.stopped("[Operation Cancelled] Reason: User intentionally cancelled this tool call. Stop and await further instructions; do not retry or work around it.\n\nCommand was cancelled by user before it could complete. There was no output before it was cancelled.")
              && AcpHistory.stopped("begun\n[aborted]") && !AcpHistory.stopped(String(repeating: "The order was cancelled. ", count: 20)), "Qwen Code's and Oh My Pi's words for it are known")
        // As OpenCode 2.6.7 wrote it down: longer than a few words by the path of the file it keeps the output in.
        let shell = "/Users/someone/.local/share/opencode/shell/d1279c3113f34d39e7ff0214671e2b36cc005e64/sh_29dd33e74001nZFVmvyXBFbSPk.out"
        let interrupted = "Command interrupted by the user (shell ID: sh_29dd33e74001nZFVmvyXBFbSPk)."
        check(AcpHistory.stopped("[no output; output file: \(shell)]\n\n\(interrupted)") && AcpHistory.stopped(String(repeating: "ok 1\n", count: 200) + "\n" + interrupted)
              && !AcpHistory.stopped(interrupted + "\n" + String(repeating: "and more of a log ", count: 20)), "OpenCode 2's words for a stopped command are known at the end of its output, however long that is")

        // What Claude Code gives back for a refused call, live or in its transcript.
        check(ClaudeStreamTools.refused("Permission to use Bash has been denied.") == ChatToolUpdate(denied: true)
              && ClaudeStreamTools.refused("Error: Permission to use Write has been denied.") == ChatToolUpdate(denied: true)
              && ClaudeStreamTools.refused("The user doesn't want to proceed with this tool use. The tool use was rejected.") == ChatToolUpdate(denied: true)
              && ClaudeStreamTools.refused("The user doesn't want to proceed with this tool use. The tool use was rejected.", live: true) == ChatToolUpdate(status: .cancelled)
              && ClaudeStreamTools.refused("Permission to use Bash has been denied.", live: true) == ChatToolUpdate(denied: true)
              && [ClaudeStreamTools.stopped, ClaudeStreamTools.unanswered].allSatisfy { ClaudeStreamTools.refused($0) == ChatToolUpdate(status: .cancelled, unanswered: true) }
              && ClaudeStreamTools.refused("[Request interrupted by user for tool use]") == ChatToolUpdate(status: .cancelled)
              && ClaudeStreamTools.refused("npm ERR! missing script: test") == nil,
              "Claude Code's words for a refused or stopped call are known")
        // An address that the chat's proxy refused, as Claude Code 2.1.353 tells the model of it.
        func shown(_ text: String, failed: Bool = true) -> String { ClaudeStreamTools.output(ClaudeStreamToolResult(toolUseID: "fetch-1", content: [.text(text)], isError: failed)) }
        func failed(_ text: String, _ error: Bool = true) -> String { ClaudeStreamTools.output(ClaudeStreamToolResult(toolUseID: "t", content: [.text(text)], isError: error)) }
        check(failed("<tool_use_error>String to replace not found in file.\nString: nothing like it</tool_use_error>") == "String to replace not found in file.\nString: nothing like it", "What was looked for stays under it")
        check(failed("<tool_use_error>String to replace not found in file.</tool_use_error>") == "String to replace not found in file." && failed("<tool_use_error>", true) == "<tool_use_error>" && failed("<tool_use_error>a</tool_use_error>", false) == "<tool_use_error>a</tool_use_error>",
              "Why an edit failed is said without Claude Code's marks: \(failed("<tool_use_error>String to replace not found in file.</tool_use_error>"))")
        let told = #"{"error_type":"EGRESS_BLOCKED","domain":"www.youtube.com","message":"Access to www.youtube.com is blocked by the network egress proxy."}"#
        check(shown(told) == "www.youtube.com is blocked for this chat. See its Network page." && shown("Error: " + told) == shown(told), "A blocked address is told to the person in a sentence: \(shown(told))")
        check([shown(told, failed: false) == told, shown("It says " + told) == "It says " + told, shown(#"{"error_type":"OTHER","domain":"a.example"}"#).hasPrefix("{"), shown("exit 1") == "exit 1"].allSatisfy { $0 },
              "and nothing else that a tool gives back is changed")
        // Goose keeps a call stopped with the turn as one that failed, in a few words.
        var built = AcpHistory.Builder("goose")
        built.prompt("Sleep a while")
        built.call("sleep", name: "shell", input: ["command": "sleep 40"])
        built.result("sleep", output: "Tool call cancelled by user", failed: true)
        built.call("cat", name: "shell", input: ["command": "cat missing.txt"])
        built.result("cat", output: "cat: missing.txt: No such file or directory", failed: true)
        let read = ChatHistory.of(built.end(), harness: "goose", folder: "/p")
        let calls = read.turns.flatMap(\.items).compactMap { if case .tool(let call) = $0.content { call } else { nil } }
        check(calls.map(\.status) == [.cancelled, .failed] && AcpHistory.stopped("Execution cancelled") && !AcpHistory.stopped(String(repeating: "cancelled ", count: 40)),
              "A call the records keep as cancelled reads Stopped after a relaunch; one that went wrong still failed: \(calls.map(\.status))")

        // QA round 6, S3: the words of a call the person refused, as the agents keep them, read Denied after a relaunch.
        check(["Tool call rejected by user (bash)", "The user rejected permission to use this specific tool call.", "The user rejected this tool call.",
               "The user has declined to run this tool. DO NOT attempt to call this tool again.", "Tool execution denied by approval callback"]
                .allSatisfy(AcpHistory.refused)
              && !AcpHistory.refused("Tool call cancelled by user") && !AcpHistory.refused(#"Tool "run_shell_command" was canceled by the user."#)
              && !AcpHistory.refused("npm ERR! missing script: test") && !AcpHistory.refused(String(repeating: "rejected by user ", count: 80)),
              "A refusal is known by the agents' words for it, and a stop or a failure is not one")
        var omp = AcpHistory.Builder("omp")
        omp.prompt("Run this one too")
        omp.call("echo", name: "bash", input: ["command": "echo omp"])
        omp.result("echo", output: "Tool call rejected by user (bash)", failed: true)
        let refusedCalls = ChatHistory.of(omp.end(), harness: "omp", folder: "/p").turns.flatMap(\.items)
            .compactMap { if case .tool(let call) = $0.content { call } else { nil } }
        check(refusedCalls.map { $0.status == .failed && $0.denied } == [true] && refusedCalls.first.map(ChatToolWords.verb) == "Run"
              && refusedCalls.first.flatMap(ChatToolSummary.of)?.text == "Denied",
              "Read from the records, a call the person refused reads Run … Denied, not Ran … Failed")

        // QA round 5, R7: a denied call says what it would have done, not that it did.
        var edit = ChatToolCall(name: "Edit", kind: .edit, title: "src/a.ts", status: .failed)
        edit.denied = true
        var fetch = ChatToolCall(name: "WebFetch", kind: .fetch, title: "https://example.com", status: .failed)
        fetch.denied = true
        check(denied.map(ChatToolWords.verb) == "Run" && ChatToolWords.verb(edit) == "Edit" && ChatToolWords.verb(fetch) == "Fetch"
              && call("bash-4", chat).map(ChatToolWords.verb) == "Ran" && call("bash-6", chat).map(ChatToolWords.verb) == "Ran",
              "A denied call reads Run, Edit or Fetch; one that ran, failed or was stopped, Ran")
    }

    /// The turns said again, by the records or the harness as it goes on, keep what the column showed of them that
    /// they leave out: a reply the person stopped, how a turn ended, and its times (QA round 4, LM4 and N7).
    static func chatViewCarried() {
        let began = Date(timeIntervalSince1970: 1_797_800_000), ended = began.addingTimeInterval(12)
        func asked(_ text: String) -> ChatItem { ChatItem(id: "user-" + text, content: .user(ChatUserMessage(text: text))) }
        let shown = [
            ChatTurn(id: "live-1", items: [asked("Say hello"), ChatItem(id: "hi", content: .assistant(ChatText(text: "Hello.", streaming: false)))],
                     stop: .endTurn),
            ChatTurn(id: "live-2", items: [asked("Write a long story"), ChatItem(id: "story", content: .assistant(ChatText(text: "word0 word1", streaming: false)))],
                     stop: .cancelled, began: began, ended: ended),
            ChatTurn(id: "live-3", items: [asked("Is the server up?")], stop: .error("502: ECONNREFUSED")),
        ]
        let said = [
            ChatTurn(id: "again-1", items: [ChatItem(id: "a1", content: .user(ChatUserMessage(text: "Say hello"))),
                                            ChatItem(id: "a2", content: .assistant(ChatText(text: "Hello.", streaming: false)))], stop: .endTurn),
            ChatTurn(id: "again-2", items: [ChatItem(id: "a3", content: .user(ChatUserMessage(text: "Write a long story")))], stop: .cancelled),
            ChatTurn(id: "again-3", items: [ChatItem(id: "a4", content: .user(ChatUserMessage(text: "Is the server up?")))], stop: .endTurn),
            ChatTurn(id: "again-4", items: [ChatItem(id: "a5", content: .user(ChatUserMessage(text: "Typed in the terminal")))], stop: .endTurn),
        ]
        let (turns, places) = ChatSessionController.carried(shown, into: said)
        check(turns.map(\.id) == ["again-1", "again-2", "again-3", "again-4"] && turns[0] == said[0] && turns[3] == said[3],
              "The turns said again keep their ids, and the ones from the terminal follow as they are")
        check(ChatCopy.reply(turns[1]) == "word0 word1" && turns[1].stop == .cancelled && turns[1].began == began && turns[1].ended == ended,
              "A reply the person stopped, which the harness did not keep, stays, with its times: \(turns[1])")
        check(turns[2].stop == .error("502: ECONNREFUSED") && turns[2].items == said[2].items,
              "A turn that failed still ends in its error, so its card stays")
        check(places["live-2"] == "again-2" && places["user-Say hello"] == "a1" && places["live-1"] == "again-1",
              "Each turn shown, and the message that begins it, has the one in its place: \(places)")
        let none = ChatSessionController.carried([], into: said), alone = ChatSessionController.carried(shown, into: [])
        check(none.turns == said && none.places.isEmpty && alone.turns.isEmpty, "With nothing shown, or nothing said, it is as it is")
        // A turn shown that is said again under other words is not matched to another.
        let other = ChatSessionController.carried([shown[1]], into: [said[0]])
        check(other.turns == [said[0]] && other.places.isEmpty, "A turn is the same only by its message")
    }

    /// A quit while a call's question was open. The programs write an error of their own for it, or the app's words to them, and
    /// after a start of the app the call has to read as what it was: not run.
    static func chatViewUnanswered() {
        // A quit while the question was open: what each program writes down for the call, as its records have it. It never ran.
        let cut = ["Tool permission request failed: AbortError: The operation was aborted", "Error: Tool permission request failed: Error: Tool permission stream closed before response received"]
        let claude = cut.map { words in
            ChatHistory.of(ClaudeHistory.events([
                #"{"type":"user","uuid":"u1","message":{"role":"user","content":"Make it"}}"#,
                #"{"type":"assistant","uuid":"a1","message":{"id":"m1","role":"assistant","content":[{"type":"tool_use","id":"toolu_1","name":"Bash","input":{"command":"touch new.txt"}}]}}"#,
                #"{"type":"user","uuid":"u2","message":{"role":"user","content":[{"type":"tool_result","tool_use_id":"toolu_1","is_error":true,"content":"\#(words)"}]},"toolUseResult":"\#(words)"}"#], folder: "/p"), harness: "claude", folder: "/p")
        }
        let asked = [PiChat.unanswered, PiChat.denied].map { words in
            ChatHistory.of(PiHistory.events([
                #"{"type":"message","id":"p1","parentId":null,"message":{"role":"user","content":[{"type":"text","text":"Make it"}]}}"#,
                #"{"type":"message","id":"p2","parentId":"p1","message":{"role":"assistant","content":[{"type":"toolCall","id":"call_1","name":"bash","arguments":{"command":"touch new.txt"}}],"stopReason":"toolUse"}}"#,
                #"{"type":"message","id":"p3","parentId":"p2","message":{"role":"toolResult","toolCallId":"call_1","toolName":"bash","content":[{"type":"text","text":"\#(words)"}],"isError":true}}"#], folder: "/p").events, harness: "pi", folder: "/p")
        }
        func line(_ history: ChatHistory) -> String {
            history.turns.flatMap(\.items).compactMap { if case .tool(let call) = $0.content { "\(ChatToolWords.verb(call)) \(call.title), \(ChatToolSummary.of(call)?.text ?? "nothing"): \(call.output)" } else { nil } }.joined(separator: " | ")
        }
        let open = (claude + [asked[0]]).map(line), wanted = "Run touch new.txt, Not run: " + ChatToolCall.neverAnswered
        check(open == [wanted, wanted, wanted], "A question that was open at a quit: the call never ran, and says so without the program's own error: \(open)")
        check(line(asked[1]) == "Run touch new.txt, Denied: " + PiChat.denied, "One that the person denied Pi reads Denied after a restart too: \(line(asked[1]))")
        // Copilot CLI has the words of a rule for it, but after a rule's no the model goes on. Oh My Pi has its own.
        let policy = "Permission denied by host policy. Use an action permitted by the host policy, or ask the policy administrator to change it."
        func kept(_ harness: String, _ words: String, then reply: String? = nil) -> String {
            var built = AcpHistory.Builder(harness)
            built.prompt("Make it")
            built.call("c1", name: "bash", input: ["command": "touch new.txt"])
            built.result("c1", output: words, failed: true)
            built.text(reply)
            return line(ChatHistory.of(built.end(), harness: harness, folder: "/p"))
        }
        let others = [kept("copilot", policy), kept("omp", "Permission request cancelled"), kept("copilot", policy, then: "Then I won't.")]
        check(others == [wanted, wanted, "Run touch new.txt, Denied: " + policy], "Copilot CLI's and Oh My Pi's records read the same: \(others)")
        check(ChatFolds.failures(claude[0].turns.flatMap(\.items)).isEmpty, "and is no failure that stands")
    }

    /// QA round 5, R3 and R4: said again by the records or the harness, a turn keeps what the column showed of its calls:
    /// a call the person stopped or denied that comes back failed, as Goose's does, and the notes of how the person
    /// answered each call's question, which no harness keeps. A call is the same by its id, else by its kind and title.
    static func chatViewCarriedCalls() {
        func asked(_ id: String, _ text: String) -> ChatItem { ChatItem(id: id, content: .user(ChatUserMessage(text: text))) }
        func tool(_ id: String, _ title: String, _ status: ChatToolCall.Status, denied: Bool = false) -> ChatItem {
            var call = ChatToolCall(name: "shell", kind: .execute, title: title, inputState: .whole, status: status)
            call.denied = denied
            return ChatItem(id: id, content: .tool(call))
        }
        func answered(_ id: String, _ tool: String, _ summary: String, _ option: ChatApproval.Option) -> ChatItem {
            var approval = ChatApproval(tool: tool, kind: .execute, summary: summary, options: [.once, .deny])
            approval.resolution = .chosen(option)
            return ChatItem(id: id, content: .approval(approval))
        }
        let shown = [ChatTurn(id: "live-1", items: [
            asked("live-user", "Run the slow ones"),
            tool("live-sleep", "sleep 25", .cancelled), answered("ask-sleep", "live-sleep", "Run sleep 25", .once),
            tool("call_touch", "touch second.txt", .done), answered("ask-touch", "call_touch", "Run touch second.txt", .once),
            tool("call_test", "./test.sh", .failed, denied: true), answered("ask-test", "call_test", "Run ./test.sh", .deny),
            ChatItem(id: "said", content: .assistant(ChatText(text: "Stopped there.", streaming: false)))], stop: .cancelled)]
        // Goose's ids say the records' tag; the others keep the program's own.
        let said = [ChatTurn(id: "again-1", items: [
            asked("again-user", "Run the slow ones"),
            tool("goose-tool-sleep", "sleep 25", .failed), tool("call_touch", "touch second.txt", .done), tool("call_test", "./test.sh", .failed),
            ChatItem(id: "again-said", content: .assistant(ChatText(text: "Stopped there.", streaming: false)))], stop: .endTurn)]
        let turn = ChatSessionController.carried(shown, into: said).turns[0]
        func call(_ id: String) -> ChatToolCall? { turn.items.first { $0.id == id }.flatMap { if case .tool(let call) = $0.content { call } else { nil } } }
        check(call("goose-tool-sleep")?.status == .cancelled && call("call_test").map { $0.status == .failed && $0.denied } == true
              && call("call_touch")?.status == .done,
              "A call shown stopped or denied that is said again as failed reads Stopped or Denied again: \(turn.items.map(\.id))")
        check(turn.items.map(\.id) == ["again-user", "goose-tool-sleep", "ask-sleep", "call_touch", "ask-touch", "call_test", "ask-test", "again-said"],
              "Each note of the person's answer is back under its call: \(turn.items.map(\.id))")
        let tools = turn.items.compactMap { if case .approval(let approval) = $0.content { approval.tool } else { nil } }
        check(tools == ["goose-tool-sleep", "call_touch", "call_test"] && turn.stop == .cancelled, "And names the call by its id as said again")
        // One that never ran, as its question was open at Stop, is only stopped in most records.
        var waited = ChatToolCall(name: "shell", kind: .execute, title: "touch late.txt", inputState: .whole, status: .cancelled)
        waited.unanswered = true
        let left = ChatSessionController.carried([ChatTurn(id: "live-2", items: [asked("live-user-2", "Write late"), ChatItem(id: "call_late", content: .tool(waited))], stop: .cancelled)],
                                                 into: [ChatTurn(id: "again-2", items: [asked("again-user-2", "Write late"), tool("call_late", "touch late.txt", .cancelled)], stop: .cancelled)]).turns[0]
        check(left.items.contains { if case .tool(let call) = $0.content { call.unanswered && call.status == .cancelled } else { false } }, "A call that never ran says so again when its turn is said again")
        // What the person committed is the app's own line, and stays once.
        var lined = shown
        lined[0].items.append(ChatItem(id: "git-1", content: .notice(ChatNote(level: .info, text: "Committed", git: .merged("main")))))
        let kept = ChatSessionController.carried(lined, into: said).turns, still = ChatSessionController.carried(lined, into: kept).turns
        check(kept[0].items.last?.id == "git-1" && still[0].items.count { $0.id == "git-1" } == 1, "A commit's line stays with its turn when the harness says the turns again")
        let twice = ChatSessionController.carried(shown, into: [turn]).turns[0]
        check(twice == turn, "Carried twice, a turn is as after once")
        // Notes the records already have, as Codex's for a declined call, are not said twice.
        var codex = said[0]
        codex.items.insert(answered("call_test-approval", "call_test", "Run ./test.sh", .deny), at: 4)
        let notes = ChatSessionController.carried(shown, into: [codex]).turns[0].items.filter { if case .approval = $0.content { true } else { false } }
        check(notes.map(\.id) == ["ask-sleep", "ask-touch", "call_test-approval"], "A call with a note of its own keeps that one: \(notes.map(\.id))")
        // QA round 6, S1 and S3: an ACP agent's records name a call by the agent's id after their own tag, under another
        // title; and Qwen Code says a denied call again as one that was stopped.
        let recorded = [ChatTurn(id: "qwen-turn-1", items: [
            asked("qwen-user-1", "Run the slow ones"),
            tool("qwen-tool-live-sleep", "Shell: sleep 25 (A canned call)", .failed), tool("qwen-tool-call_touch", "Shell: touch second.txt", .done),
            tool("qwen-tool-call_test", "Shell: ./test.sh", .cancelled),
            ChatItem(id: "qwen-said", content: .assistant(ChatText(text: "Stopped there.", streaming: false)))], stop: .endTurn)]
        let read = ChatSessionController.carried(shown, into: recorded).turns[0]
        let readCalls = read.items.compactMap { item -> (String, ChatToolCall)? in if case .tool(let call) = item.content { (item.id, call) } else { nil } }
        check(read.items.map(\.id) == ["qwen-user-1", "qwen-tool-live-sleep", "ask-sleep", "qwen-tool-call_touch", "ask-touch", "qwen-tool-call_test", "ask-test",
                                         "qwen-said"],
              "A call the records name after their tag is the same one, whatever its title: \(read.items.map(\.id))")
        check(readCalls.map(\.1.status) == [.cancelled, .done, .failed] && readCalls.map(\.1.denied) == [false, false, true],
              "A denied call said again as stopped reads Denied again, and a stopped one Stopped")

        // A file that a call wrote whole: only who saw it written knows whether it was new, or what it held.
        func wrote(_ id: String, _ diffs: [DiffModel]) -> ChatItem {
            var call = ChatToolCall(name: "write", kind: .edit, title: "a.txt", inputState: .whole, status: .done)
            call.diffs = diffs
            return ChatItem(id: id, content: .tool(call))
        }
        func write(_ text: String, held: String? = nil, existed: Bool? = nil, at path: String = "a.txt") -> DiffModel { .writing(text, path: path, previous: held, existed: existed) }
        func again(_ seen: [DiffModel], _ now: [DiffModel]) -> ChatToolCall? {
            let live = [ChatTurn(id: "l", items: [asked("l-u", "Write it"), wrote("w", seen)], stop: .endTurn)], back = [ChatTurn(id: "r", items: [asked("r-u", "Write it"), wrote("pi-tool-w", now)], stop: .endTurn)]
            return ChatSessionController.carried(live, into: back).turns[0].items.lazy.compactMap { if case .tool(let call) = $0.content { call } else { nil } }.first
        }
        let long = (1 ... 30).map { "line \($0)" }, new = write("one\ntwo\n", existed: false)
        check(again([new], [write("one\ntwo\n")]).map { ChatToolWords.verb($0) == "Added" && $0.diffs == [new] } == true, "A file the chat made stays Added when the harness starts again")
        let edited = write(long.joined(separator: "\n"), held: long.joined(separator: "\n").replacingOccurrences(of: "line 20", with: "was 20"))
        check(again([edited], [write(long.joined(separator: "\n"))])?.diffs == [edited] && edited.added == 1, "And one it wrote over keeps the lines that changed")
        for (what, seen, now) in [("other words", new, write("one\nthree\n")), ("more of them", new, write("one\ntwo\nthree\n")), ("another file", new, write("one\ntwo\n", at: "b.txt")),
                                  ("an edit in another place", edited, write((["line 0"] + long).joined(separator: "\n"))), ("one that nobody saw", write("one\ntwo\n"), write("one\ntwo\n"))] {
            check(again([seen], [now])?.diffs == [now], "Never from \(what)")
        }
        check(again([write("", existed: false)], [write("")])?.diffs.first?.created == true, "An empty file that was new is Added too")
    }

    /// QA round 5, R1 and R2: what a quit keeps of the column's turns that the records may not, and how it goes back over
    /// what they say: a reply stopped part way after what the records have of its turn, an error, the times.
    static func chatViewKeptTurns() {
        let began = Date(timeIntervalSince1970: 1_797_800_000)
        func asked(_ id: String, _ text: String) -> ChatItem { ChatItem(id: id, content: .user(ChatUserMessage(text: text))) }
        func words(_ id: String, _ text: String) -> ChatItem { ChatItem(id: id, content: .assistant(ChatText(text: text, streaming: false))) }
        var ran = ChatToolCall(name: "commandExecution", kind: .execute, title: "ls", inputState: .whole, status: .done)
        ran.output = "a.txt"
        let shown = [
            ChatTurn(id: "t-1", items: [asked("u-1", "Say hello"), words("w-1", "Hello.")], stop: .endTurn),
            ChatTurn(id: "t-2", items: [asked("u-2", "Write a long story"), ChatItem(id: "c-2", content: .tool(ran)), words("w-2", "word0 word1")],
                     stop: .cancelled),
            ChatTurn(id: "t-3", items: [asked("u-3", "Is the server up?")], stop: .error("502: ECONNREFUSED")),
            ChatTurn(id: "t-4", items: [asked("u-4", String(repeating: "pasted ", count: 400))], stop: .cancelled),
            ChatTurn(id: "t-5", items: [asked("u-5", "Go on")], stop: nil),
        ]
        let kept = KeptTurn.of(shown, seen: ["t-2": began], took: ["t-2": 10])
        check(kept == [KeptTurn(prompt: "Write a long story", reply: "word0 word1", stop: "cancelled", began: began, ended: began.addingTimeInterval(10)),
                       KeptTurn(prompt: "Is the server up?", stop: "error", error: "502: ECONNREFUSED")],
              "A quit keeps the turns that ended other than whole, with the reply as far as it came, the error and the times; not one begun by a long paste: \(kept)")
        let many = (0 ..< 9).map { ChatTurn(id: "s-\($0)", items: [asked("a-\($0)", "Try \($0)")], stop: .cancelled) }
        check(KeptTurn.of(many).map(\.prompt) == (3 ..< 9).map { "Try \($0)" } && kept.allSatisfy(\.sound)
              && !KeptTurn(prompt: "x", stop: "gone").sound && !KeptTurn(prompt: "", stop: "error").sound,
              "The newest few are kept, and only what the app could have written is read back")

        // Codex's records after a relaunch: the stopped turn has its command and no words; the failed one, no error.
        let records = [
            ChatTurn(id: "r-1", items: [asked("ru-1", "Say hello"), words("rw-1", "Hello.")], stop: .endTurn),
            ChatTurn(id: "r-2", items: [asked("ru-2", "Write a long story"), ChatItem(id: "rc-2", content: .tool(ran))], stop: .cancelled),
            ChatTurn(id: "r-3", items: [asked("ru-3", "Is the server up?")], stop: .endTurn),
        ]
        let (turns, places) = ChatSessionController.carried(KeptTurn.turns(kept), into: records)
        check(turns.map(\.id) == ["r-1", "r-2", "r-3"] && turns[0] == records[0]
              && turns[1].items.map(\.id) == ["ru-2", "rc-2", "kept-0-reply"] && ChatCopy.reply(turns[1]) == "word0 word1"
              && turns[1].began == began && turns[1].ended == began.addingTimeInterval(10),
              "The stopped reply goes back after what the records have of its turn, with its time: \(turns[1].items.map(\.id))")
        check(turns[2].stop == .error("502: ECONNREFUSED") && ChatBlock.of([turns[2]]).contains { if case .problem = $0 { true } else { false } }
              && places["kept-1"] == "r-3",
              "The failed turn ends in its error again, and its card shows")
        check(ChatSessionController.carried(KeptTurn.turns(kept), into: turns).turns == turns, "Put back twice, the turns are as after once")
        // A turn the records ended without a stop, as a replay can leave it, takes the kept one.
        var open = records[2]
        open.stop = nil
        check(ChatSessionController.carried(KeptTurn.turns(kept), into: [open]).turns[0].stop == .error("502: ECONNREFUSED"),
              "A turn said with no stop takes the error kept")
    }

    static func chatViewAnswers() {
        let question = CartScript.question
        var form = ChatAnswers(question)
        check(form.ready && form.answers == [["First orders only (Recommended)"]] && ChatAnswers.skipped(question) == [[]],
              "The recommended choice comes chosen, and Skip answers nothing")
        let plain = ChatQuestion(parts: [ChatQuestion.Part(text: "Which?", choices: [ChatQuestion.Choice(label: "A"), ChatQuestion.Choice(label: "B")], multiple: false)])
        check(!ChatAnswers(plain).ready, "With nothing recommended, nothing is chosen and there is nothing to answer")
        form.choose(0, "Anyone")
        form.choose(0, "First orders only (Recommended)")
        check(form.ready && form.answers == [["First orders only (Recommended)"]], "One choice of a question that takes one")
        form.other[0] = "Only in December"
        form.write(0)
        check(form.answers == [["Only in December"]] && !form.picked(0, "First orders only (Recommended)"),
              "Writing an answer of one's own takes the place of the choice")
        var many = ChatAnswers(ChatQuestion(parts: [ChatQuestion.Part(text: "Which?", choices: [ChatQuestion.Choice(label: "A"), ChatQuestion.Choice(label: "B")], multiple: true)]))
        many.choose(0, "B")
        many.choose(0, "A")
        many.other[0] = "C"
        many.write(0)
        check(many.answers == [["A", "B", "C"]], "A question that takes several keeps the card's order, and one's own words last")
        many.choose(0, "A")
        check(many.answers == [["B", "C"]], "Chosen again, a choice goes")
        check(ChatAnswers.resolved(ChatQuestion(parts: [], resolution: .answered([["Anyone"]]))) == "Answered: Anyone"
              && ChatAnswers.resolved(ChatQuestion(parts: [], resolution: .answered([[]]))) == "Skipped",
              "An answered question is one line")
    }

    static func chatViewReports() {
        let blocks = ChatMarkdown.blocks(CartScript.context)
        guard case .table(let header, let rows, _)? = blocks.last?.kind else { return check(false, "/context's table is a table") }
        check(blocks.first == .heading(2, "Context Usage") && header == ["Category", "Tokens", "Percentage"] && rows.count == 5
              && rows[0] == ["System prompt", "1.9k", "1.5%"] && ChatTableView.figures(rows, 1) && !ChatTableView.figures(rows, 0),
              "Claude Code's answer to /context is Markdown with a table, whose columns of figures are at the right")
        check(ChatMarkdown.blocks("| a\nb") == [.paragraph("| a"), .paragraph("b")], "A line that starts with a bar and is no table stays words")
        check(ChatReportView.markdown(CartScript.context) && !ChatReportView.markdown(CartScript.cost),
              "A report with headings or tables is Markdown; /cost's keeps its columns")
        var chat = ChatTranscript(session: ChatSession(harness: "claude", folder: "/p", model: large, permission: .ask))
        chat.apply(.turnStarted(id: "t"))
        chat.apply(.user(id: "u", ChatUserMessage(text: "/context")))
        chat.apply(.notice(id: "n", ChatNote(level: .info, text: CartScript.context)))
        chat.apply(.turnEnded(.endTurn, usage: nil))
        let kinds = ChatBlock.of(chat.turns).map { block -> String in
            switch block {
            case .user: "user"
            case .notice(_, let note): note.level == .info ? "report" : "notice"
            default: "other"
            }
        }
        check(kinds == ["user", "report"], "/context's answer shows in the flow, after the message that asked for it")
    }

    static func chatViewMarkdown() {
        let blocks = ChatMarkdown.blocks("""
            ## The fix
            `cartTotal()` now **subtracts** the discount.
            It rounds to cents.

            - one
              - two
            1. first
            > quoted
            ```ts
            const a = 1
            ```
            ---
            """)
        check(outline(blocks) == ["## The fix", "`cartTotal()` now **subtracts** the discount. / It rounds to cents.", "- one", "  - two", "1. first", "> quoted", "```ts const a = 1", "---"],
              "The model's Markdown in blocks: a heading, a paragraph, lists, a quote, code and a rule")
        check(ChatMarkdown.blocks("```\nnot closed") == [.code("not closed")] && ChatMarkdown.blocks("") == [],
              "A code block that is not closed yet, as it streams, still shows")
        let inline = ChatMarkdown.inline("Use `npm test` **now**")
        check(inline.runs.contains { $0.inlinePresentationIntent?.contains(.code) == true && $0.backgroundColor != nil }
              && String(inline.characters) == "Use npm test now",
              "Inline code is set apart")
    }

    /// The composer and the cards through the controller, on an engine that runs no program.
    static func chatViewController() async throws {
        let engine = FakeChatEngine()
        let conversation = ChatSessionController(harness: "claude", folder: CartScript().folder, model: large, session: nil) { _ in engine }
        conversation.draft = "   "
        try await conversation.submit()
        check(await engine.asked.isEmpty && conversation.phase == .resting, "Nothing written, nothing sent and nothing started")
        conversation.draft = "  Fix the cart total \n"
        try await conversation.submit()
        check(await soon { await engine.asked == ["start \(large)", "send Fix the cart total"] } && conversation.draft.isEmpty,
              "Send starts the harness, sends the message without the white space around it, and empties the field")
        check(await soon { conversation.status == .working } && conversation.turnBegan != nil, "The turn that runs has a start")
        conversation.draft = "And the tests"
        try await conversation.submit()
        check(await engine.asked.count == 2 && conversation.draft == "And the tests", "While a turn runs, the composer sends nothing and keeps what was written")
        await engine.say(.thinkingDelta(id: "think", "Hm"))
        try await Task.sleep(for: .milliseconds(60))
        await engine.say(.thinking(id: "think", text: "Hm, the total.", summary: nil))
        check(await soon { conversation.thought["think"] != nil } && (conversation.thought["think"] ?? 0) >= 0.05,
              "How long the model thought is measured from its first thought to its last")
        await engine.say(.approval(id: "ask", ChatApproval(tool: nil, kind: .execute, summary: "Run npm test", options: [.once, .session, .always, .deny])))
        _ = await soon { conversation.pendingApproval != nil }
        try await conversation.approve("ask", .always)
        await engine.say(.approval(id: "ask-2", ChatApproval(tool: nil, kind: .execute, summary: "Run rm", options: [.once, .deny])))
        _ = await soon { conversation.pendingApproval?.id == "ask-2" }
        try await conversation.deny("ask-2")
        await engine.say(.question(id: "q", CartScript.question))
        _ = await soon { conversation.pendingQuestion != nil }
        var form = ChatAnswers(CartScript.question)
        form.choose(0, "Anyone")
        try await conversation.answer("q", form, question: CartScript.question)
        await engine.say(.question(id: "q-2", CartScript.question))
        _ = await soon { conversation.pendingQuestion?.id == "q-2" }
        try await conversation.answer("q-2", nil, question: CartScript.question)
        check(await engine.asked.suffix(4) == ["respond ask always", "respond ask-2 deny", "answer q", "answer q-2"]
              && conversation.transcript.item("q")?.content == .question(ChatQuestion(parts: CartScript.question.parts, resolution: .answered([["Anyone"]])))
              && conversation.transcript.item("q-2")?.content == .question(ChatQuestion(parts: CartScript.question.parts, resolution: .answered([[]]))),
              "The cards answer through the engine: Allow Always, Deny, a choice, and Skip with nothing")
        await conversation.stop()
        let interrupted = await engine.asked.last == "interrupt"
        check(await soon { conversation.status == .idle } && conversation.turnBegan == nil && interrupted,
              "Stop ends the turn, and the line under it goes")
        try await conversation.submit()
        check(await soon { await engine.asked.last == "send And the tests" } && conversation.draft.isEmpty, "Once the turn is over, what was kept can be sent")
        check(conversation.efforts.isEmpty, "An engine that says nothing of effort offers none, and the model menu has no Effort")
        await conversation.end()

        let thinking = FakeChatEngine(efforts: ["low", "medium", "high"])
        let deep = ChatSessionController(harness: "claude", folder: CartScript().folder, model: large) { _ in thinking }
        deep.draft = "Plan it"
        try await deep.submit()
        _ = await soon { deep.running }
        try await deep.setEffort("high")
        let chosen = await thinking.asked.last
        check(deep.efforts == ["low", "medium", "high"] && deep.effort == "high" && chosen == "effort high",
              "An engine that offers efforts has the menu's Effort, and the choice goes to it")
        await deep.end()

        // Efforts the engine knows once its program has said what it has, and the effort a chat starts again with.
        let made = Mutex<[FakeChatEngine]>([])
        let later = ChatSessionController(harness: "claude", folder: CartScript().folder, model: large) { _ in
            let engine = FakeChatEngine(efforts: ["low", "high"], offeredAtStart: true)
            made.withLock { $0.append(engine) }
            return engine
        }
        check(later.efforts.isEmpty, "Before the program has started, no effort is offered")
        later.draft = "Plan it"
        try await later.submit()
        check(await soon { later.running } && later.efforts == ["low", "high"],
              "The efforts come once the program has said its session: \(later.efforts)")
        try await later.setEffort("high")
        await later.end()
        later.draft = "Again"
        try await later.submit()
        let again = made.withLock { $0.count == 2 ? $0[1] : nil }
        let restarted = await again?.starts.first?.effort
        check(await soon { later.running } && restarted == "high" && later.effort == "high",
              "A chat that starts again begins with the effort chosen: \(restarted ?? "none")")
        await later.end()
    }

    // MARK: The menu and the status bar

    /// View › Show in Chat View, or Show in Terminal: Chat | Terminal from the menu bar and with ⌘J, which a toolbar
    /// without room for the switch still has. And the status bar of a chat in the Chat view, whose context counts against
    /// the window the harness said, as the context's popover does.
    static func chatViewMenu(_ root: URL) async throws {
        final class Target: NSObject { @objc func run(_ sender: NSMenuItem) {} }
        let target = Target()
        let bar = MainMenu.make(target: target, action: #selector(Target.run(_:))).bar
        func leaves(_ menu: NSMenu) -> [NSMenuItem] { menu.items.flatMap { $0.submenu.map(leaves) ?? ($0.isSeparatorItem ? [] : [$0]) } }
        let items = leaves(bar), view = bar.items.first { $0.title == "View" }?.submenu
        let item = items.first { $0.action == #selector(Target.run(_:)) && $0.tag == Command.chatView.rawValue }
        let keyed = items.filter { !$0.keyEquivalent.isEmpty }.map { "\($0.keyEquivalentModifierMask.rawValue) \($0.keyEquivalent)" }
        check(item != nil && view?.items.first === item && view?.items.dropFirst().first?.isSeparatorItem == true
              && item?.title == "Show in Chat View" && item?.keyEquivalent == "j" && item?.keyEquivalentModifierMask == .command,
              "The View menu starts with Show in Chat View, with Command-J")
        check(Set(keyed).count == keyed.count && keyed.filter { $0.hasSuffix(" j") }.count == 1
              && !BrowserMenus.keys.contains { $0.key == "j" } && BenchWindow.shortcut.key != "j" && CheckSetupWindow.shortcut.key != "j",
              "No other item of the menu bar, window or browser has Command-J")

        let engine = FakeEngine(kind: .omlx, answer: { _ in Catalog(state: .timeout) })
        let state = PickerState(store: Store(root.appendingPathComponent("chat-view-menu")), handoff: { _ in }, chats: { _ in [] },
                                fetch: { _, _ in Catalog(state: .timeout) }, services: inert, engines: { _, _ in engine })
        let folder = CartScript().folder, million = 1024 * 1024
        state.projects = [Project(path: folder, time: 1_700_000_000)]
        state.path = folder
        // The engine lists the model with a window of a million tokens; the harness works with 128K of it.
        state.catalog = Catalog(state: .ready, models: [Model(id: large, alias: "", loaded: true, loading: false, favorite: false,
                                                              limit: million, reason: "", blocked: false, estimated: false)])
        let terminals = state.terminals
        terminals.effects = ChatEffects(active: { true }, bounce: {}, badge: { _ in }, bell: { _ in })
        check(!state.enabled(.chatView) && state.title(.chatView) == "Show in Chat View", "Without a chat shown there is nothing to move")
        let openclaw = OpenChat.still(folder: folder, model: large, tool: "openclaw", phase: .running)
        openclaw.note(session: "5c4b3a29-1807-4f6e-9d5c-4b3a29180f7e")
        terminals.add(openclaw)
        state.show(openclaw)
        check(!state.enabled(.chatView), "A chat of a harness without a Chat view has nowhere to move")
        let fresh = OpenChat.still(folder: folder, model: large, tool: "claude", phase: .running)
        terminals.add(fresh)
        state.show(fresh)
        check(!state.enabled(.chatView), "Nor has one whose conversation the harness has not named yet, as the switch says")

        let id = "7d1c2b3a-4f5e-4a6b-8c7d-9e0f1a2b3c4d", chatEngine = FakeChatEngine()
        let chat = OpenChat.still(folder: folder, model: large, tool: "claude", mode: .resume, phase: .running, activity: .idle)
        chat.note(session: id)
        // As every start in the app tells the network: a chat it was never told of starts blocked, and waits for the sandbox
        // to be tried out first, which takes seconds on a busy Mac.
        state.network.set(chat.id, NetSwitches())
        terminals.add(chat)
        // As every start in the app says it: one that nobody spoke of would first try the sandbox.
        state.network.set(chat.id, NetSwitches())
        let moves = MenuMoves()
        chat.chatMode.engine = { _, _ in chatEngine }
        chat.chatMode.history = { _, _, _ in nil }
        chat.chatMode.retire = { _ in }
        chat.chatMode.recorded = { _, _, _ in true }
        chat.chatMode.resume = { _, id, _ in moves.resumed.append(id ?? "new") }
        state.show(chat)
        check(state.enabled(.chatView) && state.title(.chatView) == "Show in Chat View", "A Claude Code chat in its terminal can move to the Chat view")
        state.perform(.chatView)
        // The item is off until the move is through, as another one can't begin before that.
        let moved = await soon { chat.surface == .chat && chat.running && chat.moving == nil }
        check(moved && state.title(.chatView) == "Show in Terminal" && state.enabled(.chatView),
              "Show in Chat View moves it there, and the item becomes Show in Terminal: \(chat.surface), \(chat.phase), moving \(chat.moving.map { "\($0)" } ?? "no"), \(state.title(.chatView)), refusal \(chat.refusal(to: .terminal) ?? "none")")

        await chatEngine.say(.usage(ChatUsage(input: 1200, cachedInput: 52_000, output: 310, context: 54 * 1024, window: 128 * 1024)))
        let context = { state.status(of: chat).first { $0.kind == .context } }
        check(await soon { context()?.text == "54K of 128K" } && state.chatContext[chat.id]?.window == 128 * 1024
              && abs((context()?.fraction ?? 0) - 54.0 / 128) < 0.001,
              "In the Chat view the status bar counts the context against the window the harness said, not the engine's million")
        let other = OpenChat.still(folder: folder, model: large, tool: "claude", phase: .running)
        terminals.add(other)
        state.chatFacts[other.id] = ChatFacts(model: large, tokens: 54 * 1024)
        state.chatContext[other.id] = ContextReport.total(54 * 1024, window: 128 * 1024, harnessWindow: true, at: Date())
        check(state.status(of: other).first { $0.kind == .context }?.text == "54K of " + Catalog.size(million),
              "In its terminal a chat counts it against the engine's window for the model, as before")

        state.perform(.chatView)
        check(await soon { chat.surface == .terminal && moves.resumed == [id] } && state.title(.chatView) == "Show in Chat View",
              "Show in Terminal moves it back, and the same conversation goes on in a terminal")
        for open in [openclaw, fresh, chat, other] { terminals.close(open) }
    }

    // MARK: Moves

    /// A chat keeps its title, its mode and its effort as it moves between its terminal and the Chat view.
    private static func chatViewMove(_ root: URL) async throws {
        check(ChatSurface.terminalWords("claude", permission: .auto, effort: "xhigh") == ["--permission-mode", "auto", "--effort", "xhigh"]
              && ChatSurface.terminalWords("claude", permission: .ask, effort: nil) == ["--permission-mode", "default"]
              && ChatSurface.terminalWords("claude", permission: .bypass, effort: "max") == ["--permission-mode", "bypassPermissions", "--effort", "max"]
              && ChatSurface.terminalWords("claude", permission: .acceptEdits, effort: "a b") == ["--permission-mode", "acceptEdits"],
              "Claude Code's terminal starts in the chat's mode and at its effort")
        check(ChatSurface.terminalWords("codex", permission: .plan, effort: "high")
                == ["-a", "on-request", "-s", "read-only", "-c", #"model_reasoning_effort="high""#]
              && ChatSurface.terminalWords("codex", permission: .bypass, effort: nil) == ["-a", "never", "-s", "danger-full-access"]
              && ChatSurface.terminalWords("openclaw", permission: .auto, effort: "high").isEmpty
              && ChatSurface.terminalWords("pi", permission: .bypass, effort: "high") == ["--thinking", "high"]
              && ChatSurface.terminalWords("pi", permission: .ask, effort: "a b").isEmpty,
              "Codex's terminal takes the mode as its options and the effort as a setting, Pi's the effort alone, and a harness "
              + "without a Chat view gets none")
        // What `codex --help` 0.179.0 lists for -a and -s. It refuses "untrusted" as it starts: "approval_policy = "untrusted"
        // is no longer supported".
        let approvals: Set<String> = ["on-request", "never"], sandboxes: Set<String> = ["read-only", "workspace-write", "danger-full-access"]
        let modes = CodexAppServerEngine.policies.map(\.permission)
            + ["untrusted read-only", "untrusted danger-full-access", "never workspace-write", "on-request read-only"].map { ChatPermission(rawValue: $0) }
        let refused = modes.filter { mode in
            let words = ChatSurface.terminalWords("codex", permission: mode, effort: nil)
            guard words.count == 4, words[0] == "-a", words[2] == "-s" else { return true }
            return !approvals.contains(words[1]) || !sandboxes.contains(words[3])
        }
        check(refused.isEmpty, "Every mode of a Codex chat starts its terminal with an approval policy and a sandbox Codex takes: \(refused)")
        check(ChatSurface.terminalWords("codex", permission: .ask, effort: nil) == ["-a", "on-request", "-s", "read-only"]
              && ChatSurface.returning(.plan, left: .ask, harness: "codex") == .ask
              && ChatSurface.returning(.auto, left: .ask, harness: "codex") == .auto
              && ChatSurface.returning(.auto, left: .acceptEdits, harness: "codex") == .acceptEdits
              && ChatSurface.returning(.plan, left: .ask, harness: "claude") == .plan
              && ChatSurface.returning(nil, left: .ask, harness: "codex") == nil,
              "Ask First starts Codex's terminal in Read Only, the nearest it has, and comes back as Ask First while the terminal stayed there")

        let base = root.appendingPathComponent("chat-view-move"), project = base.appendingPathComponent("shop")
        try fm.createDirectory(at: project, withIntermediateDirectories: true)
        // A stand-in for the launcher script: Claude Code's title for the conversation, and what it was given.
        let script = base.appendingPathComponent("stub.command")
        try #"""
        if [ "$2" = new ]; then printf '\033]0;\342\234\263 [think] Say hi\007'; else printf '\033]0;\342\234\263 Claude Code\007'; fi
        printf 'RAN:%s:%s:%s:%s\n' "$2" "$5" "${6:--}" "$(printf '%s' "$SHELLSTAR_MOVE_WORDS" | tr '\n' ' ')"
        IFS= read -r line
        exit 0
        """#.write(to: script, atomically: true, encoding: .utf8)
        try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: script.path)
        var setup = ChatSetup()
        setup.script = { script.path }
        setup.shell = ChatShell(path: "/bin/sh", flags: [])
        setup.release = "1.0.0"
        setup.environment = ["HOME": base.path, "PATH": "/usr/bin:/bin", "TERM": "dumb", ChatLaunch.moveWordsVariable: "--theirs"]
        setup.browser = { nil }
        setup.hooks = { nil }
        setup.network = { nil }
        let id = "7d1c2b3a-4f5e-4a6b-8c7d-9e0f1a2b3c4d"
        let moved = try ChatLaunch.make(mode: .resume, path: project.path, model: large, session: id, words: ["--permission-mode", "auto"], setup: setup)
        let plain = try ChatLaunch.make(mode: .new, path: project.path, model: large, setup: setup)
        check(moved.environment.contains(ChatLaunch.moveWordsVariable + "=--permission-mode\nauto")
              && !plain.environment.contains { $0.hasPrefix(ChatLaunch.moveWordsVariable + "=") }
              && (try? ChatLaunch.make(mode: .new, path: project.path, model: large, words: ["two\nwords"], setup: setup)) == nil,
              "The words go to the launcher one a line, never from the app's own environment, and a word with a line break is refused")

        // The launcher script's part: in the window only, one word a line, and the variable goes no further.
        let driver = """
            eval "$(sed -n '/^move_words() {/,/^}/p' Shellstar.command)"
            EMBEDDED=1; move_words; printf '%s|' "${MOVE_WORDS[@]}"; printf '%s\\n' "${SHELLSTAR_MOVE_WORDS-unset}"
            EMBEDDED=0; SHELLSTAR_MOVE_WORDS=--yolo; move_words; printf '%s:%s\\n' "${#MOVE_WORDS[@]}" "${SHELLSTAR_MOVE_WORDS-unset}"
            """
        let process = Process(), out = Pipe()
        process.executableURL = URL(fileURLWithPath: "/bin/bash")
        process.arguments = ["-c", driver]
        process.environment = ["PATH": "/usr/bin:/bin", ChatLaunch.moveWordsVariable: "--permission-mode\nauto\n-c\nsandbox_mode=\"read-only\""]
        process.currentDirectoryURL = URL(fileURLWithPath: fm.currentDirectoryPath)
        process.standardOutput = out
        try process.run()
        process.waitUntilExit()
        let said = String(decoding: out.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        check(said == "--permission-mode|auto|-c|sandbox_mode=\"read-only\"|unset\n0:unset\n",
              "The launcher script gives the harness the words of a chat in the window, and to nothing else: \(said)")

        let result = try Catalog.parse(list, tool: "claude", settings: LocalSettings(), defaultID: large)
        let state = PickerState(store: Store(base.appendingPathComponent("settings")), handoff: { _ in fatalError("Unexpected hand-off") },
                                chats: { _ in [] }, fetch: { _, _ in result }, services: inert, setup: setup)
        state.terminals.effects = ChatEffects(active: { true }, bounce: {}, badge: { _ in }, bell: { _ in })
        state.catalog = result
        state.choose(project.path)
        state.pickModel(large)
        await state.settled()
        state.launch("new")
        await state.settled()
        guard let chat = state.terminals.chats.first else { check(false, "A chat opens in the window"); return }
        let ran = await until { screen(chat).contains("RAN:new:claude:-:") }, titled = await until { SidebarWords.title(chat) == "[think] Say hi" }
        check(ran && titled && !screen(chat).contains("--theirs") && !screen(chat).contains("--permission-mode"),
              "A new chat starts with no words of the move, and its row shows the conversation's title with its first bracket")

        // To the Chat view: the mode and effort the terminal was last in, as its records say.
        chat.note(session: id)
        let engines = Mutex<[FakeChatEngine]>([])
        chat.chatMode.engine = { _, _ in
            let made = FakeChatEngine(efforts: ["low", "medium", "high", "xhigh", "max"], offeredAtStart: true)
            engines.withLock { $0.append(made) }
            return made
        }
        chat.chatMode.history = { _, _, _ in ChatHistory(turns: [], permission: .auto, effort: "high") }
        chat.chatMode.recorded = { _, _, _ in true }
        let there = await chat.switchToChat()
        guard case .switched = there, let conversation = chat.conversation, let first = engines.withLock({ $0.first }) else {
            check(false, "The chat moves to the Chat view: \(there)")
            return
        }
        let running = await until { conversation.running }, started = await first.starts.first
        check(running && conversation.permission == .auto && conversation.effort == "high"
              && started?.permission == .auto && started?.effort == "high"
              && state.status(of: chat).contains { $0.kind == .effort && $0.said == "Effort high" && !$0.marked && $0.said(tight: true, short: false) == "Effort high" }
              && !ChatStatusLine.said(state.status(of: chat), composer: true).contains { $0.kind == .effort }
              && ChatStatusLine.said(state.status(of: chat), composer: false).contains { $0.kind == .effort } && EffortChoices(state, conversation, chat: chat).said() == "High"
              && SidebarWords.title(chat) == "[think] Say hi",
              "In the Chat view it goes on in the mode and at the effort its terminal was in, the composer's button says the effort and the bar only under a terminal, and the row keeps its title")

        // Back to the terminal: as the chat was in the Chat view.
        try await conversation.setPermission(.plan)
        try await conversation.setEffort("xhigh")
        let back = await chat.switchToTerminal()
        let resumed = await until { screen(chat).contains("RAN:resume:claude:\(id):--permission-mode plan --effort xhigh") }
        let retitled = await until { chat.title.contains("Claude Code") }
        check(back == .switched(note: ChatSurface.prefill(chat.harness)) && resumed && retitled && chat.surface == .terminal
              && SidebarWords.title(chat) == "[think] Say hi",
              "Its terminal starts in the mode and at the effort it had in the Chat view, and the row keeps the conversation's title")

        // Its program ends, as when the engine is down, and Resume starts it again as the move did.
        chat.view.send(txt: "\n")
        check(await until { chat.over }, "The terminal's program ends")
        state.resume(in: chat)
        check(await until { screen(chat).contains("RAN:resume:claude:\(id):--permission-mode plan --effort xhigh") },
              "Resume goes on in the mode and at the effort the move gave the terminal, not the harness's default")
        state.terminals.endAll()
        _ = await until { !state.terminals.busy }
    }

    // MARK: Scrolling

    /// The column keeps to its end through everything but the person's own scroll, and nothing takes that back.
    static func chatViewScroll() async {
        final class Column: NSView { override var isFlipped: Bool { true } }
        // A column 1000 points long in 400 of room.
        let view = NSScrollView(frame: NSRect(x: 0, y: 0, width: 300, height: 400)), column = Column(frame: NSRect(x: 0, y: 0, width: 300, height: 1000))
        view.automaticallyAdjustsContentInsets = false
        view.drawsBackground = false
        view.documentView = column
        let scroll = ChatScroll(), clip = view.contentView
        scroll.watch(view)
        /// What is asked for the next turn of the run loop has been done.
        func done() async { for _ in 0 ..< 3 { await withCheckedContinuation { next in DispatchQueue.main.async { next.resume() } } } }
        var offset: CGFloat { clip.bounds.minY }
        /// As SwiftUI makes it longer or shorter: in a layout, which is a transaction of its own.
        func grow(_ length: CGFloat) {
            CATransaction.begin()
            column.setFrameSize(NSSize(width: 300, height: length))
            CATransaction.commit()
        }
        /// As a wheel without a gesture, the keys, or VoiceOver move it.
        func wheel(_ to: CGFloat) { clip.scroll(to: NSPoint(x: 0, y: to)); view.reflectScrolledClipView(clip) }
        func say(_ name: Notification.Name) { NotificationCenter.default.post(name: name, object: view) }
        /// As a hand on a trackpad moves it, which AppKit says around it.
        func drag(_ to: CGFloat) { wheel(to); say(NSScrollView.didLiveScrollNotification) }
        await done()
        check(offset == 600 && scroll.pinned, "The column is at its end from the start: \(offset)")
        grow(1300); await done()
        check(offset == 900, "and follows it as words come: \(offset)")
        grow(800); await done()
        check(offset == 400 && scroll.pinned, "and as it turns out shorter: \(offset)")
        view.contentInsets.bottom = 90; scroll.settle(); await done()
        check(offset == 490, "The bars that come over the composer leave the end over them: \(offset)")
        view.contentInsets.bottom = 0; scroll.settle(); await done()
        view.setFrameSize(NSSize(width: 300, height: 300)); await done()
        check(offset == 500 && scroll.pinned, "and so does a lower window: \(offset)")
        view.setFrameSize(NSSize(width: 300, height: 400)); grow(1000); await done()

        // The cause of the check that failed every other time: words came, and the person scrolled before the column had
        // followed them.
        grow(1100)
        wheel(500)
        check(!scroll.pinned, "The person's scroll lets go of the end in the moment it is made")
        await done()
        check(offset == 500, "and a move to the end that was on its way does not take it back: \(offset)")
        grow(1400); await done(); grow(1390); await done()
        check(offset == 500 && !scroll.pinned, "Scrolled up, the column stays while more comes in: \(offset)")
        wheel(970); await done()
        check(offset == 990 && scroll.pinned, "Near the end again, it goes the rest of the way and keeps to it: \(offset)")
        wheel(985); await done()
        check(offset == 985 && !scroll.pinned, "A wheel's first tick up lets go of it")
        scroll.toEnd(); await done()
        check(offset == 990 && scroll.pinned, "The button to the latest takes it back")

        // Another hears of the scroll first, and makes the column longer as rows come into view: the first thing told
        // here is the new length.
        let nested = NSScrollView(frame: view.frame), rows = Column(frame: NSRect(x: 0, y: 0, width: 300, height: 1000))
        nested.documentView = rows
        nested.contentView.postsBoundsChangedNotifications = true
        let early = NotificationCenter.default.addObserver(forName: NSView.boundsDidChangeNotification, object: nested.contentView, queue: nil) { _ in
            MainActor.assumeIsolated { if nested.contentView.bounds.minY < 100, rows.frame.height < 1200 { rows.setFrameSize(NSSize(width: 300, height: 1200)) } }
        }
        let lazy = ChatScroll()
        rows.setFrameSize(NSSize(width: 300, height: 1300))
        lazy.watch(nested); await done()
        rows.setFrameSize(NSSize(width: 300, height: 1000)); await done()
        check(nested.contentView.bounds.minY == 600 && lazy.pinned, "A lazy column is at its end")
        nested.contentView.scroll(to: .zero)
        check(nested.contentView.bounds.minY == 0 && !lazy.pinned, "Scrolled to its top, which made it longer, it stays there: \(nested.contentView.bounds.minY)")
        await done()
        check(nested.contentView.bounds.minY == 0, "and later")
        NotificationCenter.default.removeObserver(early)
        // As SwiftUI does: it lays the column out while `pinned` changes, before the new value can be read.
        lazy.toEnd(); await done()
        withObservationTracking { _ = lazy.pinned } onChange: { MainActor.assumeIsolated { rows.setFrameSize(NSSize(width: 300, height: 1500)) } }
        nested.contentView.scroll(to: .zero)
        check(nested.contentView.bounds.minY == 0 && rows.frame.height == 1500 && !lazy.pinned,
              "What is laid out as the column lets go of its end does not take the scroll back: \(nested.contentView.bounds.minY)")

        // A hand on the trackpad. Words that come do not pull the column from under it.
        say(NSScrollView.willStartLiveScrollNotification)
        for step in 1 ... 6 {
            drag(990 - CGFloat(step) * 6)
            grow(1390 + CGFloat(step) * 5)
            await done()
        }
        check(offset == 954 && !scroll.pinned, "A slow scroll up while words come is not pulled back: \(offset)")
        say(NSScrollView.didEndLiveScrollNotification); await done()
        check(offset == 954 && !scroll.pinned, "nor once the hand is off")
        say(NSScrollView.willStartLiveScrollNotification); drag(1015)
        check(scroll.pinned, "Back near the end it keeps to it")
        say(NSScrollView.didEndLiveScrollNotification); await done()
        check(offset == 1020, "and goes the rest of the way once the hand is off: \(offset)")
        say(NSScrollView.willStartLiveScrollNotification); drag(1010)
        check(scroll.pinned, "A nudge of a few points is not away")
        say(NSScrollView.didEndLiveScrollNotification); await done()
        check(offset == 1020 && scroll.pinned, "and goes back to the end")
        // A hand that rests on the trackpad: the system has not ended the scroll (QA round 3).
        say(NSScrollView.willStartLiveScrollNotification)
        grow(1500); await done()
        check(offset == 1100, "A hand that only rests there does not keep the column from following: \(offset)")
        say(NSScrollView.didEndLiveScrollNotification)

        // SwiftUI moves the column by what the rows above came out shorter or taller, in one go with its new length, as
        // the window gets another width. That is not the person's scroll; one right after it is.
        scroll.toEnd(); await done()
        CATransaction.begin()
        column.setFrameSize(NSSize(width: 300, height: 1600)); wheel(1100)
        CATransaction.commit()
        await done()
        check(offset == 1200 && scroll.pinned, "What a layout moves is not the person's scroll, and the column goes to its end again: \(offset)")
        grow(1700); wheel(900); await done()
        check(offset == 900 && !scroll.pinned, "A scroll in the same moment, after the layout, is: \(offset)")
        scroll.toEnd(); await done()
        CATransaction.begin()
        column.setFrameSize(NSSize(width: 300, height: 1750)); drag(1200)
        CATransaction.commit()
        await done()
        check(offset == 1200 && !scroll.pinned, "and a wheel's in the middle of one too, as AppKit says that it was a wheel: \(offset)")
        scroll.toEnd(); grow(1500); await done()

        // Find, and a move of the column's own that ends near the end.
        scroll.find()
        wheel(1070); wheel(1080); await done()
        check(offset == 1080 && !scroll.pinned, "Where find takes the column says nothing of the person, near the end too: \(offset)")
        try? await Task.sleep(for: .milliseconds(1100))
        wheel(1085); await done()
        check(offset == 1100 && scroll.pinned, "Once it is there, a scroll is the person's again: \(offset)")
        wheel(700); grow(1000); await done()
        check(offset == 600 && !scroll.pinned, "A column that got shorter than where it stood shows its end, and does not keep to it: \(offset)")
        grow(1200); await done()
        check(offset == 600, "so that it stays there")
        grow(300); await done()
        check(offset == 0 && scroll.pinned, "One that shows whole is at its top, and at its end: \(offset)")
        grow(1200); scroll.toEnd(); await done()

        // The scroll view goes, and another takes its place.
        let next = NSScrollView(frame: view.frame)
        next.documentView = Column(frame: NSRect(x: 0, y: 0, width: 300, height: 900))
        scroll.watch(next); scroll.stop(view); await done()
        check(next.contentView.bounds.minY == 500, "The one it is shown in now is followed: \(next.contentView.bounds.minY)")
    }

    /// A diff with a line longer than the column is as wide as the column, as the cards around it are: the line is cut.
    private static func chatViewDiffWidth() {
        let long = "export function cartTotal(subtotal: number, shipping: number, code?: string): number { return subtotal + shipping; }"
        let diff = DiffModel(path: "/p/src/cart.ts", hunks: [DiffModel.Hunk(oldStart: 1, newStart: 1, lines: [
            DiffModel.Line(kind: .context, text: "import { discounts } from \"./discounts\";"),
            DiffModel.Line(kind: .context, text: ""),
            DiffModel.Line(kind: .removed, text: long),
            DiffModel.Line(kind: .added, text: long + " // and more"),
        ])])
        let fit = NSHostingController(rootView: ChatDiffView(diff: diff)).sizeThatFits(in: CGSize(width: 320, height: 2000))
        check(fit.width <= 320, "A diff's long line is cut at the column's edge, and the box is no wider than the column: \(fit.width)")
        // QA round 7: an ACP harness's edit has no line numbers, and its empty column, in selectable text, hung below the
        // line's baseline, which made each row far taller than a numbered diff's.
        var bare = diff
        bare.numbered = false
        let short = DiffModel(path: diff.path, hunks: [DiffModel.Hunk(oldStart: 1, newStart: 1, lines: Array(diff.hunks[0].lines.prefix(2)))])
        var shortBare = short
        shortBare.numbered = false
        let heights = [diff, bare, short, shortBare].map {
            NSHostingController(rootView: ChatDiffView(diff: $0)).sizeThatFits(in: CGSize(width: 320, height: 2000)).height
        }
        check(abs(heights[0] - heights[1]) < 1 && abs(heights[2] - heights[3]) < 1 && heights[1] > heights[3],
              "A diff without line numbers has rows as tall as a numbered one's, whether its lines scroll or fit: \(heights)")
    }

    /// QA round 3: new replies and approval cards ended under the composer until the person scrolled. The real column,
    /// in a window that is never shown, keeps its end in view as turns come, as words stream in and as a card asks.
    static func chatViewFollows(_ root: URL) async throws {
        let engine = FakeEngine(kind: .omlx, answer: { _ in Catalog(state: .timeout) })
        let state = PickerState(store: Store(root.appendingPathComponent("chat-view-follows")), handoff: { _ in }, chats: { _ in [] },
                                fetch: { _, _ in Catalog(state: .timeout) }, services: inert, engines: { _, _ in engine })
        let folder = CartScript().folder
        state.projects = [Project(path: folder, time: 1_700_000_000)]
        state.path = folder
        let terminals = state.terminals
        terminals.effects = ChatEffects(active: { true }, bounce: {}, badge: { _ in }, bell: { _ in })
        let chat = OpenChat.still(folder: folder, model: large, tool: "claude", mode: .resume, phase: .running, activity: .idle)
        chat.note(session: "5e2d3c4b-6a7f-4c8d-9e0f-1a2b3c4d5e6f")
        terminals.add(chat)
        let fake = FakeChatEngine()
        let conversation = ChatSessionController(harness: "claude", folder: folder, model: large, session: chat.session) { _ in fake }
        chat.enterChat(conversation, resting: true)
        conversation.load(nil)
        state.show(chat)

        let host = NSHostingView(rootView: ChatConversationView(state: state, chat: chat, conversation: conversation))
        host.frame = NSRect(x: 0, y: 0, width: 760, height: 520)
        let window = NSWindow(contentRect: host.frame, styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = host
        defer {
            window.contentView = nil
            window.close()
            terminals.close(chat)
        }
        func scrolls(_ view: NSView) -> [NSScrollView] { ((view as? NSScrollView).map { [$0] } ?? []) + view.subviews.flatMap(scrolls) }
        // How far the column's end is under the bottom of what shows, and the figures it is made of, for the message.
        func gap() -> (CGFloat, String) {
            host.layoutSubtreeIfNeeded()
            guard let scroll = scrolls(host).max(by: { ($0.documentView?.frame.height ?? 0) < ($1.documentView?.frame.height ?? 0) }),
                  let document = scroll.documentView else { return (.infinity, "no scroll view") }
            let clip = scroll.contentView.bounds, insets = scroll.contentView.contentInsets
            let end = document.frame.height + insets.bottom
            let shown = document.isFlipped ? clip.maxY : end - clip.minY
            return (end - shown, "document \(document.frame.height), clip \(clip), insets \(insets.bottom)")
        }
        func settled() async -> (CGFloat, String) {
            var last = gap()
            for _ in 0 ..< 30 {
                try? await Task.sleep(for: .milliseconds(50))
                let now = gap()
                if abs(now.0 - last.0) < 0.5, abs(now.0) <= 2 { return now }
                last = now
            }
            return last
        }
        let story = (0 ..< 40).map { "word\($0)" }.joined(separator: " ")
        for number in 1 ... 6 {
            try await conversation.send("Message \(number)")
            for _ in 0 ..< 4 { await fake.say(.textDelta(id: "reply-\(number)", story + "\n\n")) }
            await fake.say(.turnEnded(.endTurn, usage: nil))
            _ = await soon { conversation.status == .idle }
        }
        let ended = await settled()
        check(abs(ended.0) <= 2, "After turns of long replies, the column shows its end: \(ended.0) points under the composer (\(ended.1))")

        try await conversation.send("Message 7")
        let sent = await settled()
        check(abs(sent.0) <= 2, "A message sent brings the column to its end: \(sent.0) (\(sent.1))")
        for _ in 1 ... 6 {
            await fake.say(.textDelta(id: "reply-7", story + "\n\n"))
            try? await Task.sleep(for: .milliseconds(40))
        }
        let streamed = await settled()
        check(abs(streamed.0) <= 2, "Words that stream in keep the column at its end: \(streamed.0) (\(streamed.1))")
        await fake.say(.toolStarted(id: "bash-1", name: "Bash", kind: .execute, title: "npm test"))
        await fake.say(.approval(id: "ask-1", ChatApproval(tool: "bash-1", kind: .execute, summary: "Run npm test", options: [.once, .session, .deny])))
        _ = await soon { conversation.transcript.pendingApproval != nil }
        let asked = await settled()
        check(abs(asked.0) <= 2, "An approval card that comes is in view, over the composer: \(asked.0) (\(asked.1))")
        // As in the QA's shot: a plan of steps and the turn's changes come over the composer, and the column's end
        // stays over them.
        await fake.say(.plan(id: "todo-1", [ChatTodo(text: "Read the notes", status: .active), ChatTodo(text: "Write the summary", status: .pending)]))
        await fake.say(.toolStarted(id: "edit-1", name: "Edit", kind: .edit, title: "src/cart.ts"))
        await fake.say(.toolUpdated(id: "edit-1", ChatToolUpdate(diffs: [DiffModel(path: folder + "/src/cart.ts", hunks: [DiffModel.Hunk(oldStart: 1, newStart: 1, lines: [
            DiffModel.Line(kind: .removed, text: "a"), DiffModel.Line(kind: .added, text: "b")])])])))
        _ = await soon { conversation.pinnedPlan != nil }
        // While the card waits, words that come after it don't push it out of view: the column stays with it, and goes on to
        // its end once it is answered.
        for _ in 0 ..< 4 { await fake.say(.textDelta(id: "reply-7a", story + "\n\n" + story + "\n\n" + story + "\n\n")) }
        try? await Task.sleep(for: .milliseconds(900))
        let card = conversation.rows.heights.top("ask-1").map { ChatColumn.over + $0 } ?? 0, clip = scrolls(host).compactMap { $0.documentView == nil ? nil : $0.contentView.bounds }.max { $0.height < $1.height } ?? .zero
        check(gap().0 > 100 && card >= clip.minY - 30 && card < clip.maxY - 200, "Words after a card that waits leave it in view: it begins at \(card), \(gap().1)")
        await fake.say(.approvalResolved(id: "ask-1", .chosen(.once)))
        let answered = await settled()
        check(abs(answered.0) <= 2, "Answered, the column goes on to its end: \(answered.0) (\(answered.1))")
        // The window is made larger and smaller while words come: nothing of it is the person's scroll, and the column
        // keeps to its end through all of it.
        for (step, size) in [(700, 420), (560, 640), (760, 380), (900, 600), (620, 700), (760, 520)].enumerated() {
            host.setFrameSize(NSSize(width: size.0, height: size.1))
            await fake.say(.textDelta(id: "reply-7b", story + "\n\n"))
            if step % 2 == 0 { try? await Task.sleep(for: .milliseconds(20)) }
            let sized = await settled()
            check(abs(sized.0) <= 2, "In a window of \(size) the column is at its end: \(sized.0) (\(sized.1))")
        }
        let panels = await settled()
        check(abs(panels.0) <= 2 && panels.1.contains("insets") && !panels.1.contains("insets 91.0"),
              "With the plan and the changes over the composer, the column's end is over them: \(panels.0) (\(panels.1))")
    }

    /// The second code review: a turn that began by itself, as a queued message's at a turn's end, pulled the column to
    /// its end while the person read higher up. Scrolled up, the column stays, the button to the latest shows and takes
    /// it there; a message the person sends brings it to the end, wherever they read.
    static func chatViewStaysUp(_ root: URL) async throws {
        let engine = FakeEngine(kind: .omlx, answer: { _ in Catalog(state: .timeout) })
        let state = PickerState(store: Store(root.appendingPathComponent("chat-view-stays-up")), handoff: { _ in }, chats: { _ in [] },
                                fetch: { _, _ in Catalog(state: .timeout) }, services: inert, engines: { _, _ in engine })
        let folder = CartScript().folder
        state.projects = [Project(path: folder, time: 1_700_000_000)]
        state.path = folder
        let terminals = state.terminals
        terminals.effects = ChatEffects(active: { true }, bounce: {}, badge: { _ in }, bell: { _ in })
        let chat = OpenChat.still(folder: folder, model: large, tool: "claude", mode: .resume, phase: .running, activity: .idle)
        chat.note(session: "6f3e4d5c-7b8a-4d9e-8f0a-2b3c4d5e6f7a")
        terminals.add(chat)
        let fake = FakeChatEngine()
        let conversation = ChatSessionController(harness: "claude", folder: folder, model: large, session: chat.session) { _ in fake }
        chat.enterChat(conversation, resting: true)
        conversation.load(nil)
        state.show(chat)

        let host = NSHostingView(rootView: ChatConversationView(state: state, chat: chat, conversation: conversation))
        host.frame = NSRect(x: 0, y: 0, width: 760, height: 520)
        let window = NSWindow(contentRect: host.frame, styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = host
        defer {
            window.contentView = nil
            window.close()
            terminals.close(chat)
        }
        func scrolls(_ view: NSView) -> [NSScrollView] { ((view as? NSScrollView).map { [$0] } ?? []) + view.subviews.flatMap(scrolls) }
        func column() -> NSScrollView? {
            host.layoutSubtreeIfNeeded()
            return scrolls(host).max { ($0.documentView?.frame.height ?? 0) < ($1.documentView?.frame.height ?? 0) }
        }
        /// How far the column's end is under the bottom of what shows.
        func gap() -> CGFloat {
            guard let scroll = column(), let document = scroll.documentView else { return .infinity }
            let clip = scroll.contentView.bounds, insets = scroll.contentView.contentInsets
            let end = document.frame.height + insets.bottom
            return end - (document.isFlipped ? clip.maxY : end - clip.minY)
        }
        /// The gap once it has stopped changing.
        func settled() async -> CGFloat {
            var last = gap()
            for _ in 0 ..< 30 {
                try? await Task.sleep(for: .milliseconds(50))
                let now = gap()
                if abs(now - last) < 0.5 { return now }
                last = now
            }
            return last
        }
        /// Up to the column's top, as the person's wheel takes it.
        func scrollUp() async {
            guard let scroll = column(), let document = scroll.documentView else { return }
            let insets = scroll.contentView.contentInsets, clip = scroll.contentView.bounds
            scroll.contentView.scroll(to: NSPoint(x: 0, y: document.isFlipped ? -insets.top : document.frame.height - clip.height))
            scroll.reflectScrolledClipView(scroll.contentView)
            try? await Task.sleep(for: .milliseconds(300))
        }
        /// The button to the latest, as VoiceOver finds it: SwiftUI builds its elements once something asks for them.
        enhancedAccessibility(true)
        defer { enhancedAccessibility(false) }
        func latest() -> Element? { elements(window).first { $0.text == ChatLatestButton.words } }
        let story = (0 ..< 40).map { "word\($0)" }.joined(separator: " ")
        for number in 1 ... 5 {
            try await conversation.send("Message \(number)")
            for _ in 0 ..< 4 { await fake.say(.textDelta(id: "reply-\(number)", story + "\n\n")) }
            await fake.say(.turnEnded(.endTurn, usage: nil))
            _ = await soon { conversation.status == .idle }
        }
        check(abs(await settled()) <= 2 && latest() == nil, "At the column's end, there is no button to the latest")
        // The empty chat this began as: a title that wraps with no limit asked the window for a thousand points.
        check(window.frame.height == 520, "The window is as tall as it was before the empty chat's opening showed: \(window.frame.height)")

        // A turn runs, with a message queued for its end; the person scrolls up to read.
        try await conversation.send("Message 6")
        await fake.say(.textDelta(id: "reply-6", story + "\n\n"))
        conversation.draft = "Then run the tests"
        conversation.queue()
        _ = await settled()
        await scrollUp()
        let up = await settled()
        check(up > 300, "Scrolled up, the column is far from its end: \(up)")
        await fake.say(.textDelta(id: "reply-6", story + "\n\n"))
        await fake.say(.turnEnded(.endTurn, usage: nil))
        check(await soon { conversation.turns.count == 7 && conversation.queued.isEmpty }, "The queued message goes by itself at the turn's end")
        await fake.say(.textDelta(id: "reply-7", story))
        let stayed = await settled()
        check(stayed > 300, "A turn that begins by itself leaves the person where they read: \(stayed) points from the end")
        check(await soon { latest() != nil }, "Scrolled up, the button to the latest shows over the composer: \(String(describing: latest()?.frame))")
        await fake.say(.turnEnded(.endTurn, usage: nil))
        _ = await soon { conversation.status == .idle }
        check(await settled() > 300, "The turn's end leaves the column where it is too")

        // The button takes it to the end, and goes.
        check(latest()?.press() == true, "The button to the latest can be pressed")
        check(abs(await settled()) <= 2, "The button to the latest takes the column to its end: \(gap())")
        check(await soon { latest() == nil }, "At the end, the button goes")

        // Scrolled up again, a message the person sends brings the column to its end.
        await scrollUp()
        check(await settled() > 300, "Scrolled up again")
        conversation.draft = "One more thing"
        try await conversation.submit()
        for _ in 0 ..< 2 { await fake.say(.textDelta(id: "reply-8", story + "\n\n")) }
        let sent = await settled()
        check(abs(sent) <= 2 && conversation.sends == 1, "A message the person sends brings the column to its end: \(sent)")

        // Find takes the column to its match, and is done with it: scrolled elsewhere, the column stays there, whatever
        // comes. SwiftUI goes to a place it was sent to again with a later update.
        func offset() -> CGFloat { column()?.contentView.bounds.minY ?? -1 }
        ChatMotion.still = true
        defer { ChatMotion.still = false }
        conversation.find.open()
        conversation.find.query = "Message 4"
        check(await soon { offset() > 300 && gap() > 300 }, "Find takes the column to its match: \(offset()), \(gap())")
        try? await Task.sleep(for: .milliseconds(400))
        await scrollUp()
        let top = offset()
        // Not more than one, so that the turn is no taller than what shows (see the last check).
        await fake.say(.textDelta(id: "reply-8", story + "\n\n"))
        await fake.say(.turnEnded(.endTurn, usage: nil))
        _ = await soon { conversation.status == .idle }
        _ = await settled()
        check(abs(offset() - top) <= 2, "Scrolled away from the match, the column stays there as words come: \(offset()), \(top)")
        conversation.find.close()
        _ = await settled()
        check(gap() > 300, "and as the find bar goes")

        // Shown anew, as when the person comes back to the chat, it opens at its end: no frame shows its top.
        let again = NSHostingView(rootView: ChatConversationView(state: state, chat: chat, conversation: conversation))
        again.frame = host.frame
        window.contentView = again
        again.layoutSubtreeIfNeeded()
        again.displayIfNeeded()
        let first = scrolls(again).max { ($0.documentView?.frame.height ?? 0) < ($1.documentView?.frame.height ?? 0) }.map(ChatScrollEnd.init)
        // At the start of its last turn, where that is so near: the room under the last row is all that is out of view.
        check(first.map { $0.length > 1000 && $0.gap <= ChatColumn.under(aster: state.aster ? state.asterSize : nil) + 12 } == true, "The chat opens at its end, in its first frame: \(String(describing: first))")
    }

    // MARK: Keys

    /// The window's own keys leave the composer alone: Return sends from it, and the arrows, Escape, Tab and letters are
    /// its own, where they used to start a new chat in a terminal, move through the sidebar or clear its search.
    static func chatViewKeys(_ root: URL) async throws {
        let engine = FakeEngine(kind: .omlx, answer: { _ in Catalog(state: .timeout) })
        let state = PickerState(store: Store(root.appendingPathComponent("chat-view-keys")), handoff: { _ in }, chats: { _ in [] },
                                fetch: { _, _ in Catalog(state: .timeout) }, services: inert, engines: { _, _ in engine })
        let folder = CartScript().folder
        state.projects = [Project(path: folder, time: 1_700_000_000)]
        state.path = folder
        var quits = 0
        state.quit = { quits += 1 }
        let terminals = state.terminals
        terminals.effects = ChatEffects(active: { true }, bounce: {}, badge: { _ in }, bell: { _ in })
        let chat = OpenChat.still(folder: folder, model: large, tool: "claude", mode: .resume, phase: .running, activity: .idle)
        chat.note(session: "7d1c2b3a-4f5e-4a6b-8c7d-9e0f1a2b3c4d")
        terminals.add(chat)
        let fake = FakeChatEngine()
        let conversation = ChatSessionController(harness: "claude", folder: folder, model: large, session: chat.session) { _ in fake }
        chat.enterChat(conversation, resting: true)
        conversation.load(nil)
        state.show(chat)
        _ = terminals.takeFocusRequest()

        // The real composer and a search field in a window that is never shown, each given the keyboard in turn.
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 720, height: 240), styleMask: [.titled], backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        let content = NSView(frame: NSRect(x: 0, y: 0, width: 720, height: 240))
        let composer = NSHostingView(rootView: ChatComposer(state: state, chat: chat, conversation: conversation))
        composer.frame = NSRect(x: 0, y: 40, width: 720, height: 200)
        let search = NSSearchField(frame: NSRect(x: 0, y: 0, width: 200, height: 24))
        content.addSubview(composer)
        content.addSubview(search)
        window.contentView = content
        let end = Date().addingTimeInterval(2)
        func editable(_ view: NSView) -> [NSView] {
            let mine: [NSView] = (view as? NSTextField).map { $0.isEditable ? [$0] : [] } ?? (view as? NSTextView).map { $0.isEditable ? [$0] : [] } ?? []
            return mine + view.subviews.flatMap(editable)
        }
        while editable(composer).isEmpty, Date() < end {
            composer.layoutSubtreeIfNeeded()
            try? await Task.sleep(for: .milliseconds(20))
        }
        guard let field = editable(composer).first else { check(false, "The composer has a text field"); return }
        window.makeFirstResponder(field)
        let typing = KeyFocus(window.firstResponder)
        window.makeFirstResponder(search)
        let searching = KeyFocus(window.firstResponder)
        check(typing == .field && searching == .text, "The composer is a field of its own, and a search field is a search")

        func key(_ characters: String, _ code: UInt16, _ modifiers: NSEvent.ModifierFlags = []) -> NSEvent {
            NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: modifiers, timestamp: 0, windowNumber: 0, context: nil,
                             characters: characters, charactersIgnoringModifiers: characters, isARepeat: false, keyCode: code)!
        }
        let keys = [key("\r", 36), key("\r", 76), key("\r", 36, .shift), key("\r", 36, .command), key("\r", 36, .option),
                    key("\u{F700}", 126), key("\u{F701}", 125), key("\u{F702}", 123), key("\u{F703}", 124), key("\u{1B}", 53),
                    key("\t", 48), key(".", 47, .command), key("j", 38, .command), key(" ", 49), key("/", 44)]
            + "mlecrnfuo123,".map { key(String($0), 0) }
        state.search = ""
        let chats = terminals.chats.count
        let taken = keys.filter { state.key($0, focus: typing) }
        await state.settled()
        check(taken.isEmpty, "Typing in the composer, the window takes no key: \(taken.map(\.keyCode))")
        check(terminals.chats.count == chats && terminals.shown === chat && !terminals.takeFocusRequest() && state.screen == .projects
              && state.search.isEmpty && !state.searching && quits == 0 && state.notice.isEmpty,
              "Return, Shift-Return, the arrows, Escape, Tab and the letters start, move, close and search nothing")
        // While the sidebar's search has the keyboard, it is a search whatever field the system made for it.
        state.search = "cof"
        state.searching = true
        check(state.key(key("\u{1B}", 53), focus: typing) && state.search.isEmpty, "Escape in the sidebar's search clears it")
        state.searching = false

        // The composer's own keys, typed into it: Shift-Return and Option-Return start a new line and Return sends.
        func press(_ event: NSEvent) async {
            window.makeFirstResponder(field)
            window.sendEvent(event)
            try? await Task.sleep(for: .milliseconds(150))
        }
        func asked() async -> [String] { await fake.asked.filter { $0.hasPrefix("send") || $0 == "interrupt" } }
        conversation.draft = "Fix it"
        try? await Task.sleep(for: .milliseconds(150))
        await press(key("\r", 36, .shift))
        await press(key("\r", 36, .option))
        var sent = await asked()
        check(conversation.draft == "Fix it\n\n" && sent.isEmpty,
              "Shift-Return and Option-Return start a new line, and send nothing: \(conversation.draft.debugDescription) \(sent)")
        await press(key("\r", 36))
        let going = await soon { await asked() == ["send Fix it"] && conversation.status == .working }
        sent = await asked()
        check(going && conversation.draft.isEmpty, "Return sends: \(sent)")
        // While the turn runs, Return queues the message for its end, and Escape stops the turn, as in the terminals.
        conversation.draft = "And the tests"
        try? await Task.sleep(for: .milliseconds(150))
        await press(key("\r", 36))
        sent = await asked()
        check(conversation.queued.map(\.text) == ["And the tests"] && conversation.draft.isEmpty && sent == ["send Fix it"],
              "Return while the turn runs queues the message, and the field is empty for the next: \(conversation.queued.map(\.text))")
        await press(key("\u{1B}", 53))
        let stopped = await soon { await asked().last == "interrupt" && conversation.status == .idle }
        check(stopped && conversation.queued.isEmpty && conversation.draft == "And the tests",
              "Escape stops the turn, as ⌘. does, and the queued message comes back to the field instead of going")
        await press(key("\u{1B}", 53))
        sent = await asked()
        check(sent.filter { $0 == "interrupt" }.count == 1 && conversation.draft == "And the tests", "Escape with no turn running does nothing")
        await press(key("\r", 36))
        _ = await soon { conversation.status == .working }
        // While a card asks, Escape is its Deny, as its button says, and never Stop: the turn goes on (QA of 1.0.3).
        await fake.say(.toolStarted(id: "card", name: "Bash", kind: .execute, title: "touch a"), .toolUpdated(id: "card", ChatToolUpdate(status: .pending)),
                       .approval(id: "ask-card", ChatApproval(tool: "card", kind: .execute, summary: "Run touch a", options: [.once, .session, .deny])))
        _ = await soon { conversation.status == .waitingApproval }
        conversation.draft = "Another name"
        try? await Task.sleep(for: .milliseconds(150))
        await press(key("\u{1B}", 53))
        sent = await fake.asked
        check(conversation.status == .waitingApproval && conversation.draft == "Another name" && !sent.contains("respond ask-card deny") && sent.filter { $0 == "interrupt" }.count == 1,
              "With words for the card written, Escape does nothing, and the words stay: \(sent.suffix(3))")
        conversation.draft = ""
        try? await Task.sleep(for: .milliseconds(150))
        await press(key("\u{1B}", 53))
        let refused = await soon { await fake.asked.last == "respond ask-card deny" && conversation.status == .working }
        sent = await fake.asked
        check(refused && sent.filter { $0 == "interrupt" }.count == 1, "Escape denies the card, and the turn goes on: \(sent.suffix(3)) \(conversation.status)")
        conversation.find.open()
        await press(key("\u{1B}", 53))
        sent = await fake.asked
        check(!conversation.find.shown && conversation.status == .working && sent.filter { $0 == "interrupt" }.count == 1, "With find's bar open, Escape in the composer closes that and stops nothing")
        conversation.draft = "One"
        conversation.queue()
        conversation.draft = "Two"
        conversation.queue()
        conversation.draft = "Three"
        conversation.queue()
        if let second = conversation.queued.dropFirst().first { conversation.unqueue(second.id) }
        await fake.say(.turnEnded(.endTurn, usage: nil))
        let together = await soon { await asked().last == "send One\n\nThree" }
        sent = await asked()
        check(together && conversation.queued.isEmpty, "At the turn's end what was queued goes as one message, without what was taken back: \(sent)")
        window.contentView = nil

        // ⌘F in the whole Chat view, with the keys in the composer: the find field takes them, and Escape closes the bar.
        let whole = NSHostingView(rootView: ChatConversationView(state: state, chat: chat, conversation: conversation))
        whole.frame = NSRect(x: 0, y: 0, width: 720, height: 480)
        let finding = NSWindow(contentRect: whole.frame, styleMask: [.titled], backing: .buffered, defer: true)
        finding.isReleasedWhenClosed = false
        finding.contentView = whole
        func fields() -> [NSView] { whole.layoutSubtreeIfNeeded(); return editable(whole) }
        func placeholder(_ view: NSView) -> String? {
            (view as? NSTextField).flatMap { $0.placeholderString ?? $0.placeholderAttributedString?.string }
        }
        _ = await soon { !fields().isEmpty }
        if let composing = fields().first { finding.makeFirstResponder(composing) }
        conversation.find.query = ""
        terminals.find()
        let found = await soon {
            guard let editor = finding.firstResponder as? NSTextView, editor.isFieldEditor else { return false }
            return fields().contains { ($0 as? NSTextField)?.currentEditor() === editor && placeholder($0) == "Find in Conversation" }
        }
        check(conversation.find.shown && found, "⌘F opens the find bar with the keys in its field: \(String(describing: finding.firstResponder))")
        finding.sendEvent(key("c", 8))
        finding.sendEvent(key("a", 0))
        let typedIn = await soon { conversation.find.query == "ca" }
        check(typedIn && conversation.draft.isEmpty, "What is typed goes to the find field, not the composer: \(conversation.find.query.debugDescription)")
        finding.sendEvent(key("\u{1B}", 53))
        let closed = await soon { !conversation.find.shown }
        check(closed, "Escape closes the find bar")
        // With the keys anywhere else in the window, Escape closes it too.
        terminals.find()
        _ = await soon { conversation.find.shown }
        finding.makeFirstResponder(nil)
        finding.sendEvent(key("\u{1B}", 53))
        check(await soon { !conversation.find.shown }, "Escape closes the find bar wherever the keys are")
        finding.contentView = nil
        terminals.close(chat)
    }

    // MARK: Pictures

    /// A little taller than a chat's usual picture, so that a whole turn shows.
    static let chatViewSize = CGSize(width: 1040, height: 800)

    /// Pictures of a chat in the Chat view: Claude Code with a group of tool calls, an edit's diff, an approval and the
    /// composer; the same while it writes; a question; and Codex with its reasoning, a command and its turn's changes.
    static func renderChatView(_ state: PickerState, _ suffix: String, render: (AnyView, String, CGSize) throws -> Void) throws {
        let folder = state.projects.first { $0.path.hasSuffix("/coffee-store") }?.path ?? state.projects[0].path
        let terminals = state.terminals
        terminals.effects = ChatEffects(active: { true }, bounce: {}, badge: { _ in }, bell: { _ in })
        state.recent = [large: Speed(generation: 47, prompt: 1180)]
        // The pictures' window is never key, where a prominent button is grey: drawn as a window in use has it.
        let window = AnyView(PickerView(state: state).environment(\.terminalStandIn, AnyView(TerminalPlaceholder()))
            .environment(\.appearsActive, true))
        func spin(_ done: () -> Bool) {
            let end = Date().addingTimeInterval(5)
            while !done(), Date() < end { RunLoop.current.run(until: Date().addingTimeInterval(0.01)) }
        }
        let script = CartScript(folder: folder)
        /// A chat in the Chat view whose engine says `events` after the person's message.
        func chat(_ harness: String, permission: ChatPermission, message: String, events: [ChatEvent],
                  modes: [ChatModeOption] = []) -> (OpenChat, ChatSessionController, FakeChatEngine) {
            let engine = FakeChatEngine(harness: harness, modes: modes)
            let chat = OpenChat.still(folder: folder, model: large, tool: harness, mode: .resume, phase: .running, title: message)
            chat.note(session: harness == "codex" ? "0a9b8c7d-6e5f-4a3b-9c2d-1e0f9a8b7c6d" : "7d1c2b3a-4f5e-4a6b-8c7d-9e0f1a2b3c4d")
            terminals.add(chat)
            let conversation = ChatSessionController(harness: harness, folder: folder, model: large, permission: permission,
                                                     session: chat.session) { _ in engine }
            chat.enterChat(conversation, resting: false)
            conversation.load(nil)
            Task { try? await conversation.send(message) }
            spin { conversation.status == .working }
            Task { for event in events { await engine.say(event) } }
            spin { conversation.items.count >= 2 }
            RunLoop.current.run(until: Date().addingTimeInterval(0.1))
            return (chat, conversation, engine)
        }

        let (claude, cart, cartEngine) = chat("claude", permission: .acceptEdits, message: "Find out why and fix it, then run the cart tests.",
                                              events: script.claude)
        spin { cart.pendingApproval != nil && cart.usage != nil }
        cart.thought["think-1"] = 9
        cart.turnBegan = Date().addingTimeInterval(-41)
        state.show(claude)
        let line = state.status(of: claude).map(\.text)
        check(claude.surface == .chat && claude.running && cart.pendingApproval?.id == "ask-1"
              && line.contains("54K of 128K") && line.contains("47 tok/s") && line.first == large,
              "A Claude Code chat in the Chat view waits for an approval, and the line under it has the engine's tokens · " + suffix)
        try render(window, "ChatView-Claude-" + suffix, Self.chatViewSize)

        // The same chat once the command was allowed, and the model writes.
        Task { try? await cart.approve("ask-1") }
        spin { cart.pendingApproval == nil }
        let writing: [ChatEvent] = [.toolFinished(id: "bash-2", output: CartScript.passing, failed: false),
                                    .textDelta(id: "text-2", "All 12 cart tests pass. The cart now shows **€12.60** with WELCOME20. I’ll check the page once more in the brow")]
        Task { for event in writing { await cartEngine.say(event) } }
        spin { cart.transcript.item("text-2") != nil }
        // What the person wrote meanwhile waits for the turn's end.
        cart.draft = "Then check it on a phone-sized window too."
        cart.queue()
        RunLoop.current.run(until: Date().addingTimeInterval(0.1))
        cart.turnBegan = Date().addingTimeInterval(-41)
        check(ChatProgress.doing(cart.transcript.openTurn) == "Writing" && ChatComposerAction.of(cart.status, draft: "") == .stop,
              "While the model writes, the line under it says so and the composer offers Stop · " + suffix)
        try render(window, "ChatView-Writing-" + suffix, Self.chatViewSize)
        cart.unqueue()
        cart.draft = ""
        terminals.close(claude)

        let (asking, ask, _) = chat("claude", permission: .ask, message: "Add a check for the discount code.", events: [
            .toolStarted(id: "grep-1", name: "Grep", kind: .search, title: "WELCOME20"),
            .toolInput(id: "grep-1", #"{"pattern":"WELCOME20"}"#),
            .toolFinished(id: "grep-1", output: "src/lib/codes.ts\nsrc/lib/cart.ts\nsrc/lib/cart.test.ts", failed: false),
            .usage(ChatUsage(input: 700, cachedInput: 22_000, output: 160, context: 23 * 1024, window: 128 * 1024)),
            .question(id: "q-1", CartScript.question)])
        spin { ask.pendingQuestion != nil && ask.usage != nil }
        ask.turnBegan = Date().addingTimeInterval(-12)
        state.show(asking)
        check(state.status(of: asking).contains { $0.text == "23K of 128K" },
              "While Claude Code asks, the line under the chat counts the context it said · " + suffix)
        try render(window, "ChatView-Question-" + suffix, Self.chatViewSize)
        terminals.close(asking)

        let (codex, fix, _) = chat("codex", permission: .auto, message: "Fix the cart total and add a test.", events: script.codex)
        spin { fix.status == .idle && fix.turns.last?.stop != nil }
        state.show(codex)
        check(codex.surface == .chat && fix.turns.last?.diffs.count == 2, "A Codex chat in the Chat view, its turn over · " + suffix)
        try render(window, "ChatView-Codex-" + suffix, Self.chatViewSize)
        terminals.close(codex)

        // Nearly full: over the composer a strip says so, with Compact Now and New Chat from Summary.
        let (full, nearly, _) = chat("claude", permission: .acceptEdits, message: "Add the gift card step to checkout.", events: [
            .textDelta(id: "text-f", "The gift card step is in, between the address and the payment, and the cart tests pass."),
            .turnEnded(.endTurn, usage: ChatUsage(input: 900, cachedInput: 113_000, output: 240, context: 115 * 1024, window: 128 * 1024))])
        spin { nearly.status == .idle && nearly.turns.last?.stop != nil && state.contextPanel(full).crowded }
        state.show(full)
        RunLoop.current.run(until: Date().addingTimeInterval(0.1))
        let crowded = state.contextPanel(full)
        check(ChatContextStrip.shown(crowded, putAway: nil) && crowded.percent == "90%" && crowded.compact.enabled
              && state.summaryRefusal(full) == nil,
              "At 90% of the window the strip offers Compact Now and New Chat from Summary · " + suffix)
        try render(window, "ChatView-NearlyFull-" + suffix, Self.chatViewSize)
        terminals.close(full)

        // Codex's hooks wait for trust: the card over the composer asks, as Codex's terminal does.
        let hooks = [ChatHookTrust.Hook(key: "/<session-flags>/config.toml:post_tool_use:0:0", hash: "sha256:74da", event: "postToolUse",
                                        command: HookWiring.command + " codex PostToolUse", source: "sessionFlags"),
                     ChatHookTrust.Hook(key: "/<session-flags>/config.toml:stop:0:0", hash: "sha256:07ce", event: "stop",
                                        command: HookWiring.command + " codex Stop", source: "sessionFlags"),
                     ChatHookTrust.Hook(key: "/Users/someone/.codex/config.toml:stop:0:0", hash: "sha256:9a1b", event: "stop",
                                        command: "say 'Codex is done'", source: "user", changed: true)]
        let trusting = TrustingChatEngine(hooks)
        let hooked = OpenChat.still(folder: folder, model: large, tool: "codex", mode: .resume, phase: .running, title: "Run the cart tests.")
        hooked.note(session: "0a9b8c7d-6e5f-4a3b-9c2d-1e0f9a8b7c6d")
        terminals.add(hooked)
        let review = ChatSessionController(harness: "codex", folder: folder, model: large, permission: .auto, session: hooked.session) { _ in trusting }
        hooked.enterChat(review, resting: false)
        review.load(nil)
        Task { try? await review.send("Run the cart tests.") }
        spin { review.hookTrust != nil && review.turns.last?.stop != nil }
        state.show(hooked)
        RunLoop.current.run(until: Date().addingTimeInterval(0.1))
        check(review.hookTrust?.hooks == hooks && review.hookTrust?.listed == [hooks[2]] && review.hookTrust?.summary == "1 hook is new or changed."
              && ChatHookTrust(hooks: Array(hooks.prefix(2))).summary == "Codex asks before it runs Shellstar’s hooks for this chat."
              && review.status == .idle,
              "A Codex chat whose hooks wait for trust shows the card, which lists the person's hooks but not Shellstar's own · " + suffix)
        try render(window, "ChatView-HookTrust-" + suffix, Self.chatViewSize)
        try render(AnyView(ChatHookTrustCard(conversation: review, listed: true).frame(width: ChatColumn.width).padding(20)
                    .background(ChatColumn.page)),
                   "HookTrustCard-" + suffix, CGSize(width: ChatColumn.width + 40, height: 260))
        terminals.close(hooked)

        // A folder Claude Code does not trust yet: the Chat view asks before anything of it runs, as its terminal does.
        let untrusted = OpenChat.still(folder: folder, model: large, tool: "claude", phase: .starting, title: "")
        terminals.add(untrusted)
        let askingTrust = ChatSessionController(harness: "claude", folder: folder, model: large) { _ in FakeChatEngine() }
        askingTrust.gate = ChatFolderGate(ask: { harness, place in
            ChatFolderTrust(harness: harness, folder: place, found: [".claude/settings.json", ".mcp.json"])
        }, keep: { _ in })
        untrusted.enterChat(askingTrust, resting: false)
        askingTrust.load(nil)
        askingTrust.begin()
        state.show(untrusted)
        RunLoop.current.run(until: Date().addingTimeInterval(0.1))
        check(askingTrust.folderTrust?.found == [".claude/settings.json", ".mcp.json"] && !askingTrust.active && untrusted.status == "Waiting for you",
              "A chat in a folder Claude Code does not trust asks before it starts, and its row waits for the person · " + suffix)
        try render(window, "ChatView-FolderTrust-" + suffix, Self.chatViewSize)
        try render(AnyView(ChatFolderTrustCard(conversation: askingTrust).frame(width: ChatColumn.width).padding(20)
                    .background(ChatColumn.page)),
                   "FolderTrustCard-" + suffix, CGSize(width: ChatColumn.width + 40, height: 200))
        terminals.close(untrusted)

        // What fills the context, as Claude Code answers /context.
        let (report, reportChat, _) = chat("claude", permission: .acceptEdits, message: "/context", events: [
            .notice(id: "context-1", ChatNote(level: .info, text: CartScript.context)),
            .turnEnded(.endTurn, usage: ChatUsage(input: 0, cachedInput: 0, output: 0, context: 54 * 1024, window: 128 * 1024))])
        spin { reportChat.status == .idle && reportChat.turns.last?.stop != nil }
        state.show(report)
        try render(window, "ChatView-Context-" + suffix, Self.chatViewSize)
        terminals.close(report)

        // Codex asks with its own answers, after the warning it says once in a chat.
        let (codexAsks, asks, _) = chat("codex", permission: .ask, message: "Clear the test cache and run the tests again.", events: [
            .notice(id: nil, ChatNote(level: .warning, text: CodexAppServerEngine.plain(warning: "Model metadata for `Qwen4-35B-A3B-oQ6e-mtp` not found. Defaulting to fallback metadata; this can degrade performance and cause issues."))),
            .toolStarted(id: "cmd-2", name: "commandExecution", kind: .execute, title: "rm -rf node_modules/.vite && npm test"),
            .toolInput(id: "cmd-2", #"{"command":"/bin/zsh -lc 'rm -rf node_modules/.vite && npm test'"}"#),
            .usage(ChatUsage(input: 600, cachedInput: 18_000, output: 90, context: 19 * 1024, window: 128 * 1024)),
            .approval(id: "ask-2", ChatApproval(tool: "cmd-2", kind: .execute, summary: "Run rm -rf node_modules/.vite && npm test",
                                                detail: "Clear Vite's cache, which keeps the old cart module", options: [.once, .session, .always, .deny]))])
        spin { asks.pendingApproval != nil && asks.usage != nil }
        asks.turnBegan = Date().addingTimeInterval(-8)
        state.show(codexAsks)
        check(state.status(of: codexAsks).contains { $0.text == "19K of 128K" },
              "While Codex asks, the line under the chat counts the context it said · " + suffix)
        check(ChatApprovalWords.allowing(asks.pendingApproval!.approval, harness: "codex") == [.session, .once],
              "Codex's card offers this command for this chat and Allow Once, and all projects in its menu · " + suffix)
        try render(window, "ChatView-CodexAsks-" + suffix, Self.chatViewSize)
        terminals.close(codexAsks)

        // Pi asks through the app's extension for it, with that one's choices, in its modes (PiRpcEngine, PiChat).
        let (piAsking, piAsks, _) = chat("pi", permission: .ask, message: "Run the cart tests, then fix what fails.", events: [
            .toolStarted(id: "pi-bash-1", name: "bash", kind: .execute, title: "npm test -- cart"),
            .toolInput(id: "pi-bash-1", #"{"command":"npm test -- cart"}"#),
            .usage(ChatUsage(input: 4_100, cachedInput: 0, output: 70, context: 14 * 1024, window: 128 * 1024)),
            .approval(id: "approval:pi-bash-1", ChatApproval(tool: "pi-bash-1", kind: .execute, summary: "Run npm test -- cart",
                                                             detail: "npm test -- cart", options: ChatApprovalChoice.options(PiChat.choices),
                                                             choices: PiChat.choices))], modes: PiChat.modes)
        spin { piAsks.pendingApproval != nil && piAsks.usage != nil }
        piAsks.turnBegan = Date().addingTimeInterval(-6)
        state.show(piAsking)
        check(piAsking.surface == .chat && piAsks.permissionMode.title == "Ask First" && piAsks.permissionModes.filter { $0.permission != .inFolder }.map(\.title) == PiChat.modes.map(\.name)
              && state.status(of: piAsking).contains { $0.text == "14K of 128K" } && state.contextPanel(piAsking).window == 128 * 1024
              && piAsks.pendingApproval.map({ ChatApprovalWords.answers($0.approval, harness: "pi").buttons.map(\.title) })
                == ["Allow All Commands for This Chat", "Allow Once"],
              "A Pi chat in the Chat view asks before a command, in Pi's modes from the app's extension · " + suffix)
        try render(window, "ChatView-PiAsks-" + suffix, Self.chatViewSize)
        terminals.close(piAsking)

        // A Codex chat from the last time the app ran, back in the Chat view: its turns read from what Codex 0.179.0 wrote.
        let restoredID = "01a29459-8c23-7921-8a89-ef969940d507"
        let codexHome = fm.temporaryDirectory.appendingPathComponent("shellstar-render-codex-\(suffix)-\(getpid())")
        let rollout = codexHome.appendingPathComponent("sessions/2026/12/20/rollout-2026-12-20T16-47-06-\(restoredID).jsonl")
        try? fm.removeItem(at: codexHome)
        try fm.createDirectory(at: rollout.deletingLastPathComponent(), withIntermediateDirectories: true)
        try fm.copyItem(at: URL(fileURLWithPath: "Tests/Fixtures/codex-rollout/restored-0.179.0.jsonl"), to: rollout)
        let reads = terminals.chatMode.history, writtenDown = terminals.chatMode.recorded
        terminals.chatMode.history = { harness, folder, session in ChatHistory.read(harness: harness, folder: folder, session: session, codex: codexHome) }
        terminals.chatMode.recorded = { ChatSurface.recorded(harness: $0, folder: $1, session: $2, codex: codexHome) }
        // QA round 3, M10: a chat from last time, shown in a longer chat's place before its turns are read, has a column
        // of its own that comes to its end: not the other's, scrolled to where that one was, with nothing in view.
        let paragraphs: [ChatEvent] = (1...40).map { .text(id: "long-\($0)", "Paragraph \($0). " + String(repeating: "Words that fill the line. ", count: 12)) }
        let (longChat, _, _) = chat("claude", permission: .ask, message: "Write a lot.", events: paragraphs + [.turnEnded(.endTurn, usage: nil)])
        let host = LauncherWindow.make(root: window, size: Self.chatViewSize)
        func column() -> NSScrollView? {
            (host.contentView.map { [$0] } ?? []).flatMap(\.descendants).compactMap { $0 as? NSScrollView }
                .filter { !($0.documentView is NSOutlineView) }.max { $0.frame.width * $0.frame.height < $1.frame.width * $1.frame.height }
        }
        func settle(_ seconds: Double) {
            let end = Date().addingTimeInterval(seconds)
            while Date() < end {
                host.contentView?.layoutSubtreeIfNeeded()
                host.displayIfNeeded()
                RunLoop.current.run(until: Date().addingTimeInterval(0.05))
            }
        }
        state.show(longChat)
        settle(0.6)
        let longColumn = column()
        terminals.restore([KeptChat(folder: folder, harness: "codex", model: large, session: restoredID, surface: .chat)])
        terminals.chatMode.history = reads
        terminals.chatMode.recorded = writtenDown
        if let restored = terminals.chats.last, let conversation = restored.conversation {
            state.show(restored)
            spin { conversation.loaded }
            settle(0.8)
            if let shown = column(), let document = shown.documentView, longColumn != nil {
                let visible = shown.documentVisibleRect, length = document.bounds.height
                let atEnd = document.isFlipped ? visible.maxY >= length - 2 : visible.minY <= 2
                check(shown !== longColumn && visible.intersects(document.bounds) && atEnd,
                      "A chat from last time shown in another's place has a column of its own, at its end: \(visible) of \(length) · " + suffix)
            } else {
                check(false, "The Chat view has its column · " + suffix)
            }
            host.contentViewController = nil
            host.close()
            terminals.close(longChat)
            RunLoop.current.run(until: Date().addingTimeInterval(0.3))
            check(conversation.turns.count == 7 && ChatPermissionMode.named(conversation.permission, harness: "codex").title == "Ask First",
                  "A Codex chat restored in the Chat view shows its turns and the mode it was in · " + suffix)
            try render(window, "ChatView-Restored-" + suffix, Self.chatViewSize)
            terminals.close(restored)
        } else {
            check(false, "A Codex chat restored in the Chat view comes back in it · " + suffix)
        }
        try? fm.removeItem(at: codexHome)

        // A Claude Code chat just moved from its terminal: the note over the composer has a ground of its own, and the
        // conversation's last lines are not under it.
        let (movedChat, moved, _) = chat("claude", permission: .ask, message: "Say hi, then tell me what the cart page does.", events: [
            .text(id: "said", "Hi! The cart page lists what you picked, works out the discount and the shipping, and shows the total."),
            .turnEnded(.endTurn, usage: ChatUsage(input: 400, cachedInput: 12_000, output: 60, context: 12 * 1024, window: 128 * 1024))])
        spin { moved.status == .idle && !moved.running || moved.transcript.openTurn == nil }
        moved.note(ChatSurface.prefill(movedChat.harness))
        state.show(movedChat)
        RunLoop.current.run(until: Date().addingTimeInterval(0.2))
        check(moved.notice != nil, "The note about the move shows until the next reply begins · " + suffix)
        try render(window, "ChatView-Moved-" + suffix, Self.chatViewSize)
        terminals.close(movedChat)

        // A local model reads a long agent prompt before its first word, as oMLX says it, and a finished turn on one
        // with its figures under it and the checks' notes in it.
        let (readingChat, reading, _) = chat("codex", permission: .ask, message: "Why does the cart drop the discount?", events: [])
        reading.meter.heard(EngineTurnActivity(reading: .init(done: 12_400, total: 31_000, cached: 18_600, speed: 1_450, left: 12)))
        reading.turnBegan = Date().addingTimeInterval(-21)
        state.show(readingChat)
        RunLoop.current.run(until: Date().addingTimeInterval(0.2))
        check(ChatTurnPhase.of(doing: ChatProgress.doing(reading.transcript.openTurn), engine: reading.meter.engine, waiting: 21).words
              == "Reading your message…",
              "While a local model reads its prompt, the line under the chat says how far · " + suffix)
        try render(window, "ChatView-LocalReading-" + suffix, Self.chatViewSize)
        terminals.close(readingChat)

        let read: [ChatEvent] = (1 ... 3).flatMap { index -> [ChatEvent] in
            [.toolStarted(id: "read-\(index)", name: "commandExecution", kind: .execute, title: "sed -n 1,80p src/lib/cart.ts"),
             .toolInput(id: "read-\(index)", #"{"command":"/bin/zsh -lc 'sed -n 1,80p src/lib/cart.ts'"}"#),
             .toolFinished(id: "read-\(index)", output: "export function total(items: Item[], code?: string) {", failed: false)]
        }
        let (localChat, local, _) = chat("codex", permission: .auto, message: "Fix the discount, then run the tests.", events: read + [
            .text(id: "said-local", "<tool_call>\n{\"name\": \"edit\", \"arguments\": {\"path\": \"src/lib/cart.ts\"}}\n</tool_call>"),
            .turnEnded(.endTurn, usage: ChatUsage(input: 2_480, cachedInput: 28_520, output: 1_204, context: 31 * 1024, window: 64 * 1024))])
        spin { local.status == .idle && local.transcript.openTurn == nil }
        if let last = local.turns.last?.id {
            local.meter.figures[last] = ChatTurnFigures(firstToken: 21.4, prefill: 1_450, generation: 38, output: 1_204, cached: 0.92)
        }
        state.show(localChat)
        RunLoop.current.run(until: Date().addingTimeInterval(0.2))
        let noted = local.turns.last?.items.compactMap { item -> String? in if case .notice = item.content { item.id } else { nil } } ?? []
        check(noted == ["shellstar-check-tool-as-text-" + (local.turns.last?.id ?? "")],
              "A local model that writes its edit as text gets a quiet note · " + suffix)
        try render(window, "ChatView-LocalChecks-" + suffix, Self.chatViewSize)
        terminals.close(localChat)

        // Qwen Code over the Agent Client Protocol, as its engine says a turn: timed by the same meter, its tokens Qwen
        // Code's own count of them.
        let thought = "The code is applied before the shipping, so an order just over 50 € never counts it."
        let answer = "The cart applies the code before it adds the shipping, so a code for orders over 50 € leaves the shipping out. "
            + "`total()` in src/lib/cart.ts should add the shipping first."
        let (qwenChat, qwen, _) = chat("qwen", permission: .ask, message: "Why does the cart drop the discount?", events: [
            .thinkingDelta(id: "qwen-thought-1", thought), .thinking(id: "qwen-thought-1", text: thought, summary: nil),
            .usage(ChatUsage(input: 1_810, cachedInput: 4_200, output: 96, context: 6_106)),
            .textDelta(id: "qwen-text-2", answer), .text(id: "qwen-text-2", answer),
            .usage(ChatUsage(input: 1_840, cachedInput: 4_200, output: 312, context: 6_352)),
            .turnEnded(.endTurn, usage: ChatUsage(input: 1_840, cachedInput: 4_200, output: 312, context: 6_352, window: 32 * 1024))])
        spin { qwen.status == .idle && qwen.transcript.openTurn == nil }
        let qwenFigures = qwen.turns.last.flatMap { qwen.meter.figures[$0.id] }
        check(qwenFigures?.output == 312 && qwenFigures?.detail.contains("rote 312 tokens") == true
              && qwenFigures?.detail.hasSuffix("70% of the prompt from the cache") == true,
              "A Qwen Code turn in the Chat view has its figures under it, from Qwen Code's own counts · " + suffix)
        state.show(qwenChat)
        RunLoop.current.run(until: Date().addingTimeInterval(0.2))
        try render(window, "ChatView-LocalAcp-" + suffix, Self.chatViewSize)
        terminals.close(qwenChat)

        // Copilot CLI with no GitHub sign-in: its start fails with the protocol's auth_required, and the card says to sign
        // in in its terminal, with the message back in the composer.
        let signInEngine = FakeChatEngine(harness: "copilot")
        let signInChat = OpenChat.still(folder: folder, model: large, tool: "copilot", mode: .new, phase: .running, title: "New chat")
        terminals.add(signInChat)
        let signIn = ChatSessionController(harness: "copilot", folder: folder, model: large, permission: .ask) { _ in signInEngine }
        signInChat.enterChat(signIn, resting: false)
        signIn.load(nil)
        signIn.begin()
        spin { signIn.phase == .running }
        Task { await signInEngine.say(.ended(error: "Authentication required")) }
        spin { if case .ended = signIn.phase { true } else { false } }
        signIn.draft = "Why does the cart drop the discount?"
        state.show(signInChat)
        RunLoop.current.run(until: Date().addingTimeInterval(0.2))
        check(ChatBlock.ending([], phase: signIn.phase).last?.block == .problem(turn: ChatProblem.program, .signIn("Authentication required")),
              "A harness that is not signed in has the sign-in card, with Open in Terminal and Try Again · " + suffix)
        try render(window, "ChatView-SignIn-" + suffix, Self.chatViewSize)
        terminals.close(signInChat)

        // A model with 8K of context for Codex, which needs about 16K to start: said over the composer before the first
        // message, and the chat starts all the same.
        let listed = state.catalog
        state.catalog.models.append(Model(id: "Qwen3-4B-8K", alias: "", loaded: true, loading: false, favorite: false, limit: 8192,
                                          reason: "", blocked: false, estimated: false))
        let smallChat = OpenChat.still(folder: folder, model: "Qwen3-4B-8K", tool: "codex", mode: .new, phase: .running, title: "New chat",
                                       engine: state.engine)
        terminals.add(smallChat)
        let smallEngine = FakeChatEngine(harness: "codex")
        let small = ChatSessionController(harness: "codex", folder: folder, model: "Qwen3-4B-8K", permission: .ask) { _ in smallEngine }
        smallChat.enterChat(small, resting: false)
        small.load(nil)
        state.show(smallChat)
        RunLoop.current.run(until: Date().addingTimeInterval(0.2))
        check(state.contextShortfall(of: smallChat)?.text.hasPrefix("Qwen3-4B-8K holds 8K; Codex needs about 16K. Choose another model") == true
              && small.turns.isEmpty, "A chat whose model has less context than Codex needs to start says so over the composer · " + suffix)
        try render(window, "ChatView-SmallContext-" + suffix, Self.chatViewSize)
        terminals.close(smallChat)
        state.catalog = listed
        state.recent = [:]
        state.select(state.projects[0])
        try renderChatConversation(state, suffix, render: render)
    }
}
