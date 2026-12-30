import AppKit
import SwiftUI

// The First Steps: who sees them, what each of them changes, what is kept when they are left at any point, what opens over them, and how
// they look in every state. Every engine and harness here is made up, and nothing is asked of any server.
// SHELLSTAR_TEST_ONLY=firststeps runs these alone, SHELLSTAR_RENDER_ONLY=firststeps draws them as build/Preview-Steps-….png, and what is left of them in the main
// window as build/Preview-Welcome-Steps-….png.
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
        try await firstStepsBeside(temp)
        try await firstStepsFlow(temp)
        try await firstStepsFollow(temp)
        try await firstStepsServer(temp)
        try await firstStepsFolder(temp)
        try await firstStepsUnread(temp)
        try await firstStepsOver(temp)
        try await firstStepsRepeat(temp)
        try await firstStepsWords(temp)
        try await firstStepsElsewhere(temp)
        try await firstStepsAsk(temp)
        try firstStepsSheets()
        try await firstStepsWindow(temp)
        try await firstStepsRoom(temp)
        try await firstStepsDelegate(temp)
        try await firstStepsLingers(temp)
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
        check(new.state.firstStep == .model && new.written?.at == .model && new.state.firstStepsCard == .model, "Somebody new sees the first step, which is written down as it opens, and the card is there for a window that is behind")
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
        state.steps.pickHarness("goose")
        check(state.installRequest?.id == "goose" && state.tool == "claude", "One that isn't here says how it is installed")
        state.dismissInstall()
        state.steps.pickHarness("codex")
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

    /// What somebody new chooses elsewhere while they are open is not theirs to keep, nor to undo.
    @MainActor private static func firstStepsBeside(_ temp: URL) async throws {
        let mac = StepsMac(temp.appendingPathComponent("first-steps/beside")), state = mac.state
        await mac.begin()
        state.setNewChats(.chat)
        state.nextFirstStep()
        state.pickHarness("pi")
        await mac.answer()
        state.nextFirstStep()
        await mac.rest()
        check(state.firstStep == .look && state.tool == "pi" && mac.store.tool == "claude", "A harness chosen on the page of the chats without a project is that page's alone: \(mac.store.tool)")
        state.setDefaultHarness("codex")
        await mac.rest()
        state.nextFirstStep()
        state.previousFirstStep()
        state.leaveFirstSteps()
        await mac.rest()
        check(mac.store.tool == "codex" && state.fallbackTool == "codex", "One set in Settings meanwhile stays, whatever is pressed in the steps: \(mac.store.tool)")
        state.firstSteps.at = .model
        state.resumeFirstSteps()
        state.steps.pickHarness("claude")
        state.leaveFirstSteps()
        await mac.rest()
        check(mac.store.tool == "claude" && mac.store.harnesses()[mac.loose] == "claude", "and what is chosen in the steps is kept, also when they are left at once: \(mac.store.tool)")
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
        state.steps.pickHarness("claude")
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
        state.steps.pickHarness("openclaw")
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
        state.steps.pickHarness("claude")
        await mac.answer()
        check(state.firstOther?.id == "codex" && FirstBeginStep.lacks(state) == "No model suits Claude Code yet.", "Where none suits, a harness that is here and takes one is offered: \(state.firstOther?.id ?? "-") \(FirstBeginStep.lacks(state) ?? "-")")
        state.steps.pickHarness("codex")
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
        check(state.firstStep == .begin && !state.firstSteps.notice.isEmpty && state.notice.isEmpty, "also with a folder that isn't there, and it says why, where it was asked for")
        state.firstSteps.ask = { $0.choose(one.path) }
        // The main window comes forward with it, and reads its lists again, before the model is written down.
        state.firstSteps.leads = { state.reload() }
        state.folderFromFirstSteps()
        await mac.rest()
        check(state.saved[one.path] == "Gemma-4-12B-oQ8e", "It has the model of the steps at once: \(state.saved[one.path] ?? "-")")
        state.firstSteps.leads = {}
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
        dropped.state.steps.pickHarness("codex")
        await dropped.answer()
        dropped.state.choseFirst()
        dropped.state.pickModel("Gemma-4-12B-oQ8e")
        await dropped.answer()
        dropped.state.choseFirst()
        await dropped.rest()
        check(dropped.store.tool == "codex" && dropped.written == FirstStepsRecord(at: .model, model: waits), "What is chosen on the first step is kept at once: \(dropped.store.tool) \(dropped.written?.written ?? "-")")
        check(dropped.state.dropOnFirstSteps([two]) && dropped.state.firstStep == nil && dropped.state.firstStepsCard == .model, "Dropped on their window a folder is opened, and for them it is as Later")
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
            dropped.state.steps.pickHarness(id)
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

    // MARK: What opens meanwhile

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
            check(state.firstStep == step && state.path == folder.path && state.firstStepsCard == step && mac.written?.at == step, "A folder that is opened from the Finder is in the main window, and the steps stay where they are · \(step.title)")
            state.path = LooseChats.folder
            state.leaveFirstSteps()
            check(state.firstStep == nil && state.firstStepsCard == step, "Later leaves the card · \(step.title)")
            state.resumeFirstSteps()
            check(state.firstStep == step, "Go On is where one was · \(step.title)")
            state.forgetFirstSteps()
            check(state.firstStep == step, "What is open isn't put away · \(step.title)")
            state.leaveFirstSteps()
            state.forgetFirstSteps()
            await mac.rest()
            check(state.firstStepsCard == nil && mac.written?.at == nil, "and × puts them away for good · \(step.title)")
        }
        let mac = StepsMac(root.appendingPathComponent("commands")), state = mac.state
        await mac.begin()
        state.setNewChats(.chat)
        let on = Command.allCases.filter { state.enabled($0) }
        state.leaveFirstSteps()
        check(on == Command.allCases.filter { state.enabled($0) } && [.openFolder, .looseChat, .newChat, .changeHarness, .settings, .goTo, .close].allSatisfy(on.contains), "The main window's commands are what they are without them: \(on)")
        state.resumeFirstSteps()
        func event(_ code: UInt16, _ words: String, _ flags: NSEvent.ModifierFlags = []) -> NSEvent {
            NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags, timestamp: 0, windowNumber: 0, context: nil, characters: words, charactersIgnoringModifiers: words, isARepeat: false, keyCode: code)!
        }
        check(!state.stepsKey(event(45, "n")) && !state.stepsKey(event(36, "\r")) && !state.stepsKey(event(125, "")) && state.stepsKey(event(53, "\u{1b}")) && state.firstStep == .model, "In their window Return is the blue button's, and Escape closes nothing")
        check(!state.stepsKey(event(53, "\u{1b}"), focus: .composing) && state.key(event(125, "")), "nor is it taken from an input method, and the main window has its own keys")
        // Left, and the terminal chosen in Settings meanwhile: the card names a step that there is.
        while state.firstStep != .look { state.nextFirstStep() }
        state.leaveFirstSteps()
        state.setNewChats(.terminal)
        check(state.firstStepsCard == .network, "The card names the next one that there is")
        state.setNewChats(.chat)
        state.resumeFirstSteps()
        state.chatWithoutProject()
        await mac.rest()
        check(state.firstStep == .look && LooseChats.is(state.path), "New Chat Without a Project in the main window leaves them open")
        state.show(.later)
        while state.firstStep != .begin { state.nextFirstStep() }
        state.chatFromFirstSteps()
        state.folderFromFirstSteps()
        check(state.firstStep == .begin && !state.opensFirstSteps, "Their last step waits for a sheet in the main window, where it leads")
        state.show(.projects)
        state.chatFromFirstSteps()
        check(state.firstStep == nil && state.firstStepsCard == nil, "and goes there once that is answered")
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
        state.search = "coffee"
        state.repeatFirstSteps()
        await mac.answer()
        check(state.firstStep == .model && state.firstSteps.again && state.steps.tool == "codex" && state.firstStepsCard == nil, "Show Again… begins at the first step, with the harness of new projects, and without a card")
        check(state.path == folder.path && state.tool == "pi" && state.modelID == "Gemma-4-12B-oQ8e" && state.search == "coffee", "The main window goes on showing what it shows: \(state.path) \(state.tool)")
        state.search = ""
        check(state.steps.chosen == nil && FirstBeginStep.lacks(state) == nil, "With no model chosen yet none is said to be missing where some suit: the page of the chats takes one: \(FirstBeginStep.lacks(state) ?? "-")")
        while state.firstStep != .begin { state.nextFirstStep(); await mac.rest() }
        state.leaveFirstSteps()
        await mac.answer()
        check(before == kept(), "Gone through without a choice they change nothing: \(before) \(kept())")
        // The page of the chats without a project works beside them as it does without them.
        state.repeatFirstSteps()
        state.path = LooseChats.folder
        await mac.answer()
        check(state.looseUnsettled && state.chosen == nil, "In a repeat that page waits for its first harness and model, as ever")
        await state.settleLoose()
        await mac.answer()
        check(!state.looseUnsettled && state.chosen?.blocked == false && state.firstStep == .model, "and takes them, so that a chat can begin there: \(state.tool) \(state.modelID)")
        state.leaveFirstSteps()
        await mac.answer()
        check(before.tool == kept().tool, "New projects keep their harness: \(kept().tool)")
        state.path = folder.path
        await mac.answer()
        check(state.path == folder.path && state.firstStepsCard == nil && mac.written == nil, "There is no card after them")
        state.repeatFirstSteps()
        await mac.answer()
        state.steps.pickHarness("claude")
        await mac.answer()
        state.leaveFirstSteps()
        await mac.answer()
        check(mac.store.tool == "claude" && mac.store.harnesses()[folder.path] == "pi" && state.path == folder.path && state.tool == "pi", "What is changed there is that of new projects, and no project's own")
        // The page of those chats is in the main window meanwhile, and has choices of its own.
        state.path = LooseChats.folder
        state.repeatFirstSteps()
        state.pickHarness("codex")
        await mac.answer()
        state.choseFirst()
        state.leaveFirstSteps()
        await mac.answer()
        check(mac.store.tool == "claude" && mac.store.harnesses()[mac.loose] == "codex", "What is chosen on their page in the main window meanwhile is theirs alone: \(mac.store.tool)")
        state.path = folder.path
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

    // MARK: Beside a chat, and on another engine than the main window's

    @MainActor private static func firstStepsElsewhere(_ temp: URL) async throws {
        let root = temp.appendingPathComponent("first-steps/elsewhere"), folder = root.appendingPathComponent("coffee-store")
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        let mac = StepsMac(root.appendingPathComponent("settings"), ollama: { tool in stepCatalog([stepModel("gemma4:12b", gb: 8, k: 128, loaded: true), stepModel("qwen3.8:27b", gb: 19, k: 256)], tool: tool) }), state = mac.state
        try mac.store.setTool("claude")
        state.beginFirstSteps()
        state.reload()
        state.choose(folder.path)
        state.setNewChats(.chat)
        await mac.answer()
        state.pickHarness("pi")
        state.pickEngine(.ollama)
        await mac.answer()
        let chat = OpenChat.still(folder: folder.path, model: "gemma4:12b", phase: .running, title: "Roast labels", activity: .working)
        state.terminals.add(chat)
        state.show(chat)
        check(state.engine.kind == .ollama && state.tool == "pi" && state.terminals.shownID == chat.id, "A chat of a project on Ollama is shown")
        state.repeatFirstSteps()
        await mac.answer()
        await state.followFirstSteps(again: true)
        let place = state.steps
        check(place.engine.kind == .omlx && !place.shared && place.tool == "claude" && place.catalog.state == .ready && place.listed?.filter(\.usable).map(\.id) == ["claude", "codex", "pi"], "The steps ask the engine of new chats, not that of the chat: \(place.engine.name) \(place.catalog.state)")
        check(state.stepModels.rows.map(\.id).first == "Qwen4-35B-A3B-oQ6e-mtp" && state.stepHarnesses?.rows.first?.id == "claude" && FirstNames(state).harness == "Claude Code", "and show its models and harnesses: \(state.stepModels.rows.map(\.id))")
        place.pickModel("Gemma-4-12B-oQ8e")
        await mac.rest()
        check(FirstBeginStep.lacks(state) == nil && state.firstOutside == nil && state.firstStepsFlow == FirstStep.allCases, "What a first chat needs is asked of the same: \(FirstBeginStep.lacks(state) ?? "-")")
        place.pickHarness("codex")
        await mac.rest()
        check(state.steps.chosen?.id == "Gemma-4-12B-oQ8e" && state.steps.tool == "codex" && mac.store.savedModels(.omlx)?[mac.loose] == "Gemma-4-12B-oQ8e" && mac.store.harnesses()[mac.loose] == "codex", "What is chosen there is that of the chats without a project: \(state.steps.modelID) \(state.steps.tool)")
        check(state.terminals.shownID == chat.id && state.path == folder.path && state.tool == "pi" && state.engine.kind == .ollama && state.catalog.models.first?.id == "gemma4:12b" && mac.store.savedModels(.ollama)?[folder.path] == nil, "and the main window shows the chat all the while")
        // The panels, which name the models of every engine.
        state.firstSteps.panels.open = .model
        let models = ModelChoices(state, conversation: nil, place: state.steps)
        check(state.openPanels == nil && models.rows.first { $0.chosen }?.id == "omlx Gemma-4-12B-oQ8e" && models.rows.contains { $0.id == "ollama gemma4:12b" && !$0.chosen }, "Their panel is theirs, with their model chosen in it: \(models.rows.map(\.id))")
        check(!state.runsKey(125) && state.runsKey(125, for: state.steps) && state.firstSteps.panels.spot != nil && state.runsKey(53, for: state.steps) && state.firstSteps.panels.open == nil, "and so are its keys")
        // The main window goes to a project on the steps' engine and back: they lose nothing of what they know.
        state.terminals.show(nil)
        state.path = LooseChats.folder
        check(state.engine.kind == .omlx && state.steps.shared && state.steps.catalog.state == .ready && state.steps.listed != nil, "As the main window comes to their engine nothing is looked for again: \(state.steps.catalog.state)")
        await mac.answer()
        state.path = folder.path
        check(!state.steps.shared && state.steps.catalog.state == .ready && state.steps.listed != nil && state.steps.chosen?.id == "Gemma-4-12B-oQ8e", "nor as it goes: \(state.steps.catalog.state) \(state.steps.modelID)")
        await mac.answer()
        // Another engine there is that of new projects, and this project keeps its own.
        state.show(chat)
        state.nextFirstStep()
        state.previousFirstStep()
        state.pickFirst(.ollama)
        await mac.answer()
        check(state.steps.engine.kind == .ollama && state.steps.shared && mac.store.engine == .ollama && state.terminals.shownID == chat.id, "Another engine is that of new projects: \(mac.store.engine)")
        state.leaveFirstSteps()
        check(state.terminals.shownID == chat.id && state.path == folder.path && state.firstSteps.looked.isEmpty, "Closed, the main window is as it was")
        // The engine of its project was changed under a chat that goes on on its own, and the new one doesn't answer.
        mac.answers.update { $0[.ollama] = { _ in Catalog(state: .offline) } }
        await mac.answer()
        chat.renew(engine: state.engine)
        check(state.engine.kind == .ollama && state.catalog.state == .offline && state.engineCapsule, "The bar over a chat warns of an engine that is the chat's")
        chat.renew(engine: state.engine(.omlx))
        check(!state.engineCapsule, "and not of one that isn't")
        // Claude Code's own settings send its chats elsewhere, whatever harness the project on show has.
        mac.overrides.set([ClaudeOverride(file: "/Users/x/.claude/settings.json", place: .user, keys: [ClaudeSettings.baseURL], local: false)])
        state.repeatFirstSteps()
        state.steps.pickHarness("claude")
        for _ in 0 ..< 200 where state.firstElsewhere == nil { await mac.rest(); try? await Task.sleep(for: .milliseconds(5)) }
        check(state.claudeOverrides.isEmpty && state.firstElsewhere?.contains("ANTHROPIC_BASE_URL") == true, "What sends Claude Code elsewhere is said in the steps also beside a project that runs Pi: \(state.firstElsewhere ?? "-")")
        mac.overrides.set([])
    }

    // MARK: Whose question it is

    /// Everything that comes up over a window comes up once: over the one that asked for it.
    @MainActor private static func firstStepsAsk(_ temp: URL) async throws {
        let mac = StepsMac(temp.appendingPathComponent("first-steps/asks"), omlx: { tool in stepCatalog([stepModel("One-8B", gb: 8, k: 128, loaded: true), stepModel("Two-8B", gb: 8, k: 128)], tool: tool) }), state = mac.state
        await mac.begin()
        state.setNewChats(.chat)
        await mac.rest()
        /// The windows over which something comes up, with both of them there, as the app has them.
        func asks(_ what: () -> Void) async -> [String] {
            let main = LauncherWindow.make(root: PickerView(state: state)), steps = FirstStepsWindow.make(state: state, frame: CGRect(origin: .zero, size: LauncherLayout.steps), delegate: nil)
            defer { for window in [main, steps] { window.contentViewController = nil; window.close() } }
            for window in [main, steps] { window.contentView?.layoutSubtreeIfNeeded() }
            await mac.rest()
            return await ScreenGuard.hanging {
                what()
                for _ in 0 ..< 200 where ScreenGuard.hung.isEmpty { try? await Task.sleep(for: .milliseconds(20)) }
                // One that came up twice would come with the same turn of the main loop.
                for _ in 0 ..< 10 { try? await Task.sleep(for: .milliseconds(10)) }
            }.map { $0 === main ? "main" : $0 === steps ? "steps" : "other" }
        }
        let (steps, page) = (state.steps, state.page)
        var over: [String] = []
        over = await asks { steps.pickHarness("goose") }
        check(over == ["steps"] && state.installAsker == .steps, "How a harness is installed is said over the steps, where it was asked for: \(over)")
        state.dismissInstall()
        over = await asks { page.pickHarness("goose") }
        check(over == ["main"], "and over the main window, where it was asked for there: \(over)")
        state.dismissInstall()
        // The list of all models is a sheet, which SwiftUI hangs only on a window in view: each window has its own to go by.
        steps.browse()
        check(state.firstSteps.browser?.highlighted == "One-8B" && state.screen == .projects && state.enabled(.newChat), "Manage Models… opens the list over the steps, and the main window has no sheet and goes on")
        func event(_ code: UInt16, _ words: String = "", _ flags: NSEvent.ModifierFlags = []) -> NSEvent {
            NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags, timestamp: 0, windowNumber: 0, context: nil, characters: words, charactersIgnoringModifiers: words, isARepeat: false, keyCode: code)!
        }
        check(state.stepsKey(event(125), listed: true) && state.firstSteps.browser?.highlighted == "Two-8B" && state.highlightedModel != "Two-8B", "The arrows go through it")
        check(state.stepsKey(event(36, "\r"), listed: true) && state.firstSteps.browser == nil, "and Return takes one, and closes it")
        await mac.rest()
        check(state.steps.modelID == "Two-8B" && state.screen == .projects, "which is the steps' then: \(state.steps.modelID)")
        for (key, says) in [(event(53, "\u{1b}"), "Escape"), (event(13, "w", .command), "⌘W")] {
            steps.browse()
            check(state.stepsKey(event(3, "f", .command), listed: true) && state.firstSteps.browser?.searching == true && !state.searching, "⌘F searches in it, not in the main window")
            check(state.stepsKey(key, listed: true) && state.firstSteps.browser == nil && state.firstStep == .model, "\(says) closes the list alone")
        }
        page.browse()
        check(state.screen == .models && state.firstSteps.browser == nil, "That of the main window is the main window's")
        state.show(.projects)
        // Before an unload the engine is asked first, and the question comes a moment later.
        over = await asks { steps.asks { state.toggleLoaded("One-8B", on: steps.engine, for: steps.tool) } }
        check(over == ["steps"] && state.unloadRequest?.asker == .steps, "A question that comes a moment later still comes over the steps: \(over)")
        let command = state.enabled(.openFolder)
        state.show(.projects)
        check(command && state.unloadRequest != nil, "The main window goes on meanwhile, and doesn't take it down")
        state.leaveFirstSteps()
        check(state.unloadRequest == nil && state.transitions["One-8B"] == nil, "It goes with their window")
        state.resumeFirstSteps()
        over = await asks { state.toggleLoaded("One-8B") }
        check(over == ["main"] && state.unloadRequest?.asker == .main, "and the main window's own comes over that: \(over)")
        state.cancelUnload()
        let host = EndpointSettings(url: "http://studio.lan:8080")
        over = await asks { steps.asks { state.outsideRequest = OutsideRequest(what: .endpoint(host), host: host.host) } }
        check(over == ["steps"] && state.asksOutside, "Whether chats may go to another computer is asked over the steps: \(over)")
        state.outsideRequest = nil
        over = await asks { state.outsideRequest = OutsideRequest(what: .goesOn(""), host: "studio.lan") }
        check(over == ["main"], "and of a chat over the main window: \(over)")
        state.outsideRequest = nil
        // What goes wrong is said where it was asked for.
        steps.asks { state.say("Open oMLX in Applications.") }
        check(state.firstSteps.notice == "Open oMLX in Applications." && state.notice.isEmpty && steps.notice != page.notice, "So is what went wrong")
        // The endpoint outside this Mac is chosen there while the main window is on oMLX.
        try mac.store.assign("/tmp", engine: .omlx)
        let work = temp.appendingPathComponent("first-steps/asks-project")
        try fm.createDirectory(at: work, withIntermediateDirectories: true)
        state.choose(work.path)
        await mac.answer()
        state.pickEngine(.omlx)
        await mac.answer()
        try mac.store.saveEndpoint(host)
        state.reload()
        state.pickFirst(.endpoint)
        await mac.rest()
        check(state.engine.kind == .omlx && state.outsideRequest?.asker == .steps && state.endpointUnsaid, "Choosing an endpoint outside this Mac asks there, also while the main window is on another engine: \(state.engine.kind) \(String(describing: state.outsideRequest?.asker))")
        state.leaveFirstSteps()
        check(state.outsideRequest == nil && state.enabled(.openFolder), "and the question goes with the steps")
        state.path = LooseChats.folder
        check(state.engine.kind == .endpoint && state.outsideRequest?.asker == .main && state.asksOutside, "Nobody has answered it: over the main window it comes once that is on the endpoint")
        state.outsideRequest = nil
        // What was begun in the steps and ends after them.
        state.path = work.path
        state.resumeFirstSteps()
        state.notice = ""
        let late = state.steps.asks { Task {
            while state.firstSteps.open { await Task.yield() }
            state.say("Could not save this model.")
            state.askEndpoint()
        } }
        state.leaveFirstSteps()
        await late.value
        check(state.notice == "Could not save this model." && state.firstSteps.notice.isEmpty, "What goes wrong once they are closed is said in the main window: \(state.notice)")
        check(state.outsideRequest?.asker == .main && state.asksOutside, "and what is asked then is asked there")
        state.outsideRequest = nil
        state.resumeFirstSteps()
        state.notice = ""
        check(!state.dropOnFirstSteps([work.appendingPathComponent("gone.txt")]) && state.firstStep != nil && !state.firstSteps.notice.isEmpty && state.notice.isEmpty, "What can't be opened is refused where it was dropped: \(state.firstSteps.notice)")
        state.firstSteps.notice = ""
        state.steps.asks { state.revealClaudeSettings(ClaudeOverride(file: work.appendingPathComponent("settings.json").path, place: .user, keys: ["ANTHROPIC_MODEL"])) }
        check(!state.firstSteps.notice.isEmpty && state.notice.isEmpty, "So is a settings file that has gone: \(state.firstSteps.notice)")
        state.leaveFirstSteps()
    }

    /// Closed from without, their window takes along what hangs on it.
    @MainActor private static func firstStepsSheets() throws {
        var said: [String] = []
        func window(_ name: String, _ sheet: Sheeted? = nil) -> Sheeted {
            let window = Sheeted(contentRect: NSRect(x: 0, y: 0, width: 100, height: 100), styleMask: [.titled, .closable], backing: .buffered, defer: true)
            window.isReleasedWhenClosed = false
            (window.title, window.over, window.says) = (name, sheet, { said.append($0) })
            return window
        }
        FirstStepsWindow.close(window("steps", window("list", window("question"))))
        check(said == ["question ends", "list ends", "steps closes"], "A question over the list of all models ends first, then the list, and then the window closes: \(said)")
        let launcher = try String(contentsOfFile: "Sources/Launcher.swift", encoding: .utf8)
        check(launcher.contains("FirstStepsWindow.close(steps)") && !launcher.contains("steps.close()"), "So does the app close it")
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

    /// Has VoiceOver's tree of the checks' windows made, and undoes that.
    @MainActor private static func stepsAsked() -> () -> Void {
        func asked(_ on: Bool) { _ = NSApp.perform(NSSelectorFromString("accessibilitySetValue:forAttribute:"), with: NSNumber(value: on), with: "AXEnhancedUserInterface") }
        asked(true)
        return { asked(false) }
    }
    @MainActor private static func soon(_ what: () -> Bool) async -> Bool {
        for _ in 0 ..< 200 { if what() { return true }; try? await Task.sleep(for: .milliseconds(25)) }
        return what()
    }

    @MainActor private static func firstStepsWindow(_ temp: URL) async throws {
        let mac = StepsMac(temp.appendingPathComponent("first-steps/window")), state = mac.state
        await mac.begin()
        state.setNewChats(.chat)
        let window = FirstStepsWindow.make(state: state, frame: CGRect(origin: .zero, size: LauncherLayout.steps), delegate: nil), main = LauncherWindow.make(root: PickerView(state: state), size: LauncherLayout.first)
        defer { for one in [window, main] { one.contentViewController = nil; one.close() } }
        let done = stepsAsked()
        defer { done() }
        func words(_ one: NSWindow) -> [String] { stepsSaid(one).map(\.words).filter { !$0.isEmpty } }
        func has(_ text: String, _ one: NSWindow) -> Bool { words(one).contains { $0.contains(text) } }
        func has(_ text: String) -> Bool { has(text, window) }
        func press(_ title: String, _ one: NSWindow) -> Bool { stepsSaid(one).first { $0.words == title }?.node.accessibilityPerformPress?() ?? false }
        func press(_ title: String) -> Bool { press(title, window) }
        check(await soon { has("Your harness and model") && has("Step 1 of 5") && has("Claude Code") && has("Qwen4-35B-A3B-oQ6e-mtp") }, "The window has the first step in it: \(words(window))")
        check(!has("Open Folder") && !has("Search") && window.title == "First Steps", "and nothing else beside it, and is called First Steps in the Window menu")
        check(await soon { has("What would you like to do?", main) && has("Chats", main) && has("Open Folder…", main) }, "The main window is what it always is meanwhile: \(words(main))")
        // What it can and can't be.
        let mask = window.styleMask, buttons = [NSWindow.ButtonType.closeButton, .miniaturizeButton, .zoomButton].map { window.standardWindowButton($0) }
        check(window.frame.size == CGSize(width: 900, height: 660) && mask.contains(.closable) && !mask.contains(.resizable) && !mask.contains(.miniaturizable) && window.isMovable, "It is 900 by 660 points, can be moved and closed, and neither resized nor put into the Dock: \(window.frame.size)")
        check(buttons[0]?.isEnabled == true && buttons[1]?.isEnabled != true && buttons[2]?.isEnabled != true, "Of its three buttons only the red one works")
        check(window.collectionBehavior.contains(.fullScreenAuxiliary) && !window.collectionBehavior.contains(.fullScreenPrimary), "It can stand over a main window in full screen, and has none of its own")
        check(window.titlebarAppearsTransparent && window.titlebarSeparatorStyle == .none && window.titleVisibility == .hidden, "Its bar covers nothing of the steps")
        let red = buttons[0].map { $0.convert($0.bounds, to: nil) } ?? .zero
        check(abs(window.frame.height - red.midY - FirstStepsView.head / 2) <= 1 && red.maxX < 60, "The red button stands over the words' column, on the line of the count beside it: \(red)")
        check(has("Qwen4-35B-A3B-oQ6e-mtp, In memory, answers at once, 29 GB, context 512K") && has("Memory for models"), "VoiceOver has a row as one element, with all it says")
        // Under the window's bar macOS blurs what stands there, the count of the steps too, unless what scrolls is clipped. Only a window
        // on the screen shows it, so the rule is kept here.
        for file in ["FirstStepsView.swift", "FirstStepsPane.swift"] {
            let text = try String(contentsOfFile: "Sources/" + file, encoding: .utf8)
            let scrolls = text.components(separatedBy: "ScrollView {").count - 1, clipped = text.components(separatedBy: ".scrollEdgeEffectHidden(true, for: .top).clipped()").count - 1
            check(scrolls > 0 && scrolls == clipped, "What scrolls in the steps is clipped under the head: \(file) \(scrolls) \(clipped)")
        }
        check(press("Codex") || press("Codex, 0.153.0"), "A row is pressed")
        check(await soon { state.steps.tool == "codex" }, "and chosen")
        check(await soon { state.fallbackTool == "codex" }, "and that of new projects at once, before Continue")
        check(press("Continue") && state.firstStep == .place, "Continue goes on")
        check(await soon { has("Chat or terminal?") && has("Step 2 of 5") }, "and the window shows it: \(words(window))")
        check(press("Terminal. The harness’s own screen, as in the Terminal app.") && state.newChats == .terminal, "A card is pressed")
        check(await soon { has("Step 2 of 4") && has("Example of a chat in its terminal") }, "The count and the piece at the right go with it at once")
        check(await soon { has("Open", main) && has("First Steps", main) && !has("Put First Steps away", main) }, "While they are open the card in the main window says Open: \(words(main))")
        var forward = 0
        state.firstSteps.show = { forward += 1 }
        check(press("Open", main) && forward == 1 && state.firstStep == .place, "which brings them forward, where they are")
        state.firstSteps.show = {}
        check(press("Back") && state.firstStep == .model && press("Later") && state.firstStep == nil && state.firstStepsCard == .model, "Back and Later do what they say")
        check(await soon { has("Go On", main) && has("Put First Steps away", main) }, "After Later the card goes on with them: \(words(main))")
        func split(_ view: NSView) -> NSSplitView? { view as? NSSplitView ?? view.subviews.lazy.compactMap(split).first }
        main.setContentSize(LauncherLayout.minimum)
        check(await soon {
            main.contentView?.layoutSubtreeIfNeeded()
            guard let content = main.contentView, let split = split(content) else { return false }
            return split.convert(split.bounds, to: nil).height <= LauncherLayout.minimum.height + 0.5
        }, "In the smallest window the card asks for no more height than there is: \(main.contentView.flatMap(split).map { $0.convert($0.bounds, to: nil) } ?? .zero)")
        check(press("First Steps…", main) && state.firstStep == .model && !state.firstSteps.again, "First Steps… at the foot of a window without a project goes on as the card does")
        state.leaveFirstSteps()
        check(await soon { has("Go On", main) } && press("Put First Steps away", main) && state.firstStepsCard == nil, "Its × puts it away")
        check(await soon { !has("Go On", main) } && press("First Steps…", main) && state.firstStep == .model && state.firstSteps.again, "After that it shows them again")
        check(await soon { has("Close") && !has("Go On", main) } && press("Close") && state.firstStep == nil, "with Close in the place of Later, and no card")
    }

    /// What has room in the window: every step whole, and in the one on how it looks more styles than there are.
    @MainActor private static func firstStepsRoom(_ temp: URL) async throws {
        let screen = CGRect(x: 0, y: 88, width: 1280, height: 682), main = LauncherLayout.first(within: screen)
        check(main == CGSize(width: 1080, height: 680) && LauncherLayout.first(within: CGRect(x: 0, y: 0, width: 1024, height: 560)) == CGSize(width: 1024, height: 560) && LauncherLayout.first(within: nil) == main,
              "The main window opens for the first time at 1080 by 680 points, or as much of that as the screen has")
        let over = LauncherLayout.steps(over: CGRect(x: 100, y: 88, width: 1080, height: 680), within: screen)
        check(over == CGRect(x: 190, y: 98, width: 900, height: 660), "The steps stand in its middle: \(over)")
        let side = CGRect(x: 1440, y: -200, width: 1920, height: 1050), there = LauncherLayout.steps(over: CGRect(x: 3000, y: -200, width: 836, height: 698), within: side)
        check(side.contains(there) && there.size == LauncherLayout.steps && there.maxX == side.maxX, "On its screen, and whole on it: \(there)")
        let low = LauncherLayout.steps(over: CGRect(x: 0, y: 60, width: 1024, height: 520), within: CGRect(x: 0, y: 60, width: 1024, height: 520))
        check(low == CGRect(x: 62, y: 60, width: 900, height: 520), "On a lower screen the height gives way, and the width doesn't: \(low)")

        let mac = StepsMac(temp.appendingPathComponent("first-steps/room")), state = mac.state
        await mac.begin()
        await state.lookForFirstSteps()
        state.setNewChats(.chat)
        let window = FirstStepsWindow.make(state: state, frame: CGRect(origin: .zero, size: LauncherLayout.steps), delegate: nil)
        defer { window.contentViewController = nil; window.close() }
        let done = stepsAsked()
        defer { done() }
        func scrolls() -> [NSScrollView] { func all(_ view: NSView) -> [NSView] { [view] + view.subviews.flatMap(all) }; return window.contentView.map { all($0).compactMap { $0 as? NSScrollView } } ?? [] }
        /// The words' column: what it asks for, and what it has. Under the window's bar it goes on, clipped, by its insets.
        func column() -> (asks: CGFloat, has: CGFloat)? {
            window.contentView?.layoutSubtreeIfNeeded()
            return scrolls().first { $0.convert($0.bounds, to: nil).minX < 10 }.map { ($0.documentView?.frame.height ?? 0, $0.contentView.bounds.height - $0.contentInsets.top - $0.contentInsets.bottom) }
        }
        for step in FirstStep.allCases {
            state.firstSteps.at = step
            check(await soon { stepsSaid(window).contains { $0.words == step.title } && (column()?.asks ?? 0) > 100 }, "The window shows step \(step.rawValue)")
            let now = column() ?? (0, 0)
            check(now.asks <= now.has + 0.5, "Step \(step.rawValue) is whole in the window, without a scroll: \(now)")
            guard step == .look else { continue }
            // Whichever is chosen, nothing under the tiles moves.
            var tall: Set<CGFloat> = []
            for reading in ChatReading.allCases where reading != .own {
                state.setReading(reading)
                tall.insert(NSHostingView(rootView: FirstStyles(state: state).frame(width: LauncherLayout.stepsWords - 48)).fittingSize.height)
            }
            state.setReading(.plain)
            check(tall.count == 1 && (tall.first ?? 0) > 100, "The tiles of the styles are as high with each of them chosen: \(tall)")
        }
        var made = ChatInks.standard
        made.heading = ChatInks.row[3].pair
        let ready = ChatReading.allCases.filter { $0 != .own }
        check(FirstStyles.offered(.plain, own: .standard) == ready && FirstStyles.offered(.own, own: .standard) == ready + [.own] && FirstStyles.offered(.colour, own: .own(made)) == ready + [.own],
              "Every ready style is offered, and Your Own to somebody who has made it: \(FirstStyles.offered(.plain, own: .standard).map(\.name))")
        // The example has the column that a chat has in the app, with the same room at its sides.
        func place(_ words: String) async -> NSRect? {
            for _ in 0 ..< 200 {
                if let node = stepsSaid(window).first(where: { $0.words.hasPrefix(words) })?.node, let frame = node.accessibilityFrame?(), frame.width > 0 { return frame.offsetBy(dx: -window.frame.minX, dy: 0) }
                try? await Task.sleep(for: .milliseconds(25))
            }
            return nil
        }
        state.firstSteps.at = .model
        let left = LauncherLayout.stepsWords + 1 + ChatColumn.margin, right = LauncherLayout.steps.width - ChatColumn.margin
        let first = await place("The total is a cent too high. Find out why and fix it."), says = await place("I’ll look at how the cart adds up.")
        check(first.map { abs($0.maxX - right) < 16 } == true && says.map { abs($0.minX - left) < 3 } == true, "The example's words begin and end where a chat's do: \(first ?? .zero) \(says ?? .zero), from \(left) to \(right)")
        // On a lower screen the words scroll, and the buttons under them stay.
        window.setFrame(low, display: false)
        check(await soon { (column()?.has ?? 0) < 440 && (column()?.asks ?? 0) > (column()?.has ?? 0) } && window.frame.size == low.size, "On a low screen the words scroll: \(column() ?? (0, 0)) \(scrolls().first?.contentInsets.top ?? 0)")
    }

    // MARK: The app delegate

    /// The app as it runs: its windows are made and never shown.
    @MainActor private static func firstStepsDelegate(_ temp: URL) async throws {
        guard let app = NSApp as? TestApp else { fatalError("FAILED: The checks must not use the real application object") }
        let root = temp.appendingPathComponent("first-steps/delegate"), folder = root.appendingPathComponent("coffee-store")
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        let mac = StepsMac(root.appendingPathComponent("settings")), state = mac.state
        // Without the item in the menu bar the app is its window.
        let delegate = AppDelegate(forceWindow: true, state: state)
        var fronted: [NSWindow] = [], questions: [String] = []
        delegate.front = { window, _ in fronted.append(window) }
        delegate.confirm = { questions.append($0); return true }
        delegate.menuBarPlace = { nil }
        delegate.applicationDidFinishLaunching(Notification(name: NSApplication.didFinishLaunchingNotification))
        guard let main = fronted.first, let steps = delegate.steps else { fatalError("FAILED: The app delegate makes both windows") }
        let visible = (main.screen ?? NSScreen.main)?.visibleFrame ?? .zero
        check(fronted.count == 2 && fronted[1] === steps && steps !== main && state.firstStep == .model, "At a first launch the main window comes first, and the steps over it, with the keyboard")
        check(main.frame.size == LauncherLayout.first(within: visible), "The main window is a little larger than them: \(main.frame.size) on \(visible)")
        check(steps.frame == LauncherLayout.steps(over: main.frame, within: visible), "and they stand in its middle: \(steps.frame) over \(main.frame)")
        check(main.contentViewController is NSHostingController<PickerView> && steps.delegate !== delegate && steps.parent == nil && main.attachedSheet == nil, "Behind them is the ordinary window, which nothing blocks")

        // Closed by the red button or ⌘W it is Later.
        func item(_ command: Command) -> NSMenuItem { let item = NSMenuItem(title: "", action: #selector(AppDelegate.run(_:)), keyEquivalent: ""); item.tag = command.rawValue; return item }
        let help = NSMenuItem(title: "", action: #selector(AppDelegate.showFirstSteps(_:)), keyEquivalent: "")
        delegate.keyWindow = { steps }
        state.setNewChats(.chat)
        await mac.answer()
        state.nextFirstStep()
        check(delegate.validateMenuItem(item(.close)) && AppDelegate.aside(key: steps, main: main) === steps && delegate.validateMenuItem(help), "⌘W is their window's while it has the keyboard, and Help › First Steps… can be chosen")
        let quits = app.quits
        // What ⌘W does to a window on the screen (`performClose`), which this one never is.
        steps.close()
        await mac.rest()
        check(state.firstStep == nil && state.firstStepsCard == .place && mac.written?.at == .place && delegate.steps == nil, "Closed they are left, and the card goes on where they were")
        check(app.quits == quits && state.attended && !delegate.applicationShouldTerminateAfterLastWindowClosed(app), "The app doesn't end with them")
        delegate.keyWindow = { main }

        // Go On makes the window again, and Later takes it away.
        state.resumeFirstSteps()
        guard let second = delegate.steps else { fatalError("FAILED: Go On opens their window") }
        check(second !== steps && fronted.last === second && state.firstStep == .place, "Go On opens it again")
        let before = fronted.count
        delegate.showFirstSteps(nil)
        state.resumeFirstSteps()
        state.showFirstStepsAgain()
        check(fronted.count == before + 3 && fronted.suffix(3).allSatisfy { $0 === second } && delegate.steps === second && state.firstStep == .place, "Help › First Steps…, the card's Open and Show Again… only bring it forward then")
        // Back from the Terminal app, by a click on the Dock icon.
        NotificationCenter.default.post(name: NSWindow.didBecomeKeyNotification, object: second)
        _ = delegate.applicationShouldHandleReopen(app, hasVisibleWindows: true)
        check(fronted.suffix(2).first === main && fronted.last === second, "A click on the Dock icon leaves them in front, where they were")
        NotificationCenter.default.post(name: NSWindow.didBecomeKeyNotification, object: main)
        _ = delegate.applicationShouldHandleReopen(app, hasVisibleWindows: true)
        check(fronted.last === main, "and the main window, where that was")
        state.leaveFirstSteps()
        check(delegate.steps == nil && !state.firstSteps.open, "Later closes it")

        // The main window in the Dock. What AppKit does there no check can show, whose windows are never on screen: as seen in macOS 27 it says
        // at once that the window is out, and gives it the front and the keyboard as it arrives, after the steps have had them.
        var docked = true
        func said(_ name: Notification.Name) { NotificationCenter.default.post(name: name, object: main) }
        delegate.inDock = { $0 === main && docked }
        delegate.front = { window, _ in
            fronted.append(window)
            if window === main, docked { docked = false; delegate.windowDidDeminiaturize(Notification(name: NSWindow.didDeminiaturizeNotification, object: main)) }
        }
        delegate.showFirstSteps(nil)
        check(!docked && fronted.suffix(2).first === main && fronted.last === delegate.steps, "Out of the Dock comes the main window first, and the steps over it")
        for (name, arrives) in [("with the keyboard", { said(NSWindow.didBecomeKeyNotification) }), ("over them", { delegate.steps.map { $0.delegate?.windowDidChangeOcclusionState?(Notification(name: NSWindow.didChangeOcclusionStateNotification, object: $0)) } })] as [(String, () -> Void)] {
            fronted.append(main)
            let before = fronted.count
            arrives()
            check(await soon { fronted.count > before } && fronted.last === delegate.steps, "Once it arrives \(name) they take the front and the keyboard again")
        }
        state.leaveFirstSteps()
        // Again, and closed before it arrives.
        docked = true
        delegate.showFirstSteps(nil)
        state.leaveFirstSteps()
        let out = fronted.count
        said(NSWindow.didBecomeKeyNotification)
        await mac.rest()
        check(fronted.count == out, "Closed meanwhile they don't come back")
        state.resumeFirstSteps()
        said(NSWindow.didBecomeKeyNotification)
        await mac.rest()
        check(fronted.count == out + 1 && fronted.last === delegate.steps, "Without the Dock the main window has the keyboard when it is wanted: they stay behind it")
        delegate.front = { window, _ in fronted.append(window) }
        // Into full screen and out of it.
        guard let along = delegate.steps else { fatalError("FAILED: The steps are open") }
        let small = main.frame
        delegate.windowWillEnterFullScreen(Notification(name: NSWindow.willEnterFullScreenNotification, object: main))
        main.setFrame(visible, display: false)
        delegate.windowDidEnterFullScreen(Notification(name: NSWindow.didEnterFullScreenNotification, object: main))
        check(fronted.last === along && along.frame == LauncherLayout.steps(over: visible, within: visible) && along.collectionBehavior.isSuperset(of: [.moveToActiveSpace, .fullScreenAuxiliary]), "They come along into the main window's full screen, and stand in its middle: \(along.frame)")
        main.setFrame(small, display: false)
        delegate.windowDidExitFullScreen(Notification(name: NSWindow.didExitFullScreenNotification, object: main))
        check(fronted.last === along && along.frame == LauncherLayout.steps(over: main.frame, within: visible), "and out of it again: \(along.frame) over \(main.frame)")
        state.leaveFirstSteps()

        // Beside a chat that runs, which stays on show.
        state.choose(folder.path)
        await mac.answer()
        let chat = OpenChat.still(folder: folder.path, model: "Gemma-4-12B-oQ8e", phase: .running, title: "Roast labels", activity: .working)
        state.terminals.add(chat)
        state.show(chat)
        delegate.showFirstSteps(nil)
        check(delegate.steps != nil && fronted.last === delegate.steps && state.terminals.shownID == chat.id && state.path == folder.path, "Opened beside a chat they leave it on show")
        let other = OpenChat.still(folder: folder.path, model: "Gemma-4-12B-oQ8e", phase: .running, title: "Stock count")
        state.terminals.add(other)
        state.show(other)
        check(delegate.steps != nil && state.firstStep == .place, "A chat that is opened meanwhile doesn't close them")
        // A sheet over them has the keyboard: nothing acts behind it.
        let sheet = Attached(contentRect: NSRect(x: 0, y: 0, width: 200, height: 100), styleMask: [.titled], backing: .buffered, defer: true)
        sheet.isReleasedWhenClosed = false
        sheet.owner = delegate.steps
        delegate.keyWindow = { sheet }
        delegate.run(item(.looseChat))
        check(!delegate.validateMenuItem(item(.close)) && !delegate.validateMenuItem(item(.looseChat)) && state.terminals.shownID == other.id, "While a question over them has the keyboard the menus do nothing in the window behind")
        // A question over their list of all models hangs on that, and the list on them.
        let question = Attached(contentRect: NSRect(x: 0, y: 0, width: 200, height: 100), styleMask: [.titled], backing: .buffered, defer: true)
        question.isReleasedWhenClosed = false
        question.owner = sheet
        delegate.keyWindow = { question }
        delegate.run(item(.close))
        check(!delegate.validateMenuItem(item(.close)) && !delegate.validateMenuItem(item(.newChat)) && state.closeRequest == nil && state.terminals.shownID == other.id, "nor while one over their list of models has it")
        (sheet.owner, question.owner) = (nil, nil)
        // Escape is the question's over the window that has the keyboard.
        for asker in [Asker.steps, .main, .settings] {
            state.outsideRequest = OutsideRequest(what: .goesOn(""), host: "studio.lan", asker: asker)
            sheet.owner = delegate.steps
            let there = [sheet, delegate.steps].allSatisfy(delegate.asksHere), here = delegate.asksHere(main)
            check(there == (asker != .main) && here == (asker != .steps), "Escape in the steps and in the main window, for a question of \(asker): \(there) \(here)")
            sheet.owner = nil
        }
        state.outsideRequest = nil
        // With the keyboard in the steps the menus open things, and leave the chat behind them alone.
        delegate.keyWindow = { delegate.steps }
        let moves = item(.chatView), on = Command.allCases.filter { delegate.validateMenuItem(item($0)) }
        check(Set(on).isSubset(of: AppDelegate.besideSteps.union([.chatView])) && [.newChat, .looseChat, .openFolder, .settings, .goTo, .close, .nextChat].allSatisfy(on.contains), "With the keyboard in the steps what changes the chat behind them is off: \(on)")
        check(BrowserMenu.window() == nil, "and so is what is beside that chat")
        for command in [Command.continueChat, .keepAwake, .sidebar, .load] { delegate.run(item(command)) }
        check(!other.keepsAwake && state.columns == .all && state.terminals.shownID == other.id && state.terminals.chats.count == 2, "Chosen all the same, as by a key, it does nothing")
        let ahead = fronted.count
        check(state.newChats == .chat && delegate.validateMenuItem(moves) && moves.title == "Show in Terminal", "⌘J is the second step's: \(moves.title)")
        delegate.run(moves)
        check(state.newChats == .terminal && state.moveRequest == nil && !other.movesLater && fronted.count == ahead, "It chooses the other one there, and no chat moves")
        delegate.run(moves)
        await mac.rest()
        check(state.newChats == .chat && state.firstStep == .place, "and back")
        state.nextFirstStep()
        check(!delegate.validateMenuItem(moves), "On another step it does nothing")
        delegate.run(moves)
        check(state.newChats == .chat && state.moveRequest == nil, "to the chat either")
        state.previousFirstStep()
        delegate.run(item(.nextChat))
        check(fronted.last === main && state.terminals.shownID == chat.id && state.firstStep == .place, "What shows another chat brings the main window forward")
        state.show(other)
        delegate.keyWindow = { main }
        check(delegate.validateMenuItem(item(.keepAwake)) && BrowserMenu.window() != nil, "With the keyboard in the main window its menus are what they always are")
        // A panel of theirs, whose search field has the keyboard.
        let panel = Hung(contentRect: NSRect(x: 0, y: 0, width: 200, height: 100), styleMask: .borderless, backing: .buffered, defer: true), close = item(.close)
        panel.isReleasedWhenClosed = false
        panel.owner = delegate.steps
        delegate.keyWindow = { panel }
        state.firstSteps.panels.open = .model
        check(delegate.validateMenuItem(close) && close.title == Command.close.title, "In a panel of theirs ⌘W is the panel's: \(close.title)")
        delegate.run(close)
        check(state.firstSteps.panels.open == nil && delegate.steps != nil && state.firstStep == .place && state.closeRequest == nil && state.terminals.shownID == other.id, "It closes the panel, and nothing in the main window")
        delegate.keyWindow = { main }

        // The last step leads into the main window.
        while state.firstStep != .begin { state.nextFirstStep() }
        state.firstSteps.begins = .folder
        state.firstSteps.ask = { $0.choose(folder.path) }
        state.folderFromFirstSteps()
        await mac.rest()
        check(delegate.steps == nil && fronted.last === main && state.terminals.shownID == nil && state.path == folder.path && state.firstStepsCard == nil, "Open Folder… closes them and shows the folder in the main window, in front, also one that was on show")
        delegate.showFirstSteps(nil)
        check(state.firstSteps.again && delegate.steps != nil, "Through once, Help › First Steps… shows them again")
        state.show(chat)
        while state.firstStep != .begin { state.nextFirstStep() }
        state.chatFromFirstSteps()
        await mac.rest()
        check(delegate.steps == nil && fronted.last === main && LooseChats.is(state.path) && state.terminals.shownID == nil, "Start Chatting closes them and shows the page to write on")

        // Quit asks what it asks today, and the main window takes them along.
        delegate.showFirstSteps(nil)
        questions = []
        _ = delegate.applicationShouldTerminate(app)
        check(questions == ["Quit and end 2 running chats?"], "Quit with their window open asks about the chats, as ever: \(questions)")
        state.terminals.endAll()
    }

    /// With the item in the menu bar the app outlives its window, and without it, it ends with the main window alone.
    @MainActor private static func firstStepsLingers(_ temp: URL) async throws {
        guard let app = NSApp as? TestApp else { return }
        for lingers in [true, false] {
            let mac = StepsMac(temp.appendingPathComponent("first-steps/lingers-\(lingers)")), state = mac.state
            let delegate = AppDelegate(forceWindow: true, state: state)
            var fronted: [NSWindow] = []
            delegate.front = { window, _ in fronted.append(window) }
            delegate.menuBarPlace = { nil }
            delegate.applicationDidFinishLaunching(Notification(name: NSApplication.didFinishLaunchingNotification))
            guard let main = fronted.first, let item = delegate.menuBar else { fatalError("FAILED: The app delegate makes a window") }
            state.setMenuBar(lingers)
            await mac.answer()
            let quits = app.quits
            delegate.steps?.close()
            await mac.rest()
            check(state.firstStep == nil && app.quits == quits && state.attended, "Closing the steps never ends the app · \(lingers)")
            state.resumeFirstSteps()
            check(delegate.steps != nil, "They are open again · \(lingers)")
            guard lingers else {
                delegate.windowWillClose(Notification(name: NSWindow.willCloseNotification, object: main))
                check(delegate.steps == nil && state.firstStep == nil && state.firstStepsCard == .model, "Closing the main window takes them along")
                check(await soon { app.quits == quits + 1 }, "and ends the app, as it does today")
                continue
            }
            state.steps.browse()
            state.firstSteps.panels.open = .harness
            item.actions.newChat()
            await mac.rest()
            check(state.firstSteps.browser == nil && state.firstSteps.panels.open == nil, "The list of models and a panel go with their window")
            check(delegate.steps == nil && state.firstStepsCard == .model && fronted.last === main && LooseChats.is(state.path), "New Chat in the menu bar's item is Later, and the main window shows the page to write on")
            state.resumeFirstSteps()
            delegate.windowWillClose(Notification(name: NSWindow.willCloseNotification, object: main))
            await mac.rest()
            check(delegate.steps == nil && state.firstStepsCard == .model && app.quits == quits && !state.attended, "Closing the main window takes them along, and the app waits in the menu bar")
            delegate.showFirstSteps(nil)
            check(state.attended && fronted.suffix(2).first === main && fronted.last === delegate.steps && state.firstStep == .model, "Help › First Steps… brings both back")
            state.leaveFirstSteps()
        }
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
            let left = one.name.hasPrefix("left")
            try render(left ? AnyView(PickerView(state: one.state).environment(\.appearsActive, true)) : AnyView(FirstStepsView(state: one.state).environment(\.appearsActive, true)), (left ? "Welcome-Steps-" : "Steps-") + one.name + "-" + suffix, one.size)
        }
    }
    /// Every step in every state, dark and light, in the window as it always is and as low as on a small screen.
    @MainActor static func firstStepsPictures(_ base: URL) async throws -> [(name: String, size: CGSize, state: PickerState, set: @MainActor (PickerState) -> Void)] {
        let whole = LauncherLayout.steps, low = CGSize(width: whole.width, height: 520), least = LauncherLayout.minimum
        var all: [(name: String, size: CGSize, state: PickerState, set: @MainActor (PickerState) -> Void)] = []
        func at(_ step: FirstStep, _ more: @escaping @MainActor (PickerState) -> Void = { _ in }) -> @MainActor (PickerState) -> Void {
            { state in (state.firstSteps.at, state.firstSteps.open) = (step, true); state.setNewChats(.chat); more(state) }
        }
        func mac(_ name: String, here: [String]? = ["claude", "codex", "pi"], omlx: @escaping @Sendable (String) -> Catalog = { Tests.stepCatalog(tool: $0) }, ollama: @escaping @Sendable (String) -> Catalog = { _ in Catalog(state: .offline) }) -> StepsMac {
            StepsMac(base.appendingPathComponent(name), here: here, omlx: omlx, ollama: ollama)
        }
        let usual = mac("usual")
        await usual.begin()
        await usual.state.lookForFirstSteps()
        for (size, word) in [(whole, ""), (low, "-low")] {
            for step in FirstStep.allCases { all.append(("\(step.rawValue)\(word)", size, usual.state, at(step))) }
        }
        all.append(("2-terminal", whole, usual.state, at(.place) { $0.setNewChats(.terminal) }))
        all.append(("3-colour", whole, usual.state, at(.look) { $0.setReading(.colour); $0.firstSteps.acts = .reads }))
        all.append(("4-blocked", whole, usual.state, at(.network) { $0.setReading(.plain); $0.network.policy.blockNewChats = true }))
        all.append(("5-folder", whole, usual.state, at(.begin) { $0.network.policy.blockNewChats = false; $0.firstSteps.begins = .folder }))
        all.append(("1-asks", whole, usual.state, at(.model) { $0.firstSteps.begins = .chat; $0.setAsterMoves(false) }))
        all.append(("2-terminal-asks", whole, usual.state, at(.place) { $0.setNewChats(.terminal) }))
        all.append(("left-least", least, usual.state, at(.look) { $0.firstSteps.open = false }))
        all.append(("left", LauncherLayout.standard, usual.state, at(.look) { $0.firstSteps.open = false }))
        all.append(("left-open", LauncherLayout.first, usual.state, at(.look)))

        let none = mac("none", here: nil, omlx: { _ in Catalog(state: .offline) })
        none.there.set(false)
        await none.begin()
        none.here.set([])
        await none.state.lookForFirstSteps()
        for step in [FirstStep.model, .begin] { all.append(("\(step.rawValue)-none", whole, none.state, at(step))) }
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
        all.append(("1-sixty", whole, long.state, at(.model)))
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

/// A window that hangs on another one as a panel does, and one with a sheet on it: the checks show neither.
private final class Hung: NSWindow {
    var owner: NSWindow?
    override var parent: NSWindow? { get { owner } set {} }
}
private final class Sheeted: NSWindow {
    var over: Sheeted?, says: (String) -> Void = { _ in }
    override var attachedSheet: NSWindow? { over }
    override func endSheet(_ window: NSWindow) { says(window.title + " ends"); over = nil }
    override func close() { says(title + " closes") }
}

@MainActor @objc private protocol StepsAccessibility {
    @objc optional func accessibilityChildren() -> [Any]?
    @objc optional func accessibilityLabel() -> String?
    @objc optional func accessibilityValue() -> Any?
    @objc optional func accessibilityPerformPress() -> Bool
    @objc optional func accessibilityFrame() -> NSRect
}
