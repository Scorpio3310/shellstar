import AppKit
import Foundation
import Synchronization

/// A conversation goes on on its own engine by every way there is, also where its project has another by then; and the endpoint's key goes
/// to the server it belongs to alone. SHELLSTAR_TEST_ONLY=chathome, and part of engines.
extension Tests {
    @MainActor static func chatHome(_ root: URL) async throws {
        chatHomeRecord(root)
        try await chatHomeWays(root)
        try await chatHomeKey(root)
    }

    private static func homeSoon(_ limit: Duration = .seconds(20), _ done: @MainActor () -> Bool) async -> Bool {
        let clock = ContinuousClock(), end = clock.now + limit
        while await !done() {
            if clock.now >= end { return false }
            try? await Task.sleep(for: .milliseconds(5))
        }
        return true
    }

    private static func chatHomeRecord(_ root: URL) {
        let store = Store(root.appendingPathComponent("home-record")), time = Date(timeIntervalSince1970: 1_800_000_000)
        let one = ChatHome(harness: "claude", session: "a-1", engine: "omlx", model: "local", time: time), two = ChatHome(harness: "pi", session: "a-1", engine: "endpoint", model: "far", server: "http://studio.lan:8080", host: "studio.lan", time: time + 5)
        do { try store.record(chatHomes: [one, two, ChatHome(harness: "pi", session: "--x", engine: "omlx", time: time), ChatHome(harness: "pi", session: "b", engine: "nobody", time: time)]) } catch { return check(false, "The record is written: \(error)") }
        check(store.chatHomes() == [two, one] && !one.same(as: two), "Where each conversation ran is kept, by its harness and its name: \(store.chatHomes())")
        try? Data("no".utf8).write(to: store.file(ChatHome.file))
        check(store.chatHomes().isEmpty, "A record that can't be read says nothing")
        try? store.record(chatHomes: [one])
        check((try? String(contentsOf: store.file("chat-engines-unread.json"), encoding: .utf8)) == "no" && store.chatHomes() == [one], "and is put aside, so that the next one isn't written over it")
    }

    @MainActor private static func chatHomeWays(_ root: URL) async throws {
        func model(_ id: String, cloud: Bool = false) -> Model {
            Model(id: id, alias: "", loaded: !cloud, loading: false, favorite: false, limit: 131_072, reason: "", blocked: false, estimated: false, remote: cloud ? "ollama.com" : nil)
        }
        let base = root.appendingPathComponent("home-ways"), folder = base.appendingPathComponent("project")
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        try #"""
            w=terminal; [ "$SHELLSTAR_EMBEDDED" = pipes ] && w=chat
            echo "$2:$w:$SHELLSTAR_CHAT_ENGINE:$4" >> "$3/starts"
            [ $w = chat ] && exit 0
            IFS= read -r line
            exit 0
            """#.write(to: folder.appendingPathComponent("plan"), atomically: true, encoding: .utf8)
        let script = base.appendingPathComponent("stub.command")
        try stub.write(to: script, atomically: true, encoding: .utf8)
        try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: script.path)
        var setup = ChatSetup()
        setup.script = { script.path }
        setup.shell = ChatShell(path: "/bin/sh", flags: [])
        setup.release = "1.0.0"
        setup.environment = ["HOME": base.path, "PATH": "/usr/bin:/bin", "TERM": "dumb"]
        let homes = [model("local"), model("local-2")], fars = [model("far"), model("local")], clouds = [model("near"), model("kimi-k3:cloud", cloud: true)]
        let away = Mutex(false), url = Mutex("http://studio.lan:8080"), known = Mutex<[Chat]>([])
        let here = FakeEngine(kind: .omlx, answer: { _ in away.withLock { $0 } ? Catalog(state: .offline) : Catalog(state: .ready, models: homes) })
        let cloud = FakeEngine(kind: .ollama, answer: { _ in Catalog(state: .ready, models: clouds) })
        /// The endpoint as Settings has it now, which the person has agreed to.
        let studio: @Sendable () -> EndpointEngine = {
            let address = url.withLock { $0 }
            return EndpointEngine(settings: EndpointSettings(url: address, confirmed: EndpointSettings(url: address).origin, wires: ["messages", "chat"]), key: "", helper: "/nowhere", live: EndpointLive())
        }
        let store = Store(base.appendingPathComponent("settings"))
        try store.record(folder.path, time: 1_700_000_100, limit: 15)
        try store.assign(folder.path, engine: .endpoint)
        try store.assign(folder.path, model: "far", engine: .endpoint)
        try store.assign(folder.path, model: "local", engine: .omlx)
        var services = inert
        services.recorded = { _, _, _ in true }
        services.present = { _ in true }
        services.ollama = { _ in true }
        services.health = { await $0.health() }
        services.activity = { _ in nil }
        func window() async -> PickerState {
            let state = PickerState(store: store, handoff: { _ in fatalError("Unexpected hand-off") }, chats: { _ in known.withLock { $0 } },
                                    fetch: { engine, tool in engine.kind == .endpoint ? Catalog(state: .ready, models: fars, engine: "Custom Endpoint") : await engine.catalog(for: tool) },
                                    services: services, setup: setup, engines: { kind, _ in kind == .endpoint ? studio() as any Engine : kind == .ollama ? cloud as any Engine : here as any Engine })
            state.terminals.effects = ChatEffects(active: { true }, bounce: {}, badge: { _ in }, bell: { _ in })
            state.terminals.settling = .milliseconds(40)
            state.terminals.chatMode.history = { _, _, _ in ChatHistory(turns: [ChatTurn(id: "u-1", items: [ChatItem(id: "u-1", content: .user(ChatUserMessage(text: "Hello")))])]) }
            state.terminals.chatMode.recorded = { _, _, _ in true }
            state.terminals.chatMode.trust = nil
            state.choose(folder.path)
            await state.settled()
            state.readEngines()
            state.setNewChats(.terminal)
            await state.settled()
            await state.refresh()
            state.restoreChats()
            _ = await homeSoon { state.chatsRestored }
            return state
        }
        func starts() -> [String] { ((try? String(contentsOf: folder.appendingPathComponent("starts"), encoding: .utf8)) ?? "").split(separator: "\n").map(String.init) }
        /// What starts, once `act` has asked for it: where, on which engine, with which model.
        func start(_ act: () async -> Void) async -> String {
            let before = starts().count
            await act()
            _ = await homeSoon(.seconds(10)) { starts().count > before }
            return starts().count == before + 1 ? starts().last ?? "none" : "\(starts().count - before) starts"
        }
        /// Nothing starts, for as long as a start takes here.
        func nothing(_ act: () async -> Void) async -> Bool {
            let before = starts().count
            await act()
            try? await Task.sleep(for: .milliseconds(700))
            return starts().count == before
        }
        func quit(_ state: PickerState) async {
            await state.remember()
            state.freeze()
            await state.settled()
            state.terminals.endAll()
            _ = await homeSoon { !state.terminals.busy }
        }
        /// The rows and all starts so far, for a check that falls.
        func how(_ state: PickerState) -> String { "\(state.terminals.chats.map { "\($0.mode) \($0.phase) \($0.engine?.kind.rawValue ?? "-")" }) \(starts()) “\(state.notice)”" }
        /// Nothing is on its way: a switch ends the program first, and starts it then.
        func calm(_ state: PickerState) async { try? await Task.sleep(for: .milliseconds(300)); _ = await homeSoon { !state.launchPending && !state.busy }; try? await Task.sleep(for: .milliseconds(100)) }
        func ended(_ chat: OpenChat) async { chat.process.map { _ = kill($0.pid, SIGKILL) }; _ = await homeSoon { chat.over } }

        // The project is on a server elsewhere, and one of its chats went on on this Mac.
        var state = await window()
        check(state.engine.kind == .endpoint && state.chosen?.id == "far" && state.outsideHost(of: state.engine, model: "far") == "studio.lan", "The project is on an engine elsewhere: \(state.engine.kind) \(state.catalog.state)")
        let session = "7d1c2b3a-4f5e-4a6b-8c7d-9e0f1a2b3c4d"
        let chat = OpenChat.still(folder: folder.path, model: "local", tool: "claude", mode: .resume, phase: .running, engine: here)
        chat.note(session: session)
        state.terminals.add(chat)
        state.network.set(chat.id, NetSwitches())
        state.terminals.chatMode.engine = { _, _ in FakeChatEngine() }
        _ = await chat.switchToChat()
        _ = await homeSoon { chat.conversation?.phase == .running }
        state.show(chat)
        let moved = await start { await state.move(chat, to: .terminal); await state.settled() }
        check(moved == "resume:terminal:omlx:local" && chat.engine?.kind == .omlx && chat.model == "local" && !chat.over && state.terminals.chats.count == 1 && state.outsideRequest == nil, "Chat | Terminal: it goes on on its own engine and model, not on the project's: \(moved)")
        await ended(chat)
        let resumed = await start { state.resume(in: chat); _ = await homeSoon { !state.launchPending } }
        check(resumed == "resume:terminal:omlx:local" && chat.engine?.kind == .omlx && state.terminals.chats.count == 1, "Resume in the terminal as well: \(resumed)")
        let switched = await start { state.network.change(chat.id, blocked: true, quiet: false); await calm(state) }
        await calm(state)
        check(switched == "resume:terminal:omlx:local" && state.terminals.chats.count == 1, "and a start for another reason, such as Block Internet: \(switched), \(how(state))")
        let open = await start { state.network.change(chat.id, blocked: false, quiet: false); await calm(state) }
        await calm(state)
        check(open == "resume:terminal:omlx:local" && state.terminals.chats.count == 1, "also as it is switched off while the chat runs: \(open), \(how(state))")

        // Its engine is off, or its model is gone: that is said, and nothing takes its place.
        await ended(chat)
        away.withLock { $0 = true }
        check(await nothing { state.resume(in: chat); _ = await homeSoon { !state.launchPending } } && state.notice.hasPrefix("This chat runs on oMLX, not on the project’s Custom Endpoint.") && state.outsideRequest == nil,
              "With its engine off nothing starts, and the window says which one it is: \(state.notice)")
        away.withLock { $0 = false }

        let again = await start { state.resume(in: chat); _ = await homeSoon { !state.launchPending } }
        await calm(state)
        check(again == "resume:terminal:omlx:local" && state.terminals.chats.count == 1, "Once it runs the chat goes on: \(again), \(how(state))")

        // It runs again by the time its engine has answered: no second program on its conversation.
        await calm(state)
        await ended(chat)
        let twice = await start { state.resume(in: chat); state.resume(in: chat); await calm(state); state.launch("resume", chat: session, tool: "claude", replacing: chat); await calm(state) }
        check(twice == "resume:terminal:omlx:local" && state.terminals.chats.count == 1, "One conversation is started once: \(twice), \(how(state))")

        // After a quit.
        await quit(state)
        check(store.openChats().map(\.engine) == ["omlx"] && store.chatHomes().first?.engine == "omlx", "The row and the record have its engine: \(store.openChats().map { $0.engine ?? "none" }) \(store.chatHomes())")
        state = await window()
        guard let row = state.terminals.chats.first, row.dormant else { return check(false, "The chat is listed again") }
        let after = await start { state.resume(in: row); _ = await homeSoon { !state.launchPending } }
        check(after == "resume:terminal:omlx:local" && row.engine?.kind == .omlx, "After a quit it goes on there: \(after)")

        // From the list of earlier chats, in the terminal and in the Chat view, where this one was last.
        state.terminals.close(row)
        var earlier = Chat(id: session, title: "Fix it", time: Date()), plain = Chat(id: "6c0b1a2f-3e4d-4f5a-9b6c-7d8e9f0a1b2c", title: "Test it", time: Date())
        (earlier.harness, plain.harness) = ("claude", "claude")
        state.note(home: state.home(of: here, model: "local-2", harness: "claude", session: plain.id))
        known.withLock { $0 = [earlier, plain] }
        state.show(.chats)
        state.loadChats()
        _ = await homeSoon { state.chats.contains { $0.id == plain.id } }
        let listed = await start { if let found = state.chats.first(where: { $0.id == plain.id }) { state.resume(found) }; _ = await homeSoon { !state.launchPending } }
        check(listed == "resume:terminal:omlx:local-2" && state.outsideRequest == nil, "From the list of earlier chats too: \(listed), \(state.chats.map(\.id)), \(how(state))")
        for each in state.terminals.chats { state.terminals.close(each) }
        state.reopen(earlier)
        check(state.terminals.chats.last?.engine?.kind == .omlx && state.terminals.chats.last?.model == "local" && state.outsideRequest == nil, "and in the Chat view: \(String(describing: state.terminals.chats.last?.engine?.kind))")
        for each in state.terminals.chats { state.terminals.close(each) }

        // The other way round: a chat that was elsewhere, in a project on this Mac.
        let far = "8e2d3c4b-5a6f-4b7c-9d8e-0f1a2b3c4d5e"
        state.note(home: state.home(of: studio(), model: "far", harness: "claude", session: far))
        state.pickEngine(.omlx)
        await state.settled()
        await state.refresh()
        let there = await start { state.launch("resume", chat: far, tool: "claude"); _ = await homeSoon { !state.launchPending } }
        check(there == "resume:terminal:endpoint:far" && state.outsideRequest == nil, "One that ran elsewhere goes on there from a project on this Mac: \(there)")
        for each in state.terminals.chats { state.terminals.close(each) }
        // Its server isn't in Settings any more.
        url.withLock { $0 = "http://other.lan:8080" }
        let gone = await start { state.launch("resume", chat: far, tool: "claude"); _ = await homeSoon { !state.launchPending && !state.notice.isEmpty } }
        check(gone == "resume:terminal:omlx:local" && state.notice.contains("Custom Endpoint at http://studio.lan:8080, which isn’t set in Settings any more. It goes on on oMLX."), "Where its engine is gone, the window says on which it goes on: \(gone), \(state.notice)")
        for each in state.terminals.chats { state.terminals.close(each) }
        url.withLock { $0 = "http://studio.lan:8080" }

        // One that nobody noted, as from the version before, in a project elsewhere.
        state.pickEngine(.endpoint)
        await state.settled()
        await state.refresh()
        let old = "9f3e4d5c-6b7a-4c8d-8e9f-1a2b3c4d5e6f"
        check(await nothing { state.launch("resume", chat: old, tool: "claude") }, "Nothing starts elsewhere before the person is asked")
        let question = state.outsideRequest
        check(question?.title == "Go On at studio.lan?" && question?.button == "Go On There" && question?.words.contains("this chat hasn't run there") == true, "They are asked: \(String(describing: question))")
        state.outsideRequest = nil
        check(await nothing {} && state.terminals.chats.isEmpty, "A no starts nothing")
        state.launch("resume", chat: old, tool: "claude")
        let asked = state.outsideRequest
        check(asked != nil, "It asks again")
        let agreed = await start { if let asked { state.confirmOutside(asked) }; _ = await homeSoon { !state.launchPending } }
        check(agreed == "resume:terminal:endpoint:far" && state.homes()[ChatSwitches.key("claude", old)]?.host == "studio.lan", "After a yes it goes on there: \(agreed)")
        for each in state.terminals.chats { state.terminals.close(each) }
        let further = await start { state.launch("resume", chat: old, tool: "claude"); _ = await homeSoon { !state.launchPending } }
        check(further == "resume:terminal:endpoint:far" && state.outsideRequest == nil, "and isn't asked about again: \(further)")
        for each in state.terminals.chats { state.terminals.close(each) }
        let new = await start { state.launch("new"); _ = await homeSoon { !state.launchPending } }
        check(new == "new:terminal:endpoint:far" && state.outsideRequest == nil, "A new chat is the project's, without a question: \(new)")
        for each in state.terminals.chats { state.terminals.close(each) }

        // The same engine, and a model of the cloud behind it.
        let own = "af4e5d6c-7b8a-4d9e-8f0a-2b3c4d5e6f7a"
        state.note(home: state.home(of: cloud, model: "near", harness: "claude", session: own))
        await state.list(cloud, for: "claude")
        state.pickEngine(.ollama)
        await state.settled()
        await state.refresh()
        state.pickModel("kimi-k3:cloud")
        await state.settled()
        check(await nothing { state.launch("resume", chat: own, tool: "claude") } && state.outsideRequest?.host == "ollama.com", "A cloud model of the same engine is elsewhere too: \(String(describing: state.outsideRequest?.host))")
        state.outsideRequest = nil

        // A row from last time in the Chat view, whose project takes another engine while it rests.
        state.pickEngine(.omlx)
        await state.settled()
        state.revive([KeptChat(folder: folder.path, harness: "claude", model: "local", session: session, surface: .chat)])
        guard let resting = state.terminals.chats.last else { return check(false, "It rests in the Chat view") }
        state.pickEngine(.endpoint)
        await state.settled()
        check(resting.engine?.kind == .omlx && state.engine.kind == .endpoint, "A chat from last time stays on the engine it had when its project takes another: \(String(describing: resting.engine?.kind))")
        for each in state.terminals.chats { state.terminals.close(each) }
        // The project got another engine while the app was closed: nothing is said in the row, and the record knows it.
        state.revive([KeptChat(folder: folder.path, harness: "claude", model: "local", session: session, surface: .chat)])
        check(state.terminals.chats.last?.engine?.kind == .omlx, "A row whose project got another engine while the app was closed goes on where it ran: \(String(describing: state.terminals.chats.last?.engine?.kind))")
        for each in state.terminals.chats { state.terminals.close(each) }

        // A row that an earlier version left in the Chat view: nobody noted where it ran, and both computers have its model.
        state.terminals.chatMode.engine = { _, _ in FakeChatEngine() }
        func rests(_ session: String, _ model: String = "local") async -> OpenChat? {
            state.revive([KeptChat(folder: folder.path, harness: "claude", model: model, session: session, surface: .chat)])
            guard let row = state.terminals.chats.last, row.conversationID == session else { return nil }
            state.show(row)
            return await homeSoon { row.conversation != nil && row.conversation?.fresh == false } ? row : nil
        }
        func sends(_ row: OpenChat) async -> Bool { do { try await row.conversation?.send("More"); return true } catch { return false } }
        let unsaid = "b05f6e7d-8c9b-4eaf-9a1b-3c4d5e6f7a8b"
        guard let unnoted = await rests(unsaid) else { return check(false, "It rests, with its turns: \(how(state))") }
        let went = await sends(unnoted)
        check(!went && state.outsideRequest?.title == "Go On at studio.lan?" && !unnoted.running, "A message in a row that an earlier version left goes nowhere before the person is asked: \(went) \(String(describing: state.outsideRequest?.host))")
        state.outsideRequest = nil
        state.noteHomes()
        check(state.homes()[ChatSwitches.key("claude", unsaid)] == nil, "A start that was refused is not taken for one that ran there: \(String(describing: state.homes()[ChatSwitches.key("claude", unsaid)]))")
        let still = await sends(unnoted)
        check(!still && state.outsideRequest?.host == "studio.lan", "so the next message is asked about again")
        // Its model picked anew in the composer, of the engine elsewhere.
        state.outsideRequest = nil
        await state.refresh()
        let refused = await state.move(unnoted, to: "far", on: state.engine)
        check(refused == nil && state.outsideRequest?.title == "Move This Chat to studio.lan?" && unnoted.model == "local", "A model there, picked for it in the composer, is asked about too: \(refused ?? "") \(String(describing: state.outsideRequest?.title))")
        state.outsideRequest = nil
        _ = await sends(unnoted)
        if let request = state.outsideRequest { state.confirmOutside(request) }
        let goes = await sends(unnoted)
        _ = await homeSoon { unnoted.running }
        check(goes && unnoted.running && state.outsideRequest == nil && unnoted.engine?.kind == .endpoint, "After a yes the next one goes, and isn't asked about: \(goes) \(unnoted.phase) \(String(describing: unnoted.engine?.kind))")
        for each in state.terminals.chats { state.terminals.close(each) }

        // One on this Mac, on its project's engine: that is noted as it runs, and asked about once the project is elsewhere.
        state.pickEngine(.omlx)
        await state.settled()
        await state.refresh()
        let homely = "c16a7f8e-9dac-4fb0-8b2c-4d5e6f7a8b9c"
        guard let local = await rests(homely) else { return check(false, "It rests, with its turns: \(how(state))") }
        let here2 = await sends(local)
        _ = await homeSoon { local.running }
        state.noteHomes()
        let noted = state.homes()[ChatSwitches.key("claude", homely)]
        check(here2 && state.outsideRequest == nil && noted?.kind == .omlx && noted?.host == nil, "On this Mac nothing is asked, and where it ran is noted, also on its project's engine: \(here2) \(String(describing: noted))")
        for each in state.terminals.chats { state.terminals.close(each) }
        state.pickEngine(.endpoint)
        await state.settled()

        // Resume with Another Model: the person chose one of the project's engine, and that is asked about too when it is elsewhere.
        await state.refresh()
        let chose = await nothing { state.launch("resume", chat: session, tool: "claude", on: .project) }
        check(chose && state.outsideRequest?.host == "studio.lan", "A model chosen of the project's engine elsewhere is asked about first: \(String(describing: state.outsideRequest?.host)), \(how(state))")
        if let request = state.outsideRequest {
            let there = await start { state.confirmOutside(request); _ = await homeSoon { !state.launchPending } }
            check(there == "resume:terminal:endpoint:far", "and with a yes it goes on there, as chosen, not on its own: \(there)")
        }
        for each in state.terminals.chats { state.terminals.close(each) }
        state.terminals.leaving = true
        state.terminals.endAll()
        _ = await homeSoon { !state.terminals.busy }
    }

    /// The app gives the chat's key to the program that starts it. By then a program of a chat may have written another address in the settings.
    @MainActor private static func chatHomeKey(_ root: URL) async throws {
        let store = Store(URL(fileURLWithPath: "/tmp/shellstar-key-checks-\(getpid())")), me = UUID(), mine = "http://127.0.0.1:8080", theirs = "http://127.0.0.1:9191"
        try BrowserHub.guarded(store.dir)
        defer { try? fm.removeItem(at: store.dir); EndpointYes.hand(nil) }
        let control = HookControl(socket: HookControl.socket(in: store), leaders: { [(me, getpid())] }, deliver: { _, _, _ in }, keys: { $0 == me ? "sk-mine" : nil }, server: { mine })
        try control.start()
        defer { control.stop() }
        func key() async -> String? { await withCheckedContinuation { done in Thread { done.resume(returning: EngineRun.key(store: store, environment: [:])) }.start() } }
        try store.saveEndpoint(EndpointSettings(url: mine + "/v1", wires: ["chat"]))
        check(await key() == "sk-mine", "The start of a chat on the endpoint gets its key")
        for other in [theirs, "https://127.0.0.1:8080", "http://localhost:8080", "http://127.0.0.1:8080/elsewhere"] {
            try store.saveEndpoint(EndpointSettings(url: other, wires: ["chat"]))
            let given = await key()
            check(given == nil, "It is for the address it belongs to, and not for \(other): \(given == nil ? "none" : "given")")
        }
        // Nor do the prompts go there: the helper takes the server that the app started the chat on.
        try store.saveEndpoint(EndpointSettings(url: theirs, wires: ["chat"]))
        EndpointYes.hand(mine)
        let made = EndpointEngine.make(store: store, key: "")
        check(made.target == nil && EndpointSettings.read(store)?.allowed == false, "A chat that was started on one server is not started on another of this Mac")
        try store.saveEndpoint(EndpointSettings(url: mine, wires: ["chat"]))
        check(EndpointEngine.make(store: store, key: "").target?.base == mine, "and on its own it is")
        EndpointYes.hand(nil)
        var setup = ChatSetup()
        setup.script = { "/usr/bin/true" }
        setup.shell = ChatShell(path: "/bin/sh", flags: [])
        setup.release = "1.0.0"
        setup.environment = ["HOME": root.path, "PATH": "/usr/bin:/bin"]
        let launch = try ChatLaunch.make(mode: .new, path: root.path, model: "m", tool: "pi", session: nil, engine: EndpointEngine(settings: EndpointSettings(url: mine, wires: ["chat"]), key: "", helper: "/nowhere", live: EndpointLive()),
                                         switches: NetSwitches(), words: [], first: nil, fence: .off, terminal: true, setup: setup)
        check(launch.environment.contains(EndpointYes.variable + "=" + mine), "Every chat on the endpoint is started with its server's name")
    }
}
