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

    /// The type of the reading column: what is said a size larger than the system's text, in lines of 22 points, and so with more
    /// room than the system's own; the grounds of code and the bars of quotes drawn by the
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
        check(grown > 1.2 && grown <= 1.3, "An answer of words alone has a quarter more room than the system's own text: \(grown)")
        let line = ChatProse.line(.systemFont(ofSize: 14))
        check(line.height + line.spacing == 20, "A line of 14 points in a table is 20 high: \(line)")

        let prose = ChatProse.attributed(ChatMarkdown.blocks("Use `npm test` now\n\n> One\n> Two\n\nThen\n\n> Three"), style: ChatProse.Style())
        func at(_ word: String) -> Int { (prose.string as NSString).range(of: word).location }
        func marked(_ key: NSAttributedString.Key, _ word: String) -> Bool { prose.attribute(key, at: at(word), effectiveRange: nil) != nil }
        check(prose.string == "Use npm test now\nOne\nTwo\nThen\nThree" && marked(.chatCode, "npm") && !marked(.chatCode, "Use"),
              "Inline code is marked for its ground, and its words are not changed")
        var bar = NSRange()
        _ = prose.attribute(.chatQuote, at: at("One"), longestEffectiveRange: &bar, in: NSRange(location: 0, length: prose.length))
        check((prose.string as NSString).substring(with: bar) == "One\nTwo\n" && !marked(.chatQuote, "Then") && marked(.chatQuote, "Three"), "Lines of a quote one after another share their bar")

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
        check(room["u"] == 0 && room["tools:a"] == 14 && room["think"] == nil && room["tools:b"] == nil && room["say"] == 12 && room["tools:c"] == 12
              && room["footer:t"] == 6 && room["u2"] == 18, "Steps are one list, words stand apart from it, and a message begins the next part: \(room)")
        let kept = ChatBlock.Kept()
        _ = ChatBlock.placed(chat.turns, kept: kept)
        check(ChatBlock.placed(chat.turns, kept: kept) == ChatBlock.placed(chat.turns), "The room is the same with the blocks kept")
        var gone = ChatBlock.ending(ChatBlock.placed(chat.turns), phase: .ended(error: "Claude Code stopped (exit code 1)"))
        ChatRhythm.settle(&gone)
        check(gone.count == room.count + 1 && gone.last?.above == 14, "The card of a program that went stands apart from what is over it: \(String(describing: gone.last?.above))")
        let last = ChatBlock.of(chat.turns).last
        check(ChatRhythm.live(after: last) == 14 && ChatRhythm.live(after: ChatBlock.of([ChatTurn(id: "x", items: [chat.item("a")!])]).last) == 0,
              "The line of what goes on is the next step under steps")

        var folds = ChatFolds()
        folds.watch("t")
        folds.watch("t2")
        folds.settle(but: "t2")
        check(folds.watched == ["t2"], "A message sent settles the turns that are over, and not the one that runs")
        check(ChatFolds.newest(chat.turns) == "u2" && ChatFolds.newest([ChatTurn(id: "own", items: [chat.item("a")!])]) == nil,
              "A turn the harness begins by itself is no message of the person's")
    }

    /// A thought is in the group of the steps around it. In the open line a short one is in the step after it, and a longer one has a line.
    @MainActor static func chatReadingThoughts() {
        var chat = readingTranscript()
        func think(_ id: String) { chat.apply(.thinking(id: id, text: "What about \(id)?", summary: nil)) }
        func blocks() -> [String] { ChatBlock.of(chat.turns).map(\.id) }
        think("t0")
        chat.call("a", .read, "/p/a.ts")
        think("t1")
        check(blocks() == ["u", "tools:t0", "t1"], "The first thought goes with its step, and one that nothing comes after yet has a line: \(blocks())")
        chat.apply(.plan(id: "todo", [ChatTodo(text: "Fix", status: .active)]))
        chat.call("b", .read, "/p/b.ts")
        think("t2"); think("t3")
        chat.call("c", .execute, "npm test")
        think("t4")
        chat.apply(.text(id: "say", "Done."))
        check(blocks() == ["u", "tools:t0", "todo", "say"], "Between two texts it goes with the steps, past a plan too, and so does the last before the words: \(blocks())")
        let steps = ChatBlock.of(chat.turns).flatMap { block -> [ChatSteps.Step] in if case .tools(let items) = block { ChatSteps.of(items) } else { [] } }
        check(steps.map(\.id) == ["a", "b", "c"] && steps.map { $0.thoughts.map(\.id) } == [["t0"], ["t1"], ["t2", "t3"]], "Each step has what was thought since the one before it")
        let over = ChatThinking(text: "Hm.", streaming: false)
        check(ChatSteps.tucks(over, seconds: 4.9, opened: false) && !ChatSteps.tucks(over, seconds: 5, opened: false) && !ChatSteps.tucks(over, seconds: nil, opened: false)
              && !ChatSteps.tucks(over, seconds: 1, opened: true) && !ChatSteps.tucks(ChatThinking(text: "", summary: "**Plan.**", streaming: false), seconds: 1, opened: false)
              && !ChatSteps.tucks(ChatThinking(text: "Hm", streaming: true), seconds: 1, opened: false),
              "Under five seconds it is short; one that was opened, a summary, one that comes in and one of unknown length keep their line")

        // The line it no longer has, and where it is.
        let conversation = ChatSessionController(harness: "claude", folder: "/p", model: large, session: nil) { _ in FakeChatEngine() }
        var items: [ChatItem] = []
        for case .tools(let group) in ChatBlock.of(chat.turns) { items = group }
        func height() -> CGFloat {
            NSHostingController(rootView: ChatToolGroup(conversation: conversation, items: items)).sizeThatFits(in: CGSize(width: 420, height: 9_000)).height
        }
        let line = ChatStep.height(.standard), folded = height()
        conversation.folds.run(["a"], open: true)
        let all = height()
        for id in ["t1", "t2", "t3"] { conversation.thought[id] = 2 }
        let few = height()
        check(abs(folded - line) < 1 && abs(all - 9 * line) < 1 && abs(few - 6 * line) < 1, "All of it is one line; open, three steps and five thoughts stand under it, and three short thoughts are three lines less: \(folded), \(all), \(few)")
        conversation.folds.toggle("b")
        let open = height()
        conversation.folds.flip("in:t1")
        check(open > few + line && height() > open + 10, "The step opened has the thought's line, which opens to what was thought")
        conversation.folds.toggle("b")
        conversation.folds.flip("t2")
        check(height() > few + line, "One that the person opened before the step came stays in view")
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

    /// A turn's work is one line once the person has moved on, which says what must not be lost with it.
    @MainActor static func chatReadingWork() {
        var chat = readingTranscript()
        chat.apply(.text(id: "first", "I'll look."))
        chat.call("a", .read, "/p/a.ts")
        chat.call("b", .execute, "npm test", failed: true)
        chat.apply(.thinking(id: "think", text: "Hm.", summary: nil))
        chat.apply(.question(id: "ask", ChatQuestion(parts: [ChatQuestion.Part(text: "Tabs?")])))
        chat.apply(.questionResolved(id: "ask", .answered([["Yes"]])))
        chat.call("c", .execute, "npm test", asks: .session)
        chat.apply(.toolStarted(id: "d", name: "Bash", kind: .execute, title: "rm -rf build"))
        chat.apply(.approval(id: "ask-d", ChatApproval(tool: "d", kind: .execute, summary: "rm -rf build", options: [.once, .deny])))
        chat.apply(.approvalResolved(id: "ask-d", .chosen(.deny)))
        chat.apply(.toolFinished(id: "d", output: "", failed: true))
        chat.call("e", .fetch, "example.com", failed: true, asks: .always)
        chat.apply(.text(id: "answer", "Fixed."))
        let kept = ChatBlock.Kept()
        func column(_ work: ChatWork.Shown) -> [String] { ChatBlock.placed(chat.turns, kept: kept) { _ in work }.map(\.id) }
        check(column(.folded) == column(.whole) && column(.whole).contains("tools:a"), "A turn that runs keeps every row, whatever is asked")
        chat.apply(.turnEnded(.endTurn, usage: nil))
        check(column(.folded) == ["u", "work:t", "ask", "answer", "footer:t"], "Over, its work is one line; what the person answered and the answer stay: \(column(.folded))")
        check(column(.opened) == ["u", "work:t"] + column(.whole).dropFirst(), "Opened, every row stands there at once: \(column(.opened))")
        let work = ChatBlock.placed(chat.turns, kept: kept) { _ in .folded }.lazy.compactMap { if case .work(_, let work) = $0.block { work } else { nil } }.first
        check(work?.words(took: 724) == "Worked for 12 min 4 s · 5 steps" && work?.words(took: nil) == "5 steps", "It says how long, and how many steps: \(String(describing: work))")
        check(work?.failed == 2 && work?.notes("claude") == ["1 denied", "1 allowed for this chat", "1 always allowed"] && work?.notes("opencode") == ["1 denied", "2 always allowed"],
              "What failed, where one still stands, what was denied and what was allowed for good are on the line")
        let feet = [ChatWork.Shown.whole, .folded].map { shown in ChatBlock.placed(chat.turns, kept: kept) { _ in shown }.last?.headed }
        check(feet == [false, true] && kept.made == 3 + 1, "The turn's time is said once, and folding makes nothing again: \(kept.made)")

        // A to-do list that the harness did not take is told quietly while the turn runs, and is no failure afterwards.
        var listed = readingTranscript()
        for id in ["a", "b", "c"] { listed.call(id, .read, "/p/a.ts") }
        for id in ["l", "m"] {
            listed.apply(.toolStarted(id: id, name: "vibe.todo", kind: .other, title: "vibe.todo"))
            listed.apply(.toolFinished(id: id, output: "tool arguments do not satisfy the declared input schema", failed: true))
        }
        listed.apply(.text(id: "answer", "Done."))
        listed.apply(.turnEnded(.endTurn, usage: nil))
        let quiet = ChatBlock.placed(listed.turns, kept: ChatBlock.Kept()) { _ in .folded }.lazy.compactMap { if case .work(_, let work) = $0.block { work } else { nil } }.first
        check(quiet?.steps == 5 && quiet?.failed == 0, "To-do lists that were not taken are no failure on the line: \(String(describing: quiet))")

        // Which turns fold, and up to where.
        func turn(_ fill: (inout ChatTranscript) -> Void, _ stop: ChatTurn.Stop = .endTurn) -> [String] {
            var chat = readingTranscript()
            fill(&chat)
            chat.apply(.turnEnded(stop, usage: nil))
            return ChatBlock.placed(chat.turns) { _ in .folded }.map(\.id)
        }
        func calls(_ chat: inout ChatTranscript, _ names: String) { for name in names { chat.call(String(name), .read, "/p/a.ts") } }
        check(turn { calls(&$0, "abc"); $0.apply(.text(id: "answer", "Done.")) } == ["u", "tools:a", "answer", "footer:t"], "Three steps don't fold")
        check(turn { calls(&$0, "abcd"); $0.apply(.text(id: "answer", "Done.")); calls(&$0, "e") } == ["u", "work:t", "answer", "tools:e", "footer:t"],
              "Words with a step or two after them are the answer all the same")
        check(turn({ $0.apply(.text(id: "first", "I'll look.")); calls(&$0, "abcd") }, .cancelled) == ["u", "work:t", "footer:t"], "A turn stopped at work folds whole, under Stopped")
        check(turn { calls(&$0, "ab"); $0.apply(.notice(id: "note", ChatNote(level: .warning, text: "Cut"))); calls(&$0, "cd"); $0.apply(.text(id: "answer", "Done.")) }
                == ["u", "work:t", "note", "answer", "footer:t"], "A warning stays in view")
    }

    /// A command that runs long: its clock on its line, its newest lines under it, and nothing that jumps when it ends.
    @MainActor static func chatReadingLong() async throws {
        let clock = ChatStepClock(), start = Date(timeIntervalSinceReferenceDate: 0)
        func after(_ seconds: TimeInterval) -> Date { start + seconds }
        clock.take(.toolStarted(id: "a", name: "Bash", kind: .execute, title: "npm test"), at: after(0))
        clock.take(.toolUpdated(id: "a", ChatToolUpdate(status: .pending)), at: after(1))
        clock.take(.approval(id: "ask", ChatApproval(tool: "a", kind: .execute, summary: "npm test")), at: after(1))
        clock.take(.toolUpdated(id: "a", ChatToolUpdate(status: .running)), at: after(100))
        check(clock.asked["ask"] == after(1) && clock.words("a", running: true, at: after(103)) == nil && clock.words("a", running: true, at: after(152)) == "0:52",
              "A call's time counts from when it runs, and is said once it is worth it")
        clock.take(.toolOutputDelta(id: "a", "one"), at: after(160))
        check(clock.words("a", running: true, at: after(219)) == "1:59" && clock.words("a", running: true, at: after(234)) == "2:14 · nothing printed for 1:14",
              "A command that has printed and is quiet for a minute says so")
        clock.take(.toolFinished(id: "a", output: "one", failed: false), at: after(241))
        check(clock.words("a", running: false, at: after(900)) == "2 min 21 s" && clock.words("b", running: false, at: after(900)) == nil,
              "Over, its line says how long it took, when that was long")

        let output = (1 ... 180).map { "line \($0)" }.joined(separator: "\n") + "\nfetching 10%\rfetching 90%\n\n"
        let (lines, count) = ChatOutputView.newest(output)
        check(lines.count == 8 && lines.last == "fetching 90%" && lines.first == "line 174" && count == 181, "The newest eight lines, one drawn over itself once, of all: \(lines), \(count)")
        check(ChatOutputView.newest("one").count == 1 && ChatOutputView.newest("a\r\nb\r\n").lines == ["a", "b"] && ChatOutputView.newest(String(repeating: "x\n", count: 90_000)).count == 90_000,
              "A line alone, Windows line ends, and more than is gone through")

        // The box at the command's end is the box it had.
        let conversation = ChatSessionController(harness: "claude", folder: "/p", model: large, session: nil) { _ in FakeChatEngine() }
        var call = ChatToolCall(name: "Bash", kind: .execute, title: "npm test", input: #"{"command":"npm test"}"#, inputState: .whole, status: .running)
        call.output = output
        func height(_ status: ChatToolCall.Status, live: Bool) -> CGFloat {
            var now = call
            now.status = status
            let group = ChatToolGroup(conversation: conversation, items: [ChatItem(id: "a", content: .tool(now))], live: live)
            return NSHostingController(rootView: group).sizeThatFits(in: CGSize(width: 640, height: 9_000)).height
        }
        let closed = [height(.running, live: true), height(.done, live: true), height(.done, live: false)], failed = height(.failed, live: true)
        check(closed.allSatisfy { $0 < 30 } && failed > 30 && failed < 48, "However long it ran, no box opens by itself, and one that failed says why on a second line: \(closed), \(failed)")
        conversation.folds.toggle("a")
        check(height(.running, live: true) > 150 && height(.done, live: true) > 150 && height(.failed, live: false) > 150, "What the person opened stays open")
    }

    /// A subagent's line has a second one: its newest step, then what it came back with. One line in both.
    @MainActor static func chatReadingAgents() {
        var chat = readingTranscript()
        chat.apply(.toolStarted(id: "agent", name: "Task", kind: .other, title: "Find the total"))
        chat.apply(.toolUpdated(id: "agent", ChatToolUpdate(status: .running)))
        func step() -> ChatSteps.Step? {
            ChatBlock.of(chat.turns).lazy.compactMap { if case .tools(let items) = $0 { ChatSteps.of(items).last } else { nil } }.first
        }
        func under() -> String? { step().flatMap { ChatToolWords.under($0, folder: "/p") } }
        check(under() == "Starting", "An agent that has done nothing yet starts")
        chat.apply(.child(of: "agent", .toolStarted(id: "in-1", name: "Grep", kind: .search, title: "total")))
        chat.apply(.child(of: "agent", .toolFinished(id: "in-1", output: "a", failed: true)))
        chat.apply(.child(of: "agent", .toolStarted(id: "in-2", name: "Read", kind: .read, title: "/p/src/cart.ts")))
        check(under() == "Read src/cart.ts" && step()?.inner.count == 2, "Its newest step is under its line: \(under() ?? "-")")
        func items() -> [ChatItem] {
            for case .tools(let items) in ChatBlock.of(chat.turns) { return items }
            return []
        }
        let group = items()
        check(ChatFolds.failures(group).isEmpty, "What failed inside an agent is not its call's failure")
        chat.apply(.toolFinished(id: "agent", output: "\n## **The total** is made in `cart.ts`\nand more", failed: false))
        check(under() == "The total is made in cart.ts", "Done, what it found, by its first words: \(under() ?? "-")")
        chat.call("b", .execute, "npm test")
        check(under() == nil, "No other call has a second line")
    }

    /// The line of what goes on: what it is, and one time.
    @MainActor static func chatReadingNow() {
        func words(_ phase: ChatTurnPhase, _ turn: ChatTurn? = nil, left: TimeInterval? = nil) -> String { ChatPhaseLine.words(phase, turn: turn, left: left, elapsed: 41, folder: "/p") }
        let reading = ChatTurnPhase.reading(EngineTurnActivity.Reading(done: 40, total: 100))
        check(words(.writing) == "Writing · 0:41" && words(.thinking) == "Thinking · 0:41" && words(reading) == "Reading your message · 0:41",
              "What goes on, and how long the turn has taken")
        check(words(reading, left: 38) == "Reading your message · about 40 s left" && words(.loading(left: 65)) == "Loading model · about 1:05 left",
              "While the prompt is read, or the model loaded, the time left alone")
        check([200.0, 90, 61, 12, 3].map(ChatReadingEnd.words) == ["about 4 min left", "about 2 min left", "about 70 s left", "about 15 s left", "a few seconds left"], "The time left in words")
        var chat = readingTranscript()
        chat.apply(.toolStarted(id: "a", name: "Edit", kind: .edit, title: "/p/src/cart.ts"))
        chat.apply(.toolUpdated(id: "a", ChatToolUpdate(status: .running)))
        check(words(.other("Working"), chat.openTurn) == "Editing src/cart.ts · 0:41", "A call that runs is said by what it does")
        chat.apply(.toolFinished(id: "a", output: "ok", failed: false))
        check(words(reading, chat.openTurn, left: 12) == "Reading the results · about 15 s left", "After a call it reads what came of it, not the message")

        // The time left shows once three guesses agree, and does not go up and down with each.
        let start = Date(timeIntervalSinceReferenceDate: 0)
        var end = ChatReadingEnd()
        func take(_ second: Double, _ left: Double) { end.take(EngineTurnActivity.Reading(done: 1, total: 9, left: left), at: start + second) }
        take(0, 300); take(1, 90); take(2, 62)
        check(end.end == nil, "Not while the engine's guesses are far apart")
        take(3, 58); take(4, 57)
        check(end.end == start + 61, "Once three agree: \(String(describing: end.end))")
        take(5, 60)
        check(end.end == start + 61, "One that is near changes nothing")
        take(6, 120)
        check(end.end == start + 126, "One that is far does")
        var speed = ChatReadingEnd()
        for second in 0 ..< 3 { speed.take(EngineTurnActivity.Reading(done: 1_000 * second, total: 10_000, speed: 1_000), at: start + Double(second)) }
        check(speed.end == start + 10, "An engine that says its speed alone is reckoned by it")
        check(ChatAskedAgo.words(59) == nil && ChatAskedAgo.words(250) == "asked 4 min ago" && ChatAskedAgo.words(7_300) == "asked 2 h ago", "A card says how long it has waited after a minute")
    }

    /// A chat opens at what was asked last and the start of the answer, and never moves by itself afterwards.
    @MainActor static func chatReadingBack(_ temp: URL) async throws {
        var chat = readingTranscript()
        chat.apply(.text(id: "answer", "Done."))
        check(ChatBelow.start(ChatBlock.placed(chat.turns), of: chat.turns.last) == nil, "A turn that runs is opened at its end")
        chat.apply(.user(id: "more", ChatUserMessage(text: "And the tests")))
        chat.apply(.text(id: "answer-2", "Those too."))
        chat.apply(.turnEnded(.endTurn, usage: nil))
        check(ChatBelow.start(ChatBlock.placed(chat.turns), of: chat.turns.last) == "more", "One that is over at the message its last words answer")
        func turn(_ stop: ChatTurn.Stop?) -> ChatTurn { ChatTurn(id: "x", items: chat.turns[0].items, stop: stop) }
        check(ChatBelow.start(ChatBlock.placed([turn(.cancelled)]), of: turn(.cancelled)) == nil && ChatBelow.start(ChatBlock.placed([turn(.error("502"))]), of: turn(.error("502"))) == nil,
              "One that was stopped or failed at its end, where it says so")
        func below(_ stop: ChatTurn.Stop?, running: Bool = false, asks: Bool = false, seen: String? = nil) -> String? {
            ChatBelow.of(turn(stop), running: running, asks: asks, seen: seen).words
        }
        check([below(.endTurn), below(.cancelled), below(.maxTokens), below(.error(nil)), below(.refusal)] == ["Done", "Stopped", "Stopped", "Failed", "Failed"],
              "The button to the latest says how the turn ended")
        check(below(nil, running: true, asks: true) == "Waiting for You" && below(nil, running: true) == nil && below(.endTurn, seen: "x") == nil,
              "and that a card waits; nothing while the turn runs, nor once its end was in view")

        let engine = FakeEngine(kind: .omlx, answer: { _ in Catalog(state: .timeout) }), folder = "/tmp/coffee-store"
        let state = PickerState(store: Store(temp.appendingPathComponent("reading-back")), handoff: { _ in }, chats: { _ in [] },
                                fetch: { _, _ in Catalog(state: .timeout) }, services: inert, engines: { _, _ in engine })
        let long = (1 ... 60).map { "Paragraph \($0) of an answer that is longer than any window shows at once, so that its start and its end are far apart." }.joined(separator: "\n\n")
        /// A chat whose turns are over, opened in a window; how far its last message is under the toolbar, and where the column stands.
        struct Opened { var window: NSWindow; var conversation: ChatSessionController; var fake: FakeChatEngine; var column: NSScrollView }
        func opened(_ answers: [String], running: Bool = false) async throws -> Opened? {
            let chat = OpenChat.still(folder: folder, model: large, tool: "claude", mode: .resume, phase: .running, activity: .idle)
            let fake = FakeChatEngine(), conversation = ChatSessionController(harness: "claude", folder: folder, model: large, session: nil) { _ in fake }
            for (number, answer) in answers.enumerated() {
                try await conversation.send("Question \(number)")
                await fake.say(.text(id: "answer-\(number)", answer))
                let last = running && number == answers.count - 1
                if !last { await fake.say(.turnEnded(.endTurn, usage: nil)) }
                for _ in 0 ..< 2_000 where conversation.transcript.item("answer-\(number)") == nil || (conversation.transcript.openTurn == nil) == last {
                    try await Task.sleep(for: .milliseconds(5))
                }
            }
            let host = NSHostingView(rootView: ChatConversationView(state: state, chat: chat, conversation: conversation))
            let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 760, height: 620), styleMask: .borderless, backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            window.contentView = host
            host.layoutSubtreeIfNeeded()
            for _ in 0 ..< 24 { try await Task.sleep(for: .milliseconds(50)); host.layoutSubtreeIfNeeded() }
            func find<Kind: NSView>(_ view: NSView, _ kind: Kind.Type) -> Kind? { (view as? Kind) ?? view.subviews.lazy.compactMap { find($0, kind) }.first }
            guard let mark = find(host, ChatScrollWatch.Finder.self), let column = mark.enclosingScrollView else { check(false, "The column is there"); return nil }
            return Opened(window: window, conversation: conversation, fake: fake, column: column)
        }
        /// How far under the toolbar the last question's row begins, by what the column knows of its rows; and, told by the view itself, how far the
        /// text of the answer under it is from where the column has it.
        func top(_ open: Opened) -> (start: CGFloat, off: CGFloat)? {
            let rows = ChatBlock.placed(open.conversation.turns), heights = open.conversation.rows.heights, clip = open.column.contentView
            guard let place = rows.lastIndex(where: { if case .user = $0.block { true } else { false } }), let head = heights.top(rows[place].id),
                  case let answer = rows[place + 1], let under = heights.top(answer.id) else { return nil }
            func texts(_ view: NSView) -> [NSTextView] { ((view as? NSTextView).map { [$0] } ?? []) + view.subviews.flatMap(texts) }
            let shown = texts(clip).map { clip.convert($0.bounds, from: $0).minY }.filter { $0 > clip.bounds.minY }.min() ?? .infinity
            return (ChatColumn.over + head + rows[place].above - clip.bounds.minY - clip.contentInsets.top, shown - (ChatColumn.over + under + answer.above))
        }
        func gap(_ open: Opened) -> CGFloat { ChatScrollEnd(open.column).gap }
        func close(_ open: Opened) async { open.window.contentView = nil; open.window.close(); await open.conversation.end() }
        guard let back = try await opened([long, long]) else { return }
        check(top(back).map { abs($0.start - ChatScroll.over) <= 1 && abs($0.off) <= 4 } == true && gap(back) > 500, "A chat opens at its last question, with the answer from its first word: \(String(describing: top(back))), \(gap(back))")
        let place = back.column.contentView.bounds.minY
        // The harness begins a turn by itself, and the window gets the focus or loses it: nothing moves.
        await back.fake.say(.turnStarted(id: "own"), .text(id: "own-1", long), .turnEnded(.endTurn, usage: nil))
        NotificationCenter.default.post(name: NSWindow.didResignKeyNotification, object: back.window)
        NotificationCenter.default.post(name: NSWindow.didBecomeKeyNotification, object: back.window)
        for _ in 0 ..< 10 { try await Task.sleep(for: .milliseconds(50)); back.window.contentView?.layoutSubtreeIfNeeded() }
        check(back.conversation.transcript.item("own-1") != nil && abs(back.column.contentView.bounds.minY - place) <= 1,
              "An open chat stays where it is, whatever comes: \(back.column.contentView.bounds.minY - place)")
        // Scrolled by a hand right after it was opened, it is the person's.
        back.column.contentView.scroll(to: NSPoint(x: 0, y: place + 300))
        back.column.reflectScrolledClipView(back.column.contentView)
        try await Task.sleep(for: .milliseconds(300))
        check(abs(back.column.contentView.bounds.minY - place - 300) <= 1, "And goes where the person scrolls it")
        await close(back)
        guard let short = try await opened([long, "All done."]), let runs = try await opened([long, long], running: true) else { return }
        check(abs(gap(short)) <= 1, "A turn that shows whole is at the column's end: \(gap(short))")
        await short.fake.say(.turnStarted(id: "own"), .text(id: "own-1", long))
        for _ in 0 ..< 10 { try await Task.sleep(for: .milliseconds(50)); short.window.contentView?.layoutSubtreeIfNeeded() }
        check(abs(gap(short)) <= 2, "and follows what comes from there: \(gap(short))")
        check(abs(gap(runs)) <= 1 && top(runs).map { $0.start < -500 } == true, "One at work shows its end: \(gap(runs))")
        await close(short)
        await close(runs)
    }

    /// A change of `lines` lines, a third of them new and one wider than any card.
    static func readingChange(_ lines: Int, path: String = "/someone/cart/src/report.ts") -> DiffModel {
        DiffModel(path: path, hunks: [DiffModel.Hunk(oldStart: 1, newStart: 1, lines: (1 ... lines).map { line in
            let kind: DiffModel.Line.Kind = line % 3 == 0 ? .added : line % 7 == 0 ? .removed : .context
            return DiffModel.Line(kind: kind, text: line == lines / 2 ? "  const wide = [" + String(repeating: "\"a long line\", ", count: 40) + "\"its end\"];"
                                  : "  const row\(line) = totals.map((total) => total * \(line));")
        })])
    }

    /// The card of a change, in a conversation that waits for its answer once `ready` says so.
    @MainActor static func readingCard(_ diffs: [DiffModel], state: PickerState, input: String = "{}") -> (card: AnyView, engine: FakeChatEngine, ready: () -> Bool) {
        let engine = FakeChatEngine(), approval = ChatApproval(tool: "c", kind: .edit, summary: "Edit " + diffs[0].path, options: [.once, .session, .deny])
        let conversation = ChatSessionController(harness: "claude", folder: "/someone/cart", model: "m") { _ in engine }
        Task {
            try await conversation.send("Go")
            await engine.say(.toolStarted(id: "c", name: "Edit", kind: .edit, title: diffs[0].path), .toolInput(id: "c", input),
                             .toolUpdated(id: "c", ChatToolUpdate(diffs: diffs)), .approval(id: "a", approval))
        }
        return (AnyView(ChatApprovalCard(state: state, conversation: conversation, id: "a", approval: approval)), engine,
                { conversation.transcript.pendingApproval != nil })
    }

    /// The card that asks holds all of what it asks about, and then nothing beside it says it again.
    @MainActor static func chatReadingCard(_ temp: URL) async throws {
        func column(_ name: String, _ kind: ChatToolCall.Kind, _ input: String, diffs: [DiffModel] = []) -> [String] {
            var chat = readingTranscript()
            chat.call("before", .read, "/p/a.ts")
            chat.apply(.toolStarted(id: "x", name: name, kind: kind, title: "x"))
            chat.apply(.toolInput(id: "x", input))
            if !diffs.isEmpty { chat.apply(.toolUpdated(id: "x", ChatToolUpdate(diffs: diffs))) }
            chat.apply(.approval(id: "ask", ChatApproval(tool: "x", kind: kind, summary: "x", options: [.once, .deny])))
            return ChatBlock.of(chat.turns).flatMap { if case .tools(let items) = $0 { items.map(\.id) } else { [$0.id] } }
        }
        let alone = ["u", "before", "ask"], beside = ["u", "before", "x", "ask"]
        check(column("Bash", .execute, #"{"command":"rm -rf build","description":"Clean","timeout":5000}"#) == alone
              && column("Edit", .edit, "{}", diffs: [readingChange(600)]) == alone, "A command or a change that waits is said once, by its card")
        var binary = readingChange(3)
        binary.binary = true
        check(column("shell", .execute, #"{"command":"make","env":{"PATH":"/tmp"}}"#) == beside && column("Fetch", .fetch, "{}") == beside
              && column("Edit", .edit, "{}") == beside && column("Edit", .edit, "{}", diffs: [readingChange(3), binary]) == beside
              && column("Edit", .edit, "{}", diffs: [readingChange(ChatApprovalWords.most + 1)]) == beside,
              "What the card can't show whole keeps its line, which opens to all of it")
        var picture = ChatToolCall(name: "Edit", kind: .edit, title: "a.png", input: "{}", inputState: .whole)
        picture.diffs = [binary]
        let wants = ChatApproval(tool: "x", kind: .edit, summary: "Edit a.png")
        check(ChatApprovalWords.elsewhere(wants, call: picture, beside: true) == "This card can’t show the whole change. Open its line above to read it."
              && ChatApprovalWords.elsewhere(wants, call: picture, beside: false) == "This card can’t show the whole change.", "And the card says so")
        picture.diffs = [readingChange(3)]
        check(ChatApprovalWords.elsewhere(wants, call: picture, beside: true) == nil, "Nothing of the kind where it shows all")
        func said(_ name: String, _ input: String, _ diff: DiffModel) -> String? {
            var call = ChatToolCall(name: name, kind: .edit, title: "", input: input, inputState: .whole)
            call.diffs = [diff]
            return ChatToolWords.circumstances(call, harness: "claude", folder: "/p")
        }
        check(said("Edit", #"{"replace_all":true}"#, readingChange(3)) == "Changes every place that has the old text."
              && said("Edit", "{}", readingChange(3)) == nil
              && said("Write", "{}", DiffModel(path: "/p/a", hunks: [DiffModel.Hunk(oldStart: 1, newStart: 1, lines: [.init(kind: .added, text: "a")])]))
                == "Writes the whole file, over what it holds now.", "The card says what a change does beyond its lines")

        let engine = FakeEngine(kind: .omlx, answer: { _ in Catalog(state: .timeout) })
        let state = PickerState(store: Store(temp.appendingPathComponent("reading-card")), handoff: { _ in }, chats: { _ in [] },
                                fetch: { _, _ in Catalog(state: .timeout) }, services: inert, engines: { _, _ in engine })
        /// How tall the card is, how far its lines go, and after how many ⌘↩ the change is allowed, at which place in them.
        func pressed(_ diffs: [DiffModel], most: Int) async throws -> (height: CGFloat, lines: CGFloat, count: Int, end: CGFloat) {
            let (card, engine, ready) = readingCard(diffs, state: state)
            for _ in 0 ..< 2_000 where !ready() { try await Task.sleep(for: .milliseconds(5)) }
            let host = NSHostingView(rootView: card.frame(width: 640).fixedSize(horizontal: false, vertical: true))
            let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 640, height: 600), styleMask: .borderless, backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            window.contentView = host
            defer { window.contentView = nil; window.close() }
            host.layoutSubtreeIfNeeded()
            try await Task.sleep(for: .milliseconds(200))
            func find(_ view: NSView) -> NSScrollView? { (view as? NSScrollView) ?? view.subviews.lazy.compactMap(find).first }
            let scroll = find(host), height = host.fittingSize.height
            for count in 1 ... most {
                let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: .command, timestamp: ProcessInfo.processInfo.systemUptime,
                                             windowNumber: window.windowNumber, context: nil, characters: "\r", charactersIgnoringModifiers: "\r",
                                             isARepeat: false, keyCode: 36)!
                func place() -> CGFloat { scroll.map { $0.contentView.bounds.maxY } ?? 0 }
                let end = place()
                _ = host.performKeyEquivalent(with: event)
                // Until the page has gone on and come to rest, however busy the Mac is, or the change was allowed.
                var last = end, still = 0
                for _ in 0 ..< 200 where still < 4 {
                    try await Task.sleep(for: .milliseconds(25))
                    if await engine.asked.contains("respond a once") { return (height, scroll?.documentView?.frame.height ?? 0, count, end) }
                    let now = place()
                    still = now == last && now != end ? still + 1 : 0
                    last = now
                }
            }
            return (height, scroll?.documentView?.frame.height ?? 0, 0, 0)
        }
        // An animated scroll doesn't move while the Mac's display is off.
        ChatMotion.still = true
        defer { ChatMotion.still = false }
        let short = try await pressed([readingChange(6)], most: 3), long = try await pressed([readingChange(600)], most: 60)
        print("       a change of 6 lines: \(short); of 600: \(long)")
        check(short.count == 1 && short.lines == 0, "A short change is whole in its card, and allowed at once")
        check(long.height < 480 && long.lines > 600 * 14, "One of 600 lines scrolls in the card, with its buttons in view: \(Int(long.height)) points for \(Int(long.lines))")
        check(long.count > 20 && long.end >= long.lines - 3, "⌘↩ goes through all of it, and allows it only at its end: \(long.count) presses, at \(Int(long.end))")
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
        // SHELLSTAR_READING=paper draws them in that style.
        if let style = ProcessInfo.processInfo.environment["SHELLSTAR_READING"].flatMap(ChatReading.init(rawValue:)) { state.setReading(style) }
        // SHELLSTAR_THEME=/a/theme.json draws them in that theme.
        if let theme = ProcessInfo.processInfo.environment["SHELLSTAR_THEME"] {
            try state.store.themes.put(String(contentsOfFile: theme, encoding: .utf8), in: "drawn.json")
            try state.store.setTheme("drawn.json")
            state.lookAtThemes(sure: true)
            state.setReading(.own)
            check(state.themes.mistake == nil && state.themes.read?.notes.isEmpty == true, "The theme to draw is read: \(state.themes.mistake ?? "")")
        }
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
        working.took[working.turns[0].id] = 724
        working.meter.clock.asked["ask-edit-9"] = Date().addingTimeInterval(-250)
        /// The chat alone, with a column of 420 points.
        func narrow(_ chat: OpenChat, _ conversation: ChatSessionController, _ name: String, _ height: CGFloat) throws {
            let view = ChatConversationView(state: state, chat: chat, conversation: conversation).environment(\.appearsActive, true)
            try render(AnyView(view), "Reading-\(name)Narrow-" + suffix, CGSize(width: 468, height: height))
        }
        let turn = working.turns[0].id
        try render(window, "ChatView-ReadWork-" + suffix, CGSize(width: 1040, height: 900))
        try narrow(work, working, "ReadWork", 980)
        // Its work open, with a step of it.
        working.folds.unfold(turn)
        working.folds.toggle("edit-1")
        try render(window, "ChatView-ReadWorkOpen-" + suffix, CGSize(width: 1040, height: 1560))
        try narrow(work, working, "ReadWorkOpen", 1560)
        // The text two sizes larger, as View > Bigger makes it.
        terminals.setFontSize(TerminalFont.standard + 2)
        RunLoop.current.run(until: Date().addingTimeInterval(0.2))
        try render(window, "ChatView-ReadWorkBig-" + suffix, CGSize(width: 1040, height: 1660))
        terminals.setFontSize(TerminalFont.standard)
        terminals.close(work)

        // The same turn before the person's eyes in three harnesses: quiet steps, a failure, an agent, and a command that runs long.
        let build = (1 ... 172).map { "  dist/assets/chunk-\($0).js  \($0 % 9 + 1).\($0 % 10) kB" }.joined(separator: "\n") + "\n"
        for harness in ["claude", "codex", "opencode"] {
            var events = first.filter { event in
                switch event {
                case .turnEnded: false
                case .text(let id, _): id != "say-2"
                default: true
                }
            }
            if harness == "claude" {
                events += [.toolStarted(id: "agent", name: "Task", kind: .other, title: "Look for other totals"), .toolUpdated(id: "agent", ChatToolUpdate(status: .running)),
                           .child(of: "agent", .toolStarted(id: "in-1", name: "Grep", kind: .search, title: "toFixed(2)")),
                           .child(of: "agent", .toolFinished(id: "in-1", output: "a\nb", failed: false)),
                           .child(of: "agent", .toolStarted(id: "in-2", name: "Read", kind: .read, title: folder + "/src/pages/receipt.tsx"))]
            }
            events += [.toolStarted(id: "long", name: "Bash", kind: .execute, title: "npm run build"), .toolInput(id: "long", #"{"command":"npm run build"}"#),
                       .toolUpdated(id: "long", ChatToolUpdate(status: .running)), .toolOutputDelta(id: "long", build)]
            let (live, going) = chat(harness, permission: .ask, turns: [("Find out why the discount is missing from the total and fix it.", events)])
            spin { going.meter.clock.printed["long"] != nil }
            going.thought["think-1"] = 9
            going.turnBegan = Date().addingTimeInterval(-221)
            going.meter.clock.began["long"] = Date().addingTimeInterval(-134)
            going.meter.clock.printed["long"] = Date().addingTimeInterval(-74)
            state.show(live)
            RunLoop.current.run(until: Date().addingTimeInterval(0.2))
            try render(window, "ChatView-ReadLive-\(harness)-" + suffix, CGSize(width: 1040, height: 1120))
            try narrow(live, going, "ReadLive-" + harness, 1160)
            terminals.close(live)
        }

        // A card that asks for a change of 600 lines, in a window of the usual height.
        let report = DiffModel(path: folder + "/src/report.ts", hunks: readingChange(600).hunks)
        let (asks, asking) = chat("claude", permission: .ask, turns: [("Write the report's rows out.", [.text(id: "say", "I'll write each row out, so that every total has its own name.")]
            + edit("edit-long", report, answer: nil, finished: false))])
        spin { asking.pendingApproval != nil }
        state.show(asks)
        RunLoop.current.run(until: Date().addingTimeInterval(0.2))
        try render(window, "ChatView-ReadCard-" + suffix, CGSize(width: 1040, height: 760))
        try narrow(asks, asking, "ReadCard", 760)
        terminals.close(asks)

        // A chat one comes back to: the last question and the start of its answer, with the way to its end; and what that
        // way can say.
        let (left, _) = chat("claude", permission: .ask, turns: [
            ("Which codes are there?", [.text(id: "codes", "WELCOME20, SPRING10 and FREESHIP."), ended]),
            ("How does a discount code get into the total? I want to change how gift cards are treated, so tell me what to look out for.",
             read("back-1", "src/lib/cart.ts", 84) + read("back-2", "src/lib/codes.ts", 41) + read("back-3", "src/lib/cart.test.ts", 62)
             + bash("back-4", "npm test -- cart", "Run the cart tests", passing) + [.text(id: "back", Self.readingAnswer), ended])])
        state.show(left)
        RunLoop.current.run(until: Date().addingTimeInterval(0.2))
        try render(window, "ChatView-ReadBack-" + suffix, CGSize(width: 1040, height: 700))
        terminals.close(left)
        try render(AnyView(HStack(spacing: 20) {
            ForEach([ChatBelow.plain, .waiting, .done, .stopped, .failed], id: \.self) { ChatLatestButton(below: $0) {} }
        }.padding(24).background(ChatColumn.page)), "Reading-Buttons-" + suffix, CGSize(width: 640, height: 80))

        // What goes on: the prompt being read, with the time left, and a thought, closed and open.
        let (now, thinks) = chat("claude", permission: .ask, turns: [("Why does the cart drop the discount?", [])])
        thinks.turnBegan = Date().addingTimeInterval(-48)
        for second in 0 ..< 4 {
            thinks.meter.heard(EngineTurnActivity(reading: EngineTurnActivity.Reading(done: 12_400 + second, total: 31_000, left: Double(140 - second))), at: Date().addingTimeInterval(Double(second - 4)))
        }
        state.show(now)
        RunLoop.current.run(until: Date().addingTimeInterval(0.2))
        try render(window, "ChatView-ReadPrompt-" + suffix, CGSize(width: 1040, height: 420))
        terminals.close(now)
        let (mind, thinking) = chat("claude", permission: .ask, turns: [("Why does the cart drop the discount?",
            read("read-1", "src/lib/cart.ts", 84) + [.thinkingDelta(id: "think", "The total is worked out in `cartTotal()`. It takes the subtotal and adds the shipping, and the discount is worked out before that but never used.\n\nSo the fix is one line. The rounding"  )])])
        spin { thinking.transcript.item("think") != nil }
        thinking.turnBegan = Date().addingTimeInterval(-74)
        state.show(mind)
        RunLoop.current.run(until: Date().addingTimeInterval(0.2))
        try render(window, "ChatView-ReadThinking-" + suffix, CGSize(width: 1040, height: 420))
        thinking.folds.flip("think")
        try render(window, "ChatView-ReadThinkingOpen-" + suffix, CGSize(width: 1040, height: 420))
        terminals.close(mind)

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
