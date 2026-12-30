import AppKit

/// Splash where one thing comes before the other is over: another model before the first start has its lock, a message while a server stops, a
/// quit during a download, a model that wakes after somebody else took the memory, and requests that the window doesn't know of. The stand-in has
/// the times of the real one: a shell and Python before the lock, and an engine that takes a while to stop.
extension Tests {
    /// Every server of a stand-in that runs, whether or not it has its lock.
    private static func serving(_ rig: SplashRig) -> [String] {
        ProcessTree.table().filter { !$0.zombie }.compactMap { entry in
            let words = ProcessTree.arguments(of: entry.pid)
            guard words.contains(rig.dir.appendingPathComponent("splash.py").path), words.contains("serve"), let at = words.firstIndex(of: "--model") else { return nil }
            return words[at + 1]
        }
    }
    /// A window on a stand-in. `others`: what oMLX has in memory, in GB.
    @MainActor private static func splashDesktop(_ root: URL, _ name: String, _ rig: SplashRig, others: Shared<Int> = Shared(0)) async throws -> (state: PickerState, folder: String) {
        let folder = root.appendingPathComponent(name + "-window/coffee-store").path
        try fm.createDirectory(atPath: folder, withIntermediateDirectories: true)
        var services = inert
        services.present = { $0.present() }
        services.load = { await $0.change(.load, $1) }
        services.unload = { await $0.change(.unload, $1) }
        services.activity = { await $0.activity() }
        let state = PickerState(store: Store(root.appendingPathComponent(name + "-config")), handoff: { _ in }, chats: { _ in [] }, fetch: { await $0.catalog(for: $1) }, services: services,
                                engines: { kind, _ in kind == .splash ? rig.engine as any Engine : FakeEngine(kind: kind, answer: { _ in
                                    guard kind == .omlx else { return Catalog(state: .offline) }
                                    return Catalog(state: .ready, models: [Model(id: "Big-30B", alias: "", loaded: others.get() > 0, loading: false, favorite: false, limit: 131_072, reason: "", blocked: false, estimated: false, size: max(1, others.get()) << 30)], engine: "oMLX")
                                }) })
        state.projects = [Project(path: folder)]
        state.path = folder
        await state.refresh()
        await state.list(rig.engine, for: "claude")
        return (state, folder)
    }
    /// A chat in the window on one of Splash's models.
    @MainActor private static func splashChat(_ state: PickerState, _ folder: String, _ model: String, _ rig: SplashRig) -> OpenChat {
        let chat = OpenChat.still(folder: folder, model: model, tool: "claude", phase: .running, title: model, activity: nil, engine: rig.engine)
        state.terminals.add(chat)
        state.network.set(chat.id, NetSwitches())
        return chat
    }
    private static func says(_ rig: SplashRig, _ words: [String: Any]) throws {
        try JSONSerialization.data(withJSONObject: words).write(to: rig.dir.appendingPathComponent("status.json"), options: .atomic)
    }
    /// A request that is being answered, of nobody whom the window knows.
    private static let request: [String: Any] = ["active": [["id": 1, "phase": "decode", "prompt_tokens": 9_000, "prompt_processed": 9_000, "generated_tokens": 400]]]

    // MARK: Another model before the first has its lock

    @MainActor static func splashEarly(_ root: URL) async throws {
        // Also where the shell keeps the Ctrl+C to itself.
        for lost in [false, true] {
            let rig = try SplashRig(root, "early-\(lost)")
            try rig.list(qwen, gguf)
            try rig.behave([qwen: ["late": 1.5, "lost": lost, "load": 0.3], gguf: ["late": 0.2, "load": 0.3]])
            async let first = rig.engine.prepare(qwen)
            check(await splashSoon { rig.calls.contains { $0.hasPrefix("serve --model " + qwen) } } && !fm.fileExists(atPath: rig.dir.appendingPathComponent("runtime").path), "The first is on its way, and has no lock yet")
            let second = await rig.engine.prepare(gguf), left = await first
            check(second == .done && left == .pending, "Another model that is chosen then has Splash: \(second), \(left)")
            check(serving(rig) == [gguf], "and the first start is over, not left to itself: \(serving(rig))")
            check(rig.server()?.model == gguf && rig.server()?.own == true, "The one that runs is the app's: \(String(describing: rig.server()))")
            check(await rig.engine.prepare(qwen) == .done && serving(rig) == [qwen], "and the first can be chosen again: \(serving(rig))")
            check(await rig.engine.change(.unload, qwen) == .done && serving(rig).isEmpty, "Unload ends it")
            // Stopped before it has a lock.
            try fm.removeItem(at: rig.dir.appendingPathComponent("calls.txt"))
            async let third = rig.engine.prepare(qwen)
            _ = await splashSoon { rig.calls.contains { $0.hasPrefix("serve") } }
            let stopped = await SplashStarts.shared.stop(rig.site), end = await third
            check(stopped && end == .pending && serving(rig).isEmpty, "A stop then leaves nothing: \(end) \(serving(rig))")
        }
        // One that nobody waits for any more, as after a start that took longer than the app looks for its lock: the app's note names it.
        let rig = try SplashRig(root, "early-noted")
        try rig.list(qwen, gguf)
        try rig.behave([qwen: ["late": 60]])
        let words = rig.site.program! + ["serve", "--model", qwen, "--port", "8001"]
        let pid = EngineRun.detach(words[0], Array(words.dropFirst()), environment: rig.site.environment, log: rig.site.log.path)!, entry = ProcessTree.entry(pid)!
        SplashServer.collect(pid)
        SplashNote(pid: pid, started: entry.started, port: 8001, model: qwen, owner: getpid(), ownerStarted: ProcessTree.entry(getpid())!.started).write(rig.folder)
        check(await splashSoon { serving(rig) == [qwen] }, "A start without a lock")
        let list = await rig.engine.catalog(for: "claude")
        check(list.model(qwen)?.loading == true && list.model(qwen)?.loaded == false, "is on its way for the panel")
        check(await rig.engine.prepare(gguf) == .done && serving(rig) == [gguf], "and goes for another model: \(serving(rig))")
        _ = await rig.engine.change(.unload, gguf)
    }

    // MARK: Quit during a download

    @MainActor static func splashQuit(_ root: URL) async throws {
        let rig = try SplashRig(root, "quit"), install = rig.dir.appendingPathComponent("install/models.py").path
        try splashParts(rig, "\(qwen)\tQwen3.8-27B\t24\t22\tStrongest at this size, slower")
        // Longer than the check waits: it isn't over by itself.
        try JSONSerialization.data(withJSONObject: ["wait": 5]).write(to: rig.dir.appendingPathComponent("installer.json"))
        let (state, _) = try await splashDesktop(root, "quit", rig)
        state.splashDesk.given = rig.site
        func runs() -> Int { ProcessTree.table().count { !$0.zombie && ProcessTree.arguments(of: $0.pid).contains(install) } }
        state.splashDesk.get(qwen, size: 22_000_000_000)
        check(await splashSoon { (state.splashDesk.loads[qwen]?.share ?? 0) > 0.1 } && runs() == 1, "A download is under way")
        AppDelegate(forceWindow: true, state: state).applicationWillTerminate(Notification(name: NSApplication.willTerminateNotification))
        check(await splashSoon(.seconds(5)) { runs() == 0 }, "⌘Q stops it, as closing the window does: \(runs())")
        // One that came to its end as the app had gone: its next start finds a model, and nothing to go on with.
        let next = SplashDesk(state.splashDesk.folder)
        next.given = rig.site
        try rig.list(qwen)
        try fm.createDirectory(at: rig.dir.appendingPathComponent("models/again"), withIntermediateDirectories: true)
        next.look()
        check(await splashSoon(.seconds(5)) { next.loads.isEmpty }, "A model that is there by the next start has no Go On: \(next.loads.mapValues(\.words))")
    }

    // MARK: A model that rests

    @MainActor static func splashWakes(_ root: URL) async throws {
        let rig = try SplashRig(root, "wakes"), others = Shared(0)
        try rig.list(qwen, gguf)
        try rig.behave([:])
        let (state, folder) = try await splashDesktop(root, "wakes", rig, others: others)
        state.start(qwen, on: rig.engine, for: "claude", asks: true)
        check(await splashSoon { rig.server()?.phase == .ready && state.changesElsewhere.isEmpty }, "It runs")
        let chat = splashChat(state, folder, qwen, rig), pid = rig.server()?.pid, asked = rig.calls.count
        // Nobody else has the memory: it wakes, as ever.
        try says(rig, ["released": true])
        await state.refresh()
        let goes = await state.splash(chat)?()
        check(goes == nil && rig.server()?.pid == pid, "A model that rests is woken by the message: \(goes ?? "it goes")")
        // oMLX has taken the memory meanwhile.
        others.set(4_000)
        await state.refresh()
        let held = Task { await state.splash(chat)?() }
        check(await splashSoon { state.splashDesk.lacking?.model == qwen } && rig.calls.count == asked, "Where another engine took the memory it is asked about before")
        state.declineSplash(qwen)
        let waits = await held.value
        check(waits?.hasSuffix("Unloading Big-30B in oMLX frees 4000 GB.") == true && !chat.loads, "and with a no the message comes back, though the model still rests there: \(waits ?? "it went")")
        state.start(qwen, on: rig.engine, for: "claude", asks: true, wakes: true)
        check(await splashSoon(.seconds(5)) { state.splashDesk.lacking?.model == qwen }, "Load asks the same")
        let woken = rig.dir.appendingPathComponent("woken.txt")
        check(rig.server()?.pid == pid && !fm.fileExists(atPath: woken.path), "and nothing was stopped or loaded")
        // The person has the other go: this one loads, and doesn't only stay as it was.
        if let lacking = state.splashDesk.lacking { state.makeRoom(lacking) }
        others.set(0)
        check(await splashSoon { (try? String(contentsOf: woken, encoding: .utf8)) == qwen + "\n" && state.changesElsewhere.isEmpty } && rig.server()?.pid == pid, "Once there is room it is loaded")
        // There is room beside it, and less than Splash planned with.
        others.set(1)
        await state.refresh()
        let again = await state.splash(chat)?()
        check(again == nil && rig.server()?.pid != pid && rig.server()?.model == qwen && rig.calls.last?.contains("--max-memory ") == true, "With less left than it planned with, it starts again with that: \(again ?? "") \(rig.calls.last ?? "-")")
        let limited = rig.server()?.pid, once = await state.splash(chat)?()
        check(once == nil && rig.server()?.pid == limited, "and once is enough")
        _ = await SplashStarts.shared.stop(rig.site)
    }

    // MARK: Requests that the window doesn't know

    @MainActor static func splashOutside(_ root: URL) async throws {
        let rig = try SplashRig(root, "outside")
        try rig.list(qwen, gguf)
        try rig.behave([:])
        let (state, folder) = try await splashDesktop(root, "outside", rig)
        state.start(qwen, on: rig.engine, for: "claude", asks: true)
        check(await splashSoon { rig.server()?.phase == .ready && state.changesElsewhere.isEmpty }, "It runs")
        try says(rig, request)
        let pid = rig.server()?.pid
        state.start(gguf, on: rig.engine, for: "claude", asks: true)
        check(await splashSoon(.seconds(8)) { state.unloadRequest != nil } && rig.server()?.pid == pid, "A request of another program's is asked about before a switch, as with Unload")
        check(state.unloadRequest?.message == "Splash has one model at a time, and it is answering a request with \(qwen). Switching stops that reply." && state.unloadRequest?.act == "Switch", "in one sentence: \(state.unloadRequest?.message ?? "-")")
        state.cancelUnload()
        // A chat's message for the other model.
        let chat = splashChat(state, folder, gguf, rig), held = Task { await state.splash(chat)?() }
        check(await splashSoon(.seconds(8)) { state.unloadRequest?.next == gguf } && rig.server()?.pid == pid, "A message for another model doesn't end it either, and waits for the answer")
        state.cancelUnload()
        let words = await held.value
        check(words?.contains("it is answering a request of another program") == true && rig.server()?.pid == pid, "With a no it comes back: \(words ?? "it went")")
        // Another context window for the model that answers.
        state.choose(context: 131_072, for: qwen)
        check(await splashSoon(.seconds(8)) { state.unloadRequest?.next == qwen } && state.unloadRequest?.message.contains("answering a request") == true && rig.server()?.pid == pid, "nor does another context window: \(state.unloadRequest?.message ?? "-")")
        state.cancelUnload()
        // Confirmed, it switches. And a reply that was stopped a moment ago is no reason to ask.
        state.start(gguf, on: rig.engine, for: "claude", asks: true)
        _ = await splashSoon(.seconds(8)) { state.unloadRequest != nil }
        state.confirmUnload()
        check(await splashSoon { rig.server()?.model == gguf && rig.server()?.phase == .ready && state.changesElsewhere.isEmpty }, "Confirmed, it switches")
        let over = Task { try? await Task.sleep(for: .milliseconds(500)); try? says(rig, ["active": [[String: Any]]()]) }
        state.start(qwen, on: rig.engine, for: "claude", asks: true)
        check(await splashSoon { rig.server()?.model == qwen && rig.server()?.phase == .ready && state.changesElsewhere.isEmpty } && state.unloadRequest == nil, "One that ends in that moment isn't asked about")
        await over.value
        _ = await SplashStarts.shared.stop(rig.site)
    }

    // MARK: A server that stops

    @MainActor static func splashBack(_ root: URL) async throws {
        let rig = try SplashRig(root, "back")
        try rig.list(qwen, gguf)
        try rig.behave([qwen: ["slow": 2.5], gguf: ["load": 0.3]])
        let (state, folder) = try await splashDesktop(root, "back", rig)
        state.start(qwen, on: rig.engine, for: "claude", asks: true)
        check(await splashSoon { rig.server()?.phase == .ready && state.changesElsewhere.isEmpty }, "It runs")
        let chat = splashChat(state, folder, qwen, rig), base = rig.engine.base
        state.start(gguf, on: rig.engine, for: "claude", asks: true)
        check(await splashSoon { (try? await URLSession.shared.data(from: base.appendingPathComponent("health"))) == nil }, "Another is chosen, and its server answers nobody any more")
        check(await rig.engine.stands(qwen) == false, "While it stops it doesn't stand, whatever its record says")
        let list = await rig.engine.catalog(for: "claude")
        check(list.model(qwen)?.loaded == false, "nor is its model in memory")
        // A, B, and A again: the last one counts.
        state.start(qwen, on: rig.engine, for: "claude", asks: true)
        check(await splashSoon { rig.server()?.model == qwen && rig.server()?.phase == .ready && serving(rig) == [qwen] && state.changesElsewhere.isEmpty }, "The first chosen again is the one that runs: \(serving(rig))")
        try await Task.sleep(for: .seconds(1))
        check(rig.server()?.model == qwen && serving(rig) == [qwen], "and stays")
        // A message to it in that moment waits for its start.
        state.start(gguf, on: rig.engine, for: "claude", asks: true)
        _ = await splashSoon { (try? await URLSession.shared.data(from: base.appendingPathComponent("health"))) == nil }
        let words = await state.splash(chat)?(), answers = try? await URLSession.shared.data(from: rig.engine.base.appendingPathComponent("health"))
        check(words == nil && answers != nil && rig.server()?.model == qwen, "A message goes out once somebody is there: \(words ?? "it goes")")
        try rig.behave([:])
        _ = await SplashStarts.shared.stop(rig.site)
    }

    /// A harness in the Terminal app started it, and a chat of the window uses it too. It goes with that terminal, and its record still says ready.
    @MainActor static func splashOwner(_ root: URL) async throws {
        let holder = Process()
        holder.executableURL = URL(fileURLWithPath: "/bin/sleep")
        holder.arguments = ["120"]
        try holder.run()
        defer { if holder.isRunning { holder.terminate() } }
        let theirs = try SplashRig(root, "owner", owner: holder.processIdentifier)
        try theirs.list(qwen, gguf)
        try theirs.behave([qwen: ["slow": 4]])
        var site = theirs.site
        site.owner = getpid()
        let ours = SplashEngine(folder: theirs.folder, helper: "/nowhere/helper", given: site)
        check(await theirs.engine.prepare(qwen) == .done, "A chat in the Terminal app starts it")
        check(await splashSoon { await ours.stands(qwen) } && SplashServer.running(site).first?.own == false, "and a chat of the window can use it")
        let base = ours.base
        holder.terminate()
        check(await splashSoon { (try? await URLSession.shared.data(from: base.appendingPathComponent("health"))) == nil }, "That terminal closes, and it answers nobody any more")
        check(SplashServer.running(site).map(\.phase) == [.ending], "It counts as one that stops: \(SplashServer.running(site).map(\.phase))")
        check(await ours.prepare(qwen) == .done, "The window's next message has it started anew")
        let answers = try? await URLSession.shared.data(from: ours.base.appendingPathComponent("health"))
        check(answers != nil && SplashServer.running(site).first?.own == true, "and somebody is there for it")
        try theirs.behave([:])
        _ = await SplashStarts.shared.stop(site)
    }

    // MARK: Two models in its way

    /// Ollama never says whether it answers somebody, so each of its models is asked about before it goes, one after the other.
    @MainActor static func splashTwo(_ root: URL) async throws {
        let rig = try SplashRig(root, "two"), both: Set<String> = ["Big-30B", "Large-20B"], there = Shared(both)
        try rig.list(qwen)
        try rig.behave([:])
        let folder = root.appendingPathComponent("two-window/coffee-store").path
        try fm.createDirectory(atPath: folder, withIntermediateDirectories: true)
        var services = inert
        services.present = { $0.present() }
        services.load = { await $0.change(.load, $1) }
        services.unload = { _, id in there.update { $0.remove(id) }; return .done }
        services.activity = { $0.kind == .ollama ? nil : await $0.activity() }
        let state = PickerState(store: Store(root.appendingPathComponent("two-config")), handoff: { _ in }, chats: { _ in [] }, fetch: { await $0.catalog(for: $1) }, services: services,
                                engines: { kind, _ in kind == .splash ? rig.engine as any Engine : FakeEngine(kind: kind, answer: { _ in
                                    guard kind == .ollama else { return Catalog(state: .offline) }
                                    return Catalog(state: .ready, models: both.sorted().map { Model(id: $0, alias: "", loaded: there.get().contains($0), loading: false, favorite: false, limit: 131_072, reason: "", blocked: false, estimated: false, size: 2_000 << 30) }, engine: "Ollama")
                                }) })
        state.projects = [Project(path: folder)]
        state.path = folder
        await state.refresh()
        await state.list(rig.engine, for: "claude")
        func asked() async -> Bool {
            state.start(qwen, on: rig.engine, for: "claude", asks: true)
            return await splashSoon { state.splashDesk.lacking?.held.count == 2 }
        }
        check(await asked(), "Two of Ollama's models are in its way: \(String(describing: state.splashDesk.lacking))")
        if let lacking = state.splashDesk.lacking { state.makeRoom(lacking) }
        check(await splashSoon { state.unloadRequest != nil }, "The first is asked about, as Ollama doesn't say whether it is busy")
        let first = state.unloadRequest?.id
        state.confirmUnload()
        check(await splashSoon(.seconds(10)) { state.unloadRequest.map { $0.id != first } ?? false }, "and once it has gone the second: \(there.get().sorted())")
        state.confirmUnload()
        check(await splashSoon { rig.server()?.model == qwen && rig.server()?.phase == .ready && state.changesElsewhere.isEmpty } && there.get().isEmpty, "After both Splash starts: \(there.get().sorted())")
        _ = await SplashStarts.shared.stop(rig.site)

        // The second is kept after all.
        there.set(both)
        await state.refresh()
        check(await asked(), "They are back, and it is asked again")
        let starts = rig.calls.count
        if let lacking = state.splashDesk.lacking { state.makeRoom(lacking) }
        _ = await splashSoon { state.unloadRequest != nil }
        let one = state.unloadRequest?.id
        state.confirmUnload()
        _ = await splashSoon(.seconds(10)) { state.unloadRequest.map { $0.id != one } ?? false }
        let kept = state.unloadRequest?.id
        state.cancelUnload()
        check(await splashSoon { state.splashDesk.clearing == nil } && there.get() == Set([kept].compactMap { $0 }) && rig.calls.count == starts && rig.server() == nil, "With a no to one of them it stays, and Splash doesn't start: \(there.get().sorted())")
    }

    /// The Terminal menu calls every engine what the app calls it.
    static func splashMenu() throws {
        let script = try String(contentsOfFile: "Shellstar.command", encoding: .utf8)
        guard let start = script.range(of: "\nset_runner() {"), let end = script[start.upperBound...].range(of: "\n}\n") else { return check(false, "The script has set_runner") }
        for kind in EngineKind.allCases {
            let shell = Process(), said = Pipe()
            shell.executableURL = URL(fileURLWithPath: "/bin/bash")
            shell.arguments = ["-c", "OMLX_CLI=omlx; HELPER=helper; ENGINE=\(kind.rawValue); ENGINE_NAME=nothing" + script[start.lowerBound ..< end.upperBound] + "set_runner; printf %s \"$ENGINE_NAME\""]
            shell.standardOutput = said
            try shell.run()
            let name = String(decoding: said.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
            shell.waitUntilExit()
            check(name == kind.name, "The Terminal menu says \(kind.name): \(name)")
        }
    }

    // MARK: A question's answer

    @MainActor static func splashAnswers(_ root: URL) async throws {
        let rig = try SplashRig(root, "answers"), others = Shared(4_000)
        try rig.list(qwen, gguf)
        try rig.behave([:])
        let (state, folder) = try await splashDesktop(root, "answers", rig, others: others)

        // A message in the Chat view whose model has no room: it waits for the answer, and goes by itself.
        let sent = Shared<[String]>([]), chat = OpenChat.still(folder: folder, model: qwen, tool: "claude", phase: .starting, engine: rig.engine)
        (state.terminals.chatMode.engine, state.terminals.chatMode.trust) = ({ _, _ in GivenEngine { message in sent.update { $0.append(message.text) } } }, nil)
        state.terminals.add(chat)
        state.network.set(chat.id, NetSwitches())
        chat.beginInChat()
        guard let talk = chat.conversation else { return check(false, "It begins in the Chat view") }
        let goes = Task { try await talk.send("Round the total once") }
        check(await splashSoon { state.splashDesk.lacking?.model == qwen }, "It is asked about")
        try await Task.sleep(for: .milliseconds(400))
        check(sent.get().isEmpty && talk.refusal == nil && { if case .ended = talk.status { false } else { true } }(), "Until then the chat waits, and nothing has failed: \(talk.status)")
        if let lacking = state.splashDesk.lacking { state.makeRoom(lacking) }
        others.set(0)
        try await goes.value
        check(sent.get() == ["Round the total once"] && rig.server()?.model == qwen && talk.refusal == nil, "After Unload the message goes by itself: \(sent.get())")
        state.terminals.close(chat)

        // Another context window: the model runs, so it has to start again, also where the other engine's goes first.
        others.set(4_000)
        await state.refresh()
        let pid = rig.server()?.pid
        state.choose(context: 262_144, for: qwen)
        check(await splashSoon { state.splashDesk.lacking?.again == true }, "A start with another window is asked about as well")
        state.declineSplash(qwen)
        check(await splashSoon { SplashShelf.model(qwen, rig.site)?.context == nil } && rig.server()?.pid == pid, "Cancelled, the menu says what it runs with")
        state.choose(context: 262_144, for: qwen)
        _ = await splashSoon { state.splashDesk.lacking?.again == true }
        if let lacking = state.splashDesk.lacking { state.makeRoom(lacking) }
        others.set(0)
        check(await splashSoon { rig.server().map { $0.pid != pid && $0.phase == .ready } == true && state.changesElsewhere.isEmpty } && rig.calls.last?.contains("--max-context 262144") == true, "After Unload it starts again with the window that was chosen: \(rig.calls.last ?? "-")")
        check(SplashShelf.model(qwen, rig.site)?.context == 262_144 && state.splashDesk.chosen == nil, "which stays its own")

        // A model with experts, larger than what is left.
        try (qwen + "  2.32 GB  0f6074d4fb75\n" + gguf + "  58.0 GB  0f6074d4fb75\n").write(to: rig.dir.appendingPathComponent("list.txt"), atomically: true, encoding: .utf8)
        try fm.createDirectory(at: rig.dir.appendingPathComponent("models/again"), withIntermediateDirectories: true)
        state.splashDesk.most = 72 << 30
        others.set(20)
        await state.refresh()
        await state.list(rig.engine, for: "claude")
        state.start(gguf, on: rig.engine, for: "claude", asks: true)
        check(await splashSoon { state.splashDesk.lacking?.room == 52 }, "One that can read its experts from the disk is asked about, not refused: \(String(describing: state.splashDesk.lacking))")
        check(state.splashDesk.lacking?.words == "Big-30B is in memory. Beside it Splash has to read part of this model from the disk, which is slower. Unloading Big-30B in oMLX frees 20 GB.", "in true words: \(state.splashDesk.lacking?.words ?? "-")")
        if let lacking = state.splashDesk.lacking { state.startAnyway(lacking) }
        check(await splashSoon { rig.server()?.model == gguf && rig.server()?.phase == .ready && state.changesElsewhere.isEmpty } && rig.calls.last?.contains("--max-memory 52G") == true, "Start Anyway starts it with what is left: \(rig.calls.last ?? "-")")
        // It rests and wakes, and starts another time: nobody is asked again.
        try says(rig, ["released": true])
        let again = splashChat(state, folder, gguf, rig), wakes = await state.splash(again)?()
        check(wakes == nil && state.splashDesk.lacking == nil && rig.calls.last?.contains("--max-memory 52G") == true, "It wakes without a question: \(wakes ?? "it goes")")
        _ = await SplashStarts.shared.stop(rig.site)
        let next = await state.splash(again)?()
        check(next == nil && state.splashDesk.lacking == nil && rig.server()?.model == gguf, "and starts without one the next time: \(next ?? "it goes")")
        _ = await SplashStarts.shared.stop(rig.site)
        // Nobody is there to ask.
        state.splashDesk.agreed = [:]
        again.unattended = true
        let alone = await state.splash(again)?()
        check(alone == nil && state.splashDesk.lacking == nil && rig.calls.last?.contains("--max-memory 52G") == true, "A task of Run Later starts it so by itself: \(alone ?? "it goes")")
        _ = await SplashStarts.shared.stop(rig.site)
    }

    // MARK: What is said

    @MainActor static func splashTold(_ root: URL) async throws {
        // An engine that is there only for what it can say.
        let known = Engines.known.compactMap { $0 as? SplashEngine }
        check(known.count == 1 && known[0].given != nil && known[0].site.program == nil && !known[0].present(), "The one that only says what Splash can tell looks for nothing")
        let none = await known[0].prepare(qwen), listed = await known[0].catalog(for: "claude")
        check(none == .failed("Splash is not installed.") && listed.models.isEmpty, "and starts nothing: \(none)")
        check(SplashRoom.most <= ProcessInfo.processInfo.physicalMemory / 10 * 9 && SplashRoom.most <= OllamaEngine.graphicsMemory, "A tenth of the Mac's memory stays free, also where Metal's limit was raised")

        // Whose the server is that another model can't have.
        var other = SplashServer(pid: 1, port: 8_001, model: qwen, phase: .ready)
        check(SplashServer.foreign(other).contains("didn’t start it"), "One that the person started: \(SplashServer.foreign(other))")
        other.noted = true
        check(SplashServer.foreign(other, helps: true).contains("choose this one in \(appName)") && SplashServer.foreign(other, helps: false).contains("for a chat in the Terminal app"),
              "The app's own is never called somebody else's: \(SplashServer.foreign(other, helps: true))")
        // What Splash doesn't say isn't said for it.
        let silent = UnloadRequest(id: qwen, active: nil, engine: "Splash", chats: [], elsewhere: "splash", next: gguf)
        check(silent.message == "Splash has one model at a time, and it doesn’t say whether it is answering a request with \(qwen). Switching stops any reply.", "A server that doesn't say is asked about as that: \(silent.message)")

        // A harness that waits in a terminal hears of a start that won't come.
        let rig = try SplashRig(root, "told"), others = Shared(4_000)
        try rig.list(qwen)
        try rig.behave([:])
        let (state, folder) = try await splashDesktop(root, "told", rig, others: others)
        let chat = splashChat(state, folder, qwen, rig), engine = rig.engine, heard = Shared<[String]>([])
        func waits() { Task { let words = await engine.arrives(qwen, kept: true, pause: .milliseconds(50), patience: .seconds(60)); heard.update { $0.append(words ?? "it is there") } } }
        waits()
        state.bringForTerminal(chat)
        check(await splashSoon { state.splashDesk.lacking?.model == qwen }, "Its start is asked about")
        try await Task.sleep(for: .seconds(1.5))
        check(heard.get().isEmpty, "While the question stands it waits: \(heard.get())")
        state.declineSplash(qwen)
        check(await splashSoon(.seconds(5)) { !heard.get().isEmpty } && heard.get()[0].hasSuffix("Unloading Big-30B in oMLX frees 4000 GB."), "Cancelled, it is told why there will be none, and not in half an hour: \(heard.get())")
        // The next one doesn't take that for its own, and a yes has the model come.
        heard.set([])
        state.bringForTerminal(chat)
        waits()
        check(await splashSoon { state.splashDesk.lacking?.model == qwen } && heard.get().isEmpty, "The next one waits again")
        if let lacking = state.splashDesk.lacking { state.makeRoom(lacking) }
        others.set(0)
        check(await splashSoon { !heard.get().isEmpty } && heard.get() == ["it is there"], "and goes on once the model is there: \(heard.get())")
        _ = await SplashStarts.shared.stop(rig.site)
    }
}
