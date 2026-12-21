import Foundation
import AppKit
import SwiftUI

// The conversation column's own workings: copying, plans, the to-do list over the composer, writing an earlier message
// again, and find.

extension Tests {
    static func chatConversation() async throws {
        chatConversationForget()
        chatConversationBlocks()
        chatConversationCopy()
        chatConversationFind()
        chatConversationProse()
        chatConversationPlanWords()
        chatConversationCodexRevert()
        chatConversationHistory()
        try await chatConversationEdit()
        try await chatConversationEditCodex()
        try await chatConversationPlans()
    }

    private static func waitFor(_ limit: Duration = .seconds(5), _ done: () async -> Bool) async -> Bool {
        let clock = ContinuousClock(), end = clock.now + limit
        while await !done() {
            if clock.now >= end { return false }
            try? await Task.sleep(for: .milliseconds(5))
        }
        return true
    }

    private static func threeTurns(harness: String = "claude") -> ChatTranscript {
        var chat = ChatTranscript(session: ChatSession(id: "s", harness: harness, folder: "/Users/person/project", model: large, permission: .ask))
        for number in 1 ... 3 {
            chat.apply(.turnStarted(id: "t\(number)"))
            chat.apply(.user(id: "u\(number)", ChatUserMessage(text: "Message \(number)")))
            chat.apply(.text(id: "a\(number)", "Reply \(number)"))
            chat.apply(.turnEnded(.endTurn, usage: nil))
        }
        return chat
    }

    static func chatConversationForget() {
        var chat = threeTurns()
        chat.forget(from: "u2")
        check(chat.turns.map(\.id) == ["t1"] && chat.item("u2") == nil && chat.item("a3") == nil && chat.item("a1") != nil,
              "Going back to before a message forgets it, its turn and every turn after")
        chat.apply(.turnStarted(id: "t4"))
        chat.apply(.user(id: "u4", ChatUserMessage(text: "Again")))
        check(chat.turns.map(\.id) == ["t1", "t4"] && chat.item("u4") != nil, "The conversation goes on after it")

        var within = threeTurns()
        within.apply(.turnStarted(id: "t4"))
        within.apply(.user(id: "u4", ChatUserMessage(text: "First")))
        within.apply(.text(id: "a4", "Working"))
        within.apply(.user(id: "u5", ChatUserMessage(text: "Steered")))
        within.apply(.text(id: "a5", "Done"))
        within.apply(.turnEnded(.endTurn, usage: nil))
        within.forget(from: "u5")
        check(within.turns.last?.items.map(\.id) == ["u4", "a4"], "A message inside a turn keeps what came before it in the turn")
        within.forget(from: nil)
        check(within.turns.isEmpty, "Forgetting from nothing forgets all")
    }

    static func chatConversationBlocks() {
        var chat = threeTurns()
        chat.apply(.turnStarted(id: "t4"))
        chat.apply(.user(id: "u4", ChatUserMessage(text: "Plan it")))
        chat.apply(.toolStarted(id: "plan-call", name: "ExitPlanMode", kind: .other, title: "Plan"))
        chat.apply(.toolInput(id: "plan-call", #"{"plan":"1. Test"}"#))
        var approval = ChatApproval(tool: "plan-call", kind: .other, summary: "Start on the plan", options: [.session, .once, .deny])
        approval.plan = "1. Test"
        chat.apply(.approval(id: "ask", approval))
        let blocks = ChatBlock.of(chat.turns)
        check(blocks.filter { if case .footer = $0 { true } else { false } }.map(\.id) == ["footer:t1", "footer:t2", "footer:t3"],
              "Each finished reply ends with its actions, and the turn that runs has none yet")
        check(blocks.contains { if case .approval(_, let found) = $0 { found.plan == "1. Test" } else { false } }
              && !blocks.contains { if case .tools(let items) = $0 { items.contains { $0.id == "plan-call" } } else { false } },
              "A plan's call is shown by its card alone")
        var records = ChatTranscript(session: ChatSession(id: "s", harness: "claude", folder: "/p", model: large, permission: .ask))
        records.apply(.turnStarted(id: "r1"))
        records.apply(.toolStarted(id: "old-plan", name: "ExitPlanMode", kind: .other, title: "Plan"))
        records.apply(.toolInput(id: "old-plan", ##"{"plan":"# Ship it"}"##))
        records.apply(.toolFinished(id: "old-plan", output: "Accepted", failed: false))
        records.apply(.turnEnded(.endTurn, usage: nil))
        let kept = ChatBlock.of(records.turns)
        check(kept.contains { if case .proposal(_, let plan, let call) = $0 { plan == "# Ship it" && call.status == .done } else { false } },
              "A plan from the records is a line that opens to the plan")
        let placed = ChatBlock.placed(chat.turns)
        check(placed.first { $0.id == "footer:t2" }?.turn == "t2" && placed.first { $0.id == "u3" }?.turn == "t3",
              "Each block knows its turn, for the reply's actions under the pointer")
    }

    static func chatConversationCopy() {
        var chat = threeTurns()
        chat.apply(.turnStarted(id: "t4"))
        chat.apply(.user(id: "u4", ChatUserMessage(text: "Two lines\nhere")))
        chat.apply(.text(id: "a4a", "First part."))
        chat.apply(.toolStarted(id: "c", name: "Bash", kind: .execute, title: "ls"))
        chat.apply(.text(id: "a4b", "Second **part**."))
        chat.apply(.turnEnded(.endTurn, usage: nil))
        check(ChatCopy.reply(chat.turns[3]) == "First part.\n\nSecond **part**.", "Copy Reply takes all the reply said, in Markdown, without its tools")
        let whole = ChatCopy.conversation(Array(chat.turns.suffix(2)))
        check(whole == "**You:**\n\n> Message 3\n\nReply 3\n\n**You:**\n\n> Two lines\n> here\n\nFirst part.\n\nSecond **part**.",
              "Copy Conversation writes the person's messages as quotes and the replies as they came")
    }

    static func chatConversationFind() {
        check(ChatFinding.ranges(of: "cafe", in: "Café, CAFE and cafeteria").count == 3, "Find ignores case and accents")
        check(ChatFinding.ranges(of: "aa", in: "aaaa").count == 2, "Matches do not overlap")
        let blocks: [ChatBlock] = [
            .user(ChatItem(id: "u", content: .user(ChatUserMessage(text: "Fix the total"))), ChatUserMessage(text: "Fix the total")),
            .text(ChatItem(id: "m", content: .assistant(ChatText(text: "The total:\n\n```\ntotal = 2\n```\n\n- total again", streaming: false))), ChatText(text: "The total:\n\n```\ntotal = 2\n```\n\n- total again", streaming: false)),
            .notice(ChatItem(id: "n", content: .notice(ChatNote(level: .info, text: "total"))), ChatNote(level: .info, text: "total")),
        ]
        let matches = ChatFinding.matches(blocks, "total")
        check(matches == [ChatFindMatch(block: "u", index: 0), ChatFindMatch(block: "m", index: 0), ChatFindMatch(block: "m", index: 1), ChatFindMatch(block: "m", index: 2)],
              "Find looks through the person's messages and the replies with their code, not through notes")
        let marked = ChatFinding.marked("a total and a total", ChatFindMark(query: "total", current: 1))
        let grounds = marked.runs.compactMap(\.backgroundColor).count
        check(grounds == 2, "Each match has a ground, the chosen one its own")
        var find = ChatFind()
        find.query = "x"
        check(find.looking == nil, "A closed bar marks nothing")
        find.open()
        check(find.looking == "x" && find.asked == 1, "Opening the bar marks what it looks for, and asks for the field")
    }

    static func chatConversationProse() {
        let segments = ChatMarkdown.segments("# Title\n\nA paragraph.\n\n- one\n- two\n\n```\ncode\n```\n\n1. first\n\n---\n\n> quoted")
        let kinds = segments.map { segment -> String in
            switch segment {
            case .prose(let blocks): "prose \(blocks.count)"
            case .code: "code"
            case .table: "table"
            case .rule: "rule"
            }
        }
        check(kinds == ["prose 4", "code", "prose 1", "rule", "prose 1"], "Running text is one part between code, tables and rules")
        if case .prose(let blocks) = segments[0] {
            let text = ChatProse.attributed(blocks, style: ChatProse.Style()).string
            check(text == "Title\nA paragraph.\n•\tone\n•\ttwo", "Running text is one text, lists with their marks, for a selection across it")
        }
        if case .prose(let blocks) = segments[2] {
            check(ChatProse.attributed(blocks, style: ChatProse.Style(), caret: true).string == "1.\tfirst\u{2060}▏", "Numbers keep their own, and words that still come a caret")
        }
        let styled = ChatProse.inline("Use `npm test` **now**", font: .systemFont(ofSize: 13), colour: .labelColor)
        let code = styled.attribute(.font, at: 5, effectiveRange: nil) as? NSFont
        let bold = styled.attribute(.font, at: styled.length - 1, effectiveRange: nil) as? NSFont
        check(code?.isFixedPitch == true && bold?.fontDescriptor.symbolicTraits.contains(.bold) == true,
              "Inline code is monospaced and bold words bold")
        let found = ChatProse.attributed([.paragraph("Total and total")], style: ChatProse.Style(), mark: ChatFindMark(query: "total", current: 2), first: 1)
        check(found.attribute(.foregroundColor, at: 10, effectiveRange: nil) as? NSColor == .black
              && found.attribute(.foregroundColor, at: 0, effectiveRange: nil) as? NSColor != .black,
              "The chosen match is counted on from the matches before the text")
    }

    static func chatConversationPlanWords() {
        let approval = ChatApproval(tool: nil, kind: .other, summary: "Plan", options: [.session, .once, .deny])
        check(ChatApprovalWords.planning(approval) == [.deny, .once, .session]
              && ChatApprovalWords.planning(approval).map(ChatApprovalWords.plan) == ["Keep Planning", "Ask Before Edits", "Accept Edits"],
              "A plan's card offers Keep Planning, Ask Before Edits and Accept Edits")
        var kept = approval
        kept.resolution = .chosen(.deny)
        check(ChatApprovalWords.planned(kept, feedback: " Add docs ") == "Kept planning: Add docs"
              && ChatApprovalWords.planned(kept) == "Kept planning", "A plan planned on says what the person asked for")
        var started = approval
        started.resolution = .chosen(.session)
        check(ChatApprovalWords.planned(started) == "Started on the plan, accepting edits", "A plan started on says how")
        check(ChatTimes.length(41) == "41 s" && ChatTimes.length(125) == "2 min 5 s" && ChatTimes.length(3_720) == "1 h 2 min",
              "How long a turn took, in a few words")
    }

    static func chatConversationCodexRevert() {
        let request = CodexAppServer.ClientRequest.threadRevert(.init(threadId: "th", beforeTurnId: "t2"))
        let params = (try? JSONEncoder().encode(request.params)).flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: String] }
        check(request.method == "thread/revert" && params == ["threadId": "th", "beforeTurnId": "t2"],
              "Codex goes back with thread/revert, before a turn")
        if case .threadRevert = CodexAppServer.Reply(.threadRevert, result: .object([:])) {} else { check(false, "Its response is read") }
    }

    /// Claude Code's records of a conversation that went back keep the messages that went: the chat reads its chain.
    static func chatConversationHistory() {
        func record(_ type: String, _ id: String, _ parent: String?, _ text: String = "") -> Substring {
            Substring(#"{"type":"\#(type)","uuid":"\#(id)","parentUuid":\#(parent.map { "\"\($0)\"" } ?? "null"),"message":{"content":"\#(text)"}}"#)
        }
        let straight = [record("user", "u1", nil, "One"), record("assistant", "a1", "u1"), #"{"type":"file-history-snapshot"}"#,
                        record("user", "u2", "a1", "Two"), record("assistant", "a2", "u2")]
        check(ClaudeHistory.current(straight) == straight, "A conversation that never went back is read as it was written")
        let rewound = straight + [#"{"type":"last-prompt","leafUuid":"a1","rewound":true,"cutUuid":"u2"}"#]
        check(ClaudeHistory.current(rewound).count == 4 && !ClaudeHistory.current(rewound).contains { $0.contains("u2") && $0.contains("Two") },
              "A conversation that went back and has nothing after is read up to where it went back to")
        let again = rewound + [record("user", "u3", "a1", "Three"), record("assistant", "a3", "u3")]
        let read = ClaudeHistory.current(again)
        check(read.compactMap { ClaudeStreamJSON.parse($0)?["uuid"]?.string } == ["u1", "a1", "u3", "a3"],
              "The messages after it follow the earlier one, and what went is left out")
        let compacted = [record("user", "u1", nil, "One"), record("assistant", "a1", "u1"),
                         #"{"type":"system","subtype":"compact_boundary","uuid":"c1","parentUuid":null,"logicalParentUuid":"a1"}"#,
                         record("user", "u2", "c1", "Two"), record("assistant", "a2", "u2")]
        check(ClaudeHistory.current(compacted) == compacted, "A compaction does not cut the conversation")
    }

    /// Writing an earlier message again, on an engine that goes back and puts files back as Claude Code does.
    static func chatConversationEdit() async throws {
        let engine = FakeChatEngine()
        let conversation = ChatSessionController(harness: "claude", folder: "/Users/person/project", model: large, session: nil) { _ in engine }
        check(conversation.rewinding == [.conversation, .files], "Claude Code can go back before it has started")
        for text in ["First", "Second"] {
            conversation.draft = text
            try await conversation.submit()
            _ = await waitFor { conversation.status == .working }
            await engine.say(.text(id: "reply-" + text, "Done: " + text), .turnEnded(.endTurn, usage: nil))
            _ = await waitFor { conversation.status == .idle }
        }
        let ids = conversation.messages.map(\.item.id)
        check(ids == ["user-1", "user-2"] && conversation.seen["user-1"] != nil && conversation.took["turn-1"] != nil,
              "The person's messages are known in order, with when they came and how long their turns took")
        conversation.draft = "kept words"
        conversation.edit("user-1")
        check(conversation.draft == "First" && conversation.editing?.messages == 2 && conversation.editing?.turns == 2
              && conversation.editing?.consequence == "Sending goes back to before this message: it and 1 later message go, with the replies.",
              "Edit puts the message in the composer, and says what sending it takes back")
        let previewed = await waitFor { conversation.editing?.preview != nil }
        let askedPreview = await engine.asked.contains("preview user-1")
        check(previewed && conversation.editing?.restores == true && askedPreview,
              "The harness is asked what putting the files back would do")
        conversation.cancelEdit()
        check(conversation.editing == nil && conversation.draft == "kept words" && conversation.turns.count == 2,
              "Cancel gives the composer back what it held, and the conversation stays")
        conversation.edit("user-2")
        _ = await waitFor { conversation.editing?.preview != nil }
        conversation.editing?.files = true
        conversation.draft = "Second, better"
        try await conversation.submit()
        let resent = await waitFor { await engine.asked.last == "send Second, better" }
        let rewound = await engine.asked.contains("rewind user-2 turn-2 files")
        check(resent && rewound,
              "Sending goes back to before the message, with the files as chosen, and sends the new words")
        check(await waitFor { conversation.turns.count == 2 } && conversation.messages.map(\.item.id) == ["user-1", "user-3"]
              && conversation.editing == nil && conversation.draft.isEmpty,
              "The message and what came after it are gone, and the new one takes their place")
        check(!conversation.editable("user-3"), "A message cannot be written again while its turn runs")
        await engine.say(.turnEnded(.endTurn, usage: nil))
        check(await waitFor { conversation.editable("user-3") }, "Once the turn is over it can")
        await conversation.end()

        let plain = FakeChatEngine(harness: "pi")
        let other = ChatSessionController(harness: "pi", folder: "/p", model: large, session: nil) { _ in plain }
        other.draft = "Hello"
        try await other.submit()
        _ = await waitFor { other.status == .working }
        await plain.say(.turnEnded(.endTurn, usage: nil))
        _ = await waitFor { other.status == .idle }
        check(other.rewinding.isEmpty && !other.editable("user-1"), "A harness that cannot go back offers no Edit")
        await other.end()
    }

    /// Codex goes back by whole turns: only a message that begins its turn can be written again.
    static func chatConversationEditCodex() async throws {
        let engine = FakeChatEngine(harness: "codex")
        let conversation = ChatSessionController(harness: "codex", folder: "/p", model: large, session: nil) { _ in engine }
        conversation.draft = "Begin"
        try await conversation.submit()
        _ = await waitFor { conversation.status == .working }
        await engine.say(.user(id: "steer", ChatUserMessage(text: "And this")), .turnEnded(.endTurn, usage: nil))
        _ = await waitFor { conversation.status == .idle }
        check(conversation.editable("user-1") && !conversation.editable("steer"), "A message sent into a turn that ran cannot be written again in Codex")
        await conversation.end()
    }

    /// A plan's card answers through the engine, with what the person wrote when they keep planning; the to-do list
    /// over the composer is the newest plan while it matters.
    static func chatConversationPlans() async throws {
        let engine = FakeChatEngine()
        let conversation = ChatSessionController(harness: "claude", folder: "/p", model: large, session: nil) { _ in engine }
        conversation.draft = "Plan the cart"
        try await conversation.submit()
        _ = await waitFor { conversation.status == .working }
        var approval = ChatApproval(tool: nil, kind: .other, summary: "Start on the plan", options: [.session, .once, .deny])
        approval.plan = "1. Total\n2. Tests"
        await engine.say(.approval(id: "plan", approval))
        _ = await waitFor { conversation.pendingApproval != nil }
        try await conversation.decide("plan", .deny, feedback: "  Add docs ")
        check(await waitFor { await engine.asked.last == "respond plan deny: Add docs" } && conversation.feedback["plan"] == "Add docs",
              "Keep Planning sends what the person wrote, and the card keeps it")
        let todos = [ChatTodo(text: "Total", status: .done), ChatTodo(text: "Tests", status: .active)]
        await engine.say(.plan(id: "todo", todos))
        check(await waitFor { conversation.pinnedPlan?.id == "todo" }, "The newest plan of steps is over the composer while the turn runs")
        await engine.say(.turnEnded(.endTurn, usage: nil))
        _ = await waitFor { conversation.status == .idle }
        check(conversation.pinnedPlan?.id == "todo", "and while steps are left")
        await engine.say(.plan(id: "todo", todos.map { ChatTodo(text: $0.text, status: .done) }))
        check(await waitFor { conversation.pinnedPlan == nil }, "A plan that is done and whose turn is over goes back into the column")
        await conversation.end()
    }
}

extension Tests {
    static let cartPlan = """
    # Fix the cart total with discount codes

    The total takes the discount off **after** the shipping, so WELCOME20 also takes 20% off the delivery.

    ## Steps

    1. Take the discount off the items' sum in `total()`, before the shipping.
    2. Round each line to the cent, as the receipt does.
    3. Add tests for WELCOME20 with and without free shipping.
    4. Run the cart tests, then check the cart page in the browser.

    ## Files

    - `src/lib/cart.ts`
    - `src/lib/cart.test.ts`
    """
    static let cartTodos = [
        ChatTodo(text: "Read how the total is worked out", status: .done),
        ChatTodo(text: "Take the discount off before the shipping", status: .done),
        ChatTodo(text: "Round each line to the cent", status: .active),
        ChatTodo(text: "Add tests for WELCOME20", status: .pending),
        ChatTodo(text: "Run the cart tests", status: .pending),
        ChatTodo(text: "Check the cart page in the browser", status: .pending),
        ChatTodo(text: "Write a line for the changelog", status: .pending),
    ]

    /// The conversation's own parts, in pictures: a plan to start on, the to-do list over the composer with find open,
    /// and an earlier message written again.
    static func renderChatConversation(_ state: PickerState, _ suffix: String, render: (AnyView, String, CGSize) throws -> Void) throws {
        let folder = state.projects.first { $0.path.hasSuffix("/coffee-store") }?.path ?? state.projects[0].path
        let terminals = state.terminals
        terminals.effects = ChatEffects(active: { true }, bounce: {}, badge: { _ in }, bell: { _ in })
        state.recent = [large: Speed(generation: 47, prompt: 1180)]
        let window = AnyView(PickerView(state: state).environment(\.terminalStandIn, AnyView(TerminalPlaceholder()))
            .environment(\.appearsActive, true))
        func spin(_ done: () -> Bool) {
            let end = Date().addingTimeInterval(5)
            while !done(), Date() < end { RunLoop.current.run(until: Date().addingTimeInterval(0.01)) }
        }
        func chat(_ harness: String, permission: ChatPermission, turns: [(String, [ChatEvent])]) -> (OpenChat, ChatSessionController, FakeChatEngine) {
            let engine = FakeChatEngine(harness: harness)
            let chat = OpenChat.still(folder: folder, model: large, tool: harness, mode: .resume, phase: .running, title: turns[0].0)
            chat.note(session: "7d1c2b3a-4f5e-4a6b-8c7d-9e0f1a2b3c4d")
            terminals.add(chat)
            let conversation = ChatSessionController(harness: harness, folder: folder, model: large, permission: permission,
                                                     session: chat.session) { _ in engine }
            chat.enterChat(conversation, resting: false)
            conversation.load(nil)
            for (message, events) in turns {
                spin { conversation.transcript.openTurn == nil }
                Task { try? await conversation.send(message) }
                spin { conversation.status == .working }
                Task { for event in events { await engine.say(event) } }
                spin { conversation.items.count >= 2 }
                RunLoop.current.run(until: Date().addingTimeInterval(0.15))
            }
            return (chat, conversation, engine)
        }
        let ended = ChatEvent.turnEnded(.endTurn, usage: ChatUsage(input: 900, cachedInput: 30_000, output: 400, context: 31 * 1024, window: 128 * 1024))

        // Claude Code has a plan, in plan mode, and asks to start on it.
        var approval = ChatApproval(tool: "plan-1", kind: .other, summary: "Start on the plan", options: [.session, .once, .deny])
        approval.plan = Self.cartPlan
        let (planning, plan, _) = chat("claude", permission: .plan, turns: [("Plan how to fix the cart total with discount codes.", [
            .text(id: "plan-text", "I read the cart code and its tests. Here is what I would change."),
            .toolStarted(id: "plan-1", name: "ExitPlanMode", kind: .other, title: "Plan"),
            .toolInput(id: "plan-1", #"{"plan":"…"}"#),
            .usage(ChatUsage(input: 800, cachedInput: 26_000, output: 300, context: 27 * 1024, window: 128 * 1024)),
            .approval(id: "plan-ask", approval)])])
        spin { plan.pendingApproval != nil }
        plan.turnBegan = Date().addingTimeInterval(-63)
        state.show(planning)
        RunLoop.current.run(until: Date().addingTimeInterval(0.2))
        check(planning.surface == .chat && plan.pendingApproval?.approval.plan != nil, "A plan waits on its card · " + suffix)
        try render(window, "ChatView-Plan-" + suffix, Self.chatViewSize)
        terminals.close(planning)

        // Work on the plan: the list over the composer, code with its Copy, a finished reply's actions, and find.
        let todos = Self.cartTodos
        let (working, work, _) = chat("claude", permission: .acceptEdits, turns: [
            ("Where is the cart total worked out?", [
                .text(id: "where", "In `src/lib/cart.ts`. The total is the items' sum less the discount:\n\n```ts\nexport function total(items: Item[], code?: string) {\n  const sum = items.reduce((all, item) => all + item.price * item.count, 0)\n  return sum - discount(sum, code)\n}\n```\n\nThe discount comes from `codes.ts`, which knows **WELCOME20**."),
                ended]),
            ("Fix the total, then run the cart tests.", [
                .plan(id: "todo-1", todos),
                .text(id: "doing", "Working through the plan: the discount is taken off before the shipping now."),
                .toolStarted(id: "edit-1", name: "Edit", kind: .edit, title: "src/lib/cart.ts"),
                .toolFinished(id: "edit-1", output: "", failed: false)]),
        ])
        spin { work.pinnedPlan != nil }
        work.turnBegan = Date().addingTimeInterval(-28)
        work.find.query = "total"
        work.find.open()
        work.find.current = 2
        state.show(working)
        RunLoop.current.run(until: Date().addingTimeInterval(0.3))
        check(work.pinnedPlan?.todos.count == todos.count, "The plan of steps is over the composer while the turn runs · " + suffix)
        try render(window, "ChatView-Todos-" + suffix, Self.chatViewSize)
        terminals.close(working)

        // An earlier message written again: what sending it takes back, and the files to put back.
        let (editing, edit, _) = chat("claude", permission: .acceptEdits, turns: [
            ("Add a WELCOME20 code that takes 20% off.", [.text(id: "e1", "Added it to `codes.ts`, with a test."), ended]),
            ("Show the discount as its own line in the cart.", [.text(id: "e2", "The cart shows **Discount −€3.15** above the total now."), ended]),
        ])
        spin { edit.status == .idle }
        edit.edit(edit.messages[0].item.id)
        spin { edit.editing?.preview != nil }
        edit.editing?.files = true
        edit.draft = "Add a WELCOME20 code that takes 20% off, but not on gift cards."
        state.show(editing)
        RunLoop.current.run(until: Date().addingTimeInterval(0.3))
        check(edit.editing?.restores == true, "Editing an earlier message offers to put the files back · " + suffix)
        try render(window, "ChatView-Edit-" + suffix, Self.chatViewSize)
        terminals.close(editing)
        state.recent = [:]
        state.select(state.projects[0])
    }
}
