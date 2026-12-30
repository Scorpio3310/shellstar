import AppKit
import SwiftUI

// The window without a project (StartPage.swift): what stands there, that nothing is made or asked for before the first chat, what is
// said of a thing that is missing, and that a choice made there is the one of new projects. SHELLSTAR_TEST_ONLY=startpage runs these alone;
// SHELLSTAR_RENDER_ONLY=welcome draws it in every state.
@MainActor private final class StartMac {
    let state: PickerState, store: Store, folder: String
    let answers: Shared<[EngineKind: Catalog]>, there: Shared<Set<EngineKind>>, installed: Shared<[String]>, asked = Shared<[String]>([]), engines = Shared<[FakeChatEngine]>([]), overrides = Shared<[ClaudeOverride]>([])

    init(_ root: URL, _ name: String, installed ids: [String] = ["claude", "codex"], there kinds: Set<EngineKind> = [.omlx], answers list: [EngineKind: Catalog] = [:]) {
        let base = root.appendingPathComponent(name)
        folder = base.appendingPathComponent("Library/Chats").path
        setenv(LooseChats.variable, folder, 1)
        store = Store(base.appendingPathComponent("settings"))
        let (answers, there, installed, asked, overrides) = (Shared(list), Shared(kinds), Shared(ids), self.asked, self.overrides)
        (self.answers, self.there, self.installed) = (answers, there, installed)
        var services = Tests.inert
        services.present = { there.get().contains($0.kind) }
        services.ollama = { _ in there.get().contains(.ollama) }
        services.health = { answers.get()[$0.kind]?.state ?? .offline }
        // Without an engine nobody says which harnesses there are.
        services.harnesses = { runner, _ in !there.get().contains { runner.contains($0.rawValue) } ? nil : Harness.known.map { var harness = $0; harness.installed = installed.get().contains($0.id); return harness } }
        services.version = { _, _ in "2.1.284" }
        services.claudeSettings = { _ in overrides.get() }
        services.newest = { package in asked.set(asked.get() + [package]); return "2.1.284" }
        var setup = ChatSetup()
        setup.script = { "/usr/bin/false" }
        setup.shell = ChatShell(path: "/bin/sh", flags: [])
        setup.environment = ["HOME": base.path, "PATH": "/usr/bin:/bin", "TERM": "dumb"]
        setup.browser = { nil }
        setup.hooks = { nil }
        setup.network = { nil }
        state = PickerState(store: store, handoff: { _ in }, chats: { _ in [] }, fetch: { answers.get()[$0.kind]?.adapted(to: $1) ?? Catalog(state: .offline, engine: $0.kind.name) },
                            services: services, setup: setup, engines: { kind, _ in FakeEngine(kind: kind, capabilities: [.details, .loadUnload, .start], runner: ["/usr/bin/true", kind.rawValue], answer: { _ in answers.get()[kind] ?? Catalog(state: .offline, engine: kind.name) }, log: EngineLog()) })
        state.terminals.effects = ChatEffects(active: { true }, bounce: {}, badge: { _ in }, bell: { _ in })
        state.terminals.chatMode.engine = { [engines] chat, _ in let made = FakeChatEngine(harness: chat.tool); engines.set(engines.get() + [made]); return made }
        state.optionHeld = { false }
        state.loose.patience = .zero
    }
    /// The window came up: the engines and the harnesses were looked for, and the page stands.
    func open() async {
        state.reload()
        await state.settled()
        await look()
        state.standAtStart()
        await state.settled()
        if state.looseUnsettled { await state.settleLoose() }
        await state.settled()
        state.settleDraft()
    }
    func look() async {
        await state.survey()
        await state.settled()
        await state.refresh()
        await state.settled()
    }
    /// Claude Code's own settings send its chats elsewhere.
    func elsewhere(_ found: [ClaudeOverride]) async {
        overrides.set(found)
        state.readClaudeSettings()
        for _ in 0 ..< 200 where state.claudeOverrides != found { try? await Task.sleep(for: .milliseconds(10)) }
    }
    var word: ProjectWord { ProjectWord.of(state) }
    var made: Bool { fm.fileExists(atPath: folder) }
    func write(_ words: String) { state.draft?.conversation?.draft = words }
    func enter() async -> OpenChat? {
        guard let draft = state.draft else { return nil }
        state.begin(draft)
        await state.settled()
        for _ in 0 ..< 200 where state.terminals.chats.isEmpty && state.launching { try? await Task.sleep(for: .milliseconds(10)) }
        return state.terminals.chats.first
    }
    func end() async {
        state.terminals.endAll()
        for _ in 0 ..< 200 where state.terminals.busy { try? await Task.sleep(for: .milliseconds(10)) }
        for chat in state.terminals.chats { state.terminals.close(chat) }
    }
}

extension Tests {
    @MainActor static func startPage(_ temp: URL) async throws {
        let before = getenv(LooseChats.variable).map { String(cString: $0) }
        defer { if let before { setenv(LooseChats.variable, before, 1) } else { unsetenv(LooseChats.variable) } }
        let root = URL(fileURLWithPath: ChatChanges.resolved(temp.path)).appendingPathComponent("startpage")
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        let ready = try Catalog.parse(list, tool: "claude", settings: LocalSettings(), defaultID: large)
        try await startStands(root, ready)
        await startBegins(root, ready)
        await startChoices(root, ready)
        try await startWords(root, ready)
        try await startEarly(root, ready)
        await startShows(root, ready)
        try await startRow(root, ready)
    }

    /// The page of the chats without a project, before they are one.
    @MainActor private static func startStands(_ root: URL, _ ready: Catalog) async throws {
        let mac = StartMac(root, "stands", answers: [.omlx: ready])
        await mac.open()
        let state = mac.state, groups = state.sidebar
        check(state.starts && state.path == mac.folder && state.selected?.path == mac.folder && state.projects.isEmpty && !mac.made, "A window without a project stands on the page of the chats without one, and nothing of it is on the disk")
        check(groups.map(\.project.path) == [mac.folder] && groups[0].loose && !groups[0].unlisted && state.sidebarSelection == mac.folder, "Its row is in the sidebar, and chosen")
        check(state.tool == "claude" && state.chosen?.id == large && state.draft != nil && state.takesWords, "The field has a harness and a model from the start: \(state.tool) \(state.chosen?.id ?? "-")")
        check(state.drafts.focus == mac.folder, "and gets the keyboard")
        state.drafts.focus = nil
        check(mac.word.isEmpty, "With all that a chat needs nothing is said under it: \(mac.word.text)")
        let off: [Command] = [.remove, .showInFinder, .editor, .continueChat, .resume, .pin, .worktreeChat], on: [Command] = [.looseChat, .newChat, .openFolder, .changeModel, .changeHarness, .launchOptions]
        check(off.allSatisfy { !state.enabled($0) } && on.allSatisfy(state.enabled), "What is not there can't be removed, shown or gone on with; on and off: \(on.filter { !state.enabled($0) }) \(off.filter(state.enabled))")
        check(state.newChatCommand == .looseChat, "New Chat is a chat here")
        if let draft = state.draft, let conversation = draft.conversation {
            check(AsterView.Look.of(draft, conversation, begun: false).mood == .running && AsterView.Look.of(draft, conversation).mood == .starting, "Aster rests over the field: nothing goes on yet")
        } else { check(false, "The page has a chat to write in") }
        let asked = CheckSetupModel(state: state)
        check(asked.subject.path == mac.folder && asked.subjects.map(\.path) == [mac.folder], "Check Setup is about this page, and its menu has it: \(asked.subjects.map(\.path))")
        state.perform(.looseChat)
        for _ in 0 ..< 200 where state.drafts.focus == nil { try? await Task.sleep(for: .milliseconds(10)) }
        await state.settled()
        check(state.starts && !mac.made && state.projects.isEmpty && state.drafts.focus == mac.folder, "and gives the field the keyboard, without making anything")
        check(try mac.store.projects().isEmpty && mac.store.harnesses().isEmpty && mac.store.assignments().isEmpty, "and nothing is written down of it, neither a folder nor what the app took by itself")

        // A folder that is opened, and one that is removed again while there is no other.
        let shop = root.appendingPathComponent("stands/shop")
        try fm.createDirectory(at: shop, withIntermediateDirectories: true)
        state.choose(shop.path)
        await state.settled()
        check(!state.starts && state.selected?.path == shop.path && state.sidebar.map(\.project.name) == ["Chats", "shop"], "With a folder open the row of the chats without a project stays first")
        state.standAtStart()
        check(state.path == shop.path, "The page doesn't come while a project is chosen")
        state.search = "nothing like it"
        state.standAtStart()
        check(!state.starts && state.selected == nil, "nor while a search finds none: \(state.path)")
        state.search = ""
        await state.settled()
        check(state.selected?.path == shop.path, "whose end brings the project back, not Chats")
        _ = state.key(StartWords.arrow(18, "1"), focus: .window)
        await state.settled()
        check(state.path == shop.path, "A digit goes by the projects")
    }

    /// Nothing is made and nobody is asked before the first chat.
    @MainActor private static func startBegins(_ root: URL, _ ready: Catalog) async {
        let mac = StartMac(root, "begins", answers: [.omlx: Catalog(state: .offline)])
        await mac.open()
        let state = mac.state
        mac.write("Which beans?")
        check(await mac.enter() == nil && !mac.made && state.projects.isEmpty && state.draft?.conversation?.draft == "Which beans?", "With the engine off the words wait in the field, and nothing is made")
        await state.checkVersion()
        check(state.updates.held && mac.asked.get().isEmpty && state.installedVersions["claude"] != nil, "npm is asked nothing before the first chat, and GitHub neither: \(mac.asked.get())")
        // The engine answers: the page goes on by itself, with what was sent.
        mac.answers.set([.omlx: ready])
        await mac.look()
        for _ in 0 ..< 300 where state.terminals.chats.isEmpty { try? await Task.sleep(for: .milliseconds(10)) }
        await state.settled()
        let chat = state.terminals.chats.first
        check(chat?.folder == mac.folder && mac.made && !state.starts && state.projects.map(\.path) == [mac.folder] && !state.updates.held, "Once it answers the first chat begins with them: now its folder is made, and Chats is a project")
        await state.checkVersion()
        check(mac.asked.get().count == 1, "and npm may be asked, as for any project: \(mac.asked.get())")
        await mac.end()
        check(mac.store.harnesses() == [mac.folder: "claude"] && mac.store.assignments() == [mac.folder: large], "What it runs on is kept from now on: \(mac.store.harnesses()) \(mac.store.assignments())")
        let kept = (try? mac.store.projects().map(\.path)) ?? []
        check(kept.isEmpty || kept == [mac.folder], "The history has that folder alone: \(kept)")
    }

    /// What is chosen here is chosen for new projects too, as on the first screen before 1.0.6. Once there is a project it isn't.
    @MainActor private static func startChoices(_ root: URL, _ ready: Catalog) async {
        let mac = StartMac(root, "choices", there: [.omlx, .ollama], answers: [.omlx: ready, .ollama: Catalog(state: .ready, models: ready.models, engine: "Ollama")])
        await mac.open()
        let state = mac.state
        check(HarnessPanel.holds(state.path, starts: state.starts) == "New projects begin with it too." && HarnessPanel.holds(state.path) != "New projects begin with it too.", "The harness's panel says so")
        state.page.pick(harness: "codex", state.drafts.panels)
        await state.settled()
        check(state.tool == "codex" && state.fallbackTool == "codex" && mac.store.tool == "codex" && mac.store.harnesses()[mac.folder] == "codex", "The harness chosen in the field is the one new projects start with: \(state.tool) \(mac.store.tool)")
        state.take(.ollama, model: ready.models[0].id)
        await state.settled()
        check(state.engine.kind == .ollama && state.defaultEngine == .ollama && mac.store.engine == .ollama, "and so is the engine")
        await mac.look()
        if state.looseUnsettled { await state.settleLoose() }
        state.settleDraft()
        mac.write("Hi")
        let chat = await mac.enter()
        check(chat != nil && !state.starts, "The first chat has begun: \(state.catalog.state) \(state.chosen?.id ?? "-") \(state.notice)")
        state.terminals.show(nil)
        state.page.pick(harness: "claude", state.drafts.panels)
        await state.settled()
        check(state.tool == "claude" && mac.store.tool == "codex", "After it a choice is that of these chats alone: \(state.tool) \(mac.store.tool)")
        await mac.end()

        // Pi goes before the harness of new projects for these chats by itself, and changes nothing else.
        let own = StartMac(root, "own", installed: ["claude", "pi"], answers: [.omlx: ready])
        await own.open()
        own.state.reload()
        check(own.state.tool == "pi" && own.state.chosen?.id == large, "and stands when the settings are read again: \(own.state.tool) \(own.state.chosen?.id ?? "-")")
        let said = StartMac(root, "said", installed: ["claude", "pi"], answers: [.omlx: Catalog(state: .offline)])
        await said.open()
        said.state.page.pick(harness: "claude", said.state.drafts.panels)
        await said.state.settled()
        said.answers.set([.omlx: ready])
        await said.look()
        if said.state.looseUnsettled { await said.state.settleLoose() }
        check(said.state.tool == "claude" && said.store.harnesses() == [said.folder: "claude"], "A harness the person chose there stays, also the one the field had already: \(said.state.tool)")
        check(own.state.tool == "pi" && own.store.tool == "claude" && own.store.harnesses().isEmpty, "What the app takes by itself stays with these chats: \(own.state.tool) \(own.store.tool)")
    }

    /// Whatever is missing has its line, its button, and no list of names.
    @MainActor private static func startWords(_ root: URL, _ ready: Catalog) async throws {
        let bare = StartMac(root, "bare", installed: [], there: [])
        await bare.open()
        var opened: [URL] = [], panes: [SettingsPane] = []
        bare.state.firstModels.open = { opened.append($0) }
        let none = bare.word
        check(none.text == "No engine is installed." && none.rest == "An engine runs the models on this Mac." && none.tone == .warning && none.button == "Get oMLX" && none.also?.button == "Get Ollama", "No engine: what one is, and two ways to one: \(none)")
        bare.state.act(on: none) {}
        bare.state.act(none.also?.act) {}
        check(none.act == .get(.omlx) && none.also?.act == .get(.ollama) && opened.count == 2, "each opens its page: \(opened)")
        // Ollama is installed while the window is open.
        bare.there.set([.ollama])
        bare.answers.set([.ollama: Catalog(state: .ready, models: ready.models, engine: "Ollama")])
        bare.state.attended = true
        await bare.state.noticeInstall()
        await bare.look()
        for _ in 0 ..< 200 where bare.state.engine.kind != .ollama || bare.state.catalog.state != .ready { try? await Task.sleep(for: .milliseconds(10)); await bare.state.settled() }
        await bare.look()
        let harness = bare.word
        check(bare.state.engine.kind == .ollama && harness.text == "Claude Code is not installed." && harness.rest == "A harness lets the model work on your files. To choose another, click Claude Code above." && harness.act == .install,
              "The page goes on by itself, to the harness that is missing: \(bare.state.engine.kind) \(harness.text) \(harness.rest)")
        bare.state.act(on: harness) {}
        check(bare.state.installRequest?.id == "claude", "whose command it shows")
        bare.state.dismissInstall()
        bare.state.settleDraft()
        bare.write("Which beans?")
        let begun = await bare.enter()
        for _ in 0 ..< 200 where bare.state.installRequest == nil { try? await Task.sleep(for: .milliseconds(10)) }
        check(begun == nil && bare.state.installRequest?.id == "claude" && !bare.made && bare.state.starts && bare.state.draft?.conversation?.draft == "Which beans?",
              "Return shows it too, keeps the words and makes no folder")
        bare.state.dismissInstall()
        await bare.state.settled()
        bare.installed.set(["codex"])
        await bare.look()
        for _ in 0 ..< 100 where bare.state.looseUnsettled { await bare.state.settleLoose() }
        await bare.state.settled()
        check(bare.state.tool == "codex" && bare.word.isEmpty && !bare.made, "Codex alone is taken, and nothing is missing: \(bare.state.tool) \(bare.word.text)")

        let off = StartMac(root, "off", answers: [.omlx: Catalog(state: .offline)])
        await off.open()
        check(off.word.text == "oMLX is stopped" && off.word.act == .start && off.word.button == "Start oMLX", "A stopped engine: \(off.word.text)")

        // Ollama is there and oMLX, which was chosen, isn't.
        let other = StartMac(root, "other", there: [.ollama], answers: [.ollama: Catalog(state: .ready, models: ready.models, engine: "Ollama")])
        try fm.createDirectory(at: other.store.dir, withIntermediateDirectories: true)
        try other.store.assign("/tmp/first", model: large)
        await other.open()
        check(other.word.act == .use(.ollama) && other.word.also == nil, "The engine that is there is offered: \(other.word.text)")
        other.state.act(on: other.word) {}
        await other.state.settled()
        check(other.store.engine == .ollama, "and is then the one of new projects")

        // Only Splash is.
        let only = StartMac(root, "only", there: [.splash], answers: [.splash: Catalog(state: .ready, models: ready.models, engine: "Splash")])
        try fm.createDirectory(at: only.store.dir, withIntermediateDirectories: true)
        try only.store.assign("/tmp/first", model: large)
        await only.open()
        check(only.word.text == "oMLX is not installed. Splash is." && only.word.button == "Use Splash" && only.word.also == nil, "Splash is offered as Ollama is: \(only.word.text)")
        only.state.act(on: only.word) {}
        await only.state.settled()
        check(only.store.engine == .splash, "and is then the one of new projects")

        // An endpoint at a wrong address, and one whose address waits for a yes.
        let far = StartMac(root, "far", answers: [.endpoint: Catalog(state: .invalid, engine: EngineKind.endpoint.name)])
        try fm.createDirectory(at: far.store.dir, withIntermediateDirectories: true)
        try far.store.setEngine(.endpoint)
        try far.store.saveEndpoint(EndpointSettings(url: "http://127.0.0.1:8080", preset: .generic, wires: ["chat"]))
        await far.open()
        far.state.settingsNavigation.show(.general)
        far.state.openSettings = { panes.append(far.state.settingsNavigation.pane) }
        check(far.word.act == .settings && far.word.button == "Settings…" && far.word.text == "Check the endpoint's address in Settings", "An endpoint: where its address is: \(far.word)")
        far.state.act(on: far.word) {}
        check(panes == [.engine], "Its button goes there: \(panes)")

        // Claude Code's own settings have lines of their own here, one for each file.
        let mac = StartMac(root, "words", answers: [.omlx: ready])
        await mac.open()
        await mac.elsewhere([ClaudeOverride(file: home + "/.claude/settings.json", place: .user, keys: ["ANTHROPIC_BASE_URL"], local: false)])
        check(!mac.state.claudeOverrides.isEmpty && mac.word.act != .overrides, "The line under the field doesn't say it a second time")
    }

    /// Chats stands first in the sidebar beside projects, before a chat without one was ever begun.
    @MainActor private static func startRow(_ root: URL, _ ready: Catalog) async throws {
        let mac = StartMac(root, "row", answers: [.omlx: ready])
        let shop = root.appendingPathComponent("row/shop").path, site = root.appendingPathComponent("row/site").path
        for path in [shop, site] { try fm.createDirectory(atPath: path, withIntermediateDirectories: true); try mac.store.record(path, time: 100, limit: 20) }
        let before = try mac.store.projects().map(\.path)
        await mac.open()
        let state = mac.state, row = state.sidebar[0]
        check(state.sidebar.map(\.project.path).first == mac.folder && state.sidebar.count == 3 && row.loose && row.empty && !row.unlisted && !row.folded && state.path != mac.folder && !mac.made, "The row is first beside two projects, quiet, and no folder is made for it")
        check(state.projects.count == 2 && state.recentFolders.count == 2, "It is no project yet: Open Recent and Go To have two")
        state.search = "chat"
        check(!state.sidebar.contains(where: \.loose), "A search finds it once there are such chats, as before")
        state.search = ""
        await state.settled()

        // The keys go through it, and its page is an ordinary one.
        let rows = state.sidebarRows.filter(\.selectable).map(\.id)
        check(rows.first == mac.folder && rows.count == 3, "The arrows have it among their rows: \(rows.count)")
        _ = state.key(StartWords.arrow(126), focus: .window)
        _ = state.key(StartWords.arrow(126), focus: .window)
        await state.settled()
        check(state.path == mac.folder && state.unmade && !state.starts && state.sidebarSelection == mac.folder && !state.asksForKeyboard(mac.folder), "Up goes to it, and it keeps the keyboard in the list: \(state.path)")
        if state.looseUnsettled { await state.settleLoose() }
        state.settleDraft()
        check(state.tool == "claude" && state.chosen?.id == large && mac.store.harnesses().isEmpty && mac.store.assignments().isEmpty && !mac.made, "Its page names a harness and a model, and a look at it writes nothing down")
        check(ProjectWord.of(state).isEmpty && !state.enabled(.remove) && !state.enabled(.pin) && !state.enabled(.showInFinder) && state.enabled(.newChat), "It can't be removed or pinned")
        check(state.sidebar[0].loose, "and stays")
        _ = state.key(StartWords.arrow(125), focus: .window)
        await state.settled()
        check(state.path != mac.folder && state.selected != nil, "Down leaves it again")

        // Its +, and what is written then.
        state.newChat(in: row.project)
        await state.settled()
        check(state.path == mac.folder && state.drafts.focus == mac.folder && !mac.made, "Its + brings the page, to write on")
        if state.looseUnsettled { await state.settleLoose() }
        state.settleDraft()
        state.page.pick(harness: "codex", state.drafts.panels)
        await state.settled()
        check(state.tool == "codex" && mac.store.tool == "claude" && HarnessPanel.holds(state.path, starts: state.starts) != "New projects begin with it too.", "With projects there a choice is that of these chats alone")
        state.settleDraft()
        mac.write("Which beans?")
        let chat = await mac.enter()
        check(chat?.folder == mac.folder && chat?.tool == "codex" && mac.made && !state.unmade && state.projects.count == 3, "The first chat makes the folder, and Chats a project like any other")
        check(state.sidebar.map(\.project.path).first == mac.folder && state.sidebar[0].chats.count == 1 && state.sidebar.count == 3, "in the same row")
        await mac.end()
        check(try Set(mac.store.projects().map(\.path)).isSuperset(of: before), "The projects stay in the history")

        // The folders stand a little apart from it, and nothing else does.
        let window = LauncherWindow.make(root: PickerView(state: state), size: LauncherLayout.standard, appearance: NSAppearance(named: .darkAqua))
        defer { window.contentViewController = nil; window.close() }
        // The bubble makes its row a point taller than a folder's in a small sidebar on macOS 27.
        func apart(_ tall: [CGFloat]) -> Bool { tall.count == 3 && abs(tall[1] - tall[2] - SidebarList.gap) < 1 && abs(tall[0] - tall[2]) <= 1 }
        for _ in 0 ..< 80 where !apart(StartWords.rows(of: window)) { try? await Task.sleep(for: .milliseconds(25)) }
        let tall = StartWords.rows(of: window)
        check(apart(tall), "Between Chats and the first folder are \(SidebarList.gap) points, in that folder's row: \(tall)")
    }

    /// The window is there before the projects are read.
    @MainActor private static func startEarly(_ root: URL, _ ready: Catalog) async throws {
        let shop = root.appendingPathComponent("early/shop").path, site = root.appendingPathComponent("early/site").path
        func mac() -> StartMac { StartMac(root, "early", answers: [.omlx: ready]) }
        let late = mac(), state = late.state
        for path in [shop, site] { try fm.createDirectory(atPath: path, withIntermediateDirectories: true); try late.store.record(path, time: 100, limit: 20) }
        let window = LauncherWindow.make(root: PickerView(state: state), size: LauncherLayout.standard, appearance: NSAppearance(named: .darkAqua))
        defer { window.contentViewController = nil; window.close() }
        for _ in 0 ..< 200 where !state.starts { try? await Task.sleep(for: .milliseconds(10)) }
        check(state.starts, "Before the projects are read the window stands on its own page")
        state.reload()
        await state.settled()
        check([shop, site].contains(state.path) && state.drafts.focus != late.folder, "and once they are it opens where the person was last, not on Chats: \(state.path)")
        for _ in 0 ..< 60 { _ = StartWords.rows(of: window); try? await Task.sleep(for: .milliseconds(25)) }
        let grown = StartWords.rows(of: window)
        check(grown.count == 3 && abs(grown[1] - grown[2] - SidebarList.gap) < 1, "The first folder is as tall as the others but for the gap, also when it came after the window: \(grown)")
        let words = mac()
        words.state.standAtStart()
        words.state.settleDraft()
        words.write("Which beans?")
        words.state.reload()
        await words.state.settled()
        check(words.state.path == words.folder && words.state.draft?.conversation?.draft == "Which beans?", "What was written meanwhile keeps the page")
    }

    /// What is drawn, as VoiceOver has it.
    @MainActor private static func startShows(_ root: URL, _ ready: Catalog) async {
        let mac = StartMac(root, "shows", answers: [.omlx: ready])
        await mac.open()
        let state = mac.state
        state.notificationLeave = .notAsked
        await mac.elsewhere([ClaudeOverride(file: home + "/.claude/settings.json", place: .user, keys: ["ANTHROPIC_BASE_URL"], local: false),
                             ClaudeOverride(file: home + "/.claude/settings.local.json", place: .user, keys: ["ANTHROPIC_MODEL"], local: false)])
        let window = LauncherWindow.make(root: PickerView(state: state), size: LauncherLayout.minimum, appearance: NSAppearance(named: .darkAqua))
        defer { window.contentViewController = nil; window.close() }
        func said() -> [String] { StartWords.of(window) }
        func soon(_ done: () -> Bool) async -> Bool {
            for _ in 0 ..< 200 { if done() { return true }; try? await Task.sleep(for: .milliseconds(25)) }
            return done()
        }
        _ = NSApp.perform(NSSelectorFromString("accessibilitySetValue:forAttribute:"), with: NSNumber(value: true), with: "AXEnhancedUserInterface")
        defer { _ = NSApp.perform(NSSelectorFromString("accessibilitySetValue:forAttribute:"), with: NSNumber(value: false), with: "AXEnhancedUserInterface") }
        let wanted = [StartTitle.words, "Or work in a folder", "Open Folder…", "or drop one on this window", CheckSetupWindow.menuTitle, "Compare Harnesses…", "Allow Notifications…"]
        check(await soon { wanted.allSatisfy(said().joined(separator: "\n").contains) }, "The page has the question, the way to a folder and its foot; missing: \(wanted.filter { one in !said().contains { $0.contains(one) } }) of \(said())")
        // The rows of a list that isn't on the screen say nothing, so they are counted, and the words are read alone.
        let words = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 240, height: 120), styleMask: .borderless, backing: .buffered, defer: false)
        words.isReleasedWhenClosed = false
        words.contentView = NSHostingView(rootView: SidebarStart())
        defer { words.close() }
        check(await soon { StartWords.rows(of: window).count == 2 && StartWords.of(words).contains { $0.contains("No projects yet") && $0.contains("Folders you open are listed here, with their chats.") } },
              "The sidebar has Chats and says what will be under it: \(StartWords.rows(of: window)) \(StartWords.of(words))")
        check(said().filter { $0 == "Show in Finder" }.count == 2, "Each of Claude Code's settings files has its way to it, and the folder that isn't there has none: \(said().filter { $0.contains("Finder") })")
        check(!said().contains { $0.contains("Welcome to") || $0.contains("Just Chat") }, "The screen from before 1.0.6 has gone")
        state.notificationLeave = .denied
        check(await soon { said().contains("Notifications Are Off…") && !said().contains("Allow Notifications…") }, "Notifications that are off in System Settings have their way there")
        state.notificationLeave = .allowed
        check(await soon { !said().contains { $0.contains("Notifications") } }, "and those that are on have nothing here")
        // A project's page has none of it.
        state.projects = [Project(path: root.path)]
        state.path = root.path
        check(await soon { !said().contains(StartTitle.words) && !said().contains(CheckSetupWindow.menuTitle) && StartWords.rows(of: window).count == 2 }, "A project's page has none of it, and the sidebar Chats and its row: \(StartWords.rows(of: window))")
    }
}

extension PickerState {
    /// The sidebar without the row of the chats without a project, where there are none yet: what the checks of projects are about.
    var ownSidebar: [SidebarGroup] { sidebar.filter { group in !group.loose || !group.empty || projects.contains { $0.path == group.project.path } } }
}

/// Every element of a window as VoiceOver has it, by what it is called.
@MainActor private enum StartWords {
    static func arrow(_ code: UInt16, _ letter: String = "") -> NSEvent {
        NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: letter.isEmpty ? [.function, .numericPad] : [], timestamp: 0, windowNumber: 0, context: nil, characters: letter, charactersIgnoringModifiers: letter, isARepeat: false, keyCode: code)!
    }
    /// How tall each row of the window's sidebar is.
    static func rows(of window: NSWindow) -> [CGFloat] {
        func table(_ view: NSView) -> NSTableView? { (view as? NSTableView) ?? view.subviews.lazy.compactMap(table).first }
        window.contentView?.layoutSubtreeIfNeeded()
        guard let list = window.contentView.flatMap(table) else { return [] }
        return (0 ..< list.numberOfRows).map { list.rect(ofRow: $0).height }
    }
    static func of(_ window: NSWindow) -> [String] {
        func walk(_ object: NSObject, _ depth: Int = 0) -> [String] {
            guard depth < 60 else { return [] }
            let node = unsafeBitCast(object, to: StartAccessibility.self)
            func says(_ selector: Selector) -> Bool { object.responds(to: selector) }
            let children = says(#selector(StartAccessibility.accessibilityChildren)) ? (node.accessibilityChildren?() ?? []).compactMap { $0 as? NSObject } : []
            let label = says(#selector(StartAccessibility.accessibilityLabel)) ? node.accessibilityLabel?() ?? "" : ""
            let value = says(#selector(StartAccessibility.accessibilityValue)) ? node.accessibilityValue?() as? String ?? "" : ""
            return [label.isEmpty ? value : label] + children.flatMap { walk($0, depth + 1) }
        }
        window.contentView?.layoutSubtreeIfNeeded()
        return walk(window).filter { !$0.isEmpty }
    }
}
@objc private protocol StartAccessibility {
    @objc optional func accessibilityChildren() -> [Any]?
    @objc optional func accessibilityLabel() -> String?
    @objc optional func accessibilityValue() -> Any?
}
