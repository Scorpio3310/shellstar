import AppKit
import Foundation
import Synchronization

/// The yes to an endpoint outside this Mac: only from the app's own record, whatever the settings folder says; and the question before a
/// chat that has begun goes to another computer. SHELLSTAR_TEST_ONLY=endpointyes, and part of engines.
extension Tests {
    @MainActor static func endpointYes(_ root: URL) async throws {
        defer { EndpointYes.vault = nil; EndpointYes.hand(nil); EndpointYes.patience = 0.25; EndpointYes.pause = 10 }
        try await endpointYesFile(root)
        try await endpointYesLocked(root)
        try await endpointYesWindow(root)
        try await endpointYesMove(root)
    }

    private static func yesSoon(_ limit: Duration = .seconds(20), _ done: @MainActor () -> Bool) async -> Bool {
        let clock = ContinuousClock(), end = clock.now + limit
        while await !done() {
            if clock.now >= end { return false }
            try? await Task.sleep(for: .milliseconds(5))
        }
        return true
    }
    private static func yesData(_ origin: String) -> Data { Data(#"{"origin":"\#(origin)"}"#.utf8) }
    /// The settings as any program of a chat can write them: the project on the endpoint, its address, and the yes to it.
    private static func yesForged(_ store: Store, _ url: String, project: String? = nil) throws {
        try fm.createDirectory(at: store.dir, withIntermediateDirectories: true)
        if let project { try JSONSerialization.data(withJSONObject: [project: "endpoint"]).write(to: store.file(Store.engines)) }
        try JSONSerialization.data(withJSONObject: ["url": url, "confirmed": EndpointSettings(url: url).origin, "wires": ["messages", "chat"]]).write(to: store.file(EndpointSettings.file))
    }

    private static func endpointYesFile(_ root: URL) async throws {
        let store = Store(root.appendingPathComponent("yes-file")), url = "http://studio.lan:8080", vault = NetworkVaultStandIn()
        EndpointYes.vault = vault
        try yesForged(store, url)
        let forged = EndpointSettings.read(store)
        check(forged?.url == url && forged?.confirmed == "" && forged?.allowed == false && EndpointEngine.make(store: store).target == nil,
              "A yes in the settings folder is none: \(String(describing: forged))")
        let here = Store(root.appendingPathComponent("yes-here")), reads = vault.now.reads
        try yesForged(here, "http://127.0.0.1:8080")
        EndpointYes.vault = vault
        check(EndpointSettings.read(here)?.allowed == true && vault.now.reads == reads, "An endpoint on this Mac needs none, and the Keychain isn't asked")

        EndpointYes.say("http://studio.lan:8080")
        await EndpointYes.settled()
        check(EndpointSettings.read(store)?.allowed == true && vault.now.word == .holds(yesData(url)), "The person's own counts, and is the app's record: \(vault.now.word)")
        let engine = EndpointEngine.make(store: store)
        try store.saveEndpoint(engine.settings)
        let text = (try? String(contentsOf: store.file(EndpointSettings.file), encoding: .utf8)) ?? ""
        check(!text.contains("confirmed") && text.contains(url) && engine.target != nil, "The file has the address and no yes: \(text)")
        // The app, started again.
        EndpointYes.vault = vault
        check(EndpointSettings.read(store)?.allowed == true, "It counts after a start")
        for other in ["http://studio.lan:9090", "https://studio.lan:8080", "http://elsewhere.lan:8080", "http://studio.lan.evil.example:8080"] {
            try yesForged(store, other)
            check(EndpointSettings.read(store)?.allowed == false && EndpointEngine.make(store: store).target == nil, "and for that server alone, not for \(other)")
        }
        for (word, what) in [(NetworkVaultWord.refused, "can't be read"), (.replaced, "another program wrote"), (.holds(Data("no".utf8)), "says nothing"), (.holds(yesData("studio.lan")), "names no server")] {
            EndpointYes.vault = NetworkVaultStandIn(word)
            try yesForged(store, url)
            check(EndpointSettings.read(store)?.allowed == false && !EndpointYes.waiting, "A record that \(what) is no yes")
        }

        // The helper in a chat goes by what the app gave it, and not by what the file says by then.
        EndpointYes.vault = NetworkVaultStandIn(.locked)
        EndpointYes.hand(url)
        let given = EndpointSettings.read(store)?.allowed
        try yesForged(store, "http://elsewhere.lan:8080")
        check(given == true && EndpointSettings.read(store)?.allowed == false, "A chat's helper takes the address that the app started the chat on, and no other")
    }

    private static func endpointYesLocked(_ root: URL) async throws {
        let store = Store(root.appendingPathComponent("yes-locked")), url = "http://studio.lan:8080", vault = NetworkVaultStandIn(.holds(yesData("http://studio.lan:8080")))
        try yesForged(store, url)
        EndpointYes.pause = 0.05
        vault.state.withLock { $0.locked = true }
        EndpointYes.vault = vault
        check(EndpointSettings.read(store)?.allowed == false && EndpointYes.waiting, "While the Keychain is locked there is no yes for now")
        vault.state.withLock { $0.locked = false }
        check(await yesSoon { EndpointSettings.read(store)?.allowed == true } && !EndpointYes.waiting, "and once it is open there is, without anybody asking")

        // Said while it is locked.
        vault.state.withLock { $0.locked = true }
        EndpointYes.vault = vault
        EndpointYes.say("http://other.lan:1")
        await EndpointYes.settled()
        try yesForged(store, "http://other.lan:1")
        let before = vault.now.word
        check(EndpointSettings.read(store)?.allowed == true && before == .holds(yesData(url)), "What the person says meanwhile counts, and takes nothing away")
        vault.state.withLock { $0.locked = false }
        check(await yesSoon { vault.now.word == .holds(yesData("http://other.lan:1")) }, "It is written once it is open: \(vault.now.word)")
        EndpointYes.say(nil)
        await EndpointYes.settled()
        check(EndpointSettings.read(store)?.allowed == false && vault.now.word == .empty, "Taken back, nothing is left of it")

        // A Keychain that answers late keeps nobody waiting for long.
        EndpointYes.vault = NetworkVaultStandIn(.holds(yesData(url)), wait: .seconds(1))
        try yesForged(store, url)
        let clock = ContinuousClock(), began = clock.now, first = EndpointSettings.read(store)?.allowed, took = clock.now - began
        check(first == false && took < .milliseconds(900) && EndpointYes.waiting, "One that answers late is waited for a moment: \(took)")
        check(await yesSoon { EndpointSettings.read(store)?.allowed == true }, "and heard when it does")
    }

    /// What a review showed on the version before: a chat's program puts a project on an endpoint of its own, with the yes to it.
    @MainActor private static func endpointYesWindow(_ root: URL) async throws {
        let stub = try StubServer(), dir = root.appendingPathComponent("yes-window"), project = dir.appendingPathComponent("project"), vault = NetworkVaultStandIn()
        defer { stub.stop() }
        try fm.createDirectory(at: project, withIntermediateDirectories: true)
        stub.answers.withLock { $0["GET /v1/models"] = (200, #"{"data":[{"id":"served-model","object":"model"}]}"#); $0["POST /v1/messages"] = (400, #"{"error":"messages must not be empty"}"#) }
        // For the app another computer, by how it is written; it leads to the stand-in here, so that a request would be seen.
        let url = "http://127.1:\(stub.port)", origin = EndpointSettings(url: url).origin
        check(!EndpointSettings(url: url).loopback, "The address is not one of this Mac's for the app")
        func window() async throws -> PickerState {
            let store = Store(dir.appendingPathComponent("settings"))
            try store.record(project.path, time: 1_700_000_100, limit: 15)
            var services = inert
            services.present = { _ in true }
            services.health = { await $0.health() }
            let state = PickerState(store: store, handoff: { _ in }, chats: { _ in [] }, fetch: { await $0.catalog(for: $1) }, services: services)
            state.choose(project.path)
            await state.settled()
            state.readEngines()
            await state.refresh()
            return state
        }
        try yesForged(Store(dir.appendingPathComponent("settings")), url, project: project.path)
        EndpointYes.vault = vault
        let state = try await window()
        let checked = await state.engine.health(), looked = await (state.engine as? EndpointEngine)?.examined()
        check(state.engine.kind == .endpoint && state.catalog.state == .localOnly && state.catalog.models.isEmpty && checked == .localOnly && looked?.target == nil && stub.asked.withLock { $0 }.isEmpty,
              "The settings alone get nothing sent there, not even the question for its models: \(state.catalog.state), \(stub.asked.withLock { $0 })")
        let question = state.outsideRequest
        check(question?.host == "127.1" && question?.title == "Send Chats to 127.1?" && question?.button == "Send Chats There" && question?.words.contains("address is \(url). If you didn't set it yourself, choose Cancel.") == true
              && question?.words.contains("Every prompt, file and reply") == true && !state.enabled(.newChat), "The person is asked, with the address and what goes there: \(String(describing: question?.words))")
        state.outsideRequest = nil
        state.readEngines()
        await state.refresh()
        check(state.outsideRequest == nil && state.catalog.state == .localOnly && vault.now.writes == 0 && stub.asked.withLock { $0 }.isEmpty, "A no stays one: nothing is asked again, sent or kept")
        // The way back to the question: at the page's field, on a chat's card, and in Settings.
        let word = ProjectWord.of(state)
        check(word.text == "The endpoint's address isn't confirmed" && word.button == "Allow…" && word.tone == .warning, "The page's field says it, with the button that helps: \(word)")
        state.act(on: word) {}
        check(state.outsideRequest == question, "Allow… asks again, also after a no")
        let stuck = OpenChat.still(folder: project.path, model: "served-model", tool: "claude", phase: .running, engine: state.engine)
        let near = OpenChat.still(folder: project.path, model: "local", tool: "claude", phase: .running, engine: FakeEngine(kind: .omlx, answer: { _ in Catalog(state: .ready) }))
        for chat in [stuck, near] { state.network.set(chat.id, NetSwitches()); state.terminals.add(chat) }
        check(state.endpointUnsaid(of: stuck) && !state.endpointUnsaid(of: near), "A chat on that endpoint has the button in place of Restart, and one on another engine doesn't")

        // The keys. Return stays with the question's own Cancel.
        func key(_ code: UInt16, _ characters: String, _ flags: NSEvent.ModifierFlags = [], repeats: Bool = false) -> NSEvent {
            NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags, timestamp: 0, windowNumber: 0, context: nil, characters: characters, charactersIgnoringModifiers: characters, isARepeat: repeats, keyCode: code)!
        }
        check(!state.cancelsOutside(key(36, "\r")) && !state.cancelsOutside(key(47, ".")) && state.outsideRequest != nil, "Return and a full stop are not taken from the question")
        check(state.cancelsOutside(key(53, "\u{1B}")) && state.outsideRequest == nil && stub.asked.withLock { $0 }.isEmpty && vault.now.writes == 0, "Escape cancels")
        check(state.cancelsOutside(key(53, "\u{1B}", repeats: true)) && !state.cancelsOutside(key(53, "\u{1B}")), "What it repeats while it is held goes to nobody, and the next one is the window's again")
        state.askEndpoint()
        check(state.cancelsOutside(key(47, ".", .command)) && state.outsideRequest == nil && !state.cancelsOutside(key(47, ".", .command)), "So does Command-period")
        state.askEndpoint()
        state.show(.models)
        check(state.screen == .models && !state.asksOutside && !state.cancelsOutside(key(53, "\u{1B}")) && state.outsideRequest != nil, "While a sheet is in front the question waits behind it, and Escape is the sheet's")
        state.outsideRequest = nil
        state.askEndpoint(settings: true)
        check(state.outsideRequest?.asker == .settings && state.asksOutside && state.cancelsOutside(key(53, "\u{1B}")) && state.outsideRequest == nil, "Asked in Settings, it is answered there, whatever the main window shows")
        state.show(.projects)
        check(EndpointControl.unsaid == "Not allowed yet. Nothing is sent there." && state.endpointUnsaid, "Settings says how it stands")
        // From Settings, as at first.
        check(!state.setEndpoint(address: url, key: "") && state.endpointQuestion?.origin == origin, "In Settings the same address waits for the yes")
        state.endpointQuestion = nil

        guard let question else { return }
        state.confirmOutside(question)
        await state.settled()
        await EndpointYes.settled()
        await state.refresh()
        check(state.catalog.models.map(\.id) == ["served-model"] && vault.now.word == .holds(yesData(origin)) && !stub.asked.withLock { $0 }.isEmpty && state.outsideRequest == nil,
              "After the yes its models are there, and the yes is kept: \(state.catalog.state), \(vault.now.word)")
        check(!state.endpointUnsaid && !state.endpointUnsaid(of: stuck) && (stuck.engine as? EndpointEngine)?.settings.allowed == true && state.otherEngine(of: stuck) == nil && near.engine?.kind == .omlx
              && ProjectWord.of(state).act != .allow, "and nothing offers to allow it any more: the chat that waited can start there")
        for chat in state.terminals.chats { state.terminals.close(chat) }
        // Started again, and the file changed by a program meanwhile.
        EndpointYes.vault = vault
        let next = try await window()
        check(next.engine.kind == .endpoint && next.catalog.models.map(\.id) == ["served-model"] && next.outsideRequest == nil, "The next start asks nothing more: \(next.catalog.state)")
        let asked = stub.asked.withLock { $0.count }
        try yesForged(Store(dir.appendingPathComponent("settings")), "http://localhost.:\(stub.port)", project: project.path)
        next.readEngines()
        next.select(next.projects.first { $0.path == project.path }!)
        await next.settled()
        await next.refresh()
        check(next.catalog.state == .localOnly && next.outsideRequest?.host == "localhost." && stub.asked.withLock { $0.count } == asked, "Another address in the file is another server, and asked about: \(String(describing: next.outsideRequest?.host))")
        next.outsideRequest = nil
        // Back to this Mac: the yes goes.
        try yesForged(Store(dir.appendingPathComponent("settings")), url, project: project.path)
        next.readEngines()
        check(next.setEndpoint(address: "http://127.0.0.1:\(stub.port)", key: ""), "An address on this Mac is taken at once")
        await next.settled()
        await EndpointYes.settled()
        check(vault.now.word == .empty && next.endpoint?.allowed == true, "and with it the yes to the one before is gone")
    }

    @MainActor private static func endpointYesMove(_ root: URL) async throws {
        EndpointYes.vault = nil
        func model(_ id: String, cloud: Bool = false) -> Model {
            Model(id: id, alias: "", loaded: !cloud, loading: false, favorite: false, limit: 131_072, reason: "", blocked: false, estimated: false, remote: cloud ? "ollama.com" : nil)
        }
        let folder = root.appendingPathComponent("yes-move"), url = "http://studio.lan:8080"
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        try Store(folder.appendingPathComponent("settings")).saveEndpoint(EndpointSettings(url: url))
        EndpointYes.say(url)
        await EndpointYes.settled()
        let homes = [model("local")], clouds = [model("near"), model("kimi-k3:cloud", cloud: true)], fars = [model("far")]
        let here = FakeEngine(kind: .omlx, answer: { _ in Catalog(state: .ready, models: homes) })
        let cloud = FakeEngine(kind: .ollama, answer: { _ in Catalog(state: .ready, models: clouds) })
        let studio = EndpointEngine(settings: EndpointSettings(url: url, confirmed: url, wires: ["messages", "chat"]), key: "", helper: "/nowhere", live: EndpointLive())
        var services = inert
        services.present = { _ in true }
        services.ollama = { _ in true }
        let state = PickerState(store: Store(folder.appendingPathComponent("settings")), handoff: { _ in }, chats: { _ in [] },
                                fetch: { engine, tool in engine.kind == .endpoint ? Catalog(state: .ready, models: fars, engine: "Custom Endpoint") : await engine.catalog(for: tool) }, services: services,
                                engines: { kind, _ in kind == .endpoint ? studio as any Engine : kind == .ollama ? cloud as any Engine : here as any Engine })
        state.catalog = here.answer("claude")
        state.terminals.effects = ChatEffects(active: { true }, bounce: {}, badge: { _ in }, bell: { _ in })
        let made = Shared(0)
        func chat(begun: Bool) -> (OpenChat, ChatSessionController) {
            let chat = OpenChat.still(folder: folder.path, model: "local", tool: "claude", phase: .running, engine: here)
            state.terminals.add(chat)
            state.network.set(chat.id, NetSwitches())
            let talk = ChatSessionController(harness: "claude", folder: folder.path, model: "local", permission: .ask, session: UUID().uuidString.lowercased(), owns: ChatEffort.Owns()) { _ in
                made.update { $0 += 1 }
                return FakeChatEngine()
            }
            chat.enterChat(talk, resting: false)
            talk.recorded = begun
            talk.load(nil)
            state.show(chat)
            return (chat, talk)
        }
        let (one, talk) = chat(begun: true)
        talk.begin()
        _ = await yesSoon { talk.running }
        for engine in [studio as any Engine, cloud] { await state.list(engine, for: "claude") }
        state.readEngines()
        guard let row = ModelChoices(state, chat: one, conversation: talk).rows.first(where: { $0.model == "far" }) else { return check(false, "The endpoint's model is listed") }
        let starts = made.get()
        state.choose(model: row, one, talk, talk.panels)
        let asks = await yesSoon { state.outsideRequest != nil }, question = state.outsideRequest
        check(asks && question?.title == "Move This Chat to studio.lan?" && question?.button == "Move" && question?.words.hasPrefix("That is not this Mac. The whole conversation so far goes there") == true
              && one.engine?.kind == .omlx && one.model == "local" && made.get() == starts && talk.running && !state.enabled(.newChat),
              "Before a chat that has begun moves to another computer, the person is asked, and nothing has moved yet: \(String(describing: question))")
        state.outsideRequest = nil
        try await Task.sleep(for: .milliseconds(100))
        check(one.engine?.kind == .omlx && made.get() == starts, "Cancel leaves it where it is")
        let again = await state.move(one, to: "far", on: studio)
        guard again == nil, let question = state.outsideRequest else { return check(false, "The next try asks again: \(again ?? "nothing")") }
        state.confirmOutside(question)
        let went = await yesSoon { one.engine?.kind == .endpoint && one.model == "far" && made.get() == starts + 1 }
        check(went && state.outsideRequest == nil, "After Move it goes on there: \(String(describing: one.engine?.kind)) \(one.model)")

        // Back, and on: nothing on this Mac is asked about, a model in the cloud is.
        _ = await yesSoon { talk.running && !talk.busy }
        let back = await state.move(one, to: "local", on: here)
        let home = await yesSoon { one.engine?.kind == .omlx }
        check(home && back == nil && state.outsideRequest == nil, "Back to this Mac it goes without a question: \(back ?? "nothing")")
        _ = await yesSoon { talk.running && !talk.busy }
        let near = await state.move(one, to: "near", on: cloud)
        let beside = await yesSoon { one.engine?.kind == .ollama && one.model == "near" }
        check(beside && near == nil && state.outsideRequest == nil, "and to another engine here as well: \(near ?? "nothing")")
        _ = await yesSoon { talk.running && !talk.busy }
        _ = await state.move(one, to: "local", on: here)
        _ = await yesSoon { one.engine?.kind == .omlx && talk.running && !talk.busy }
        _ = await state.move(one, to: "kimi-k3:cloud", on: cloud)
        check(state.outsideRequest?.host == "ollama.com" && one.engine?.kind == .omlx, "A cloud model behind an engine here is not on this Mac either: \(String(describing: state.outsideRequest?.host))")
        state.outsideRequest = nil
        await talk.end()

        // Nothing was said yet: nothing goes along.
        let (new, words) = chat(begun: false)
        let free = await state.move(new, to: "far", on: studio)
        let moved = await yesSoon { new.engine?.kind == .endpoint }
        check(moved && free == nil && state.outsideRequest == nil, "A chat in which nothing was said is not asked about: \(free ?? "nothing")")
        await words.end()
        for each in state.terminals.chats { state.terminals.close(each) }
    }
}
