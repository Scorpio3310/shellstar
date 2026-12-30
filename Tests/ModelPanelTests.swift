import AppKit
import SwiftUI

/// The model's and the effort's buttons and their panels: how a model is, what is in memory on which engine, Load and Unload on an
/// engine that isn't the window's, and which efforts are certain before a harness has run with a model.
/// SHELLSTAR_TEST_ONLY=modelpanel runs these alone, and they are part of chatcommands. SHELLSTAR_RENDER_ONLY=modelpanel draws the
/// buttons and the panels in their states, into build.
extension Tests {
    @MainActor static func modelPanel(_ root: URL) async throws {
        try await modelFollowed(root)
        effortKnown()
        effortNotes()
        try await effortPanel(root)
        try await modelParts(root)
        try await modelWords(root)
        try await modelMemory(root)
        try await modelAsks(root)
        try await modelSearch(root)
    }

    /// The panel in a window: its search field has the keyboard at once, and what is typed there finds.
    @MainActor private static func modelSearch(_ root: URL) async throws {
        let folder = root.appendingPathComponent("search/coffee-store", isDirectory: true)
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        let list = panelList([panelModel("one-30B", 20, loaded: true), panelModel("two-9B", 5), panelModel("two-30B", 20)])
        var services = inert
        services.activity = { _ in 1 }
        let state = PickerState(store: Store(root.appendingPathComponent("search-config")), handoff: { _ in }, chats: { _ in [] }, fetch: { engine, _ in engine.kind == .omlx ? list : Catalog(state: .offline, engine: engine.name) }, services: services,
                                engines: { kind, _ in FakeEngine(kind: kind, answer: { _ in list }) })
        state.projects = [Project(path: folder.path)]
        state.path = folder.path
        state.catalog = list
        state.pickModel("one-30B")
        await state.settled()
        let panels = state.drafts.panels
        panels.open = .model
        let window = LauncherWindow.make(root: ModelPanel(state: state, chat: nil, conversation: nil, panels: panels), size: CGSize(width: ModelPanel.width, height: 500), minimum: CGSize(width: ModelPanel.width, height: 100))
        defer { window.contentViewController = nil; window.close() }
        func field() -> NSTextView? { window.contentView?.layoutSubtreeIfNeeded(); return (window.firstResponder as? NSTextView).flatMap { $0.isEditable ? $0 : nil } }
        check(await panelSoon { field() != nil }, "The search field has the keyboard at once: \(String(describing: window.firstResponder))")
        field()?.insertText("two", replacementRange: NSRange(location: NSNotFound, length: 0))
        check(await panelSoon { panels.find == "two" }, "What is typed goes there: \(panels.find)")
        check(state.runsKey(125) && panels.spot == .init(area: .model, id: "omlx two-9B") && state.runsKey(125) && panels.spot == .init(area: .model, id: "omlx two-30B"), "and the arrows go through what it found: \(String(describing: panels.spot))")
        panels.find = "two-3"
        check(panels.spot == nil && state.runsKey(36), "Another letter begins at the top again")
        await state.settled()
        check(state.modelID == "two-30B" && panels.open == nil && panels.find.isEmpty, "and Return takes the only one: \(state.modelID)")
        // The question before an unload stands over the window: the panel makes way for it.
        panels.open = .model
        check(await panelSoon { field() != nil }, "The panel is there again")
        state.toggleLoaded("one-30B")
        check(await panelSoon { panels.open == nil } && state.unloadRequest != nil, "The panel closes when it is asked whether a reply may stop")
        state.cancelUnload()
        check(state.modelID == "two-30B", "Nothing was chosen by that")
        // A word that an input method still composes: its Return and its arrows are the input method's, and choose no model.
        panels.open = .model
        _ = await panelSoon { field() != nil }
        field()?.setMarkedText("か", selectedRange: NSRange(location: 1, length: 0), replacementRange: NSRange(location: NSNotFound, length: 0))
        let composes = field()?.hasMarkedText() == true, taken = [36, 53, 125].contains { state.runsKey($0, in: window) }
        field()?.unmarkText()
        check(composes && !taken && panels.open == .model && state.runsKey(53, in: window) && panels.open == nil, "While an input method composes, the panel takes no key: \(composes) \(taken)")
        // A popover's window has no keyboard by itself: what is typed went to the composer under it.
        let hung = AskedForKeys(contentRect: CGRect(x: 0, y: 0, width: ModelPanel.width, height: 500), styleMask: .borderless, backing: .buffered, defer: true)
        hung.isReleasedWhenClosed = false
        hung.contentView = NSHostingView(rootView: ModelPanel(state: state, chat: nil, conversation: nil, panels: panels))
        check(await panelSoon { hung.asked > 0 }, "The panel's window asks for the keyboard: \(hung.asked)")
        hung.contentView = nil
    }

    private static func panelSoon(_ limit: Duration = .seconds(10), _ done: () -> Bool) async -> Bool {
        let clock = ContinuousClock(), end = clock.now + limit
        while !done() {
            if clock.now >= end { return false }
            try? await Task.sleep(for: .milliseconds(5))
        }
        return true
    }
    private nonisolated static let oneGigabyte = 1_073_741_824
    private nonisolated static func panelModel(_ id: String, _ gigabytes: Int, _ window: Int = 512, loaded: Bool = false, loading: Bool = false, blocked: String? = nil, cloud: Bool = false, served: Bool = false,
                                   can traits: ModelTraits = ModelTraits(vision: true, thinking: true)) -> Model {
        var model = Model(id: id, alias: "", loaded: loaded, loading: loading, favorite: false, limit: window * 1024, reason: blocked ?? "", blocked: blocked != nil, estimated: false,
                          size: cloud || served ? nil : gigabytes * oneGigabyte, served: served, remote: cloud ? "ollama.com" : nil)
        model.traits = traits
        return model
    }
    private nonisolated static func panelList(_ models: [Model], ceiling: Int? = 75, engine: EngineKind = .omlx, rate: Double? = 1.5) -> Catalog {
        var list = Catalog(state: .ready, models: models, engine: engine.name)
        (list.ceiling, list.loadRate) = (ceiling.map { $0 * oneGigabyte }, rate)
        list.used = models.filter(\.loaded).compactMap(\.memory).reduce(0, +)
        return list
    }

    // MARK: The effort

    /// Which levels are certain before a harness has run with a model, by what each of them goes by.
    @MainActor private static func effortKnown() {
        let all = ["low", "medium", "high", "xhigh", "max"]
        let owns = ChatEffort.Owns()
        check(owns.levels("claude", "one-30B") == nil && !owns.lacks("claude", "one-30B"), "Before Claude Code has run nothing is known")
        // A page that stands open while a chat elsewhere hears the levels draws its button again.
        let heard = Shared(false), seen = ChatEffort.Owns()
        withObservationTracking { _ = seen.levels("claude", "two-9B") } onChange: { heard.set(true) }
        seen.keep(levels: all, "claude", "one-30B")
        check(heard.get() && seen.levels("claude", "two-9B") == all, "What one chat hears of the levels is told to every page that asked")
        owns.keep(levels: all, "claude", "one-30B")
        owns.keep("high", "claude", "one-30B")
        owns.keepSplits("claude", "one-30B")
        check(owns.levels("claude", "other-9B") == all && owns.own("claude", "other-9B") == "high" && owns.splits("claude", "other-9B"), "What Claude Code says of one model that it doesn't know holds for every other")
        check(owns.levels("claude", "claude-opus-5-6") == nil && owns.levels("claude", "default") == nil && owns.own("claude", "opus") == nil && !owns.splits("claude", "claude-sonnet-5"), "but not for its own, which have levels of their own")
        owns.keep(levels: ["low", "high"], "claude", "claude-haiku-5")
        check(owns.levels("claude", "other-9B") == all && owns.levels("claude", "claude-haiku-5") == ["low", "high"], "nor the other way round")
        owns.keep(levels: ["low", "high", "max"], "claude", "other-9B")
        check(owns.levels("claude", "one-30B") == ["low", "high", "max"], "The last it said holds for all of them, as after an update: never a level that it would refuse")
        owns.keep(levels: [], "claude", "odd-3B")
        check(owns.lacks("claude", "odd-3B") && owns.levels("claude", "odd-3B") == nil && owns.levels("claude", "one-30B") != nil, "A model that it ran with and had none for has none, and the others keep theirs")

        check(!owns.splits("claude", "") && owns.levels("claude", "") == nil && owns.own("claude", "") != "low", "With no model chosen there is nothing to choose for it")

        check(owns.levels("codex", "any") == CodexAppServerEngine.levels && owns.levels("codex", "") != nil, "Codex is asked for the same three with any model, and nothing needs to have run")
        for harness in ["vibe", "hermes"] {
            owns.keep(levels: ["off", "low"], harness, "one-30B")
            check(owns.levels(harness, "other-9B") == ["off", "low"], "\(harness) has one list for all models")
        }
        // Pi goes by whether the model thinks, as the app's recipe registers it.
        check(owns.levels("pi", "one-30B", thinks: true) == nil && owns.lacks("pi", "plain-7B", thinks: false), "Pi has none for a model that doesn't think, and says nothing yet of one that does")
        owns.keep(levels: ["off", "minimal", "low", "medium", "high"], "pi", "one-30B", thinks: true)
        owns.keep("medium", "pi", "one-30B")
        check(owns.levels("pi", "other-9B", thinks: true)?.count == 5 && owns.levels("pi", "plain-7B", thinks: false) == nil && owns.levels("pi", "unknown") == nil, "What it says of one that thinks holds for the others that do, and for none of which that isn't known")
        check(owns.own("pi", "other-9B") == nil, "Its own level it keeps for each model")
        // These go by the model's name.
        for harness in ["opencode", "omp", "goose", "openclaw"] {
            owns.keep(levels: ["low", "high"], harness, "one-30B")
            check(owns.levels(harness, "one-30B") == ["low", "high"] && owns.levels(harness, "other-9B") == nil && owns.levels(harness, "other-9B", thinks: true) == nil, "\(harness)'s levels are offered for the model it ran with alone")
        }

        // What an earlier version of the app kept: only by the model.
        let defaults = LooseDefaults(suiteName: nil)!
        defaults.set(["claude one-30B": all, "claude two-30B": all, "claude claude-haiku-5": ["low"], "pi one-30B": ["off", "high"]], forKey: ChatEffort.Owns.levelsKey)
        defaults.set(["claude one-30B": "high", "claude two-30B": "low"], forKey: ChatEffort.Owns.key)
        let old = ChatEffort.Owns()
        old.defaults = defaults
        check(old.levels("claude", "new-9B") == all && old.own("claude", "new-9B") == nil && old.levels("pi", "new-9B", thinks: true) == ["off", "high"], "What was kept before holds where all of it says the same: \(old.own("claude", "new-9B") ?? "-")")
        old.keep(levels: [], "opencode", "new-9B")
        old.keep(levels: all, "claude", "new-9B")
        let next = ChatEffort.Owns()
        next.defaults = defaults
        check(next.lacks("opencode", "new-9B") && next.levels("claude", "still-newer") == all, "And it is kept over a quit")
    }

    /// What stands at the end of a level's row, and what the button says.
    @MainActor private static func effortNotes() {
        func notes(_ levels: [String], own: String?, now: String? = nil, thinks: Bool = true) -> [String] {
            ChatEffort.notes(ChatEffort.choices(levels, chosen: now, standing: .init(now: now ?? own, own: own, returns: true)), thinks: thinks)
        }
        check(notes(["low", "medium", "high", "xhigh", "max"], own: "high") == ["quickest", "", "usual", "", "slowest"], "The usual one, and the two ends")
        check(notes(["off", "low", "medium", "high", "max"], own: "off") == ["usual", "", "", "", "slowest"], "The usual one at an end is the usual one")
        check(notes(["low", "medium", "high"], own: nil) == ["usual", "quickest", "", "slowest"], "The harness's own that it doesn't name is the usual one, and no end")
        check(notes(["low", "medium", "high"], own: "medium", thinks: false) == ["", "usual", ""], "A model that doesn't think is no quicker at any")
        check(notes(["off", "auto", "high"], own: "off") == ["usual", "", ""] && notes(["low", "high"], own: "low") == ["usual", ""] && notes(["high", "medium", "low"], own: "medium") == ["", "usual", ""],
              "Words that are no steps of one scale, two alone, or steps in another order have no ends")
        let hermes = ChatEffort.choices(["none", "minimal", "ultra"], chosen: nil, standing: .init(now: "default", own: "default"))
        check(hermes.map(\.title) == ["Default", "None", "Minimal", "Ultra"] && ChatEffort.notes(hermes, thinks: true) == ["usual", "quickest", "", "slowest"], "A harness's own that it lists no more stands first: \(hermes.map(\.title))")
    }

    /// The button is always there, grey with the reason where there is nothing to choose, and its panel has the arrows.
    @MainActor private static func effortPanel(_ root: URL) async throws {
        let folder = root.appendingPathComponent("effort/coffee-store", isDirectory: true)
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        let one = panelModel("one-30B", 20, loaded: true), plain = panelModel("plain-7B", 4, can: ModelTraits(thinking: false)), list = panelList([one, plain])
        var services = inert
        services.present = { _ in true }
        services.harnesses = { _, _ in Harness.known.map { var each = $0; each.installed = true; return each } }
        services.version = { _, _ in "2.1.283" }
        services.newest = { _ in nil }
        let state = PickerState(store: Store(root.appendingPathComponent("effort-config")), handoff: { _ in }, chats: { _ in [] }, fetch: { _, _ in list }, services: services,
                                engines: { kind, _ in FakeEngine(kind: kind, answer: { _ in list }) })
        state.projects = [Project(path: folder.path)]
        state.path = folder.path
        state.catalog = list
        let chat = OpenChat.still(folder: folder.path, model: "one-30B", tool: "claude", phase: .running), panels = state.drafts.panels
        func talk(_ harness: String, _ model: String = "one-30B", _ owns: ChatEffort.Owns = ChatEffort.Owns()) -> ChatSessionController {
            let talk = ChatSessionController(harness: harness, folder: folder.path, model: model, owns: owns) { _ in FakeChatEngine(harness: harness) }
            talk.thinks = { ModelProfile.of($0, in: list).reasons }
            return talk
        }
        func choices(_ conversation: ChatSessionController) -> EffortChoices { EffortChoices(state, conversation, chat: chat) }
        for (harness, model, words) in [("copilot", "one-30B", "Copilot CLI has no effort levels"), ("qwen", "one-30B", "Qwen Code has no effort levels"), ("pi", "plain-7B", "This model has no effort levels"),
                                        ("goose", "one-30B", "Known once Goose has run with this model"), ("claude", "one-30B", "Known after a first chat with Claude Code")] {
            let choice = choices(talk(harness, model))
            check(choice.none == words && choice.rows.isEmpty && choice.said() == "Effort" && choice.help(chooses: true) == words, "\(harness) with \(model): \(choice.none ?? "nothing") for \(words)")
        }
        let kept = ChatEffort.Owns()
        kept.keep(levels: ["low", "high"], "claude", "one-30B")
        kept.keepSplits("claude", "one-30B")
        check(choices(talk("claude", "", kept)).none == "Choose a model first", "Without a model the button is grey as well: \(choices(talk("claude", "", kept)))")
        let codex = choices(talk("codex"))
        check(codex.none == nil && codex.rows.map(\.title) == ["Default", "Low", "Medium", "High"] && codex.said() == "Default Effort" && codex.help(chooses: true) == "Thinks at the effort Default, as usual, for the chat that begins here",
              "Codex's are there before its first chat: \(codex.rows.map(\.title)) \(codex.help(chooses: true))")

        // A program that ends its turn without any has none, and the page says that afterwards, not that it isn't known.
        let owns = ChatEffort.Owns(), engine = FakeChatEngine(harness: "goose"), goose = ChatSessionController(harness: "goose", folder: folder.path, model: "one-30B", owns: owns) { _ in engine }
        goose.begin()
        _ = await panelSoon { goose.running }
        try await goose.send("Hello")
        _ = await panelSoon { goose.busy }
        await engine.say(.turnEnded(.endTurn, usage: nil))
        check(await panelSoon { owns.lacks("goose", "one-30B") } && choices(talk("goose", "one-30B", owns)).none == "This model has no effort levels", "After a chat that had none that is known")
        await goose.end()

        // While the program starts the button stays as it was, and can't be pressed.
        let heard = ChatEffort.Owns()
        heard.keep(levels: ["low", "medium", "high"], "claude", "one-30B")
        heard.keep("high", "claude", "one-30B")
        let slow = ChatSessionController(harness: "claude", folder: folder.path, model: "one-30B", owns: heard) { _ in FakeChatEngine(efforts: ["low", "medium", "high"], offeredAtStart: true) }
        let before = choices(slow).said()
        slow.begin()
        let during = choices(slow)
        check(before == "High" && during.said() == "High" && during.waits == "Claude Code is starting" && during.help(chooses: false) == "Claude Code is starting", "As the program starts the level stays on the button: \(during.said()) \(during.waits ?? "-")")
        _ = await panelSoon { slow.running }
        check(await panelSoon { choices(slow).waits == nil } && choices(slow).rows.count >= 3, "and once it runs another can be chosen")
        await slow.end()

        // An older Claude Code has no Ultracode: the switch says what it takes, and can't be turned on.
        let known = talk("claude", "one-30B", heard)
        check(choices(known).needs == nil && choices(known).ultracode == nil, "Where the version isn't known nothing is said of Ultracode")
        await state.survey()
        await state.checkVersion(of: state.harness("claude"), fresh: true)
        check(choices(known).needs == "Needs Claude Code 2.1.284 or later" && choices(known).ultracode == nil && choices(talk("codex", "one-30B")).needs == nil, "One from before it says what it takes, and no other harness: \(state.installedVersions) \(choices(known).needs ?? "nothing")")
        heard.keepSplits("claude", "one-30B")
        check(choices(known).ultracode == false && choices(known).needs == nil && choices(known).splits == "Splits big tasks among agents. Slow on this Mac", "Once it was heard, the switch is there")

        // The keys: through the levels to Ultracode, and Return chooses and closes.
        state.settleDraft()
        guard let draft = state.draft?.conversation else { return check(false, "The page has its chat") }
        check(draft.thinks("one-30B") == true && draft.thinks("plain-7B") == false && draft.thinks("gone") == nil, "A chat's conversation knows of the models whether they think")
        panels.open = .effort
        let first = EffortChoices(state, known, chat: chat)
        check(first.moved(nil, down: 1) == .init(area: .effort, id: "high") && first.moved(.init(area: .effort, id: "high"), down: 1) == .init(area: .ultracode) && first.moved(.init(area: .ultracode), down: 1) == .init(area: .ultracode)
              && first.moved(.init(area: .effort, id: "low"), down: -1) == .init(area: .effort, id: "low"), "The arrows begin at the level that is on, and end at Ultracode")
        check(state.openPanels === panels && state.runsKey(125) && !state.runsKey(0) && state.runsKey(53) && panels.open == nil, "The panel has the arrows and Escape, and no letter")
        panels.open = .effort
        state.choose(effort: first.rows[0], known, panels)
        check(await panelSoon { known.effort == "low" } && panels.open == nil && choices(known).said() == "Low", "A level chooses and closes it, as a menu does")
        state.choose(ultracode: true, known)
        check(await panelSoon { known.ultracode == true } && choices(known).said() == "Low · Ultracode" && choices(known).said(least: true) == "Low", "Both stand on the button")

        // Its key and its place in the menu, as the harness and the model have them. Codex says its levels before it runs.
        let none = state.can(.changeEffort)
        state.pickHarness("codex")
        await state.settled()
        state.settleDraft()
        let some = state.can(.changeEffort)
        state.perform(.changeEffort)
        check(!none && some && panels.open == .effort && Command.changeEffort.shortcut?.key == "e", "The effort has a key, where there is a level to choose: \(none) \(some) \(String(describing: panels.open))")
    }

    // MARK: The model's panel

    @MainActor private static func modelParts(_ root: URL) async throws {
        let folder = root.appendingPathComponent("parts/coffee-store", isDirectory: true)
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        let big = panelModel("big-95B", 53, loaded: true), next = panelModel("next-35B", 29), small = panelModel("small-4B", 3, 32, blocked: "Requires 48K"), huge = panelModel("huge-400B", 210), fits = panelModel("fits-27B", 15)
        let there = [panelModel("near-24B", 14, 128, loaded: true, can: ModelTraits(tools: true)), panelModel("also-20B", 13, 128)]
        let silent = Shared<Catalog.State?>(nil), fakes: [EngineKind: FakeEngine] = [
            .omlx: FakeEngine(kind: .omlx, capabilities: [.details, .loadUnload, .memory, .start], answer: { _ in Catalog(state: .ready) }),
            .ollama: FakeEngine(kind: .ollama, capabilities: [.details, .loadUnload, .memory, .start], answer: { _ in silent.get().map { Catalog(state: $0) } ?? panelList(there, ceiling: nil, engine: .ollama) }),
            .endpoint: FakeEngine(kind: .endpoint, capabilities: [], answer: { _ in Catalog(state: .offline) })]
        let present = Shared(true)
        var services = inert
        services.present = { _ in present.get() }
        services.harnesses = { _, _ in Harness.known }
        let state = PickerState(store: Store(root.appendingPathComponent("parts-config")), handoff: { _ in }, chats: { _ in [] }, fetch: { await $0.catalog(for: $1) }, services: services, engines: { kind, _ in fakes[kind] ?? FakeEngine(kind: kind, answer: { _ in Catalog(state: .offline, engine: kind.name) }) })
        state.projects = [Project(path: folder.path)]
        state.path = folder.path
        state.catalog = panelList([big, next, small, huge, fits])
        state.pickModel("big-95B")
        await state.settled()
        func panel(_ find: String = "", last: [EngineKind: String] = [:]) -> ModelChoices { ModelChoices(state, conversation: nil, find: find, last: last) }
        func row(_ id: String, _ choices: ModelChoices? = nil) -> ModelChoices.Row? { (choices ?? panel()).rows.first { $0.model == id } }

        let alone = panel()
        check(alone.held?.said == "53 of 75 GB" && alone.held?.bar == true && alone.held?.rows.map(\.model) == ["big-95B"] && alone.held?.parts.map { ($0 * 75).rounded() } == [53], "What is in memory stands first, against oMLX's own limit: \(String(describing: alone.held))")
        check(alone.held?.rows[0].line == "oMLX · 512K · sees pictures, thinks" && alone.held?.rows[0].size == "53 GB" && alone.held?.rows[0].memory == .init(unloads: true, off: false, help: "Free the memory this model uses"), "with its engine, its size and Unload: \(alone.held!.rows[0])")
        check(alone.part(.omlx)?.rows.map(\.model) == ["next-35B", "small-4B", "huge-400B", "fits-27B"] && alone.part(.omlx)?.state == "" && alone.part(.omlx)?.act == nil, "The others stand under their engine")
        check(row("small-4B")?.refusal == "Claude Code needs 48K, small-4B has 32K" && row("small-4B")?.line == row("small-4B")?.refusal && row("small-4B")?.memory == nil, "One that is too small says who needs what, in the row")
        check(row("huge-400B")?.refusal != nil && row("huge-400B")?.line == "Too large for this Mac’s memory" && row("huge-400B")?.size == "210 GB" && row("huge-400B")?.memory == nil, "One that is too large too, and nothing loads it: \(String(describing: row("huge-400B")))")
        check(row("next-35B")?.tight == "More than the 22 GB free: oMLX unloads another" && row("next-35B")?.memory == .init(unloads: false, off: false, help: "Load the model now. It takes about 45 s") && row("fits-27B")?.tight == nil,
              "Before a load it says what that costs, only where it does: \(row("next-35B")?.tight ?? "nothing")")

        // Another engine's models in memory stand among them, and no sum is made of the two.
        await state.list(fakes[.ollama]!, for: state.tool)
        let both = panel(last: [.ollama: "also-20B", .omlx: "next-35B"])
        check(both.held?.rows.map(\.id) == ["omlx big-95B", "ollama near-24B"] && both.held?.said == "oMLX 53 of 75 GB · Ollama 14 GB" && both.held?.parts.count == 1 && row("near-24B", both)?.memory?.unloads == true && row("near-24B", both)?.line == "Ollama · 128K · calls tools",
              "Two engines' models in one list, and each its own figure: \(both.held?.said ?? "nothing")")
        check(both.part(.ollama)?.rows.map(\.line) == ["Used here last · 128K · sees pictures, thinks"] && row("next-35B", both)?.line == "512K · sees pictures, thinks", "The model that was used here last on another engine says so: \(both.part(.ollama)?.rows.first?.line ?? "nothing")")
        check(both.rows.filter(\.chosen).map(\.id) == ["omlx big-95B"], "Only one is chosen")
        // A model the list leaves out, as an embedding model, has its part of the bar.
        state.catalog.used += 4 * oneGigabyte
        check(panel().held?.parts.map { ($0 * 75).rounded() } == [53, 4] && row("next-35B")?.tight?.contains("18 GB") == true, "What the list leaves out counts as well: \(panel().held?.parts ?? [])")
        state.catalog.used = 0
        for index in state.catalog.models.indices { state.catalog.models[index].loaded = false }
        silent.set(.offline)
        await state.list(fakes[.ollama]!, for: state.tool)
        check(panel().held?.rows.isEmpty == true && panel().held?.said == "0 of 75 GB" && row("next-35B")?.tight == nil, "With nothing in memory it says so, and a load costs nothing: \(String(describing: panel().held))")

        // How the engines are, in words, with what helps.
        func ollama() -> ModelChoices.Part? { panel().part(.ollama) }
        check(ollama()?.state == "stopped" && ollama()?.act == .start && ollama()?.takes == true && ollama()?.word == nil, "One that is stopped has Start: \(String(describing: ollama()))")
        present.set(false)
        check(ollama()?.state == "not installed" && ollama()?.act == .reload, "One that isn't there is looked for again: \(String(describing: ollama()))")
        present.set(true)
        silent.set(.auth)
        await state.list(fakes[.ollama]!, for: state.tool)
        check(ollama()?.state == "check key" && ollama()?.act == .reload && ollama()?.word == "Check the Ollama API key", "One that wants a key says that: \(String(describing: ollama()))")
        silent.set(.empty)
        await state.list(fakes[.ollama]!, for: state.tool)
        check(ollama()?.state == "" && ollama()?.word?.hasPrefix("Ollama lists no chat model. Download one in its app") == true && ollama()?.takes == true, "One without a model says that, and can be used: \(String(describing: ollama()))")
        silent.set(nil)
        await state.list(fakes[.ollama]!, for: state.tool)
        let whole = state.catalog
        state.catalog = Catalog(state: .offline)
        check(panel().part(.omlx)?.state == "stopped" && panel().part(.omlx)?.act == .start && panel().part(.omlx)?.rows.isEmpty == true && panel().held?.rows.map(\.model) == ["near-24B"] && panel().held?.said == "14 GB",
              "The project's own engine as well, and what the other has in memory is still there: \(String(describing: panel().part(.omlx)))")
        state.catalog = whole
        state.saved[folder.path] = "gone-13B"
        let gone = panel().part(.omlx)?.rows.first
        check(gone?.model == "gone-13B" && gone?.chosen == true && gone?.refusal == "oMLX does not list it now", "A model that is no longer listed is there, chosen, with what became of it: \(String(describing: gone))")

        // The search.
        check(panel("27b fits").rows.map(\.model) == ["fits-27B"] && panel("24B").held?.rows.map(\.model) == ["near-24B"] && panel("24B").parts.isEmpty && panel("zzz").missed == "zzz" && panel("zzz").held == nil && panel("  ").missed == nil,
              "It finds by all the words, wherever the model is: \(panel("27b fits").rows.map(\.id))")
    }

    /// The model's button: a sign, and a word where the sign alone would leave a question.
    @MainActor private static func modelWords(_ root: URL) async throws {
        let folder = root.appendingPathComponent("words/coffee-store", isDirectory: true)
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        let fake = FakeEngine(kind: .omlx, capabilities: [.details, .loadUnload, .start], answer: { _ in Catalog(state: .ready) })
        var services = inert
        services.present = { _ in true }
        services.harnesses = { _, _ in Harness.known }
        let state = PickerState(store: Store(root.appendingPathComponent("words-config")), handoff: { _ in }, chats: { _ in [] }, fetch: { await $0.catalog(for: $1) }, services: services, engines: { _, _ in fake })
        state.projects = [Project(path: folder.path)]
        state.path = folder.path
        func word(_ list: Catalog, _ id: String = "one-30B", _ chat: OpenChat? = nil) -> ModelWord {
            state.catalog = list
            state.saved[folder.path] = id
            return ModelWord.of(state, chat)
        }
        let held = word(panelList([panelModel("one-30B", 20, loaded: true)])), cold = word(panelList([panelModel("one-30B", 20)]))
        check(held.sign == .ready && held.word == nil && !held.warns && held.spoken == "in memory" && cold.sign == .asleep && cold.word == "not loaded" && cold.spoken == "not loaded", "In memory is a sign alone, and not loaded says so: \(held) \(cold)")
        let timed = panelList([panelModel("one-30B", 20)], rate: 1), says = word(timed).help, hint = state.hint(timed.models[0], on: state.engine, in: timed)
        check(says.hasPrefix("The first message loads it, in about 20 s. ") && hint == "Load the model now. It takes about 20 s" && word(panelList([panelModel("one-30B", 20)], rate: nil)).help.hasPrefix("The first message loads it. "),
              "How long it takes is said before one loads it, once the engine has timed a load: \(says) \(hint)")
        var under = panelModel("one-30B", 20, loading: true)
        under.since = Date().addingTimeInterval(-14)
        let loads = word(panelList([under]))
        check(loads.sign == .busy && loads.said()?.hasPrefix("loading, about 20 s left") == true && loads.width > 0, "One that loads says how long, as far as that is known: \(loads.said() ?? "nothing")")
        check(word(panelList([panelModel("one-30B", 20, loading: true)], rate: nil)).said() == "loading", "and no time where nobody timed it")
        let cloud = word(panelList([panelModel("one-30B", 0, cloud: true)])), served = word(panelList([panelModel("one-30B", 0, served: true)]))
        check(cloud.sign == .cloud && cloud.word == "in the cloud" && cloud.help.contains("ollama.com"), "One in the cloud says so: \(cloud)")
        check(served.sign == .ready && served.word == nil && served.spoken == "available", "Of one that is only served nothing is said of memory: \(served)")
        let small = word(panelList([panelModel("one-30B", 20, 32, blocked: "Requires 48K")])), large = word(panelList([panelModel("one-30B", 200)]))
        check(small.sign == .trouble && small.warns && small.help == "Claude Code needs 48K, one-30B has 32K" && large.sign == .trouble && large.warns && large.help.contains("too large"), "One that can't run is in the ink of a warning, with why: \(small.help)")
        let none = word(panelList([panelModel("one-30B", 20)]), ""), gone = word(panelList([panelModel("one-30B", 20)]), "other-9B")
        check(none.sign == .trouble && none.warns && gone.warns && gone.help == "other-9B is not on oMLX any more", "None chosen, and one that has gone: \(gone.help)")
        let off = word(Catalog(state: .offline)), asks = word(Catalog(state: .checking)), key = word(Catalog(state: .auth))
        check(off.sign == .trouble && off.word == "oMLX stopped" && !off.warns && asks.sign == .busy && asks.word == nil && key.word == "check key", "An engine that is stopped, that is asked and that wants a key: \(off) \(asks) \(key)")
        // On another engine than the window's: that one is known to run before its list is here.
        let other = FakeEngine(kind: .ollama, answer: { _ in Catalog(state: .ready) }), away = OpenChat.still(folder: folder.path, model: "two-9B", tool: "claude", phase: .running, engine: other)
        state.watch.changed([other.identity: .ready])
        let early = ModelWord.of(state, away)
        await state.list(other, for: "claude")
        let late = ModelWord.of(state, away)
        check(early.sign == .busy && early.help == "Asking Ollama…" && !early.warns && late.sign == .trouble && late.help == "two-9B is not on Ollama any more", "A model isn't said to be gone before there is a list: \(early.help), \(late.help)")
        // In a chat: of the chat's own model.
        let chat = OpenChat.still(folder: folder.path, model: "two-9B", tool: "claude", phase: .running, engine: fake)
        check(word(panelList([panelModel("one-30B", 20, loaded: true), panelModel("two-9B", 5)]), "one-30B", chat).word == "not loaded", "In a chat it is the chat's model")
        // The page's button and its help.
        state.catalog = panelList([panelModel("one-30B", 20, loaded: true)])
        state.saved[folder.path] = "one-30B"
        let said = ChatChoicesSaid(state, chat: nil, conversation: nil, page: true)
        check(said.model == "one-30B" && ChatChoices.help(said).hasPrefix("one-30B on oMLX, for this project’s new chats\n"), "The engine is in the help, and not on the button: \(ChatChoices.help(said))")
    }

    /// Load and Unload in the rows of any engine, whichever the window is on.
    @MainActor private static func modelMemory(_ root: URL) async throws {
        let folder = root.appendingPathComponent("memory/coffee-store", isDirectory: true)
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        let near = Shared([panelModel("near-24B", 14, 128, loaded: true), panelModel("also-20B", 13, 128)]), own = Shared([panelModel("one-30B", 20), panelModel("two-9B", 5)])
        let calls = Shared<[String]>([]), active = Shared<Int?>(0), slow = Shared(false), late = Shared(false), waits = Shared(0), fakes: [EngineKind: FakeEngine] = [
            .omlx: FakeEngine(kind: .omlx, answer: { _ in panelList(own.get()) }), .ollama: FakeEngine(kind: .ollama, answer: { _ in panelList(near.get(), ceiling: nil, engine: .ollama) }),
            .endpoint: FakeEngine(kind: .endpoint, capabilities: [], answer: { _ in Catalog(state: .offline) })]
        var services = inert
        services.present = { _ in true }
        services.harnesses = { _, _ in Harness.known }
        services.activity = { _ in active.get() }
        @Sendable func change(_ engine: any Engine, _ id: String, _ loaded: Bool) async -> Outcome {
            calls.update { $0.append((loaded ? "load " : "unload ") + engine.kind.rawValue + " " + id) }
            while slow.get() { try? await Task.sleep(for: .milliseconds(5)) }
            (engine.kind == .omlx ? own : near).update { models in for index in models.indices where models[index].id == id { models[index].loaded = loaded } }
            return .done
        }
        services.load = { await change($0, $1, true) }
        services.unload = { await change($0, $1, false) }
        let state = PickerState(store: Store(root.appendingPathComponent("memory-config")), handoff: { _ in }, chats: { _ in [] }, fetch: { engine, tool in
            let found = await engine.catalog(for: tool)
            if late.get(), engine.kind == .ollama { waits.update { $0 += 1 }; while late.get() { try? await Task.sleep(for: .milliseconds(3)) } }
            return found
        }, services: services, engines: { kind, _ in fakes[kind] ?? FakeEngine(kind: kind, answer: { _ in Catalog(state: .offline, engine: kind.name) }) })
        state.projects = [Project(path: folder.path)]
        state.path = folder.path
        await state.refresh()
        state.pickModel("one-30B")
        await state.settled()
        await state.list(fakes[.ollama]!, for: state.tool)
        let panels = state.drafts.panels
        func panel() -> ModelChoices { ModelChoices(state, conversation: nil) }
        func row(_ id: String) -> ModelChoices.Row { panel().rows.first { $0.model == id }! }
        panels.open = .model

        // On the window's own engine as ever, for a model that isn't the chosen one.
        state.toggleLoaded(row("two-9B"), nil)
        check(await panelSoon { row("two-9B").memory?.unloads == true } && calls.get() == ["load omlx two-9B"] && state.modelID == "one-30B" && panels.open == .model, "Load is for any model, chooses none and leaves the panel open: \(calls.get())")

        // On another one.
        slow.set(true)
        state.toggleLoaded(row("also-20B"), nil)
        check(await panelSoon { calls.get().last == "load ollama also-20B" } && panel().held?.rows.map(\.model) == ["two-9B", "near-24B", "also-20B"] && state.engine.kind == .omlx && state.transitions.isEmpty, "Another engine's model loads there, and stands in memory while it does: \(calls.get())")
        if case .loading? = row("also-20B").busy { } else { check(false, "It says that it loads: \(row("also-20B"))") }
        check(row("near-24B").memory == .init(unloads: true, off: true, help: "Ollama is loading a model. Unload this one when that has finished.") && row("two-9B").memory?.off == false, "Meanwhile an unload waits, on that engine alone: \(String(describing: row("near-24B").memory))")
        state.toggleLoaded(row("near-24B"), nil)
        check(calls.get().count == 2, "and a click on it does nothing")
        // The project goes over to that engine while it loads there: the panel goes on saying so.
        state.take(.ollama, model: "also-20B")
        await panelSettled(state) { state.engine.kind == .ollama }
        state.catalog = panelList(near.get(), ceiling: nil, engine: .ollama)
        check(ModelWord.of(state, nil).sign == .busy && state.loading(state.chosen!) && !state.canChange(state.chosen!), "The model's button says it as well once it is the project's: \(ModelWord.of(state, nil))")
        slow.set(false)
        check(await panelSoon { state.changesElsewhere.isEmpty && state.chosen?.loaded == true }, "and that it is in memory, when it is: \(state.changesElsewhere) \(String(describing: state.chosen?.loaded))")

        // And the other way round: begun on the window's engine, which then goes to another.
        slow.set(true)
        state.toggleLoaded("near-24B")
        check(await panelSoon { calls.get().last == "unload ollama near-24B" }, "An unload on the window's own")
        state.take(.omlx, model: "one-30B")
        await panelSettled(state) { state.engine.kind == .omlx }
        await state.refresh()
        check(row("near-24B").busy == .unloading, "goes on there, and the panel says so: \(row("near-24B"))")
        slow.set(false)
        check(await panelSoon { state.changesElsewhere.isEmpty && row("near-24B").memory?.unloads == false }, "until it has gone: \(state.changesElsewhere)")

        // Where a reply would stop, the person is asked first, on that engine too.
        active.set(2)
        let before = calls.get().count
        state.toggleLoaded(row("also-20B"), nil)
        check(await panelSoon { state.unloadRequest != nil } && state.unloadRequest?.engine == "Ollama" && state.unloadRequest?.elsewhere == "fake-ollama" && state.unloadRequest?.message.contains("Ollama is answering 2 requests right now") == true && calls.get().count == before,
              "Before a reply there would stop it asks: \(state.unloadRequest?.message ?? "nothing")")
        state.cancelUnload()
        check(state.changesElsewhere.isEmpty && row("also-20B").memory?.unloads == true && calls.get().count == before, "Cancel leaves it")
        // The question may close a moment before its answer comes, which counts all the same, and once.
        state.toggleLoaded(row("also-20B"), nil)
        _ = await panelSoon { state.unloadRequest != nil }
        let question = state.unloadRequest
        state.cancelUnload()
        state.confirmUnload(question)
        state.confirmUnload(question)
        check(await panelSoon { calls.get().count == before + 1 && calls.get().last == "unload ollama also-20B" && state.changesElsewhere.isEmpty }, "An answer after its question has closed counts: \(calls.get().dropFirst(before))")
        near.update { models in for index in models.indices where models[index].id == "also-20B" { models[index].loaded = true } }
        await state.list(fakes[.ollama]!, for: state.tool)
        let since = calls.get().count
        state.toggleLoaded(row("also-20B"), nil)
        _ = await panelSoon { state.unloadRequest != nil }
        state.confirmUnload(state.unloadRequest)
        check(await panelSoon { calls.get().last == "unload ollama also-20B" && row("also-20B").memory?.unloads == false } && state.unloadRequest == nil, "and Unload unloads it there: \(calls.get())")
        state.confirmUnload(UnloadRequest(id: "also-20B", active: 2, elsewhere: "fake-ollama"))
        check(calls.get().count == since + 1, "An answer that comes twice starts nothing")
        // A list that was asked for before the load, and comes after it, has the last word no longer.
        late.set(true)
        let asked = Task { await state.list(fakes[.ollama]!, for: state.tool) }
        _ = await panelSoon { waits.get() == 1 }
        state.toggleLoaded(row("also-20B"), nil)
        _ = await panelSoon { calls.get().last == "load ollama also-20B" }
        try await Task.sleep(for: .milliseconds(30))
        late.set(false)
        await asked.value
        check(await panelSoon { state.changesElsewhere.isEmpty } && row("also-20B").memory?.unloads == true, "An answer from before the load is not taken for the state after it: \(String(describing: row("also-20B").memory))")
        // The window goes to another engine once this one has answered, while the list is asked for again.
        state.take(.ollama, model: "also-20B")
        await panelSettled(state) { state.engine.kind == .ollama }
        await state.refresh()
        waits.set(0)
        late.set(true)
        state.toggleLoaded("near-24B")
        _ = await panelSoon { calls.get().last == "load ollama near-24B" && waits.get() >= 1 }
        state.take(.omlx, model: "one-30B")
        await panelSettled(state) { state.engine.kind == .omlx }
        let left = state.changesElsewhere.count
        late.set(false)
        check(await panelSoon { state.changesElsewhere.isEmpty } && left == 1 && row("near-24B").busy == nil && row("also-20B").memory?.off == false, "A load that is over is over, also where the window left at its end: \(left), \(state.changesElsewhere)")
        await state.settled()
    }
    @MainActor private static func panelSettled(_ state: PickerState, _ done: () -> Bool) async { _ = await panelSoon { done() } }

    /// Never two requests at a time to one engine, however many ask.
    @MainActor private static func modelAsks(_ root: URL) async throws {
        let under = Shared(0), most = Shared(0), asked = Shared<[String]>([]), held = Shared(true)
        let fakes: [EngineKind: FakeEngine] = [.omlx: FakeEngine(kind: .omlx, answer: { _ in Catalog(state: .ready) }), .ollama: FakeEngine(kind: .ollama, answer: { _ in panelList([panelModel("near-24B", 14)], engine: .ollama) }),
                                               .endpoint: FakeEngine(kind: .endpoint, answer: { _ in Catalog(state: .offline) })]
        let state = PickerState(store: Store(root.appendingPathComponent("asks-config")), handoff: { _ in }, chats: { _ in [] }, fetch: { engine, tool in
            under.update { $0 += 1 }
            most.set(max(most.get(), under.get()))
            asked.update { $0.append(engine.kind.rawValue + " " + tool) }
            while held.get() { try? await Task.sleep(for: .milliseconds(3)) }
            under.update { $0 -= 1 }
            return await engine.catalog(for: tool)
        }, services: inert, engines: { kind, _ in fakes[kind] ?? FakeEngine(kind: kind, answer: { _ in Catalog(state: .offline, engine: kind.name) }) })
        let ollama = fakes[.ollama]!
        let many = (0 ..< 4).map { _ in Task { await state.list(ollama, for: "claude") } }, other = Task { await state.list(ollama, for: "pi") }
        _ = await panelSoon { asked.get().count == 1 }
        try await Task.sleep(for: .milliseconds(60))
        check(asked.get() == ["ollama claude"], "Who asks while a request is on its way waits for that answer: \(asked.get())")
        held.set(false)
        for task in many { await task.value }
        await other.value
        check(asked.get() == ["ollama claude", "ollama pi"] && most.get() == 1 && state.lists["fake-ollama"]?.models.count == 1, "and only another harness's is asked for again, after it: \(asked.get()), \(most.get()) at a time")
        // The panel asks each once as it opens, and nothing once it is gone.
        asked.set([])
        let panels = ChoicePanels()
        panels.open = .model
        let keeping = Task { await state.keepLists(nil, panels) }
        _ = await panelSoon { !asked.get().isEmpty }
        try await Task.sleep(for: .milliseconds(120))
        keeping.cancel()
        await keeping.value
        check(asked.get().sorted() == ["ollama claude", "splash claude"], "Open, the panel asks each of the others once and then no sooner than a chat's list is kept: \(asked.get())")
    }
}

// MARK: Pictures

extension Tests {
    /// The buttons and the panels in their states, several beside each other: build/Preview-M-<name>-<Light or Dark>.png.
    @MainActor static func renderModelPanel(_ root: URL, _ suffix: String, render: (AnyView, String, CGSize) throws -> Void) throws {
        let nemo = "NemoChonk-Nano-95B-A7B-Preview-oQ4e-mtp", muse = "Muse-Glimmer-1.5-30B-MLX-4bit", all = ModelTraits(vision: true, tools: true, thinking: true)
        let levels = ["low", "medium", "high", "xhigh", "max"], ground = ChatColumn.tone(NSColor(white: 0.945, alpha: 1), NSColor(white: 0.075, alpha: 1))
        func models(_ held: String? = nemo, loading: String? = nil) -> [Model] {
            var list = [panelModel(nemo, 53), panelModel("Qwen4-35B-A3B-oQ6e-mtp", 29), panelModel(muse, 17), panelModel("Qwen3.8-Flash-Next-UD-IQ4_XS", 21, 256, can: all), panelModel("Qwen3.8-27B-oQ4e-mtp", 15, 256, can: all)]
            for index in list.indices {
                list[index].loaded = list[index].id == held
                list[index].loading = list[index].id == loading
                if list[index].loading { list[index].since = Date().addingTimeInterval(-11) }
            }
            return list
        }
        func rest(_ seconds: Double = 0.05) { RunLoop.current.run(until: Date().addingTimeInterval(seconds)) }
        /// Runs until a step that waits is through.
        func through(_ work: @escaping @MainActor () async -> Void) {
            let done = Shared(false)
            Task { await work(); done.set(true) }
            while !done.get() { rest(0.005) }
        }
        /// A page of coffee-store as it is with these. `ollama`: what Ollama answers, nil while it is stopped.
        func made(_ own: Catalog, model: String = nemo, harness: String = "claude", ollama: Catalog? = nil, far: String? = nil, ultracode: Bool = true, effort: String? = nil, version: String = "2.1.353") -> PickerState {
            let place = root.appendingPathComponent("model-panel-" + UUID().uuidString), folder = place.appendingPathComponent("coffee-store")
            try? fm.createDirectory(at: folder, withIntermediateDirectories: true)
            var services = inert
            services.present = { _ in true }
            services.ollama = { _ in true }
            services.harnesses = { _, _ in Harness.known.map { var each = $0; each.installed = true; return each } }
            services.version = { _, _ in version }
            services.newest = { _ in nil }
            let start: EngineCapabilities = [.details, .loadUnload, .memory, .start], away = far.map { EndpointEngine(settings: EndpointSettings(url: $0, confirmed: $0), key: "", helper: "/nowhere", live: EndpointLive()) }
            let store = Store(place.appendingPathComponent("settings"))
            if let far { EndpointYes.say(far); try? store.saveEndpoint(EndpointSettings(url: far)) }
            let state = PickerState(store: store, handoff: { _ in }, chats: { _ in [] }, fetch: { engine, _ in engine.kind == .omlx ? own : engine.kind == .ollama ? ollama ?? Catalog(state: .offline, engine: "Ollama") : Catalog(state: .offline) },
                                    services: services, engines: { kind, _ in kind == .endpoint ? away ?? EndpointEngine(settings: EndpointSettings(url: ""), key: "", helper: "/nowhere", live: EndpointLive()) as any Engine
                                        : FakeEngine(kind: kind, capabilities: start, answer: { _ in own }) })
            state.projects = [Project(path: folder.path)]
            state.path = folder.path
            state.catalog = own
            state.saved = [folder.path: model]
            state.uses[folder.path] = harness
            state.readEngines()
            through { await state.survey(); await state.settled(); await state.list(state.engine(.ollama), for: harness) }
            let heard = ChatEffort.Owns.shared
            heard.keep(levels: levels, "claude", nemo)
            heard.keep("high", "claude", nemo)
            if ultracode { heard.keepSplits("claude", nemo) }
            state.settleDraft()
            if let conversation = state.draft?.conversation, let effort { through { try? await conversation.setEffort(effort); if harness == "claude" { try? await conversation.setUltracode(true) } } }
            return state
        }
        func caption(_ words: String) -> some View { Text(words).font(.system(size: 11, weight: .medium)).foregroundStyle(.secondary) }
        func draw(_ name: String, _ content: some View) throws {
            let whole = content.padding(20).background(ground).environment(\.appearsActive, true)
            try render(AnyView(whole), "M-" + name + "-" + suffix, NSHostingView(rootView: whole).fittingSize)
        }
        func lifted(_ words: String, _ panel: some View) -> some View {
            VStack(alignment: .leading, spacing: 6) {
                caption(words)
                panel.background(ChatLift.ground, in: RoundedRectangle(cornerRadius: 13, style: .continuous)).overlay(RoundedRectangle(cornerRadius: 13, style: .continuous).strokeBorder(ChatLift.edge))
            }
        }
        func list(_ words: String, _ state: PickerState, find: String = "", at spot: String? = nil) -> some View {
            let panels = ChoicePanels()
            panels.open = .model
            panels.find = find
            panels.last = state.lasts(state.path)
            if let spot { panels.spot = .init(area: .model, id: spot) }
            return lifted(words, ModelPanel(state: state, chat: nil, conversation: state.draft?.conversation, panels: panels))
        }
        func field(_ words: String, _ state: PickerState, _ width: CGFloat = 750) -> some View {
            VStack(alignment: .leading, spacing: 5) {
                caption(words)
                if let draft = state.draft, let conversation = draft.conversation {
                    ChatComposer(state: state, chat: draft, conversation: conversation, page: ProjectField(choosing: .constant(false)) {}, high: true).frame(width: width)
                }
            }
        }

        let held = made(panelList(models())), cold = made(panelList(models()), model: muse), loads = made(panelList(models(loading: muse)), model: muse)
        let cloud = panelModel("gpt-oss:120b-cloud", 0, 128, cloud: true, can: ModelTraits(tools: true, thinking: true)), tiny = panelModel("Qwen3-4B-4bit", 3, 32, blocked: "Requires 48K"), huge = panelModel("Kimi-K3-4bit", 210, 256)
        let stopped = made(Catalog(state: .offline)), none = made(panelList(models()), model: ""), small = made(panelList(models() + [tiny]), model: tiny.id)
        let loud = made(panelList(models()), effort: "max"), bare = made(panelList(models()), harness: "goose"), codex = made(panelList(models()), harness: "codex")
        let inCloud = made(panelList(models() + [cloud]), model: cloud.id)
        try draw("Field", VStack(alignment: .leading, spacing: 14) {
            field("In memory", held)
            field("Not loaded", cold)
            field("Loading", loads)
            field("Another effort, and Ultracode", loud)
            field("A harness whose efforts are not known yet", bare)
            field("In the cloud", inCloud)
        })
        try draw("Field-Wrong", VStack(alignment: .leading, spacing: 14) {
            field("The engine is stopped", stopped)
            field("No model chosen", none)
            field("Too small for the harness", small)
            field("Codex, before its first chat", codex)
            field("Narrow: 520 points", cold, 520)
            field("Narrower: 440, with Ultracode", loud, 440)
        })
        let near = panelList([panelModel("devstral-small:24b", 14, 128, loaded: true, can: ModelTraits(tools: true)), panelModel("gpt-oss:20b", 13, 128, can: ModelTraits(tools: true, thinking: true))], ceiling: nil, engine: .ollama)
        try draw("Model-1", HStack(alignment: .top, spacing: 20) {
            list("One in memory, the keys on another", held, at: "omlx " + muse)
            list("Chosen, and not loaded", cold)
            list("It loads", loads)
        })
        try draw("Model-2", HStack(alignment: .top, spacing: 20) {
            list("Not enough room", held, at: "omlx Qwen4-35B-A3B-oQ6e-mtp")
            list("Two engines", made(panelList(models()), ollama: near))
            list("What can’t be had, and a cloud", made(panelList(models() + [tiny, huge, cloud])))
        })
        try draw("Model-3", HStack(alignment: .top, spacing: 20) {
            list("Nothing in memory", made(panelList(models(nil))))
            VStack(alignment: .leading, spacing: 20) {
                list("The engine is stopped", stopped)
                list("Searched for", held, find: "qwen")
            }
            VStack(alignment: .leading, spacing: 20) {
                list("Not found", held, find: "gemma")
                list("An endpoint on another computer, and an Ollama without a model", made(panelList([models()[0]]), ollama: Catalog(state: .empty, engine: "Ollama"), far: "http://192.168.1.20:8000"))
            }
        })
        func effort(_ words: String, _ state: PickerState, _ conversation: ChatSessionController? = nil) -> some View {
            let panels = ChoicePanels()
            panels.open = .effort
            return lifted(words, EffortPanel(state: state, chat: nil, conversation: conversation ?? state.draft!.conversation!, panels: panels))
        }
        // In a chat that has a turn, on an older Claude Code.
        let old = made(panelList(models()), version: "2.1.200"), heard = ChatEffort.Owns(), engine = FakeChatEngine(efforts: levels, standing: .init(now: "low", own: "high", returns: true))
        heard.keep("high", "claude", nemo)
        through { await old.checkVersion(fresh: true) }
        let talk = ChatSessionController(harness: "claude", folder: old.path, model: nemo, owns: heard) { _ in engine }
        talk.thinks = { _ in true }
        talk.begin()
        through { while !talk.running { try? await Task.sleep(for: .milliseconds(5)) }; try? await talk.send("Round the total once"); while talk.turns.isEmpty { try? await Task.sleep(for: .milliseconds(5)) } }
        try draw("Effort", HStack(alignment: .top, spacing: 20) {
            effort("Claude Code", held)
            effort("Max, with Ultracode", loud)
            effort("Codex", codex)
            effort("In a chat, on an older Claude Code", old, talk)
        })

        // The same buttons in a chat's composer, from wide to narrow, and the panel there.
        let both = made(panelList(models()), ollama: near), chat = OpenChat.still(folder: both.path, model: muse, tool: "claude", phase: .running, engine: both.engine)
        both.terminals.add(chat)
        both.network.set(chat.id, NetSwitches())
        let program = FakeChatEngine(efforts: levels, standing: .init(now: "high", own: "high", returns: true)), words = ChatSessionController(harness: "claude", folder: both.path, model: muse, permission: .ask, owns: heard) { _ in program }
        chat.enterChat(words, resting: false)
        words.begin()
        through { while !words.running { try? await Task.sleep(for: .milliseconds(5)) }; await program.splits(false); try? await words.setUltracode(true) }
        let panels = ChoicePanels()
        panels.open = .model
        try draw("Chat", HStack(alignment: .top, spacing: 20) {
            VStack(alignment: .leading, spacing: 14) {
                ForEach([750, 620, 500, 420, 360], id: \.self) { (width: Int) in
                    VStack(alignment: .leading, spacing: 5) {
                        caption("\(width) points")
                        ChatComposer(state: both, chat: chat, conversation: words).frame(width: CGFloat(width))
                    }
                }
            }
            .frame(width: 750, alignment: .leading)
            lifted("In a chat", ModelPanel(state: both, chat: chat, conversation: words, panels: panels))
        })
        both.terminals.close(chat)
    }
}

extension Tests {
    /// A turn on a model that isn't in memory: the list is asked for closely until it is.
    @MainActor private static func modelFollowed(_ temp: URL) async throws {
        let mac = StepsMac(temp.appendingPathComponent("model-followed")), state = mac.state
        state.reload()
        await mac.answer()
        func add(_ model: String, _ activity: ChatActivity?) { state.terminals.add(OpenChat.still(folder: "/tmp/shop", model: model, phase: .running, title: model, activity: activity)) }
        check(state.catalog.models.contains { $0.loaded } && !state.watching, "With nothing going on the engine is asked now and then")
        add("Gemma-4-12B-oQ8e", nil)
        add("Qwen4-35B-A3B-oQ6e-mtp", .working)
        check(!state.watching, "also while a chat works on a model in memory, or one on another waits")
        add("Gemma-4-12B-oQ8e", .working)
        check(state.watching, "A turn on a model that isn't has it loaded, and that is followed closely")
    }
}

/// Counts how often it is asked to take the keyboard, and takes it never.
private final class AskedForKeys: NSWindow {
    var asked = 0
    override func makeKey() { asked += 1 }
}
