import SwiftUI
import AppKit

// Pictures of a conversation as one reads it, for the design round: a long answer with every kind of Markdown, and a
// chat that asked before its commands, folded and with a card that waits.
extension Tests {
    static let readingAnswer = """
        ## How a discount reaches the total

        A code goes through three places before it changes what the customer pays. `applyCode()` in `src/lib/codes.ts` looks the code up and works out the amount, `cartTotal()` takes it off, and the checkout page shows it as a line of its own. The amount is always worked out **before** the shipping is added, so a code never makes the delivery cheaper.

        ### What happens, in order

        1. The cart page sends the code with the cart, exactly as the customer typed it. Spaces around it are dropped, and the case doesn't matter.
        2. `applyCode()` finds it in the table below. A code that has run out is treated like one that doesn't exist.
        3. The result is rounded to cents once, at the end, so that the lines on the receipt add up to the total.

        | Code | Takes off | Until | Used |
        |------|-----------|-------|------|
        | WELCOME20 | 20% of the items | no end date | 1,204 |
        | SPRING10 | €10.00 over €50.00 | 31 May | 86 |
        | FREESHIP | the shipping | 31 December | 412 |

        Two things to watch out for:

        - `cartTotal()` is called on the server and in the browser, and both must round the same way.
          - The server uses `Math.round(total * 100) / 100`.
          - The browser formats with `Intl.NumberFormat`, which rounds by itself.
        - Gift cards are products here, so a code takes its share off them too. If you don't want that, leave them out in [codes.ts](https://example.com/codes.ts).

        ```ts
        export function cartTotal(cart: Cart): number {
          const discount = applyCode(cart.subtotal, cart.code);
          return round(cart.subtotal - discount + shipping(cart));
        }
        ```

        ### What I would change

        Keep the rounding in one function and call it from both sides. Then a cent can't go missing between the cart and the receipt, and the test for it needs only one place.

        > The receipt has to add up to the total, to the cent. Finance checks this every month.

        Do you want me to make that change?
        """

    /// The type of the reading column: what is said a size larger than the system's text, in lines of 1.45 its size, and an
    /// answer of words alone no more than a tenth taller for it; the grounds of code and the bars of quotes drawn by the
    /// text's own layout; and every size along with the terminal's.
    @MainActor static func chatReadingType() {
        // The same words as they were set before, at the system's 13 points.
        let words = [
            "A code goes through three places before it changes what the customer pays. The first looks the code up and works out the amount, the second takes it off, and the checkout page shows it as a line of its own. The amount is always worked out before the shipping is added, so a code never makes the delivery cheaper.",
            "Keep the rounding in one function and call it from both sides. Then a cent can't go missing between the cart and the receipt, and the test for it needs only one place.",
            "Gift cards are products here, so a code takes its share off them too. If you don't want that, leave them out.",
            "The cart page sends the code with the cart, exactly as the customer typed it. Spaces around it are dropped, and the case doesn't matter. A code that has run out is treated like one that doesn't exist, so the customer sees the same words for both.",
            "Do you want me to make that change?"]
        func height(_ text: NSAttributedString, _ width: CGFloat) -> CGFloat {
            let storage = NSTextStorage(attributedString: text), layout = NSLayoutManager()
            storage.addLayoutManager(layout)
            let container = NSTextContainer(size: NSSize(width: width, height: 100_000))
            container.lineFragmentPadding = 0
            layout.addTextContainer(container)
            layout.ensureLayout(for: container)
            return layout.usedRect(for: container).height
        }
        let old = NSMutableParagraphStyle()
        old.lineSpacing = 2.5
        old.paragraphSpacing = 9
        let was = NSAttributedString(string: words.joined(separator: "\n"), attributes: [.font: NSFont.systemFont(ofSize: 13), .paragraphStyle: old])
        let now = ChatProse.attributed(words.map { .paragraph($0) }, style: ChatProse.Style())
        // Over many widths: at one of them a word more or less in a line decides.
        let widths = stride(from: CGFloat(600), through: 760, by: 4)
        let grown = widths.reduce(0) { $0 + height(now, $1) } / widths.reduce(0) { $0 + height(was, $1) }
        check(grown > 1 && grown <= 1.105, "An answer of words alone is a tenth taller than it was at most: \(grown)")
        let line = ChatProse.line(.systemFont(ofSize: 14))
        check(line.height + line.spacing == 20, "A line of 14 points is 20 high: \(line)")

        let prose = ChatProse.attributed([.paragraph("Use `npm test` now"), .quote("One"), .quote("Two"), .paragraph("Then"), .quote("Three")], style: ChatProse.Style())
        func value(_ key: NSAttributedString.Key, _ word: String) -> Int? {
            prose.attribute(key, at: (prose.string as NSString).range(of: word).location, effectiveRange: nil) as? Int
        }
        check(prose.string == "Use npm test now\nOne\nTwo\nThen\nThree" && value(.chatCode, "npm") != nil && value(.chatCode, "Use") == nil,
              "Inline code is marked for its ground, and its words are not changed")
        check(value(.chatQuote, "One") != nil && value(.chatQuote, "One") == value(.chatQuote, "Two") && value(.chatQuote, "Then") == nil
              && value(.chatQuote, "Three") != value(.chatQuote, "One"), "Quotes one after another share their bar")

        // Everything grows with the terminal's text.
        let larger = ChatType.beside(terminal: TerminalFont.standard + 3)
        check(ChatType.beside(terminal: TerminalFont.standard) == .standard && larger.words == 17 && larger.step == 15 && larger.meta == 14,
              "13 points in the terminal's setting are 14 here, and every size goes along")
        func tall(_ type: ChatType, _ view: some View) -> CGFloat {
            NSHostingController(rootView: view.environment(\.chatType, type)).sizeThatFits(in: CGSize(width: 400, height: 9_000)).height
        }
        let code = "One\n\n```swift\nlet a = 1\nlet b = 2\n```\n\n| A | B |\n|---|---|\n| 1 | 2 |"
        check(tall(larger, ChatMarkdownView(text: "Words alone")) > tall(.standard, ChatMarkdownView(text: "Words alone"))
              && tall(larger, ChatMarkdownView(text: code)) > tall(.standard, ChatMarkdownView(text: code)) + 9, "Words, code and tables grow")
        var ink = ChatSyntax.Ink()
        _ = ink.take("let a = 1\nlet b = 2", language: "swift")
        let (place, again) = ink.take("let a = 1\nlet b = 2", language: "swift", size: 15)
        check(place == 0 && (again.attribute(.font, at: 0, effectiveRange: nil) as? NSFont)?.pointSize == 15, "Code at another size is made again from its start")
    }

    /// The steps of the work, a line each, and the room over what stands apart from them.
    @MainActor static func chatReadingSteps() {
        var chat = readingTranscript()
        chat.call("a", .read, "/p/a.ts")
        chat.apply(.thinking(id: "think", text: "Hm.", summary: nil))
        chat.call("b", .execute, "npm test", failed: true)
        chat.apply(.text(id: "say", "And now:"))
        chat.call("c", .execute, "npm test")
        chat.apply(.text(id: "done", "Fixed."))
        chat.apply(.turnEnded(.endTurn, usage: nil))
        chat.apply(.turnStarted(id: "t2"))
        chat.apply(.user(id: "u2", ChatUserMessage(text: "Go on")))
        let room = Dictionary(uniqueKeysWithValues: ChatBlock.placed(chat.turns).map { ($0.id, $0.above) })
        check(room["u"] == 0 && room["tools:a"] == 14 && room["think"] == 0 && room["tools:b"] == 0 && room["say"] == 12 && room["tools:c"] == 12
              && room["footer:t"] == 6 && room["u2"] == 18, "Steps are one list, words stand apart from it, and a message begins the next part: \(room)")
        let kept = ChatBlock.Kept()
        _ = ChatBlock.placed(chat.turns, kept: kept)
        check(ChatBlock.placed(chat.turns, kept: kept) == ChatBlock.placed(chat.turns), "The room is the same with the blocks kept")
        let last = ChatBlock.of(chat.turns).last
        check(ChatRhythm.live(after: last) == 14 && ChatRhythm.live(after: ChatBlock.of([ChatTurn(id: "x", items: [chat.item("a")!])]).last) == 0,
              "The line of what goes on is the next step under steps")

        var folds = ChatFolds()
        folds.watch("t")
        folds.watch("t2")
        folds.settle(but: "t2")
        check(folds.watched == ["t2"], "A message sent settles the turns that are over, and not the one that runs")
    }

    /// How the person answered is a word on the call's line, and only where the answer lasts.
    @MainActor static func chatReadingAnswers() {
        var chat = readingTranscript()
        chat.call("a", .execute, "npm test", asks: .once)
        chat.call("b", .execute, "npm run build", asks: .session)
        chat.apply(.toolStarted(id: "c", name: "Bash", kind: .execute, title: "rm -rf build"))
        chat.apply(.approval(id: "ask-c", ChatApproval(tool: "c", kind: .execute, summary: "rm -rf build", options: [.once, .deny])))
        // The model says something before the answer comes.
        chat.apply(.text(id: "say", "Waiting."))
        chat.call("d", .execute, "npm run lint", asks: .always)
        chat.apply(.approvalResolved(id: "ask-c", .chosen(.deny)))
        chat.apply(.toolStarted(id: "agent", name: "Task", kind: .other, title: "Look"))
        chat.apply(.child(of: "agent", .toolStarted(id: "in", name: "Bash", kind: .execute, title: "ls")))
        chat.apply(.child(of: "agent", .approval(id: "ask-in", ChatApproval(tool: "in", kind: .execute, summary: "ls", options: [.once, .deny]))))
        func groups() -> [[ChatSteps.Step]] { ChatBlock.of(chat.turns).compactMap { if case .tools(let items) = $0 { ChatSteps.of(items) } else { nil } } }
        func own() -> [String] { ChatBlock.of(chat.turns).compactMap { if case .approval(let item, _) = $0 { item.id } else { nil } } }
        check(groups().map { $0.map(\.id) } == [["a", "b", "c"], ["d", "agent"]] && own() == ["ask-in"],
              "Answered approvals have no line of their own; the one that waits has its card: \(groups().map { $0.map(\.id) }), \(own())")
        chat.apply(.child(of: "agent", .approvalResolved(id: "ask-in", .chosen(.deny))))
        let steps = groups().joined(), marks = steps.map { $0.answers.compactMap { ChatApprovalWords.mark($0.approval, harness: "claude") } }
        check(marks == [[], ["allowed for this chat"], [], ["always allowed"], []],
              "Allowed once and denied say nothing more; an answer that lasts is on its step: \(marks)")
        check(own().isEmpty && steps.last?.answers.map(\.inner) == [true], "What a subagent asked is told on the agent's line")
        check(ChatApprovalWords.mark(ChatApproval(tool: nil, kind: .execute, summary: "", resolution: .chosen(.session)), harness: "opencode") == "always allowed",
              "An agent whose answer the app knows no end of has it for good")
        chat.apply(.approval(id: "ask-x", ChatApproval(tool: "gone", kind: .execute, summary: "x", options: [.once])))
        chat.apply(.approvalResolved(id: "ask-x", .chosen(.once)))
        check(own() == ["ask-x"], "An answer whose call the column does not have keeps a line")
    }

    /// A turn that a person's message began, to be filled.
    static func readingTranscript(_ harness: String = "claude") -> ChatTranscript {
        var chat = ChatTranscript(session: ChatSession(harness: harness, folder: "/p", model: large, permission: .ask))
        chat.apply(.turnStarted(id: "t"))
        chat.apply(.user(id: "u", ChatUserMessage(text: "Fix it")))
        return chat
    }

    static func renderReading(_ state: PickerState, _ suffix: String, render: (AnyView, String, CGSize) throws -> Void) throws {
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
        func chat(_ harness: String, permission: ChatPermission, turns: [(String, [ChatEvent])]) -> (OpenChat, ChatSessionController) {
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
                RunLoop.current.run(until: Date().addingTimeInterval(0.2))
            }
            return (chat, conversation)
        }
        let ended = ChatEvent.turnEnded(.endTurn, usage: ChatUsage(input: 900, cachedInput: 30_000, output: 400, context: 31 * 1024, window: 128 * 1024))
        func bash(_ id: String, _ command: String, _ purpose: String, _ output: String, failed: Bool = false,
                  answer: ChatApproval.Option? = nil) -> [ChatEvent] {
            var events: [ChatEvent] = [.toolStarted(id: id, name: "Bash", kind: .execute, title: command),
                                       .toolInput(id: id, "{\"command\":\"\(command)\",\"description\":\"\(purpose)\"}")]
            if let answer {
                events += [.toolUpdated(id: id, ChatToolUpdate(status: .pending)),
                           .approval(id: "ask-" + id, ChatApproval(tool: id, kind: .execute, summary: "Run " + command, detail: purpose,
                                                                   options: [.once, .session, .always, .deny])),
                           .approvalResolved(id: "ask-" + id, .chosen(answer))]
            }
            return events + [.toolFinished(id: id, output: output, failed: failed)]
        }
        func read(_ id: String, _ path: String, _ lines: Int) -> [ChatEvent] {
            [.toolStarted(id: id, name: "Read", kind: .read, title: folder + "/" + path),
             .toolInput(id: id, "{\"file_path\":\"\(folder)/\(path)\"}"),
             .toolFinished(id: id, output: (1 ... lines).map { "\($0)\t// line \($0)" }.joined(separator: "\n"), failed: false)]
        }
        func edit(_ id: String, _ diff: DiffModel, answer: ChatApproval.Option?, finished: Bool = true) -> [ChatEvent] {
            let path = ChatToolWords.short(diff.path, folder: folder)
            var events: [ChatEvent] = [.toolStarted(id: id, name: "Edit", kind: .edit, title: diff.path),
                                       .toolInput(id: id, "{\"file_path\":\"\(diff.path)\"}"),
                                       .toolUpdated(id: id, ChatToolUpdate(diffs: [diff])),
                                       .toolUpdated(id: id, ChatToolUpdate(status: .pending)),
                                       .approval(id: "ask-" + id, ChatApproval(tool: id, kind: .edit, summary: "Edit " + path,
                                                                               options: [.once, .session, .deny]))]
            if let answer { events.append(.approvalResolved(id: "ask-" + id, .chosen(answer))) }
            if finished { events.append(.toolFinished(id: id, output: "The file has been updated.", failed: false)) }
            return events
        }
        let cartDiff = DiffModel(path: folder + "/src/lib/cart.ts", hunks: [DiffModel.Hunk(oldStart: 40, newStart: 40, lines: [
            .init(kind: .context, text: "export function cartTotal(cart: Cart): number {"),
            .init(kind: .context, text: "  const discount = applyCode(subtotal, cart.code);"),
            .init(kind: .removed, text: "  return subtotal + shipping(cart);"),
            .init(kind: .added, text: "  const total = subtotal - discount + shipping(cart);"),
            .init(kind: .added, text: "  return Math.round(total * 100) / 100;"),
            .init(kind: .context, text: "}")])])
        let testDiff = DiffModel(path: folder + "/src/lib/cart.test.ts", hunks: [DiffModel.Hunk(oldStart: 12, newStart: 12, lines: [
            .init(kind: .context, text: "describe('cart', () => {"),
            .init(kind: .added, text: "  it('takes WELCOME20 off the total', () => {"),
            .init(kind: .added, text: "    expect(cartTotal(cartWith(1575, 'WELCOME20'))).toBe(12.6);"),
            .init(kind: .added, text: "  });")])])
        let failing = " ✓ src/lib/cart.test.ts > adds shipping under €30\n × takes WELCOME20 off the total\n   → expected 15.75 to be 12.6\n\n Tests  1 failed | 11 passed (12)"
        let passing = " ✓ src/lib/cart.test.ts (12 tests) 38ms\n\n Tests  12 passed (12)"

        // An answer to read.
        let (document, _) = chat("claude", permission: .ask, turns: [
            ("How does a discount code get into the total? I want to change how gift cards are treated, so tell me what to look out for.",
             [.text(id: "doc", Self.readingAnswer), ended])])
        state.show(document)
        RunLoop.current.run(until: Date().addingTimeInterval(0.3))
        try render(window, "ChatView-ReadDoc-" + suffix, CGSize(width: 1040, height: 1330))
        try render(window, "ChatView-ReadDocNarrow-" + suffix, CGSize(width: 740, height: 1500))
        terminals.close(document)

        // A chat that asks first: a turn that is over, with six steps the person allowed, and one that waits on an edit.
        let found = "src/lib/codes.ts\nsrc/lib/cart.ts\nsrc/lib/cart.test.ts\nsrc/pages/cart.tsx"
        var first: [ChatEvent] = [.thinkingDelta(id: "think-1", "The discount is worked out, but the total may not use it."),
                                  .thinking(id: "think-1", text: "The discount is worked out, but the total may not use it.", summary: nil),
                                  .text(id: "say-0", "I'll look at how the total is worked out, then run the tests.")]
        first += [.toolStarted(id: "grep-1", name: "Grep", kind: .search, title: "WELCOME20"), .toolInput(id: "grep-1", #"{"pattern":"WELCOME20"}"#),
                  .toolFinished(id: "grep-1", output: found, failed: false)]
        first += read("read-1", "src/lib/cart.ts", 84) + read("read-2", "src/lib/codes.ts", 41) + read("read-3", "src/lib/cart.test.ts", 62)
        first += bash("bash-0", "git log --oneline -5 -- src/lib/cart.ts", "See what changed last", "4f2c1aa Round totals\n91be0c2 Add codes", answer: .once)
        first += bash("bash-1", "npm test -- cart", "Run the cart tests", failing, failed: true, answer: .once)
        first += [.text(id: "say-1", "`cartTotal()` works out the discount, then returns `subtotal + shipping`, so the discount never reaches the total. I'll take it off and round to cents.")]
        first += edit("edit-1", cartDiff, answer: .once)
        first += edit("edit-2", testDiff, answer: .session)
        first += bash("bash-2", "npm test -- cart", "Run the cart tests", passing, answer: .once)
        first += [.text(id: "say-2", "Fixed. The total takes the discount off before the shipping, and all 12 cart tests pass.\n\n- `src/lib/cart.ts` takes the discount off and rounds once, at the end.\n- `src/lib/cart.test.ts` has a test for WELCOME20."), ended]
        let formatDiff = DiffModel(path: folder + "/src/pages/receipt.tsx", hunks: [DiffModel.Hunk(oldStart: 18, newStart: 18, lines: [
            .init(kind: .context, text: "  const total = cartTotal(cart);"),
            .init(kind: .removed, text: "  return <Total value={total.toFixed(2)} />;"),
            .init(kind: .added, text: "  return <Total value={money(total)} />;")])])
        let second: [ChatEvent] = [.text(id: "say-3", "The receipt formats the total by hand. I'll use the same `money()` as the cart.")]
            + read("read-9", "src/pages/receipt.tsx", 38) + edit("edit-9", formatDiff, answer: nil, finished: false)
        let (work, working) = chat("claude", permission: .ask, turns: [
            ("Find out why the discount is missing from the total and fix it.", first), ("Do the same for the receipt.", second)])
        spin { working.pendingApproval != nil }
        working.thought["think-1"] = 9
        working.turnBegan = Date().addingTimeInterval(-14)
        state.show(work)
        RunLoop.current.run(until: Date().addingTimeInterval(0.3))
        try render(window, "ChatView-ReadWork-" + suffix, CGSize(width: 1040, height: 1960))
        try render(window, "ChatView-ReadWorkWindow-" + suffix, CGSize(width: 1040, height: 800))
        try render(window, "ChatView-ReadWorkNarrow-" + suffix, CGSize(width: 740, height: 1700))
        // The text two sizes larger, as View > Bigger makes it.
        terminals.setFontSize(TerminalFont.standard + 2)
        RunLoop.current.run(until: Date().addingTimeInterval(0.2))
        try render(window, "ChatView-ReadWorkBig-" + suffix, CGSize(width: 1040, height: 1960))
        terminals.setFontSize(TerminalFont.standard)
        terminals.close(work)

        // A model that thinks between its steps, with long paths and a refusal, in a narrow column: while it runs.
        let deep = "packages/storefront/src/components/checkout/summary/order-summary-discount-line-item.test.tsx"
        var long: [ChatEvent] = []
        func thought(_ id: String) -> [ChatEvent] {
            [.thinkingDelta(id: id, "What does the summary show?"), .thinking(id: id, text: "What does the summary show?", summary: nil)]
        }
        for step in 1 ... 4 { long += thought("t\(step)") + read("r\(step)", step == 2 ? deep : "src/lib/file\(step).ts", 20 * step) }
        long += [.text(id: "long-1", "The summary reads the discount from `packages/storefront/src/components/checkout/summary/order-summary-discount-line-item.tsx`, which never asks for `cart.code`. See https://example.com/a/very/long/address/that/does/not/fit/in/a/narrow/column/at/all.html for the rule.")]
        long += thought("t5") + bash("b1", "rm -rf node_modules/.vite && npm test -- --run packages/storefront/src/components/checkout", "Clear the cache", "", failed: true, answer: .deny)
        long += thought("t6") + bash("b2", "npm test -- --run " + deep, "Run one test", passing, answer: .always)
        long += [.toolStarted(id: "b3", name: "Bash", kind: .execute, title: "npm run build"), .toolInput(id: "b3", #"{"command":"npm run build"}"#),
                 .toolOutputDelta(id: "b3", "vite v7.1.0 building for production...\ntransforming...\n")]
        let (paths, running) = chat("claude", permission: .ask, turns: [("Why does the order summary leave the discount out?", long)])
        for step in 1 ... 6 { running.thought["t\(step)"] = Double(step) }
        running.turnBegan = Date().addingTimeInterval(-41)
        state.show(paths)
        RunLoop.current.run(until: Date().addingTimeInterval(0.3))
        try render(window, "ChatView-ReadPaths-" + suffix, CGSize(width: 740, height: 1000))
        terminals.close(paths)
        state.recent = [:]
    }
}

private extension ChatTranscript {
    /// A tool call that is over, which the person let through with `asks` when it asked.
    mutating func call(_ id: String, _ kind: ChatToolCall.Kind, _ title: String, failed: Bool = false, asks: ChatApproval.Option? = nil) {
        apply(.toolStarted(id: id, name: kind == .execute ? "Bash" : kind == .read ? "Read" : "Tool", kind: kind, title: title))
        if kind == .execute { apply(.toolInput(id: id, "{\"command\":\"\(title)\"}")) }
        if let asks {
            apply(.approval(id: "ask-" + id, ChatApproval(tool: id, kind: kind, summary: title, options: [.once, .session, .deny])))
            apply(.approvalResolved(id: "ask-" + id, .chosen(asks)))
        }
        apply(.toolFinished(id: id, output: failed ? "boom" : "fine", failed: failed))
    }
}
