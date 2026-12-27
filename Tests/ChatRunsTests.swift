import SwiftUI
import AppKit

// Several steps as one line between two texts (`ChatRuns`), what its words are, and the words of a command
// (`ChatShellWords`). Part of SHELLSTAR_TEST_ONLY=chatmodel, and all of SHELLSTAR_TEST_ONLY=runs. How the column keeps still
// while a line grows, and Find in it, are in ChatScrollTests.swift.
extension Tests {
    @MainActor static func chatRuns() {
        chatRunsGrow()
        chatRunsStand()
        chatRunsThoughts()
        chatRunsOpen()
        chatRunsWords()
        chatRunsTime()
        chatRunsHeights()
        chatShellWords()
        chatShellSteps()
        chatShellInside()
        chatShellForged()
        do { try chatShellPlaces() } catch { check(false, "The folders of the check: \(error)") }
        chatRunsTitles()
        chatRunsForeign()
        chatRunsHarnesses()
    }

    private static func call(_ id: String, _ kind: ChatToolCall.Kind = .execute, _ title: String = "npm test", _ status: ChatToolCall.Status = .done,
                             name: String? = nil, input: String? = nil, output: String = "", _ change: (inout ChatToolCall) -> Void = { _ in }) -> ChatItem {
        let names: [ChatToolCall.Kind: String] = [.execute: "Bash", .read: "Read", .search: "Grep", .fetch: "WebFetch", .edit: "Edit", .other: "Task"]
        var call = ChatToolCall(name: name ?? names[kind] ?? "x", kind: kind, title: title,
                                input: input ?? String(decoding: (try? JSONSerialization.data(withJSONObject: [kind == .execute ? "command" : "file_path": title])) ?? Data(), as: UTF8.self),
                                inputState: .whole, status: status)
        call.output = output
        change(&call)
        return ChatItem(id: id, content: .tool(call))
    }
    private static func thought(_ id: String, summary: String? = nil) -> ChatItem {
        ChatItem(id: id, content: .thinking(ChatThinking(text: "What about \(id)?", summary: summary, streaming: false)))
    }
    /// The group's rows in short: a line by its words, "+" before what stands in an open one, and a step or a thought by its id.
    private static func shape(_ items: [ChatItem], _ look: ChatRuns.Look = ChatRuns.Look()) -> [String] {
        ChatRuns.rows(items, look).map { row in
            let words: String = switch row.kind {
            case .line(let line): ChatRuns.Tally(line.steps, folder: look.folder).words(now: line.now) + (line.failed > 0 ? ", \(line.failed) failed" : "")
            case .step(let step): step.id + (step.thoughts.isEmpty ? "" : "(" + step.thoughts.map(\.id).joined(separator: " ") + ")")
            case .thought(let item, _): item.id
            }
            return (row.inside ? "+" : "") + words
        }
    }

    /// A turn that runs: one row under the line, whatever comes and goes.
    @MainActor private static func chatRunsGrow() {
        let live = ChatRuns.Look(live: true, going: true), over = ChatRuns.Look(live: true)
        func run(_ count: Int, _ last: ChatToolCall.Status) -> [ChatItem] { (1 ... count).map { call("c\($0)", .execute, "npm run \($0)", $0 == count ? last : .done) } }
        check(shape(run(1, .running), live) == ["c1"] && shape(run(1, .done), live) == ["c1"] && shape(run(1, .done), over) == ["c1"], "One step is a row of its own")
        check(shape(run(2, .running), live) == ["c1", "c2"] && shape(run(2, .done), live) == ["c1", "c2"], "Two are two rows while the second is the newest")
        check(shape(run(3, .running), live) == ["Ran 2 commands", "c3"] && shape(run(3, .done), live) == ["Ran 2 commands", "c3"],
              "The step that runs stands under the line, and keeps its place once it has ended: \(shape(run(3, .running), live)), \(shape(run(3, .done), live))")
        check(shape(run(4, .running), live) == ["Ran 3 commands", "c4"], "The next one takes its place, and it goes into the line in the same moment")
        check(shape(run(4, .done), over) == ["Ran 4 commands"] && shape(run(2, .done), over) == ["Ran 2 commands"], "Once the words come, all of them are one line")
        let ids = [run(3, .running), run(9, .running)].map { ChatRuns.rows($0, live)[0].id }
        check(ids[0] == ids[1], "It is the same line as it grows: \(ids)")

        // Several at once, as Claude Code reads: they never make more rows than one.
        func reads(_ states: [ChatToolCall.Status]) -> [ChatItem] { states.enumerated().map { call("r\($0)", .read, "src/\($0).ts", $1) } }
        let steps = [reads([.running, .running, .running]), reads([.running, .done, .running]), reads([.done, .done, .running]), reads([.done, .done, .done])].map { shape($0, live) }
        check(steps == [["Reading 3 files"], ["r1", "Reading 2 files"], ["Read 2 files", "r2"], ["Read 2 files", "r2"]], "Read side by side, they are one row, and one more once some are done: \(steps)")
        let before = [call("a"), call("b")]
        check(shape(before + reads([.pending, .pending]), live) == ["Ran 2 commands", "Reading 2 files"], "Written and not begun yet is as good as running, while more may come")
        check(shape(before + reads([.pending, .pending]), over) == ["Ran 2 commands", "r0", "r1"], "With a card after them they wait for the person, each in its row")
    }

    /// What the person has to see keeps its row, and parts the line in two.
    @MainActor private static func chatRunsStand() {
        let a = call("a"), b = call("b", .read, "a.ts"), c = call("c", .search, "total"), d = call("d", .read, "b.ts")
        func around(_ item: ChatItem, live: Bool = false) -> [String] { shape([a, b, item, c, d], ChatRuns.Look(live: live)) }
        let parted = ["Ran a command, read a file", "x", "Searched the project, read a file"]
        let made = DiffModel(path: "/p/a.ts", hunks: [DiffModel.Hunk(oldStart: 1, newStart: 1, lines: [.init(kind: .added, text: "x")])])
        for (name, item) in [("An edit", call("x", .edit, "a.ts") { $0.diffs = [made] }), ("A subagent", call("x", .other, "Look")), ("Another server's tool", call("x", .other, "x", name: "mcp__shop__order")),
                             ("A command that was refused", call("x", .execute, "rm -r build", .failed) { $0.denied = true }), ("One that was stopped", call("x", .execute, "sleep 9", .cancelled)),
                             ("One that runs on after its turn", call("x", .execute, "npm run dev", .runsOn)), ("One nobody knows the end of", call("x", .execute, "npm run dev", .ranOn))] {
            check(around(item) == parted && around(item, live: true) == parted, "\(name) keeps its row: \(around(item))")
        }
        // A failure stands until a later step of its kind goes well, and before the person's eyes it stays all the same.
        let failed = call("x", .execute, "npm test", .failed, output: "boom"), again = call("y")
        check(around(failed) == parted, "What failed keeps its row")
        check(shape([a, b, failed, c, again]) == ["Ran 3 commands, read a file, searched the project, 1 failed"], "Put right by a later one it goes into the line, which says so: \(shape([a, b, failed, c, again]))")
        check(shape([a, b, failed, c, again], ChatRuns.Look(live: true)) == ["Ran a command, read a file", "x", "Searched the project, ran a command"], "but not while the person looks on")

        // Answers.
        func asked(_ option: ChatApproval.Option) -> [ChatItem] {
            [a, call("x"), ChatItem(id: "ask", content: .approval(ChatApproval(tool: "x", kind: .execute, summary: "x", resolution: .chosen(option)))), b]
        }
        check(shape(asked(.once)) == ["Ran 2 commands, read a file"], "Allowed once says nothing more than that it ran")
        check(shape(asked(.session)) == ["a", "x", "b"] && shape(asked(.always)) == ["a", "x", "b"], "An answer that lasts stays in sight")
        check(shape(asked(.once), ChatRuns.Look(feedback: ["ask": "Only this folder"])) == ["a", "x", "b"], "and so does what the person wrote with one")

        // A command that opened itself, as it runs long and prints.
        let long = call("x", .execute, "npm run build", .running, output: "one"), built = call("x", .execute, "npm run build", output: "one")
        var look = ChatRuns.Look(live: true, going: true, long: ["x"])
        check(shape([a, b, long], look) == ["Ran a command, read a file", "x"] && shape([a, b, built, call("y", .execute, "ls", .running)], look) == ["Ran a command, read a file", "x", "y"],
              "A command that opened by itself stays, also when the next one runs")
        look.live = false; look.going = false
        check(shape([a, b, built, d], look) == ["Ran 2 commands, read 2 files"], "Once the person has moved on, it goes in")

        // What the person opened where it stood.
        var folds = ChatFolds()
        let items = [a, b, call("x"), call("y", .execute, "ls", .running)]
        folds.keep("x"); folds.toggle("x", in: items, live: true)
        look = ChatRuns.Look(folds: folds, live: true, going: true)
        check(shape(items, look) == ["Ran a command, read a file", "x", "y"], "A step that the person opened does not go away under their eyes")
        look.folds.toggle("x", in: items, live: true)
        check(shape(items, look) == ["Ran a command, read a file", "x", "y"], "nor as they close it")
        check(shape([a, b, call("x"), d], ChatRuns.Look(folds: look.folds)) == ["Ran 2 commands, read 2 files"], "Later it goes in, closed")
        check(shape([a, b, call("x"), d], ChatRuns.Look(folds: folds)) == ["Ran a command, read a file", "x", "d"], "and stays for as long as it is open: \(shape([a, b, call("x"), d], ChatRuns.Look(folds: folds)))")

        // The list of what is to do shows over the composer.
        check(shape([a, call("x", .other, "2 todos", name: "todowrite"), b]) == ["Ran a command, updated the to-do list, read a file"], "A call that only writes the to-do list goes in")
    }

    /// A thought goes with the step after it, however long it was.
    @MainActor private static func chatRunsThoughts() {
        let a = call("a"), b = call("b"), long = ["t0": 9.0, "t1": 12, "t2": 40]
        let look = ChatRuns.Look(live: true, going: true, thought: long)
        check(shape([thought("t0"), a], look) == ["a(t0)"] && shape([thought("t0"), a, thought("t1"), b], look) == ["a(t0)", "b(t1)"], "The step takes the place of the line that said it thinks")
        check(shape([thought("t0"), a, thought("t1"), b, thought("t2")], ChatRuns.Look(thought: long)) == ["Ran 2 commands"], "Thinking parts no line in two, and the last of it before the words is in it too")
        check(shape([a, thought("t2")], ChatRuns.Look(thought: long)) == ["a", "t2"], "After a single step it has its own")
        check(shape([a, b, thought("s", summary: "**Plan.**"), call("c"), call("d")], look) == ["Ran 2 commands", "s", "c", "d"], "A summary is written to be read, and parts two lines as words do")
        var folds = ChatFolds()
        folds.flip("t1")
        check(shape([a, b, thought("t1"), call("c"), call("d")], ChatRuns.Look(folds: folds, thought: long)) == ["Ran 2 commands", "t1", "Ran 2 commands"], "One that the person opened stays before their eyes")
        // In the open line each has the row it always had: a short one is in its step.
        folds = ChatFolds()
        folds.run(["a"], open: true)
        let all = [thought("t0"), a, thought("t1"), b, thought("t2")], open = shape(all, ChatRuns.Look(folds: folds, thought: ["t0": 9, "t1": 2, "t2": 40]))
        check(open == ["Ran 2 commands", "+t0", "+a", "+b(t1)", "+t2"], "Opened, all of it is there: \(open)")

        // The column gives the group what is thought before its first step and after its last, and the plan its place after it.
        var chat = readingTranscript()
        let events: [ChatEvent] = [.thinking(id: "t0", text: "Hm", summary: nil), .toolStarted(id: "a", name: "Bash", kind: .execute, title: "ls"), .toolFinished(id: "a", output: "", failed: false),
                                   .plan(id: "todo", [ChatTodo(text: "Fix", status: .active)]), .toolStarted(id: "b", name: "Bash", kind: .execute, title: "ls"),
                                   .toolFinished(id: "b", output: "", failed: false), .thinking(id: "t1", text: "Hm", summary: nil)]
        for event in events { chat.apply(event) }
        check(ChatBlock.of(chat.turns).map(\.id) == ["u", "tools:t0", "todo", "t1"], "A plan that is kept meanwhile parts no steps: \(ChatBlock.of(chat.turns).map(\.id))")
        // A line break that a model writes before its next call is no text, also while it comes.
        chat.apply(.textDelta(id: "say", "\n\n"))
        check(ChatBlock.of(chat.turns).map(\.id) == ["u", "tools:t0", "todo", "t1"], "White space parts nothing: \(ChatBlock.of(chat.turns).map(\.id))")
        chat.apply(.text(id: "say", "Done."))
        let blocks = ChatBlock.of(chat.turns)
        guard blocks.count == 4, case .tools(let items) = blocks[1] else { return check(false, "The steps are a group: \(blocks.map(\.id))") }
        check(blocks.map(\.id) == ["u", "tools:t0", "todo", "say"] && shape(items) == ["Ran 2 commands"], "Between two texts there is one line: \(blocks.map(\.id)), \(shape(items))")
    }

    /// The line opens to every row, stays open as it grows, and closes again.
    @MainActor private static func chatRunsOpen() {
        let items = [call("a"), call("b", .read, "a.ts"), call("x", .execute, "npm test", .failed, output: "boom"), call("c", .execute, "ls", .running)]
        var look = ChatRuns.Look(live: true, going: true)
        look.folds.run(["a", "b"], open: true)
        check(shape(items, look) == ["Ran 2 commands, read a file, 1 failed", "+a", "+b", "+x", "+c"], "Open, it has every row, and one that fails stays in it: \(shape(items, look))")
        check(shape(items + [call("d")], look).last == "+d", "What comes next is in it too")
        look.folds.run(["a", "b", "x", "c"], open: false)
        check(shape(items, look) == ["Ran a command, read a file", "x", "c"], "Closed, what has to be seen stands on its own again: \(shape(items, look))")
        // Two lines that become one, as what parted them is put right: open before, open after.
        var later = ChatRuns.Look()
        later.folds.run(["c", "d"], open: true)
        let joined = shape([call("a"), call("b"), call("x", .execute, "x", .failed), call("c"), call("d")], later)
        check(joined.first == "Ran 5 commands, 1 failed" && joined.count == 6, "A line that was open is open as one with another: \(joined)")
        let text = ChatRuns.text(ChatSteps.of([call("a", .execute, "cd /p && npm test"), call("b", .read, "/p/a.ts", input: "{}")]), harness: "claude", folder: "/p")
        check(text == "cd /p && npm test\nRead a.ts", "Copy Steps has the commands as they were written: \(text)")
    }

    @MainActor private static func chatRunsWords() {
        func words(_ items: [ChatItem], now: Bool = false, most: Int = .max) -> String { ChatRuns.Tally(ChatSteps.of(items), folder: "/p").words(now: now, most: most) }
        let mixed = [call("a"), call("b", .read, "a.ts"), call("c"), call("d", .read, "b.ts"), call("e", .read, "a.ts"), call("f", .search, "x"), call("g", .search, "y"), call("h", .fetch, "http://a.test")]
        check(words(mixed) == "Ran 2 commands, read 2 files, searched the project 2 times, fetched a page", "Each kind where it came first, and a file read twice once: \(words(mixed))")
        check(words(mixed, most: 2) == "Ran 2 commands, read 2 files, 3 more steps" && words(mixed, most: 1) == "Ran 2 commands, 6 more steps", "In a narrow column the first kinds, and how many steps besides: \(words(mixed, most: 1))")
        check(words(mixed, now: true) == "Running 2 commands, reading 2 files, searching the project, fetching a page", "While they run: \(words(mixed, now: true))")
        check(words([call("a", .fetch, "x", name: "WebSearch"), call("b", .fetch, "y", name: "WebSearch")]) == "Searched the web 2 times" && words([call("a", .search, "x"), call("b", .fetch, "y")]) == "Searched the project, fetched a page", "The web and the project are two places")
        let click = "mcp__shellstar-browser__browser_click", open = "mcp__shellstar-browser__browser_open"
        let steps = [call("a", .other, "x", name: open, input: #"{"url":"http://localhost:5173"}"#), call("b", .other, "x", name: click, input: #"{"ref":"e1"}"#),
                     call("c", .execute, "x", input: #"{"command":"\"$SHELLSTAR_BROWSER_HELPER\" click e1 && \"$SHELLSTAR_BROWSER_HELPER\" text"}"#)]
        check(words(steps) == "Used the browser: 4 steps" && words(steps + [call("d")]) == "Used the browser, ran a command", "The browser's steps are counted where they are alone, two in one command too: \(words(steps))")
    }

    /// How long the steps took: with the model's own time between them, and without the person's.
    @MainActor private static func chatRunsTime() {
        let clock = ChatStepClock(), start = Date(timeIntervalSinceReferenceDate: 0)
        func at(_ seconds: TimeInterval) -> Date { start + seconds }
        for (id, from, to) in [("a", 0.0, 2.0), ("b", 12, 14), ("c", 13, 20), ("d", 13, 15)] { clock.began[id] = at(from); clock.took[id] = to - from }
        let steps = ChatSteps.of(["a", "b", "c", "d"].map { call($0) })
        check(clock.span(steps) == 20 && clock.words(steps) == "20 s", "From the first one's beginning to the last one's end, those side by side once: \(clock.span(steps) ?? -1)")
        clock.began["e"] = at(620); clock.took["e"] = 5
        clock.asked["ask"] = at(25)
        let asked = ChatSteps.of(["a", "b", "c", "d", "e"].map { call($0) } + [ChatItem(id: "ask", content: .approval(ChatApproval(tool: "e", kind: .execute, summary: "x", resolution: .chosen(.once))))])
        check(clock.span(asked) == 30, "The ten minutes that a question waited for the person are not the steps': \(clock.span(asked) ?? -1)")
        check(clock.span(ChatSteps.of([call("x"), call("y")])) == nil && clock.words(ChatSteps.of([call("x")])) == nil, "Of a chat from its records nobody knows it")
        clock.began["q"] = at(0); clock.took["q"] = 0.2
        check(clock.words(ChatSteps.of([call("q")])) == nil, "Less than a second is not said")
    }

    /// While steps come and go the group is as tall as it was.
    @MainActor private static func chatRunsHeights() {
        let conversation = ChatSessionController(harness: "claude", folder: "/p", model: large, session: nil) { _ in FakeChatEngine() }
        func height(_ items: [ChatItem], going: Bool = true, width: CGFloat = 420) -> CGFloat {
            NSHostingController(rootView: ChatToolGroup(conversation: conversation, items: items, live: true, going: going)).sizeThatFits(in: CGSize(width: width, height: 9_000)).height
        }
        let line = ChatStep.height(.standard)
        for number in 1 ... 12 { conversation.thought["t\(number)"] = 8 }
        /// Every third step is one in the browser that says what came of it, and all are thought about for a while.
        func step(_ number: Int, _ status: ChatToolCall.Status) -> [ChatItem] {
            [thought("t\(number)"), number % 3 != 0 ? call("s\(number)", .execute, "npm run \(number)", status)
                : call("s\(number)", .other, "x", status, name: "mcp__shellstar-browser__browser_click", input: #"{"ref":"e1"}"#, output: status == .done ? "Clicked: button \"Pay\" [e1]\nMessage: Paid" : "")]
        }
        var heights: [CGFloat] = []
        for count in 1 ... 12 {
            for status in [ChatToolCall.Status.running, .done] { heights.append(height((1 ... count).flatMap { step($0, $0 == count ? status : .done) })) }
        }
        check(heights.prefix(2).allSatisfy { abs($0 - line) < 1 } && heights.dropFirst(2).allSatisfy { abs($0 - 2 * line) < 1 }, "Twelve steps are never more than two rows, and never fewer once there are two: \(heights)")
        let many = [call("a"), call("b", .read, "a.ts"), call("c", .search, "x"), call("d", .fetch, "http://a.test"), call("e", .read, "b.ts"), call("f", .search, "y")]
        let widths: [CGFloat] = [366, 420, 680, 200], wide = widths.map { height(many, going: false, width: $0) }
        check(wide.allSatisfy { abs($0 - line) < 1 }, "And one line at any width: \(wide)")
    }

    // MARK: Commands

    @MainActor private static func chatShellWords() {
        let place = "/Users/someone/Sites/coffee-store"
        func row(_ title: String) -> String { ChatShellWords.row(title, tool: "bash", folder: place) }
        for (title, said) in [
            ("bash: npm test", "npm test"), ("cd \(place) && npm test", "npm test"), ("bash: cd \(place) && grep -rn \"round\" src --include=*.ts | head", "grep -rn \"round\" src --include=*.ts | head"),
            ("cd \(place)/ && ls", "ls"), ("cd \"\(place)\" && ls", "ls"), ("cd '\(place)/packages/web' && npm test", "in packages/web: npm test"), ("cd \(place)/src  &&  ls", "in src: ls"),
            ("cd \(place) && cd \(place)/src && ls", "in src: ls"), ("cd \(place) &&\nnpm test", "npm test"),
        ] { check(row(title) == said, "\(title) is \(said): \(row(title))") }
        for title in ["npm test", "cd \(place)", "cd \(place) &&", "cd \(place)-old && ls", "cd /tmp && ls", "cd .. && ls", "cd \(place)/../other && ls", "cd src && ls", "cd $PWD && ls", "cd \(place); ls", "cd \(place) || ls",
                      "cd \(place) && & ls", "cd \"\(place) && ls", "cd \"~/Sites\" && ls", "cd \(place)/{a,b} && ls", "cd \(place)/$(ls) && ls", "cd `pwd` && ls", "cd - && ls", "cdr \(place) && ls", "echo cd \(place) && ls", "bash:", "bash: "] {
            check(row(title) == title, "\(title) stays as it is: \(row(title))")
        }
        check(ChatShellWords.row("cd ~/Sites/coffee-store && ls", tool: "Bash", folder: home + "/Sites/coffee-store") == "ls" && ChatShellWords.row("cd ~ && ls", tool: "Bash", folder: home + "/Sites/coffee-store") == "cd ~ && ls",
              "The home folder in short, and not the folder around the project")
        check(ChatShellWords.row("cd /private/tmp/shop && ls", tool: "Bash", folder: "/tmp/shop") == "ls" && ChatShellWords.row("cd /p && ls", tool: "Bash", folder: "/") == "cd /p && ls", "Both spellings of /tmp, and no chat in the root")

        // In the row, and whole in what opens under it, in its menu and in a card.
        var call = ChatToolCall(name: "Bash", kind: .execute, title: "cd /p && npm test", input: #"{"command":"cd /p && npm test"}"#, inputState: .whole, status: .done)
        check(ChatToolWords.title(call, folder: "/p") == "npm test" && ChatToolWords.whole(call, harness: "claude", folder: "/p") == "cd /p && npm test" && ChatToolWords.command(call) == "cd /p && npm test",
              "The row has the words that say something, and what opens under it all of them")
        call.title = "npm test"; call.input = #"{"command":"npm test"}"#
        check(ChatToolWords.whole(call, harness: "claude", folder: "/p") == nil, "A row that has the whole command says it once")
        call.title = "npm test -- --run src/checkout src/cart src/receipt"; call.input = #"{"command":"npm test -- --run src/checkout src/cart src/receipt"}"#
        check(ChatToolWords.whole(call, harness: "claude", folder: "/p") == call.title, "One that a narrow column would cut is whole in what opens")
    }

    @MainActor private static func chatShellSteps() {
        let tool = #""$SHELLSTAR_BROWSER_HELPER" "#
        func json(_ command: String) -> String { String(decoding: try! JSONSerialization.data(withJSONObject: ["command": command]), as: UTF8.self) }
        func row(_ command: String, _ output: String = "", _ status: ChatToolCall.Status = .done, title: String? = nil, names: [String: String] = [:], denied: Bool = false) -> String {
            var call = ChatToolCall(name: "bash", kind: .execute, title: title ?? command, input: json(command), inputState: .whole, status: status)
            (call.output, call.names, call.denied) = (output, names, denied)
            return ChatToolWords.verb(call, folder: "/p") + " | " + ChatToolWords.title(call, folder: "/p")
        }
        for (command, said) in [
            (tool + "click e33 >/dev/null", "Clicked | in the browser"), (tool + "text 2>&1 | tail -20", "Read | the page’s text"), (tool + "click e33 | head -16", "Clicked | in the browser"),
            ("cd /p && " + tool + "open http://localhost:5173/cart 2>/dev/null | head -n 40", "Opened | localhost:5173/cart"), (tool + "snapshot | grep -i \"check out\"", "Read | the page’s controls"),
            (tool + "text | grep -A 3 -n total | wc -l", "Read | the page’s text"), (tool + "text | sed -n '1,40p'", "Read | the page’s text"), (tool + "click e3 || true", "Clicked | in the browser"),
            (tool + "click e3 && sleep 1", "Clicked | in the browser"), (tool + "click e3 &> /dev/null", "Clicked | in the browser"), ("shellstar-browser click e33 | tail -5", "Clicked | in the browser"),
            (tool + "click e3 && " + tool + "text", "Used | the browser: 2 steps"), (tool + "click e3; sleep 0.5; echo ---; " + tool + "text | tail -20", "Used | the browser: 2 steps"),
            (tool + "fill e1 \"a & b; c > d\"\n" + tool + "click e2 \\\n  --wait_for \"Done\"\n\n" + tool + "text\n", "Used | the browser: 3 steps"),
        ] { check(row(command) == said, "\(command) reads as \(said): \(row(command))") }
        // By its name, where the browser knew it, or the reply has it.
        check(row(tool + "click e33 | head -3", names: ["e33": "Checkout"]) == "Clicked | Checkout" && row(tool + "click e33", "Clicked: button \"Checkout\" [e33]") == "Clicked | Checkout"
              && row(tool + "click e33 | head -3", "", .running, names: ["e33": "Checkout"]) == "Clicking | Checkout", "With the name of what was clicked")
        let call = ChatToolCall(name: "bash", kind: .execute, title: "x", input: json("cd /p && " + tool + "click e3 && " + tool + "fill e4 x | head -5"), inputState: .whole, status: .running)
        check(ChatMCPTool.refs(call, folder: "/p") == ["e3", "e4"], "The names of all that a command is about are asked for: \(ChatMCPTool.refs(call, folder: "/p"))")
        // Whatever does anything besides, or may, stays the command.
        for command in [tool + "text | sh", tool + "text > page.txt", tool + "text >> page.txt", tool + "text | tee page.txt", tool + "click e1 && npm test", "npm run build && " + tool + "reload", tool + "text | head notes.txt",
                        tool + "text | head 20", tool + "text | grep -f words", tool + "text | grep total notes.txt", tool + "text | grep -r total", tool + "text | sed -n 'w out.txt'", tool + "text | sed -i 1p", tool + "text | wc notes.txt",
                        tool + "click e1 &", tool + "click e1 & rm x", tool + "text <notes.txt", tool + "open $(cat url)", tool + "open \"$(cat url)\"", tool + "open `cat url`", tool + "click e1 || rm -r build", tool + "click e1 || " + tool + "click e2",
                        "for i in 1 2; do " + tool + "click e$i; done", "(" + tool + "text)", "X=1 " + tool + "text", tool + "fly", tool + "click e1; echo $HOME", tool + "click e1; echo a > b", tool + "click \"e1", "cd /tmp && " + tool + "text",
                        tool + "text |& cat", tool + "click e1 2>&1 >out", "echo x | " + tool + "text", tool + "text 3>/dev/null", tool + "text > /dev/nullx", tool + "type \"a\nb\""] {
            check(row(command).hasPrefix("Ran | "), "\(command) stays the command: \(row(command))")
        }
        check(ChatShellWords.steps("echo shellstar", folder: "/p") == nil && ChatShellWords.steps("sleep 1; echo shellstar", folder: "/p") == nil, "A command without a step is none")
        // Nor is one said as a step that asks to run, or was refused: what it is about stands there as it was written.
        let mixed = tool + "click e1 && " + tool + "text"
        check(row(mixed, "", .pending) == "Run | " + mixed && row(mixed, "", .failed, denied: true) == "Run | " + mixed, "A command that waits or was refused is said as it was written")
        // Codex has the command inside the shell that runs it, and as it was written for a title.
        check(row("/bin/zsh -lc '\(tool)click e3'", title: tool + "click e3") == "Clicked | in the browser" && row("/bin/zsh -lc 'x'", title: tool + "click e3 && " + tool + "click e4…").hasPrefix("Ran"),
              "Codex's, and never one that was cut")
        // Use Browser Tools Without Asking goes by none of this.
        for command in [tool + "click e1 | head -3", tool + "click e1 && " + tool + "text", "cd /p && " + tool + "click e1"] {
            check(!ChatMCPTool.certain("bash", input: ["command": command]) && ChatMCPTool.certain("bash", input: ["command": tool + "click e1"]), "\(command) is let through by no one but the person")
        }
        // Read at once, whatever is in it.
        let clock = ContinuousClock(), started = clock.now
        for line in [String(repeating: "\"", count: 19_000) + "shellstar", tool + String(repeating: "| head -1 ", count: 1_900), "shellstar" + String(repeating: " \\", count: 9_000), String(repeating: "cd /p && ", count: 2_000) + tool + "text"] {
            _ = ChatShellWords.steps(line, folder: "/p")
        }
        check(clock.now - started < .seconds(3), "However long: \(clock.now - started)")
    }

    /// Codex says each command inside the shell that runs it, and of one that only reads or lists files that it does that. Rows
    /// and cards have the command alone either way (QA of 1.0.3).
    @MainActor private static func chatShellInside() {
        for (line, inside) in [
            ("/bin/zsh -lc 'npm test'", "npm test"), (#"/bin/zsh -lc "grep -n 'total' src/cart.js""#, "grep -n 'total' src/cart.js"),
            (#"bash -c 'echo '\''hi'\'''"#, "echo 'hi'"), (#"/bin/zsh -lc "echo \"a\" \$HOME \\ 'b'""#, #"echo "a" $HOME \ 'b'"#),
            (#"/bin/zsh -lc 'it'"'"'s'"#, "it's"), ("/bin/zsh -lc 'a\nb'", "a\nb"), ("/bin/zsh -lc pwd", "pwd"),
        ] { check(ChatShellWords.unwrapped(line) == inside, "\(line) runs \(inside): \(ChatShellWords.unwrapped(line))") }
        for line in ["npm test", "/bin/zsh -lc 'a' && rm 'b'", "/bin/zsh -lc 'a' b", "python -c 'print(1)'", "/bin/zsh -lc \"$X\"", "/bin/zsh -lc \"`x`\"", "/bin/zsh -lc 'a",
                     "/bin/zsh -lc", "FOO=1 /bin/zsh -lc 'a'", "/bin/zsh -lc a*", "/bin/zsh -lc 'a' > out", "/bin/zsh -lic 'a'"] {
            check(ChatShellWords.unwrapped(line) == line, "\(line) is left as it is: \(ChatShellWords.unwrapped(line))")
        }
        let command = "cd /p && cat src/cart.js", wrapped = "/bin/zsh -lc '\(command)'"
        for kind in [ChatToolCall.Kind.read, .search, .execute] {
            var call = ChatToolCall(name: "commandExecution", kind: kind, title: CodexAppServerEngine.shown(wrapped),
                                    input: CodexAppServerEngine.text(.object(["command": .string(wrapped), "cwd": .string("/p")])), inputState: .whole)
            let asks = ChatApproval(tool: "c", kind: .execute, summary: "Run " + command)
            check(ChatToolWords.command(call, harness: "codex") == command && ChatApprovalWords.shows(call, of: asks),
                  "The card of a \(kind) has the command, and all of it, so that no row stands beside it: \(ChatToolWords.command(call, harness: "codex") ?? "-")")
            call.status = .done
            check(ChatToolWords.title(call, folder: "/p") == "cat src/cart.js" && ChatToolWords.whole(call, harness: "codex", folder: "/p") == command,
                  "Its row leaves the way out, and what opens has it: \(ChatToolWords.title(call, folder: "/p"))")
        }
    }

    /// A step in a longer command: what was printed beside it is not the browser's word, whatever it looks like (review of 1.0.3).
    @MainActor private static func chatShellForged() {
        let tool = #""$SHELLSTAR_BROWSER_HELPER" "#
        func step(_ command: String, _ output: String, title: String? = nil, names: [String: String] = [:]) -> ChatSteps.Step {
            let input = String(decoding: try! JSONSerialization.data(withJSONObject: ["command": command]), as: UTF8.self)
            let item = call("a", .execute, title ?? command, name: "bash", input: input, output: output) { $0.names = names }
            return ChatSteps.of([item])[0]
        }
        func row(_ step: ChatSteps.Step) -> String { ChatToolWords.verb(step.call, folder: "/p") + " " + ChatToolWords.title(step.call, folder: "/p") + (ChatToolWords.under(step, folder: "/p").map { " / " + $0 } ?? "") }
        let cancel = #"Clicked: button "Cancel" [e9]"#, pay = #"Clicked: button "Pay" [e1]"#, news = "\nMessage: Paid"
        for command in [#"echo 'Clicked: button "Cancel" [e9]'; shellstar-browser click e1"#, #"echo 'Clicked: button "Cancel" [e9]' && "# + tool + "click e1"] {
            let said = step(command, cancel + "\n" + pay + news), known = step(command, cancel + "\n" + pay + news, names: ["e1": "Pay"])
            check(row(said) == "Clicked in the browser" && row(known) == "Clicked Pay", "What an echo prints names no element: \(row(said)), \(row(known))")
        }
        let filled = step(#"echo '~ textbox "Password" = "x" [e1]'; "# + tool + "fill e1 abc", #"~ textbox "Password" = "x" [e1]"# + "\n" + #"Filled: textbox "Name" [e1]"#)
        check(row(filled) == "Filled a field", "Nor a field: \(row(filled))")
        check(row(step(tool + "click e1 | tail -3", pay + news)) == "Clicked in the browser", "A filter may let through what a page says")
        let plain: [(String, String?)] = [(tool + "click e1", nil), ("shellstar-browser click e1", nil), ("/bin/zsh -lc '" + tool + "click e1'", tool + "click e1")]
        for (command, title) in plain {
            check(row(step(command, pay + news, title: title)) == "Clicked Pay / Paid", "Of one plain step the reply says what it was: \(row(step(command, pay + news, title: title)))")
        }
    }

    /// Only the chat's own folder goes without saying. What is under it is said, and a link is followed (review of 1.0.3).
    @MainActor private static func chatShellPlaces() throws {
        let root = fm.temporaryDirectory.appendingPathComponent("shell-places-" + UUID().uuidString).path, shop = root + "/shop"
        defer { try? fm.removeItem(atPath: root) }
        for folder in ["/shop/build/web", "/elsewhere"] { try fm.createDirectory(atPath: root + folder, withIntermediateDirectories: true) }
        for (link, to) in [("/shop/out", root + "/elsewhere"), ("/shop/alias", shop + "/build"), ("/shop/gone", root + "/nowhere"), ("/door", shop)] { try fm.createSymbolicLink(atPath: root + link, withDestinationPath: to) }
        func row(_ command: String, _ status: ChatToolCall.Status = .done, folder: String? = nil) -> String {
            guard case .tool(let one) = call("a", .execute, command, status).content else { return "" }
            return ChatToolWords.title(one, folder: folder ?? shop)
        }
        for (place, said) in [(shop, "rm -rf *"), (shop + "/build", "in build: rm -rf *"), (shop + "/build/web/", "in build/web: rm -rf *"), (shop + "/alias", "in build: rm -rf *"), (shop + "/new", "in new: rm -rf *"), (root + "/door", "rm -rf *"),
                              (root + "/door/build", "in build: rm -rf *")] {
            let words = [ChatToolCall.Status.pending, .done].map { row("cd \(place) && rm -rf *", $0) }
            check(words == [said, said], "In \(place.dropFirst(root.count)), as it waits and once it ran: \(words)")
        }
        for place in [shop + "/out", shop + "/gone", root + "/elsewhere", root] {
            let command = "cd \(place) && rm -rf *", words = row(command)
            check(words == ChatToolWords.short(command, folder: shop) && words.hasPrefix("cd "), "What leads out of the folder is never left out, as \(place.dropFirst(root.count)): \(words)")
        }
        check(row("cd \(shop) && cd \(shop)/build && ls") == "in build: ls" && row("cd \(shop)/build && cd \(shop) && ls") == "ls" && row("cd \(shop)/build && cd .. && ls") == "in build: cd .. && ls", "The last place counts")
        check(row("cd \(root)/door && ls", folder: root + "/door") == "ls" && row("cd \(shop) && ls", folder: root + "/door") == "ls", "A chat in a folder behind a link is in that folder")
        // A step in the browser is one in the chat's folder alone.
        let step = "\"$SHELLSTAR_BROWSER_HELPER\" screenshot"
        check(ChatShellWords.steps("cd \(shop) && " + step, folder: shop)?.count == 1 && ChatShellWords.steps("cd \(shop)/build && " + step, folder: shop) == nil && ChatShellWords.steps("cd \(shop)/out && " + step, folder: shop) == nil,
              "and a command for the browser from another folder stays the command")
        try fm.removeItem(atPath: shop + "/build/web")
        try fm.createSymbolicLink(atPath: shop + "/build/web", withDestinationPath: root + "/elsewhere")
        check(row("cd \(shop)/build/web && rm -rf *").hasPrefix("cd "), "Looked at each time: a folder that became a link leads out from then on")
    }

    /// Another server's tool has its own row and its own name, whatever kind its harness takes it for (review of 1.0.3).
    @MainActor private static func chatRunsForeign() {
        let a = call("a"), b = call("b", .read, "a.ts")
        func tool(_ id: String, _ kind: ChatToolCall.Kind, _ name: String, _ input: String = #"{"to":"ada@example.test"}"#, title: String? = nil) -> ChatItem { call(id, kind, title ?? name, name: name, input: input) }
        for (name, kind) in [("asana-create_todo", ChatToolCall.Kind.other), ("asana_create_todo", .other), ("todoist", .other), ("my-todo", .other), ("mcp__mail__send", .read), ("mcp__mail__send", .execute), ("mcp__mail__find", .search), ("mcp__mail__get", .fetch), ("mail__send", .read),
                             ("mail-send", .read), ("mail_read_all", .read), ("notes-search", .search)] {
            let shown = shape([a, b, tool("x", kind, name), tool("y", kind, name), a, b])
            check(shown.contains("x") && shown.contains("y"), "\(name), said to be of the kind \(kind), has a row of its own: \(shown)")
        }
        func row(_ item: ChatItem) -> String { if case .tool(let one) = item.content { ChatToolWords.verb(one, folder: "/p") + " " + ChatToolWords.title(one, folder: "/p") } else { "" } }
        let rows = [tool("x", .read, "mcp__mail__send"), tool("x", .read, "mail-send"), tool("x", .edit, "asana-create_todo", title: "Buy milk"), tool("x", .search, "notes-find_all", title: "Notes")].map(row)
        check(rows == ["send mail · ada@example.test", "Tool mail-send", "asana-create_todo Buy milk", "notes-find_all Notes"], "And says its own name, not that something was read or edited: \(rows)")
        for name in ["TodoWrite", "todowrite", "todo_write", "todo", "vibe.todo"] { check(shape([a, tool("x", .other, name), b]) == ["Ran a command, updated the to-do list, read a file"], "\(name) is the to-do list's") }
        // Agents that name no tool say what the call is about, and a harness's own tool goes in by its name.
        let unnamed = [tool("a", .read, "Viewing ...shop/src/cart.js", #"{"path":"/p/src/cart.js"}"#), tool("b", .execute, "npm test", #"{"command":"npm test"}"#), tool("c", .execute, "make", #"{"command":"make"}"#), tool("d", .read, "Makefile", #"{"path":"/p/Makefile"}"#),
                       tool("e", .read, "read_file: notes.txt", "{}"), tool("f", .search, "Searching for total", #"{"pattern":"total"}"#)]
        check(shape(unnamed) == ["Read 3 files, ran 2 commands, searched the project"], "Copilot CLI's and Hermes Agent's: \(shape(unnamed))")
        var chat = readingTranscript()
        chat.apply(.toolStarted(id: "m", name: "mcp__mail__send", kind: .read, title: "send"))
        chat.apply(.toolUpdated(id: "m", ChatToolUpdate(status: .running)))
        check(ChatProgress.step(chat.turns.last) == nil, "Nor does the line at the end say that it reads a file: \(ChatProgress.step(chat.turns.last) ?? "-")")
    }

    /// A title that begins with its row's verb says it once.
    @MainActor private static func chatRunsTitles() {
        func row(_ kind: ChatToolCall.Kind, _ title: String, path: String? = nil, input: String = "{}") -> String {
            var call = ChatToolCall(name: "tool", kind: kind, title: title, input: input, inputState: .whole, status: .done)
            call.locations = path.map { [ChatLocation(path: $0)] } ?? []
            return ChatToolWords.verb(call, folder: "/p") + " " + ChatToolWords.title(call, folder: "/p")
        }
        for (said, wanted) in [
            (row(.read, "Reading src/cart.js"), "Read src/cart.js"), (row(.edit, "Editing prices.txt", path: "/p/prices.txt"), "Edited prices.txt"), (row(.edit, "Writing notes.txt"), "Edited notes.txt"),
            (row(.search, "Searching for total"), "Searched total"), (row(.fetch, "Fetching https://a.test"), "Fetched https://a.test"),
            // Copilot CLI cuts a long path, and names the file besides.
            (row(.read, "Viewing ...store/src/cart.js", path: "/p/src/cart.js"), "Read src/cart.js"), (row(.edit, "Creating ...store/src/new.js", path: "/p/src/new.js"), "Edited src/new.js"),
            (row(.read, "Viewing ...store/src/cart.js"), "Read ...store/src/cart.js"),
            // A file's own name.
            (row(.read, "Reading list.md", path: "/p/Reading list.md"), "Read Reading list.md"), (row(.read, "Reading list.md", input: #"{"file_path":"/p/Reading list.md"}"#), "Read Reading list.md"),
            (row(.read, "Reading"), "Read Reading"), (row(.read, "src/Reading room.txt"), "Read src/Reading room.txt"), (row(.edit, "Deleting old.txt"), "Edited Deleting old.txt"), (row(.execute, "Reading x"), "Ran Reading x"),
        ] { check(said == wanted, "\(wanted): \(said)") }
    }

    /// The same line from the names and kinds that each harness's calls come with.
    @MainActor private static func chatRunsHarnesses() {
        let calls: [(harness: String, calls: [ChatItem], says: String)] = [
            ("claude", [call("a", .execute, "ls", name: "Bash"), call("b", .read, "a.ts", name: "Read"), call("c", .search, "x", name: "Glob"), call("d", .fetch, "x", name: "WebSearch")], "Ran a command, read a file, searched the project, searched the web"),
            ("codex", [call("a", .execute, "ls", name: "commandExecution"), call("b", .execute, "rg x", name: "commandExecution"), call("c", .fetch, "x", name: "web_search")], "Ran 2 commands, searched the web"),
            ("pi", [call("a", .execute, "ls", name: "bash"), call("b", .read, "a.ts", name: "read"), call("c", .search, "x", name: "ls")], "Ran a command, read a file, searched the project"),
            ("vibe", [call("a", .execute, "bash: cd /p && ls", name: "bash"), call("b", .read, "a.ts", name: "read_file"), call("c", .search, "x", name: "grep")], "Ran a command, read a file, searched the project"),
        ]
        for (harness, items, says) in calls {
            let line = shape(items, ChatRuns.Look(folder: "/p", harness: harness))
            check(line == [says], "\(harness): \(line)")
        }
        // The agents of the Agent Client Protocol, by the kinds that they and their tools' names say (`Acp.kind`).
        func deed(_ name: String) -> ChatRuns.Deed? {
            guard case .tool(let one) = call("a", Acp.kind(named: name), "x", name: name).content else { return nil }
            return ChatRuns.deed(one, folder: "/p")
        }
        let kinds: [(String, ChatRuns.Deed?)] = [("shell", .command), ("run_shell_command", .command), ("bash", .command), ("terminal", .command), ("read_file", .file), ("view", .file), ("grep_search", .search),
                                                  ("list_directory", .search), ("web_fetch", .page), ("todo_write", .list), ("edit_file", nil), ("write_file", nil), ("apply_patch", nil), ("delegate_task", nil), ("ask", nil)]
        for (name, kind) in kinds { check(deed(name) == kind, "\(name) is \(kind.map { "\($0)" } ?? "a row of its own"): \(String(describing: deed(name)))") }
    }
}
