import Foundation

// When a step's time begins, and how one ends that never ran or that the person stopped: found by the tester of 1.0.4, in OpenCode and in
// Claude Code. SHELLSTAR_TEST_ONLY=stepends runs these alone.
extension Tests {
    @MainActor static func chatStepEnds() {
        chatStepBegins()
        chatStepUnasked()
        chatStepShutDown()
        chatStepStopped()
        chatStepsFolded()
        chatStepReason()
        windowReturns()
    }

    /// A turn's work under one line says how many of its steps failed, as the rows under it do. (Six in a browser, five failed: it said
    /// one. Eight, three failed and the last went well: it said none.)
    @MainActor private static func chatStepsFolded() {
        /// Clicks on these by name or ref, "!" before one that fails. Any other command with its arguments: "open url localhost".
        func work(_ steps: [String], names: [String: String] = [:], refused: Set<Int> = [], tool: String = "click") -> (line: ChatWork?, rows: Int) {
            var chat = ChatTranscript(session: ChatSession(id: "s", harness: "claude", folder: "/p", model: large, permission: .ask))
            chat.apply(.turnStarted(id: "turn"))
            chat.apply(.user(id: "user", ChatUserMessage(text: "Try the mouse")))
            for (at, step) in steps.enumerated() {
                let broke = step.hasPrefix("!"), words = step.drop { $0 == "!" }.split(separator: "|").map(String.init)
                let input = words.count == 1 ? ["ref": words[0]] : [words[1]: words[2]].merging(words.count > 4 ? [words[3]: words[4]] : [:]) { first, _ in first }
                chat.apply(.toolStarted(id: "b\(at)", name: "mcp__shellstar-browser__browser_" + (words.count == 1 ? tool : words[0]), kind: .other, title: "step"))
                chat.apply(.toolInput(id: "b\(at)", String(decoding: (try? JSONSerialization.data(withJSONObject: input)) ?? Data(), as: UTF8.self)))
                chat.name("b\(at)", names)
                chat.apply(.toolFinished(id: "b\(at)", output: broke ? "It is not on the page." : "Done.", failed: broke))
                if refused.contains(at) { chat.apply(.toolUpdated(id: "b\(at)", ChatToolUpdate(denied: true))) }
            }
            chat.apply(.text(id: "text", "Steps done."))
            chat.apply(.turnEnded(.endTurn, usage: nil))
            let placed = ChatRhythm.placed(ChatBlock.of(chat.turns), turn: "turn"), found = ChatWork.folded(placed)?.folded.lazy.compactMap { entry -> ChatWork? in
                if case .work(_, let work) = entry.block { work } else { nil }
            }.first
            let items = chat.turns[0].items.filter { if case .tool = $0.content { true } else { false } }
            let rows = ChatRuns.rows(items, ChatRuns.Look(folds: ChatFolds())).reduce(0) { sum, row in
                switch row.kind {
                case .line(let line): sum + (line.sort == .failed ? line.steps.count : line.failed)
                case .step(let step): sum + (step.call.status == .failed && !step.call.denied ? 1 : 0)
                default: sum
                }
            }
            return (found, rows)
        }
        let six = work(["!e6", "!Delete file", "!click|ref|e4|how|hover", "!Edit", "Rename me", "!e7"])
        check(six.line?.steps == 6 && six.line?.failed == 5 && six.rows == 5, "Five of six failed, over the rows and in them: \(six.line?.failed ?? -1), \(six.rows)")
        let eight = work(["Home", "!Nobody1", "!Nobody2", "About", "!Nobody3", "Prices", "Team", "Contact"])
        check(eight.line?.steps == 8 && eight.line?.failed == 3 && eight.rows == 3, "A click on something else puts nothing right: \(eight.line?.failed ?? -1), \(eight.rows)")
        let right = work(["!Save", "!e7", "Save", "e12", "Home"], names: ["e7": "Send", "e12": "Send"])
        check(right.line?.steps == 5 && right.line?.failed == 0 && right.rows == 2, "Where later steps put each right, on the same element, the line leaves them out: \(right.line?.failed ?? -1), \(right.rows)")
        let one = work(["!Save", "e8", "Home", "About", "Prices"], names: ["e8": "Save, beside Ann"])
        check(one.line?.failed == 0, "A name that several have is put right by one of them: \(one.line?.failed ?? -1)")
        let other = work(["!e8", "e9", "Home", "About", "Prices"], names: ["e8": "Save, beside Ann", "e9": "Save, beside Bob"])
        check(other.line?.failed == 1, "and one of them not by another: \(other.line?.failed ?? -1)")
        let kinds = work(["!click|ref|Row|how|double", "Row", "Home", "About", "press|key|Enter"])
        check(kinds.line?.failed == 1, "A click is no double-click: \(kinds.line?.failed ?? -1)")
        let sites = work(["!open|url|localhost:3000", "open|url|localhost:8080", "Home", "About", "Prices"])
        check(sites.line?.failed == 1, "and another page is not the one that didn't open: \(sites.line?.failed ?? -1)")
        let pages = work(["!open|url|localhost:3000", "open|url|localhost:3000", "!type|ref|Email|text|a", "type|ref|Email|text|b", "Home"])
        check(pages.line?.failed == 0, "The same page, and the same field whatever is typed: \(pages.line?.failed ?? -1)")
        chatCommandsFolded()
        let none = work(["Home", "!Save", "About", "Prices", "Team"], refused: [1])
        check(none.line?.failed == 0 && none.line?.denied == 1, "One the person refused is no failure: \(none.line?.failed ?? -1)")
    }

    /// A command that failed is put right by a later one of the same program or script, and not by whatever goes well after it. (Six failed, a
    /// `sleep` went well, and the folded line said nothing of the six.)
    @MainActor private static func chatCommandsFolded() {
        /// "!" before one that fails.
        func failed(_ commands: [String], name: String = "Bash") -> Int {
            let items = commands.enumerated().map { at, line in
                ChatItem(id: "c\(at)", content: .tool(ChatToolCall(name: name, kind: .execute, title: line.hasPrefix("!") ? String(line.dropFirst()) : line, inputState: .whole, status: line.hasPrefix("!") ? .failed : .done)))
            }
            return ChatFolds.failures(items).count
        }
        let six = Array(repeating: "!cat nosuch", count: 6)
        check(failed(six + ["sleep 22"]) == 6, "Six that failed are six after a command that does something else: \(failed(six + ["sleep 22"]))")
        check(failed(six + ["cat there"]) == 0, "and none after one of the same program")
        for (broke, right) in [("npm test", "npm install && npm test -- --watch=false"), ("cd /p/app && npm test 2>&1 | tail -5", "CI=1 npm run test"), ("git push", "git -C /p push origin main"),
                               ("swift build", "/usr/bin/swift build -c release"), ("./build.sh", "bash /p/build.sh --fast"), ("python3 -c 'import x; y()'", "python -c \"print(1)\""),
                               ("python tool.py a", "python3.12 tool.py b"), ("python3 -m pytest -q", "timeout 60 pytest"), ("npx tsc --noEmit", "node_modules/.bin/tsc"),
                               ("X=1; npm test", "npm test"), ("# Build it\nmake -j 8 all", "cd /p; make all"), ("docker compose up -d", "docker compose up"), ("cd nosuch", "cd there")] {
            check(failed(["!" + broke, "ls", right]) == 0, "“\(broke)” is put right by “\(right)”")
        }
        for (broke, other) in [("npm test", "npm install"), ("git push", "git status"), ("swift build", "swift --version"), ("npm run build", "npm run lint"), ("python3 a.py", "python3 b.py"),
                               ("./build.sh", "cat build.sh"), ("npm test", "echo 'npm test' && ls"), ("npm test", "ls; npm test | tail"), ("docker compose up", "docker compose down"), ("make", "make clean")] {
            check(failed(["!" + broke, other]) == 1, "“\(broke)” is not put right by “\(other)”")
        }
        check(failed(["!/bin/zsh -lc 'npm test'", "/bin/zsh -lc 'ls'"], name: "commandExecution") == 1 && failed(["!/bin/zsh -lc 'npm test'", "npm test"], name: "commandExecution") == 0,
              "The shell around Codex's commands is none of it")
    }

    /// Under several steps that failed stands why the last one did: in the browser what it said first, not the last line of the page's list.
    @MainActor private static func chatStepReason() {
        func why(_ output: String, name: String = "mcp__shellstar-browser__browser_click", names: [String: String] = [:]) -> String? {
            var call = ChatToolCall(name: name, kind: .other, title: "step", input: #"{"ref":"Nobody3"}"#, inputState: .whole, status: .failed)
            call.output = output
            call.names = names
            return ChatToolWords.why(call)
        }
        for (kind, says) in [(ChatToolCall.Kind.edit, "String to replace not found in file."), (.execute, "String: nothing like it")] {
            var call = ChatToolCall(name: "Edit", kind: kind, title: "step", input: "{}", inputState: .whole, status: .failed)
            call.output = "String to replace not found in file.\nString: nothing like it"
            check(ChatToolWords.why(call) == says, "Of an edit that failed the reason is said, not what was looked for: \(ChatToolWords.why(call) ?? "nothing")")
        }
        let list = "\nPage: Start — http://localhost:3000/\n- button \"Save\" [e6]\n- link \"Slow page\" [e7]"
        for (output, names, says) in [("Nothing on the page is called \"Nobody3\". The page as it is now:" + list, [:], "Nothing on the page is called \"Nobody3\""),
                                      ("Nothing on the page is called \"Mr. Nobody. Jr\". These come near:" + list, [:], "Nothing on the page is called \"Mr. Nobody. Jr\""),
                                      ("e6 is not on the page. Use a ref from the page as it is now:" + list, ["e6": "St. Ives"], "“St. Ives” is not on the page"),
                                      ("2 elements fit \"Save\", so nothing was done. Use the ref of the one you mean:" + list, [:], "2 elements fit \"Save\", so nothing was done"),
                                      ("The page didn't load in 10.5 seconds", [:], "The page didn't load in 10.5 seconds")] as [(String, [String: String], String)] {
            let got = why(output, names: names)
            check(got == says, "The browser's first sentence is the reason: \(got ?? "nothing")")
        }
        func under(_ outputs: [String]) -> String? {
            var chat = ChatTranscript(session: ChatSession(id: "s", harness: "claude", folder: "/p", model: large, permission: .ask))
            chat.apply(.turnStarted(id: "turn"))
            for (at, output) in outputs.enumerated() {
                chat.apply(.toolStarted(id: "b\(at)", name: "mcp__shellstar-browser__browser_click", kind: .other, title: "step"))
                chat.apply(.toolInput(id: "b\(at)", "{\"ref\":\"Nobody\(at)\"}"))
                chat.apply(.toolFinished(id: "b\(at)", output: output, failed: true))
            }
            return ChatRuns.rows(chat.turns[0].items, ChatRuns.Look(folds: ChatFolds())).lazy.compactMap { if case .line(let line) = $0.kind, line.sort == .failed { line.why } else { nil } }.first
        }
        let nobody = (0 ..< 3).map { "Nothing on the page is called \"Nobody\($0)\". The page as it is now:" + list }, undone = BrowserWire.undone(after: "browser_click")
        check(under(nobody + [undone, undone]) == "Nothing on the page is called \"Nobody2\"", "A step that wasn't done because of another is no reason: \(under(nobody + [undone, undone]) ?? "nothing")")
        check(under([undone, undone, undone]) == "Not done: browser_click, sent before it in the same turn, failed", "Where no other failed it says what it knows: \(under([undone, undone, undone]) ?? "nothing")")
        check(why("Collecting…\nNo such table", name: "mcp__db__query") == "No such table", "Of any other tool it is the last line")
    }

    /// Out of full screen a window that had grown for a pane is as wide as before.
    @MainActor private static func windowReturns() {
        let visible = CGRect(x: 0, y: 40, width: 1512, height: 900), before = CGRect(x: 60, y: 80, width: 1360, height: 698)
        check(LauncherLayout.returned(CGRect(x: 60, y: 80, width: 836, height: 698), from: before, within: visible) == before, "A window that comes back narrower gets its width again")
        check(LauncherLayout.returned(before, from: before, within: visible) == nil && LauncherLayout.returned(CGRect(x: 0, y: 40, width: 1400, height: 800), from: before, within: visible) == nil,
              "One that comes back as it was, or larger, is left alone")
        check(LauncherLayout.returned(CGRect(x: 60, y: 80, width: 836, height: 698), from: before, within: CGRect(x: 0, y: 0, width: 1280, height: 800)) == nil, "On a screen without that room it stays as macOS has it")
        check(LauncherLayout.returned(CGRect(x: 60, y: 80, width: 836, height: 698), from: before.offsetBy(dx: 300, dy: 0), within: visible)?.maxX == visible.maxX, "and none stands outside the screen")
    }

    // MARK: Its time begins as it does

    @MainActor private static func chatStepBegins() {
        func at(_ seconds: TimeInterval) -> Date { Date(timeIntervalSinceReferenceDate: seconds) }
        func calls(_ clock: ChatStepClock) {
            for id in ["save", "bo", "ann"] { clock.take(.toolStarted(id: id, name: "browser_click", kind: .other, title: id), at: at(0)) }
            clock.take(.child(of: "agent", .toolStarted(id: "agents", name: "Bash", kind: .execute, title: "npm test")), at: at(0))
            for id in ["save", "bo", "ann"] { clock.take(.toolUpdated(id: id, ChatToolUpdate(status: .running)), at: at(1)) }
            clock.take(.child(of: "agent", .toolUpdated(id: "agents", ChatToolUpdate(status: .running))), at: at(1))
            // Claude Code asks about the first once the model has written all three.
            clock.take(.toolUpdated(id: "save", ChatToolUpdate(status: .pending)), at: at(2))
            clock.take(.approval(id: "ask", ChatApproval(tool: "save", kind: .other, summary: "Click Save")), at: at(2))
        }
        let clock = ChatStepClock()
        clock.inOrder = true
        calls(clock)
        check(clock.words("bo", running: true, at: at(702)) == nil && clock.words("ann", running: true, at: at(702)) == nil,
              "A step behind one that waits for the person has no time yet: \(clock.words("bo", running: true, at: at(702)) ?? "none")")
        check(clock.words("agents", running: true, at: at(62)) == "1:01", "An agent's step has gone on meanwhile")
        // The question is said again with better words, and the time goes on standing still.
        clock.take(.approval(id: "ask", ChatApproval(tool: "save", kind: .other, summary: "Click Save in Settings")), at: at(500))
        clock.take(.toolUpdated(id: "bo", ChatToolUpdate(status: .running)), at: at(600))
        check(clock.words("bo", running: true, at: at(702)) == nil, "Nor when the harness says again that it runs")
        clock.take(.approvalResolved(id: "ask", .chosen(.once)), at: at(703))
        clock.take(.toolUpdated(id: "save", ChatToolUpdate(status: .running)), at: at(703))
        check(["save", "bo", "ann"].map { clock.words($0, running: true, at: at(711)) } == ["0:08", "0:08", "0:08"],
              "Once the person has answered, their time begins: \(["save", "bo", "ann"].map { clock.words($0, running: true, at: at(711)) ?? "none" })")
        clock.take(.toolFinished(id: "bo", output: nil, failed: false), at: at(715))
        check(clock.took["bo"] == 12, "and is right at the end: \(clock.took["bo"] ?? -1)")
        // Others run a turn's calls side by side: the second is at work while the first waits.
        let beside = ChatStepClock()
        calls(beside)
        check(beside.words("bo", running: true, at: at(62)) == "1:01", "Where calls run side by side, one that runs goes on")

        // The line at the turn's foot names the command: the time beside it is the command's, not the turn's.
        var chat = ChatTranscript(session: ChatSession(id: "s", harness: "opencode", folder: "/p", model: large, permission: .ask))
        chat.apply(.turnStarted(id: "turn"))
        chat.apply(.user(id: "user", ChatUserMessage(text: "Read this slowly")))
        chat.apply(.toolStarted(id: "sleep", name: "bash", kind: .execute, title: "sleep 25"))
        func line(_ ran: TimeInterval?) -> String {
            ChatPhaseLine.words(.of(doing: ChatProgress.doing(chat.openTurn), engine: nil, waiting: nil, crew: nil, framed: false, runs: true), turn: chat.openTurn, left: nil, elapsed: 43, ran: { $0 == "sleep" ? ran : nil }, folder: "/p")
        }
        chat.apply(.toolUpdated(id: "sleep", ChatToolUpdate(status: .running)))
        check(line(9) == "Running sleep 25 · 0:09", "Half a minute went by before the person allowed it, and the command has run for nine seconds: \(line(9))")
        check(line(2) == "Running sleep 25" && line(nil) == "Running sleep 25", "At first there is nothing to say of its time, and not the turn's: \(line(2))")
        chat.apply(.toolFinished(id: "sleep", output: "", failed: false))
        chat.apply(.textDelta(id: "text", "Done"))
        check(line(nil).hasSuffix("· 0:43"), "What is no step has the turn's: \(line(nil))")
    }

    // MARK: Asked about, never allowed, and then a quit

    @MainActor private static func chatStepUnasked() {
        let message = "Once more"
        func call(_ id: String, _ turns: [ChatTurn]) -> ChatToolCall? {
            turns.lazy.flatMap(\.items).first { $0.id == id }.flatMap { if case .tool(let call) = $0.content { call } else { nil } }
        }
        func said(_ id: String, _ turns: [ChatTurn]) -> String { call(id, turns).map { ChatToolWords.verb($0) + " " + $0.title + " " + (ChatToolSummary.of($0)?.text ?? "") } ?? "gone" }
        var chat = ChatTranscript(session: ChatSession(id: "s", harness: "opencode", folder: "/p", model: large, permission: .ask))
        chat.apply(.turnStarted(id: "turn"))
        chat.apply(.user(id: "user", ChatUserMessage(text: message)))
        chat.apply(.textDelta(id: "text", "I'll wait twice."))
        for (id, title) in [("call_test", "npm test"), ("call_sleep", "sleep 40")] {
            chat.apply(.toolStarted(id: id, name: "bash", kind: .execute, title: title))
            chat.apply(.toolUpdated(id: id, ChatToolUpdate(status: .running)))
        }
        chat.apply(.toolUpdated(id: "call_sleep", ChatToolUpdate(status: .pending)))
        chat.apply(.approval(id: "ask", ChatApproval(tool: "call_sleep", kind: .execute, summary: "Run sleep 40")))
        // The app is asked to go, with the question open: this is what it writes down.
        let written = KeptTurn.of(chat.turns), kept = (try? JSONDecoder().decode([KeptTurn].self, from: JSONEncoder().encode(written))) ?? []
        check(kept.count == 1 && kept == written && kept.allSatisfy(\.sound), "A quit keeps that a question was open: \(written.count)")

        // OpenCode's records have the call as one that runs, when its program ended at once.
        func records(_ end: (inout AcpHistory.Builder) -> Void) -> [ChatTurn] {
            var built = AcpHistory.Builder("opencode")
            built.prompt(message)
            built.text("I'll wait twice.")
            built.call("call_test", name: "bash", input: ["command": "npm test"])
            built.call("call_sleep", name: "bash", input: ["command": "sleep 40"])
            end(&built)
            var transcript = ChatTranscript(session: ChatSession(id: "s", harness: "opencode", folder: "/p", model: large, permission: .ask))
            for event in built.end() ?? [] { transcript.apply(event) }
            return transcript.turns
        }
        let sleep = "history-opencode-tool-call_sleep", test = "history-opencode-tool-call_test"
        let open = records { _ in }, again = ChatSessionController.carried(KeptTurn.turns(kept), into: open).turns
        check(said(sleep, open).hasSuffix("Stopped"), "The records alone don't know it: \(said(sleep, open))")
        check(said(sleep, again) == "Run sleep 40 Not run", "After the new start it never ran, and says so: \(said(sleep, again))")
        check(said(test, again) == "Ran npm test Stopped", "One that ran as the app went was stopped: \(said(test, again))")
        check(again.count == 1 && again[0].items.map(\.id) == open[0].items.map(\.id), "Nothing else of the turn is another: \(again.map { $0.items.map(\.id) })")
        // With a moment to end, OpenCode writes that the person said no, which they didn't.
        let refused = ChatSessionController.carried(KeptTurn.turns(kept), into: records { $0.result("call_sleep", output: "The user rejected permission to use this specific tool call.", failed: true) }).turns
        check(said(sleep, refused) == "Run sleep 40 Not run", "Nor is it denied: \(said(sleep, refused))")
        // The next quit keeps it again, and so does the one after.
        let next = KeptTurn.of(again), later = ChatSessionController.carried(KeptTurn.turns(next), into: open).turns
        check(said(sleep, later) == "Run sleep 40 Not run", "And after the next start too: \(said(sleep, later))")
        // The app went without a word and the call was allowed after what was written: the records say that it ran.
        let ran = ChatSessionController.carried(KeptTurn.turns(kept), into: records { $0.result("call_sleep", output: "", failed: false) }).turns
        check(said(sleep, ran) == "Ran sleep 40 ", "One that the records say was done is done: \(said(sleep, ran))")
        // A turn at work with no question open is no turn that ended.
        chat.apply(.approvalResolved(id: "ask", .chosen(.once)))
        chat.apply(.toolUpdated(id: "call_sleep", ChatToolUpdate(status: .running)))
        check(KeptTurn.of(chat.turns).isEmpty, "Allowed, there is nothing to keep")
    }

    /// A command that ran as Claude Code was quit was stopped. Its record says so in its own words (2.1.353), as those of a call that failed.
    @MainActor private static func chatStepShutDown() {
        func ended(_ output: String) -> String {
            func line(_ role: String, _ content: Any, _ id: String) -> Substring {
                Substring(String(decoding: try! JSONSerialization.data(withJSONObject: ["type": role, "uuid": id, "sessionId": "s", "timestamp": "2026-12-28T09:00:00.000Z", "message": ["role": role, "id": "m" + id, "content": content]]), as: UTF8.self))
            }
            var past = ChatTranscript(session: ChatSession(id: "s", harness: "claude", folder: "/p", model: large, permission: .ask))
            for event in ClaudeHistory.events([line("user", "Wait", "a"), line("assistant", [["type": "tool_use", "id": "c", "name": "Bash", "input": ["command": "sleep 60"]]], "b"),
                                               line("user", [["type": "tool_result", "tool_use_id": "c", "content": output, "is_error": true]], "d")], folder: "/p") { past.apply(event) }
            guard case .tool(let call)? = past.item("c")?.content else { return "no call" }
            return ChatToolSummary.of(call)?.text ?? "\(call.status)"
        }
        let words = "This command was cut off: it was killed while Claude Code was shutting down, so any exit code comes from the kill, not from the command. It will not be rerun automatically and may be half done."
        check(ended(words) == "Stopped" && ended("Exit code 143\nhalf a line\n" + words) == "Stopped", "A command that was cut off by a quit reads Stopped after the new start: \(ended(words))")
        check(["This command was cut off: out of memory", "Exit code 143"].allSatisfy { ended($0) != "Stopped" }, "Any other that failed has failed: \(ended("Exit code 143"))")
    }

    // MARK: Failed after the person's Stop

    @MainActor private static func chatStepStopped() {
        func says(_ harness: String, _ events: (inout ChatTranscript) -> Void) -> ChatToolSummary? {
            var chat = ChatTranscript(session: ChatSession(id: "s", harness: harness, folder: "/p", model: large, permission: .ask))
            chat.apply(.turnStarted(id: "turn"))
            chat.apply(.user(id: "user", ChatUserMessage(text: "Wait")))
            chat.apply(.toolStarted(id: "wait", name: "shellstar-browser_browser_wait", kind: .other, title: "nothing"))
            chat.apply(.toolUpdated(id: "wait", ChatToolUpdate(status: .running)))
            events(&chat)
            guard case .tool(let call)? = chat.item("wait")?.content else { return nil }
            return ChatToolSummary.of(call)
        }
        let stopped = ChatToolSummary(text: "Stopped", tone: .plain), words = "Tab t2. Nothing came."
        for harness in ["opencode", "claude", "codex", "vibe", "hermes"] {
            let before = says(harness) { $0.stop(); $0.apply(.toolFinished(id: "wait", output: words, failed: true)); $0.apply(.turnEnded(.cancelled, usage: nil)) }
            let after = says(harness) { $0.stop(); $0.apply(.turnEnded(.cancelled, usage: nil)); $0.apply(.toolFinished(id: "wait", output: words, failed: true)) }
            let told = says(harness) { $0.stop(); $0.apply(.turnEnded(.cancelled, usage: nil)); $0.apply(.toolUpdated(id: "wait", ChatToolUpdate(status: .failed))) }
            check(before == stopped, "\(harness): a step that fails between Stop and the turn's end was stopped: \(before?.text ?? "nothing")")
            check(after == stopped && told == stopped, "\(harness): and one whose failure is said after the turn's end: \(after?.text ?? "nothing"), \(told?.text ?? "nothing")")
        }
        let first = says("opencode") { $0.apply(.toolFinished(id: "wait", output: words, failed: true)); $0.stop(); $0.apply(.turnEnded(.cancelled, usage: nil)) }
        check(first?.text == "Failed" && first?.tone == .bad, "One that had failed before the person pressed Stop has failed: \(first?.text ?? "nothing")")
        let twice = says("opencode") {
            $0.apply(.toolFinished(id: "wait", output: words, failed: true)); $0.stop()
            $0.apply(.toolFinished(id: "wait", output: words, failed: true)); $0.apply(.turnEnded(.cancelled, usage: nil))
            $0.apply(.toolFinished(id: "wait", output: words, failed: true))
        }
        check(twice?.text == "Failed", "Also when it is said again while the turn ends, and after: \(twice?.text ?? "nothing")")
        let unasked = says("opencode") { $0.apply(.turnEnded(.endTurn, usage: nil)); $0.apply(.toolFinished(id: "wait", output: words, failed: true)) }
        check(unasked?.text == "Failed", "Nobody stopped a turn that ended by itself: \(unasked?.text ?? "nothing")")
        // The same after a new start. OpenCode 1.19.6 writes this for a tool of a server's that was stopped as it ran, and no more.
        check(AcpHistory.stopped("Tool execution aborted") && !AcpHistory.stopped("The build aborted: 3 errors") && !AcpHistory.stopped("Tool execution aborted by rule 7"),
              "OpenCode's words for a stopped tool are known in its records")
    }
}
