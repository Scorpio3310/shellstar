import SwiftUI
import AppKit

// The same hard turn as each harness tells it, and the rows it takes in the column: forty steps by the names and kinds that the
// harness's calls come with (Tests/Fixtures), some of which fail, and what else it says between them. It goes by what the column
// shows alone. Part of SHELLSTAR_TEST_ONLY=runs.
extension Tests {
    /// What a harness calls its own tools, and the kind the app takes each for. No name: it says only what the call is about.
    private struct Tongue {
        var harness: String
        var read, run, edit, search, server: (name: String, kind: ChatToolCall.Kind)
        /// It says a summary of its reasoning before a step, as Codex does.
        var sums = false
    }
    private static let tongues = [
        Tongue(harness: "claude", read: ("Read", .read), run: ("Bash", .execute), edit: ("Edit", .edit), search: ("Grep", .search), server: ("mcp__figma__get_node", .other)),
        Tongue(harness: "codex", read: ("commandExecution", .read), run: ("commandExecution", .execute), edit: ("fileChange", .edit), search: ("commandExecution", .search), server: ("mcp__figma__get_node", .other), sums: true),
        Tongue(harness: "pi", read: ("read", .read), run: ("bash", .execute), edit: ("edit", .edit), search: ("grep", .search), server: ("figma_get", .other)),
        Tongue(harness: "opencode", read: ("read", .read), run: ("bash", .execute), edit: ("edit", .edit), search: ("grep", .search), server: ("figma_get_node", .other)),
        Tongue(harness: "vibe", read: ("read_file", .read), run: ("bash", .execute), edit: ("edit", .edit), search: ("grep", .search), server: ("figma_get_node", .other)),
        Tongue(harness: "copilot", read: ("Viewing %", .read), run: ("%", .execute), edit: ("Editing %", .edit), search: ("Searching for %", .search), server: ("figma-get_node", .other)),
        Tongue(harness: "qwen", read: ("read_file", .read), run: ("run_shell_command", .execute), edit: ("edit", .edit), search: ("grep_search", .search), server: ("mcp__figma__get_node", .read)),
        Tongue(harness: "omp", read: ("read", .read), run: ("bash", .execute), edit: ("edit", .edit), search: ("grep", .search), server: ("mcp__figma_get_node", .other)),
        Tongue(harness: "goose", read: ("read", .read), run: ("shell", .execute), edit: ("edit", .edit), search: ("tree", .search), server: ("figma__get_node", .read)),
        Tongue(harness: "hermes", read: ("read_file: %", .read), run: ("terminal: %", .execute), edit: ("patch: %", .edit), search: ("search_files: %", .search), server: ("mcp__figma__get_node", .other)),
    ]

    /// Forty steps: at each ten a read, a command, two changes, a search, a server's tool, a command that fails, a change, the same command again and another.
    private static func hard(_ tongue: Tongue, stopped: Bool = false) -> [ChatItem] {
        var items: [ChatItem] = []
        func add(_ id: String, _ tool: (name: String, kind: ChatToolCall.Kind), _ title: String, _ input: [String: String], _ status: ChatToolCall.Status = .done) {
            var call = ChatToolCall(name: tool.name.replacingOccurrences(of: "%", with: title), kind: tool.kind, title: title, input: String(decoding: try! JSONSerialization.data(withJSONObject: input), as: UTF8.self), inputState: .whole, status: status)
            if status == .failed { call.output = "one\nit broke" }
            if tool.kind == .edit { call.diffs = [DiffModel(path: "/p/" + title, hunks: [DiffModel.Hunk(oldStart: 1, newStart: 1, lines: [.init(kind: .added, text: "x")])])] }
            items.append(ChatItem(id: id, content: .tool(call)))
        }
        for ten in 0 ..< 4 {
            for step in 0 ..< 10 {
                let id = "s\(ten)\(step)", file = "src/part\(ten * 10 + step).ts"
                if tongue.sums, step % 2 == 0 { items.append(ChatItem(id: "t" + id, content: .thinking(ChatThinking(text: "", summary: "**Looking at \(file)**\n\nIt may be there.", streaming: false)))) }
                switch step {
                case 0: add(id, tongue.read, file, ["path": file])
                case 2, 3, 7: add(id, tongue.edit, file, ["path": file])
                case 4: add(id, tongue.search, "total", ["pattern": "total"])
                case 5: add(id, tongue.server, tongue.server.name, ["node": "1"])
                case 6: add(id, tongue.run, "npm test -- \(ten)", ["command": "npm test -- \(ten)"], .failed)
                default:
                    let line = step == 8 ? "npm test" : "npm run part\(step)"
                    add(id, tongue.run, line, ["command": line], stopped && ten == 3 && step > 7 ? .cancelled : .done)
                }
            }
        }
        return items
    }

    @MainActor static func chatRunsAll() async {
        func rows(_ items: [ChatItem], _ harness: String, live: Bool) -> Int { ChatRuns.rows(items, ChatRuns.Look(live: live, folder: "/p", harness: harness)).count }
        for tongue in tongues {
            let items = hard(tongue), live = rows(items, tongue.harness, live: true), later = rows(items, tongue.harness, live: false), stopped = rows(hard(tongue, stopped: true), tongue.harness, live: true)
            print("ROWS\t\(tongue.harness)\t40 steps\t\(live) as the person looks on\t\(later) later\t\(stopped) with a Stop")
            check(live <= 2 && later <= 1 && stopped <= 3, "\(tongue.harness): forty steps between two texts, four of them failed, are two rows, one once the person has moved on, and three with what a Stop ended: \(live), \(later), \(stopped)")
        }

        // Nothing opens by itself, however long it ran and whatever it printed.
        let conversation = ChatSessionController(harness: "claude", folder: "/p", model: large, session: nil) { _ in FakeChatEngine() }
        func height(_ items: [ChatItem], going: Bool = false) -> CGFloat {
            NSHostingController(rootView: ChatToolGroup(conversation: conversation, items: items, live: true, going: going)).sizeThatFits(in: CGSize(width: 680, height: 9_000)).height
        }
        var failed = ChatToolCall(name: "Bash", kind: .execute, title: "sleep 4; exit 1", input: #"{"command":"sleep 4; exit 1"}"#, inputState: .whole, status: .failed)
        failed.output = (1 ... 30).map { "line \($0)" }.joined(separator: "\n")
        var running = failed
        running.status = .running
        let box = height([ChatItem(id: "x", content: .tool(failed))]), row = height([ChatItem(id: "x", content: .tool(running))], going: true)
        check(box < 48, "A failure stands closed, with a line that says why: \(box)")
        check(row < 1, "A step that runs has no row: it is said at the turn's foot: \(row)")

        // Of two calls side by side one is through and the other runs: the turn's foot names that one.
        let engine = FakeChatEngine(), talk = ChatSessionController(harness: "claude", folder: "/p", model: large, session: nil) { _ in engine }
        let fake = FakeEngine(kind: .omlx, answer: { _ in Catalog(state: .timeout) })
        let state = PickerState(store: Store(fm.temporaryDirectory.appendingPathComponent("runs-all-\(UUID().uuidString)")), handoff: { _ in }, chats: { _ in [] }, fetch: { _, _ in Catalog(state: .timeout) }, services: inert, engines: { _, _ in fake })
        let chat = OpenChat.still(folder: "/p", model: large, tool: "claude", mode: .resume, phase: .running, activity: .working)
        try? await talk.send("Check it")
        for (id, command) in [("a", "npm run contrast"), ("b", "npm run lint")] {
            for event in [ChatEvent.toolStarted(id: id, name: "Bash", kind: .execute, title: command), .toolInput(id: id, "{\"command\":\"\(command)\"}"), .toolUpdated(id: id, ChatToolUpdate(status: .running))] { await engine.say(event) }
        }
        await engine.say(.toolFinished(id: "b", output: "ok", failed: false))
        for _ in 0 ..< 200 { if case .tool(let call)? = talk.transcript.item("b")?.content, call.status == .done { break }; try? await Task.sleep(for: .milliseconds(10)) }
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 680, height: 60), styleMask: .borderless, backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(rootView: ChatPhaseLine(state: state, chat: chat, conversation: talk).frame(width: 680, height: 60))
        enhancedAccessibility(true)
        // The model counts as asked once the first of them is over, and after two seconds as reading.
        try? await Task.sleep(for: .milliseconds(3_300))
        try? await settle(window)
        let said = elements(window).map { $0.text + " " + $0.value }.joined(separator: " | ")
        enhancedAccessibility(false)
        check(said.contains("npm run contrast") && !said.contains("Reading the results"), "While a command runs the turn's foot names it, though another beside it is through: \(said)")
        window.contentView = nil
        window.close()
        await talk.end()
    }
}
