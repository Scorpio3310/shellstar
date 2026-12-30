import Foundation
import AppKit
import SwiftUI

// The conversation column's own workings: copying, plans, the to-do list over the composer, writing an earlier message
// again, and find.

extension Tests {
    static func chatConversation() async throws {
        chatConversationForget()
        chatConversationBlocks()
        chatConversationMCP()
        chatBrowserSteps()
        chatConversationCopy()
        chatConversationFind()
        chatConversationProse()
        chatConversationPlanWords()
        chatConversationCodexRevert()
        chatConversationHistory()
        try await chatConversationEdit()
        try await chatConversationEditCodex()
        try await chatConversationPlans()
        chatConversationProblems()
        try await chatConversationGiveBack()
        try await chatConversationSetup()
        try await chatConversationSignIn()
        chatConversationAnswers()
        try await chatConversationRefusals()
        chatConversationFiles()
        chatConversationRevert()
        chatConversationRevertPlaces()
        chatConversationRevertEnds()
        chatConversationRevertLinks()
        try await chatConversationRevertAgain()
        chatConversationCards()
        chatConversationCounts()
        try await chatConversationEnds()
        try await chatConversationRests()
        chatConversationToolTabs()
        try await chatConversationRevertNote()
        chatConversationRewindAgrees()
        chatConversationPlanned()
        chatConversationCardKeys()
        try await chatConversationInstead()
        await chatConversationRevertKept()
    }

    /// The next message after a revert in the Review sheet tells the harness which files it should read again; the
    /// bubble shows that apart and quietly, and Edit leaves it out.
    static func chatConversationRevertNote() async throws {
        check(ChatRevert.told("Go on.", files: []) == "Go on.", "With nothing taken back the message is as it is")
        let told = ChatRevert.told("Go on.", files: ["src/a.ts", "b.ts"])
        check(told == "Go on.\n\n(I reverted your changes to src/a.ts and b.ts in the Review sheet.)", "The message tells the harness")
        let parted = ChatRevert.parted(told)
        check(parted.text == "Go on." && parted.note == "Reverted src/a.ts and b.ts in the Review sheet", "The bubble shows the note apart")
        check(ChatRevert.parted("Just words").note == nil && ChatRevert.parted(ChatRevert.told("", files: ["a.ts"])).text.isEmpty,
              "A message without the note has none, and a note alone leaves no words")
        check(ChatRevert.relative("/p/src/a.ts", folder: "/p") == "src/a.ts" && ChatRevert.relative("b.ts", folder: "/p") == "b.ts"
              && ChatRevert.relative("/elsewhere/c.ts", folder: "/p") == "/elsewhere/c.ts", "Files are named by their paths in the project")

        let engine = FakeChatEngine()
        let conversation = ChatSessionController(harness: "claude", folder: "/p", model: large, session: nil) { _ in engine }
        conversation.untold = ["src/a.ts"]
        conversation.draft = "Run the tests"
        try await conversation.submit()
        _ = await waitFor { conversation.status == .working }
        let asked = await engine.asked
        check(asked.contains("send Run the tests\n\n(I reverted your changes to src/a.ts in the Review sheet.)") && conversation.untold.isEmpty,
              "The next message carries the note, once")
        check(conversation.unanswered?.text == "Run the tests", "What goes back to the composer is the person's words alone")
        await conversation.end()
    }

    /// Edit shows where the harness says it can go back, and its engine says how.
    static func chatConversationRewindAgrees() {
        for harness in ["claude", "codex", "pi", "copilot", "qwen", "vibe", "omp", "goose", "opencode", "hermes", "openclaw"] {
            check(ChatCapabilities.standard(harness).rewind == !ChatRewinding.standard(harness).isEmpty,
                  "What \(harness) can take back agrees with its capabilities")
        }
    }

    /// Codex's plan in plan mode is a plan in the column, not a reply.
    static func chatConversationPlanned() {
        var chat = ChatTranscript(session: ChatSession(id: "s", harness: "codex", folder: "/p", model: large, permission: .ask))
        chat.apply(.turnStarted(id: "t1"))
        chat.apply(.user(id: "u1", ChatUserMessage(text: "Plan the cart fix")))
        chat.apply(.textDelta(id: ChatText.planID("p1"), "# Fix"))
        guard case .planned(let item, let text)? = ChatBlock.of(chat.turns).last else { return check(false, "A plan being written is a plan") }
        check(item.id == ChatText.planID("p1") && text.streaming && ChatText.isPlan(item.id) && !ChatText.isPlan("p1"), "as it is written")
        chat.apply(.text(id: ChatText.planID("p1"), "# Fix the cart\n\n1. Round the total"))
        chat.apply(.text(id: "m1", "That is the plan."))
        chat.apply(.turnEnded(.endTurn, usage: nil))
        let blocks = ChatBlock.of(chat.turns)
        check(blocks.contains { if case .planned(_, let text) = $0 { !text.streaming && text.text.hasPrefix("# Fix the cart") } else { false } }
              && blocks.contains { if case .text(let item, _) = $0 { item.id == "m1" } else { false } },
              "and once it is whole, beside the reply")
        check(ChatFinding.texts(blocks.first { if case .planned = $0 { true } else { false } }!).joined().contains("Round the total"),
              "Find looks through it")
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

    /// An MCP server's tool in a row: the app's own browser as the browser pane's steps say it, any other by its name once, its
    /// server and what it is about (`ChatMCPTool`).
    static func chatConversationMCP() {
        func row(_ name: String, _ input: String = "{}", _ output: String = "", _ status: ChatToolCall.Status = .done) -> String {
            var call = ChatToolCall(name: name, kind: .other, title: "x (y)", input: input, inputState: .whole, status: status)
            call.output = output
            return ChatToolWords.verb(call) + " | " + ChatToolWords.title(call, folder: "/p")
        }
        let clicked = "Clicked: button \"Add Mug to Cart\" [e12]\nThe page: Products"
        // As Claude Code, Qwen Code, Codex, OpenCode, Copilot CLI, Goose, Pi, Oh My Pi and Hermes Agent name it (seen in the VM).
        for name in ["mcp__shellstar-browser__browser_click", "mcp__shellstar_browser__browser_click", "shellstar-browser_browser_click",
                     "shellstar-browser-browser_click", "shellstar-browser__browser_click", "shellstar_browser_click", "mcp__shellstar_browser_browser_click",
                     "mcp__editor_shellstar_browser_02874d31__browser_click", "mcp__editor_shellstar_browser_02874d31__browser_click: e12"] {
            check(row(name, #"{"ref":"@e12"}"#, clicked) == "Clicked | Add Mug to Cart", "\(name) reads as the browser's step: \(row(name, #"{"ref":"@e12"}"#, clicked))")
        }
        let browser = "mcp__shellstar-browser__browser_"
        // A form in one call: its fields by name, and never what goes into them.
        let form: [String: Any] = ["fields": ["Password": "orange-42", "Email": "a@b.c"]]
        check(ChatMCPTool.words(browser + "fill", input: form) == ChatMCPTool.Words(verb: "Filled", title: "Email, Password")
              && ChatMCPTool.summary(browser + "fill", input: form) == "Fill Email, Password in the browser", "A form that is filled is named by its fields, without their values")
        check(row(browser + "open", #"{"url":"http://127.0.0.1:5173/products"}"#) == "Opened | 127.0.0.1:5173/products"
              && row(browser + "open", #"{"url":"http://127.0.0.1:5173/products"}"#, "", .running) == "Opening | 127.0.0.1:5173/products"
              && row(browser + "click", #"{"ref":"@e12"}"#, "", .running) == "Clicking | in the browser"
              && row(browser + "click", #"{"ref":"@e12"}"#, "", .pending) == "Click | an element"
              && row(browser + "click", #"{"ref":"@e12"}"#, "No such element", .failed) == "Click | an element",
              "A step that runs, waits or failed is not said as done")
        let typed = row(browser + "type", #"{"ref":"e3","text":"hunter2"}"#), filled = row(browser + "fill", #"{"ref":"e3","text":"hunter2"}"#)
        check(typed == "Typed | 7 characters into a field" && filled == "Filled | a field", "What is typed is not in the row: it may be a password: \(typed), \(filled)")

        check(row("mcp__github__create_issue", #"{"title":"Broken cart","body":"…"}"#) == "create_issue | github · Broken cart"
              && row("mcp__github__list") == "list | github" && row("mcp__a__b__c") == "b__c | a",
              "Another server's tool says its name once, its server and its most telling argument")
        let secret = row("mcp__vault__open", #"{"api_key":"sk-1"}"#)
        check(secret == "open | vault" && row("mcp__x__y", #"{"one":"1","two":"2"}"#) == "y | x", "A value that may be a secret is never it, nor one of several unknown ones: \(secret)")
        check(row("mcp__x__y", #"{"title":"a\nb\u001b[31mc"}"#).unicodeScalars.allSatisfy { $0.value >= 0x20 }, "An argument stays on its line, without control characters")
        check(ChatMCPTool.words("Bash", input: nil) == nil && ChatMCPTool.browser("mcp__other__browser_click") == nil && ChatMCPTool.browser("browser_click") == nil,
              "Only a server's tool is one, and only the app's own server is the browser")
        check(ChatMCPTool.browser("mcp__my_editor_shellstar_browser_x__browser_click") == nil && ChatMCPTool.browser("mcp__shellstar_browser_other__browser_click") == nil
              && ChatMCPTool.browser("shellstar-browserbrowser_click") == nil, "Nor is a server whose name only has the browser's in it")
        chatConversationSteps()
    }

    /// A step in the browser that came as a command for the shell (`BrowserStepCommand`): Pi's and Oh My Pi's.
    private static func chatConversationSteps() {
        func row(_ command: String) -> String {
            let input = String(decoding: try! JSONSerialization.data(withJSONObject: ["command": command]), as: UTF8.self)
            let call = ChatToolCall(name: "bash", kind: .execute, title: command, input: input, inputState: .whole, status: .done)
            return ChatToolWords.verb(call) + " | " + ChatToolWords.title(call, folder: "/p")
        }
        for (command, said) in [
            (#""$SHELLSTAR_BROWSER_HELPER" open 'http://127.0.0.1:5173/products?a=1&b=2'"#, "Opened | 127.0.0.1:5173/products?a=1&b=2"),
            (#"$SHELLSTAR_BROWSER_HELPER open http://localhost:5173/login"#, "Opened | localhost:5173/login"),
            (#""${SHELLSTAR_BROWSER_HELPER}" fill e2 "ada@example.test""#, "Filled | a field"), ("shellstar-browser click e4 --wait_for \"Signed in\"", "Clicked | in the browser"),
            ("mcp__shellstar_browser_browser_open http://127.0.0.1:5173/", "Opened | 127.0.0.1:5173"), ("mcp__shellstar_browser_browser_snapshot", "Read | the page’s controls"),
            ("mcp__shellstar_browser_browser_fill --ref e1 --text=Ada", "Filled | a field"), ("shellstar-browser tabs new http://localhost:5173/stats", "Opened | a new tab at localhost:5173/stats"),
            (#""$SHELLSTAR_BROWSER_HELPER" click e4 --dialog accept"#, "Clicked | in the browser"), (#""$SHELLSTAR_BROWSER_HELPER" network --failed"#, "Read | the page’s requests"),
        ] { check(row(command) == said, "\(command) reads as the step: \(row(command))") }
        let form = #""$SHELLSTAR_BROWSER_HELPER" fill --fields '{"Email": "ada@example.test", "Password": "test-password"}'"#
        check(row(form) == (ChatMCPTool.words("mcp__shellstar-browser__browser_fill", input: ["fields": ["Email": "ada@example.test", "Password": "test-password"]]).map { $0.verb + " | " + $0.title } ?? "-")
              && !row(form).contains("test-password") && !row(form).hasPrefix("Ran"), "A whole form reads as with the tool, without what went in: \(row(form))")
        let helper = #""$SHELLSTAR_BROWSER_HELPER" "#
        for command in [helper + "open http://localhost:1; rm -rf x", helper + "click e1 && make", helper + "text | sh", helper + "text > ~/.zshrc", helper + "open $(whoami)",
                        helper + "open `whoami`", helper + #"open "$(whoami)""#, helper + #"open "$HOME""#, helper + "click e1\nmake", helper + "click e1 & make", helper + "click e1 #x",
                        "PATH=. " + helper + "click e1", #""$SHELLSTAR_BROWSER_HELPER"x click e1"#, "$SHELLSTAR_BROWSER_HELPER.sh click e1", "sh " + helper + "click e1",
                        helper + "--mcp", helper + "help", helper + "click e1 --socket /tmp/x", helper + "click e1 e2 e3", helper + "open 'http://localhost", helper,
                        "./shellstar-browser click e1", "/tmp/shellstar-browser click e1", "mcp__shellstar_browser_browser_click_it e1", "mcp__other_browser_click e1", "echo shellstar-browser click e1"] {
            check(BrowserStepCommand.parse(command) == nil && row(command).hasPrefix("Ran | "), "\(command) is a command like any other: \(row(command))")
        }
        check(BrowserStepCommand.parse(helper + "scroll down --amount 2").map { $0.input["amount"] as? NSNumber } == 2
              && BrowserStepCommand.parse(helper + #"fill e1 'it'\''s "$5"'"#)?.input["text"] as? String == #"it's "$5""#
              && BrowserStepCommand.parse(helper + #"fill e1 "a \"b\" \$c \d""#)?.input["text"] as? String == #"a "b" $c \d"#
              && BrowserStepCommand.parse(helper + #"fill e1 """#)?.input["text"] as? String == "",
              "Its words are cut as a shell cuts them, quotes and backslashes too")
        // Read as the shell reads it: a return and its line feed, or a sign with an accent on it, are one Character to Swift.
        for sneaked in [helper + "click e1\r\nmake", helper + "click e1;\u{301}make", helper + "click e1&\u{FE0F} make", helper + "fill e1 'x'\u{301};make", helper + "click e1 \u{0}x",
                        helper + "text >\u{301}x", helper + "open \"`\u{301}make`\"", helper + "open \"$\u{301}HOME\"", helper + "click e1\\\nmake", helper + "fill e1 'a\nb'"] {
            check(BrowserStepCommand.parse(sneaked) == nil, "\(sneaked.debugDescription) is no plain step")
        }
        // What the app lets through without a card has to be a step for certain.
        func certain(_ name: String, _ input: [String: Any]?) -> Bool { ChatMCPTool.certain(name, input: input) }
        let goose = "shellstar-browser: browser open · http://127.0.0.1:18591/sub"
        check(certain("mcp__shellstar_browser_browser_open", ["url": "http://a"]) && certain("shellstar-browser__browser_snapshot", nil) && certain(goose, ["url": "http://a"])
              && certain("shellstar-browser: browser clear data", nil) && certain("bash", ["command": helper + "click e1"]),
              "A step in the browser is, by its tool, Goose's title for a subagent's, or the command of the skill")
        check(!certain("mcp__shellstar_browser_browser_open http://a; make", nil) && !certain("mcp__shellstar_browser_browser_open; make", ["command": "mcp__shellstar_browser_browser_open; make"])
              && !certain("shellstar-browser__browser_open", ["command": "make"]) && !certain("shellstar-browser__browser_open", ["url": "http://a", "script": "make"])
              && !certain(goose, nil) && !certain("shellstar-browser: browser open; make", nil) && !certain("shellstar-browser: browser jump", nil),
              "A title that only begins like one, or a call with other arguments, is not")
        check(!certain("bash", ["command": "shellstar-browser click e1"]) && !certain("bash", ["command": "'$SHELLSTAR_BROWSER_HELPER' click e1"]) && !certain("bash", ["command": "\\$SHELLSTAR_BROWSER_HELPER click e1"])
              && !certain("bash", ["command": "mcp__shellstar_browser_browser_open http://a"]) && !certain("bash", ["command": helper + "click e1; make"]) && !certain("bash", ["command": 1]) && !certain("bash", nil),
              "Nor is a command by a name that a program of the project's could have")
        check(ChatMCPTool.step(goose, input: ["url": "http://127.0.0.1:18591/sub"]) == "Open 127.0.0.1:18591/sub in the browser", "A step of a subagent of Goose's reads as one")
        check(ChatMCPTool.step("bash", input: ["command": helper + "open http://localhost:5173/"]) == "Open localhost:5173 in the browser"
              && ChatMCPTool.step("bash", input: ["command": "make"]) == nil && ChatMCPTool.step("mcp__github__list", input: nil) == nil,
              "A card asks about the step, and about nothing else in these words")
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
        // A turn stopped before it said anything still ends with its footer, which says it was stopped (QA round 3, L8).
        var stopped = ChatTranscript(session: ChatSession(id: "s", harness: "claude", folder: "/p", model: large, permission: .ask))
        stopped.apply(.turnStarted(id: "s1"))
        stopped.apply(.user(id: "su1", ChatUserMessage(text: "Write a long story")))
        stopped.apply(.turnEnded(.cancelled, usage: nil))
        stopped.apply(.turnStarted(id: "s2"))
        stopped.apply(.user(id: "su2", ChatUserMessage(text: "Again")))
        stopped.apply(.text(id: "sa2", "Once upon"))
        stopped.apply(.turnEnded(.cancelled, usage: nil))
        let ends = ChatBlock.of(stopped.turns).compactMap { block -> String? in if case .footer(let turn, let words) = block { turn + ":" + words } else { nil } }
        check(ends == ["s1:", "s2:Once upon"], "A stopped turn ends with its footer, words or not: \(ends)")
        // A call an agent names by its title alone says the title once (QA round 3, L5: OpenCode's "2 todos 2 todos").
        check(ChatToolWords.verb(ChatToolCall(name: "2 todos", kind: .other, title: "2 todos", status: .done)) == "Tool"
              && ChatToolWords.verb(ChatToolCall(name: "mcp__shop__orders", kind: .other, title: "shop: orders", status: .done)) == "orders",
              "A nameless call's row says Tool before its title, and a named one its name")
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
        let tale = (1 ... 100).map { "Line \($0)" + ($0 == 3 || $0 == 98 ? " zebra" : "") }.joined(separator: "\n")
        func part(_ index: Int, _ texts: [String]) -> CGFloat { ChatFinding.part(of: index, "zebra", in: texts.map { ChatFinding.Piece(text: $0) }) }
        let places = [part(0, [tale]), part(1, [tale]), part(1, ["zebra", tale]), part(9, [tale])]
        check(abs(places[0] - 0.025) < 0.001 && abs(places[1] - 0.975) < 0.001 && places[2] < 0.05 && places[3] == 0.5, "In a long reply find goes to where the match is: \(places)")
        // 120 items of a list, each with room under it, and then 250 lines of code, which stand close.
        let uneven = ChatText(text: (1 ... 120).map { "- Item \($0)" }.joined(separator: "\n") + "\n- zebra\n\n```\n" + (1 ... 250).map { "line \($0)" }.joined(separator: "\n") + "\nzebra\n```", streaming: false)
        let long = ChatFinding.pieces(.text(ChatItem(id: "l", content: .assistant(uneven)), uneven)), ends = [0, 1].map { ChatFinding.part(of: $0, "zebra", in: long) }
        check(long.map(\.text) == ChatFinding.texts(.text(ChatItem(id: "l", content: .assistant(uneven)), uneven)) && abs(ends[0] - 0.435) < 0.02 && ends[1] > 0.99, "also where a list and code follow each other: \(ends)")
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

    /// The main thread's own time for some work, in milliseconds.
    @MainActor private static func spent(_ work: () -> Void) -> Double {
        let from = clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID)
        work()
        return Double(clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID) - from) / 1_000_000
    }
    /// An answer is read anew with each piece that comes, on the main thread. One that is a single long block of code takes time by its
    /// length, not by its length's square.
    @MainActor static func chatLongCode() {
        let lines = (0 ..< 20_000).map { "    let value\($0) = row[\($0 % 7)] * 3" }
        func answer(_ count: Int) -> String { "```swift\n" + lines.prefix(count).joined(separator: "\n") }
        func read(_ text: String, _ times: Int = 3) -> Double { (0 ..< times).map { _ in spent { _ = ChatMarkdown.segments(text) } }.min() ?? 0 }
        let short = read(answer(2_500)), long = read(answer(20_000)), pieces = (1 ... 20).map { read(answer($0 * 1_000), 1) }
        print("LONG CODE 2,500 lines \(Int(short)) ms, 20,000 lines \(Int(long)) ms, in twenty pieces \(Int(pieces.reduce(0, +))) ms, the last \(Int(pieces.last ?? 0)) ms")
        guard case .code(let code, "swift")? = ChatMarkdown.segments(answer(20_000) + "\n```").first?.first?.kind else { return check(false, "A long block of code is one") }
        check(code == lines.joined(separator: "\n"), "Of 20,000 lines of code none is lost")
        // By the square it was sixty times as long. A slower core in the middle can make three times of eight.
        check(long < short * 24, "Eight times the lines take about eight times as long to read: \(short) ms and \(long) ms")
    }

    static func chatConversationProse() {
        let segments = ChatMarkdown.segments("# Title\n\nA paragraph.\n\n- one\n- two\n\n```\ncode\n```\n\n1. first\n\n---\n\n> quoted")
        let kinds = segments.map { segment -> String in
            guard case .alone(let block) = segment else { return if case .prose(let blocks) = segment { "prose \(blocks.count)" } else { "" } }
            return switch block.kind { case .code: "code"; case .table: "table"; case .rule: "rule"; default: "" }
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
              && ChatApprovalWords.planning(approval).map(ChatApprovalWords.plan) == ["Keep Planning", "Ask First", "Accept Edits"]
              && ChatApprovalWords.start(approval) == .session && ChatApprovalWords.starts(approval) == [.once, .session],
              "A plan's card offers Keep Planning, and Start in Ask First or Accept Edits, Accept Edits until another is chosen")
        var kept = approval
        kept.resolution = .chosen(.deny)
        check(ChatApprovalWords.planned(kept, feedback: " Add docs ") == "Kept planning: Add docs"
              && ChatApprovalWords.planned(kept) == "Kept planning", "A plan planned on says what the person asked for")
        var started = approval
        started.resolution = .chosen(.session)
        check(ChatApprovalWords.planned(started) == "Started on the plan, accepting edits", "A plan started on says how")

        // A card without a plan says so, and offers no start on one.
        for blank in ["", " \n\t"] {
            var bare = approval
            bare.plan = blank
            check(bare.planless && ChatApprovalWords.planTitle(bare, harness: "claude") == "Claude Code sent no plan" && ChatApprovalWords.planRefusal(bare) == "Ask for the Plan"
                  && ChatApprovalWords.planStart(bare) == "Start Anyway" && ChatApprovalWords.start(bare) == .once, "no plan: the card says that none came, and would ask before each change")
            bare.resolution = .chosen(.deny)
            check(ChatApprovalWords.planned(bare) == "Asked for the plan" && ChatApprovalWords.planned(bare, feedback: "Two steps") == "Kept planning: Two steps", "no plan: its line says what was asked for")
            bare.resolution = .chosen(.once)
            check(ChatApprovalWords.planned(bare) == "Started without a plan, asking first", "no plan: and that it was started without one")
        }
        var whole = approval
        whole.plan = "1. Test"
        check(!approval.planless && !whole.planless && ChatApprovalWords.planTitle(whole, harness: "claude") == "Start on this plan?" && ChatApprovalWords.planRefusal(whole) == "Keep Planning"
              && ChatApprovalWords.planStart(whole) == "Start" && ChatApprovalWords.start(whole) == .session, "A card with its plan is as it was")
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
              && conversation.editing?.consequence == "Sending replaces this message and the 1 after it, with their replies.",
              "Edit puts the message in the composer, and says what sending it takes back")
        let previewed = await waitFor { conversation.editing?.preview != nil }
        let askedPreview = await engine.asked.contains("preview user-1")
        check(previewed && conversation.editing?.restores == true && askedPreview,
              "The harness is asked what putting the files back would do")
        conversation.cancelEdit()
        check(conversation.editing == nil && conversation.draft == "kept words" && conversation.turns.count == 2,
              "Cancel gives the composer back what it held, and the conversation stays")
        // A draft with a file, held while an earlier message is written again.
        let note = ChatAttachment(path: "/Users/person/project/note.txt", kind: .file)
        conversation.attachments = [note]
        conversation.edit("user-2")
        _ = await waitFor { conversation.editing?.preview != nil }
        check(conversation.attachments.isEmpty, "The composer holds only the message that is written again")
        // A quit now: the message is in the conversation, what the composer held before is not.
        let held = KeptComposer(conversation)?.draft
        check(held?.text == "kept words" && held?.files.map(\.path) == [note.path], "A quit while a message is written again keeps what the composer held before")
        conversation.editing?.files = true
        conversation.draft = "Second, better"
        check(KeptComposer(conversation)?.draft.text == "kept words\n\nSecond, better", "and the new words after it")
        try await conversation.submit()
        let resent = await waitFor { await engine.asked.last == "send Second, better" }
        let rewound = await engine.asked.contains("rewind user-2 turn-2 files")
        check(resent && rewound,
              "Sending goes back to before the message, with the files as chosen, and sends the new words")
        check(await waitFor { conversation.turns.count == 2 && conversation.messages.map(\.item.id) == ["user-1", "user-3"] }
              && conversation.editing == nil,
              "The message and what came after it are gone, and the new one takes their place")
        check(conversation.draft == "kept words" && conversation.attachments == [note] && conversation.messages.last?.item.id == "user-3",
              "Once it is sent, the composer has again what it held before, its file too: \(conversation.draft)")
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
    /// What went wrong at a turn's end is a card, which takes the place of the note of the same error; the program's
    /// end is the card of the turn it ended, or one of its own.
    static func chatConversationProblems() {
        check(ChatProblem.of(.maxTokens) == .cut && ChatProblem.of(.refusal) == .refused && ChatProblem.of(.endTurn) == nil
              && ChatProblem.of(.cancelled) == nil && ChatProblem.of(.error(nil)) == .failed(nil),
              "A turn's end says its problem")
        for words in ["Prompt is too long", "Codex ran out of room in the model's context window.",
                      "This model's maximum context length is 32768 tokens", "the request exceeds the available context size"] {
            check(ChatProblem.of(.error(words)) == .tooLarge(words), "Too large for the context: " + words)
        }
        check(ChatProblem.of(.error("Overloaded")) == .failed("Overloaded"), "Another error is a failure")

        var chat = ChatTranscript(session: ChatSession(id: "s", harness: "codex", folder: "/p", model: large, permission: .ask))
        chat.apply(.turnStarted(id: "t1"))
        chat.apply(.user(id: "u1", ChatUserMessage(text: "Go")))
        chat.apply(.notice(id: "n1", ChatNote(level: .error, text: "stream disconnected\nretry later")))
        chat.apply(.turnEnded(.error("stream disconnected"), usage: nil))
        let blocks = ChatBlock.of(chat.turns)
        check(!blocks.contains { if case .notice = $0 { true } else { false } }
              && blocks.last == .problem(turn: "t1", .failed("stream disconnected\nretry later")),
              "The card takes the place of the note of the same error, with its longer words")

        chat.apply(.turnStarted(id: "t2"))
        chat.apply(.user(id: "u2", ChatUserMessage(text: "Again")))
        chat.apply(.notice(id: "n2", ChatNote(level: .error, text: "a hook failed")))
        chat.apply(.turnEnded(.maxTokens, usage: nil))
        let second = ChatBlock.placed(chat.turns).filter { $0.turn == "t2" }.map(\.block)
        check(second.contains { if case .notice = $0 { true } else { false } } && second.last == .problem(turn: "t2", .cut),
              "A reply cut at its longest keeps the notes of other things")

        let placed = ChatBlock.placed(chat.turns)
        check(ChatBlock.ending(placed, phase: .running) == placed, "A program that runs has no card")
        let stopped = ChatBlock.ending(placed, phase: .ended(error: nil))
        check(stopped.count == placed.count + 1 && stopped.last?.block == .problem(turn: ChatProblem.program, .stopped)
              && ChatProblem.stopped.words == nil && ChatBlock.ending([], phase: .ended(error: nil)).isEmpty,
              "One that went with no error says so in a line, after a conversation that has something in it")
        let gone = ChatBlock.ending(placed, phase: .ended(error: "Codex stopped (exit code 1)."))
        check(gone.count == placed.count + 1 && gone.last?.block == .problem(turn: ChatProblem.program, .exited("Codex stopped (exit code 1).")),
              "A program that went with no turn open has a card of its own at the end")
        check(ChatProblem.exited("Codex stopped (exit code 1).").title("Codex") == "Codex stopped (exit code 1)"
              && ChatProblem.exited("Codex stopped (exit code 1).").said("Codex") != nil
              && ChatProblem.exited("thread 'main' panicked\nat src/main.rs").title("Codex") == "Codex stopped"
              && ChatProblem.exited("thread 'main' panicked\nat src/main.rs").said("Codex") == nil
              && ChatProblem.cut.title("Codex") == "The reply hit the model’s length limit",
              "The card's title names the harness, and says the app's own line of how it ended once, without a well under it")
        check(["Qwen Code", "Codex", "OpenCode"].allSatisfy { ChatProblem.failed("502").title($0) == "\($0) ran into an error" }
              && ChatProblem.failed(nil).title("Goose") == "Goose ran into an error",
              "A turn that ended with an error names its harness, as a program that stopped does: \(ChatProblem.failed(nil).title("Qwen Code"))")
        chat.apply(.turnStarted(id: "t3"))
        chat.apply(.user(id: "u3", ChatUserMessage(text: "Once more")))
        chat.apply(.ended(error: "Codex stopped (exit code 1)."))
        let cut = ChatBlock.placed(chat.turns), ended = ChatBlock.ending(cut, phase: .ended(error: "Codex stopped (exit code 1)."))
        check(ended.count == cut.count && ended.last?.block == .problem(turn: "t3", .exited("Codex stopped (exit code 1).")),
              "The turn the program's end cut short says that the harness stopped")
    }

    /// The first message of a conversation that the harness never answered, because its program went, stays there with why (ChatWayTests.swift), and
    /// a later one goes back into the composer.
    static func chatConversationGiveBack() async throws {
        let engine = FakeChatEngine()
        let conversation = ChatSessionController(harness: "claude", folder: "/p", model: large, session: nil) { _ in engine }
        conversation.draft = "Fix the total"
        try await conversation.submit()
        _ = await waitFor { conversation.status == .working }
        check(conversation.draft.isEmpty && conversation.unanswered?.text == "Fix the total", "A sent message waits for its answer")
        await engine.say(.ended(error: "Claude Code stopped (exit code 1)."))
        check(await waitFor { conversation.way?.failed == "Claude Code stopped (exit code 1)." } && conversation.unanswered == nil && conversation.draft.isEmpty && conversation.turns.isEmpty,
              "The program went before it answered: the message stays in the conversation, with why")
        guard case .ended(let error)? = Optional(conversation.phase), error != nil else { return check(false, "The program's end is known") }

        let next = FakeChatEngine()
        let answered = ChatSessionController(harness: "claude", folder: "/p", model: large, session: nil) { _ in next }
        answered.draft = "Hello"
        try await answered.submit()
        _ = await waitFor { answered.status == .working }
        await next.say(.textDelta(id: "r", "Hi"))
        _ = await waitFor { answered.unanswered == nil }
        await next.say(.ended(error: "Claude Code stopped (exit code 1)."))
        _ = await waitFor { if case .ended = answered.phase { true } else { false } }
        check(answered.draft.isEmpty && answered.way == nil && answered.turns.count == 1, "A message that was answered stays in the conversation")
        let last = FakeChatEngine()
        let later = ChatSessionController(harness: "claude", folder: "/p", model: large, session: nil) { _ in last }
        later.draft = "Hello"
        try await later.submit()
        _ = await waitFor { later.status == .working }
        await last.say(.textDelta(id: "r", "Hi"), .turnEnded(.endTurn, usage: nil))
        _ = await waitFor { !later.busy }
        later.draft = "Fix the total"
        try await later.submit()
        _ = await waitFor { later.unanswered != nil && later.status == .working }
        await last.say(.ended(error: "Claude Code stopped (exit code 1)."))
        check(await waitFor { later.draft == "Fix the total" } && later.unanswered == nil, "The program went before it answered a later one: the message is back in the composer")
        await later.end()
        await conversation.end()
        await answered.end()
    }

    /// A chat that its setup keeps from starting, as OpenCode's with a configuration the app cannot read, has a card that
    /// says what is wrong and how to put it right, with nothing to Restart or open in the terminal; the next start
    /// forgets it.
    static func chatConversationSetup() async throws {
        let problem = ChatSetupProblem(title: "OpenCode can’t start", words: "OPENCODE_CONFIG_CONTENT can’t be read: it is not JSON.",
                                       advice: "Correct it, then open Shellstar again.")
        var refuse = true
        let conversation = ChatSessionController(harness: "opencode", folder: "/p", model: large, session: nil) { _ in
            if refuse { throw ChatEngineError.setup(problem) }
            return FakeChatEngine(harness: "opencode")
        }
        conversation.draft = "Hello"
        try? await conversation.submit()
        _ = await waitFor { if case .ended = conversation.phase { true } else { false } }
        let ended = ChatBlock.ending(ChatBlock.placed(conversation.said), phase: conversation.phase, setup: conversation.setup, stands: conversation.way?.why)
        check(conversation.setup == problem && ended.last?.block == .problem(turn: ChatProblem.program, .setup(problem)) && ended.count == 2
              && conversation.draft.isEmpty && conversation.way?.failed == problem.words,
              "A start its setup refused has the card of that, under the message, which stays: \(ended.map(\.block))")
        check(ChatBlock.ending([], phase: conversation.phase, setup: problem).last?.block == .problem(turn: ChatProblem.program, .setup(problem)), "and so has one that no message was sent for")
        let card = ChatProblem.setup(problem)
        check(card.title("OpenCode") == "OpenCode can’t start" && card.words == problem.words && card.prose && card.serious
              && card.said("OpenCode") == nil,
              "The setup's card has its own title, its words for Copy Error, said as a sentence rather than a program's output")
        check(ChatBlock.ending([], phase: .ended(error: "OpenCode stopped (exit code 1).")).last?.block
                == .problem(turn: ChatProblem.program, .exited("OpenCode stopped (exit code 1).")),
              "A program that went by itself keeps the card with Restart")
        refuse = false
        conversation.begin()
        check(conversation.setup == nil, "The next start forgets what kept the last one from starting")
        await conversation.end()
    }

    /// A harness that is not signed in has a card that says so in place of the error's or the stop's, with its terminal to
    /// sign in there and Try Again, which starts the harness again and sends the turn's message once more. The chat's row
    /// and its notification say it too. A key the model's server did not take is no sign-in.
    static func chatConversationSignIn() async throws {
        let said = ["Not logged in · Please run /login", "Authentication required",
                    "Authentication required: Use /auth to sign in or configure a model first.",
                    "unexpected status 401 Unauthorized: Missing bearer or basic authentication in header, url: https://api.openai.com/v1/responses",
                    "Your access token could not be refreshed. Please log out and sign in again."]
        for words in said { check(ChatProblem.of(.error(words)) == .signIn(words), "Not signed in: " + words) }
        for words in ["Invalid API key · Please run /login", "401 Unauthorized", "Overloaded", "Prompt is too long"] {
            check(!ChatProblem.signsIn(words), "No sign-in: " + words)
        }
        let card = ChatProblem.signIn("Authentication required")
        check(card.title("Copilot CLI") == "Copilot CLI needs you to sign in" && card.words == "Authentication required" && !card.prose
              && !card.serious && card.said("Copilot CLI") == nil && card.symbol == "person.crop.circle.badge.exclamationmark",
              "The card names the harness, and shows its words in a well, for Copy Error")
        check(ChatProblem.signInAdvice("claude") == "Open in Terminal and sign in there with /login, then try again."
              && ChatProblem.signInAdvice("qwen").contains("/auth") && ChatProblem.signInAdvice("copilot").contains("/login")
              && ChatProblem.signInAdvice("goose") == "Open in Terminal to sign in there, then try again.",
              "It says to sign in in the harness's terminal, with the command the harness takes there where it has one")
        check(ChatBlock.ending([], phase: .ended(error: "Authentication required")).map(\.block)
                == [.problem(turn: ChatProblem.program, .signIn("Authentication required"))]
              && ChatBlock.ending([], phase: .ended(error: "Copilot CLI stopped (exit code 1).")).last?.block
                == .problem(turn: ChatProblem.program, .exited("Copilot CLI stopped (exit code 1).")),
              "A program whose start failed for want of a sign-in has its card at the end, and one that went by itself keeps Restart's")
        let turned = ChatCall.turn(failed: true, reason: "Not logged in · Please run /login").said(of: "Claude Code")
        let stopped = ChatStop.call(code: nil, failure: "Authentication required", harness: "Copilot CLI")
        check(turned.headline == "Claude Code needs you to sign in" && turned.text == "Not logged in · Please run /login" && turned.stopped
              && stopped?.headline == "Copilot CLI needs you to sign in" && stopped?.text == "Authentication required" && stopped?.stopped == true
              && ChatStop.call(code: nil, failure: "Codex could not be started", harness: "Codex")?.headline == "Codex could not be started",
              "The row and the notification say that the harness needs a sign-in, with its words")

        // The step that comes next is the button that stands out: the terminal, and once the chat was there, Try Again.
        let left = ChatLeft(session: "s", permission: .ask, turns: [ChatTurn(id: "t1")])
        check(!ChatProblem.visited(nil, session: "s", turns: 1) && !ChatProblem.visited(nil, session: nil, turns: 0),
              "Before the terminal was opened, Open in Terminal stands out")
        check(ChatProblem.visited(left, session: "s", turns: 1), "and once the chat was there, Try Again")
        check(!ChatProblem.visited(left, session: "s", turns: 2) && !ChatProblem.visited(left, session: "other", turns: 1)
              && !ChatProblem.visited(ChatLeft(session: "s", permission: .ask), session: "s", turns: 1),
              "A turn that failed since then has Open in Terminal again; so has what another conversation, or the app's last run, left")

        let first = FakeChatEngine(), second = FakeChatEngine()
        var engines = [first, second]
        let conversation = ChatSessionController(harness: "claude", folder: "/p", model: large, session: nil) { _ in engines.removeFirst() }
        conversation.draft = "Say hello"
        try await conversation.submit()
        _ = await waitFor { conversation.status == .working }
        await first.say(.turnEnded(.error("Not logged in · Please run /login"), usage: nil))
        _ = await waitFor { conversation.turns.last?.stop != nil }
        let turn = conversation.turns.last?.id ?? "-"
        check(ChatBlock.of(conversation.turns).last == .problem(turn: turn, .signIn("Not logged in · Please run /login")) && conversation.newest(turn),
              "A turn that failed for want of a sign-in has the sign-in card: \(ChatBlock.of(conversation.turns))")
        try await conversation.signedIn(retrying: turn)
        check(await waitFor { await second.asked == ["start \(large)", "send Say hello"] } && engines.isEmpty,
              "Try Again starts the harness again, which reads its sign-in as it starts, and sends the message once more: \(await second.asked)")
        await conversation.end()

        let gone = FakeChatEngine(), next = FakeChatEngine()
        var runs = [gone, next]
        let started = ChatSessionController(harness: "copilot", folder: "/p", model: large, session: nil) { _ in runs.removeFirst() }
        started.draft = "Say hello"
        try await started.submit()
        _ = await waitFor { started.status == .working }
        await gone.say(.ended(error: "Authentication required"))
        _ = await waitFor { if case .ended = started.phase { true } else { false } }
        check(started.draft.isEmpty && started.way?.failed == "Authentication required", "The message the harness could not take stays in the conversation")
        started.tryAgain()
        check(await waitFor { await next.asked == ["start \(large)", "send Say hello"] } && started.draft.isEmpty,
              "Try Again on a program that went starts it again and sends the message: \(await next.asked)")
        await started.end()
    }

    /// The approval card's answers: the app's for Claude Code and Codex, the harness's own by their labels for ACP's,
    /// none of them folded into another.
    static func chatConversationAnswers() {
        let claude = ChatApproval(tool: nil, kind: .execute, summary: "Run ls", options: [.once, .session, .always, .deny])
        let made = ChatApprovalWords.answers(claude, harness: "claude")
        check(made.deny?.title == "Deny" && made.buttons.map(\.title) == ["Allow Commands Like This in This Project", "Allow Once"]
              && made.more.map(\.title) == ["Allow Commands Like This for This Chat"] && made.once?.option == .once && made.remembered?.option == .always,
              "Claude Code's card: Deny, its rule and Allow Once, this chat in the menu")
        let codex = ChatApprovalWords.answers(claude, harness: "codex")
        check(codex.buttons.map(\.option) == [.session, .once] && codex.more.map(\.option) == [.always] && codex.remembered?.option == .session,
              "Codex's card remembers for this chat")
        var pi = ChatApproval(tool: nil, kind: .execute, summary: "Run rm", options: [])
        pi.choices = [ChatApprovalChoice(id: "allow", label: "Allow", kind: .allowOnce, option: .once),
                      ChatApprovalChoice(id: "always", label: "Always allow", kind: .allowAlways, option: .session),
                      ChatApprovalChoice(id: "reject", label: "Reject", kind: .rejectOnce, option: .deny),
                      ChatApprovalChoice(id: "never", label: "Always reject", kind: .rejectAlways, option: .deny)]
        pi.options = ChatApprovalChoice.options(pi.choices)
        let own = ChatApprovalWords.answers(pi, harness: "omp")
        check(own.deny?.id == "reject" && own.deny?.title == "Reject" && own.buttons.map(\.title) == ["Always allow", "Allow"]
              && own.more.map(\.title) == ["Always reject"] && own.once?.id == "allow",
              "An ACP agent's choices are its own words, and its second refusal is in the menu, not folded")
        var plain = ChatApproval(tool: nil, kind: .execute, summary: "Run", options: [])
        plain.choices = [ChatApprovalChoice(id: "a", label: nil, kind: .allowOnce, option: .once),
                         ChatApprovalChoice(id: "r", label: nil, kind: .rejectOnce, option: .deny)]
        plain.options = ChatApprovalChoice.options(plain.choices)
        let goose = ChatApprovalWords.answers(plain, harness: "goose")
        check(goose.buttons.map(\.title) == ["Allow Once"] && goose.deny?.title == "Deny", "A choice without words has the app's")
    }

    /// Deny with a note: Claude Code hears it as the reason; Codex as the next message once its turn is over. A
    /// subagent's approval is in the column, and names the agent.
    static func chatConversationRefusals() async throws {
        let engine = FakeChatEngine(harness: "codex")
        let conversation = ChatSessionController(harness: "codex", folder: "/p", model: large, session: nil) { _ in engine }
        conversation.draft = "Install it"
        try await conversation.submit()
        _ = await waitFor { conversation.status == .working }
        await engine.say(.approval(id: "a1", ChatApproval(tool: nil, kind: .execute, summary: "Run npm i", options: [.once, .deny])))
        _ = await waitFor { conversation.pendingApproval != nil }
        try await conversation.answer("a1", choosing: "deny", option: .deny, saying: " Use pnpm ", own: false)
        let refused = await engine.asked.contains("respond a1 deny")
        check(refused && conversation.queued.map(\.text) == ["Use pnpm"] && conversation.feedback["a1"] == "Use pnpm",
              "Codex is denied, and the note waits to go as the next message")
        await engine.say(.turnEnded(.endTurn, usage: nil))
        check(await waitFor { await engine.asked.last == "send Use pnpm" }, "The note goes once the turn is over")
        await conversation.end()

        let claude = FakeChatEngine()
        let chat = ChatSessionController(harness: "claude", folder: "/p", model: large, session: nil) { _ in claude }
        chat.draft = "Look"
        try await chat.submit()
        _ = await waitFor { chat.status == .working }
        await claude.say(.toolStarted(id: "agent-1", name: "Task", kind: .other, title: "Find the cart bug"),
                         .toolInput(id: "agent-1", #"{"description":"Find the cart bug","subagent_type":"Explore","prompt":"…"}"#),
                         .child(of: "agent-1", .approval(id: "a2", ChatApproval(tool: nil, kind: .read, summary: "Read .env", options: [.once, .deny]))))
        _ = await waitFor { chat.transcript.item("a2") != nil }
        check(ChatBlock.of(chat.turns).contains { $0.id == "a2" } && chat.asker(of: "a2") == "Explore agent: Find the cart bug",
              "A subagent's approval is in the column, and names the agent")
        try await chat.answer("a2", choosing: "deny", option: .deny, saying: "Not the secrets", own: false)
        check(await waitFor { await claude.asked.last == "respond a2 deny: Not the secrets" } && chat.queued.isEmpty,
              "Claude Code hears the note as the reason")
        await chat.end()
    }

    /// Files the conversation names open, with their lines; addresses of this Mac open beside the chat.
    static func chatConversationFiles() {
        check(ChatFiles.located("src/a.ts:42") == ("src/a.ts", 42) && ChatFiles.located("src/a.ts:42:7") == ("src/a.ts", 42)
              && ChatFiles.located("a:b").line == nil && ChatFiles.located("src/a.ts").line == nil, "A path's line is read off its end")
        check(["src/lib/cart.ts", "cart.ts", "README.md", "~/notes/x", "src/a.ts:3"].allSatisfy(ChatFiles.looksLikePath)
              && !["npm test", "total()", "https://example.com", "a=b", "v1.2", "--force", "x"].contains(where: ChatFiles.looksLikePath),
              "Inline code reads as a path only when it looks like one")
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("chat-files-\(UUID().uuidString)").path
        try? FileManager.default.createDirectory(atPath: folder + "/src", withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(atPath: folder) }
        FileManager.default.createFile(atPath: folder + "/src/x.ts", contents: Data("one\ntwo\nthree\n".utf8))
        let url = ChatFiles.resolve("src/x.ts", folder: folder)
        check(url?.path.hasSuffix("/src/x.ts") == true && ChatFiles.resolve("src/none.ts", folder: folder) == nil
              && ChatFiles.resolve(folder + "/src/x.ts", folder: "/elsewhere") != nil, "A path is a file of the project's, or an absolute one")
        if let url {
            let link = ChatFiles.link(url, line: 3)
            check(link.scheme == ChatFiles.scheme && ChatFiles.target(link)?.url.path == url.path && ChatFiles.target(link)?.line == 3,
                  "A file's link says its path and line")
            check(ChatFiles.file(URL(string: "src/x.ts:2")!, folder: folder)?.line == 2 && ChatFiles.file(URL(string: "src/no.ts")!, folder: folder) == nil
                  && ChatFiles.file(URL(string: "https://example.com")!, folder: folder) == nil,
                  "A Markdown link to a path in the project opens the file")
        }
        let linked = ChatProse.attributed([.paragraph("See `src/x.ts:2` and `npm test`.")], style: ChatProse.Style(), folder: folder)
        var links: [URL] = []
        linked.enumerateAttribute(.link, in: NSRange(location: 0, length: linked.length)) { value, _, _ in if let url = value as? URL { links.append(url) } }
        check(links.count == 1 && ChatFiles.target(links[0])?.line == 2, "Code that names a file is a link to it, at its line")
        let unlinked = ChatProse.attributed([.paragraph("See `src/x.ts`.")], style: ChatProse.Style())
        var none = 0
        unlinked.enumerateAttribute(.link, in: NSRange(location: 0, length: unlinked.length)) { value, _, _ in if value != nil { none += 1 } }
        check(none == 0, "Without the project's folder nothing is linked")
        let addresses = ChatProse.attributed([.paragraph("Open http://localhost:5173/cart or `http://127.0.0.1:8080`, or write to person@example.com.")],
                                             style: ChatProse.Style())
        var found: [String] = []
        addresses.enumerateAttribute(.link, in: NSRange(location: 0, length: addresses.length)) { value, _, _ in
            if let url = value as? URL { found.append(url.absoluteString) }
        }
        check(found == ["http://localhost:5173/cart", "http://127.0.0.1:8080", "mailto:person@example.com"],
              "Web addresses in the words and in code are links, and so are e-mail addresses")
        check(ChatFiles.local(URL(string: "http://localhost:5173/cart")!) && ChatFiles.local(URL(string: "http://127.0.0.1:8080")!)
              && ChatFiles.local(URL(string: "http://shop.localhost:3000")!) && !ChatFiles.local(URL(string: "https://example.com")!),
              "Addresses of this Mac open in the browser beside the chat")
        check(ChatFiles.lineLink("Cursor", path: "/a b/c.ts", line: 4)?.absoluteString == "cursor://file/a%20b/c.ts:4"
              && ChatFiles.lineLink("/Applications/Zed.app", path: "/c.ts", line: 9)?.absoluteString == "zed://file/c.ts:9"
              && ChatFiles.lineLink("TextEdit", path: "/c.ts", line: 1) == nil, "Editors that take a line are opened at it")
        // QA round 3: a Codex link to src/price.ts opened in QuickTime Player, as an MPEG transport stream.
        func file(_ name: String) -> URL { URL(fileURLWithPath: "/p/src/" + name) }
        check(["price.ts", "a.mts", "b.cts", "test.exs", "main.go", "lib.rs", "App.vue", "Makefile"].allSatisfy { ChatFiles.written(file($0)) && !ChatFiles.viewed(file($0)) }
              && ["logo.png", "spec.pdf", "clip.mov"].allSatisfy { ChatFiles.viewed(file($0)) && !ChatFiles.written(file($0)) }
              && !ChatFiles.written(file("notes.md")) && !ChatFiles.viewed(file("app.swift")),
              "Code goes to the editor, also code the system takes for a movie; pictures, PDFs and movies to their own apps")
        let text = ChatFiles.textApp()
        let movies = NSWorkspace.shared.urlForApplication(toOpen: file("clip.mov"))
        check(text.pathExtension == "app" && text != movies && !text.lastPathComponent.contains("QuickTime"),
              "With no editor, code opens in the Mac's app for source code or text, never the one for movies: \(text.path)")
    }

    /// Taking a change back: the lines it made are found where it says or nearest, and put back as they were.
    static func chatConversationRevert() {
        let hunk = DiffModel.Hunk(oldStart: 2, newStart: 2, lines: [
            .init(kind: .context, text: "b"), .init(kind: .removed, text: "c"), .init(kind: .added, text: "NEW"), .init(kind: .context, text: "d")])
        check(ChatRevert.reverted("a\nb\nNEW\nd\n", hunk) == "a\nb\nc\nd\n", "A part is put back where it was")
        check(ChatRevert.reverted("x\ny\na\nb\nNEW\nd", hunk) == "x\ny\na\nb\nc\nd", "where it is now, when lines came before it")
        check(ChatRevert.reverted("a\nb\nchanged\nd\n", hunk) == nil, "A part that has changed since is left as it is")
        let added = DiffModel.Hunk(oldStart: 1, newStart: 2, lines: [.init(kind: .context, text: "a"), .init(kind: .added, text: "z")])
        check(ChatRevert.reverted("a\nz\n", added) == "a\n", "Lines that were added go")

        // A part with no lines of its own goes back only into a file it left empty (review: High 2).
        let taken = DiffModel.Hunk(oldStart: 3, newStart: 2, lines: [.init(kind: .removed, text: "gone")])
        check(ChatRevert.reverted("#!/bin/sh\necho hi\n", taken) == nil, "Lines taken out, from where not known, are not put at the top")
        let emptied = DiffModel.Hunk(oldStart: 1, newStart: 0, lines: [.init(kind: .removed, text: "x"), .init(kind: .removed, text: "y")])
        check(ChatRevert.reverted("", emptied) == "x\ny\n", "A file the change left empty gets its lines back")
        // Unnumbered parts go back only where their lines are once (review: Medium 6).
        let retries = DiffModel.Hunk(oldStart: 1, newStart: 1, lines: [.init(kind: .removed, text: "retries = 1"), .init(kind: .added, text: "retries = 3")])
        check(ChatRevert.reverted("retries = 3\nx\nretries = 3\n", retries, numbered: false) == nil,
              "An unnumbered part whose lines are in two places is not put back in either")
        check(ChatRevert.reverted("x\nretries = 3\n", retries, numbered: false) == "x\nretries = 1\n", "and one whose lines are once is")
        do {
            _ = try ChatRevert.undo("retries = 3\nretries = 3\n", retries, numbered: false, name: "a.ts")
            check(false, "It says why")
        } catch { check((error as? ChatRevert.Failure) == .unsure("a.ts"), "It says why") }

        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("chat-revert-\(UUID().uuidString)").path
        try? FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(atPath: folder) }
        FileManager.default.createFile(atPath: folder + "/cart.ts", contents: Data("a\nb\nNEW\nd\nz\n".utf8))
        let second = DiffModel.Hunk(oldStart: 4, newStart: 4, lines: [.init(kind: .context, text: "d"), .init(kind: .added, text: "z")])
        let file = DiffModel(path: "cart.ts", hunks: [hunk, second])
        let keys = ChatRevert.keyed(file).map(\.key)
        try? ChatRevert.revert([second], of: file, folder: folder)
        check((try? String(contentsOfFile: folder + "/cart.ts", encoding: .utf8)) == "a\nb\nNEW\nd\n", "One part of a file is taken back")
        check(ChatRevert.remaining([file], reverted: [keys[1]]).first?.hunks == [hunk], "and is left out of the changes")
        try? ChatRevert.revert([hunk], of: file, folder: folder)
        check(ChatRevert.remaining([file], reverted: Set(keys)).isEmpty, "A file with no part left goes")
        do {
            try ChatRevert.revert([hunk], of: file, folder: folder)
            check(false, "A part taken back already cannot be taken back again")
        } catch {
            check((error as? ChatRevert.Failure) == .changed("cart.ts"), "A part taken back already cannot be taken back again")
        }
        // Two parts alike are two (review: Medium 11).
        let twice = DiffModel(path: "b.ts", hunks: [added, added])
        let both = ChatRevert.keyed(twice).map(\.key)
        check(Set(both).count == 2 && ChatRevert.remaining([twice], reverted: [both[0]]).first?.hunks == [added],
              "Taking back one of two parts alike leaves the other")
        check(ChatRevert.key("b.ts", added).count < 120, "A part's key is short, to be kept")

        let gone = DiffModel(path: "old.ts", hunks: [DiffModel.Hunk(oldStart: 1, newStart: 0, lines: [.init(kind: .removed, text: "kept")])], deleted: true)
        try? ChatRevert.revert(gone.hunks, of: gone, folder: folder, whole: true)
        check((try? String(contentsOfFile: folder + "/old.ts", encoding: .utf8)) == "kept\n", "A file the chat deleted is written again")
        // A deleted file that is there again is left as it is (review: High 2).
        FileManager.default.createFile(atPath: folder + "/again.ts", contents: Data("new\n".utf8))
        let again = DiffModel(path: "again.ts", hunks: gone.hunks, deleted: true)
        do {
            try ChatRevert.revert(again.hunks, of: again, folder: folder, whole: true)
            check(false, "A deleted file that is there again keeps what it holds")
        } catch {
            check((error as? ChatRevert.Failure) == .changed("again.ts")
                  && (try? String(contentsOfFile: folder + "/again.ts", encoding: .utf8)) == "new\n",
                  "A deleted file that is there again keeps what it holds")
        }
        // A file made and deleted in the chat has nothing to put back (review: Low 15).
        let fleeting = DiffModel(path: "tmp.ts", hunks: [DiffModel.Hunk(oldStart: 0, newStart: 1, lines: [.init(kind: .added, text: "t")])],
                                 created: true, deleted: true)
        check((try? ChatRevert.revert(fleeting.hunks, of: fleeting, folder: folder, whole: true)) != nil, "A file made and deleted again leaves Review")

        // The Trash only for a file the chat made, that holds only what it made and is no older than the chat, inside
        // the chat's folder (review: High 3).
        FileManager.default.createFile(atPath: folder + "/made.ts", contents: Data("one\ntwo\n".utf8))
        let made = DiffModel.writing("one\ntwo\n", path: "made.ts")
        func failure(_ work: () throws -> Void) -> ChatRevert.Failure? {
            do { try work(); return nil } catch { return error as? ChatRevert.Failure }
        }
        check(failure { try ChatRevert.revert(made.hunks, of: made, folder: folder, whole: true, since: nil) } == .older("made.ts")
              && FileManager.default.fileExists(atPath: folder + "/made.ts"), "A file whose age against the chat is not known stays")
        check(failure { try ChatRevert.revert(made.hunks, of: made, folder: folder, whole: true, since: Date().addingTimeInterval(3600)) } == .older("made.ts")
              && FileManager.default.fileExists(atPath: folder + "/made.ts"), "A file older than the chat stays")
        FileManager.default.createFile(atPath: folder + "/grown.ts", contents: Data("one\ntwo\nmine\n".utf8))
        let grown = DiffModel.writing("one\ntwo\n", path: "grown.ts")
        check(failure { try ChatRevert.revert(grown.hunks, of: grown, folder: folder, whole: true, since: .distantPast) } == .changed("grown.ts")
              && FileManager.default.fileExists(atPath: folder + "/grown.ts"), "A made file with more in it than the chat put there stays")
        check(failure { try ChatRevert.revert(made.hunks, of: made, folder: folder, whole: true, since: .distantPast) } == nil
              && !FileManager.default.fileExists(atPath: folder + "/made.ts"), "A file the chat made, as it made it, goes to the Trash")
        var overwritten = DiffModel.writing("new readme\n", path: "README.md")
        overwritten.created = false
        FileManager.default.createFile(atPath: folder + "/README.md", contents: Data("new readme\n".utf8))
        check(failure { try ChatRevert.revert(overwritten.hunks, of: overwritten, folder: folder, whole: true, since: .distantPast) } == .overwritten("README.md")
              && (try? String(contentsOfFile: folder + "/README.md", encoding: .utf8)) == "new readme\n",
              "A file written over whole, its old text not known, is neither emptied nor trashed")
        // As the harness says it, with an edit after it: the file put together from both is still one written over.
        let said = DiffModel.writing("new readme\n", path: "README.md", existed: nil)
        let merged = ChatChanges.merged([said, DiffModel.replacing("new readme", with: "newer readme", path: "README.md", line: 1)])
        check(said.overwritten && merged.count == 1 && merged[0].overwritten
              && failure { try ChatRevert.revert(merged[0].hunks, of: merged[0], folder: folder) } == .overwritten("README.md")
              && (try? String(contentsOfFile: folder + "/README.md", encoding: .utf8)) == "new readme\n",
              "A file the harness says it wrote over stays, also after an edit on top")
        // A file the chat moved goes back to where it was, with its lines, and only where nothing is there since
        // (review of 21 December: Low 1).
        FileManager.default.createFile(atPath: folder + "/new.ts", contents: Data("a\nB\n".utf8))
        var moved = DiffModel.replacing("a\nb\n", with: "a\nB\n", path: "new.ts", line: 1)
        moved.oldPath = "lib/old.ts"
        check(failure { try ChatRevert.revert(moved.hunks, of: moved, folder: folder, whole: true) } == nil
              && (try? String(contentsOfFile: folder + "/lib/old.ts", encoding: .utf8)) == "a\nb\n"
              && !FileManager.default.fileExists(atPath: folder + "/new.ts"), "A file the chat moved goes back to where it was, as it was")
        FileManager.default.createFile(atPath: folder + "/new.ts", contents: Data("a\n".utf8))
        let renamed = DiffModel(path: "new.ts", oldPath: "lib/old.ts")
        check(failure { try ChatRevert.revert([], of: renamed, folder: folder, whole: true) } == .taken("old.ts")
              && FileManager.default.fileExists(atPath: folder + "/new.ts"), "It stays where another file is there")
        try? FileManager.default.removeItem(atPath: folder + "/lib/old.ts")
        check(failure { try ChatRevert.revert([], of: renamed, folder: folder, whole: true) } == nil
              && FileManager.default.fileExists(atPath: folder + "/lib/old.ts"), "One that was only moved goes back too")
        let outside = FileManager.default.temporaryDirectory.appendingPathComponent("chat-outside-\(UUID().uuidString).txt").path
        FileManager.default.createFile(atPath: outside, contents: Data("x\n".utf8))
        defer { try? FileManager.default.removeItem(atPath: outside) }
        let foreign = DiffModel.writing("x\n", path: outside)
        check(failure { try ChatRevert.revert(foreign.hunks, of: foreign, folder: folder, whole: true, since: .distantPast) } == .outside((outside as NSString).lastPathComponent)
              && FileManager.default.fileExists(atPath: outside), "A file outside the chat's folder is never put back or trashed")
    }

    /// A part whose lines are in more than one place goes back only where it is known to be the change's: another place
    /// of the same lines is never changed instead (review of 21 December: Medium 7).
    static func chatConversationRevertPlaces() {
        let body = (1 ... 40).flatMap { ["func step\($0)() {", "    retry()", "}", ""] }
        func text(_ lines: [String]) -> String { lines.joined(separator: "\n") + "\n" }
        // The change: line 82, in step21, was "    run()". Its own lines are in 40 places.
        let change = DiffModel.Hunk(oldStart: 82, newStart: 82, lines: [.init(kind: .removed, text: "    run()"), .init(kind: .added, text: "    retry()")])
        var was = body
        was[81] = "    run()"
        check(ChatRevert.reverted(text(body), change) == text(was), "Of many places alike, the one the change says is put back")
        func failure(_ text: String, places: [Int]? = nil) -> ChatRevert.Failure? {
            do { _ = try ChatRevert.undo(text, change, numbered: true, name: "a.swift", places: places); return nil } catch { return error as? ChatRevert.Failure }
        }
        let moved = ["// one", "// two"] + body
        check(failure(text(moved)) == .unsure("a.swift"), "Once lines came before it, which of them is the change's is not known, and none is changed")
        check(failure(text(body), places: [81, 85]) == .unsure("a.swift"), "Nor with two places it may be")

        // What the chat itself did to the file since is known, and where the part is with it.
        let above = DiffModel.Hunk(oldStart: 1, newStart: 1, lines: [.init(kind: .added, text: "// one"), .init(kind: .added, text: "// two"),
                                                                     .init(kind: .context, text: body[0])])
        check(ChatRevert.places([0], of: [change, above], reverted: []) == [[83]], "A part made later above it moved it down")
        check(ChatRevert.places([0], of: [change, above], reverted: [1]) == [[81]], "not once that part was taken back")
        check(ChatRevert.places([0, 1], of: [change, above], reverted: []) == [[81], [0]], "nor when it is taken back first")
        check(ChatRevert.places([1], of: [above, change], reverted: [0]) == [[81, 79]],
              "One made before it and taken back moved it up, or was gone when it was made")
        let below = DiffModel.Hunk(oldStart: 120, newStart: 120, lines: [.init(kind: .added, text: "// end")])
        check(ChatRevert.places([0], of: [change, below], reverted: []) == [[81]], "A part below it moves nothing")
        let cut = DiffModel.Hunk(oldStart: 1, newStart: 0, lines: body[0 ..< 4].map { .init(kind: .removed, text: $0) })
        check(ChatRevert.places([0], of: [change, cut], reverted: []) == [[77]], "Lines taken out above it moved it up")
        let known = ChatRevert.places([0], of: [change, above], reverted: [])[0]
        check((try? ChatRevert.undo(text(moved), change, numbered: true, name: "a.swift", places: known)) == text(["// one", "// two"] + was),
              "and so the right one of the lines alike is put back")
    }

    /// A file with Windows line ends, all or some, has its lines, shows what changed in it, and keeps its ends when a
    /// change is taken back (review of 21 December: Medium 8).
    static func chatConversationRevertEnds() {
        check(DiffModel.split("a\r\nb\nc") == ["a", "b", "c"] && DiffModel.split("a\r\n") == ["a"] && DiffModel.split("\r\n\n") == ["", ""],
              "Both kinds of line ends end a line")
        let edit = DiffModel.replacing("a\r\nb\r\nc\r\n", with: "a\r\nB\r\nc\r\n", path: "w.txt", line: 1)
        check(edit.added == 1 && edit.removed == 1 && edit.hunks.first?.lines.map(\.text) == ["a", "b", "B", "c"],
              "A change in a file with Windows line ends shows its own lines")
        let git = DiffModel.parse("--- a/w.txt\n+++ b/w.txt\n@@ -1,3 +1,3 @@\n a\r\n-b\r\n+B\r\n c\r\n")
        check(git.count == 1 && git[0].hunks == edit.hunks, "as it does from a diff")

        // As Claude Code gives a change, whose lines do not say how they end.
        let hunk = DiffModel.Hunk(oldStart: 1, newStart: 1, lines: [.init(kind: .context, text: "a"), .init(kind: .removed, text: "b"),
                                                                    .init(kind: .removed, text: "b2"), .init(kind: .added, text: "B"), .init(kind: .context, text: "c")])
        check(ChatRevert.reverted("a\r\nB\r\nc\r\n", hunk) == "a\r\nb\r\nb2\r\nc\r\n", "It goes back into a file with Windows line ends, with those")
        check(ChatRevert.reverted("a\nB\r\nc\nd\r\n", hunk) == "a\nb\r\nb2\r\nc\nd\r\n", "and into one with some, whose other lines keep theirs")
        check(ChatRevert.reverted("a\r\nB\r\nc", hunk) == "a\r\nb\r\nb2\r\nc", "and the last line stays without an end")
        // As Codex writes a change into such a file: the new line with a plain end, the old one known to have had the other.
        let codex = DiffModel.parse("@@ -1,3 +1,3 @@\n a\r\n-b\r\n+B\n c\r\n", path: "w.txt")
        check(codex.first.flatMap { ChatRevert.reverted("a\r\nB\nc\r\n", $0.hunks[0]) } == "a\r\nb\r\nc\r\n",
              "A line that lost its Windows end has it again")
        // The whole file made plain since: no line comes back with an end the file no longer has.
        check(ChatRevert.reverted("a\nB\nc\nd\n", edit.hunks[0]) == "a\nb\nc\nd\n", "A file whose ends were all made plain stays so")
        let gone = DiffModel.replacing("a\r\nb\r\n", with: "", path: "w.txt", line: 1)
        check(gone.hunks.first.flatMap { ChatRevert.reverted("", $0) } == "a\r\nb\r\n", "A file the change emptied has its lines again with their ends")
    }

    /// A change taken back through a link stays behind the link, and the file keeps its mode and its byte order mark
    /// (review of 21 December: Medium 6, Low 2).
    static func chatConversationRevertLinks() {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("chat-revert-links-\(UUID().uuidString)").path
        try? FileManager.default.createDirectory(atPath: folder + "/real", withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(atPath: folder) }
        let bom = Data([0xEF, 0xBB, 0xBF])
        FileManager.default.createFile(atPath: folder + "/real/run.sh", contents: bom + Data("a\nB\n".utf8), attributes: [.posixPermissions: 0o755])
        try? FileManager.default.createSymbolicLink(atPath: folder + "/run.sh", withDestinationPath: "real/run.sh")
        let edit = DiffModel.replacing("a\nb\n", with: "a\nB\n", path: "run.sh", line: 1)
        try? ChatRevert.revert(edit.hunks, of: edit, folder: folder)
        check((try? FileManager.default.destinationOfSymbolicLink(atPath: folder + "/run.sh")) == "real/run.sh", "A link stays a link")
        check(FileManager.default.contents(atPath: folder + "/real/run.sh") == bom + Data("a\nb\n".utf8),
              "and the file it goes to is the one put back, with its byte order mark")
        check((try? FileManager.default.attributesOfItem(atPath: folder + "/real/run.sh"))?[.posixPermissions] as? Int == 0o755, "which can still be run")
    }

    /// A file taken back whole and then changed again shows its new changes, in Review and over the composer, and they
    /// can be taken back too, also when they are the same as before (review of 21 December: High 1).
    static func chatConversationRevertAgain() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("chat-revert-again-\(UUID().uuidString)").path
        try? FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(atPath: folder) }
        let path = folder + "/cart.ts"
        func disk(_ text: String) { FileManager.default.createFile(atPath: path, contents: Data(text.utf8)) }
        func held() -> String? { try? String(contentsOfFile: path, encoding: .utf8) }
        let engine = FakeChatEngine()
        let conversation = ChatSessionController(harness: "claude", folder: folder, model: large, session: nil) { _ in engine }
        func turn(_ number: Int, _ edits: [DiffModel], ends: Bool = true) async throws {
            try await conversation.send("Change \(number)")
            for (index, edit) in edits.enumerated() {
                let id = "edit-\(number)-\(index)"
                await engine.say(.toolStarted(id: id, name: "Edit", kind: .edit, title: "cart.ts"))
                await engine.say(.toolUpdated(id: id, ChatToolUpdate(diffs: [edit])))
                await engine.say(.toolFinished(id: id, output: "", failed: false))
            }
            if ends { await engine.say(.turnEnded(.endTurn, usage: nil)) }
            _ = await waitFor { conversation.chatDiff.first?.hunks.count ?? 0 >= number && (conversation.status == .idle) == ends }
        }
        disk("a\nB\nc\n")
        let edit = DiffModel.replacing("a\nb\nc\n", with: "a\nB\nc\n", path: path, line: 1)
        try await turn(1, [edit])
        guard let file = conversation.standing.first else { return check(false, "Review shows the file the chat changed") }
        var moved = 0
        conversation.undo.moved = { moved += 1 }
        try conversation.revert([], of: file, whole: true)
        check(moved == 1, "A file taken back says that files moved, for the header's count")
        check(held() == "a\nb\nc\n" && conversation.standing.isEmpty, "Revert File takes the file back, and Review no longer shows it")

        // The same change again, asked for again.
        disk("a\nB\nc\n")
        try await turn(2, [edit], ends: false)
        check(conversation.standing.map(\.path) == [path] && conversation.standing.first?.hunks == edit.hunks,
              "A file changed again after it was taken back shows in Review")
        check(ChatChangesStrip.files(of: conversation).first?.hunks == edit.hunks, "and in the strip over the composer")
        await engine.say(.turnEnded(.endTurn, usage: nil))
        _ = await waitFor { conversation.status == .idle }
        if let again = conversation.standing.first { try conversation.revert([], of: again, whole: true) }
        check(held() == "a\nb\nc\n" && conversation.standing.isEmpty, "and is taken back again")

        // One made empty has no parts to go by, and still leaves.
        let empty = DiffModel(path: folder + "/empty.ts", created: true)
        check(ChatRevert.remaining([empty], reverted: [ChatRevert.whole(empty.path)]).isEmpty, "A file made empty goes by its name")
        await conversation.end()
    }

    /// A turn's card of changes, and the line that says what a turn does (review of 21 December).
    private static func chatConversationCards() {
        func edit(_ path: String) -> DiffModel { DiffModel.replacing("a", with: "b", path: path, line: 1) }
        func turn(_ id: String) -> ChatTurn {
            ChatTurn(id: id, items: [ChatItem(id: "user-" + id, content: .user(ChatUserMessage(text: "Change them")))], stop: .endTurn,
                     diffs: [edit("/p/one.ts"), edit("/p/two.ts")])
        }
        let turns = [turn("t1"), turn("t2")], kept = ChatBlock.Kept()
        func cards(_ reverted: Set<String>) -> [String: [String]] {
            var cards: [String: [String]] = [:]
            for block in ChatBlock.placed(turns, folder: "/p", reverted: reverted, kept: kept).map(\.block) {
                if case .changes(let turn, let files) = block { cards[turn] = files.map(\.path) }
            }
            return cards
        }
        let both = ["/p/one.ts", "/p/two.ts"], first = Set(ChatRevert.keyed(edit("/p/one.ts")).map(\.key))
        check(cards([]) == ["t1": both, "t2": both], "Each turn's card has the files it changed")
        // Taken back after the first turn, and made again the same in the second.
        for pass in 1 ... 2 {
            let shown = cards(first)
            check(shown == ["t1": ["/p/two.ts"], "t2": both], "A change taken back and made again the same is in the later turn's card, look \(pass): \(shown)")
        }

        var call = ChatToolCall(name: "Task", kind: .other, title: "Look around", input: "{}", inputState: .whole, status: .running)
        call.output = ""
        let ask = ChatItem(id: "ask", content: .approval(ChatApproval(tool: nil, kind: .execute, summary: "Run npm test", options: [.once, .deny])), parent: "task")
        let task = ChatItem(id: "task", content: .tool(call))
        check(ChatProgress.doing(ChatTurn(id: "t", items: [task])) == "Working" && ChatProgress.doing(ChatTurn(id: "t", items: [task, ask])) == "Waiting for you",
              "A turn whose subagent asks waits for the person, as its card does")
    }

    /// The counts a test runner prints are found in time that grows with the output, also in one that is a long number.
    private static func chatConversationCounts() {
        check(ChatToolSummary.tests("Tests  3 failed | 12 passed (15)")?.text == "3 failed" && ChatToolSummary.tests("ok\n0 failed\n12 passed\n")?.text == "12 passed"
              && ChatToolSummary.tests("it failed") == nil && ChatToolSummary.tests("a failed\n7 passed")?.text == "7 passed",
              "A test run's row says how many failed, or passed")
        let text = "3 failed, then 12 passed\nx 4 failed"
        check(ChatToolSummary.counts(of: "failed", in: text).map { String(text[$0]) } == ["3 failed", "4 failed"]
              && ChatToolSummary.counts(of: "passed", in: text).map { String(text[$0]) } == ["12 passed"], "each where it stands")
        let styled = ChatOutputView.styled(text)
        let coloured = styled.runs.filter { $0.foregroundColor != nil }.map { String(styled[$0.range].characters) }
        check(coloured == ["3 failed", "12 passed", "4 failed"], "and those words are coloured, no others: \(coloured)")
        // The thread's own time, so that a busy Mac says nothing. The old way took 27 seconds here.
        func spent() -> Double { var now = timespec(); clock_gettime(CLOCK_THREAD_CPUTIME_ID, &now); return Double(now.tv_sec) + Double(now.tv_nsec) / 1e9 }
        let digits = String(repeating: "7", count: 20_000), before = spent()
        check(ChatToolSummary.tests(digits) == nil, "A long number is no count")
        _ = ChatOutputView.styled(digits + " failed")
        check(spent() - before < 3, "and costs no time to speak of: \(spent() - before) s")
    }

    /// What was on its way when a program goes comes back to the composer: a message sent with Send Now whose turn was
    /// still being stopped, and the one the harness had not answered, with what waited behind it (review of 21 December:
    /// Medium 3, Low 4). The first message of a new chat stands in the conversation instead, with a card.
    private static func chatConversationEnds() async throws {
        func ends(_ error: String?, new: Bool = false, _ prepare: @MainActor (ChatSessionController) -> Void) async throws -> ChatSessionController {
            let engine = FakeChatEngine()
            let conversation = ChatSessionController(harness: "claude", folder: "/p", model: large, session: new ? nil : "5c0d8e2a-1b3f-4c6d-8e9f-0a1b2c3d4e76") { _ in engine }
            conversation.draft = "First"
            try await conversation.submit()
            _ = await waitFor { conversation.status == .working }
            prepare(conversation)
            await engine.say(.ended(error: error))
            _ = await waitFor { if case .ended = conversation.phase { true } else { false } }
            return conversation
        }
        let jumped = try await ends(nil) { conversation in
            conversation.jumping = ChatQueuedMessage(text: "Now this")
            conversation.queued = [ChatQueuedMessage(text: "Later that")]
        }
        check(jumped.jumping == nil && jumped.queued.isEmpty && jumped.draft == "First\n\nNow this\n\nLater that",
              "A message sent with Send Now comes back when the program goes, before the queue and after the one it was to follow: \(jumped.draft)")
        let crashed = try await ends("It crashed") { $0.queued = [ChatQueuedMessage(text: "Second")] }
        check(crashed.draft == "First\n\nSecond", "After a crash the unanswered message comes back with the queue behind it: \(crashed.draft)")
        for error in [nil, "It crashed"] {
            let begun = try await ends(error, new: true) { conversation in
                conversation.jumping = ChatQueuedMessage(text: "Now this")
                conversation.queued = [ChatQueuedMessage(text: "Later that")]
            }
            check(begun.jumping == nil && begun.draft == "Now this\n\nLater that" && begun.queued.map(\.text) == ["First"] && begun.way?.one.text == "First" && begun.way?.failed != nil,
                  "The first message of a new chat stands with its card, and only the others come back: \(begun.draft), \(begun.queued.map(\.text)), \(begun.way?.failed ?? "no card")")
        }
        let written = try await ends("It crashed") { conversation in
            conversation.queued = [ChatQueuedMessage(text: "Second")]
            conversation.draft = "Being written"
        }
        check(written.draft == "Second\n\nBeing written", "but not into what the person writes: \(written.draft)")
    }

    /// Messages that waited when the app quit, or when the chat went to its terminal, wait for the person: the queue says
    /// so, nothing sends them, and Send keeps their order (live checks of 22 December).
    private static func chatConversationRests() async throws {
        func restored(_ engine: FakeChatEngine, draft: String = "") async throws -> ChatSessionController {
            let before = ChatSessionController(harness: "claude", folder: "/p", model: large, session: nil) { _ in FakeChatEngine() }
            before.queued = [ChatQueuedMessage(text: "First"), ChatQueuedMessage(text: "Second")]
            before.draft = draft
            let conversation = ChatSessionController(harness: "claude", folder: "/p", model: large, session: nil) { _ in engine }
            KeptComposer(before)?.restore(into: conversation)
            return conversation
        }
        func sent(_ engine: FakeChatEngine) async -> [String] { await engine.asked.filter { $0.hasPrefix("send") } }
        check(ChatQueuedRow.resting(1) == "Not sent yet" && ChatQueuedRow.resting(3) == "3 not sent yet", "The queue says that its messages are not sent yet")

        // With nothing running, and once the program runs, as after the terminal and back.
        let engine = FakeChatEngine(), conversation = try await restored(engine, draft: "Third")
        check(conversation.resting && conversation.queued.count == 2, "After a quit the queue waits for the person")
        conversation.begin()
        _ = await waitFor { conversation.status == .idle }
        try? await Task.sleep(for: .milliseconds(100))
        let early = await sent(engine)
        check(conversation.resting && early.isEmpty, "also once the harness runs, and nothing goes by itself: \(early)")
        try await conversation.submit()
        check(await waitFor { await sent(engine) == ["send First\n\nSecond\n\nThird"] } && conversation.queued.isEmpty && conversation.draft.isEmpty,
              "A message sent then goes behind them, in one with them: \(await sent(engine))")
        await conversation.end()

        let other = FakeChatEngine(), second = try await restored(other)
        second.sendResting()
        check(await waitFor { await sent(other) == ["send First\n\nSecond"] } && !second.resting && second.queued.isEmpty,
              "Send starts the harness and sends them in their order: \(await sent(other))")
        await second.end()

        // One of them sent alone takes none of the others along.
        let third = FakeChatEngine(), alone = try await restored(third)
        if let last = alone.queued.last { try await alone.sendNow(last.id) }
        _ = await waitFor { alone.status == .working }
        await third.say(.turnEnded(.endTurn, usage: nil))
        _ = await waitFor { alone.status == .idle }
        try? await Task.sleep(for: .milliseconds(100))
        let went = await sent(third)
        check(went == ["send Second"] && alone.queued.map(\.text) == ["First"] && alone.resting, "Send Now on one leaves the other where it waits: \(went)")
        await alone.end()
    }

    /// The approval card's keys: ⌘↩ allows once, never for good; Esc denies once, never for good; and once a note is
    /// written, ⌘↩ denies with it and nothing allows by a key (review: High 1, Low 14).
    static func chatConversationCardKeys() {
        let claude = ChatApprovalWords.answers(ChatApproval(tool: nil, kind: .execute, summary: "Run", options: [.once, .session, .always, .deny]), harness: "claude")
        guard let deny = claude.deny, let once = claude.once, let remembered = claude.remembered else { return check(false, "Claude Code's card has its answers") }
        func key(_ answer: ChatApprovalWords.Answer, note: String = "", first: Bool = true, finding: Bool = false) -> ChatCardKey {
            ChatApprovalWords.key(answer, of: claude, first: first, note: note, finding: finding)
        }
        check(key(once) == .command && key(remembered) == .optionCommand && key(deny) == .escape, "The first card's keys")
        check(key(deny, note: "Use the test database") == .command && key(once, note: "Use the test database") == .none
              && key(remembered, note: "Use the test database") == .none, "With a note, ⌘↩ denies with it and nothing allows")
        check(key(once, first: false) == .none && key(deny, finding: true) == .none, "Only the first card, and Esc is find's while its bar is up")

        let always = ChatApprovalChoice(id: "always", label: "Always allow", kind: .allowAlways, option: .session)
        let rejectAlways = ChatApprovalChoice(id: "never", label: "Always reject", kind: .rejectAlways, option: .deny)
        let rejectOnce = ChatApprovalChoice(id: "no", label: "Reject", kind: .rejectOnce, option: .deny)
        var lone = ChatApproval(tool: nil, kind: .execute, summary: "Run", options: [.session, .deny])
        lone.choices = [always, rejectAlways]
        let forGood = ChatApprovalWords.answers(lone, harness: "goose")
        check(forGood.once == nil && forGood.buttons.allSatisfy { ChatApprovalWords.key($0, of: forGood, first: true, note: "", finding: false) != .command },
              "⌘↩ never allows for good")
        check(forGood.deny?.id == "never" && ChatApprovalWords.key(forGood.deny!, of: forGood, first: true, note: "", finding: false) == .none,
              "Esc never refuses for good")
        lone.choices = [always, rejectAlways, rejectOnce]
        let both = ChatApprovalWords.answers(lone, harness: "omp")
        check(both.deny?.id == "no" && both.more.contains { $0.id == "never" }, "Deny is the refusal for this once, the other one in the menu")

        check(ChatApprovalWords.planKey(.session, first: true, feedback: "", finding: false) == .command
              && ChatApprovalWords.planKey(.once, first: true, feedback: "", finding: false) == .command
              && ChatApprovalWords.planKey(.deny, first: true, feedback: "", finding: false) == .escape, "A plan's keys")
        check(ChatApprovalWords.planKey(.session, first: true, feedback: "", finding: false, planless: true) == .none
              && ChatApprovalWords.planKey(.once, first: true, feedback: "", finding: false, planless: true) == .none
              && ChatApprovalWords.planKey(.deny, first: true, feedback: "", finding: false, planless: true) == .escape
              && ChatApprovalWords.planKey(.deny, first: true, feedback: "Smaller steps", finding: false, planless: true) == .command, "no plan: nothing starts by a key, and saying no is as it was")
        check(ChatApprovalWords.planKey(.deny, first: true, feedback: "Smaller steps", finding: false) == .command
              && ChatApprovalWords.planKey(.once, first: true, feedback: "Smaller steps", finding: false) == .none
              && ChatApprovalWords.planKey(.session, first: true, feedback: "Smaller steps", finding: false) == .none,
              "With what to change written, ⌘↩ keeps planning with it and nothing starts on the plan")
    }

    /// What the person wrote instead of a refused call reaches the harness as the next message, Pi's too, also when the
    /// refusal ended the turn.
    static func chatConversationInstead() async throws {
        for stop in [ChatTurn.Stop.endTurn, .cancelled] {
            let engine = FakeChatEngine(harness: "pi")
            let conversation = ChatSessionController(harness: "pi", folder: "/p", model: large, session: nil) { _ in engine }
            conversation.draft = "Clean the build folder"
            try await conversation.submit()
            _ = await waitFor { conversation.status == .working }
            var approval = ChatApproval(tool: "call-1", kind: .execute, summary: "Run rm -rf build", options: [.once, .session, .deny])
            approval.choices = [
                ChatApprovalChoice(id: "allow_once", label: nil, kind: .allowOnce, option: .once),
                ChatApprovalChoice(id: "reject_once", label: nil, kind: .rejectOnce, option: .deny),
            ]
            await engine.say(.approval(id: "a1", approval))
            _ = await waitFor { conversation.transcript.pendingApproval != nil }
            try await conversation.answer("a1", choosing: "reject_once", option: .deny, saying: "Only delete build/cache", own: true)
            check(conversation.queued.map(\.text) == ["Only delete build/cache"], "The note waits for the turn's end")
            await engine.say(.turnEnded(stop, usage: nil))
            let asked = await waitFor { await engine.asked.contains("send Only delete build/cache") }
            check(asked && conversation.draft.isEmpty, "Pi hears the note as the next message, after a turn that " + (stop == .cancelled ? "was stopped" : "ended"))
            await conversation.end()
        }
    }

    /// What was taken back in the Review sheet, and what the harness is still to be told, are kept with the chat
    /// (review: Medium 7).
    @MainActor static func chatConversationRevertKept() {
        let conversation = ChatSessionController(harness: "claude", folder: "/p", model: large, session: nil) { _ in FakeChatEngine() }
        conversation.reverted = ["a.ts\u{1}abc#0"]
        conversation.untold = ["a.ts"]
        guard let kept = KeptComposer(conversation) else { return check(false, "A chat with something taken back is kept") }
        check(kept.reverted == ["a.ts\u{1}abc#0"] && kept.untold == ["a.ts"] && kept.sound, "with what was taken back")
        let back = ChatSessionController(harness: "claude", folder: "/p", model: large, session: nil) { _ in FakeChatEngine() }
        kept.restore(into: back)
        check(back.reverted == ["a.ts\u{1}abc#0"] && back.untold == ["a.ts"], "and it stays taken back when the chat opens again")
        let decoded = try? JSONDecoder().decode(KeptComposer.self, from: Data(#"{"draft":{"text":"Hi","files":[]},"queued":[]}"#.utf8))
        check(decoded?.reverted == nil && decoded?.draft.text == "Hi", "A composer kept before still reads")
    }

    /// Every tool call opens to its input and output as the harness gave them.
    static func chatConversationToolTabs() {
        var bash = ChatToolCall(name: "Bash", kind: .execute, title: "ls", input: #"{"description":"List","command":"ls"}"#, inputState: .whole, status: .done)
        check(ChatToolTab.tabs(bash) == [.input] && ChatToolWords.opens(bash), "A call with nothing but its input opens to it")
        bash.output = "a\nb"
        check(ChatToolTab.tabs(bash) == [.shown, .input] && ChatToolTab.shown.title(bash) == "Output", "A command shows its output, and its input")
        check(ChatToolTab.input(bash) == "{\n  \"command\" : \"ls\",\n  \"description\" : \"List\"\n}", "The input is set out over lines")
        var edit = ChatToolCall(name: "Edit", kind: .edit, title: "a.ts", input: "{}", inputState: .whole, status: .done)
        edit.diffs = [DiffModel(path: "a.ts", hunks: [])]
        check(ChatToolTab.tabs(edit) == [.shown, .input] && ChatToolTab.shown.title(edit) == "Changes", "An edit shows its changes, and its input")
        edit.output = "The file was edited."
        check(ChatToolTab.tabs(edit) == [.shown, .output, .input], "and its output where it has one, before its input")
        let writing = ChatToolCall(name: "Bash", kind: .execute, title: "", input: "{\"comm", inputState: .streaming)
        check(ChatToolTab.tabs(writing).isEmpty && !ChatToolWords.opens(writing), "A call still being written does not open")
        check(ChatToolTab.input(ChatToolCall(name: "x", kind: .other, title: "", input: "not json", inputState: .incomplete)) == "not json",
              "Input that is not JSON shows as it came")
    }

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

        // An Explore agent asks to run a command; the chat has changed files, as the strip over the composer says.
        let cartDiff = DiffModel(path: folder + "/src/lib/cart.ts", hunks: [DiffModel.Hunk(oldStart: 41, newStart: 41, lines: [
            .init(kind: .context, text: "  const discount = applyCode(subtotal, cart.code);"),
            .init(kind: .removed, text: "  return subtotal + shipping(cart);"),
            .init(kind: .added, text: "  const total = subtotal - discount + shipping(cart);"),
            .init(kind: .added, text: "  return Math.round(total * 100) / 100;")])])
        let testDiff = DiffModel(path: folder + "/src/lib/cart.test.ts", hunks: [DiffModel.Hunk(oldStart: 12, newStart: 12, lines: [
            .init(kind: .context, text: "describe('cart', () => {"),
            .init(kind: .added, text: "  it('takes WELCOME20 off the total', () => expect(total(withCode)).toBe(12.6));")])])
        // A write outside the project, in the design system beside it: on the card and in Review, marked so.
        let tokens = (folder as NSString).deletingLastPathComponent + "/design-system/tokens.css"
        let tokenDiff = DiffModel(path: tokens, hunks: [DiffModel.Hunk(oldStart: 8, newStart: 8, lines: [
            .init(kind: .context, text: ":root {"),
            .init(kind: .added, text: "  --discount: #1f7a4d;")])])
        var asking = ChatApproval(tool: "agent-bash", kind: .execute, summary: "Run npm test -- cart", options: [.once, .session, .always, .deny])
        asking.detail = "Runs the cart's tests."
        let (agent, ask, _) = chat("claude", permission: .ask, turns: [
            ("Fix the discount in the cart total.", [
                .toolStarted(id: "edit-c", name: "Edit", kind: .edit, title: "src/lib/cart.ts"),
                .toolInput(id: "edit-c", #"{"file_path":"src/lib/cart.ts"}"#),
                .toolUpdated(id: "edit-c", ChatToolUpdate(diffs: [cartDiff])),
                .toolFinished(id: "edit-c", output: "", failed: false),
                .toolStarted(id: "edit-t", name: "Edit", kind: .edit, title: "src/lib/cart.test.ts"),
                .toolUpdated(id: "edit-t", ChatToolUpdate(diffs: [testDiff])),
                .toolFinished(id: "edit-t", output: "", failed: false),
                .toolStarted(id: "edit-s", name: "Edit", kind: .edit, title: tokens),
                .toolUpdated(id: "edit-s", ChatToolUpdate(diffs: [tokenDiff])),
                .toolFinished(id: "edit-s", output: "", failed: false),
                .text(id: "fixed", "The discount comes off before the shipping now, with a test for it."), ended]),
            ("Check it with the tests.", [
                .toolStarted(id: "agent-1", name: "Task", kind: .other, title: "Run the cart tests and report"),
                .toolInput(id: "agent-1", #"{"description":"Run the cart tests and report","subagent_type":"Explore","prompt":"…"}"#),
                .child(of: "agent-1", .toolStarted(id: "agent-bash", name: "Bash", kind: .execute, title: "npm test -- cart")),
                .child(of: "agent-1", .toolInput(id: "agent-bash", #"{"command":"npm test -- cart","description":"Runs the cart's tests."}"#)),
                .child(of: "agent-1", .approval(id: "agent-ask", asking))]),
        ])
        spin { ask.pendingApproval != nil }
        ask.turnBegan = Date().addingTimeInterval(-12)
        state.show(agent)
        RunLoop.current.run(until: Date().addingTimeInterval(0.3))
        check(ask.asker(of: "agent-ask") == "Explore agent: Run the cart tests and report" && ask.standing.count == 3
              && ChatReviewSheet.parted(ask.standing, folder: folder).outside.map(\.path) == [tokens],
              "A subagent's approval names it, and Review has the chat's files, the one outside the project apart · " + suffix)
        try render(window, "ChatView-Approval-" + suffix, Self.chatViewSize)
        let review = AnyView(ChatReviewSheet(state: state, conversation: ask).frame(width: 760, height: 560))
        try render(review, "ChatPart-Review-" + suffix, CGSize(width: 760, height: 560))
        let call = ChatToolCall(name: "Bash", kind: .execute, title: "npm test -- cart",
                                input: #"{"command":"npm test -- cart","description":"Runs the cart's tests.","timeout":120000}"#,
                                inputState: .whole, status: .done)
        var ran = call
        ran.output = "✓ src/lib/cart.test.ts (12 tests) 41ms\n\nTests  12 passed (12)"
        let row = AnyView(VStack(spacing: 0) {
            ChatToolRow(conversation: ask, id: "row", call: ran, open: true, toggle: {}, start: .input)
        }
        .background(ChatColumn.card, in: RoundedRectangle(cornerRadius: 11, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 11, style: .continuous).strokeBorder(ChatColumn.line))
        .padding(20).frame(width: 720, height: 260, alignment: .top).background(ChatColumn.page))
        try render(row, "ChatPart-Input-" + suffix, CGSize(width: 720, height: 260))
        terminals.close(agent)

        // What went wrong: a reply cut at its longest, a conversation too large for the context, the program's end.
        let (failing, fail, failEngine) = chat("claude", permission: .acceptEdits, turns: [
            ("Write the release notes for 2.4.", [.text(id: "notes", "## 2.4\n\n- The cart takes discount codes.\n- Totals round to the cent."),
                                                  .turnEnded(.maxTokens, usage: nil)]),
            ("Now add every commit since 2.0.", [.turnEnded(.error("Prompt is too long: 212480 tokens > 200000 maximum"), usage: nil)]),
        ])
        spin { fail.status == .idle }
        Task { await failEngine.say(.ended(error: "Claude Code stopped (exit code 1).")) }
        spin { if case .ended = fail.phase { true } else { false } }
        state.show(failing)
        RunLoop.current.run(until: Date().addingTimeInterval(0.3))
        try render(window, "ChatView-Problems-" + suffix, Self.chatViewSize)
        terminals.close(failing)

        // Codex's plan in plan mode, and the next message after a revert in the Review sheet.
        let (codexPlanning, _, _) = chat("codex", permission: .ask, turns: [
            ("Plan how to fix the cart total with discount codes.", [
                .text(id: ChatText.planID("p1"), Self.cartPlan),
                .text(id: "m1", "Say the word and I will start on it."), ended]),
            (ChatRevert.told("Start on it, but leave the tests as they are.", files: ["src/lib/cart.test.ts"]), [
                .text(id: "m2", "Starting with `src/lib/cart.ts`."), ended]),
        ])
        state.show(codexPlanning)
        RunLoop.current.run(until: Date().addingTimeInterval(0.3))
        try render(window, "ChatView-Planned-" + suffix, Self.chatViewSize)
        terminals.close(codexPlanning)
        state.recent = [:]
        state.select(state.projects[0])
    }
}
