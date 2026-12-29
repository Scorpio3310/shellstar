import AppKit
import SwiftUI

/// Pictures of Run Later in every state, with made-up tasks: the sheet before, during and after the night, every result,
/// and the card of a task that waits. SHELLSTAR_RENDER_ONLY=runlater draws these alone, as
/// build/Preview-Later-<name>-<Light or Dark>.png. The names without "new-" are those of the approved pictures.
extension Tests {
    static func renderRunLater(_ suffix: String, render: (AnyView, String, CGSize) throws -> Void) throws {
        func draw(_ name: String, width: CGFloat? = nil, _ view: some View) throws {
            let whole = view.frame(width: width).padding(24)
                .background(ChatColumn.tone(NSColor(white: 0.945, alpha: 1), NSColor(white: 0.075, alpha: 1))).environment(\.appearsActive, true)
            try render(AnyView(whole), "Later-" + name + "-" + suffix, NSHostingView(rootView: whole).fittingSize)
        }
        let evening = laterDate(21, 20, 15)
        let model = "Qwen4-35B"
        func task(_ name: String, _ project: String = "coffee-store", _ harness: String = "claude", _ kind: LaterResult.Kind? = nil, files: Int? = nil, minutes: Double = 0,
                  slept: [LaterResult.Sleep] = [], told: [AloneTold]? = nil) -> LaterTask {
            var task = LaterTask(folder: "/work/" + project, message: name, harness: harness, model: model, engine: "omlx", engineName: "oMLX", added: evening)
            if let kind { task.state = .over(LaterResult(kind: kind, files: files, seconds: minutes * 60, ended: evening, slept: slept, told: told)) }
            return task
        }
        let kept = Fence.Setting(.keepUnasked), npm = ProjectCheck(command: "npm test")
        let facts: [String: LaterFacts] = [
            "coffee-store": LaterFacts(keeping: kept, check: npm), "design-system": LaterFacts(keeping: kept), "studio-site": LaterFacts(check: npm), "drafts": LaterFacts(fence: .gateway("")),
            "notes": LaterFacts(repository: false), "shop": LaterFacts(keeping: kept, check: npm, host: "studio.local", uncommitted: 3), "docs": LaterFacts(keeping: kept, distrust: .unasked),
            "api": LaterFacts(fence: .firstStart("")),
        ]
        func later(_ tasks: [LaterTask], _ change: (inout LaterList) -> Void = { _ in }, live: RunLater.Live? = nil) -> RunLater {
            let port = RunLater.Port(facts: { task in facts[task.project] ?? LaterFacts() }, ground: { _ throws(LaterFault) in throw .fence }, open: { _, _, _ throws(LaterFault) in throw .fence },
                                     changed: { _ in nil }, answers: { _ in false }, mac: { _ in LaterMac() }, awake: { _ in }, save: { _ in }, tell: { _, _ in })
            var list = LaterList(tasks: tasks)
            change(&list)
            let later = RunLater(LaterList(), port: port)
            let ready = Dictionary(uniqueKeysWithValues: tasks.map { ($0.id, LaterReadiness(facts[$0.project] ?? LaterFacts(), harness: $0.harness, project: $0.project)) })
            later.pretend(list, ready: ready, live: live)
            return later
        }
        func sheet(_ later: RunLater, lid: Bool = true) -> some View {
            RunLaterSheet(later: later, clock: laterClock, lid: lid, at: evening)
                .background(Color(nsColor: .windowBackgroundColor))
                .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(ChatLift.edge))
        }
        func page(_ view: some View) -> some View {
            view.padding(16).frame(maxWidth: .infinity, alignment: .leading).background(ChatColumn.page, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        }
        func rows(_ tasks: [LaterTask]) -> some View {
            page(VStack(alignment: .leading, spacing: 0) {
                ForEach(tasks) { task in
                    if task.id != tasks.first?.id { Divider().padding(.leading, 34) }
                    LaterRow(task: task, clock: laterClock)
                }
            })
        }

        // Those that were approved.
        let ahead = [task("Fix the expired code test"), task("Move the prices to integer cents"), task("Speed up the search page", "coffee-store", "pi"),
                     task("Update the button docs", "design-system", "pi"), task("Add alt text to the pictures", "studio-site", "codex"), task("Sort the drafts by topic", "drafts", "hermes")]
        try draw("sheet-before", sheet(later(ahead)))
        let after = [task("Fix the expired code test", "coffee-store", "claude", .passed, files: 4, minutes: 22), task("Move the prices to integer cents", "coffee-store", "claude", .failing(tries: 3, same: false), files: 11, minutes: 48),
                     task("Speed up the search page", "coffee-store", "pi", .passed, files: 2, minutes: 31), task("Update the button docs", "design-system", "pi", .unchecked(nil), files: 3, minutes: 9),
                     task("Add alt text to the pictures", "studio-site", "codex", .testsChanged, files: 6, minutes: 17)]
        try draw("sheet-after", sheet(later(after)))
        let unplugged = laterDate(22, 2, 10)
        let others: [LaterResult.Kind] = [.asks, .late(minutes: 60), .circles("the same step 5 times"), .nothing, .unstarted(.halted(.unplugged(unplugged)))]
        try draw("other-results", width: 560, rows(others.map { task("Fix the expired code test", "coffee-store", "claude", $0) }))
        let waiting = later([ahead[0], task("Move the prices to integer cents, and run the tests.")])
        try draw("task-that-waits", width: 460, page(LaterTaskCard(later: waiting, id: waiting.list.tasks[1].id)))

        // The rows of tasks that wait, under their project and its chats.
        let place = Project(path: waiting.list.tasks[1].folder), chat = OpenChat.still(folder: place.path, model: large, phase: .running, title: "Fix the login redirect loop")
        let group = SidebarGroup(project: place, unlisted: false, chats: [chat], shown: [chat], folded: false, tasks: waiting.list.tasks)
        try draw("sidebar-rows", width: 280, VStack(alignment: .leading, spacing: 9) {
            SidebarProjectRow(group: group, available: true, newChat: {}, fold: { _ in })
            SidebarChatRow(chat: chat, named: false) {}
            ForEach(waiting.list.tasks) { task in
                SidebarLaterRow(task: task, line: waiting.list.line(task.id) ?? "-", chosen: task.id == waiting.list.tasks[1].id, named: task.id == waiting.list.tasks[1].id)
            }
        })

        // In the morning: each chat's row with what came of its task, and a list that is longer than the window.
        let morning: [LaterResult.Kind] = [.passed, .failing(tries: 3, same: false), .unchecked(nil), .interrupted, .unanswered, .nothing]
        try draw("new-sidebar-morning", width: 280, VStack(alignment: .leading, spacing: 9) {
            SidebarProjectRow(group: group, available: true, newChat: {}, fold: { _ in })
            ForEach(Array(morning.enumerated()), id: \.offset) { index, kind in
                SidebarChatRow(chat: OpenChat.still(folder: place.path, model: large, phase: .ended(0), title: "Fix the login redirect loop"), named: false, chosen: index == 1,
                               result: LaterResult(kind: kind, files: 2, seconds: 600)) {}
            }
        })
        let nine = later(["Fix the expired code test", "Move the prices to integer cents", "Choose a colour for the shop", "Update the button docs", "Add alt text", "Tidy the list", "Sort the drafts", "Speed up search", "Write the changelog"].enumerated().map { index, name in
            task(name, "coffee-store", "claude", index == 1 ? .failing(tries: 3, same: false) : index == 2 ? .unanswered : index < 6 ? .passed : nil, files: 2, minutes: 12)
        }) { list in
            for (index, note) in [(1, "FAIL  prices.test.ts\nexpected 1999 to be 19.99\nTests  1 failed | 12 passed (13)"), (2, "Which colour should the shop have? (Red, Blue)")] {
                guard var result = list.tasks[index].result else { continue }
                result.note = note
                if index == 2 { result.because = "ssh-agent runs outside its folder, so it had to ask." }
                list.tasks[index].state = .over(result)
            }
        }
        try draw("new-sheet-nine", RunLaterSheet(later: nine, room: 600, clock: laterClock, lid: true, at: evening)
            .background(Color(nsColor: .windowBackgroundColor)).clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous)))

        // The Send button with the list in its menu looks as the one without: the first is in a chat that has begun.
        try draw("send-button", width: 300, page(HStack(spacing: 24) {
            ChatSendButton(sending: .send, name: "Claude Code") {}
            ChatSendButton(sending: .send, name: "Claude Code", later: {}) {}
            ChatSendButton(sending: nil, name: "Claude Code", later: {}) {}
        }))

        // Those that no picture was approved for.
        var running = after.prefix(2) + [ahead[2], ahead[3]]
        running[2].state = .running(since: evening)
        let live = RunLater.Live(id: running[2].id, doing: .working, worked: 740)
        try draw("new-sheet-running", sheet(later(Array(running), { $0.night = running.map(\.id) }, live: live)))
        let doing: [(LaterSight.Doing?, TimeInterval)] = [(nil, 0), (.waiting("shop"), 60), (.checking, 1_900), (.asking, 300), (.resting(.init()), 300)]
        try draw("new-at-work", width: 560, page(VStack(alignment: .leading, spacing: 0) {
            ForEach(doing.indices, id: \.self) { index in LaterRow(task: running[2], live: .init(id: running[2].id, doing: doing[index].0, worked: doing[index].1), clock: laterClock) }
        }))
        try draw("new-sheet-armed", sheet(later(Array(ahead.prefix(3))) { $0.armed = laterDate(21, 23) }))
        try draw("new-sheet-stopped", sheet(later([task("Fix the expired code test", "coffee-store", "claude", .fault(.engine("oMLX")), files: 1, minutes: 12), task("Move the prices to integer cents", "coffee-store", "claude", .unstarted(.fault(.engine("oMLX")))),
                                                   task("Speed up the search page", "coffee-store", "pi", .unstarted(.halted(.fault(.engine("oMLX")))))]) { $0.word = .stopped(.fault(.engine("oMLX")), after: 2) }))
        try draw("new-sheet-missed", sheet(later(Array(ahead.prefix(2))) { $0.word = .missed(laterDate(21, 23), closed: false) }))
        try draw("new-sheet-now", sheet(later(Array(ahead.prefix(2))) { $0.settings = LaterSettings(hour: nil, minutes: 30, blocked: false) }, lid: false))
        try draw("new-sheet-empty", sheet(later([])))
        try draw("new-sheet-mixed", sheet(later([after[0], task("Move the prices to integer cents", "coffee-store", "claude", .late(minutes: 60)), ahead[2]])))
        try draw("new-sheet-needs", sheet(later([task("Rename the settings", "shop"), task("Tidy the notes", "notes"), task("Add a page about returns", "docs"), task("Document the endpoints", "api", "opencode")])))
        let sleep = LaterResult.Sleep(from: unplugged, to: laterDate(22, 7, 30))
        let more: [LaterResult.Kind] = [.passed, .doubtful("it printed “3 failed”"), .doubtful("what it changed is not known"), .unchecked("npm was not found"), .failing(tries: 2, same: true), .failing(tries: 0, same: false), .yours, .stopped, .interrupted,
                                        .fault(.fence), .fault(.online), .fault(.turn("API Error: 500 the model runner has stopped")), .halted(.hot(unplugged)), .unstarted(.fault(.worktree("git: fatal: not enough space"))),
                                        .unstarted(.needs("needs “This folder only, and don’t ask”: nobody is there to answer")), .unstarted(.halted(.closed))]
        try draw("new-results", width: 620, rows(more.enumerated().map { task("Fix the expired code test", "coffee-store", "claude", $1, files: $0 == 2 ? nil : 4, minutes: 22, slept: $0 == 0 ? [sleep] : []) }))
        // What it was told once, and went on.
        let circled = AloneTold(slip: .circles, at: laterDate(22, 1, 12)), unrun = AloneTold(slip: .unrun, at: laterDate(22, 1, 30)), cut = AloneTold(slip: .cut, at: laterDate(22, 1, 40))
        try draw("new-told", width: 560, rows([task("Fix the expired code test", "coffee-store", "claude", .passed, files: 4, minutes: 22, told: [circled]), task("Move the prices to integer cents", "coffee-store", "claude", .unrun, files: 1, minutes: 9, told: [unrun]),
                                               task("Speed up the search page", "coffee-store", "pi", .circles("the same step 5 times"), minutes: 31, slept: [sleep], told: [circled, cut])]))
        let long = later([task("Move every price in the shop, the cart, the mails and the invoices to integer cents, and check the sums against last month's orders", "a-project-with-a-rather-long-name-that-goes-on"),
                          task("Update the button docs", "design-system", "pi")])
        try draw("new-sheet-long", sheet(long))
        let needs = later([ahead[4]])
        try draw("new-task-that-needs", width: 460, page(LaterTaskCard(later: needs, id: needs.list.tasks[0].id)))
    }
}
