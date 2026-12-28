import AppKit
import SQLite3
import SwiftUI

// A name of the person's own, a pin and hiding, on the chats of every harness: that they are in every list and in no harness's
// file, that the harness's own name comes back, and what becomes of the record. SHELLSTAR_TEST_ONLY=labels runs these alone.

/// A window on a made-up home with the records of all ten harnesses (`SearchWorld`). Nothing in it can start a harness.
@MainActor final class LabelDesk {
    let world: SearchWorld, state: PickerState, store: Store
    /// What was handed to Terminal, in a window whose chats open there.
    let handed = Shared<[[String]]>([])
    /// How often an engine was asked for, and the ones that were given.
    let started = Shared(0)
    var engines: [FakeChatEngine] = []
    /// Whether an engine may be given at all.
    var runs = false

    init(_ temp: URL, _ name: String, fill: Bool = true, patience: Duration = .seconds(2)) async throws {
        world = try SearchWorld(temp, "labels-" + name)
        if fill { try Tests.searchFill(world) }
        let places = world.places, acp = places.acp
        store = Store(world.root.appendingPathComponent("settings"), patience: patience)
        try fm.createDirectory(at: store.dir, withIntermediateDirectories: true)
        try fm.createDirectory(atPath: world.root.path + "/recorded", withIntermediateDirectories: true)
        for (index, folder) in [world.shop, world.notes, SearchWorld.live].enumerated() {
            try store.record(folder, time: 1000 - index, limit: 50)
            try store.assign(folder, model: Tests.large)
        }
        let result = try Catalog.parse(Tests.list, tool: "claude", settings: LocalSettings(), defaultID: Tests.large)
        var services = Tests.inert
        // Each harness's own list, in this home.
        services.history = { tool, folder in
            switch tool {
            case "codex": CodexStore.list(for: folder, in: places.codex)
            case "pi": PiStore.pi.list(for: folder, in: places.pi)
            case "omp": PiStore.omp.list(for: folder, in: acp.omp, home: places.home)
            case "qwen": QwenStore.list(for: folder, in: acp.qwen)
            case "copilot": CopilotStore.list(for: folder, in: acp.copilot)
            case "vibe": VibeStore.list(for: folder, in: acp.vibe)
            case "hermes": HermesStore.list(for: folder, at: acp.hermes)
            case "goose": GooseStore.list(for: folder, at: acp.goose)
            case "opencode": OpenCodeStore.list(for: folder, at: acp.opencode)
            default: []
            }
        }
        services.harnesses = { _, _ in Harness.known }
        state = PickerState(store: store, handoff: { [handed] args in handed.update { $0.append(args) } }, chats: { Sessions.list(for: $0, in: places.claude) },
                            fetch: { _, _ in result }, services: services)
        state.catalog = result
        state.quit = {}
        state.stillThere = { ViewChatPresence.of($0, places: ViewChatPresence.Places(claude: places.claude, codex: places.codex, pi: places.pi, acp: acp)) }
        state.roll = ChatRoll(places: places)
        let terminals = state.terminals
        terminals.effects = ChatEffects(active: { false }, bounce: {}, badge: { _ in }, bell: { _ in })
        terminals.chatMode.engine = { [weak self, started] chat, _ in
            started.update { $0 += 1 }
            guard let self, self.runs else { throw ChatEngineError.unsupported("start in a check") }
            let made = FakeChatEngine(harness: chat.tool)
            self.engines.append(made)
            return made
        }
        terminals.chatMode.history = { harness, folder, session in
            ["claude", "codex"].contains(harness) ? ChatHistory.read(harness: harness, folder: folder, session: session, claude: places.claude, codex: places.codex, pictures: nil)
                : harness == "pi" ? nil : AcpHistory.read(harness: harness, session: session, folder: folder, places: acp)
        }
        terminals.chatMode.recorded = { _, _, _ in true }
        state.reload()
        await state.settled()
        await state.survey()
        state.catalog = result
    }
    /// The search inside chats, with an index of this home.
    func searches() async -> Bool {
        guard let defaults = LooseDefaults(suiteName: nil) else { return false }
        state.inside = ChatSearch(folder: world.index, places: world.places, defaults: defaults, pause: .zero, free: { _ in .max })
        state.beginSearch()
        state.inside.turnOn()
        return await soon { self.state.inside.standing.made }
    }
    func soon(_ limit: Duration = .seconds(30), _ done: () async -> Bool) async -> Bool {
        let end = ContinuousClock.now + limit
        while await !done() {
            if ContinuousClock.now >= end { return false }
            try? await Task.sleep(for: .milliseconds(5))
        }
        return true
    }
    /// A project's page, with its earlier chats read.
    func open(_ folder: String) async {
        state.select(state.projects.first { $0.path == folder }!)
        _ = await soon { !self.state.readingChats }
        await read()
        await state.settled()
    }
    /// A list that is read again says nothing of it: each harness's is read in its turn, on one queue.
    func read() async { for _ in 0 ..< 60 { _ = await Histories.reading {}; await Task.yield() } }
    func roll() async { state.beginSearch(); state.roll.look(again: true); await state.roll.settled() }
    func note(_ chat: Chat, in folder: String) -> NotedChat { NotedChat(chat, folder: folder) }
    /// Every file below the harnesses' folders, by its path, with its bytes.
    func bytes() -> [String: Data] {
        var all: [String: Data] = [:]
        let home = world.root.appendingPathComponent("home")
        for case let url as URL in fm.enumerator(at: home, includingPropertiesForKeys: nil) ?? .init() { if let data = try? Data(contentsOf: url) { all[url.path] = data } }
        return all
    }
    func end() async {
        for chat in state.terminals.chats { state.terminals.close(chat) }
        state.inside.quit()
        await state.settled()
    }
}

extension Tests {
    static func chatLabels(_ temp: URL) async throws {
        try labelRecord(temp)
        try await labelLists(temp)
        try await labelNames(temp)
        try await labelContinue(temp)
        try await labelGone(temp)
        try await labelAway(temp)
        try await labelFails(temp)
    }

    // MARK: The record

    private static func labelRecord(_ temp: URL) throws {
        let store = Store(temp.appendingPathComponent("labels-record")), file = store.file(Store.chatLabels), aside = store.file(Store.chatLabelsUnread)
        let time = Date(timeIntervalSince1970: 1_798_000_000)
        let one = ChatLabel(harness: "claude", session: SearchWorld.id(1), folder: "/tmp/shop", name: "Rounding: the rule we keep", pinned: true, time: time)
        let two = ChatLabel(harness: "vibe", session: SearchWorld.id(2), folder: "/tmp/shop", hidden: true, time: time.addingTimeInterval(5))
        check(store.chatLabels() == ([], false), "labels: without a record nothing is noted, and nothing is said")
        try store.record(chatLabels: [one, two])
        let mode = (try fm.attributesOfItem(atPath: file.path)[.posixPermissions] as? NSNumber)?.intValue
        check(store.chatLabels() == ([two, one], false) && mode == 0o600, "labels: what is noted is read again, and only this account may read it: \(String(mode ?? 0, radix: 8))")
        let text = String(decoding: try Data(contentsOf: file), as: UTF8.self)
        check(text.contains(#""name":"Rounding: the rule we keep""#) && text.contains(#""pinned":true"#), "labels: in words a person can read: \(text)")
        // Entries the app could not have written are passed over, and the others stay.
        let odd = """
            [{"harness":"claude","session":"\(SearchWorld.id(3))","folder":"/tmp/shop","name":"Kept","time":"2026-12-28T01:40:00Z"},
             {"harness":"claude","session":"../../etc","folder":"/tmp/shop","name":"A path","time":"2026-12-28T01:40:00Z"},
             {"harness":"claude","session":"\(SearchWorld.id(4))","folder":"relative","name":"No whole path","time":"2026-12-28T01:40:00Z"},
             {"harness":"claude","session":"\(SearchWorld.id(5))","folder":"/tmp/shop","time":"2026-12-28T01:40:00Z"},
             {"harness":"claude","session":"\(SearchWorld.id(6))","folder":"/tmp/shop","name":"Two\\nlines","time":"2026-12-28T01:40:00Z"}, 7, {}]
            """
        try Data(odd.utf8).write(to: file)
        check(store.chatLabels().list.map(\.name) == ["Kept"] && !fm.fileExists(atPath: aside.path), "labels: an entry the app could not have written is passed over: \(store.chatLabels().list)")
        // One that can't be read at all is put aside, and not written over.
        for (bad, what) in [(Data("not a list".utf8), "is no list"), (Data(repeating: 0x20, count: Store.chatLabelsRead + 1), "is too large")] {
            try bad.write(to: file)
            let read = store.chatLabels()
            check(read == ([], true) && !fm.fileExists(atPath: file.path) && (try? Data(contentsOf: aside)) == bad, "labels: a record that \(what) is put aside whole")
            try store.record(chatLabels: [one])
            check((try? Data(contentsOf: aside)) == bad && store.chatLabels() == ([one], false), "labels: and stays there when a new one is written")
        }
        try store.record(chatLabels: [])
        check(!fm.fileExists(atPath: file.path), "labels: with nothing noted there is no file")
        let many = (0 ... Store.mostChatLabels).map { ChatLabel(harness: "pi", session: "s\($0)", folder: "/tmp/shop", pinned: true, time: time) }
        try store.record(chatLabels: Array(many.dropLast()))
        var refused = false
        do { try store.record(chatLabels: many) } catch Store.LabelFault.full { refused = true }
        check(refused && store.chatLabels().list.count == Store.mostChatLabels, "labels: one more than 5,000 is refused, and none is dropped for it")
        let long = (0 ..< 4_000).map { ChatLabel(harness: "pi", session: "s\($0)", folder: "/tmp/" + String(repeating: "f", count: 900), name: String(repeating: "ž", count: 300), time: time) }
        refused = false
        do { try store.record(chatLabels: long) } catch Store.LabelFault.full { refused = true }
        check(refused && store.chatLabels().list.count == Store.mostChatLabels, "labels: nor is more written than is read")
        check(ChatLabel.tidy("  Two\nlines\u{202E} ") == "Two lines" && ChatLabel.tidy(" \n") == nil && ChatLabel.tidy(String(repeating: "x", count: 400))?.count == 300, "labels: a name is one line of plain text")
    }

    // MARK: In every list, and in no harness's file

    private static func labelLists(_ temp: URL) async throws {
        let desk = try await LabelDesk(temp, "lists"), state = desk.state, world = desk.world
        check(await desk.searches(), "labels: the search inside chats has its index")
        let before = desk.bytes()
        check(before.count > 12, "labels: the made-up home has the files of all harnesses: \(before.count)")
        // One chat of each of the ten harnesses gets a name, and a pin, and is hidden.
        var all: [(chat: Chat, folder: String)] = []
        for folder in [world.shop, SearchWorld.live] {
            await desk.open(folder)
            all += state.chats.map { ($0, folder) }
        }
        check(Set(all.map(\.chat.harness)) == Histories.readable, "labels: a chat of each of the ten harnesses is in a list: \(all.map(\.chat.harness).sorted())")
        for (chat, folder) in all {
            state.setName("My \(chat.harness)", of: desk.note(chat, in: folder))
            state.pin(desk.note(chat, in: folder), true)
        }
        await state.settled()
        let named = Dictionary(uniqueKeysWithValues: all.map { ($0.chat.key, "My \($0.chat.harness)") })
        await desk.roll()
        func rolled() -> [String: String] {
            Dictionary(state.earlierEntries().map { entry in if case .earlier(let chat, let name, _) = entry.row.what { (chat.id, name) } else { ("", "") } }) { first, _ in first }
        }
        for folder in [world.shop, SearchWorld.live] {
            await desk.open(folder)
            check(!state.chats.isEmpty && state.chats.allSatisfy { $0.name == named[$0.key] && $0.pinned && $0.title != $0.name }, "labels: the page has the names, and the harness's beside them: \(state.chats.map(\.name))")
            state.show(.chats)
            check(state.screen == .chats && Set(state.chatOptions.map(\.name)) == Set(state.chats.map(\.name)) && state.shelf.made(state).groups.map(\.title) == ["Pinned"], "labels: so has Show All: \(state.chatOptions.map(\.name))")
            state.show(.projects)
        }
        check(rolled() == named, "labels: so has Go To…: \(rolled())")
        state.search = "canned"
        check(await desk.soon { state.inside.answer?.typed == "canned" && state.inside.hits.count == 5 }, "labels: the words said are found")
        check(state.inside.hits.allSatisfy { $0.name == named[$0.id] }, "labels: and In Chats has the names: \(state.inside.hits.map(\.name))")
        let found = state.inside.answer?.chats ?? 0

        // Hidden, one is in none of them, and none counts it.
        guard let one = all.first(where: { $0.chat.harness == "vibe" }) else { return check(false, "labels: a chat of Vibe's") }
        await desk.open(one.folder)
        let count = state.chats.count
        guard let shown = state.chats.first(where: { $0.key == one.chat.key }) else { return check(false, "labels: it is on the page") }
        state.hide(desk.note(shown, in: one.folder))
        check(state.chats.count == count - 1 && !state.chats.contains { $0.key == one.chat.key }, "labels: hidden, a chat leaves the page at once")
        check(state.notice == "“My vibe” is hidden. Mistral Vibe still has it." && state.offersUndo && state.undoManager.canUndo && state.undoManager.undoActionName == "Hide Chat", "labels: a line says so, with Undo: \(state.notice)")
        check(rolled()[one.chat.key] == nil && rolled().count == named.count - 1, "labels: Go To… no longer finds it")
        state.search = ""
        state.search = "canned"
        check(await desk.soon { state.inside.answer?.typed == "canned" && state.inside.answer?.chats == found - 1 }, "labels: nor does the search inside chats, and its number is one less: \(state.inside.answer?.chats ?? -1) of \(found)")
        await state.inside.showAll()
        check(state.inside.all?.hits.isEmpty == false && state.inside.all?.hits.contains { $0.id == one.chat.key } == false, "labels: nor its Show All")
        state.inside.closeAll()
        state.search = ""
        check(ChatResumePanel.shown(sample, "claude", leaving: sample[0].id, hidden: ["claude/" + sample[2].id]).map(\.id) == [sample[1].id, sample[3].id], "labels: the /resume panel leaves out what is hidden as well")
        await desk.open(one.folder)
        state.perform(.resume)
        check(!state.chatOptions.contains { $0.key == one.chat.key } && state.shelf.made(state).hidden == 1, "labels: Show All leaves it out, and has a way to it")
        state.shelf.showsHidden = true
        let there = state.chatOptions.first { $0.key == one.chat.key }
        check(there?.hidden == true && there?.name == "My vibe" && there?.pinned == true, "labels: under Show Hidden it stands with its name and its pin")
        // Shown again.
        state.showAgain(desk.note(there!, in: one.folder))
        state.shelf.showsHidden = false
        check(state.chatOptions.contains { $0.key == one.chat.key && $0.name == "My vibe" && $0.pinned } && state.shelf.made(state).hidden == 0, "labels: Show Again puts it back as it was")
        state.show(.projects)
        check(state.chats.count == count && !state.offersUndo, "labels: on the page as well, and there is nothing left to undo")
        // Undo, by the link and by the menu.
        state.hide(desk.note(shown, in: one.folder))
        state.undo()
        check(state.chats.first { $0.key == one.chat.key }.map { $0.name == "My vibe" && $0.pinned } == true && state.notice.isEmpty, "labels: Undo brings it back with its name and its pin")
        state.hide(desk.note(shown, in: one.folder))
        state.undoManager.undo()
        check(state.chats.contains { $0.key == one.chat.key }, "labels: Edit › Undo does too")

        // Hidden all of them, and the harnesses' own files are as they were.
        for (chat, folder) in all { state.hide(desk.note(chat, in: folder)) }
        await state.settled()
        check(state.earlierEntries().isEmpty && state.chats.isEmpty, "labels: all hidden, no list has one")
        let after = desk.bytes(), changed = Set(before.keys).symmetricDifference(after.keys).union(before.filter { after[$0.key] != $0.value }.keys)
        // A look at a database may leave SQLite's own two files beside it, and changes nothing in it.
        check(changed.filter { !$0.hasSuffix("-shm") && !$0.hasSuffix("-wal") }.isEmpty, "labels: after every rename, pin and hiding each harness's files are byte for byte as before: \(changed)")
        // And again in another run of the app.
        let again = PickerState(store: desk.store, handoff: { _ in }, chats: { _ in [] }, fetch: { _, _ in Catalog(state: .offline) }, services: inert)
        check(again.labels.noted(all.map(\.chat)).allSatisfy { $0.hidden && $0.pinned && $0.name == named[$0.key] }, "labels: the next run has all of it")
        await desk.end()
    }

    // MARK: Names

    private static func labelNames(_ temp: URL) async throws {
        let desk = try await LabelDesk(temp, "names"), state = desk.state, world = desk.world
        desk.runs = true
        await desk.open(world.shop)
        guard let first = state.chats.first(where: { $0.harness == "claude" }) else { return check(false, "labels: a chat of Claude Code's") }
        let own = first.title
        state.setName("  The door\nthat sticks ", of: desk.note(first, in: world.shop))
        check(state.chats.first { $0.key == first.key }?.name == "The door that sticks", "labels: a name is one line")
        state.reopen(state.chats.first { $0.key == first.key }!)
        guard let chat = state.terminals.shown, let conversation = chat.conversation else { return check(false, "labels: it opens") }
        _ = await desk.soon { conversation.loaded }
        check(SidebarWords.title(chat) == "The door that sticks" && SidebarWords.own(chat) == "The door that sticks", "labels: open, the sidebar and the bar have the person's name: \(SidebarWords.title(chat))")
        check(SidebarWords.given(chat) == own, "labels: and the harness's own is kept apart: \(SidebarWords.given(chat) ?? "nothing")")
        // A turn, and a title that the harness gives late.
        try await conversation.send("One more thing")
        _ = await desk.soon { !desk.engines.isEmpty && chat.activity == .working }
        guard let engine = desk.engines.first else { return check(false, "labels: its engine") }
        await engine.say(.text(id: "r", "Yes."), .title("A title of its own"), .turnEnded(.endTurn, usage: nil))
        check(await desk.soon { SidebarWords.given(chat) == "A title of its own" } && SidebarWords.title(chat) == "The door that sticks", "labels: a title the harness gives later doesn't take the person's place: \(SidebarWords.title(chat))")
        state.noteViewChats()
        await state.settled()
        check(state.viewChatRecord().first { $0.session == first.id }?.title == "A title of its own", "labels: what the app writes down of the chat has the harness's name: \(state.viewChatRecord().map(\.title))")
        // Use Its Own Name.
        guard let noted = NotedChat(chat, state) else { return check(false, "labels: an open chat can be noted on") }
        check(noted.open && noted.title == "A title of its own" && noted.name == "The door that sticks", "labels: the sheet knows both names")
        check(ChatNameSheet.line("Round totals", "Claude Code") == "Shellstar keeps this name. Claude Code still shows “Round totals”.", "labels: and says who keeps which")
        // The sheet itself: what is typed over the name, then Return.
        var saved: [String?] = [], closed = 0
        let sheet = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 460, height: 200), styleMask: .titled, backing: .buffered, defer: false)
        sheet.isReleasedWhenClosed = false
        sheet.contentView = NSHostingView(rootView: ChatNameSheet(name: noted.name, chat: noted, harness: "Claude Code", close: { closed += 1 }, save: { saved.append($0) }))
        func field(_ view: NSView?) -> NSTextField? { view.flatMap { view in (view as? NSTextField).flatMap { $0.isEditable ? $0 : nil } ?? view.subviews.lazy.compactMap { field($0) }.first } }
        _ = await desk.soon { sheet.contentView?.layoutSubtreeIfNeeded(); return field(sheet.contentView) != nil }
        func key(_ letters: String, _ code: UInt16) {
            let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: sheet.windowNumber, context: nil, characters: letters, charactersIgnoringModifiers: letters, isARepeat: false, keyCode: code)!
            if code != 36 || !sheet.performKeyEquivalent(with: event) { sheet.sendEvent(event) }
        }
        if let field = field(sheet.contentView) {
            sheet.makeFirstResponder(field)
            field.currentEditor()?.selectAll(nil)
            for letter in "By hand" { key(String(letter), 0); try? await Task.sleep(for: .milliseconds(20)) }
            check(field.stringValue == "By hand", "labels: what is typed goes over the name: \(field.stringValue)")
            try? await Task.sleep(for: .milliseconds(200))
            key("\r", 36)
            _ = await desk.soon { !saved.isEmpty }
            check(saved == ["By hand"] && closed == 1, "labels: and Return in the sheet saves it: \(saved), closed \(closed)")
        } else { check(false, "labels: the sheet has a field") }
        sheet.contentView = nil
        sheet.close()
        // The line that says which chat Claude Code deletes first has the person's name for it.
        let going = ClaudeKeeping.Going(title: "Round totals", place: .init(folder: world.shop, name: "shop"), file: URL(fileURLWithPath: "/none/\(first.id).jsonl"), all: [.init(time: Date(), folder: world.shop)])
        var other = going
        other.file = URL(fileURLWithPath: "/none/\(SearchWorld.id(999)).jsonl")
        check(state.named(going).title == "The door that sticks" && state.named(other) == other, "labels: also in the warning before Claude Code deletes it: \(state.named(going).title)")
        state.setName(nil, of: noted)
        check(SidebarWords.title(chat) == "A title of its own" && state.labels.of[first.key] == nil, "labels: Use Its Own Name gives the harness's back, also after a turn: \(SidebarWords.title(chat))")
        state.setName("A title of its own", of: NotedChat(chat, state)!)
        check(state.labels.of[first.key] == nil, "labels: the harness's own name is no name of the person's")

        // Rename Chat… and /rename. Claude Code keeps the name itself.
        state.setName("Mine", of: NotedChat(chat, state)!)
        try await state.rename(chat, to: "By the bar")
        check(state.labels.of[first.key]?.name == nil && SidebarWords.title(chat) == "By the bar" && SidebarWords.given(chat) == "By the bar", "labels: /rename in Claude Code takes the record's name away, so that there is one: \(SidebarWords.title(chat))")
        // A conversation that goes on under another name of the harness's keeps what was noted on it; one that begins anew doesn't.
        state.setName("Goes along", of: NotedChat(chat, state)!)
        state.pin(NotedChat(chat, state)!, true)
        let next = SearchWorld.id(501)
        await engine.say(.session(id: next, model: nil, permission: nil))
        check(await desk.soon { chat.conversationID == next && SidebarWords.title(chat) == "Goes along" && state.pinned(chat) }, "labels: the same conversation under another name of its harness's keeps the person's: \(SidebarWords.title(chat))")
        let fresh = SearchWorld.id(502)
        await engine.say(.cleared(session: fresh))
        check(await desk.soon { chat.conversationID == fresh } && SidebarWords.title(chat) != "Goes along" && !state.pinned(chat) && state.labels.of["claude/" + next]?.name == "Goes along", "labels: after /clear it is another one, and the name stays with the old: \(SidebarWords.title(chat))")
        state.terminals.close(chat)

        // In Vibe the name was the row's alone, and lost once the chat was closed.
        await desk.open(SearchWorld.live)
        guard let vibe = state.chats.first(where: { $0.harness == "vibe" }) else { return check(false, "labels: a chat of Vibe's") }
        state.reopen(vibe)
        guard let open = state.terminals.shown, open.tool == "vibe" else { return check(false, "labels: Vibe's chat opens") }
        let asked = desk.started.get()
        try await state.rename(open, to: "Kept by Shellstar")
        check(SidebarWords.title(open) == "Kept by Shellstar" && desk.started.get() == asked, "labels: /rename in Vibe names the chat, and starts nothing for it: \(SidebarWords.title(open))")
        state.terminals.close(open)
        await desk.open(world.shop)
        await desk.open(SearchWorld.live)
        check(state.chats.first { $0.key == vibe.key }?.name == "Kept by Shellstar", "labels: and closed, the list has the name still: \(state.chats.map(\.name))")
        // Before the first message the conversation has no name of its harness's yet.
        let new = OpenChat.still(folder: world.shop, model: large, tool: "vibe", phase: .running)
        state.terminals.add(new)
        state.labels.waits("Named early", new.id)
        check(SidebarWords.title(new) == "Named early" && state.labels.of.values.allSatisfy { $0.name != "Named early" }, "labels: a chat that is named before it has a conversation shows it")
        new.note(session: SearchWorld.id(503))
        state.noteEarlyNames()
        check(SidebarWords.title(new) == "Named early" && state.labels.of["vibe/" + SearchWorld.id(503)]?.name == "Named early", "labels: and it is noted once there is one")
        await desk.end()
    }

    // MARK: Continue

    private static func labelContinue(_ temp: URL) async throws {
        let desk = try await LabelDesk(temp, "continue", fill: false), state = desk.state, world = desk.world
        for number in 1 ... 3 { try world.claude(number, [.person("Chat \(number)"), .model("Yes.")], time: 1_797_400_000 + Double(number) * 100) }
        var threads: [String] = [searchThreads]
        for number in 11 ... 12 {
            let file = world.places.codex.appendingPathComponent("sessions/2026/12/20/rollout-2026-12-20T18-00-00-\(SearchWorld.id(number)).jsonl")
            try world.write(file, #"{"timestamp":"2026-12-20T18:00:00.000Z","type":"session_meta","payload":{"id":"\#(SearchWorld.id(number))","cwd":"\#(world.shop)"}}"# + "\n", time: 1_797_400_000)
            threads.append(searchThread(SearchWorld.id(number), file.path, world.shop, "Thread \(number)", at: 1_797_400_000 + number))
        }
        sqlite3_close(database(world.places.codex.appendingPathComponent("state_5.sqlite"), threads))
        state.setChatPlace(.terminal)
        await state.settled()
        await desk.open(world.shop)
        /// What Continue hands to Terminal: the harness's own way, or a conversation by its id.
        func goesOn() async -> String {
            desk.handed.set([])
            state.notice = ""
            state.perform(.continueChat)
            _ = await desk.soon { !state.launchPending }
            await state.settled()
            return desk.handed.get().last.map { ([$0[1]] + $0.dropFirst(5)).joined(separator: " ") } ?? state.notice
        }
        func hide(_ harness: String, _ number: Int) { if let chat = state.chats.first(where: { $0.key == harness + "/" + SearchWorld.id(number) }) { state.hide(desk.note(chat, in: world.shop)) } }
        for (tool, last, before) in [("claude", 3, 2), ("codex", 12, 11)] {
            state.fallbackTool = tool
            let usual = await goesOn()
            check(usual == "continue", "labels: \(tool): with nothing hidden Continue is the harness's own way: \(usual)")
            hide(tool, last)
            let next = await goesOn()
            check(next == "resume " + SearchWorld.id(before) && state.can(.continueChat), "labels: \(tool): its newest hidden, Continue goes on with the newest that isn't, by its id: \(next)")
        }
        hide("codex", 11)
        check(!state.can(.continueChat), "labels: with all of the harness's chats hidden Continue is off")
        state.showAgain(NotedChat(Chat(id: SearchWorld.id(12), title: "Thread 12", time: .now, harness: "codex"), folder: world.shop))
        check(state.can(.continueChat), "labels: and on again with one shown")
        await desk.end()
    }

    // MARK: Gone

    private static func labelGone(_ temp: URL) async throws {
        let desk = try await LabelDesk(temp, "gone"), state = desk.state, world = desk.world
        for number in 21 ... 22 { try world.claude(number, [.person("Chat \(number)"), .model("Yes.")]) }
        await desk.open(world.shop)
        func note(_ harness: String, _ session: String) { state.note(harness, session, folder: world.shop) { $0.name = "Noted" } }
        func has(_ harness: String, _ number: Int) -> Bool { state.labels.of[harness + "/" + SearchWorld.id(number)] != nil }
        note("claude", SearchWorld.id(21)); note("claude", SearchWorld.id(22)); note("goose", "20261216_9")
        await state.settled()
        try fm.removeItem(at: world.transcript(21, world.shop))
        // Goose's database is there and can't be read: nothing is known of its conversation.
        try Data("no database".utf8).write(to: world.places.acp.goose)
        await desk.open(world.notes)
        await desk.open(world.shop)
        check(await desk.soon { !has("claude", 21) }, "labels: the notes on a chat that its harness has no longer go")
        await state.settled()
        check(has("claude", 22) && state.labels.of["goose/20261216_9"] != nil, "labels: those on one that is there stay, and those on one of which nothing can be told: \(state.labels.of.keys.sorted())")
        // The harness's folder is away, as with a disk: none of them goes.
        let claude = world.places.claude, away = claude.deletingLastPathComponent().appendingPathComponent("away")
        try fm.moveItem(at: claude, to: away)
        await desk.open(world.notes)
        await desk.open(world.shop)
        try await Task.sleep(for: .milliseconds(200))
        check(has("claude", 22), "labels: nor one whose harness's folder isn't there")
        try fm.moveItem(at: away, to: claude)
        // Taken from the history and opened again, a project has its names back.
        let project = state.projects.first { $0.path == world.shop }!
        state.edit(project, remove: true)
        await state.settled()
        state.choose(world.shop)
        await state.settled()
        _ = await desk.soon { !state.readingChats }
        check(state.chats.first { $0.id == SearchWorld.id(22) }?.name == "Noted", "labels: a project that is taken from the history and opened again has its names: \(state.chats.map(\.name))")
        await desk.end()
    }

    /// A project opened by a link to a disk, and the disk away for a while: nothing of its chats is forgotten.
    private static func labelAway(_ temp: URL) async throws {
        let desk = try await LabelDesk(temp, "away", fill: false), state = desk.state, world = desk.world
        let disk = world.root.appendingPathComponent("disk"), pulled = world.root.appendingPathComponent("pulled"), linked = world.root.path + "/code/till"
        try fm.createDirectory(at: disk.appendingPathComponent("till"), withIntermediateDirectories: true)
        try fm.createSymbolicLink(atPath: world.root.path + "/code", withDestinationPath: disk.path)
        let real = ClaudeKeeping.real(linked) ?? "", listed = SearchWorld.id(31), viewed = SearchWorld.id(32)
        try world.claude(31, [.person("Count the coins"), .model("Yes.")], in: real)
        // Begun in the Chat view: Claude Code's own list leaves it out, and only the app's record has it.
        try world.write(world.transcript(32, real), SearchWorld.claude(viewed, [.person("Round the change"), .model("Yes.")]).joined(separator: "\n").replacing("\"cli\"", with: "\"sdk-cli\"") + "\n")
        state.choose(linked)
        await state.settled()
        await desk.open(linked)
        state.reopen(Chat(id: viewed, title: "Round the change", time: Date()))
        guard let chat = state.terminals.shown else { return check(false, "labels: a chat of the Chat view") }
        check(await desk.soon { chat.conversation?.loaded == true && chat.conversation?.turns.isEmpty == false }, "labels: with its turns")
        state.noteViewChats()
        state.terminals.close(chat)
        for session in [listed, viewed] { state.note("claude", session, folder: linked) { ($0.name, $0.pinned) = ("Mine", true) } }
        let copy = state.copies.folder(linked, harness: "claude", session: viewed, chat: UUID())
        try fm.createDirectory(at: copy, withIntermediateDirectories: true)
        await state.settled()
        await desk.roll()
        await desk.open(world.notes)
        await desk.open(linked)
        func kept() -> [Bool] { [state.labels.of["claude/" + listed]?.name == "Mine", state.labels.of["claude/" + viewed]?.pinned == true, state.viewChatRecord().contains { $0.session == viewed }, fm.fileExists(atPath: copy.path)] }
        check(Set(state.chats.map(\.id)) == [listed, viewed] && kept() == [true, true, true, true], "labels: a linked project has its chats, the Chat view's too: \(state.chats.map(\.name)), \(kept())")

        try fm.moveItem(at: disk, to: pulled)
        await desk.open(world.notes)
        await desk.open(linked)
        await desk.read()
        await state.settled()
        check(kept() == [true, true, true, true], "labels: with its disk away their names, pins, places in the list and copies of files stay: \(kept())")
        check(state.chats.map(\.id) == [viewed], "labels: and what the app has itself is listed: \(state.chats.map(\.name))")
        await desk.roll()
        let model = GoToModel(state)
        model.open("mine", commands: [])
        check(model.rows.count == 2 && state.roll.unsure.isEmpty, "labels: ⌘K still finds both, and calls no harness's chats unreadable: \(model.rows.count), \(state.roll.unsure)")
        for id in [listed, viewed] { if let row = state.roll.chats.first(where: { $0.chat.id == id }) { check(await state.stillHas(row), "labels: nor is one called gone when it is chosen") } }
        check(kept() == [true, true, true, true] && state.roll.chats.count == 2, "labels: and choosing one forgets nothing: \(kept())")
        await desk.open(world.notes)
        model.go()
        check(await desk.soon { !model.going } && state.path == linked && state.terminals.chats.isEmpty && model.foot == nil && state.notice == "“Mine” can’t be read right now: the project’s folder or Claude Code’s own isn’t there.",
              "labels: its project shows and says why, not a chat with nothing in it: \(state.terminals.chats.count), \(state.notice)")

        try fm.moveItem(at: pulled, to: disk)
        await desk.open(world.notes)
        await desk.open(linked)
        check(Set(state.chats.map(\.id)) == [listed, viewed] && state.chats.allSatisfy { $0.name == "Mine" && $0.pinned }, "labels: back again, all is as it was: \(state.chats.map(\.name))")
        try fm.removeItem(at: world.transcript(31, real))
        await desk.open(world.notes)
        await desk.open(linked)
        check(await desk.soon { state.labels.of["claude/" + listed] == nil } && kept() == [false, true, true, true], "labels: and one that was deleted there is forgotten: \(kept())")
        await desk.end()
    }

    // MARK: What can't be saved or read

    private static func labelFails(_ temp: URL) async throws {
        let desk = try await LabelDesk(temp, "fails", patience: .milliseconds(50)), state = desk.state, world = desk.world
        await desk.open(world.shop)
        guard let chat = state.chats.first else { return check(false, "labels: a chat") }
        state.setName("First", of: desk.note(chat, in: world.shop))
        await state.settled()
        let file = desk.store.file(Store.chatLabels), before = try Data(contentsOf: file)
        // Another program has the settings.
        let lock = open(desk.store.file("state.lock").path, O_CREAT | O_RDWR, 0o600)
        check(lock >= 0 && flock(lock, LOCK_EX | LOCK_NB) == 0, "labels: the settings are held")
        let shown = state.chats.first!
        state.setName("Second", of: desk.note(shown, in: world.shop))
        check(state.chats.first?.name == "Second", "labels: a name shows at once")
        await state.settled()
        check(state.chats.first?.name == "First" && state.notice == LauncherError.locked.rawValue && (try? Data(contentsOf: file)) == before, "labels: one that can't be saved goes back, and it is said: \(state.chats.first?.name ?? "-"), \(state.notice)")
        state.hide(desk.note(state.chats.first!, in: world.shop))
        check(state.chats.first?.key != chat.key, "labels: hidden at once")
        await state.settled()
        check(state.chats.first?.key == chat.key && !state.offersUndo && state.notice == LauncherError.locked.rawValue, "labels: and back where that can't be saved, with nothing to undo")
        flock(lock, LOCK_UN)
        close(lock)
        // A record that can't be read is said once, on the page.
        try Data("{".utf8).write(to: file)
        let next = PickerState(store: desk.store, handoff: { _ in }, chats: { _ in sample }, fetch: { _, _ in Catalog(state: .offline) }, services: inert)
        next.reload()
        check(await desk.soon { next.notice == PickerState.labelsUnread }, "labels: a record that can't be read is said on the page: \(next.notice)")
        next.notice = ""
        next.loadChats()
        _ = await desk.soon(.milliseconds(300)) { false }
        check(next.notice.isEmpty && next.chats.count == sample.count, "labels: once, and the chats are there with their own names")
        await desk.end()
    }
}
