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
            services.health = { engine in asked.update { $0.append(engine.kind.rawValue) }; return await engine.health() }
            let state = PickerState(store: Store(root.appendingPathComponent("choices-" + UUID().uuidString.prefix(6))), handoff: { _ in }, chats: { _ in [] },
                                    fetch: { await $0.catalog(for: $1) }, services: services, engines: { kind, _ in fakes[kind]! })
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
        check(said.harness == "Claude Code" && !said.chooses && said.model == shared && said.engine == "oMLX", "In a chat the harness is only said, and the model has its engine: \(said)")
        check(HarnessSaid.why("Claude Code").hasPrefix("A chat stays with its harness"), "and the harness says why")

        // The panel: its own engine's models, and how the others are.
        let own = ModelChoices(state, chat: chat, conversation: talk, looked: nil)
        check(own.rows.map(\.id) == [shared, "only-omlx"] && own.rows[0].chosen && !own.moves && own.efforts.map(\.title) == ["Low", "High · default"] && own.engines.map(\.on) == [true, false, false],
              "The panel has the models of the chat's engine, and the efforts: \(own.rows.map(\.id)) \(own.efforts.map(\.title))")
        state.readEngines()
        check(await choicesSoon { state.ollamaThere }, "Ollama is there")
        await state.lookAtEngines()
        check(asked.get() == ["ollama"] && state.engineLooks == [.ollama: .ready] && ModelChoices(state, chat: chat, conversation: talk, looked: nil).engines[1].state == .ready,
              "Opened, it asks the engines that are there whether they run, and no endpoint that has no address: \(asked.get())")

        let tabs = ModelChoices(state, chat: chat, conversation: talk, looked: nil).engines
        check(tabs.map(\.state) == [.ready, .ready, nil] && tabs[2].help == "Custom Endpoint (No Address)" && tabs[1].help == "The models of Ollama",
              "One that can't run yet has no light and says why: \(tabs.map(\.help))")

        // Another engine is looked at first. Nothing changes with that.
        talk.panels.open = .model
        state.choose(engine: .ollama, chat, talk.panels)
        check(talk.panels.looked == .ollama && ModelChoices(state, chat: chat, conversation: talk, looked: .ollama).word == "Asking Ollama…", "Another engine is asked for its models")
        await state.list(fakes[.ollama]!, for: "claude")
        let there = ModelChoices(state, chat: chat, conversation: talk, looked: .ollama)
        check(there.moves && there.rows.map(\.id) == ["only-ollama", "kimi-k3:cloud"] && there.rows.allSatisfy { !$0.chosen && $0.refusal == nil } && there.efforts.isEmpty,
              "It lists its own, and none of them is chosen: \(there.rows)")
        check(there.word == "A model from here starts Claude Code again on Ollama. The conversation goes on." && chat.engine?.kind == .omlx, "and says what choosing one does: \(there.word ?? "nothing")")

        // Not while a turn is at work.
        try await talk.send("Fix it")
        check(await choicesSoon { talk.busy }, "A turn is at work")
        let held = ModelChoices(state, chat: chat, conversation: talk, looked: .ollama)
        let problem = await state.move(chat, to: "only-ollama", on: fakes[.ollama]!)
        check(held.rows.allSatisfy { $0.refusal != nil } && problem?.contains("is at work") == true && held.word == problem && chat.engine?.kind == .omlx && talk.model == shared,
              "While a turn is at work the chat can't change its engine, and the panel says so: \(problem ?? "nothing")")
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
        check(ModelChoices(state, chat: chat, conversation: talk, looked: nil).rows.first?.chosen == true, "Its model is the one that is chosen now")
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
        check(quiet.engine == .trouble, "An engine that is looked at says when it doesn't answer: \(quiet.words)")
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
        check(state.runsKey(125) && talk.panels.spot == .init(area: .model, id: "only-ollama"), "The arrows begin at the chosen model: \(String(describing: talk.panels.spot))")
        _ = state.runsKey(126)
        check(talk.panels.spot == .init(area: .engine, id: "ollama"), "Up from the first are the engines")
        _ = state.runsKey(123)
        _ = state.runsKey(36)
        check(talk.panels.looked == .omlx && talk.panels.open == .model, "Return looks at the one beside it")
        for _ in 0 ..< 8 { _ = state.runsKey(125) }
        check(talk.panels.spot?.area == .model, "Down again are its models, and no efforts, which are the chat's own model's: \(String(describing: talk.panels.spot))")
        check(!state.runsKey(0) && state.runsKey(53) && talk.panels.open == nil && talk.panels.looked == nil, "A letter is not the panel's, and Escape closes it")
        await talk.end()

        // A harness that has no way to run on an engine says so, before anything ends.
        let (other, copilot, words, _) = window("copilot")
        await other.list(fakes[.endpoint]!, for: "copilot")
        let shut = ModelChoices(other, chat: copilot, conversation: words, looked: .endpoint), why = await other.move(copilot, to: "only-endpoint", on: fakes[.endpoint]!)
        check(shut.rows.allSatisfy { $0.refusal != nil } && why?.isEmpty == false && shut.word == why && copilot.engine?.kind == .omlx, "What can't run there says why: \(why ?? "nothing")")
        for each in state.terminals.chats { state.terminals.close(each) }
        for each in other.terminals.chats { other.terminals.close(each) }
    }

    /// The model's panel on a project's page: a click on another engine only looks, a model of it takes it. And an engine on another
    /// computer, which the page says before a word is written.
    @MainActor static func chatLooks(_ root: URL) async throws {
        func model(_ id: String) -> Model { Model(id: id, alias: "", loaded: true, loading: false, favorite: false, limit: 131_072, reason: "", blocked: false, estimated: false, served: true) }
        let folder = root.appendingPathComponent("looks/shop", isDirectory: true)
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        let first = [model("only-omlx"), model("second-omlx")], second = [model("only-ollama"), model("other-ollama")], third = [model("far-30B")]
        let far = EndpointEngine(settings: EndpointSettings(url: "http://192.168.1.20:8000", confirmed: "http://192.168.1.20:8000"), key: "", helper: "/nowhere", live: EndpointLive())
        let fakes: [EngineKind: any Engine] = [.omlx: FakeEngine(kind: .omlx, answer: { _ in Catalog(state: .ready, models: first) }), .ollama: FakeEngine(kind: .ollama, answer: { _ in Catalog(state: .ready, models: second) }),
                                               .endpoint: far]
        var services = inert
        services.present = { _ in true }
        services.ollama = { _ in true }
        let store = Store(root.appendingPathComponent("looks-config")), silent = Shared(false)
        let state = PickerState(store: store, handoff: { _ in }, chats: { _ in [] },
                                fetch: { engine, tool in engine.kind == .endpoint ? silent.get() ? Catalog(state: .offline, engine: engine.name) : Catalog(state: .ready, models: third) : await engine.catalog(for: tool) },
                                services: services, engines: { kind, _ in fakes[kind]! })
        state.projects = [Project(path: folder.path)]
        state.path = folder.path
        state.catalog = Catalog(state: .ready, models: first)
        state.pickModel("only-omlx")
        await state.settled()
        let panels = state.drafts.panels
        func choices() -> ModelChoices { ModelChoices(state, conversation: nil, looked: panels.looked, last: panels.last) }
        func choose(_ id: String) async {
            if let row = choices().rows.first(where: { $0.id == id }) { state.choose(model: row, nil, nil, panels) } else { check(false, "\(id) is there to choose") }
            await state.settled()
        }

        panels.open = .model
        state.choose(engine: .ollama, nil, panels)
        check(choices().word == "Asking Ollama…" && choices().engines.map(\.on) == [false, true, false] && choices().take == nil, "A click on another engine asks it for its models")
        await state.list(fakes[.ollama]!, for: state.tool)
        await state.settled()
        let looked = choices()
        check(looked.moves && looked.rows.map(\.id) == ["only-ollama", "other-ollama"] && looked.rows.allSatisfy { !$0.chosen && $0.refusal == nil } && looked.take == nil
              && looked.word == "Once you choose a model here, new chats in shop run on Ollama.", "It lists them, and says what one of them does: \(looked.word ?? "nothing")")
        check(state.projectEngine == .omlx && state.engine.kind == .omlx && state.modelID == "only-omlx" && store.engines().isEmpty, "The project has its engine and its model meanwhile")
        panels.open = nil
        check(panels.looked == nil && state.projectEngine == .omlx && ProjectWord.of(state).text != "Choose a model first", "and still has them after Escape: \(ProjectWord.of(state).text)")

        panels.open = .model
        state.choose(engine: .ollama, nil, panels)
        await choose("other-ollama")
        check(state.projectEngine == .ollama && state.engine.kind == .ollama && state.modelID == "other-ollama" && state.chosen?.id == "other-ollama" && panels.looked == nil && panels.open == .model,
              "A model takes the engine with it, in one step: \(state.projectEngine) \(state.modelID)")

        // The one that was used there last is a button away, and one more Return for the keys.
        state.choose(engine: .omlx, nil, panels)
        await state.list(fakes[.omlx]!, for: state.tool)
        check(choices().take == .init(title: "Use only-omlx", model: "only-omlx") && state.projectEngine == .ollama, "Back there, the model it had is offered: \(String(describing: choices().take))")
        panels.spot = .init(area: .engine, id: "omlx")
        check(state.runsKey(36), "Return is the panel's")
        await state.settled()
        check(state.projectEngine == .omlx && state.modelID == "only-omlx", "It takes the engine with that model")

        // An engine that lists nothing can still be chosen, without a model: the page then says what is wrong.
        silent.set(true)
        state.choose(engine: .endpoint, nil, panels)
        await state.list(far, for: state.tool)
        check(choices().take == .init(title: "Use Custom Endpoint") && choices().rows.isEmpty && choices().word == "It has no address yet. Engine Settings… takes one.", "One without a model says why: \(choices().word ?? "nothing")")
        silent.set(false)
        await state.list(far, for: state.tool)
        await choose("far-30B")
        let word = ProjectWord.of(state)
        check(word.text == "On another computer: what you write leaves this Mac" && word.sign == .symbol("network") && word.tone == .quiet && word.help == "Runs at 192.168.1.20: every prompt, file and reply of a chat goes there",
              "An engine on another computer is said before anything is written: \(word)")
        panels.open = nil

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
