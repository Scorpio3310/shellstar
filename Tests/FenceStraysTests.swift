import Foundation

// What a kept chat had started before it was kept, and what the window then may say. The programs here are the check's own:
// each writes its number down, is ended by that number alone, and ends by itself after two minutes.
extension Tests {
    @MainActor static func fenceStrays(_ root: URL) async throws {
        let base = root.appendingPathComponent("strays"), project = base.appendingPathComponent("shop"), notes = base.appendingPathComponent("pids")
        for url in [project, notes] { try fm.createDirectory(at: url, withIntermediateDirectories: true) }
        var setup = ChatSetup()
        setup.script = { "/usr/bin/false" }
        setup.shell = ChatShell(path: "/bin/sh", flags: [])
        setup.environment = ["HOME": base.path, "PATH": "/usr/bin:/bin", "TERM": "dumb"]
        setup.browser = { nil }; setup.hooks = { nil }; setup.network = { nil }
        let store = Store(base.appendingPathComponent("settings")), model = large
        let result = try Catalog.parse(list, tool: "claude", settings: LocalSettings(), defaultID: model)
        let state = PickerState(store: store, handoff: { _ in fatalError("Unexpected hand-off") }, chats: { _ in [] }, fetch: { _, _ in result }, services: inert, setup: setup)
        state.terminals.effects = ChatEffects(active: { true }, bounce: {}, badge: { _ in }, bell: { _ in })
        state.fenceLog = FenceLog { _ in nil }
        let engine = FakeChatEngine(harness: "claude")
        state.terminals.chatMode.engine = { _, _ in engine }
        state.catalog = result
        state.choose(project.path)
        await state.settled()
        let chat = state.openInChat(in: project.path, model: model, tool: "claude", engine: state.engine, switches: NetSwitches())
        guard let conversation = chat.conversation else { return check(false, "A chat in the Chat view") }
        let terminal = OpenChat.still(folder: project.path, model: model, tool: "claude", phase: .running, engine: state.engine)
        state.terminals.add(terminal)

        // Two servers that outlive the program that started them: one as it is, one in a sandbox.
        ProcessKin.shared.start()
        defer { ProcessKin.shared.stop() }
        let loop = "i=0; while [ $i -lt 400 ]; do sleep 0.3; i=$((i+1)); done"
        func left(_ name: String, _ sandbox: String = "") -> String {
            "\(sandbox) nohup /bin/sh -c 'echo $$ > \"$PIDS/\(name)\"; \(loop)' >/dev/null 2>&1 &\n"
        }
        func start(_ script: String) async throws {
            let pipe = try ChatPipe.start(["/bin/sh", "-c", "sleep 0.3\n" + script + "sleep 1"], environment: ChatEnvironment.list(["PATH": "/usr/bin:/bin", "PIDS": notes.path]), directory: project.path)
            if let leader = pipe.leader { ProcessKin.shared.follow(leader, chat: chat.id, folder: project.path) }
            for await output in pipe.output { if case .ended = output { return } }
        }
        func entry(_ name: String) async -> ProcessEntry? {
            for _ in 0 ..< 400 {
                if let text = try? String(contentsOf: notes.appendingPathComponent(name), encoding: .utf8), text.hasSuffix("\n"), let pid = pid_t(text.dropLast()) { return ProcessTree.entry(pid) }
                try? await Task.sleep(for: .milliseconds(50))
            }
            return nil
        }
        try await start(left("open") + left("shut", "\(Fence.sandbox) -p '(version 1)(allow default)'"))
        let open = await entry("open"), shut = await entry("shut")
        defer { for one in [open, shut].compactMap({ $0 }) where ProcessTree.alive(one) { kill(one.pid, SIGKILL) } }
        guard let open, let shut else { return check(false, "Both programs run") }

        func kept(_ chat: OpenChat) {
            let run = FenceRun(project: project.path, harness: "claude")
            _ = run.ask()
            let fence = ChatFence(run, leader: { 1 }, keeps: { _, _ in true })
            fence.proves()
            chat.fence = fence
        }
        func dock() -> ChatDockNotice? { ChatDock.notice(state, chat, conversation) }
        await state.noticeStrays()
        check(state.unkept(chat).isEmpty && dock() == nil, "Of a chat that is not kept nothing is said")

        // The lock waits for the first look.
        kept(chat)
        check(chat.fence?.held == true && !state.locked(chat) && !state.headerLine(chat).kept && conversation.permissionMode.mark == nil,
              "Its harness proved kept, the lock still waits until the app has looked for what ran before")
        // Of an earlier run it is known that there was nothing: that says nothing of this one.
        state.network.unkept[chat.id] = []
        check(state.locked(chat), "Once it has, the lock is there")
        state.fenced(chat, by: FenceRun(project: project.path, harness: "claude"))
        check(state.network.unkept[chat.id] == nil, "Each start is looked at anew")
        check(await until { state.network.unkept[chat.id] != nil }, "and by itself")

        for one in [chat, terminal] { kept(one) }
        await state.noticeStrays()
        let id = NetStray.id(open)
        check(state.unkept(chat).map(\.id) == [id] && ProcessTree.alive(shut), "What runs outside is found, and what is in a sandbox is not named: \(state.unkept(chat).map(\.name))")
        let line = state.headerLine(chat)
        check(!line.kept && line.loose == 1 && line.spoken.contains("1 program from before is not kept") && !line.spoken.contains("kept to this folder"), "The bar shows no lock and says why: \(line.spoken)")
        check(conversation.permissionMode.mark == nil && conversation.keeping.loose() == 1 && chat.fence?.proves() == true && !conversation.keeping.proves(), "Nor does the mode; that the harness itself is proved is not enough for an answer")
        check(FenceWords.page(places: 2, loose: 1) == "On, but 1 program from before is not kept. Kept out of 2 places." && FenceWords.page(places: 0, loose: 0) == "On.", "The Network page's line says it as well")
        check(FenceToggle.note(nil, on: true, folder: "shop", loose: state.unkept(chat).count) == "1 program from before is not kept", "And its menu doesn't claim that only this folder is changed")
        check(state.locked(terminal) && !ChatDetail.asks(state, terminal), "Another chat of the project, with nothing of its own outside, has its lock and no notice")
        state.network.unkept[terminal.id] = state.unkept(chat)
        check(!state.locked(terminal) && dock() == .unkept && ChatDetail.asks(state, terminal), "Over the composer, and over a terminal, a notice names it")
        let named = state.unkeptNotice(chat)
        check(FenceWords.title(named, folder: "shop").hasSuffix(" is not kept to shop") && FenceWords.title(named + named, folder: "shop") == "2 programs are not kept to shop"
              && FenceWords.text(named).hasPrefix("It has run") && FenceWords.text(named + named).hasPrefix("They have run"), "In plain words: \(FenceWords.title(named, folder: "shop"))")
        let silent = Fence.harnesses.keys.filter { FenceWords.text(named, terminal: $0).hasSuffix(" In this terminal \(Harness.named($0).name) runs commands without asking.") }
        check(silent.sorted() == ["codex", "pi"] && !FenceWords.text(named).contains("terminal"), "Over the two terminals that ask nothing before a command, it says that: \(silent.sorted())")

        // Don't Ask in This Folder asks for as long as it runs. The app sees what the harness asks, never what comes of it: a
        // kept command can have a program from before do what the fence would refuse it.
        check(await until { conversation.running }, "Its harness runs")
        try await conversation.send("Go")
        try await conversation.setPermission(.inFolder)
        func ask(_ id: String) async {
            let approval = ChatApproval(tool: "c-" + id, kind: .execute, summary: "screen -S before -X screen touch ../outside.txt", options: [.once, .session, .deny])
            await engine.say(.toolStarted(id: "c-" + id, name: "Bash", kind: .execute, title: id), .approval(id: id, approval))
        }
        func answers(_ id: String) async -> [String] { await engine.asked.filter { $0.hasPrefix("respond \(id) ") } }
        /// The app gave the answer, once, and no card waits.
        func allowed(_ id: String) async -> Bool {
            await ask(id)
            for _ in 0 ..< 750 {
                if await answers(id) == ["respond \(id) once"] { return conversation.pendingApproval == nil }
                try? await Task.sleep(for: .milliseconds(20))
            }
            return false
        }
        func waits(_ id: String) async throws -> Bool {
            await ask(id)
            let there = await until { conversation.pendingApproval?.id == id }
            try await Task.sleep(for: .milliseconds(60))
            let said = await answers(id)
            guard there, said.isEmpty else { return false }
            try await conversation.deny(id)
            return await until { conversation.pendingApproval == nil }
        }
        check(try await waits("before"), "With a program from before outside, a command asks in Don't Ask in This Folder")
        let mode = conversation.permissionMode
        check(mode.permission == .inFolder && mode.title == "Asks for Now" && mode.symbol == "hand.raised" && mode.mark == nil && mode.asks == "1 program from before is not kept"
              && mode.note == "Asks first for now: 1 program from before is not kept", "And the mode says that it asks, and why: \(mode.title), \(mode.note ?? "")")
        // What the last look said counts for nothing: another one is made for each question.
        state.network.unkept[chat.id] = []
        check(state.locked(chat), "Two seconds ago nothing was outside")
        check(try await waits("since") && state.unkept(chat).map(\.id) == [id], "It asks all the same, and what is outside is known at once")
        state.network.unkept[chat.id] = nil
        check(try await waits("first"), "So does the first command of a chat that goes on from one without the fence, before anybody has looked")
        let took = ContinuousClock().measure { for _ in 0 ..< 10 { _ = state.holds(chat) } } / 10
        print("      a look before an answer took \(took)")

        // Put away, it is still so.
        chat.fence?.putAway = [id]
        check(dock() == nil && !state.locked(chat) && !state.headerLine(chat).kept, "Put away, the notice is gone and the lock is not back")
        try await start(left("second"))
        let second = await entry("second")
        defer { if let second, ProcessTree.alive(second) { kill(second.pid, SIGKILL) } }
        await state.noticeStrays()
        check(dock() == .unkept && state.unkeptNotice(chat).count == 2, "Another one brings it back, with both")

        // Stop beside each ends that one, and with the last the lock is there.
        guard let stop = state.network.stopOutside, let second else { return check(false, "There is a Stop") }
        stop(chat.id, id)
        check(await until { !ProcessTree.alive(open) } && ProcessTree.alive(second), "Stop ends the one it stands beside, and no other")
        check(await until { state.unkept(chat).map(\.id) == [NetStray.id(second)] } && !state.locked(chat), "The other is still named")
        stop(chat.id, NetStray.id(second))
        check(await until { state.unkept(chat).isEmpty && state.locked(chat) }, "With the last one gone the lock is back by itself")
        check(state.headerLine(chat).kept && conversation.permissionMode == .inFolder(held: true) && dock() == nil && ProcessTree.alive(shut), "in the bar and at the mode, and the notice is gone")
        check(await allowed("after"), "And the mode is what it was: the next command is not asked about")

        // The other reasons, one by one.
        let real = chat.fence, unproved = ChatFence(FenceRun(project: project.path, harness: "claude"), leader: { 1 }, keeps: { _, _ in false })
        chat.fence = unproved
        check(try await waits("unproved") && conversation.permissionMode.asks == FenceWords.unproved && conversation.permissionMode.title == "Asks for Now", "Where macOS doesn't say that the harness is kept, it asks and says so")
        chat.fence = ChatFence(nil, leader: { 1 })
        check(try await waits("without") && conversation.permissionMode.asks == FenceWords.without && conversation.permissionMode.title == ChatPermissionMode.askFirst,
              "Started once without the fence, it asks and says so")
        chat.fence = real
        check(await allowed("again") && conversation.permissionMode == .inFolder(held: true), "Kept again, it is Don't Ask in This Folder again")
        await conversation.end()
    }
}
