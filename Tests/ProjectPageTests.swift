import AppKit
import Foundation
import SwiftUI
import Synchronization

/// A project's page: the panels of the harness and of the model, the one line under the tray (the tray itself is in
/// ProjectTrayTests.swift), the chat that is written there
/// before it begins, and the list of chats. SHELLSTAR_TEST_ONLY=page runs these alone, and SHELLSTAR_RENDER_ONLY=page draws
/// the page in its states.
extension Tests {
    static func projectPage(_ root: URL) async throws {
        pageRuns()
        try pageWords()
        try pageKept(root)
        pageRoom()
        try await pageModels(root)
        try await pageCursor(root)
        try await pageDrafts(root)
        try await pageWaits(root)
        try await pageKeys(root)
        try await pageWorktree(root)
        try await pageTerminal(root)
        try await pageLoose(root)
        try await pageChats(root)
        try await pagePlace(root)
        try await pageStands(root)
        try await projectTray(root)
        try await keptAway(root)
    }

    private static func soon(_ limit: Duration = .seconds(20), _ done: () async -> Bool) async -> Bool {
        let clock = ContinuousClock(), end = clock.now + limit
        while await !done() {
            if clock.now >= end { return false }
            try? await Task.sleep(for: .milliseconds(5))
        }
        return true
    }

    // MARK: Who has the keyboard

    /// The page gives its field the keyboard by itself, but takes it from nobody who types in the search.
    private static func pageCursor(_ root: URL) async throws {
        let mac = try await PageMac(root, "page-cursor", projects: ["shop", "notes"]), state = mac.state
        // How often a field was told to take the keyboard.
        nonisolated(unsafe) var asked = 0
        let observer = NotificationCenter.default.addObserver(forName: ChatAttachments.focusing, object: nil, queue: nil) { _ in asked += 1 }
        defer { NotificationCenter.default.removeObserver(observer) }
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 700, height: 600), styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.contentView = nil; window.close() }
        func settle() async throws {
            for _ in 0 ..< 4 { window.contentView?.layoutSubtreeIfNeeded(); try await Task.sleep(for: .milliseconds(60)) }
        }
        mac.open("shop")
        window.contentView = NSHostingView(rootView: ProjectDetail(state: state))
        try await settle()
        asked = 0
        mac.open("notes")
        try await settle()
        check(asked > 0, "Another project's page gives its field the keyboard: \(asked)")
        // How warm the page is beside the field: its red over its blue.
        func warm() -> Int {
            guard let view = window.contentView, let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return -1 }
            view.cacheDisplay(in: view.bounds, to: rep)
            guard let found = rep.colorAt(x: 6, y: rep.pixelsHigh / 2)?.usingColorSpace(.sRGB) else { return -1 }
            return Int(((found.redComponent - found.blueComponent) * 255).rounded())
        }
        let usual = warm()
        state.setReading(.paper)
        try await settle()
        check(abs(usual) <= 4 && warm() >= 6, "In Paper the page has the chat's warm ground before a word is said: \(usual), \(warm())")
        state.setReading(.plain)
        try await settle()
        asked = 0
        state.searching = true
        state.search = "sho"
        try await settle()
        check(state.path == mac.path("shop") && asked == 0, "The search comes to another project while somebody types in it, and keeps the keyboard: \(asked)")
        state.search = "nothing like it"
        try await settle()
        check(state.selected == nil && !state.asksForKeyboard(mac.path("shop")), "Nor does a page that comes back after a word that found nothing take it")
        state.search = "sho"
        try await settle()
        check(state.path == mac.path("shop") && asked == 0 && !state.asksForKeyboard(state.path), "whichever letter brings it back: \(asked)")
        state.drafts.focus = state.path
        try await settle()
        check(asked > 0 && state.drafts.focus == nil, "A click on the project is the person's word, and goes before the search: \(asked)")
        // Asked for before there is a field to have it, as on the first start.
        window.contentView = nil
        state.drafts.focus = state.path
        asked = 0
        try await settle()
        check(asked == 0 && state.asksForKeyboard(state.path), "With no page nobody has it")
        window.contentView = NSHostingView(rootView: ProjectDetail(state: state))
        try await settle()
        check(asked > 0 && state.drafts.focus == nil, "and the page that comes gives it: \(asked)")
        state.searching = false
        state.search = ""
        check(state.asksForKeyboard(state.path), "Once nobody types, a page asks by itself again")
        state.drafts.passing = state.path
        check(!state.asksForKeyboard(state.path), "but not one that the arrow keys went to")
    }

    // MARK: The panel

    private static func model(_ id: String, _ limit: Int?, loaded: Bool = false, remote: String? = nil, blocked: String? = nil) -> Model {
        Model(id: id, alias: "", loaded: loaded, loading: false, favorite: false, limit: limit.map { $0 * 1024 }, reason: blocked ?? "", blocked: blocked != nil,
              estimated: false, remote: remote)
    }

    private static func pageRuns() {
        var known = Harness.known
        for index in known.indices { known[index].installed = !["goose", "omp"].contains(known[index].id) }
        known[known.firstIndex { $0.id == "openclaw" }!].unavailable = "OpenClaw needs its gateway."
        let large = model("Qwen4-35B-A3B-oQ6e-mtp", 1024, loaded: true), small = model("Qwen3-4B", 32)
        let claude = HarnessChoices(harnesses: known, chosen: "claude", used: ["pi"], model: large, engine: "oMLX")
        check(claude.groups.map(\.title) == ["Used Here", "Others"] && claude.groups[0].rows.map(\.id) == ["claude", "pi"] && claude.groups[0].rows[0].chosen,
              "The harnesses used in the project come first, then the others")
        check(claude.more.map(\.title) == ["Not Installed", "Not Available on oMLX"] && claude.count == "2 to install", "Behind More Harnesses… is what is not installed or can't run on the engine: \(claude.count)")
        check((claude.groups + claude.more).flatMap(\.rows).count == known.count, "and none is left out")
        let goose = claude.row("goose")
        check(goose?.installs == true && goose?.refusal == nil && goose?.grey == true && goose?.note == "Install…", "One that is not installed is grey and can be chosen: that shows how it is installed")
        check(claude.row("openclaw")?.refusal == "OpenClaw needs its gateway." && claude.row("openclaw")?.line == "OpenClaw needs its gateway.", "One the engine can't set up says why, where it can be read")
        let pi = HarnessChoices(harnesses: known, chosen: "pi", used: [], model: small, engine: "oMLX")
        check(pi.row("hermes")?.note == "needs 64K" && pi.row("hermes")?.refusal?.contains("Qwen3-4B has 32K") == true && pi.row("codex")?.refusal == nil && pi.row("pi")?.refusal == nil,
              "Beside a small model a harness that needs more is grey, with the reason")
        check(pi.groups.map(\.title) == ["Harness"], "With one harness used, the list needs no heading for it")
        var gone = known
        gone[gone.firstIndex { $0.id == "claude" }!].installed = false
        check(HarnessChoices(harnesses: gone, chosen: "claude", used: [], model: large, engine: "oMLX").groups[0].rows.first { $0.chosen }?.installs == true, "The one that is chosen is in the list, also where it is missing")
        for index in known.indices { (known[index].installed, known[index].unavailable) = (true, "") }
        check(HarnessChoices(harnesses: known, chosen: "claude", used: [], model: large, engine: "oMLX").more.isEmpty, "With all of them there, nothing stands behind it")

        // The arrow keys.
        let start = claude.moved(nil, down: 1, open: false)
        check(start == .init(area: .harness, id: "claude"), "The arrows begin at the harness that is chosen")
        check(claude.moved(start, down: 1, open: false)?.id == "pi" && claude.moved(start, down: -1, open: false) == start, "They go to the next row and stop at the end")
        var spot = start
        for _ in 0 ..< known.count { spot = claude.moved(spot, down: 1, open: false) }
        check(spot?.area == .more && claude.moved(spot, down: 1, open: true)?.id == claude.more[0].rows[0].id, "The last is More Harnesses…, and once it is open they go on into it")
    }

    /// The panel of the model on a page: the models with what is known of them, and what else can be done there. The rest of it is
    /// in ModelPanelTests.swift.
    private static func pageModels(_ temp: URL) async throws {
        let mac = try await PageMac(temp, "page-models", projects: ["shop"]), state = mac.state
        var catalog = Catalog(state: .ready)
        catalog.models = [model("Qwen4-35B-A3B-oQ6e-mtp", 1024, loaded: true), model("Qwen3-4B", 32, blocked: "Requires 48K"), model("kimi-k3:cloud", 256, remote: "ollama.com")]
        catalog.models[0].traits.vision = false
        mac.open("shop")
        state.catalog = catalog
        let list = ModelChoices(state, conversation: nil)
        check(list.held?.rows.map(\.model) == ["Qwen4-35B-A3B-oQ6e-mtp"] && list.part(.omlx)?.rows.map(\.model) == ["Qwen3-4B", "kimi-k3:cloud"], "Every model of the engine is there, what is in memory first: \(list.rows.map(\.id))")
        check(list.rows[0].line?.hasPrefix("oMLX · 1M") == true && list.rows[0].line?.contains("can’t see pictures") == true && list.rows[0].memory?.unloads == true, "with what is known of it in words: \(list.rows[0].line ?? "nothing")")
        check(list.rows[1].refusal == "Claude Code needs 48K, Qwen3-4B has 32K" && list.rows[1].line == list.rows[1].refusal && list.rows[1].memory == nil, "One that is too small for the harness is grey and says who needs what")
        check(list.rows[2].cloud && list.rows[2].line?.contains("in the cloud") == true && list.rows[2].refusal == nil && list.rows[2].memory == nil, "One in the cloud says so, and has nothing to load")
        // The arrow keys: through the models, past one that can't be had.
        let first = ChoiceSpot(area: .model, id: "omlx " + catalog.models[0].id)
        check(list.moved(nil) == first && list.moved(first, down: 1) == .init(area: .model, id: "omlx kimi-k3:cloud") && list.moved(first, down: -1) == nil, "They pass over one that can't be had, and the search is above: \(list.moved(first, down: 1)?.id ?? "-")")
        check(list.moved(first, across: 1) == .init(area: .memory, id: first.id) && list.moved(.init(area: .memory, id: first.id), across: 1) == .init(area: .memory, id: first.id)
              && list.moved(.init(area: .model, id: "omlx kimi-k3:cloud"), across: 1) == .init(area: .model, id: "omlx kimi-k3:cloud"), "Sideways goes to Load or Unload, where there is one")
        check(list.moved(.init(area: .model, id: "gone"), down: 1) != nil, "A row that has gone meanwhile leads back into the list")
        // The buttons say it.
        let said = ChatChoicesSaid(state, chat: nil, conversation: nil, page: true)
        check(said.harness == state.harness.name && said.engine == state.projectEngine.name && said.chooses && said.effort == nil, "The field has the harness and the model, and no effort where nothing is written: \(said)")
        check(ChatChoicesSaid(state, chat: state.draft, conversation: state.draft?.conversation, page: true).effort != nil && ChatChoicesSaid(state, chat: state.draft, conversation: state.draft?.conversation, page: true, terminal: true).effort == nil,
              "Where a chat begins in a terminal, the harness asks for its effort there")
        check(HarnessPanel.holds(mac.path("shop")) == "The next new chat in shop begins with it too.", "The harness's panel says that the choice is the project's")
        await mac.end()
    }

    // MARK: The line under the tray

    private static func pageWords() throws {
        let store = Store(fm.temporaryDirectory.appendingPathComponent("shellstar-page-words-" + UUID().uuidString))
        scratch.append(store.dir)
        let folder = store.dir.appendingPathComponent("shop")
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        var services = inert
        services.harnesses = { _, _ in nil }
        let state = PickerState(store: store, handoff: { _ in }, chats: { _ in [] }, fetch: { _, _ in Catalog(state: .offline) }, services: services)
        state.projects = [Project(path: folder.path)]
        state.path = folder.path
        func word(_ catalog: Catalog.State, _ models: [Model] = [], chosen: String = "") -> ProjectWord {
            var list = Catalog(state: catalog, engine: "oMLX")
            list.models = models
            state.catalog = list
            state.saved[folder.path] = chosen
            return ProjectWord.of(state)
        }
        let big = model("big-30B", 256, loaded: true), cold = model("cold-30B", 256), small = model("small-4B", 32, blocked: "Requires 48K"), far = model("far:cloud", 256, remote: "ollama.com")
        let stopped = word(.offline, [], chosen: "big-30B")
        check(stopped.text == "oMLX is stopped" && stopped.act == .start && stopped.tone == .warning, "A stopped engine comes first, with Start")
        check(word(.empty).act == .source && word(.empty).tone == .warning, "Then that there is no model, with the way to one")
        let none = word(.ready, [big])
        check(none.text == "Choose a model first" && none.act == .choose, "Then that none is chosen")
        check(word(.ready, [big], chosen: "gone").text == "gone is not on oMLX any more", "or that the chosen one is gone")
        let tight = word(.ready, [big, small], chosen: "small-4B")
        check(tight.text == "Claude Code needs 48K, small-4B has 32K" && tight.act == .choose && tight.tone == .warning, "One that is too small says who needs what")
        let cloud = word(.ready, [big, far], chosen: "far:cloud")
        check(cloud.text == "In the cloud: what you write leaves this Mac" && cloud.tone == .quiet && cloud.button == nil, "A model in the cloud is said each time, and not as a warning")
        for (chosen, how) in [("cold-30B", "not loaded"), ("big-30B", "loaded")] {
            let quiet = word(.ready, [big, cold], chosen: chosen)
            check(quiet == .nothing && quiet.isEmpty && quiet.button == nil, "Of a model that is \(how) its button in the field says so, and nothing stands here: \(quiet)")
        }
        check(HarnessNote.unfollowed("9.9").lowered == "opens in the terminal: the Chat view can't follow 9.9", "What is said of a harness goes on after its name")
    }

    private static func pageRoom() {
        check(ChatSlashMenuView.tall(900, in: .infinity) == ChatSlashMenuView.tallest && ChatSlashMenuView.tall(100, in: .infinity) == 100
              && ChatSlashMenuView.tall(900, in: 270) == 238 && ChatSlashMenuView.tall(900, in: 40) == 90, "A list that hangs down from the field ends with the page, and shows three rows at least")
        let ages: [(TimeInterval, String)] = [(30, "now"), (240, "4 min"), (10_800, "3 h"), (172_800, "2 d"), (3_456_000, "5 wk"), (69_120_000, "2 y")]
        for (ago, words) in ages {
            check(ProjectAge.words(now.addingTimeInterval(-ago), now: now) == words, "How long ago a chat was used is a number and a word: \(words)")
        }
        check(ProjectAge.words(now.addingTimeInterval(60), now: now) == "now", "and never below nothing")
    }

    // MARK: Kept across a quit

    private static func pageKept(_ root: URL) throws {
        let store = Store(root.appendingPathComponent("page-kept"))
        let words = KeptComposer.Message(text: "Round the total", files: [.init(path: "/tmp/notes.md")])
        func kept(_ folder: String, _ message: KeptComposer.Message) throws -> KeptDraft {
            // Written as the app writes it, since a composer is only made from a conversation.
            let data = try JSONEncoder().encode(["folder": folder]), draft = try JSONEncoder().encode(message)
            let text = String(decoding: data, as: UTF8.self).dropLast() + #","composer":{"draft":"# + String(decoding: draft, as: UTF8.self) + #","queued":[]}}"#
            return try JSONDecoder().decode(KeptDraft.self, from: Data(text.utf8))
        }
        let one = try kept("/tmp/shop", words)
        try store.keep(drafts: [one])
        check(store.drafts() == [one], "What is written on a project's page is kept and read again")
        check((try? store.keep(drafts: [kept("relative", words)])) == nil && store.drafts() == [one], "A folder that is no whole path is not written")
        try store.setRestoresChats(false)
        check(store.drafts().isEmpty, "Turned off with the chats from last time, it is gone with them")
        try store.keep(drafts: [])
        // An entry that is none costs no other.
        try store.keep(drafts: [one])
        let whole = try String(contentsOf: store.file(Store.drafts), encoding: .utf8)
        guard let open = whole.firstIndex(of: "[") else { return check(false, "The file is a list") }
        try Data((#"[{"folder":7},"# + whole[whole.index(after: open)...]).utf8).write(to: store.file(Store.drafts))
        check(store.drafts() == [one], "An entry that makes no sense costs no other project its words: \(store.drafts().count)")
        let aside = store.file("project-drafts-unread.json")
        check(!fm.fileExists(atPath: aside.path), "and nothing is put aside for it")
        try Data("not a list".utf8).write(to: store.file(Store.drafts))
        check(store.drafts().isEmpty, "A file that can't be read counts as nothing")
        try store.keep(drafts: [one])
        check((try? String(contentsOf: aside, encoding: .utf8)) == "not a list" && store.drafts() == [one], "and is put aside, so that the next one isn't written over it")
    }

    // MARK: The chat that has not begun

    @MainActor final class PageMac {
        let state: PickerState, root: URL
        var engines: [FakeChatEngine] = []
        let answers: Shared<Catalog.State>
        let repositories = Shared<Set<String>>([])
        /// The repository's other worktrees.
        let trees = Shared<[ProjectTree]>([])
        /// The branches that folders changed to. "stuck" is one that git refuses.
        let moved = Shared<[String]>([])
        /// What git counts in every folder, and how long it takes over it.
        let changes = Shared<Int?>(nil), slow = Shared(Duration.zero)
        let started = Shared(0)
        /// What the page hands to Terminal, where chats open there.
        let handed = Shared<[[String]]>([])

        init(_ root: URL, _ name: String, projects: [String], catalog: Catalog.State = .ready, surface: ChatSurface = .chat) async throws {
            self.root = root.appendingPathComponent(name)
            for project in projects { try fm.createDirectory(at: self.root.appendingPathComponent(project), withIntermediateDirectories: true) }
            var setup = ChatSetup()
            // A stand-in for the launcher script, for the chats that open in a terminal: notes the first message it was given.
            let script = self.root.appendingPathComponent("stub.command")
            try "#!/bin/sh\nprintf '%s' \"$SHELLSTAR_FIRST_MESSAGE\" > '\(self.root.path)/first.txt'\nIFS= read -r line\n".write(to: script, atomically: true, encoding: .utf8)
            try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: script.path)
            setup.script = { script.path }
            setup.shell = ChatShell(path: "/bin/sh", flags: [])
            setup.release = "1.0.0"
            setup.environment = ["HOME": self.root.path, "PATH": "/usr/bin:/bin", "TERM": "dumb"]
            setup.browser = { nil }
            setup.hooks = { nil }
            setup.network = { nil }
            var services = inert
            let repositories = repositories
            services.repository = { repositories.get().contains($0) ? Repository(branch: "main") : nil }
            services.trees = { [trees] _ in trees.get() }
            services.branches = { _ in ["topic", "stuck"] }
            services.change = { [moved] folder, branch, _ in moved.set(moved.get() + [folder + " " + branch]); return branch == "stuck" ? "git: fatal: stuck" : nil }
            services.changes = { [changes, slow] _ in
                // As git: what it finds is from when it began.
                let found = changes.get()
                try? await Task.sleep(for: slow.get())
                return Task.isCancelled ? nil : found
            }
            services.harnesses = { _, _ in Harness.known }
            services.worktree = { plan in try? fm.createDirectory(atPath: plan.project, withIntermediateDirectories: true); return nil }
            services.plan = { path, branch in WorktreePlan(source: path, folder: path + "-" + branch, project: path + "-" + branch, branch: branch) }
            let answers = Shared(catalog)
            self.answers = answers
            let answer: @Sendable (String) -> Catalog = { tool in
                answers.get() == .ready ? (try? Catalog.parse(list, tool: tool, settings: LocalSettings(), defaultID: large)) ?? Catalog(state: .invalid) : Catalog(state: answers.get())
            }
            let store = Store(self.root.appendingPathComponent("settings"))
            for (index, project) in projects.enumerated() {
                try store.record(self.root.appendingPathComponent(project).path, time: 1000 - index, limit: 20)
                try store.assign(self.root.appendingPathComponent(project).path, model: large)
            }
            state = PickerState(store: store, handoff: { [handed] args in handed.update { $0.append(args) } }, chats: { _ in [] }, fetch: { _, tool in answer(tool) }, services: services, setup: setup)
            state.terminals.effects = ChatEffects(active: { true }, bounce: {}, badge: { _ in }, bell: { _ in })
            state.optionHeld = { false }
            state.reload()
            state.catalog = answer(Harness.standard)
            state.setNewChats(surface)
            await state.settled()
            await state.survey()
            state.terminals.chatMode.engine = { [weak self] chat, _ in
                let made = FakeChatEngine(harness: chat.tool)
                self?.engines.append(made)
                return made
            }
        }
        func path(_ project: String) -> String { root.appendingPathComponent(project).path }
        /// Shows a project's page, as a click on it does.
        func open(_ project: String) {
            state.select(state.projects.first { $0.path == path(project) }!)
            state.settleDraft()
        }
        /// The first message that the last chat in a terminal began with.
        var first: String? { try? String(contentsOf: root.appendingPathComponent("first.txt"), encoding: .utf8) }
        var words: String { get { state.draft?.conversation?.draft ?? "" } set { state.draft?.conversation?.draft = newValue } }
        func end() async {
            state.terminals.endAll()
            _ = await soon { !self.state.terminals.busy }
            for chat in state.terminals.chats { state.terminals.close(chat) }
            _ = await soon { !self.state.terminals.busy }
        }
    }

    private static func pageDrafts(_ root: URL) async throws {
        let mac = try await PageMac(root, "page-drafts", projects: ["shop", "site"]), state = mac.state
        mac.open("shop")
        let first = state.draft
        check(first?.conversation?.fresh == true && first?.tool == "claude" && first?.model == large && state.terminals.chats.isEmpty && mac.engines.isEmpty,
              "A project's page has a chat to write in, which is in no list and runs nothing")
        state.settleDraft()
        check(state.draft === first, "It stays the same chat while the project's choices do")
        check(first?.conversation?.commands.contains { if case .app = $0.kind { true } else { $0.kind == .terminal } } == false,
              "Its / menu has no panel of a conversation and nothing that needs the terminal")
        mac.words = "Round the total"
        first?.conversation?.attachments = [ChatAttachment(path: "/tmp/notes.md", kind: .file)]
        try await first?.conversation?.setPermission(.plan)
        state.pickModel(medium)
        await state.settled()
        state.settleDraft()
        check(state.draft !== first && state.draft?.model == medium && mac.words == "Round the total" && state.draft?.conversation?.attachments.count == 1
              && state.draft?.conversation?.permission == .plan && first?.conversation?.draft.isEmpty == true,
              "Another model makes the chat again, and the words, the files and the mode go with it")
        state.pickHarness("codex")
        await state.settled()
        state.settleDraft()
        check(state.draft?.tool == "codex" && mac.words == "Round the total" && state.draft?.conversation?.permission == ChatSessionController.standard("codex"),
              "Another harness keeps the words, and has its own mode")
        mac.open("site")
        check(mac.words.isEmpty, "Another project has a field of its own")
        mac.words = "Fix the header"
        mac.open("shop")
        check(mac.words == "Round the total", "and each keeps what was written in it")

        // Return.
        let draft = state.draft!, conversation = draft.conversation!
        conversation.attachments = []
        state.begin(draft)
        await state.settled()
        check(state.terminals.shown === draft && draft.conversation === conversation && conversation.page == nil, "Return puts that same chat into the window")
        check(await soon { await mac.engines.first?.asked.contains(where: { $0.hasPrefix("send") }) == true }, "The first message goes")
        let asked = await mac.engines[0].asked
        check(asked.filter { $0.hasPrefix("send") } == ["send Round the total"] && mac.engines.count == 1, "and what was written goes once: \(asked)")
        check(await soon { conversation.turns.count == 1 } && conversation.draft.isEmpty && conversation.queued.isEmpty, "It stands in the conversation, and nowhere else")
        mac.open("shop")
        check(state.draft != nil && state.draft !== draft && mac.words.isEmpty, "The project's next chat starts with an empty field")

        // Twice in a row, and with nothing written.
        let empty = state.draft!
        state.begin(empty)
        state.begin(empty)
        await state.settled()
        check(state.terminals.chats.count == 1 && state.terminals.shown == nil && state.draft === empty, "Return with nothing written begins nothing: a chat has its row from its first message on")
        // A chat without a message, as one that starts again before anything was said, has the page's things to begin with, once
        // its folder was read.
        state.launch("new", draft: empty)
        await state.settled()
        try #"{"scripts":{"test":"vitest"}}"#.write(toFile: mac.path("shop") + "/package.json", atomically: true, encoding: .utf8)
        _ = await soon { empty.conversation?.active == true }
        check(ChatDock.opens(empty.conversation!, empty: true) && !ChatDock.opens(conversation, empty: false), "A new chat looks as the page does, until something stands in it")
        let host = NSHostingView(rootView: ChatOpening(state: state, chat: empty, conversation: empty.conversation!).frame(width: 600))
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 600, height: 300), styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = host
        check(await soon { host.layoutSubtreeIfNeeded(); return host.fittingSize.height >= 60 }, "and shows what one can begin with there: \(host.fittingSize.height)")
        window.contentView = nil
        window.close()
        // New Chat leaves the words where they are.
        mac.open("site")
        state.perform(.newChat)
        await state.settled()
        check(state.terminals.shown == nil && state.path == mac.path("site") && mac.words == "Fix the header", "New Chat is the page, with what was written there")

        // A command goes as a command.
        mac.open("shop")
        state.pickHarness("claude")
        await state.settled()
        state.settleDraft()
        mac.words = "/status"
        state.begin(state.draft!)
        await state.settled()
        check(await soon { state.terminals.shown?.conversation?.requestedPanel == .status } && state.terminals.shown?.conversation?.draft.isEmpty == true,
              "A command of the app's that was typed there opens its panel in the chat")

        // Across a quit.
        mac.open("site")
        await state.remember()
        state.restoreDrafts()
        state.keepDrafts()
        await state.settled()
        check(state.store.drafts().map(\.folder) == [mac.path("site")] && state.store.drafts().first?.composer.draft.text == "Fix the header", "What is written is kept for the next start")
        let next = try await PageMac(root, "page-drafts", projects: ["shop", "site"])
        next.state.restoreDrafts()
        next.open("shop")
        check(next.words.isEmpty, "At the next start a project without any has an empty field")
        next.open("site")
        check(next.words == "Fix the header", "and the other one has its words back")
        await mac.end()
        await next.end()
    }

    private static func pageWaits(_ root: URL) async throws {
        // A folder that is not trusted yet.
        let mac = try await PageMac(root, "page-waits", projects: ["shop"]), state = mac.state
        let trusted = Shared<[String]>([])
        state.terminals.chatMode.trust = ChatFolderGate(ask: { harness, folder in trusted.get().contains(folder) ? nil : ChatFolderTrust(harness: harness, folder: folder) },
                                                        keep: { asked in trusted.update { $0.append(asked.folder) } })
        mac.open("shop")
        mac.words = "Explain this"
        let draft = state.draft!, conversation = draft.conversation!
        state.begin(draft)
        await state.settled()
        check(conversation.folderTrust != nil && state.terminals.chats.isEmpty && mac.engines.isEmpty && mac.words == "Explain this" && conversation.sending == nil,
              "In a folder that is not trusted yet the question stands on the page, and nothing starts")
        conversation.putOffFolder()
        check(conversation.folderTrust == nil && mac.words == "Explain this" && mac.engines.isEmpty, "Not Now leaves the words in the field")
        state.begin(draft)
        conversation.trustFolder()
        await state.settled()
        check(await soon { await mac.engines.first?.asked.contains("send Explain this") == true } && state.terminals.shown === draft, "Trust and Continue begins the chat with them")
        await mac.end()

        // An engine that is stopped, or still being asked.
        let slow = try await PageMac(root, "page-slow", projects: ["shop", "site"], catalog: .checking)
        slow.open("shop")
        slow.words = "Run the tests"
        slow.state.begin(slow.state.draft!)
        await slow.state.settled()
        check(slow.state.terminals.chats.isEmpty && slow.words == "Run the tests", "While the engine is being asked the words wait in the field")
        slow.answers.set(.ready)
        await slow.state.refresh()
        await slow.state.settled()
        check(await soon { await slow.engines.first?.asked.contains("send Run the tests") == true }, "and go with its first answer")
        await slow.end()
        let left = try await PageMac(root, "page-left", projects: ["shop", "site"], catalog: .checking)
        left.open("shop")
        left.words = "Run the tests"
        left.state.begin(left.state.draft!)
        left.open("site")
        left.answers.set(.ready)
        await left.state.refresh()
        await left.state.settled()
        check(left.state.terminals.chats.isEmpty && left.engines.isEmpty, "Whoever goes to another project meanwhile takes that back")
        left.open("shop")
        check(left.words == "Run the tests", "and the words are still there")
        // Another folder that is dropped on the app to start a chat takes the place of the one that waits.
        left.answers.set(.checking)
        left.state.catalog = Catalog(state: .checking)
        left.state.begin(left.state.draft!)
        left.state.open([URL(fileURLWithPath: left.path("site"))], launch: true)
        left.answers.set(.ready)
        await left.state.refresh()
        await left.state.settled()
        check(left.state.path == left.path("site") && left.state.drafts.focus == left.path("site") && left.state.terminals.chats.isEmpty,
              "A folder dropped on the app shows its own page, and the chat that waited doesn't begin behind it")
        left.open("shop")
        check(left.words == "Run the tests", "whose words stay in their project")
        await left.end()

        // Nothing that would start the program starts it outside the window.
        let still = try await PageMac(root, "page-still", projects: ["shop"], catalog: .empty)
        still.open("shop")
        let held = still.state.draft?.conversation
        held?.begin()
        check(still.engines.isEmpty && held?.active == false, "A chat on a page starts nothing by itself")
        await still.end()
    }

    private static func pageKeys(_ root: URL) async throws {
        let mac = try await PageMac(root, "page-keys", projects: ["shop"]), state = mac.state
        var quits = 0
        state.quit = { quits += 1 }
        func press(_ code: UInt16, _ letter: String = "") async -> Bool {
            let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: 0, context: nil, characters: letter,
                                         charactersIgnoringModifiers: letter, isARepeat: false, keyCode: code)!
            let taken = state.key(event)
            await state.settled()
            return taken
        }
        mac.open("shop")
        mac.words = "Fix it"
        _ = await press(36, "\r")
        check(state.terminals.chats.isEmpty && state.drafts.focus == mac.path("shop"), "Return in the list gives the keyboard to the field when something is written there")
        _ = await press(53)
        check(quits == 0, "Escape does not quit the app while something is written")
        (mac.words, state.drafts.focus) = ("", nil)
        _ = await press(36, "\r")
        check(state.terminals.chats.isEmpty && state.drafts.focus == mac.path("shop"), "and when nothing is: an empty chat begins from the field or with New Chat alone")
        mac.open("shop")
        state.perform(.changeRuns)
        check(state.drafts.panel == .model && state.drafts.choosing && state.drafts.panels.spot == nil, "The model's panel has a key as well")
        state.perform(.changeHarness)
        check(state.drafts.panel == .harness && state.can(.changeHarness), "and so has the harness's, which takes its place")
        // Its popover is not the window that has the keyboard: the page's window gives it the keys.
        let project = state.path
        _ = await press(125)
        let first = state.drafts.panels.spot
        _ = await press(125)
        check(first == .init(area: .harness, id: "claude") && state.drafts.panels.spot?.area == .harness && state.drafts.panels.spot?.id != "claude" && state.path == project && state.terminals.shown == nil,
              "While it is open the arrows go through its list, and not through the projects")
        let next = state.drafts.panels.spot!.id
        _ = await press(36, "\r")
        check(state.tool == next && state.drafts.panel == nil && state.drafts.panels.spot == nil, "Return chooses there and closes it, as a menu does")
        state.perform(.changeRuns)
        _ = await press(125)
        _ = await press(36, "\r")
        check(!state.drafts.choosing, "In the model's, Return on what is chosen closes it: \(String(describing: state.drafts.panels.spot))")
        state.perform(.changeRuns)
        _ = await press(53)
        check(state.drafts.panel == nil && quits == 0, "Escape closes the panel, and not the app")
        state.pickHarness("claude")
        await state.settled()
        check([Command.changeModel, .changeRuns, .load, .continueChat, .resume, .openFolder, .pin, .find].allSatisfy { $0.shortcut?.modifiers.contains(.command) == true },
              "What the bare letters did has a key with ⌘")
        let menu = MainMenu.make(target: NSObject(), action: #selector(NSText.copy(_:))).bar
        let titles = menu.items.compactMap(\.submenu).flatMap(\.items).map(\.tag)
        check([Command.showInFinder, .editor, .pin, .launchOptions].allSatisfy { titles.contains($0.rawValue) }, "or its place in the menu bar")
        await mac.end()
    }

    private static func pageWorktree(_ root: URL) async throws {
        let mac = try await PageMac(root, "page-worktree", projects: ["shop"]), state = mac.state
        mac.repositories.set([mac.path("shop"), mac.path("shop-totals")])
        mac.open("shop")
        state.inspect()
        await state.settled()
        mac.words = "Round the total"
        check(state.enabled(.worktreeChat), "In a repository the field offers a new worktree")
        state.perform(.worktreeChat)
        state.show(.worktree)
        state.worktreeDraft = "totals"
        state.nameWorktree()
        state.begin(state.draft!)
        check(await soon { await mac.engines.first?.asked.contains("send Round the total") == true }, "What was written goes along to the worktree, and its chat begins there")
        check(state.terminals.shown?.folder == mac.path("shop-totals") && state.terminals.chats.count == 1, "in the new folder")
        mac.open("shop")
        check(mac.words.isEmpty, "and not a second time")
        await mac.end()
    }

    private static func pageTerminal(_ root: URL) async throws {
        let mac = try await PageMac(root, "page-terminal", projects: ["shop"], surface: .terminal), state = mac.state
        mac.open("shop")
        check(state.opensInTerminal && state.takesWords, "Where new chats begin in the terminal, their first message is written on the page too")
        let long = "--Fix \"the\" total\nand $HOME `x` č"
        mac.words = long
        state.draft?.conversation?.attachments = [ChatAttachment(path: "/tmp/a shot.png", kind: .image), ChatAttachment(path: "/tmp/notes.md", kind: .file)]
        state.begin(state.draft!)
        await state.settled()
        check(await soon { mac.first?.isEmpty == false } && mac.first == "--\n" + long + "\n[Image: /tmp/a shot.png]\n\n@/tmp/notes.md",
              "and the chat starts with it, word for word, and with its files as their paths: \(mac.first ?? "-")")
        check(state.terminals.shown?.surface == .terminal && state.terminals.shown.map { SidebarWords.title($0) } == "--Fix \"the\" total" && mac.engines.isEmpty,
              "in its terminal, under its first line")
        // Block Internet switched in the first seconds, or Resume, begins a chat anew in which nothing was said yet.
        func anew(_ chat: OpenChat?) async -> Bool {
            guard let chat, case .nobody = await state.whose(chat) else { return false }
            return true
        }
        check(await !anew(state.terminals.shown), "A chat that began with a message is never taken for one in which nothing was said, though its harness has no record of it yet")
        mac.open("shop")
        check(mac.words.isEmpty && state.draft?.conversation?.attachments.isEmpty == true, "What was written there is gone from the page")
        state.begin(state.draft!)
        await state.settled()
        check(await soon { state.terminals.chats.count == 2 && mac.first?.isEmpty == true }, "With nothing written the terminal opens as before")
        check(await anew(state.terminals.shown), "and that chat may begin anew")
        // What can't be a word of the start stays.
        mac.open("shop")
        mac.words = String(repeating: "long ", count: 30_000)
        state.begin(state.draft!)
        await state.settled()
        check(state.terminals.chats.count == 2 && mac.words.count == 150_000 && state.notice.contains("too long"), "A message too long for a command stays in the field, and the page says so: \(state.notice)")
        mac.words = "@README.md explain"
        check(ChatLaunch.first(mac.words, for: "pi") == "--\n @README.md explain" && ChatLaunch.first(mac.words, for: "qwen") == "--prompt-interactive=\n@README.md explain",
              "Pi gets no word that begins with @, which it would open as a file")
        func options(_ line: String) async {
            state.show(.options)
            state.optionsDraft = line
            state.saveOptions()
            await state.settled()
        }
        await options("--add-dir /tmp -- more")
        check(!state.takesWords, "Behind launch options with a -- of their own a message would be one more of their words: the page has no field then")
        await options("--verbose")
        check(state.takesWords, "and has it with others")
        await options("")
        // In Terminal itself.
        state.setChatPlace(.terminal)
        await state.settled()
        mac.words = "Fix it"
        state.begin(state.draft!)
        await state.settled()
        check(mac.handed.get().last == [TerminalApp.firstMark, "--\nFix it", "--native", "new", mac.path("shop"), large, "claude"] && mac.words.isEmpty,
              "A chat that opens in Terminal gets it as well: \(mac.handed.get())")
        state.setChatPlace(.window)
        await state.settled()
        try pageScript()
        state.setNewChats(.chat)
        await state.settled()
        check(!state.opensInTerminal, "and takes the first message where they begin in the Chat view")
        state.pickHarness("openclaw")
        await state.settled()
        check(state.opensInTerminal && !ChatSurface.offered("openclaw"), "OpenClaw has no Chat view: its page opens the terminal")
        state.settleDraft()
        state.pickHarness("claude")
        await state.settled()
        state.settleDraft()
        check(state.draft?.tool == "claude", "Back on another harness the field is there again")
        await mac.end()
    }

    /// The launcher script's part, and that of the file Terminal opens.
    private static func pageScript() throws {
        func run(_ words: String, _ environment: [String: String] = [:]) throws -> String {
            let process = Process(), out = Pipe()
            process.executableURL = URL(fileURLWithPath: "/bin/bash")
            process.arguments = ["-c", words]
            process.environment = ["PATH": "/usr/bin:/bin"].merging(environment) { $1 }
            process.currentDirectoryURL = URL(fileURLWithPath: fm.currentDirectoryPath)
            process.standardOutput = out
            try process.run()
            process.waitUntilExit()
            return String(decoding: out.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        }
        let show = #"eval "$(sed -n '/^first_words() {/,/^}/p' Shellstar.command)"; first_words "$MODE"; printf '%s|' "${#FIRST_WORDS[@]}" "${FIRST_WORDS[@]}" "${SHELLSTAR_FIRST_MESSAGE-unset}""#
        let message = "-x \"a\"\n`b` $HOME\n", variable = ChatLaunch.firstVariable
        check(try run(show, ["MODE": "new", "PIPED": "0", variable: "--\n" + message]) == "2|--|" + message + "|unset|", "The launcher script gives a new chat the message as its last word, whatever is in it")
        check(try run(show, ["MODE": "new", "PIPED": "0", variable: "--prompt=\n" + message]) == "1|--prompt=" + message + "|unset|", "or in one word with the harness's option")
        for (mode, piped, value) in [("resume", "0", "--\nHi"), ("new", "1", "--\nHi"), ("new", "0", "--"), ("new", "0", "--\n"), ("new", "0", "rm -rf\nHi")] {
            check(try run(show, ["MODE": mode, "PIPED": piped, variable: value]).hasPrefix("0|") , "and none to one that goes on, that runs on pipes, or where the word is not the app's own: \(mode) \(value.debugDescription)")
        }
        let file = fm.temporaryDirectory.appendingPathComponent("shellstar-first-" + UUID().uuidString)
        scratch.append(file)
        try TerminalApp.command(script: "/bin/bash", args: ["-c", "printf %s \"$\(variable)\""], first: "--\nit's `x`\n$HOME").write(to: file, atomically: true, encoding: .utf8)
        check(try run("/bin/bash '\(file.path)'") == "--\nit's `x`\n$HOME", "The file that Terminal opens hands it on as it was written")
    }

    /// The page of the chats without a project, whose folder is the app's own.
    private static func pageLoose(_ root: URL) async throws {
        let mac = try await PageMac(root, "page-loose", projects: ["shop"]), state = mac.state
        setenv(LooseChats.variable, root.appendingPathComponent("page-loose/Chats").path, 1)
        defer { setenv(LooseChats.variable, root.appendingPathComponent("loose-chats").path, 1) }
        let folder = try LooseChats.prepare()
        state.choose(folder)
        await state.settled()
        state.settleDraft()
        check(state.draft?.folder == folder && state.draft?.conversation?.hint("Claude Code") == "Ask anything" && ChatOpening.title(folder) == "New chat" && ChatOpening.title("/tmp/shop") == "New chat in shop",
              "The page of the chats without a project asks for a question, not for a task")
        check(ProjectSetting.all(state).map(\.kind) == [.fence, .network, .options], "Its tray has no instructions and no check of a project: there is none for them to be about")
        func online() -> ProjectSetting? { ProjectSetting.all(state).first { $0.kind == .network } }
        check(online()?.text == "Internet allowed" && online()?.set == false && !state.newSwitches(in: folder).blocked, "What these chats can reach is said there too")
        let before = state.network.policy
        state.setFirstBlock(true)
        check(online()?.text == "Internet blocked" && online()?.set == true && state.newSwitches(in: folder).blocked, "With Block Internet in New Chats it says so before the first of them begins")
        state.networks.save(folder) { $0.blocked = false }
        check(online()?.text == "Internet allowed" && !state.newSwitches(in: folder).blocked && state.newSwitches(in: "/tmp/shop").blocked, "Its own switch is for these chats alone")
        state.networks.save(folder) { $0.blocked = nil }
        state.setNetworkPolicy(before, saysNewChats: true)
        check(!ProjectPage.lists(state, folder), "Without a chat there is no heading over nothing")
        // No model is chosen there yet: Return takes the one that a first chat takes, and asks for none.
        try fm.removeItem(atPath: folder)
        mac.words = "What is a monad?"
        state.begin(state.draft!)
        await state.settled()
        check(await soon { await mac.engines.first?.asked.contains("send What is a monad?") == true } && fm.fileExists(atPath: folder) && state.terminals.shown?.folder == folder
              && state.screen == .projects && state.terminals.shown?.model == large,
              "A chat begins there with what was written, and the folder is made again when it is gone")
        await mac.end()
    }

    // MARK: The list

    private static func pageChats(_ root: URL) async throws {
        func chat(_ title: String, _ phase: OpenChat.Phase = .running, call: ChatCall? = nil, activity: ChatActivity? = nil, trouble: ChatCall? = nil) -> OpenChat {
            OpenChat.still(folder: "/tmp/shop", model: large, phase: phase, title: title, attention: call != nil, call: call, activity: activity, trouble: trouble)
        }
        let idle = chat("Idle"), works = chat("Works", activity: .working), over = chat("Over", .ended(0)), waits = chat("Waits", call: ChatCall(headline: "Claude Code asks for permission", text: "npm install"))
        func names(_ entries: [ProjectChats.Entry]) -> [String] {
            entries.map { switch $0 { case .open(let chat, _): SidebarWords.title(chat); case .earlier(let chat): chat.id } }
        }
        let shown = ProjectChats.entries(open: [idle, over, works, waits], earlier: sample, most: 6)
        check(names(shown.shown).prefix(2) == ["Waits", "Works"] && shown.shown.count == 6 && shown.more == (sample.count > 2), "What asks stands first, then what is at work: \(names(shown.shown))")
        let same = OpenChat.still(folder: "/tmp/shop", model: large, phase: .running, title: "Fix the login redirect loop")
        same.note(session: sample[1].id)
        let mixed = ProjectChats.entries(open: [same], earlier: sample)
        check(names(mixed.shown).filter { $0 == "Fix the login redirect loop" }.count == 1 && !names(mixed.shown).contains(sample[1].id) && mixed.more == (sample.count > 5) && !ProjectChats.entries(open: [same], earlier: [sample[1]]).more,
              "A chat that is open is not listed a second time among the earlier ones")
        check(names(mixed.shown).first == sample[0].id, "and stands by when it was last used: \(names(mixed.shown))")
        check(ProjectChats.entries(open: [], earlier: sample).shown.count == min(5, sample.count), "At most five are on the page")
        var kept = sample
        kept[3].pinned = true
        check(names(ProjectChats.entries(open: [works, idle], earlier: kept, most: 6, pinned: { $0 === idle }).shown).prefix(4) == ["Works", "Idle", kept[3].id, sample[0].id],
              "What is pinned stands after what is at work and before the others, open or not: \(names(ProjectChats.entries(open: [works, idle], earlier: kept, most: 6, pinned: { $0 === idle }).shown))")

        // How long ago each was goes on by itself, with nothing else that changes.
        let mac = try await PageMac(root, "page-ages", projects: ["shop"]), page = mac.state
        mac.open("shop")
        _ = await soon { !page.readingChats }
        for _ in 0 ..< 60 { _ = await Histories.reading {} }
        page.chats = [Chat(id: sample[0].id, title: "A moment ago", time: Date().addingTimeInterval(-58))]
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 600, height: 200), styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(rootView: ProjectChats(state: page, every: 0.1))
        enhancedAccessibility(true)
        func ages() -> [String] { window.contentView?.layoutSubtreeIfNeeded(); return elements(window).map(\.text).filter { $0.contains("A moment ago") } }
        _ = await soon(.seconds(1)) { ages().contains { $0.contains("now") } }
        let first = ages()
        check(first.contains { $0.contains("now") } && !first.contains { $0.contains("1 min") }, "A chat of a moment ago says so: \(first)")
        check(await soon(.seconds(15)) { ages().contains { $0.contains("1 min") } }, "and a minute old it says that, while the page is just open: \(ages())")
        enhancedAccessibility(false)
        window.contentView = nil
        window.close()
        await mac.end()

        // The second line.
        check(ProjectChats.note(waits)?.text == SidebarWords.ask(waits) && ProjectChats.note(works)?.text == "Working", "Under the title stands what it asks, or that it is at work")
        check(ProjectChats.note(idle) == nil, "and nothing where nothing is known")
        check(ProjectChats.count(26) == "26 files" && ProjectChats.count(1) == "1 file" && ProjectChats.count(0) == nil && ProjectChats.count(2_001) == "2,001 files", "how many files the chat changed, where it did")
        var said = sample[0]
        said.said = "Added the field and its check."
        check(ProjectChats.note(idle, said)?.text == "Added the field and its check.", "else the last thing its harness said")
        check(Sessions.line("\n```swift\n## **Done**: `total.ts` rounds once.\nMore") == "swift" || Sessions.line("## **Done**: `total.ts` rounds once.\nMore") == "Done: total.ts rounds once.", "in a line without Markdown's marks")
        check(Sessions.line("- one\n- two") == "one" && Sessions.line("---\n") == nil && Sessions.line("") == nil, "A list's first item, and nothing for a rule alone")
    }

    // MARK: Where the chat works, and where the page stands

    private static func pagePlace(_ root: URL) async throws {
        for (words, name) in [("Fix the total when two codes are used.", "fix-total-two-codes"), ("Please add a discount code", "add-discount-code"), ("/review the cart", "review-cart"),
                              ("Look at @src/cart/total.ts and round once", "look-total-round-once"), ("Popravi košarico, če sta dve kodi", "popravi-kosarico-ce-sta"),
                              ("Don't show it", "dont-show"), ("the", "the")] {
            let found = BranchWords.name(words)
            check(found == (words.hasPrefix("/review") ? "cart" : name), "A branch named after the words: \(words) is \(found ?? "nothing")")
        }
        // What is chosen otherwise than usual is said in a blue that can be read on either page.
        for (look, page) in [(NSAppearance.Name.aqua, UInt32(0xFFFFFF)), (.darkAqua, 0x1E1E1E)] {
            var ink = NSColor.black
            NSAppearance(named: look)!.performAsCurrentDrawingAppearance { ink = ChatInk.chosenColor.usingColorSpace(.sRGB)! }
            let drawn = [ink.redComponent, ink.greenComponent, ink.blueComponent].reduce(UInt32(0)) { $0 << 8 | UInt32(($1 * 255).rounded()) }
            check(TerminalTheme.contrast(drawn, page) >= 4.5, "New worktree reads at 4.5 to 1 or more: \(look.rawValue) \(TerminalTheme.contrast(drawn, page))")
        }
        check(BranchWords.name("") == nil && BranchWords.name("?!") == nil && BranchWords.name("\n\n  ") == nil, "and none where there are no words to go by")
        check(BranchWords.name(String(repeating: "internationalisation ", count: 9)).map { $0.count <= BranchWords.longest && Git.names(branch: $0) } == true, "It stays short, and git takes it")

        let mac = try await PageMac(root, "page-place", projects: ["shop"]), state = mac.state
        let shop = mac.path("shop"), tree = mac.path("shop-totals")
        try fm.createDirectory(atPath: tree, withIntermediateDirectories: true)
        mac.repositories.set([shop, tree])
        mac.trees.set([ProjectTree(path: tree, branch: "totals")])
        mac.changes.set(2)
        mac.open("shop")
        state.inspect()
        await state.settled()
        _ = await soon { state.repository?.changes == 2 }
        check(state.place == .here && state.branchToCome == nil, "A chat works in the project's folder unless something else is chosen")
        // A chat whose first message waits for its harness to start is called by that.
        state.draft?.conversation?.queued = [ChatQueuedMessage(text: "\nRound the total once\nand test it")]
        check(state.draft.map(SidebarWords.title) == "Round the total once", "A chat that waits for its harness is called by its first message: \(state.draft.map(SidebarWords.title) ?? "-")")
        state.draft?.conversation?.queued = []
        await state.lookAtTrees()
        check(state.drafts.trees[shop] == [ProjectTree(path: tree, branch: "totals", changes: 2)] && state.goesOn(in: state.drafts.trees[shop]![0]) == "No open chat · 2 changes",
              "The worktrees that are there are known, and what is not committed in each: \(state.drafts.trees)")
        // A new one, named from the words, and nothing made before the message goes.
        mac.words = "Fix the total when two codes are used."
        state.perform(.worktreeChat)
        check(state.place.isNew && state.screen == .projects && state.branchToCome == "fix-total-two-codes" && mac.started.get() == 0 && !state.worktreeBusy,
              "New Chat in a New Worktree names it after what is written, and makes nothing yet")
        mac.words = "Round the total once"
        check(state.branchToCome == "round-total-once", "The name follows the words")
        state.show(.worktree)
        check(state.worktreeDraft == "round-total-once" && state.worktreePlan != nil, "The sheet begins with that name")
        state.worktreeDraft = "rounding"
        state.nameWorktree()
        mac.words = "Something else"
        check(state.branchToCome == "rounding" && state.place == .new(name: "rounding", spare: Git.suggestion()) || state.branchToCome == "rounding", "and one of the person's own stays")
        state.place = .here
        check(state.place == .here && state.drafts.places.isEmpty, "This folder takes it back")
        // The folder's own branch.
        check(state.branchHeld == nil, "With nothing at work in the folder its branch can change")
        state.changeBranch("topic")
        state.begin(state.draft!)
        check(state.worktreeBusy && state.terminals.chats.isEmpty && mac.words == "Something else", "While git is at it nothing else begins")
        check(await soon { !state.worktreeBusy } && mac.moved.get() == [shop + " topic"] && state.worktreeFault.isEmpty, "The folder changes to the branch that was chosen")
        state.changeBranch("stuck")
        check(await soon { !state.worktreeBusy } && state.worktreeFault == "git: fatal: stuck", "and what git refuses is said under the field")
        // Into one that is there: with the words, and with the harness and the model that the page says.
        state.place = .tree(tree)
        state.changeBranch("topic")
        check(!state.worktreeBusy && mac.moved.get().count == 2 && state.gitHere == nil, "With another worktree chosen neither the branch nor a commit of the project's own folder is offered: \(mac.moved.get())")
        mac.words = "Go on with the totals"
        state.begin(state.draft!)
        check(await soon { await mac.engines.first?.asked.contains("send Go on with the totals") == true } && state.terminals.shown?.folder == tree && state.terminals.chats.count == 1,
              "A chat in a worktree that is there begins in it: \(state.terminals.shown?.folder ?? "-")")
        check(state.store.assignments()[tree] == large && state.drafts.places.isEmpty, "on the page's model, and the next one works in the project's folder again")
        // New Chat from that chat is the project's page too, and stays in the worktree.
        await mac.engines.first?.say(.turnEnded(.endTurn, usage: nil))
        _ = await soon { state.terminals.shown?.conversation?.busy == false }
        check(state.terminals.shown.flatMap { ProjectChats.used($0, nil) }.map { abs($0.timeIntervalSinceNow) < 60 } == true, "A chat of a worktree, of which this folder has no record, says when it was used all the same")
        state.newChat(in: Project(path: tree))
        check(state.terminals.shown == nil && state.terminals.chats.count == 1, "New Chat begins none by itself")
        // git names a worktree by its real path, and the list here by the one it was opened with.
        mac.open("shop")
        state.place = .tree(tree)
        mac.trees.set([ProjectTree(path: SidebarWorktree.realPath(tree), branch: "totals")])
        await state.lookAtTrees()
        check(SidebarWorktree.realPath(tree) != tree && state.drafts.trees[shop]?.map(\.path) == [tree] && state.place == .tree(tree) && state.goesOn(in: state.drafts.trees[shop]![0]).hasPrefix("Go on with the totals"),
              "A worktree is known again by whichever path it has here: \(state.drafts.trees[shop] ?? [])")
        // One whose folder went while it was chosen.
        mac.open("shop")
        state.place = .tree(mac.path("gone"))
        mac.words = "Stay"
        state.begin(state.draft!)
        await state.settled()
        check(!state.worktreeFault.isEmpty && mac.words == "Stay" && state.terminals.chats.count == 1, "Where the worktree has gone that is said, and the words stay: \(state.worktreeFault)")
        mac.trees.set([])
        await state.lookAtTrees()
        check(state.place == .here, "and the next look takes the choice back")
        await mac.end()
    }

    /// The page stands in the middle, a little above it, and moves for nothing.
    private static func pageStands(_ root: URL) async throws {
        check(ProjectPage.over(1000) == 260 && ProjectPage.over(700) == 182 && ProjectPage.over(600) == 90 && ProjectPage.over(520) == ProjectPage.least && ProjectPage.over(300) == ProjectPage.least,
              "The room over the title is a share of the window, and gives way in a low one")
        let mac = try await PageMac(root, "page-stands", projects: ["shop"]), state = mac.state
        mac.repositories.set([mac.path("shop")])
        mac.open("shop")
        let host = NSHostingView(rootView: ProjectDetail(state: state))
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1200, height: 900), styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = host
        defer { window.contentView = nil; window.close() }
        func field() -> NSRect? {
            func look(_ view: NSView) -> NSTextField? { (view as? NSTextField).flatMap { $0.isEditable ? $0 : nil } ?? view.subviews.lazy.compactMap(look).first }
            host.layoutSubtreeIfNeeded()
            return look(host).map { $0.convert($0.bounds, to: host) }
        }
        func settle() async { for _ in 0 ..< 12 { host.layoutSubtreeIfNeeded(); try? await Task.sleep(for: .milliseconds(25)) } }
        _ = await soon { field() != nil }
        await settle()
        guard let first = field() else { return check(false, "The page has its field") }
        check(abs(first.midX - 600) < 1 && first.width > 740 && first.width <= ProjectPage.width, "The field is in the middle, as wide as it may be: \(first)")
        // Chats that have been read, a worktree that failed, more chats, an update: nothing moves the field.
        state.chats = sample
        await settle()
        let read = field()
        state.worktreeFault = "git: fatal: nope"
        await settle()
        let fault = field()
        state.worktreeFault = ""
        state.place = .new(name: nil, spare: "chat-1")
        await settle()
        let placed = field()
        check([read, fault, placed].allSatisfy { $0.map { abs($0.minY - first.minY) < 0.5 && abs($0.minX - first.minX) < 0.5 } == true }, "Nothing that comes under it moves it: \([read, fault, placed].map { $0?.minY ?? -1 }) from \(first.minY)")
        // Words that wrap make it taller, downwards.
        mac.words = String(repeating: "round the total once and not each line of the cart ", count: 9)
        await settle()
        let grown = field()
        check(grown.map { abs($0.minY - first.minY) < 0.5 && $0.height > first.height + 10 } == true, "Words that wrap make it grow downwards: \(grown?.height ?? 0) from \(first.height)")
        // A narrow window and a low one.
        for size in [CGSize(width: 440, height: 420), CGSize(width: 640, height: 500)] {
            window.setContentSize(size)
            await settle()
            let now = field()
            check(now.map { $0.minX >= 24 && $0.maxX <= size.width - 24 } == true, "At \(Int(size.width)) points nothing is cut at the sides: \(now ?? .zero)")
        }
        await mac.end()
    }
}

// MARK: Pictures

extension Tests {
    /// The page in its states, in the window: build/Preview-Page-<name>-<Light or Dark>.png, and its panels alone.
    static func renderProjectPage(_ state: PickerState, _ suffix: String, render: (AnyView, String, CGSize) throws -> Void) throws {
        let shop = state.projects.first { $0.path.hasSuffix("/coffee-store") }!.path, before = (state.path, state.chats, state.catalog)
        let saved = state.saved, speeds = state.speeds
        defer { (state.path, state.chats, state.catalog) = before; state.saved = saved; state.speeds = speeds; state.uses[shop] = nil }
        // Something to explain and to test, in the pictures' own home.
        try #"{"scripts":{"test":"vitest"}}"#.write(toFile: shop + "/package.json", atomically: true, encoding: .utf8)
        try "# Coffee store\n\nRun npm test before you are done.\n".write(toFile: shop + "/AGENTS.md", atomically: true, encoding: .utf8)
        state.path = shop
        state.saved[shop] = large
        func settle(_ time: TimeInterval = 0.4) { RunLoop.current.run(until: Date(timeIntervalSinceNow: time)) }
        settle(1)
        func still(_ title: String, _ tool: String = "claude", in folder: String? = nil, attention: Bool = false, call: ChatCall? = nil, activity: ChatActivity? = nil, trouble: ChatCall? = nil,
                   phase: OpenChat.Phase = .running) -> OpenChat {
            OpenChat.still(folder: folder ?? shop, model: large, tool: tool, mode: .resume, phase: phase, title: title, attention: attention, call: call, activity: activity, trouble: trouble)
        }
        // A worktree as git leaves one: its folder names its data, and that the repository's.
        let tree = shop + "-worktrees/coffee-store-cart-signals", data = shop + "/.git/worktrees/cart-signals"
        for folder in [tree, data] { try fm.createDirectory(atPath: folder, withIntermediateDirectories: true) }
        defer { for path in [shop + "-worktrees", shop + "/.git"] { try? fm.removeItem(atPath: path) } }
        for (path, text) in [(tree + "/.git", "gitdir: " + data), (data + "/HEAD", "ref: refs/heads/cart-signals"), (data + "/commondir", "../.."), (data + "/gitdir", tree + "/.git"),
                             (shop + "/.git/HEAD", "ref: refs/heads/main")] { try (text + "\n").write(toFile: path, atomically: true, encoding: .utf8) }
        let open = [still("Move the cart to signals", "pi", in: tree, activity: .working),
                    still("Write tests for the cart", "codex", trouble: ChatCall(headline: "Codex stopped", text: "exit code 1"), phase: .ended(1)),
                    still("An expired code still takes money off", attention: true, call: ChatCall(headline: "Claude Code asks for permission", text: "approve Bash: npm install"))]
        let kept: [(title: String, tool: String, ago: Double, said: String?)] = [
            ("Fix the login redirect loop", "claude", 10_900, "The guard ran before the session was there. It waits for it now."), ("Explain the build script", "pi", 90_000, nil),
            ("Sort the menu by price", "claude", 180_000, "The menu goes by price, and by name within one."), ("Write tests for the model catalog", "codex", 270_000, nil),
            ("Why is the cart slow on phones?", "claude", 350_000, nil), ("Rename the shop’s routes", "qwen", 520_000, nil)]
        let earlier = kept.map {
            Chat(id: UUID().uuidString.lowercased(), title: $0.title, time: Date(timeIntervalSinceNow: -$0.ago), model: large, branch: "", tokens: 9000, harness: $0.tool, said: $0.said)
        }
        let more = (0 ..< 18).map { Chat(id: UUID().uuidString.lowercased(), title: "Older \($0)", time: Date(timeIntervalSinceNow: -900_000), model: large, branch: "", tokens: 100) }
        let root = AnyView(PickerView(state: state).environment(\.appearsActive, true))
        var listed: [Chat] = [] { didSet { pageRecords.set(listed); state.chats = listed } }
        defer { pageRecords.set(nil) }
        func page(_ name: String, _ size: CGSize = LauncherLayout.standard) throws {
            settle()
            // Not what the window has read meanwhile for a chat that went.
            state.chats = listed
            try render(root, "Page-" + name + "-" + suffix, size)
        }

        for chat in open { state.terminals.add(chat) }
        state.terminals.show(nil)
        listed = earlier + more
        state.drafts.trees[shop] = [ProjectTree(path: tree, branch: "cart-signals", changes: 3)]
        try page("Full")
        try page("Smallest", LauncherLayout.minimum)
        try page("Narrow", CGSize(width: 640, height: 700))
        try page("1000", CGSize(width: 1000, height: 760))
        try page("Wide", CGSize(width: 1720, height: 1080))
        state.settleDraft()
        state.draft?.conversation?.draft = "Fix the total when two codes are used."
        state.place = .new(name: nil, spare: "chat")
        try page("Worktree")
        try page("Worktree1000", CGSize(width: 1000, height: 760))
        state.place = .here
        state.worktreeFault = "git: fatal: a branch named fix-total-two-codes is there already"
        try page("WorktreeFault")
        state.worktreeFault = ""
        state.settleDraft()
        state.draft?.conversation?.draft = "The cart rounds each line. Round the total instead, and add a test."
        try page("Written")
        state.draft?.conversation?.draft = "/"
        try page("Commands")
        state.draft?.conversation?.draft = ""
        state.draft?.conversation?.attachments = []
        // One thing after another that is wrong.
        let whole = state.catalog
        state.catalog = Catalog(state: .offline)
        try page("Stopped")
        state.catalog = whole
        state.saved[shop] = "Qwen4-35B-A3B-Dflash2"
        try page("NotLoaded")
        state.saved[shop] = "mini"
        try page("TooSmall")
        state.saved[shop] = large
        state.setNewChats(.terminal)
        settle()
        try page("Terminal")
        state.setNewChats(.chat)
        settle()
        for chat in open { state.terminals.close(chat) }
        settle()
        listed = []
        try page("New")

        // The panels, which macOS does not draw off screen where they hang.
        func alone(_ name: String, _ view: some View, _ width: CGFloat? = nil) throws {
            let whole = view.background(ChatLift.ground, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(ChatLift.edge)).padding(24)
                .background(ChatColumn.tone(NSColor(white: 0.945, alpha: 1), NSColor(white: 0.075, alpha: 1))).environment(\.appearsActive, true)
            try render(AnyView(whole), "PagePanel-" + name + "-" + suffix, NSHostingView(rootView: whole).fittingSize)
        }
        state.chats = earlier
        try alone("Harness", HarnessPanel(state: state, panels: state.drafts.panels))
        state.drafts.panels.more = true
        try alone("Harness-More", HarnessPanel(state: state, panels: state.drafts.panels))
        state.drafts.panels.more = false
        try alone("Model", ModelPanel(state: state, chat: nil, conversation: state.draft?.conversation, panels: state.drafts.panels))
        if let conversation = state.draft?.conversation { try alone("Effort", EffortPanel(state: state, chat: nil, conversation: conversation, panels: state.drafts.panels)) }
        state.chats = []
    }
}
