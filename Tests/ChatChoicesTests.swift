import AppKit
import SwiftUI

/// The buttons under a field and the model's panel in a chat: what they say, another engine for a chat that goes on, and the
/// keys while a panel is open. The page's own are in ProjectPageTests.swift. Part of SHELLSTAR_TEST_ONLY=chatcommands.
extension Tests {
    @MainActor static func chatChoices(_ root: URL) async throws {
        func model(_ id: String, _ size: Int = 128, cloud: Bool = false) -> Model {
            Model(id: id, alias: "", loaded: !cloud, loading: false, favorite: false, limit: size * 1024, reason: "", blocked: false, estimated: false, remote: cloud ? "ollama.com" : nil)
        }
        let shared = "Qwen3.8-27B-oQ4e-mtp", folder = root.appendingPathComponent("choices", isDirectory: true)
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        let asked = Shared<[String]>([]), silent = Shared(false)
        let first = [model(shared), model("only-omlx")], second = [model("only-ollama"), model("kimi-k3:cloud", 256, cloud: true)], third = [model("only-endpoint")]
        let fakes: [EngineKind: FakeEngine] = [
            .omlx: FakeEngine(kind: .omlx, answer: { _ in Catalog(state: .ready, models: first) }),
            .ollama: FakeEngine(kind: .ollama, answer: { _ in silent.get() ? Catalog(state: .offline) : Catalog(state: .ready, models: second) }),
            .endpoint: FakeEngine(kind: .endpoint, capabilities: [.details], answer: { _ in Catalog(state: .ready, models: third) },
                                  target: Recipe.Target(base: "http://127.0.0.1:1", name: "Custom Endpoint", key: "a-key")),
        ]
        func window(_ harness: String) -> (PickerState, OpenChat, ChatSessionController, Shared<Int>) {
            var services = inert
            services.present = { _ in true }
            services.ollama = { _ in true }
            let store = Store(root.appendingPathComponent("choices-" + UUID().uuidString.prefix(6)))
            // One with an address, and one without.
            if harness == "copilot" { try? store.saveEndpoint(EndpointSettings(url: "http://127.0.0.1:1")) }
            let state = PickerState(store: store, handoff: { _ in }, chats: { _ in [] },
                                    fetch: { engine, tool in asked.update { $0.append(engine.kind.rawValue) }; return await engine.catalog(for: tool) }, services: services, engines: { kind, _ in fakes[kind] ?? FakeEngine(kind: kind, answer: { _ in Catalog(state: .offline, engine: kind.name) }) })
            state.catalog = fakes[.omlx]!.answer(harness)
            state.terminals.effects = ChatEffects(active: { true }, bounce: {}, badge: { _ in }, bell: { _ in })
            let chat = OpenChat.still(folder: folder.path, model: shared, tool: harness, phase: .running, engine: fakes[.omlx]!), made = Shared(0)
            state.terminals.add(chat)
            state.network.set(chat.id, NetSwitches())
            let talk = ChatSessionController(harness: harness, folder: folder.path, model: shared, permission: .ask, session: "7d1c2b3a-4f5e-4a6b-8c7d-9e0f1a2b3c4d", owns: ChatEffort.Owns()) { _ in
                made.update { $0 += 1 }
                return FakeChatEngine(harness: harness, efforts: ["low", "high"], standing: .init(now: "high", own: "high", returns: true))
            }
            chat.enterChat(talk, resting: false)
            talk.recorded = true
            talk.load(nil)
            state.show(chat)
            return (state, chat, talk, made)
        }

        let (state, chat, talk, made) = window("claude")
        talk.begin()
        check(await choicesSoon { talk.running }, "The chat runs")
        let said = ChatChoicesSaid(state, chat: chat, conversation: talk, page: false)
        check(said.harness == "Claude Code" && !said.chooses && said.model == shared && said.engine == "oMLX", "In a chat the harness is only said, and the model knows its engine: \(said)")
        check(HarnessSaid.why("Claude Code").hasPrefix("A chat stays with its harness"), "and the harness says why")

        // The panel: what is in memory, then the other engines, and how they are.
        state.readEngines()
        check(await choicesSoon { state.ollamaThere }, "Ollama is there")
        func panel(_ chat: OpenChat = chat, _ talk: ChatSessionController = talk, _ state: PickerState = state) -> ModelChoices { ModelChoices(state, chat: chat, conversation: talk) }
        let own = panel()
        check(own.held?.rows.map(\.model) == [shared, "only-omlx"] && own.held?.rows[0].chosen == true && own.part(.omlx) == nil,
              "The panel has the models of the chat's engine, those in memory first: \(own.rows.map(\.id))")
        check(own.part(.ollama)?.busy == true && own.part(.ollama)?.state == "asking…" && own.part(.endpoint)?.state == "no address yet" && own.part(.endpoint)?.act == .setUp && own.parts.allSatisfy { !$0.takes },
              "Another engine is asked for its models, and one without an address says so: \(own.parts)")
        for kind in EngineKind.allCases { await state.askForList(kind, chat, talk.panels) }
        check(asked.get() == ["ollama", "splash"], "Opened, it asks the engines that can be, once each, not the chat's own, which its composer asks, and no endpoint that has no address: \(asked.get())")

        // All of them are in one list, and a look at it changes nothing.
        let there = panel(), ollama = there.part(.ollama)
        check(ollama?.rows.map(\.model) == ["kimi-k3:cloud"] && there.held?.rows.map(\.model) == [shared, "only-omlx", "only-ollama"] && there.rows.filter(\.chosen).map(\.model) == [shared]
              && there.rows.allSatisfy { $0.refusal == nil }, "It lists its own beside them, and only the chat's is chosen: \(there.rows.map(\.id))")
        check(ollama?.word == "A model from here starts Claude Code again on Ollama. The conversation goes on." && chat.engine?.kind == .omlx, "and says what choosing one does: \(ollama?.word ?? "nothing")")
        check(ollama?.rows.first?.line == "256K · in the cloud: what you write leaves this Mac", "One in the cloud says where what is written goes: \(ollama?.rows.first?.line ?? "nothing")")
        // The engine, which no block of the chat's holds back, would send a cloud model's prompts out.
        state.network.set(chat.id, NetSwitches(blocked: true))
        check(!panel().rows.contains(where: \.cloud) && panel().rows.count == 3, "With Block Internet on, no cloud model is there: \(panel().rows.map(\.id))")
        state.network.set(chat.id, NetSwitches())

        // Not while a turn is at work.
        try await talk.send("Fix it")
        check(await choicesSoon { talk.busy }, "A turn is at work")
        let held = panel(), problem = await state.move(chat, to: "only-ollama", on: fakes[.ollama]!)
        check(held.rows.filter { $0.kind == .ollama }.allSatisfy { $0.refusal != nil } && held.rows.filter { $0.kind == .omlx }.allSatisfy { $0.refusal == nil } && problem?.contains("is at work") == true
              && held.part(.ollama)?.word == problem && chat.engine?.kind == .omlx && talk.model == shared,
              "While a turn is at work the chat can't change its engine, and the panel says so: \(problem ?? "nothing")")
        check(held.rows.first { $0.model == "only-ollama" }?.memory == .init(unloads: true, off: false, help: "Free the memory this model uses"), "but a model of the other one can be unloaded all the same")
        let program = talk.runningEngine as? FakeChatEngine
        await program?.say(.turnEnded(.endTurn, usage: nil))
        check(await choicesSoon { !talk.busy }, "The turn is over")

        // Then it goes on there.
        let before = made.get()
        let refusal = await state.move(chat, to: "only-ollama", on: fakes[.ollama]!)
        check(refusal == nil, "Nothing is in the way: \(refusal ?? "")")
        check(await choicesSoon { talk.running && made.get() == before + 1 } && chat.engine?.kind == .ollama && talk.model == "only-ollama" && chat.model == "only-ollama" && talk.session == "7d1c2b3a-4f5e-4a6b-8c7d-9e0f1a2b3c4d",
              "The program starts again there, on the same conversation: \(chat.engine?.name ?? "-") \(talk.model) \(made.get() - before)")
        check(state.projectEngine == .omlx && ChatChoicesSaid(state, chat: chat, conversation: talk, page: false).engine == "Ollama", "The button says the new engine, and the project keeps its own")
        check(panel().rows.filter(\.chosen).map(\.id) == ["ollama only-ollama"], "Its model is the one that is chosen now")
        check(panel().part(.omlx) == nil && panel().part(.ollama)?.word == nil && panel().rows.allSatisfy { $0.about.hasSuffix("starts Claude Code again on oMLX. The conversation goes on.") == ($0.kind == .omlx) },
              "The other one says now that it starts again there, also of what it has in memory: \(panel().rows.map(\.about))")
        asked.set([])
        for kind in EngineKind.allCases { await state.askForList(kind, chat, talk.panels) }
        check(asked.get() == ["splash"], "The panel asks neither the chat's own engine, whose list its composer keeps, nor the window's, but the third: \(asked.get())")
        // Its start says so to the launcher script, which goes by the folder's engine otherwise, and so does what a quit keeps.
        var setup = ChatSetup()
        setup.script = { "/usr/bin/true" }
        setup.browser = { nil }
        setup.hooks = { nil }
        setup.network = { nil }
        let start = try ChatLaunch.make(mode: .new, path: folder.path, model: "only-ollama", engine: chat.engine, setup: setup)
        check(start.environment.contains("SHELLSTAR_CHAT_ENGINE=ollama"), "The script that starts it is told the engine")
        let kept = state.keepable().first
        check(kept?.engine == "ollama" && kept?.model == "only-ollama", "A quit keeps it with the chat: \(kept?.engine ?? "nothing")")
        let read = try JSONDecoder().decode(KeptChat.self, from: JSONEncoder().encode(kept))
        check(OpenChat.kept(read, engine: fakes[.ollama], font: .systemFont(ofSize: 12), theme: .dark).engine?.kind == .ollama, "and it is on it again after")
        // One that went away meanwhile.
        let gone = await state.move(chat, to: "only-nowhere", on: fakes[.omlx]!)
        check(gone == "only-nowhere is not on oMLX any more." && chat.engine?.kind == .ollama, "A model that has gone is not gone to: \(gone ?? "nothing")")
        silent.set(true)
        await state.list(fakes[.ollama]!, for: "claude")
        let quiet = state.facts(looking: fakes[.ollama]!, for: chat.tool)
        check(quiet.engine == .trouble, "An engine that isn't the window's says when it doesn't answer: \(quiet.words)")
        silent.set(false)

        // The keys: they are the panel's while it is open, and go through all of it.
        await state.list(fakes[.ollama]!, for: "claude")
        talk.panels.open = nil
        check(!state.runsKey(125) && state.openPanels == nil, "With no panel open the keys are the field's")
        check(state.can(.changeRuns) && !state.can(.changeHarness), "In a chat the key opens the model's panel, and there is no harness to choose")
        state.perform(.changeRuns)
        check(talk.panels.open == .model && state.drafts.panel == nil && state.openPanels === talk.panels, "It is the chat's own panel")
        talk.panels.open = nil
        EngineStatusMenu.change(state, chat)
        check(talk.panels.open == .model && state.terminals.shown === chat, "and the status bar's menu opens the same")
        // On Ollama the panel has, from the top: oMLX's two and Ollama's in memory, oMLX's word, Ollama's cloud model, and the endpoint's button.
        check(state.runsKey(125) && talk.panels.spot == .init(area: .model, id: "ollama only-ollama"), "The arrows begin at the chosen model: \(String(describing: talk.panels.spot))")
        _ = state.runsKey(124)
        check(talk.panels.spot == .init(area: .memory, id: "ollama only-ollama"), "Sideways is its Unload: \(String(describing: talk.panels.spot))")
        _ = state.runsKey(123)
        check(talk.panels.spot == .init(area: .model, id: "ollama only-ollama"), "and back")
        for _ in 0 ..< 2 { _ = state.runsKey(126) }
        check(talk.panels.spot == .init(area: .model, id: "omlx " + shared), "Up are the others: \(String(describing: talk.panels.spot))")
        _ = state.runsKey(126)
        check(talk.panels.spot == nil && talk.panels.open == .model && !state.runsKey(124), "Over the first is the search field, whose text has the arrows sideways")
        for _ in 0 ..< 9 { _ = state.runsKey(125) }
        check(talk.panels.spot == .init(area: .engine, id: "endpoint"), "Down they end at the button of the last engine: \(String(describing: talk.panels.spot))")
        check(!state.runsKey(0) && state.runsKey(53) && talk.panels.open == nil, "A letter is not the panel's, and Escape closes it")
        await talk.end()

        // A harness that has no way to run on an engine says so, before anything ends.
        let (other, copilot, words, _) = window("copilot")
        await other.list(fakes[.endpoint]!, for: "copilot")
        other.readEngines()
        let shut = panel(copilot, words, other), why = await other.move(copilot, to: "only-endpoint", on: fakes[.endpoint]!)
        check(shut.part(.endpoint)?.rows.map(\.model) == ["only-endpoint"] && shut.part(.endpoint)?.rows[0].refusal != nil && why?.isEmpty == false && shut.part(.endpoint)?.word == why && copilot.engine?.kind == .omlx,
              "What can't run there says why: \(why ?? "nothing")")
        for each in state.terminals.chats { state.terminals.close(each) }
        for each in other.terminals.chats { other.terminals.close(each) }
    }

    /// The model's panel on a project's page: a model of another engine takes the engine with it. And an engine on another
    /// computer, which is asked for nothing by itself and which the page names before a word is written.
    @MainActor static func chatLooks(_ root: URL) async throws {
        defer { EndpointYes.vault = nil }
        EndpointYes.vault = nil
        func model(_ id: String) -> Model { Model(id: id, alias: "", loaded: true, loading: false, favorite: false, limit: 131_072, reason: "", blocked: false, estimated: false, served: true) }
        let folder = root.appendingPathComponent("looks/shop", isDirectory: true), url = "http://192.168.1.20:8000"
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        let first = [model("only-omlx"), model("second-omlx")], second = [model("only-ollama"), model("other-ollama")], third = [model("far-30B")]
        let far = EndpointEngine(settings: EndpointSettings(url: url, confirmed: url), key: "", helper: "/nowhere", live: EndpointLive())
        let fakes: [EngineKind: any Engine] = [.omlx: FakeEngine(kind: .omlx, answer: { _ in Catalog(state: .ready, models: first) }), .ollama: FakeEngine(kind: .ollama, answer: { _ in Catalog(state: .ready, models: second) }),
                                               .endpoint: far]
        var services = inert
        services.present = { _ in true }
        services.ollama = { _ in true }
        let store = Store(root.appendingPathComponent("looks-config")), silent = Shared(false), asked = Shared<[String]>([])
        try store.saveEndpoint(EndpointSettings(url: url))
        let state = PickerState(store: store, handoff: { _ in }, chats: { _ in [] },
                                fetch: { engine, tool in
                                    asked.update { $0.append(engine.kind.rawValue) }
                                    return engine.kind == .endpoint ? silent.get() ? Catalog(state: .empty, engine: engine.name) : Catalog(state: .ready, models: third) : await engine.catalog(for: tool)
                                },
                                services: services, engines: { kind, _ in fakes[kind] ?? FakeEngine(kind: kind, answer: { _ in Catalog(state: .offline, engine: kind.name) }) })
        state.projects = [Project(path: folder.path)]
        state.path = folder.path
        state.catalog = Catalog(state: .ready, models: first)
        state.pickModel("only-omlx")
        await state.settled()
        let panels = state.drafts.panels
        func choices() -> ModelChoices { ModelChoices(state, conversation: nil, find: panels.find, asked: panels.asked, last: panels.last) }
        func choose(_ id: String) async {
            if let row = choices().rows.first(where: { $0.model == id }) { state.choose(model: row, nil, nil, panels) } else { check(false, "\(id) is there to choose") }
            await state.settled()
        }
        func look() async { for kind in EngineKind.allCases { await state.askForList(kind, nil, panels) } }

        // An address outside this Mac that nobody has agreed to is asked for nothing, and nothing can make it.
        state.readEngines()
        panels.open = .model
        await look()
        check(asked.get() == ["ollama", "splash"] && choices().part(.endpoint)?.act == .allow && choices().part(.endpoint)?.state == "address not confirmed", "An address that isn't confirmed isn't asked: \(asked.get()) \(String(describing: choices().part(.endpoint)))")
        panels.asked = [.endpoint]
        await look()
        check(!asked.get().contains("endpoint"), "also not where the person had it asked: \(asked.get())")
        panels.asked = []
        state.run(.allow, .endpoint, nil, panels)
        check(state.outsideRequest?.host == "192.168.1.20" && panels.open == nil, "Allow… asks the person, and the panel goes before the question: \(String(describing: state.outsideRequest))")
        state.outsideRequest = nil
        EndpointYes.say(url)
        await EndpointYes.settled()
        state.readEngines()
        panels.open = .model
        asked.set([])
        await look()
        let quiet = choices().part(.endpoint)
        check(asked.get() == ["ollama", "splash"] && quiet?.act == .ask && quiet?.state == "on another computer" && quiet?.rows.isEmpty == true && !state.asksItself(.endpoint, under: nil), "One that is confirmed, and not on this Mac, isn't asked by itself either: \(asked.get()) \(String(describing: quiet))")

        // The project keeps its engine and its model while one looks, and after Escape.
        let looked = choices(), others = looked.part(.ollama)
        check(others?.rows.map(\.model) == ["only-ollama", "other-ollama"] && others?.rows.allSatisfy { !$0.chosen && $0.refusal == nil && $0.about.hasSuffix("Once you choose it, new chats in shop run on Ollama.") } == true && others?.takes == false,
              "Another engine's models say what one of them does: \(others?.rows.first?.about ?? "nothing")")
        check(looked.held == nil && looked.part(.omlx)?.rows.first?.chosen == true && looked.rows.allSatisfy { $0.memory == nil && $0.line == "128K" }, "Of models that are served nothing is said of memory: \(looked.rows)")
        check(state.projectEngine == .omlx && state.engine.kind == .omlx && state.modelID == "only-omlx" && store.engines().isEmpty, "The project has its engine and its model meanwhile")
        panels.open = nil
        check(state.projectEngine == .omlx && ProjectWord.of(state).text != "Choose a model first", "and still has them after Escape: \(ProjectWord.of(state).text)")

        panels.open = .model
        await choose("other-ollama")
        check(state.projectEngine == .ollama && state.engine.kind == .ollama && state.modelID == "other-ollama" && state.chosen?.id == "other-ollama" && panels.open == nil,
              "A model takes the engine with it, in one step, and closes the panel: \(state.projectEngine) \(state.modelID)")

        // The one that was used there last says so.
        panels.open = .model
        panels.last = state.lasts(state.path)
        await look()
        check(choices().part(.omlx)?.rows.map(\.line) == ["Used here last · 128K", "128K"] && choices().part(.ollama)?.rows.map(\.line) == ["128K", "128K"] && state.projectEngine == .ollama,
              "Back there, the model it had is named: \(String(describing: choices().part(.omlx)?.rows))")
        // Typed for, and the only one that is found: Return takes it, with its engine.
        panels.find = "ONLY om"
        check(choices().rows.map(\.id) == ["omlx only-omlx"] && choices().missed == nil && choices().parts.count == 1 && state.runsKey(36), "The search goes by all the words, in any case: \(choices().rows.map(\.id))")
        await state.settled()
        check(state.projectEngine == .omlx && state.modelID == "only-omlx" && panels.open == nil && panels.find.isEmpty, "Return takes the only one that is found")
        panels.open = .model
        panels.find = "only"
        check(state.runsKey(36) && panels.open == .model && panels.spot == .init(area: .model, id: "omlx only-omlx") && state.modelID == "only-omlx", "Of several it marks the first, and takes none: \(String(describing: panels.spot))")
        panels.find = "gemma"
        check(panels.spot == nil && choices().rows.isEmpty && choices().parts.isEmpty && choices().missed == "gemma" && state.runsKey(36) && panels.open == .model, "Nothing has it: the panel says so, and Return does nothing")

        // The other computer is asked once the person says so. One that lists nothing can still be chosen, without a model: the page
        // then says what is wrong.
        panels.find = ""
        silent.set(true)
        state.run(.ask, .endpoint, nil, panels)
        check(await choicesSoon { choices().part(.endpoint)?.busy == false } && asked.get().contains("endpoint"), "Show Models asks it")
        let bare = choices().part(.endpoint)
        check(bare?.takes == true && bare?.rows.isEmpty == true && bare?.word?.hasPrefix("The endpoint's server lists no chat model.") == true, "One without a model says why, and has Use: \(String(describing: bare))")
        silent.set(false)
        await state.list(far, for: state.tool)
        check(choices().part(.endpoint)?.state == "on another computer: what you write leaves this Mac" && choices().part(.endpoint)?.takes == false, "Its models stand under where they are: \(String(describing: choices().part(.endpoint)))")
        await choose("far-30B")
        let word = ProjectWord.leaves(state)
        check(word?.text == "On another computer: what you write leaves this Mac" && word?.sign == .symbol("network") && word?.tone == .quiet && word?.help == "Runs at 192.168.1.20: every prompt, file and reply of a chat goes there",
              "An engine on another computer is said before anything is written: \(String(describing: word))")
        let button = ModelWord.of(state, nil)
        check(button.sign == .away && button.word == "on another computer" && button.help.hasPrefix("Runs at 192.168.1.20"), "and on the model's button: \(button)")
        // Use, where nothing is listed: the engine becomes the project's.
        state.take(.ollama, panels)
        await state.settled()
        check(state.projectEngine == .ollama && panels.open == nil, "Use takes an engine without a model")
        state.take(.endpoint, model: "far-30B")
        await state.settled()

        // The same for the chats that run: the engine each is on now says where its model is.
        let away = OpenChat.still(folder: folder.path, model: "far-30B", tool: "claude", phase: .running, engine: far), near = OpenChat.still(folder: folder.path, model: "only-omlx", tool: "claude", phase: .running, engine: fakes[.omlx]!)
        for chat in [away, near] { state.terminals.add(chat); state.network.set(chat.id, NetSwitches()) }
        check(state.network.modelNow?(away.id) == .elsewhere("192.168.1.20") && state.network.modelNow?(near.id) == .here && state.network.modelNow?(UUID()) == nil, "The network's page asks the chat's own engine")
        for chat in [away, near] { state.terminals.close(chat) }
        check(ProjectWord.leaves(state) != nil, "It stands under the tray whatever else is said there")
        state.take(.omlx, model: "only-omlx")
        await state.settled()
        check(ProjectWord.leaves(state) == nil, "and not for a model on this Mac")
    }

    private static func choicesSoon(_ limit: Duration = .seconds(10), _ done: () -> Bool) async -> Bool {
        let clock = ContinuousClock(), end = clock.now + limit
        while !done() {
            if clock.now >= end { return false }
            try? await Task.sleep(for: .milliseconds(5))
        }
        return true
    }
}
