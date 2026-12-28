import Foundation

// The browser's steps in the conversation, as the person beside the model reads them: `ChatMCPTool`, `ChatBrowserReply` and the
// line of what goes on. Everything here goes in as events, as from a harness.

extension Tests {
    /// One call from its start to its end.
    struct StepRow {
        var running = "", under = "", live = "", done = "", came = "", output = ""
    }
    static func stepRow(_ name: String, _ input: String, _ output: String, kind: ChatToolCall.Kind = .other, title: String = "x", failed: Bool = false,
                        names: [String: String] = [:]) -> StepRow {
        var chat = readingTranscript(), row = StepRow()
        func step() -> ChatSteps.Step? {
            ChatBlock.of(chat.turns).lazy.compactMap { if case .tools(let items) = $0 { ChatSteps.of(items).last } else { nil } }.first
        }
        func line() -> String { step().map { (ChatToolWords.verb($0.call) + " " + ChatToolWords.title($0.call, folder: "/p")).trimmingCharacters(in: .whitespaces) } ?? "-" }
        chat.apply(.toolStarted(id: "a", name: name, kind: kind, title: title))
        chat.apply(.toolInput(id: "a", input))
        chat.name("a", names)
        chat.apply(.toolUpdated(id: "a", ChatToolUpdate(status: .running)))
        row.running = line()
        row.under = step().flatMap { ChatToolWords.under($0, folder: "/p") } ?? ""
        row.live = ChatProgress.step(chat.openTurn) ?? ""
        chat.apply(.toolFinished(id: "a", output: output, failed: failed))
        row.done = line()
        row.came = step().flatMap { ChatToolWords.under($0, folder: "/p") } ?? ""
        row.output = step()?.call.output ?? ""
        return row
    }

    static func chatBrowserSteps() {
        chatBrowserStepShapes()
        chatBrowserStepTable()
        chatBrowserStepLive()
        chatBrowserStepNames()
    }

    /// The marker around a page's text is the model's: gone from the row, from what opens under it and from what is copied, in
    /// each shape a harness gives a reply in.
    private static func chatBrowserStepShapes() {
        let page = "<untrusted-content source=\"127.0.0.1:5174/products\">\nClicked: button \"Add Mug to Cart\" [e12]\nMessage: Mug is in the cart\n</untrusted-content>"
        let reply = page + "\nThe page is still loading.", clean = "Clicked: button \"Add Mug to Cart\" [e12]\nMessage: Mug is in the cart\nThe page is still loading."
        let input = #"{"ref":"e12"}"#
        // As each of them names the tool: Claude Code and Qwen Code, Codex, OpenCode, Copilot CLI, Goose, a subagent of Goose's, Pi and Oh My
        // Pi through the app's extension, Oh My Pi's own, and Hermes Agent.
        for name in ["mcp__shellstar-browser__browser_click", "mcp__shellstar_browser__browser_click", "shellstar-browser_browser_click", "shellstar-browser-browser_click",
                     "shellstar-browser__browser_click", "shellstar-browser: browser click", "shellstar_browser_click", "mcp__shellstar_browser_browser_click",
                     "mcp__editor_shellstar_browser_02874d31__browser_click"] {
            for (shape, output) in [("as it is", name.hasPrefix("mcp__editor") ? name + " result\n- **result:** " + reply : reply), ("without a source", reply.replacingOccurrences(of: " source=\"127.0.0.1:5174/products\"", with: ""))] {
                let row = stepRow(name, input, output)
                check(row.output == clean && row.done == "Clicked Add Mug to Cart" && row.came == "Mug is in the cart", "\(name), \(shape), without the marker: \(row)")
            }
        }
        // The command of the skill, two of them in a line of the shell, and a program that prints replies as JSON (OpenCode 2).
        let shell = #"{"command":"\"$SHELLSTAR_BROWSER_HELPER\" click e12"}"#, both = #"{"command":"\"$SHELLSTAR_BROWSER_HELPER\" click e12 && \"$SHELLSTAR_BROWSER_HELPER\" text"}"#
        check(stepRow("bash", shell, reply, kind: .execute).output == clean && stepRow("bash", shell, reply, kind: .execute).done == "Clicked Add Mug to Cart", "As a command for the shell")
        check(stepRow("bash", both, reply + "\n" + page, kind: .execute).output == clean + "\nClicked: button \"Add Mug to Cart\" [e12]\nMessage: Mug is in the cart", "Two in one line")
        let json = "{\"a\":\"" + reply.replacingOccurrences(of: "\"", with: "\\\"").replacingOccurrences(of: "\n", with: "\\n") + "\"}"
        let program = stepRow("execute", #"{"code":"return { a: await tools['shellstar-browser_browser_click']({ ref: 'e12' }) }"}"#, json, kind: .execute).output
        check(program == "{\"a\":\"" + clean.replacingOccurrences(of: "\"", with: "\\\"").replacingOccurrences(of: "\n", with: "\\n") + "\"}", "Printed as JSON by a program: \(program)")
        // Output in pieces, with a marker cut in two.
        var chat = readingTranscript()
        chat.apply(.toolStarted(id: "a", name: "bash", kind: .execute, title: "x"))
        chat.apply(.toolInput(id: "a", both))
        chat.apply(.toolOutputDelta(id: "a", "<untrusted-content source=\"a\">\nPage"))
        chat.apply(.toolOutputDelta(id: "a", " one\n</untrusted-content>\nmore"))
        guard case .tool(let call)? = chat.item("a")?.content else { return check(false, "The call is there") }
        check(call.output == "Page one\nmore", "While it comes: \(call.output)")
        // What no browser wrote stays as it is.
        check(stepRow("Bash", #"{"command":"cat notes.txt"}"#, page, kind: .execute).output == page && stepRow("mcp__other__browser_click", input, page).output == page, "Another tool's output is its own")
        let picture = stepRow("mcp__shellstar-browser__browser_screenshot", "{}", "A screenshot of the page.\n[Tool 'browser_screenshot' provided the following image data with mime-type: image/png]\n[image/png]")
        check(picture.output == "A screenshot of the page.", "Nor what Qwen Code adds to a picture: \(picture.output)")
    }

    /// Every tool, while it runs and once it is done: in words a person knows, with no ref, no tab's number and no marker.
    private static func chatBrowserStepTable() {
        func page(_ lines: String) -> String { "<untrusted-content source=\"localhost:5173/cart\">\n" + lines + "\n</untrusted-content>" }
        let names = ["e5": "Email", "e7": "Country", "e16": "Add Notebook to Cart", "e20": "Reviews", "t2": "Stats"]
        let steps: [(command: String, input: String, output: String, running: String, done: String, came: String)] = [
            ("status", "{}", "The browser is open.\n" + page("Page: Cart — http://localhost:5173/cart"), "Looking at the browser", "Looked at the browser", ""),
            ("open", #"{"url":"http://localhost:5173/cart"}"#, "Opened localhost:5173/cart.\n" + page("Page: Cart — http://localhost:5173/cart\n# Cart\n- button \"Pay\" [e1]"),
             "Opening localhost:5173/cart", "Opened localhost:5173/cart", "Cart"),
            ("back", "{}", "Went back.\n" + page("Page: Products — http://localhost:5173/products"), "Going back", "Went back", "Products"),
            ("forward", "{}", "Went forward.\n" + page("Page: Cart — http://localhost:5173/cart"), "Going forward", "Went forward", "Cart"),
            ("reload", "{}", "Reloaded.\n" + page("Page: Cart — http://localhost:5173/cart"), "Reloading the page", "Reloaded the page", "Cart"),
            ("snapshot", "{}", page("Page: Cart — http://localhost:5173/cart\n- button \"Pay\" [e1]"), "Reading the page’s controls", "Read the page’s controls", ""),
            ("find", #"{"role":"button"}"#, page("Page: Cart — http://localhost:5173/cart\n- button \"Pay\" [e1]"), "Looking for buttons", "Looked for buttons", ""),
            ("click", #"{"ref":"e16"}"#, page("Clicked: button \"Add Notebook to Cart\" [e16]\nMessage: Notebook is in the cart"), "Clicking Add Notebook to Cart", "Clicked Add Notebook to Cart", "Notebook is in the cart"),
            ("fill", #"{"ref":"@e5","text":"ada@example.test"}"#, "Filled e5 with \"ada@example.test\".\n" + page("Changes on the page (+ new, ~ changed):\n~ textbox \"Email\" = \"ada@example.test\" [e5]"), "Filling Email", "Filled Email", ""),
            ("type", #"{"ref":"e5","text":"hunter2"}"#, "Typed 7 characters into e5.", "Typing 7 characters into Email", "Typed 7 characters into Email", ""),
            ("press", #"{"key":"Enter"}"#, "Pressed Enter.\n" + page("New text: 3 results"), "Pressing Enter", "Pressed Enter", "3 results"),
            ("select", #"{"ref":"e7","value":"Slovenia"}"#, "Chose \"Slovenia\" in e7.", "Choosing Slovenia in Country", "Chose Slovenia in Country", ""),
            ("scroll", #"{"ref":"e20"}"#, "Scrolled e20 into view.", "Scrolling to Reviews", "Scrolled to Reviews", ""),
            ("scroll", #"{"to":"end"}"#, "Scrolled down 3 screens. This is the bottom of the page.", "Scrolling to the end", "Scrolled to the end", ""),
            ("scroll", #"{"to":"top"}"#, "Scrolled up 3 screens. This is the top of the page.", "Scrolling to the top", "Scrolled to the top", ""),
            ("scroll", #"{"to":"Prices"}"#, "Scrolled down 2 screens, and the text \"Prices\" is in view.", "Scrolling to \u{201C}Prices\u{201D}", "Scrolled to \u{201C}Prices\u{201D}", ""),
            // One reply is full before it gets there, or the text isn't on the page.
            ("scroll", #"{"to":"top"}"#, "Scrolled up 14 screens. Now about 50% down the page. This is as much as one reply takes: scroll again with to: top to go on.", "Scrolling to the top", "Scrolled up, on the way to the top", ""),
            ("scroll", #"{"to":"end"}"#, "Scrolled the part of the page that holds e9 down 14 screens. Now about 50% of the way, and there is more below. This is as much as one reply takes: scroll again with to: end to go on.", "Scrolling to the end", "Scrolled down, on the way to the end", ""),
            ("scroll", #"{"to":"Prices"}"#, "Scrolled down 3 screens. This is the bottom of the page. The text \"Prices\" did not show on the way.", "Scrolling to \u{201C}Prices\u{201D}", "Scrolled down, \u{201C}Prices\u{201D} did not show", ""),
            ("wait", #"{"ref":"e20"}"#, "e20 is there (after 0.4 s).", "Waiting for Reviews", "Waited for Reviews", ""),
            ("wait", #"{"text":"nothing"}"#, "The page shows the text \"nothing\" (after 0.4 s).", "Waiting for \u{201C}nothing\u{201D}", "Waited for \u{201C}nothing\u{201D}", ""),
            ("text", "{}", page("# Cart\nTotal €15.75"), "Reading the page’s text", "Read the page’s text", ""),
            ("console", "{}", page("error: user is undefined"), "Reading the page’s console", "Read the page’s console", ""),
            ("network", "{}", page("GET 200 /api/cart 12 ms"), "Reading the page’s requests", "Read the page’s requests", ""),
            ("screenshot", "{}", "A screenshot of the page.", "Taking a screenshot", "Took a screenshot", ""),
            ("eval", #"{"expression":"1+1"}"#, "The expression returned:\n" + page("2"), "Running a script", "Ran a script", ""),
            ("clear_data", #"{"site":"localhost:5173"}"#, "Cleared.", "Clearing website data of localhost:5173", "Cleared website data of localhost:5173", ""),
            ("resize", #"{"device":"phone"}"#, "The page is laid out at 390 × 844.\n" + page("Too wide: table#compare \"Compare plans\", 760 px"), "Resizing the page to a phone’s size", "Resized the page to a phone’s size", "Too wide: Compare plans, 760 px"),
            ("show", "{}", "The browser is shown.", "Showing the browser", "Showed the browser", ""),
            ("tabs", #"{"action":"select","tab":"t2"}"#, "t2 is the tab you work in now.\n" + page("Page: Stats — http://localhost:5173/stats"), "Switching to Stats", "Switched to Stats", ""),
        ]
        check(Set(steps.map(\.command)) == Set(BrowserCommand.allCases.map(\.rawValue)), "Every tool is looked at")
        let table = ProcessInfo.processInfo.environment["SHELLSTAR_STEP_TABLE"] != nil
        for step in steps {
            let row = stepRow("mcp__shellstar-browser__browser_" + step.command, step.input, step.output, names: names)
            if table { print("ROW \(step.command) | \(row.running) / \(row.under) / \(row.live) | \(row.done) / \(row.came)") }
            check(row.running == step.running && row.done == step.done && row.came == step.came && row.under.isEmpty, "browser_\(step.command) as a person reads it: \(row)")
            check(row.live == step.running, "And the line of what goes on says that: \(row.live)")
            // Nobody knows the names, as when the chat comes back from its records: still no word that is the model's.
            let bare = stepRow("shellstar-browser__browser_" + step.command, step.input, step.output)
            if table { print("BARE \(step.command) | \(bare.running) | \(bare.done) / \(bare.came)") }
            for text in [bare.running, bare.done, bare.came, bare.live, bare.under] {
                check(text.firstMatch(of: /\b[et]\d+\b|untrusted|<|\[/) == nil, "browser_\(step.command) without names: \(text)")
            }
        }
    }

    /// What goes on is what runs: a subagent only where one does.
    private static func chatBrowserStepLive() {
        var chat = readingTranscript()
        chat.apply(.toolStarted(id: "a", name: "mcp__shellstar-browser__browser_open", kind: .other, title: "x"))
        chat.apply(.toolInput(id: "a", #"{"url":"http://localhost:5173/cart"}"#))
        chat.apply(.toolUpdated(id: "a", ChatToolUpdate(status: .running)))
        let alone = ChatPhaseLine.words(.other("Working"), turn: chat.openTurn, left: nil, elapsed: 13)
        check(alone == "Opening localhost:5173/cart · 0:13", "A browser step is no subagent: \(alone)")
        chat.apply(.toolStarted(id: "b", name: "Task", kind: .other, title: "Look at the shop"))
        chat.apply(.toolUpdated(id: "b", ChatToolUpdate(status: .running)))
        chat.apply(.child(of: "b", .toolStarted(id: "c", name: "mcp__shellstar-browser__browser_open", kind: .other, title: "x")))
        chat.apply(.child(of: "b", .toolUpdated(id: "c", ChatToolUpdate(status: .running))))
        let beside = ChatProgress.step(chat.openTurn)
        check(beside == "Waiting for its agent", "One subagent is one, whatever runs beside it and in it: \(beside ?? "-")")
    }

    private static func chatBrowserStepNames() {
        let tool = "mcp__shellstar-browser__browser_"
        func row(_ command: String, _ input: String, _ output: String = "", failed: Bool = false, _ names: [String: String] = [:]) -> StepRow { stepRow(tool + command, input, output, failed: failed, names: names) }
        // Of several with a name, which one; and the name the agent gave itself.
        let twin = row("click", #"{"ref":"e8"}"#, "Clicked: button \"Delete\" [e8]\nIt stands beside: \"#1042 Ada Lovelace\"\nMessage: Order #1042 was deleted.", ["e8": "Delete, beside #1042 Ada Lovelace"])
        check(twin.running == "Clicking Delete, beside #1042 Ada Lovelace" && twin.done == "Clicked Delete, beside #1042 Ada Lovelace" && twin.came == "Order #1042 was deleted.", "Which of several: \(twin)")
        check(row("click", #"{"ref":"Delete #1042"}"#).running == "Clicking Delete #1042", "A name the agent gives is said as it is")
        // A form by refs, known and not.
        let form = #"{"fields":{"e5":"ada@example.test","e6":"orange-42","Town":"Kranj"}}"#
        check(row("fill", form, "", ["e5": "Email"]).running == "Filling Town, Email, 1 more" || row("fill", form, "", ["e5": "Email"]).running == "Filling Email, Town, 1 more", "A form by its fields' names: \(row("fill", form, "", ["e5": "Email"]).running)")
        check(row("fill", #"{"fields":{"e5":"a","e6":"b"}}"#).done == "Filled 2 fields" && !row("fill", form, "", ["e5": "Email"]).done.contains("orange"), "And never what goes in")
        // A failure without the model's refs.
        let old = row("click", #"{"ref":"e6"}"#, "e6 is from an older view of the page, and the page has changed since. Use a ref from the page as it is now:\n<untrusted-content source=\"a\">\nPage: A — http://a/\n</untrusted-content>", failed: true)
        check(old.done == "Click an element" && old.came.hasPrefix("The element is from an older view of the page"), "Why it failed, without the ref: \(old)")
        let hidden = row("click", #"{"ref":"e6"}"#, "e6 is disabled.", failed: true, ["e6": "Pay"])
        check(hidden.done == "Click Pay" && hidden.came == "“Pay” is disabled.", "With its name where it is known: \(hidden)")
        // A question of the page's.
        let asked = row("click", #"{"ref":"e8"}"#, "Clicked: button \"Delete\" [e8]\nNothing changed on the page.\nThe page opened a dialog:\nconfirm \"Delete order #1042?\"\nAnswered: Cancel.\nIf it asks about the right thing …")
        check(asked.came == "The page asked “Delete order #1042?” · Cancel", "What the page asked, and what it was told: \(asked.came)")
        // A card asks by the name, in quotes: the name is the page's word, not the app's.
        let said = ChatMCPTool.step(tool + "click", input: ["ref": "@e16"], names: ["e16": "Pay” now"])
        check(said == "Click “Pay' now” in the browser" && ChatMCPTool.step(tool + "click", input: ["ref": "e16"]) == "Click an element in the browser", "A card asks by the name: \(said ?? "-")")
    }

    /// The names come from the browser beside the chat, before the click that leads away from them.
    @MainActor static func chatBrowserStepNamed(_ temp: URL) async throws {
        let bench = try AnswersBench(temp)
        defer { bench.end() }
        bench.server.put("/shop", title: "Shop", "<button aria-label='Add Notebook to Cart'>Add to Cart</button><a href='/cart'>Cart</a><p><b>Mug</b> <button>Remove</button></p><p><b>Pen</b> <button>Remove</button></p><button></button>")
        bench.server.put("/cart", title: "Your Cart", "<h1>Cart</h1>")
        let text = await bench.open("/shop"), add = AnswersBench.ref(text, "Add Notebook"), id = bench.chat.id
        let twins = text.components(separatedBy: "\n").filter { $0.contains("\"Remove\"") }.map { AnswersBench.ref($0, "Remove") }
        check(bench.hub.name(add, in: id) == "Add Notebook to Cart" && bench.hub.name("@" + add, in: id) == "Add Notebook to Cart" && bench.hub.name("t1:" + add, in: id) == "Add Notebook to Cart",
              "A ref by its name on the page: \(bench.hub.name(add, in: id) ?? "-") \(text)")
        check(twins.count == 2 && bench.hub.name(twins[1], in: id) == "Remove, beside Pen" && bench.hub.name("t1", in: id) == "Shop" && bench.hub.name("e999", in: id) == nil && bench.hub.name("t7", in: id) == nil
              && bench.hub.name(add, in: UUID()) == nil, "Which of two, a tab by its page, and nothing for what is not there: \(twins.map { bench.hub.name($0, in: id) ?? "-" })")

        let engine = FakeChatEngine(harness: "claude")
        let conversation = ChatSessionController(harness: "claude", folder: bench.chat.folder, model: "m", permission: .ask) { _ in engine }
        conversation.naming = { bench.hub.name($0, in: id) }
        conversation.load(nil)
        Task { try? await conversation.send("Put a notebook in the cart.") }
        check(await until { conversation.status == .working }, "The turn runs")
        func call(_ id: String) -> ChatToolCall? { if case .tool(let call)? = conversation.transcript.item(id)?.content { call } else { nil } }
        func line(_ id: String) -> String { call(id).map { ChatToolWords.verb($0) + " " + ChatToolWords.title($0, folder: "/p") } ?? "-" }
        await engine.say(.toolStarted(id: "a", name: "mcp__shellstar-browser__browser_click", kind: .other, title: "x"))
        await engine.say(.toolInput(id: "a", "{\"ref\":\"\(add)\"}"))
        await engine.say(.approval(id: "q", ChatApproval(tool: "a", kind: .other, summary: ChatMCPTool.step("mcp__shellstar-browser__browser_click", input: ["ref": add])!, options: [.once, .deny])))
        check(await until { conversation.transcript.pendingApproval != nil }, "The card is there")
        let summary = conversation.transcript.pendingApproval?.approval.summary
        check(summary == "Click “Add Notebook to Cart” in the browser" && line("a") == "Click Add Notebook to Cart", "It asks by the name: \(summary ?? "-"), \(line("a"))")
        await engine.say(.toolUpdated(id: "a", ChatToolUpdate(status: .running)))
        check(await until { call("a")?.status == .running } && line("a") == "Clicking Add Notebook to Cart", "It runs by the name: \(line("a"))")
        // Once the page is another, the ref is nobody's; the name stays.
        await bench.open("/cart")
        await engine.say(.toolFinished(id: "a", output: "Clicked.", failed: false))
        check(await until { call("a")?.status == .done } && line("a") == "Clicked Add Notebook to Cart" && bench.hub.name(add, in: id) == nil, "And is done by it: \(line("a"))")
        await engine.say(.turnEnded(.endTurn, usage: nil))
        await conversation.end()
    }
}
