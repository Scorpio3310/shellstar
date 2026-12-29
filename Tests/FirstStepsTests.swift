import AppKit
import SwiftUI

// The First Steps: who sees them, what each of them changes, what is kept when they are left at any point, what opens over them, and how
// they look in every state. Every engine and harness here is made up, and nothing is asked of any server.
// SHELLSTAR_TEST_ONLY=firststeps runs these alone, SHELLSTAR_RENDER_ONLY=firststeps draws them as build/Preview-Welcome-Steps-….png.
extension Tests {
    @MainActor static func firstSteps(_ temp: URL) async throws {
        let wanted = FirstStepsDesk.wanted, chats = getenv(LooseChats.variable).map { String(cString: $0) }
        FirstStepsDesk.wanted = true
        setenv(LooseChats.variable, temp.appendingPathComponent("first-steps/Chats").path, 1)
        defer {
            FirstStepsDesk.wanted = wanted
            if let chats { setenv(LooseChats.variable, chats, 1) } else { unsetenv(LooseChats.variable) }
        }
        firstStepsRecord(temp)
        firstStepsLists()
        try await firstStepsWho(temp)
        try await firstStepsThrough(temp)
        try await firstStepsFlow(temp)
        try await firstStepsFollow(temp)
        try await firstStepsServer(temp)
        try await firstStepsFolder(temp)
        try await firstStepsUnread(temp)
        try await firstStepsOver(temp)
        try await firstStepsRepeat(temp)
        try await firstStepsWords(temp)
        try await firstStepsWindow(temp)
        try await firstStepsWide(temp)
    }

    // MARK: What they stand on

    nonisolated static func stepModel(_ id: String, gb: Double, k: Int?, loaded: Bool = false, blocked: Bool = false, remote: String? = nil) -> Model {
        var model = Model(id: id, alias: "", loaded: loaded, loading: false, favorite: false, limit: k.map { $0 * 1024 }, reason: blocked ? "Requires 48K" : "", blocked: blocked, estimated: false)
        model.size = Int(gb * 1_073_741_824)
        model.remote = remote
        return model
    }
    nonisolated static let stepModels = [
        stepModel("Gemma-4-12B-oQ8e", gb: 13, k: 128), stepModel("Qwen4-35B-A3B-oQ6e-mtp", gb: 29, k: 512, loaded: true), stepModel("Qwen4-4B-oQ4", gb: 3, k: 32, blocked: true),
        stepModel("Qwen4-122B-A10B-oQ4e", gb: 71, k: 256), stepModel("Qwen3.8-27B-oQ4e-mtp", gb: 17, k: 256)]
    /// An engine's list for a harness: one that needs no 48K takes the small model as well.
    nonisolated static func stepCatalog(_ models: [Model] = stepModels, tool: String = Harness.standard, state: Catalog.State = .ready) -> Catalog {
        var catalog = Catalog(state: state, models: models.map { model in
            var model = model
            let small = (Harness.named(tool).minimum ?? 0) > (model.limit ?? .max)
            (model.blocked, model.reason) = (small, small ? "Requires 48K" : "")
            return model
        }, tool: tool)
        catalog.ceiling = 48 * 1_073_741_824
        return catalog
    }
    nonisolated static func stepHarnesses(_ here: [String]) -> [Harness] {
        Harness.known.map { item in var item = item; item.installed = here.contains(item.id); return item }
    }

    /// A window on made-up engines. What they answer, and which harnesses are here, can be changed while it is open.
    @MainActor final class StepsMac {
        let store: Store, state: PickerState
        let answers: Shared<[EngineKind: @Sendable (String) -> Catalog]>, here: Shared<[String]?>, there = Shared(true), npm = Shared(0), overrides = Shared<[ClaudeOverride]>([])
        /// The harnesses that are here and that the engine can't serve.
        let cant = Shared<Set<String>>([])
        init(_ dir: URL, here: [String]? = ["claude", "codex", "pi"], omlx: @escaping @Sendable (String) -> Catalog = { Tests.stepCatalog(tool: $0) },
             ollama: @escaping @Sendable (String) -> Catalog = { _ in Catalog(state: .offline) }) {
            store = Store(dir)
            (answers, self.here) = (Shared([.omlx: omlx, .ollama: ollama]), Shared(here))
            var services = Tests.inert
            let (answers, found, there, npm, overrides, cant) = (answers, self.here, there, npm, overrides, cant)
            services.claudeSettings = { _ in overrides.get() }
            services.present = { _ in there.get() }
            services.ollama = { _ in false }
            services.activity = { _ in nil }
            services.harnesses = { _, _ in found.get().map { here in Tests.stepHarnesses(here).map { var item = $0; if cant.get().contains(item.id) { item.unavailable = "The server doesn't speak its way" }; return item } } }
            services.version = { command, _ in command.contains { $0.contains("claude") } ? "2.1.346" : "0.153.0" }
            services.newest = { _ in npm.update { $0 += 1 }; return nil }
            state = PickerState(store: store, handoff: { _ in }, chats: { _ in [] }, fetch: { await $0.catalog(for: $1) }, services: services, engines: { kind, _ in
                FakeEngine(kind: kind, capabilities: [.details, .loadUnload, .start], answer: { tool in answers.get()[kind]?(tool) ?? Catalog(state: .offline) })
            })
            (state.firstModels.memory, state.firstModels.chip) = (24, "Apple M4 Pro")
            state.firstSteps.ask = { _ in Tests.check(false, "No folder is asked for without a click") }
        }
        /// As the window begins, without its loops.
        func begin() async {
            state.beginFirstSteps()
            state.reload()
            await answer()
        }
        /// The engine is asked again, and what comes of it settles.
        func answer() async {
            await rest()
            await state.survey()
            await state.refresh()
            for _ in 0 ..< 4 {
                state.settleFirstSteps()
                await rest()
            }
        }
        func rest() async {
            for _ in 0 ..< 20 { await Task.yield() }
            _ = await state.finished(within: .seconds(5))
            for _ in 0 ..< 5 { await Task.yield() }
        }
        var loose: String { LooseChats.folder }
        var written: FirstStepsRecord? { store.firstSteps }
    }

    // MARK: What is kept

    @MainActor private static func firstStepsRecord(_ temp: URL) {
        let whole = FirstStepsRecord(at: .look, model: .init(engine: .ollama, id: "qwen3.8:27b"))
        check(FirstStepsRecord(written: whole.written) == whole && FirstStepsRecord(written: FirstStepsRecord(at: nil).written) == FirstStepsRecord(at: nil), "What is kept of the steps reads as it was written")
        check(["done\n", "", "9\n", "later\n", "-1"].allSatisfy { FirstStepsRecord(written: $0).at == nil }, "A word that isn't known reads as done: they never come back by mistake")
        check(FirstStepsRecord(written: "3\nomlx\tQwen\u{7}\n").model == nil && FirstStepsRecord(written: "3\nvllm\tx\n").model == nil && FirstStepsRecord(written: "3\nomlx\n").at == .look, "nor is a model taken that can't be one")
        let dir = temp.appendingPathComponent("first-steps/new"), store = Store(dir)
        check(store.isNew, "A Mac without a settings folder is new")
        try? store.locked {}
        check(store.isNew, "also with nothing in it but the lock")
        for name in Set(Store.used) {
            try? Data("x\n".utf8).write(to: store.file(name))
            check(!store.isNew, "Whoever has \(name) is not new")
            try? fm.removeItem(at: store.file(name))
        }
        // Written out, so that one that is taken out of the list is missed: what 1.0.0 to 1.0.5 leave behind.
        for name in ["recent-folders", "pinned-folders", "config", "interface", "chats", "new-chats", "harness", "engine", "project-engines.json", "project-harnesses.json", "project-options.json",
                     "project-models.json", "project-models-ollama.json", "project-models-endpoint.json", "project-checks.json", "open-chats.json", "chat-view-chats.json", "chat-switches.json", "project-drafts.json", "project-fence.json", "notifications", "stuck-chats",
                     "restore-chats", "harness-updates", "app-updates", "app-update.json", "update-channel", "font-size", "font-family", "status-bar", "status-bar-items", "menu-bar", "shortcut", "turns-off",
                     "undo-copies", "network-sites.json", "network.json", "browser.json", "benchmark", "benchmark-keep", "prompts", "run-later.json", "away.json"] {
            check(Store.used.contains(name), "\(name) is known to be somebody's")
        }
        // What can't be looked into says nothing, and nobody is new for it.
        let shut = temp.appendingPathComponent("first-steps/shut"), closed = shut.appendingPathComponent("shellstar"), gone = temp.appendingPathComponent("first-steps/link")
        try? fm.createDirectory(at: closed, withIntermediateDirectories: true)
        check(Store(closed).isNew && Store(closed.appendingPathComponent("deeper/still")).isNew, "An empty folder is new, and so is one that isn't there yet")
        for folder in [closed, shut] {
            try? fm.setAttributes([.posixPermissions: 0], ofItemAtPath: folder.path)
            check(!Store(closed).isNew, "A settings folder that can't be read is nobody new's · \(folder.lastPathComponent)")
            try? fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: folder.path)
        }
        try? fm.createSymbolicLink(at: gone, withDestinationURL: URL(fileURLWithPath: "/Volumes/Not Connected/shellstar"))
        check(!Store(gone).isNew && !Store(gone.appendingPathComponent("shellstar")).isNew, "nor is a link to a disk that isn't connected")
        try? fm.createSymbolicLink(at: closed.appendingPathComponent("recent-folders"), withDestinationURL: URL(fileURLWithPath: "/Volumes/Not Connected/recent-folders"))
        check(!Store(closed).isNew, "nor one whose files lead there")
        check(["new-chats", "open-chats.json", "config", "recent-folders", "project-models.json", "harness"].allSatisfy(Store.used.contains),
              "Among them are new chats set to Terminal, chats of last time, and the Terminal menu's files")
    }

    @MainActor private static func firstStepsLists() {
        let catalog = stepCatalog(), first = FirstStepsLists.models(catalog, first: nil, known: []).map(\.id)
        check(first == ["Qwen4-35B-A3B-oQ6e-mtp", "Gemma-4-12B-oQ8e", "Qwen3.8-27B-oQ4e-mtp", "Qwen4-4B-oQ4", "Qwen4-122B-A10B-oQ4e"], "In memory first, then what can be had, then what can't: \(first)")
        var later = stepModels
        later[1].loaded = false
        later[4].loaded = true
        later.append(stepModel("New-8B", gb: 8, k: 128, loaded: true))
        check(FirstStepsLists.models(stepCatalog(later), first: nil, known: first).map(\.id) == first + ["New-8B"], "No row jumps as models are loaded and unloaded, and a new one comes after them")
        check(FirstStepsLists.models(catalog, first: "Qwen3.8-27B-oQ4e-mtp", known: first).map(\.id).first == "Qwen3.8-27B-oQ4e-mtp", "What was chosen in the panel stands first")
        check(FirstStepsLists.own(catalog)?.id == "Qwen4-35B-A3B-oQ6e-mtp", "The app's own choice is the one in memory")
        check(FirstStepsLists.own(stepCatalog([stepModels[2], stepModels[3]])) == nil, "and none where all are too small or too large")
        check(FirstStepsLists.own(stepCatalog([stepModel("big-cloud", gb: 0, k: 256, loaded: true, remote: "ollama.com")])) == nil, "nor is one in the cloud chosen by itself")
        let claude = Harness.named("claude")
        check(FirstStepsLists.reason(catalog.models[2], in: catalog, for: claude) == "Needs a context of 48K, this one has 32K" && FirstStepsLists.reason(catalog.models[3], in: catalog, for: claude) == "Too large for this Mac’s memory"
              && FirstStepsLists.reason(catalog.models[0], in: catalog, for: claude) == nil, "Why a model can't be had stands in its row")
        check(FirstStepsLists.meaning(stepModel("x", gb: 1, k: 1, remote: "ollama.com")) == "In the cloud: what you write leaves this Mac" && FirstStepsLists.meaning(catalog.models[1]) == "In memory, answers at once", "and what choosing it means")
        check(FirstStepsLists.reason(stepModel("Odd", gb: 1, k: nil), in: catalog, for: claude) == nil, "A model whose context isn't known can be chosen")
        check(FirstStepsLists.needs(claude) == "Needs Node.js, and a model with a context of 48K." && FirstStepsLists.needs(Harness.named("opencode")) == "Its installer needs nothing else." && FirstStepsLists.needs(Harness.named("vibe")) == "Needs uv.",
              "A harness that isn't here says what it needs, by its command")
        check(FirstKeys.next(.downArrow, ["a", "b"], "a") == "b" && FirstKeys.next(.downArrow, ["a", "b"], "b") == "b" && FirstKeys.next(.upArrow, ["a", "b"], nil) == "a" && FirstKeys.next(.return, ["a", "b"], "a") == nil, "The arrows go through the rows and stop at the ends")
    }

    // MARK: Who sees them

    @MainActor private static func firstStepsWho(_ temp: URL) async throws {
        let root = temp.appendingPathComponent("first-steps/who")
        let new = StepsMac(root.appendingPathComponent("new"))
        await new.begin()
        check(new.state.firstStep == .model && new.written?.at == .model && new.state.firstStepsCard == nil, "Somebody new sees the first step, which is written down as it opens")
        check(new.state.updates.held && new.npm.get() == 0 && !fm.fileExists(atPath: new.loose), "GitHub and npm are asked nothing, and no folder is made")
        // By the way the window goes, not by the checks' own.
        let whole = StepsMac(root.appendingPathComponent("whole"))
        whole.state.begin()
        await whole.answer()
        check(whole.state.firstStep == .model && whole.written?.at == .model, "They come as the window begins, before anything is read")
        let launcher = try String(contentsOfFile: "Sources/Launcher.swift", encoding: .utf8)
        check(launcher.contains("if notification.object as? NSWindow === window { state.leaveFirstSteps() }"), "and a window that is closed leaves them, as Later does")
        // The app is ended, or falls, with the steps open.
        let next = StepsMac(root.appendingPathComponent("new"))
        await next.begin()
        check(next.state.firstStep == nil && next.state.firstStepsCard == .model, "After that there is the card, and never all of it again")
        let old = StepsMac(root.appendingPathComponent("old"))
        try old.store.setNewChats(.terminal)
        await old.begin()
        check(old.state.firstStep == nil && old.state.firstStepsCard == nil && old.written == nil, "Who has used the app sees nothing of them")
        FirstStepsDesk.wanted = false
        let off = StepsMac(root.appendingPathComponent("off"))
        await off.begin()
        check(off.state.firstStep == nil && off.written == nil, "Switched off, nobody does")
        FirstStepsDesk.wanted = true
    }

    // MARK: Through them

    @MainActor private static func firstStepsThrough(_ temp: URL) async throws {
        let mac = StepsMac(temp.appendingPathComponent("first-steps/through")), state = mac.state
        await mac.begin()
        check(state.tool == "claude" && state.chosen?.id == "Qwen4-35B-A3B-oQ6e-mtp", "The harness of new projects and the model in memory are chosen already, although Pi is here: \(state.tool) \(state.modelID)")
        check(state.stepHarnesses?.rows.map(\.id) == ["claude", "codex", "pi"] && state.stepHarnesses?.more == Harness.known.count - 3, "Three harnesses show, and how many more there are")
        check(state.stepModels.rows.count == 3 && state.stepModels.more == 2, "and three models")
        await state.lookForFirstSteps()
        check(state.installedVersions["claude"] == "2.1.346" && mac.npm.get() == 0, "The harnesses say their versions, and npm is asked nothing")
        await state.checkVersion()
        check(mac.npm.get() == 0, "nor while the page behind them has a harness")
        // A click on a row, and one in the panel.
        state.pickModel("Gemma-4-12B-oQ8e")
        await mac.answer()
        state.bringFirst()
        check(state.chosen?.id == "Gemma-4-12B-oQ8e" && state.stepModels.rows.map(\.id).first == "Qwen4-35B-A3B-oQ6e-mtp", "A click on a row chooses it and moves nothing")
        state.pickHarness("goose")
        check(state.installRequest?.id == "goose" && state.tool == "claude", "One that isn't here says how it is installed")
        state.dismissInstall()
        state.pickHarness("codex")
        await mac.answer()
        check(state.tool == "codex" && state.fallbackTool == "claude", "A harness is chosen on the step")
        // In the panel: one that is not among the rows comes before them.
        state.pickModel("Qwen4-4B-oQ4")
        await mac.answer()
        state.bringFirst()
        check(state.stepModels.rows.map(\.id).first == "Qwen4-4B-oQ4", "What was chosen in the panel comes first: \(state.stepModels.rows.map(\.id)) \(state.modelID) \(state.tool) \(state.notice) \(state.firstSteps.topModel)")
        state.pickModel("Gemma-4-12B-oQ8e")
        await mac.answer()
        state.nextFirstStep()
        await mac.rest()
        check(state.firstStep == .place && state.fallbackTool == "codex" && mac.store.tool == "codex" && mac.store.harnesses()[mac.loose] == "codex", "Going on makes the harness that of new projects")
        check(mac.store.savedModels(.omlx)?[mac.loose] == "Gemma-4-12B-oQ8e" && mac.written == FirstStepsRecord(at: .place, model: .init(engine: .omlx, id: "Gemma-4-12B-oQ8e")), "The model is that of the chats without a project, and waits for the first folder")
        state.setNewChats(.terminal)
        state.nextFirstStep()
        await mac.rest()
        check(state.firstStep == .network && mac.store.newChats == .terminal, "With the terminal chosen how it looks isn't asked")
        state.previousFirstStep()
        check(state.firstStep == .place, "and Back goes there again")
        state.setNewChats(.chat)
        state.nextFirstStep()
        check(state.firstStep == .look, "With the Chat view the step is back")
        state.setReading(.colour)
        state.nextFirstStep()
        state.setFirstBlock(true)
        check(state.network.newChat.blocked && state.network.policy.blockNewChats, "Block Internet in New Chats is Settings' own")
        state.setFirstBlock(false)
        state.nextFirstStep()
        check(state.firstStep == .begin && state.updates.held, "The last one shows the updates, before GitHub is asked")
        state.nextFirstStep()
        check(state.firstStep == .begin, "and nothing comes after it")
        state.chatFromFirstSteps()
        await mac.answer()
        check(state.firstStep == nil && state.firstStepsCard == nil && mac.written?.at == nil && LooseChats.is(state.path) && state.tool == "codex" && state.modelID == "Gemma-4-12B-oQ8e",
              "Start Chatting shows the page of the chats, with what was chosen, and they are over")
        check(mac.store.reading == .colour, "What was chosen on the way is kept")
        // The page takes Pi and the model in memory by itself where nobody has chosen.
        check(LooseChats.harness(of: state.harnesses, last: []) == "pi", "Left alone the chats would have had Pi")
        await state.settleLoose()
        await mac.answer()
        check(state.starts && state.tool == "codex" && state.modelID == "Gemma-4-12B-oQ8e", "The page takes nothing of its own in place of it: \(state.tool) \(state.modelID)")
        let again = StepsMac(temp.appendingPathComponent("first-steps/through"))
        await again.begin()
        check(again.state.firstStep == nil && again.state.firstStepsCard == nil, "They don't come back")
        again.state.standAtStart()
        await again.state.settleLoose()
        await again.answer()
        check(again.state.starts && again.state.tool == "codex" && again.state.modelID == "Gemma-4-12B-oQ8e", "and at the next start the page has what was chosen, not Pi: \(again.state.tool) \(again.state.modelID)")
    }

    @MainActor private static func firstStepsFlow(_ temp: URL) async throws {
        let mac = StepsMac(temp.appendingPathComponent("first-steps/flow"), here: ["openclaw"], ollama: { tool in stepCatalog([stepModel("coder:480b-cloud", gb: 0, k: 256, remote: "ollama.com"), stepModel("gemma4:12b", gb: 8, k: 128)], tool: tool) })
        let state = mac.state
        await mac.begin()
        check(state.tool == "openclaw" && state.firstStepsFlow == [.model, .place, .begin] && state.firstPlace == .terminal && state.newChats == mac.store.newChats, "OpenClaw has no Chat view and can't be kept off the internet: neither is asked, and nothing is set for it")
        check(state.firstStepsPlace(.begin).at == 3 && state.firstStepsPlace(.begin).of == 3 && state.firstStepsPlace(.place).left == 2, "The count goes with it")
        check(FirstBeginStep.honest(state).words.contains("OpenClaw can’t be kept off the internet") && FirstBeginStep.held(state) == nil, "and the last step says so")
        // Switched on before, it can be switched off there: chats of this harness would not start.
        state.setFirstBlock(true)
        check(state.firstStepsFlow.contains(.network) && FirstBeginStep.held(state) == "With Block Internet on no chat of OpenClaw starts. Back leads to its switch.", "Where it is on already the step is there, to switch it off, and the last one says that none starts")
        state.setFirstBlock(false)
        state.setNewChats(.chat)
        mac.here.set(["claude"])
        await mac.answer()
        state.pickHarness("claude")
        await mac.answer()
        check(state.firstStepsFlow == FirstStep.allCases, "With Claude Code there are all five: \(state.firstStepsFlow)")
        state.pickFirst(.ollama)
        await mac.answer()
        check(state.engine.kind == .ollama && state.chosen?.id == "gemma4:12b" && state.defaultEngine == .ollama, "Another engine brings its models, and never one in the cloud by itself: \(state.modelID)")
        state.pickModel("coder:480b-cloud")
        await mac.answer()
        check(state.chosen?.id == "coder:480b-cloud" && !state.firstStepsFlow.contains(.network) && FirstBeginStep.honest(state) == ("coder:480b-cloud runs at ollama.com: what you write goes there.", true),
              "The person can choose one, and then nothing is said to stay on this Mac")
        mac.here.set(["claude", "openclaw"])
        await mac.answer()
        state.pickHarness("openclaw")
        await mac.answer()
        state.pickModel("coder:480b-cloud")
        await mac.answer()
        check(state.tool == "openclaw" && FirstBeginStep.honest(state) == ("coder:480b-cloud runs at ollama.com: what you write goes there.", true), "also with OpenClaw, which says something else of a model on this Mac: \(FirstBeginStep.honest(state).words)")
    }

    // MARK: While they are open

    @MainActor private static func firstStepsFollow(_ temp: URL) async throws {
        let mac = StepsMac(temp.appendingPathComponent("first-steps/follow"), here: nil, omlx: { _ in Catalog(state: .offline) }), state = mac.state
        mac.there.set(false)
        await mac.begin()
        check(state.absent && state.stepHarnesses == nil && FirstBeginStep.lacks(state) == "There is no engine yet.", "Without an engine nothing is said to be missing that nobody has looked for")
        mac.here.set(["codex"])
        await state.lookForFirstSteps()
        check(state.firstStepsFound?.filter(\.usable).map(\.id) == ["codex"], "The app looks for the harnesses itself then")
        mac.here.set([])
        await state.lookForFirstSteps()
        check(state.stepHarnesses?.rows.isEmpty == true && FirstBeginStep.lacks(state) == "There is no engine yet.", "and says so when there is none")
        // The engine comes, then a harness, then a model.
        mac.there.set(true)
        mac.answers.update { $0[.omlx] = { _ in Catalog(state: .empty) } }
        await mac.answer()
        check(!state.absent && state.catalog.state == .empty && FirstBeginStep.lacks(state) == "There is no harness yet.", "The engine is there, and what is missing still: \(FirstBeginStep.lacks(state) ?? "-")")
        state.firstSteps.awaited = "opencode"
        mac.here.set(["opencode"])
        await state.lookForFirstSteps()
        await mac.answer()
        check(state.tool == "opencode" && state.firstSteps.awaited == nil && FirstBeginStep.lacks(state) == "There is no model yet.", "A harness whose command was copied is found and taken: \(state.tool)")
        mac.answers.update { $0[.omlx] = { Tests.stepCatalog(tool: $0) } }
        await mac.answer()
        check(FirstBeginStep.lacks(state) == nil && state.chosen?.id == "Qwen4-35B-A3B-oQ6e-mtp", "The first model is chosen as it comes: \(state.modelID)")
        state.firstSteps.awaited = "codex"
        mac.here.set(["opencode", "codex"])
        await state.lookForFirstSteps()
        await mac.answer()
        check(state.tool == "codex" && state.firstSteps.awaited == nil, "also beside one that is here already: \(state.tool)")
        // One goes that isn't chosen, then the chosen one.
        state.pickModel("Gemma-4-12B-oQ8e")
        await mac.answer()
        mac.answers.update { $0[.omlx] = { Tests.stepCatalog(Tests.stepModels.filter { $0.id != "Qwen4-122B-A10B-oQ4e" }, tool: $0) } }
        await mac.answer()
        check(state.chosen?.id == "Gemma-4-12B-oQ8e" && state.firstSteps.gone == nil, "What the person chose stays chosen while others go")
        mac.answers.update { $0[.omlx] = { Tests.stepCatalog(Tests.stepModels.filter { $0.id != "Gemma-4-12B-oQ8e" }, tool: $0) } }
        await mac.answer()
        check(state.firstSteps.gone == "Gemma-4-12B-oQ8e" && state.chosen?.id == "Qwen4-35B-A3B-oQ6e-mtp", "Once it is gone that is said, and another is chosen: \(state.firstSteps.gone ?? "-") \(state.modelID)")
        // All too small or too large.
        mac.here.set(["claude", "codex"])
        mac.answers.update { $0[.omlx] = { Tests.stepCatalog([Tests.stepModels[2], Tests.stepModels[3]], tool: $0) } }
        await mac.answer()
        state.pickHarness("claude")
        await mac.answer()
        check(state.firstOther?.id == "codex" && FirstBeginStep.lacks(state) == "No model suits Claude Code yet.", "Where none suits, a harness that is here and takes one is offered: \(state.firstOther?.id ?? "-") \(FirstBeginStep.lacks(state) ?? "-")")
        state.pickHarness("codex")
        await mac.answer()
        check(state.chosen?.id == "Qwen4-4B-oQ4" && FirstBeginStep.lacks(state) == nil, "and with it there is a model")
        mac.answers.update { $0[.omlx] = { _ in Catalog(state: .auth) } }
        await mac.answer()
        check(FirstBeginStep.lacks(state)?.contains("key") == true && state.firstStep == .model, "An engine that wants a key lets one go on, and isn't said to be stopped: \(FirstBeginStep.lacks(state) ?? "-")")
    }

    /// A server that speaks only the way of some harnesses.
    @MainActor private static func firstStepsServer(_ temp: URL) async throws {
        let mac = StepsMac(temp.appendingPathComponent("first-steps/server"), here: ["claude", "pi"]), state = mac.state
        await mac.begin()
        check(state.tool == "claude", "Claude Code is chosen where it can be")
        mac.cant.set(["claude"])
        await mac.answer()
        await mac.answer()
        check(state.tool == "pi" && state.stepHarnesses?.rows.map(\.id).first == "pi" && FirstBeginStep.lacks(state) == nil, "Where the engine can't serve it another is, that it can: \(state.tool) \(FirstBeginStep.lacks(state) ?? "-")")
        mac.cant.set(["claude", "pi"])
        await mac.answer()
        check(FirstBeginStep.lacks(state) == "No harness on this Mac can run on oMLX.", "and with none that it can serve nobody is told to install one: \(FirstBeginStep.lacks(state) ?? "-")")
    }

    // MARK: The folder


    @MainActor private static func firstStepsFolder(_ temp: URL) async throws {
        let root = temp.appendingPathComponent("first-steps/folder"), one = root.appendingPathComponent("coffee-store"), two = root.appendingPathComponent("roastery")
        for folder in [one, two] { try fm.createDirectory(at: folder, withIntermediateDirectories: true) }
        let mac = StepsMac(root.appendingPathComponent("settings")), state = mac.state
        await mac.begin()
        state.pickModel("Gemma-4-12B-oQ8e")
        await mac.answer()
        while state.firstStep != .begin { state.nextFirstStep() }
        state.firstSteps.begins = .folder
        state.firstSteps.ask = { _ in }
        state.folderFromFirstSteps()
        check(state.firstStep == .begin && !state.firstSteps.ending, "Cancelled, one is still at the last step")
        state.firstSteps.ask = { $0.choose(root.appendingPathComponent("nowhere").path) }
        state.folderFromFirstSteps()
        check(state.firstStep == .begin && !state.notice.isEmpty, "also with a folder that isn't there, and it says why")
        state.firstSteps.ask = { $0.choose(one.path) }
        state.folderFromFirstSteps()
        await mac.answer()
        check(state.firstStep == nil && state.path == one.path && mac.written?.at == nil && state.firstStepsCard == nil, "The folder's page opens, and they are over")
        check(state.modelID == "Gemma-4-12B-oQ8e" && mac.store.savedModels(.omlx)?[one.path] == "Gemma-4-12B-oQ8e" && state.tool == "claude", "It has the model and the harness of the steps: \(state.modelID)")
        state.choose(two.path)
        await mac.answer()
        check(state.saved[two.path] == nil && mac.written?.model == nil, "The second folder doesn't")
        await mac.rest()
        check(try mac.store.projects().map(\.path) == [one.path, two.path] && Set(state.projects.map(\.path)).isSuperset(of: [one.path, two.path]), "Both are projects from then on, before anything was said in them: \(state.projects.map(\.path))")
        try mac.store.record(two.path, time: 5, limit: 10)
        try mac.store.list([one.path, two.path, "relative"])
        check(try mac.store.projects().map { "\($0.time) \($0.name)" } == ["5 roastery", "0 coffee-store"], "One with a chat keeps its time, and none is there twice")

        // Opened later, after they were left.
        let later = StepsMac(root.appendingPathComponent("later")), other = later.state
        await later.begin()
        other.leaveFirstSteps()
        await later.rest()
        let after = StepsMac(root.appendingPathComponent("later"))
        await after.begin()
        after.state.choose(one.path)
        await after.answer()
        check(after.state.saved[one.path] == "Qwen4-35B-A3B-oQ6e-mtp" && after.state.firstStepsCard == .model, "The first folder has the model also when it is opened on another day, and the card stays")
        let third = root.appendingPathComponent("third").path, waits = FirstStepsRecord.Model(engine: .omlx, id: "Gemma-4-12B-oQ8e")
        after.state.firstSteps.model = waits
        after.state.giveFirstModel(to: third)
        check(after.state.saved[third] == nil && after.state.firstSteps.model == nil, "Beside another project a folder doesn't, and the model waits no longer")
        after.state.firstSteps.model = waits
        after.state.giveFirstModel(to: one.path)
        check(after.state.saved[one.path] == "Qwen4-35B-A3B-oQ6e-mtp", "nor does one that has a model")

        // Chosen, and then a folder is dropped on the window, or the app is ended: as after Later.
        let dropped = StepsMac(root.appendingPathComponent("dropped"))
        await dropped.begin()
        dropped.state.pickHarness("codex")
        await dropped.answer()
        dropped.state.choseFirst()
        dropped.state.pickModel("Gemma-4-12B-oQ8e")
        await dropped.answer()
        dropped.state.choseFirst()
        await dropped.rest()
        check(dropped.store.tool == "codex" && dropped.written == FirstStepsRecord(at: .model, model: waits), "What is chosen on the first step is kept at once: \(dropped.store.tool) \(dropped.written?.written ?? "-")")
        dropped.state.open([two])
        await dropped.answer()
        check(dropped.state.path == two.path && dropped.state.tool == "codex" && dropped.state.modelID == "Gemma-4-12B-oQ8e", "The folder has it: \(dropped.state.tool) \(dropped.state.modelID)")
        // Days later new projects are given another harness in Settings, and then the card is gone on with.
        dropped.state.setDefaultHarness("claude")
        await dropped.rest()
        dropped.state.resumeFirstSteps()
        await dropped.answer()
        dropped.state.leaveFirstSteps()
        await dropped.rest()
        check(dropped.store.tool == "claude", "Go On and Later change nothing that wasn't touched: \(dropped.store.tool)")
        dropped.state.resumeFirstSteps()
        await dropped.answer()
        for (id, says) in [("pi", "changed there"), ("codex", "changed back")] {
            dropped.state.pickHarness(id)
            await dropped.answer()
            dropped.state.choseFirst()
            await dropped.rest()
            check(dropped.store.tool == id, "but what is \(says) does: \(dropped.store.tool)")
        }
    }

    /// The network settings can't be read, and folders that are more than a new one.
    @MainActor private static func firstStepsUnread(_ temp: URL) async throws {
        let root = temp.appendingPathComponent("first-steps/unread")
        NetworkBook.vault = NetworkVaultStandIn(.refused)
        let mac = StepsMac(root.appendingPathComponent("settings")), state = mac.state
        NetworkBook.vault = nil
        await mac.begin()
        await state.networks.ready()
        await mac.rest()
        check(state.networks.reading == .refused && state.network.newChat.blocked && state.firstStepsFlow.contains(.network)
              && NetworkWords.untold(project: state.networks.reading, locked: state.networks.locked)?.hasPrefix("The Keychain can’t be read.") == true,
              "Where the Keychain can't be read new chats are blocked, and the step says why: \(state.networks.reading) \(state.network.newChat.blocked)")
        state.setFirstBlock(false)
        await mac.rest()
        check(!state.network.newChat.blocked, "What the person says there counts")

        // One that is a project already keeps what it has, and one that can't be written in opens as any other.
        let mine = root.appendingPathComponent("coffee-store"), shut = root.appendingPathComponent("shut")
        for folder in [mine, shut] { try fm.createDirectory(at: folder, withIntermediateDirectories: true) }
        try fm.setAttributes([.posixPermissions: 0o555], ofItemAtPath: shut.path)
        defer { try? fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: shut.path) }
        let known = StepsMac(root.appendingPathComponent("known"))
        try known.store.setTool("claude")
        known.state.beginFirstSteps()
        known.state.reload()
        known.state.choose(mine.path)
        await known.answer()
        known.state.pickHarness("pi")
        await known.rest()
        known.state.pickModel("Gemma-4-12B-oQ8e")
        await known.answer()
        known.state.repeatFirstSteps()
        await known.answer()
        while known.state.firstStep != .begin { known.state.nextFirstStep(); await known.rest() }
        known.state.firstSteps.begins = .folder
        known.state.firstSteps.ask = { $0.choose(mine.path) }
        known.state.folderFromFirstSteps()
        await known.answer()
        check(known.state.firstStep == nil && known.state.path == mine.path && known.state.tool == "pi" && known.state.modelID == "Gemma-4-12B-oQ8e",
              "A folder that is a project already keeps its harness and model: \(known.state.tool) \(known.state.modelID)")
        while state.firstStep != .begin { state.nextFirstStep() }
        state.firstSteps.begins = .folder
        state.firstSteps.ask = { $0.choose(shut.path) }
        state.folderFromFirstSteps()
        await mac.answer()
        check(state.firstStep == nil && state.path == shut.path, "One that can't be written in opens, as it does everywhere")
    }

    // MARK: What opens over them

    @MainActor private static func firstStepsOver(_ temp: URL) async throws {
        let root = temp.appendingPathComponent("first-steps/over"), folder = root.appendingPathComponent("design-system")
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        for step in FirstStep.allCases {
            let mac = StepsMac(root.appendingPathComponent("at-\(step.rawValue)")), state = mac.state
            await mac.begin()
            state.setNewChats(.chat)
            while state.firstStep != step { state.nextFirstStep() }
            state.open([folder])
            await mac.rest()
            check(state.firstStep == nil && state.path == folder.path && state.firstStepsCard == step && mac.written?.at == step, "A folder that is dropped or opened from the Finder has the window at once, as after Later · \(step.title)")
            state.path = LooseChats.folder
            check(state.firstStep == nil && state.firstStepsCard == step, "and they don't come back by themselves · \(step.title)")
            state.resumeFirstSteps()
            check(state.firstStep == step, "Go On is where one was · \(step.title)")
            state.leaveFirstSteps()
            state.forgetFirstSteps()
            await mac.rest()
            check(state.firstStepsCard == nil && mac.written?.at == nil, "and × puts them away for good · \(step.title)")
        }
        let mac = StepsMac(root.appendingPathComponent("commands")), state = mac.state
        await mac.begin()
        state.setNewChats(.chat)
        let on = Command.allCases.filter { state.enabled($0) }
        check(Set(on).isSubset(of: PickerState.besideFirstSteps) && [.openFolder, .looseChat, .settings, .goTo, .close].allSatisfy(on.contains), "Nothing acts behind them: \(on)")
        func press(_ code: UInt16, _ words: String) -> Bool {
            state.key(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: 0, context: nil, characters: words, charactersIgnoringModifiers: words, isARepeat: false, keyCode: code)!)
        }
        check(!press(45, "n") && !press(36, "\r") && !press(125, "") && press(53, "\u{1b}") && state.firstStep == .model, "The window's bare keys are theirs, and Escape closes nothing")
        // Left, and the terminal chosen in Settings meanwhile: the card names a step that there is.
        while state.firstStep != .look { state.nextFirstStep() }
        state.leaveFirstSteps()
        state.setNewChats(.terminal)
        check(state.firstStepsCard == .network, "The card names the next one that there is")
        state.setNewChats(.chat)
        state.resumeFirstSteps()
        state.chatWithoutProject()
        await mac.rest()
        check(state.firstStep == nil && state.firstStepsCard == .look && LooseChats.is(state.path), "New Chat Without a Project leaves them as well")
    }

    // MARK: Again

    @MainActor private static func firstStepsRepeat(_ temp: URL) async throws {
        let root = temp.appendingPathComponent("first-steps/repeat"), folder = root.appendingPathComponent("coffee-store")
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        let mac = StepsMac(root.appendingPathComponent("settings")), state = mac.state
        try mac.store.setTool("codex")
        state.beginFirstSteps()
        state.reload()
        state.choose(folder.path)
        await mac.answer()
        state.pickHarness("pi")
        await mac.rest()
        state.pickModel("Gemma-4-12B-oQ8e")
        await mac.answer()
        struct Kept: Equatable { var harnesses: [String: String], models: [String: String]?, tool: String, engine: EngineKind, place: ChatSurface, reading: ChatReading }
        func kept() -> Kept { Kept(harnesses: mac.store.harnesses(), models: mac.store.savedModels(.omlx), tool: mac.store.tool, engine: mac.store.engine, place: mac.store.newChats, reading: mac.store.reading) }
        let before = kept()
        state.repeatFirstSteps()
        await mac.answer()
        check(state.firstStep == .model && state.firstSteps.again && state.tool == "codex", "Show Again… begins at the first step, with the harness of new projects")
        while state.firstStep != .begin { state.nextFirstStep(); await mac.rest() }
        state.leaveFirstSteps()
        await mac.answer()
        check(before == kept(), "Gone through without a choice they change nothing: \(before) \(kept())")
        // The page of the chats had begun to choose for itself as they came over it.
        state.repeatFirstSteps()
        await state.settleLoose()
        await mac.answer()
        check(state.tool == "codex" && before.tool == kept().tool, "Nothing is chosen behind them: \(state.tool)")
        state.leaveFirstSteps()
        await mac.answer()
        check(state.path == folder.path && state.firstStepsCard == nil && mac.written == nil, "One is back where one was, and there is no card")
        state.repeatFirstSteps()
        await mac.answer()
        state.pickHarness("claude")
        await mac.answer()
        state.leaveFirstSteps()
        await mac.answer()
        check(mac.store.tool == "claude" && mac.store.harnesses()[folder.path] == "pi" && state.path == folder.path && state.tool == "pi", "What is changed there is that of new projects, and no project's own")
        state.show(.later)
        state.repeatFirstSteps()
        check(state.firstStep == nil && !state.opensFirstSteps, "A sheet in the window is answered first")
        state.show(.projects)
        // Left half way before: Help goes on there, Settings begins again.
        state.firstSteps.at = .network
        state.openFirstSteps()
        check(state.firstStep == .network && !state.firstSteps.again, "Help › First Steps… goes on where they were left")
        state.leaveFirstSteps()
        state.repeatFirstSteps()
        await mac.rest()
        check(state.firstStep == .model && mac.written?.at == nil, "and Show Again… from the start, without a card after it")
        state.chatFromFirstSteps()
        check(state.firstStepsCard == nil, "nor after its end")
    }

    // MARK: The words

    @MainActor private static func firstStepsWords(_ temp: URL) async throws {
        let mac = StepsMac(temp.appendingPathComponent("first-steps/words")), state = mac.state
        await mac.begin()
        check(FirstBeginStep.honest(state) == ("What you write goes to the model on this Mac.", false), "Where what is written goes is said")
        mac.overrides.set([ClaudeOverride(file: "/Users/x/.claude/settings.json", place: .user, keys: [ClaudeSettings.baseURL], local: false)])
        state.readClaudeSettings()
        await mac.answer()
        check(FirstBeginStep.honest(state).warns && FirstBeginStep.honest(state).words.hasSuffix("sets ANTHROPIC_BASE_URL (not this Mac). Claude Code sends its requests there instead of to oMLX.") && state.firstElsewhere == FirstBeginStep.honest(state).words, "and that Claude Code's own settings send it elsewhere: \(FirstBeginStep.honest(state).words)")
        mac.overrides.set([ClaudeOverride(file: "/Users/x/.claude/settings.json", place: .user, keys: ["ANTHROPIC_MODEL"])])
        state.readClaudeSettings()
        await mac.answer()
        check(state.firstElsewhere == nil, "but not of one that only names a model")
        mac.overrides.set([])
        state.readClaudeSettings()
        await mac.answer()
        check(FirstNetworkStep.sentence(.harness("OpenClaw")) == "OpenClaw can’t be kept off the internet." && FirstNetworkStep.sentence(.model("x", host: "studio.local")) == "x runs at studio.local: what you write goes there.", "and what can't be kept")
        let names = FirstNames(state)
        for phase in [FirstExample.Phase.reads, .edits, .asks, .denied, .runs, .done] {
            let lines = FirstTerminal.lines(names, phase).map { $0.map(\.words).joined() }
            check(lines.first == "Claude Code · Qwen4-35B · ~/Sites/coffee-store" && lines.contains { $0.contains("cart.js") }, "The terminal has the same chat · \(phase) \(lines.first ?? "")")
        }
        let row = SettingsCatalog.rows.first { $0.id == "first-steps" }
        check(row?.pane == .general && SettingsCatalog.sections(in: .general).first?.rows.first?.id == "first-steps", "Settings › General begins with First Steps")
        for word in ["onboarding", "welcome", "tutorial", "first steps"] {
            check(row.map { ([$0.title, $0.detail] + $0.keywords).contains { $0.localizedCaseInsensitiveContains(word) } } == true, "and is found by “\(word)”")
        }
    }

    // MARK: The window

    @MainActor private static func firstStepsWindow(_ temp: URL) async throws {
        let mac = StepsMac(temp.appendingPathComponent("first-steps/window")), state = mac.state
        await mac.begin()
        state.setNewChats(.chat)
        let window = LauncherWindow.make(root: MainView(state: state), size: LauncherLayout.standard)
        defer { window.contentViewController = nil; window.close() }
        func asked(_ on: Bool) { _ = NSApp.perform(NSSelectorFromString("accessibilitySetValue:forAttribute:"), with: NSNumber(value: on), with: "AXEnhancedUserInterface") }
        asked(true)
        defer { asked(false) }
        func words() -> [String] { stepsSaid(window).map(\.words).filter { !$0.isEmpty } }
        func has(_ text: String) -> Bool { words().contains { $0.contains(text) } }
        func soon(_ what: () -> Bool) async -> Bool {
            for _ in 0 ..< 200 { if what() { return true }; try? await Task.sleep(for: .milliseconds(25)) }
            return what()
        }
        func press(_ title: String) -> Bool { stepsSaid(window).first { $0.words == title }?.node.accessibilityPerformPress?() ?? false }
        check(await soon { has("Your harness and model") && has("Step 1 of 5") && has("Claude Code") && has("Qwen4-35B-A3B-oQ6e-mtp") }, "The window has the first step in it: \(words())")
        check(!has("Open Folder") && !has("Search"), "and nothing else beside it")
        // On macOS 26 the bar's ground would cover the count of the steps. Only a window on the screen shows it.
        let clear = if #available(macOS 27, *) { false } else { true }
        check(window.titlebarAppearsTransparent == clear && window.titlebarSeparatorStyle == .none, "The window's bar covers nothing of them")
        check(has("Qwen4-35B-A3B-oQ6e-mtp, In memory, answers at once, 29 GB, context 512K") && has("Memory for models"), "VoiceOver has a row as one element, with all it says")
        // Under the window's bar macOS blurs what stands there, the count of the steps too, unless what scrolls is clipped. Only a window
        // on the screen shows it, so the rule is kept here.
        for file in ["FirstStepsView.swift", "FirstStepsPane.swift"] {
            let text = try String(contentsOfFile: "Sources/" + file, encoding: .utf8)
            let scrolls = text.components(separatedBy: "ScrollView {").count - 1, clipped = text.components(separatedBy: ".scrollEdgeEffectHidden(true, for: .top).clipped()").count - 1
            check(scrolls > 0 && scrolls == clipped, "What scrolls in the steps is clipped under the head: \(file) \(scrolls) \(clipped)")
        }
        // The window's own question, which hangs on the page that isn't there now.
        let asks = ScreenGuard.noting {
            state.outsideRequest = OutsideRequest(what: .goesOn(""), host: "studio.lan")
            for _ in 0 ..< 40 where state.outsideRequest != nil { RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.025)) }
            state.outsideRequest = nil
            for _ in 0 ..< 10 { RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.02)) }
        }
        check(asks.contains { $0.hasPrefix("NSAlert") }, "A question of the window is asked over the steps too: \(asks)")
        // And whatever the window comes to ask later.
        func questions(_ file: String) throws -> Set<String> {
            let text = try String(contentsOfFile: "Sources/" + file, encoding: .utf8)
            return Set(text.matches(of: /\.modifier\((\w+Confirmation)\(/).map { String($0.1) })
        }
        let there = try questions("PickerView.swift"), here = try questions("FirstStepsView.swift")
        check(there.count > 5 && there.isSubset(of: here), "Every question that hangs on PickerView hangs on the steps as well: \(there.subtracting(here).sorted())")
        check(press("Codex") || press("Codex, 0.153.0"), "A row is pressed")
        check(await soon { state.tool == "codex" }, "and chosen")
        check(await soon { state.fallbackTool == "codex" }, "and that of new projects at once, before Continue")
        check(press("Continue") && state.firstStep == .place, "Continue goes on")
        check(await soon { has("Chat or terminal?") && has("Step 2 of 5") }, "and the window shows it: \(words())")
        check(press("Terminal. The harness’s own screen, as in the Terminal app.") && state.newChats == .terminal, "A card is pressed")
        check(await soon { has("Step 2 of 4") && has("Example of a chat in its terminal") }, "The count and the piece at the right go with it at once")
        check(press("Back") && state.firstStep == .model && press("Later") && state.firstStepsCard == .model, "Back and Later do what they say")
        check(await soon { has("Go On") && has("First Steps") }, "After Later the window is there, with the card: \(words())")
        func split(_ view: NSView) -> NSSplitView? { view as? NSSplitView ?? view.subviews.lazy.compactMap(split).first }
        window.setContentSize(LauncherLayout.minimum)
        check(await soon {
            window.contentView?.layoutSubtreeIfNeeded()
            guard let content = window.contentView, let split = split(content) else { return false }
            return split.convert(split.bounds, to: nil).height <= LauncherLayout.minimum.height + 0.5
        }, "In the smallest window it asks for no more height than there is: \(window.contentView.flatMap(split).map { $0.convert($0.bounds, to: nil) } ?? .zero)")
        check(!window.titlebarAppearsTransparent && window.titlebarSeparatorStyle != .none, "After them the window has its bar back")
        check(state.starts && has("What would you like to do?") && has("Chats") && has("Open Folder…"), "The window without a project is there, with Chats, the card and Open Folder… in its sidebar: \(words())")
        check(press("First Steps…") && state.firstStep == .model && !state.firstSteps.again, "First Steps… at its foot goes on as the card does")
        check(await soon { has("Step 1 of") } && press("Later"), "and Later leads back")
        check(await soon { has("Go On") } && press("Put First Steps away") && state.firstStepsCard == nil, "whose × puts it away")
        check(await soon { !has("Go On") } && press("First Steps…") && state.firstStep == .model && state.firstSteps.again, "After that it shows them again")
    }
    /// In a wide window the example stands in the column that a chat has, not from edge to edge.
    @MainActor private static func firstStepsWide(_ temp: URL) async throws {
        let mac = StepsMac(temp.appendingPathComponent("first-steps/wide")), state = mac.state
        await mac.begin()
        state.setNewChats(.chat)
        let size = CGSize(width: 1700, height: 900), window = LauncherWindow.make(root: MainView(state: state), size: size)
        defer { window.contentViewController = nil; window.close() }
        func asked(_ on: Bool) { _ = NSApp.perform(NSSelectorFromString("accessibilitySetValue:forAttribute:"), with: NSNumber(value: on), with: "AXEnhancedUserInterface") }
        asked(true)
        defer { asked(false) }
        func place(_ words: String) async -> NSRect? {
            for _ in 0 ..< 200 {
                if let node = stepsSaid(window).first(where: { $0.words.hasPrefix(words) })?.node, let frame = node.accessibilityFrame?(), frame.width > 0 { return frame.offsetBy(dx: -window.frame.minX, dy: 0) }
                try? await Task.sleep(for: .milliseconds(25))
            }
            return nil
        }
        let left = FirstStepsView.column(size.width) + 1, middle = (left + size.width) / 2, half = ChatColumn.width / 2 + 1
        let first = await place("The total is a cent too high. Find out why and fix it."), says = await place("I’ll look at how the cart adds up.")
        check(first.map { abs($0.maxX - (middle + ChatColumn.width / 2)) < 16 } == true && says.map { abs($0.minX - (middle - ChatColumn.width / 2)) < 3 } == true,
              "The example's words begin and end where a chat's do: \(first ?? .zero) \(says ?? .zero), the middle is \(middle)")
        state.nextFirstStep()
        state.nextFirstStep()
        let asks = await place("What was it?")
        check(state.firstStep == .look && asks.map { $0.maxX <= middle + half && $0.maxX > middle } == true, "So does the reply beside the look: \(asks ?? .zero)")
        state.nextFirstStep()
        let site = await place("registry.npmjs.org")
        check(state.firstStep == .network && site.map { $0.minX >= middle - half } == true, "and the Network page isn't wider either: \(site ?? .zero)")
    }
    /// Every element of a window as VoiceOver has it: what it is called, and how it is pressed.
    @MainActor private static func stepsSaid(_ window: NSWindow) -> [(node: StepsAccessibility, words: String)] {
        func walk(_ object: NSObject, _ depth: Int = 0) -> [(node: StepsAccessibility, words: String)] {
            guard depth < 60 else { return [] }
            let node = unsafeBitCast(object, to: StepsAccessibility.self)
            func says(_ selector: Selector) -> Bool { object.responds(to: selector) }
            let children = says(#selector(StepsAccessibility.accessibilityChildren)) ? (node.accessibilityChildren?() ?? []).compactMap { $0 as? NSObject } : []
            let label = says(#selector(StepsAccessibility.accessibilityLabel)) ? node.accessibilityLabel?() ?? "" : ""
            let value = says(#selector(StepsAccessibility.accessibilityValue)) ? node.accessibilityValue?() as? String ?? "" : ""
            return [(node, (label.isEmpty ? value : label).replacingOccurrences(of: "\u{A0}", with: " "))] + children.flatMap { walk($0, depth + 1) }
        }
        window.contentView?.layoutSubtreeIfNeeded()
        return walk(window)
    }

    // MARK: Pictures

    /// SHELLSTAR_RENDER_ONLY=firststeps. The states are made first: a picture is drawn in one go and can't wait for them.
    @MainActor static func renderFirstSteps(_ suffix: String, render: (AnyView, String, CGSize) throws -> Void) throws {
        let base = fm.temporaryDirectory.appendingPathComponent("shellstar-steps-" + UUID().uuidString), wanted = FirstStepsDesk.wanted
        FirstStepsDesk.wanted = true
        defer { FirstStepsDesk.wanted = wanted; try? fm.removeItem(at: base) }
        final class Made { var all: [(name: String, size: CGSize, state: PickerState, set: @MainActor (PickerState) -> Void)]? }
        let made = Made()
        Task { made.all = (try? await firstStepsPictures(base)) ?? [] }
        let late = Date(timeIntervalSinceNow: 60)
        while made.all == nil, Date() < late { RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.05)) }
        let only = ProcessInfo.processInfo.environment["SHELLSTAR_STEPS"].map { $0.split(separator: ",").map(String.init) }
        for one in made.all ?? [] where only?.contains(one.name) ?? true {
            one.set(one.state)
            try render(AnyView(MainView(state: one.state).environment(\.appearsActive, true)), "Welcome-Steps-" + one.name + "-" + suffix, one.size)
        }
    }
    /// Every step in every state, dark and light, at the size of a first launch, at the narrowest and in the smallest window.
    @MainActor static func firstStepsPictures(_ base: URL) async throws -> [(name: String, size: CGSize, state: PickerState, set: @MainActor (PickerState) -> Void)] {
        let whole = LauncherLayout.standard, narrow = CGSize(width: 778, height: 698), least = LauncherLayout.minimum
        var all: [(name: String, size: CGSize, state: PickerState, set: @MainActor (PickerState) -> Void)] = []
        func at(_ step: FirstStep, _ more: @escaping @MainActor (PickerState) -> Void = { _ in }) -> @MainActor (PickerState) -> Void {
            { state in (state.firstSteps.at, state.firstSteps.open) = (step, true); state.setNewChats(.chat); state.path = LooseChats.folder; more(state) }
        }
        func mac(_ name: String, here: [String]? = ["claude", "codex", "pi"], omlx: @escaping @Sendable (String) -> Catalog = { Tests.stepCatalog(tool: $0) }, ollama: @escaping @Sendable (String) -> Catalog = { _ in Catalog(state: .offline) }) -> StepsMac {
            StepsMac(base.appendingPathComponent(name), here: here, omlx: omlx, ollama: ollama)
        }
        let usual = mac("usual")
        await usual.begin()
        await usual.state.lookForFirstSteps()
        for (size, word) in [(whole, ""), (narrow, "-778"), (least, "-least")] {
            for step in FirstStep.allCases { all.append(("\(step.rawValue)\(word)", size, usual.state, at(step))) }
        }
        for step in [FirstStep.model, .look, .network, .begin] { all.append(("\(step.rawValue)-wide", CGSize(width: 1710, height: 1000), usual.state, at(step))) }
        all.append(("2-terminal", whole, usual.state, at(.place) { $0.setNewChats(.terminal) }))
        all.append(("3-colour", whole, usual.state, at(.look) { $0.setReading(.colour); $0.firstSteps.acts = .reads }))
        all.append(("4-blocked", whole, usual.state, at(.network) { $0.setReading(.plain); $0.network.policy.blockNewChats = true }))
        all.append(("4-blocked-778", narrow, usual.state, at(.network)))
        all.append(("5-folder", whole, usual.state, at(.begin) { $0.network.policy.blockNewChats = false; $0.firstSteps.begins = .folder }))
        all.append(("1-asks", whole, usual.state, at(.model) { $0.firstSteps.begins = .chat; $0.setAsterMoves(false) }))
        all.append(("2-terminal-asks", whole, usual.state, at(.place) { $0.setNewChats(.terminal) }))
        all.append(("left-least", least, usual.state, at(.look) { $0.firstSteps.open = false }))
        all.append(("left", whole, usual.state, at(.look) { $0.firstSteps.open = false }))

        let none = mac("none", here: nil, omlx: { _ in Catalog(state: .offline) })
        none.there.set(false)
        await none.begin()
        none.here.set([])
        await none.state.lookForFirstSteps()
        for (step, size, word) in [(FirstStep.model, whole, ""), (.model, narrow, "-778"), (.begin, whole, "")] { all.append(("\(step.rawValue)-none\(word)", size, none.state, at(step))) }
        for (name, here, catalog) in [("stopped", ["claude", "codex"], Catalog.State.offline), ("nomodel", ["claude"], .empty), ("key", ["claude"], .auth), ("noharness", [], .ready), ("one", ["claude"], .ready)] {
            let one = mac(name, here: here, omlx: { tool in catalog == .ready ? Tests.stepCatalog(name == "one" ? [Tests.stepModels[1]] : Tests.stepModels, tool: tool) : Catalog(state: catalog) })
            await one.begin()
            one.state.weighFirstModel()
            await one.rest()
            try? await Task.sleep(for: .milliseconds(60))
            all.append(("1-" + name, whole, one.state, at(.model)))
        }
        let small = mac("small", here: ["claude", "codex"], omlx: { Tests.stepCatalog([Tests.stepModels[2], Tests.stepModels[3]], tool: $0) })
        await small.begin()
        all.append(("1-small", whole, small.state, at(.model)))
        let elsewhere = mac("elsewhere", here: ["claude"])
        elsewhere.overrides.set([ClaudeOverride(file: home + "/.claude/settings.json", place: .user, keys: ["ANTHROPIC_BASE_URL"], local: false)])
        await elsewhere.begin()
        elsewhere.state.readClaudeSettings()
        try? await Task.sleep(for: .milliseconds(200))
        all.append(("1-elsewhere", whole, elsewhere.state, at(.model)))
        let long = mac("sixty", omlx: { tool in Tests.stepCatalog((0 ..< 60).map { Tests.stepModel("Some-Very-Long-Name-Of-A-Model-With-Every-Suffix-\($0)B-A3B-oQ6e-mtp", gb: 9.4, k: $0 % 2 == 0 ? nil : 128) }, tool: tool) })
        await long.begin()
        all.append(("1-sixty-778", narrow, long.state, at(.model)))
        let looking = mac("looking", here: nil, omlx: { _ in Catalog(state: .checking) })
        looking.state.beginFirstSteps()
        looking.state.reload()
        all.append(("1-looking", whole, looking.state, at(.model)))
        let claw = mac("claw", here: ["openclaw"])
        await claw.begin()
        all.append(("2-openclaw", whole, claw.state, at(.place)))
        all.append(("5-openclaw", whole, claw.state, at(.begin)))
        let cloud = mac("cloud", here: ["claude"], omlx: { _ in Catalog(state: .offline) }, ollama: { tool in Tests.stepCatalog([Tests.stepModel("gemma4:12b", gb: 8, k: 128), Tests.stepModel("coder:480b-cloud", gb: 0, k: 256, remote: "ollama.com")], tool: tool) })
        await cloud.begin()
        cloud.state.pickFirst(.ollama)
        await cloud.answer()
        cloud.state.pickModel("coder:480b-cloud")
        await cloud.answer()
        all.append(("1-cloud", whole, cloud.state, at(.model)))
        all.append(("5-cloud", whole, cloud.state, at(.begin)))
        return all
    }
}

@MainActor @objc private protocol StepsAccessibility {
    @objc optional func accessibilityChildren() -> [Any]?
    @objc optional func accessibilityLabel() -> String?
    @objc optional func accessibilityValue() -> Any?
    @objc optional func accessibilityPerformPress() -> Bool
    @objc optional func accessibilityFrame() -> NSRect
}
