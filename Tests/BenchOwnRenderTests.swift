import AppKit
import SwiftUI

/// The pictures of the benchmark of the person's own tasks, with made-up data: SHELLSTAR_RENDER_ONLY=benchown draws these
/// alone. Menus are not among them, as macOS does not draw them off screen.
extension Tests {
    static func renderBenchOwn(_ state: PickerState, _ suffix: String, render: (AnyView, String, CGSize) throws -> Void) throws {
        func draw(_ name: String, width: CGFloat? = 460, _ view: some View) throws {
            let whole = view.frame(width: width).padding(24)
                .background(ChatColumn.tone(NSColor(white: 0.945, alpha: 1), NSColor(white: 0.075, alpha: 1))).environment(\.appearsActive, true)
            try render(AnyView(whole), "Own-" + name + "-" + suffix, NSHostingView(rootView: whole).fittingSize)
        }
        func page(_ view: some View) -> some View {
            view.padding(16).frame(maxWidth: .infinity, alignment: .leading).background(ChatColumn.page, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        }
        func card(_ phase: KeepTaskEditor.Phase) -> some View {
            page(OwnTrialView(phase: phase).padding(12).overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(ChatColumn.line)))
        }
        func sheet(_ hidden: [String]? = ["src/lib/codes.test.ts"], needs: [(String, Int64)] = [("node_modules", 312_000_000)], start: KeepTaskEditor.Start = .message, phase: KeepTaskEditor.Phase = .asking, room: CGFloat = .infinity) -> some View {
            let editor = KeepTaskEditor(project: "/Sites/coffee-store", title: "Refuse codes that have ended", check: ProjectCheck(command: "npm test"), earlier: true, port: .init(
                words: { $0 == .message ? "An expired code still takes money off. Fix it." : "How do the codes work?\n\nAdd a code for students, 10 % off.\n\nAn expired code still takes money off. Fix it." },
                changed: { _ in hidden ?? [] }, needs: { needs.map(\.0) }, size: { name in needs.first { $0.0 == name }?.1 ?? 0 }, keep: { _, _, _ in .stopped }, count: { 4 }))
            editor.begin(start)
            editor.show(phase, hidden: hidden, needs: needs)
            return KeepTaskSheet(editor: editor, room: room).background(Color(nsColor: .windowBackgroundColor)).clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(.separator))
        }
        let blind = OwnRefusal("Not kept: the check passes without the change too", "So it can't tell a good answer from none. Add a test for it, and keep that turn.")
        let offline = OwnRefusal("Not kept: the check doesn't pass in the benchmark", "Its sandbox has no network. And the copy leaves out .env and 2 more.", output: """
             × src/lib/rates.test.ts > asks the bank for today's rate
               → getaddrinfo ENOTFOUND api.bank.example

             Tests  1 failed | 12 passed (13)
            """)

        // Those that were approved, by the names of their pictures.
        try draw("sheet", width: nil, sheet())
        try draw("trying", card(.trying(.with(2))))
        try draw("kept", card(.kept(4)))
        try draw("not-kept", card(.refused(blind)))
        func task(_ id: String, _ title: String, _ day: Double) -> OwnTask {
            OwnTask(task: BenchTask(id: id, title: title, version: 1, language: "", difficulty: "", timeout: 1, maxTurns: 1, verify: .init(command: ["npm test"], timeout: 1)),
                    origin: .init(project: "/Sites/coffee-store", kept: Date(timeIntervalSince1970: 1_797_840_000 + day * 86_400), harness: "pi", command: "npm test", minutes: 5))
        }
        func list(_ listing: BenchOwn.Listing, height: CGFloat) -> some View {
            Form { OwnTasksList(listing: listing, root: URL(fileURLWithPath: "/")) }.formStyle(.grouped).scrollDisabled(true).scrollContentBackground(.hidden).frame(height: height)
                .background(ChatColumn.page, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        }
        let tasks = [task("own-1", "Refuse codes that have ended", 0), task("own-2", "Round the total to cents", -2)]
        try draw("benchmark-tasks", list(.init(tasks: tasks), height: 150))
        var result = benchSample()
        result.suite = .init(id: "own", version: 1, title: "My Tasks", tasks: ["t1", "t2", "t3", "t4"])
        try draw("results", page(OwnResultNote(result: result)))

        // And those that nobody has seen yet.
        try draw("new-sheet-chat", width: nil, sheet(["src/lib/codes.test.ts", "src/lib/cart.test.ts", "src/lib/students.test.ts", "tests/setup.ts"], needs: [("node_modules", 312_000_000), ("vendor", 4_100_000)], start: .chat))
        try draw("new-sheet-no-tests", width: nil, sheet([], needs: []))
        try draw("new-sheet-trying", width: nil, sheet(phase: .trying(.without)))
        try draw("new-sheet-kept", width: nil, sheet(phase: .kept(1)))
        try draw("new-sheet-not-kept", width: nil, sheet(phase: .refused(offline)))
        try draw("new-sheet-not-kept-long", width: nil, sheet(phase: .refused(OwnRefusal(offline.title, offline.text, output: longCheckOutput)), room: LauncherLayout.minimum.height - 52))
        try draw("new-not-kept-output", card(.refused(offline)))
        try draw("new-tasks-empty", list(.init(), height: 90))
        // The menu where it stands, under a reply.
        let chat = OpenChat.still(folder: "/p/coffee-store", model: large, phase: .running), talk = ChatSessionController(harness: "claude", folder: "/p/coffee-store", model: large) { _ in FakeChatEngine() }
        talk.load(ChatHistory(turns: [ChatTurn(id: "t", items: [ChatItem(id: "u", content: .user(ChatUserMessage(text: "Fix it")))], stop: .endTurn, began: Date(timeIntervalSince1970: 1_797_863_520), ended: Date(timeIntervalSince1970: 1_797_863_561))]))
        try draw("new-footer", ChatReplyFooter(conversation: talk, turn: "t", words: "Done.", shown: true, more: ChatKeepMenu(state: state, chat: chat, conversation: talk, turn: "t")))
        // In the window: My Tasks chosen, a result of four tasks, and one tried again.
        let archive = BenchArchive(folder: fm.temporaryDirectory.appendingPathComponent("own-render-" + UUID().uuidString)), core = benchSample()
        let coordinator = BenchCoordinator(runner: BenchRunner(engine: inertEngine), archive: archive)
        coordinator.toolchains = { BenchToolchains(found: ["python3": "/usr/bin/python3", "sh": "/bin/sh", "node": "/opt/homebrew/bin/node"]) }
        let model = BenchWindowModel(coordinator: coordinator, archive: archive, suites: BenchSuite.available(in: URL(fileURLWithPath: fm.currentDirectoryPath).appendingPathComponent("Benchmark/Suites")),
                                     state: state, own: BenchOwn(archive.folder.appendingPathComponent("tasks")))
        model.model = large
        model.listing = .init(tasks: tasks + [task("own-3", "Sort the orders by date", -5), task("own-4", "Say why a card was refused", -9)])
        model.suiteChoice = .own
        try draw("window-setup", width: 620, BenchSetupView(model: model).frame(height: 1_640))
        var four = core
        four.suite = .init(id: "own", version: 1, title: "My Tasks", tasks: ["own-1", "own-2", "own-3", "own-4"])
        four.runs = core.runs.compactMap { run in
            guard let number = Int(run.task.dropFirst()), number <= 4 else { return nil }
            var run = run
            run.task = "own-\(number)"
            return run
        }
        // Every choice of tasks with what it is for, as the window opens, on three harnesses.
        model.suiteChoice = .quick
        model.chosen = ["claude", "opencode", "pi"]
        try render(AnyView(BenchmarkView(model: model)), "Benchmark-Choices-" + suffix, CGSize(width: BenchWindow.size.width, height: 1_320))
        try draw("window-result", width: 900, BenchTasksView(result: four, tasks: model.tasks, origins: OwnNote.origins(model.listing.tasks)).frame(height: 620))
        try draw("new-again", width: 540, VStack(alignment: .leading, spacing: 16) {
            Text("Round the total to cents").font(.title2.bold())
            OwnTrialView(phase: .refused(blind.again), again: true)
        }.padding(18).background(Color(nsColor: .windowBackgroundColor), in: RoundedRectangle(cornerRadius: 14, style: .continuous)))
        try draw("new-tasks-broken", list(.init(tasks: [tasks[0]], broken: [.init(id: "own-3", title: "Sort by name", why: "Some of its files are missing.")]), height: 150))
    }
}
