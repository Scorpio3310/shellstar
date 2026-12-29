import AppKit
import SwiftUI

// The bar over a chat: its name with a menu, and under it where it works, with the lock of a chat that is kept to its
// folder; what a person should know of it, only while it is so; Chat | Terminal, and the button for the side pane. The
// engine's capsule only while the engine is not ready, with Start or Reload. The engine and the model lead the status bar, as
// one pop-up. `SHELLSTAR_TEST_ONLY=header`.
extension Tests {
    static func header(_ temp: URL) async throws {
        headerFacts()
        headerWords()
        headerPlan()
        await headerPlaces()
        try await headerMoved(temp)
        headerPane()
        headerMenus()
        try await headerWindow(temp)
        try await headerParted(temp)
        try await headerLine()
        try await headerRest(temp)
    }

    // MARK: What the capsule says

    private static func headerFacts() {
        func facts(_ state: Catalog.State, harness: String? = "Pi", model: String? = large, engine: String = "oMLX", startable: Bool = true,
                   starting: Bool = false, unresponsive: Bool = false, absent: Bool = false, status: String = "") -> ChatHeader.Facts {
            ChatHeader.Facts(harness: harness, model: model, engine: engine, startable: startable, catalog: Catalog(state: state, engine: engine),
                             starting: starting, unresponsive: unresponsive, absent: absent, status: status)
        }
        let running = facts(.ready, status: "Online")
        check(running.harness == "Pi" && running.model == large && running.engine == .running && running.words == "oMLX"
              && running.action == nil && running.status == "Online" && running.help == "Online",
              "Running: the harness, the model, and a green dot with the engine's name, with no button")
        let waiting = [facts(.offline, starting: true, status: "Starting…"), facts(.checking), facts(.loading)]
        check(waiting.allSatisfy { $0.engine == .waiting && $0.words == "oMLX" && $0.action == nil },
              "Waiting, while the engine starts, is checked or loads its models: a spinner and the engine's name, with no button")
        let stopped = facts(.offline, status: "Offline")
        check(stopped.engine == .trouble && stopped.words == "oMLX stopped" && stopped.action == .start && stopped.help == "oMLX is not running",
              "Stopped: an orange dot, “oMLX stopped” and Start, with the status's tooltip as before")
        let silent = facts(.ready, unresponsive: true, status: "Not responding")
        check(silent.engine == .trouble && silent.words == "oMLX not answering" && silent.action == nil && silent.status == "Not responding"
              && silent.help == "oMLX has not answered for a while. It may be busy with a long prompt.",
              "Not answering, after three checks in a row: “oMLX not answering”, with the tooltip that it may be busy, and no button")
        let late = facts(.timeout, status: "oMLX is not responding")
        check(late.engine == .trouble && late.words == "oMLX not answering" && late.action == .reload,
              "A first check that timed out says the same, with Reload")
        let missing = facts(.offline, absent: true), elsewhere = facts(.offline, engine: "Custom Endpoint", startable: false)
        check(missing.words == "oMLX not installed" && missing.action == .reload
              && elsewhere.words == "Custom Endpoint offline" && elsewhere.action == .reload,
              "An engine that is not installed, or that the app does not start, has Reload and no Start, and is not called stopped")
        let key = facts(.auth, status: "Check the oMLX API key")
        check(key.engine == .trouble && key.words == "Check the oMLX API key" && key.action == .reload,
              "Anything else wrong says what the status says, with Reload")
        let short = [stopped, silent, late, missing, elsewhere, key, facts(.empty), facts(.localOnly), facts(.invalid), facts(.offline, starting: true)].map(\.short)
        check(short == ["Stopped", "Not answering", "Not answering", "Not installed", "Offline", "Check key", "No chat model", "Check address", "Check settings", "Starting…"],
              "With no room for the engine's name each says only what is wrong: \(short)")
        check(facts(.ready, model: "").model == nil && facts(.ready, model: nil).model == nil && facts(.ready, model: "").harness == "Pi",
              "No model: the model's part is left out, and the harness stays")
        let alone = facts(.offline, harness: nil, model: nil)
        check(alone.harness == nil && alone.model == nil && alone.words == "oMLX stopped" && alone.action == .start,
              "No chat: the engine's part alone, with its button")
    }

    // MARK: What the bar says, and what it has room for

    private static func headerWords() {
        let whole = HeaderLine(place: "coffee-store", kept: true, branch: "main", changes: 3, model: large)
        check(whole.words == "coffee-store · main · 3 changes · " + large && whole.spoken == "coffee-store, kept to this folder, branch main, 3 changes, model " + large,
              "The line under the name: the project, its branch, what is not committed, and the model where nothing else says it")
        check(whole.shorter.map(\.words) == [whole.words, "coffee-store · main · 3 changes", "coffee-store · 3 changes", "coffee-store"] && whole.shorter.allSatisfy(\.kept),
              "With less room the model goes first, then the branch, then the changes, each whole; the project and its lock stay")
        check(HeaderLine(place: "a", branch: "main", changes: 0).words == "a · main" && HeaderLine(place: "a", branch: "main").words == "a · main"
              && HeaderLine(place: "a", changes: 1).words == "a · 1 change" && HeaderLine(place: "Chats").shorter.count == 1,
              "Nothing is said of no changes, nor of changes that nobody has counted")
        func facts(_ leaves: Bool, _ blocked: Bool, _ awake: Bool, open: Bool = false) -> [HeaderFact] {
            HeaderFact.all(leaves: leaves, blocked: blocked, awake: awake, networkOpen: open)
        }
        check(facts(false, false, false).isEmpty && facts(true, true, true) == [.leaves, .blocked, .awake] && facts(false, true, false) == [.blocked],
              "The bar says only what is so, what leaves the Mac first")
        check(facts(true, true, true, open: true) == [.awake], "With the Network page open the page says it, and the bar doesn't say it again")
    }

    private static func headerPlan() {
        func plan(_ room: CGFloat, wanted: CGFloat = 260, _ facts: [HeaderFact] = [], capsule: CGFloat = 0, offered: Bool = true) -> HeaderPlan {
            HeaderPlan.of(room: room, wanted: wanted, facts: facts, capsule: (capsule, min(capsule, 200)), offered: offered)
        }
        let both: [HeaderFact] = [.blocked, .awake]
        let widths = stride(from: CGFloat(1200), through: 300, by: -5).map { plan($0, both) }
        check(widths.first == HeaderPlan(title: 260, said: 2) && plan(1200, wanted: 700).title == 700, "With room for all, the name is whole and the facts are in words")
        check(zip(widths, widths.dropFirst()).allSatisfy { $0.said >= $1.said && (!$0.compact || $1.compact) }, "A narrower bar never says more")
        let first = widths.first { $0.said == 1 }, second = widths.first { $0.said == 0 }
        check(first?.title == 260 && second?.title == 260 && first?.compact == false && second?.compact == false,
              "Kept Awake becomes its sign first, then Internet Blocked, and both before the name is cut")
        check(widths.first { $0.title < 260 }.map { $0.said == 0 && !$0.compact } == true
              && widths.filter { !$0.compact }.allSatisfy { $0.title >= HeaderPlan.least },
              "Then the name is cut, and Chat | Terminal keeps its words until not even a short name would be left")
        // The narrowest window beside the sidebar.
        let narrowest = HeaderRoom.room(detail: CGRect(x: SidebarRoom.sidebar.ideal, y: 0, width: SidebarRoom.toolbar, height: 0), HeaderRoom.Found())
        check(plan(narrowest).title == 260 && !plan(narrowest, both).compact && plan(narrowest, both).title > 180 && !plan(narrowest, capsule: 175).compact,
              "In the narrowest window Chat | Terminal is in words with both facts, and with the engine stopped too")
        let hidden = HeaderRoom.room(detail: CGRect(x: 0, y: 0, width: LauncherLayout.minimum.width, height: 0), HeaderRoom.Found(start: 240))
        check(narrowest == SidebarRoom.toolbar - HeaderRoom.lead - HeaderRoom.margin && hidden == LauncherLayout.minimum.width - 240 - HeaderRoom.margin,
              "The room begins at the detail area, or with the sidebar hidden after what stands at the window's left edge")
        check(plan(900, wanted: 800, both).said == 2, "A very long name doesn't take the facts their words: it is cut")
        // The longest words there are, with every fact: all of it fits, and the capsule's words are the last to be cut.
        // Kept Awake and On Its Own are never there together.
        let every = HeaderFact.allCases.filter { $0 != .awake }
        let crowd = plan(narrowest, every, capsule: 345), fits: CGFloat = HeaderRoom.wide ? 215 : 230, alone = plan(narrowest, capsule: fits)
        let taken = crowd.title + crowd.capsule + ChatSurfacePicker.compactWidth + HeaderPlan.button + HeaderFacts.width(every, said: 0) + (HeaderPlan.gap + HeaderPlan.between) * 2
        check(crowd.compact && crowd.said == 0 && crowd.capsule < 345 && crowd.capsule >= 200 && crowd.title >= 44 && taken <= narrowest,
              "In the narrowest window the longest capsule, with every fact, takes no more than there is: \(taken) of \(narrowest) points, \(crowd)")
        check(alone.capsule == fits && alone.title >= HeaderPlan.least, "A capsule that fits keeps its words")
        check(stride(from: CGFloat(900), through: 300, by: -1).allSatisfy { [345, 200].contains(plan($0, both, capsule: 345).capsule) }, "It has all of its words or the short ones, at every width, and nothing between")
        check(plan(500, offered: false).title >= plan(500).title, "A harness without a Chat view leaves the name its room")
        headerParts()
    }

    /// The bar while the pane is open: parted where the pane begins.
    private static func headerParts() {
        func plan(_ room: CGFloat, _ pane: SidePaneShare, wanted: CGFloat = 260, _ facts: [HeaderFact] = [], capsule: CGFloat = 0) -> HeaderPlan {
            HeaderPlan.of(room: room, wanted: wanted, facts: facts, capsule: (capsule, min(capsule, 200)), offered: true, pane: pane)
        }
        /// What stands from the pane's edge to the last item's end.
        func part(_ pages: HeaderPlan.Pages) -> CGFloat { (HeaderPlan.apart - 1) / 2 + HeaderPlan.close * 2 + SidePanePicker.width(pages.compact) + (pages.space ?? 0) + HeaderPlan.button }
        check(plan(900, .closed).pages == nil, "With the pane closed the bar has the button alone at its end")
        let wide = stride(from: BrowserSplit.pane, through: 900, by: 7).map { width in (width, plan(width + 500, .beside(width))) }
        check(wide.allSatisfy { width, plan in plan.pages?.parted == true && plan.pages?.compact == false && plan.pages.map { abs(part($0) - (width - HeaderRoom.margin)) <= 0.5 } == true },
              "Beside the chat the pages have their names, and with the button they take just what the pane does, however wide it is")
        check(wide.allSatisfy { $0.1.title == wide[0].1.title && $0.1.title >= 260 }, "The chat's half is laid out by its own width alone")
        let narrow = plan(700, .beside(200)), named = stride(from: BrowserSplit.pane, through: 60, by: -1).map { plan($0 + 400, .beside($0)).pages?.compact == true }
        check(narrow.pages?.parted == true && narrow.pages?.compact == true && zip(named, named.dropFirst()).allSatisfy { !$0 || $1 }, "In a pane too narrow for the names the signs stay")
        // A third page takes the names earlier, and nothing else changes.
        let three: [SidePane.Page] = [.browser, .network, .network], room = SidePanePicker.width(false, three) - SidePanePicker.width(false)
        let last = { (pages: [SidePane.Page]) in Array(stride(from: CGFloat(600), through: 200, by: -1)).last { !HeaderPlan.part($0, pages).pages.compact } ?? 0 }
        check(abs(last(three) - last(SidePane.always) - room) <= 1 && last(SidePane.always) <= BrowserSplit.pane, "With another page the names go as much earlier as it is wide: at \(last(three)) points, and with two at \(last(SidePane.always))")
        check(plan(400 + 360, .beside(400)).pages?.parted == true && plan(400 + 360, .beside(400)).title >= HeaderPlan.shortest && !plan(400 + 360, .beside(400)).compact,
              "Beside the narrowest chat there is Chat | Terminal in words is whole, and some of the name")
        // The engine stopped, in the narrowest chat beside a pane: with every fact there is no room for a name.
        let crowd = plan(400 + 360, .beside(400), HeaderFact.allCases.filter { $0 != .awake }, capsule: 345)
        check(crowd.pages?.parted == false && crowd.title >= HeaderPlan.shortest, "Where the chat's half has no room for any of the name, the bar isn't parted: \(crowd)")
        let over = plan(1100, .over), less = stride(from: CGFloat(1100), through: 500, by: -5).map { plan($0, .over, [.blocked, .awake]) }
        check(over.pages == HeaderPlan.Pages(compact: false, parted: false) && over.title == 260, "With the browser over the chat the pages stand before the button, after Chat | Terminal")
        let signs = less.first { $0.pages?.compact == true }
        check(signs?.said == 2 && signs?.title == 260 && signs?.compact == false && zip(less, less.dropFirst()).allSatisfy { $0.pages?.compact != true || $1.pages?.compact == true },
              "There the pages' names are the first to go, before the facts' words and before the name is cut")
    }

    private static func headerPlaces() async {
        let places = ChatPlaces(), branch = Shared("main"), count = Shared<Int?>(3), there = Shared(true)
        var services = inert
        services.repository = { _ in there.get() ? Repository(branch: branch.get()) : nil }
        services.changes = { _ in count.get() }
        await places.look("/p", services)
        check(places.found["/p"] == Repository(branch: "main", changes: 3), "The branch and the count of a chat's folder are read")
        count.set(nil)
        await places.look("/p", services)
        check(places.found["/p"]?.changes == nil, "A count that git doesn't give any more is not kept")
        count.set(5)
        await places.look("/p", services)
        branch.set("other")
        services.changes = { _ in await places.found["/p"]?.changes == nil ? 7 : -1 }
        await places.look("/p", services)
        check(places.found["/p"] == Repository(branch: "other", changes: 7), "On another branch the count of the last one is not shown meanwhile")
        // Another chat is shown before git has answered: the view gives its look up, and the count is kept all the same.
        branch.set("main")
        services.changes = { _ in try? await Task.sleep(for: .milliseconds(80)); return Task.isCancelled ? nil : 9 }
        let given = Task { await places.look("/p", services) }
        try? await Task.sleep(for: .milliseconds(30))
        given.cancel()
        await given.value
        check(places.found["/p"]?.changes == 9, "A look that its view gave up still says what git found: \(String(describing: places.found["/p"]?.changes))")
        // A look that began before the files moved finds what was true then.
        let old = Task { await places.look("/p", services) }
        try? await Task.sleep(for: .milliseconds(30))
        places.forget()
        check(places.found["/p"] == Repository(branch: "main"), "What is known to be wrong is not said, and the branch is")
        await old.value
        check(places.found["/p"]?.changes == nil, "nor what a look finds that began before")
        there.set(false)
        await places.look("/p", services)
        check(places.found["/p"] == nil, "A folder that is no repository any more has no branch")
    }

    /// What the app does itself, and any chat's turn, shows in the header and on the project's page at once: nobody clicks,
    /// and the window doesn't come in use again.
    private static func headerMoved(_ root: URL) async throws {
        let mac = try await PageMac(root, "moved", projects: ["shop", "notes"]), state = mac.state, shop = mac.path("shop"), notes = mac.path("notes")
        mac.repositories.set([shop, notes])
        mac.changes.set(1)
        let window = LauncherWindow.make(root: PickerView(state: state).environment(\.terminalStandIn, AnyView(TerminalPlaceholder())), size: LauncherLayout.chat)
        defer { window.contentViewController = nil; window.close(); for chat in state.terminals.chats { state.terminals.close(chat) } }
        func until(_ limit: Duration = .seconds(4), _ done: () -> Bool) async -> Bool {
            let end = ContinuousClock.now + limit
            while !done() {
                if ContinuousClock.now >= end { return false }
                window.contentView?.layoutSubtreeIfNeeded()
                try? await Task.sleep(for: .milliseconds(5))
            }
            return true
        }
        func begin(_ project: String, _ words: String) async throws -> OpenChat {
            mac.open(project)
            mac.words = words
            state.begin(state.draft!)
            guard await until(.seconds(20), { state.terminals.shown?.folder == mac.path(project) && state.terminals.shown?.conversation?.busy == true }), let chat = state.terminals.shown else { fatalError("FAILED: no chat in \(project)") }
            await mac.engines.last!.say(.turnEnded(.endTurn, usage: nil))
            _ = await until { chat.conversation?.busy == false }
            return chat
        }
        let first = try await begin("shop", "Fix it")
        func said() -> Int? { state.headerLine(first).changes }
        check(await until { said() == 1 }, "The header has what git counts: \(String(describing: said()))")
        // Lets the looks end that the turn began.
        _ = await until(.milliseconds(300)) { false }

        mac.changes.set(0)
        state.gitChat(first).note(.committed("3f2a91c", subject: "Fix it", linked: false))
        check(await until { said() == 0 && state.repository?.changes == 0 }, "A commit counts at once, in the header and on the project's page: \(String(describing: said())), \(String(describing: state.repository?.changes))")
        mac.changes.set(2)
        first.conversation?.undo.moved()
        check(await until { said() == 2 }, "So do Undo, Redo and a file taken back in Review: \(String(describing: said()))")
        state.gitChat(first).note(.merged("main"))
        mac.changes.set(3)
        state.gitChat(first).note(.merged("main"))
        check(await until { said() == 3 }, "and Merge Back: \(String(describing: said()))")

        // Commit, and at once a new chat, in a repository where git takes its time: the number from before is never said.
        state.chatContext[first.id] = ContextReport.total(15_000, window: 131_072, harnessWindow: true, at: Date())
        _ = await until(.milliseconds(300)) { false }
        mac.slow.set(.milliseconds(400))
        mac.changes.set(0)
        state.gitChat(first).note(.committed("4a1b2c3", subject: "Again", linked: false))
        state.launch("new")
        _ = await until { state.terminals.shown !== first && state.terminals.shown != nil }
        let second = state.terminals.shown!
        var heard: Set<Int> = []
        check(await until { if let count = state.headerLine(second).changes { heard.insert(count) }; return heard.contains(0) } && heard == [0],
              "A new chat right after a commit never has the number from before it: \(heard.sorted())")
        check(second !== first && state.shownContext(second) == nil && state.status(of: second).allSatisfy { !$0.text.contains("15") },
              "nor the last chat's context: \(state.status(of: second).map(\.text))")
        mac.slow.set(.zero)

        // The turn of another chat, in the folder of the one that shows and in another.
        mac.changes.set(5)
        state.terminals.turned(first)
        check(await until { state.headerLine(second).changes == 5 }, "Another chat's turn in the same folder counts in the one that shows: \(String(describing: state.headerLine(second).changes))")
        let third = try await begin("notes", "Look")
        check(await until { state.headerLine(third).changes == 5 }, "A chat in another folder has its own")
        state.show(second)
        _ = await until { state.headerLine(second).changes == 5 }
        state.terminals.turned(third)
        check(state.places.found[notes]?.changes == nil && state.headerLine(second).changes == 5, "A turn somewhere else takes back the count of its folder, and leaves the one that shows")
    }

    private static func headerPane() {
        let network = NetworkHub(), browsers = BrowserHub(persistent: false)
        let state = PickerState(store: Store(fm.temporaryDirectory.appendingPathComponent("header-pane-\(UUID().uuidString)")), handoff: { _ in }, chats: { _ in [] },
                                fetch: { _, _ in Catalog(state: .ready) }, services: inert)
        let chat = OpenChat.still(folder: "/p", model: large, tool: "pi", phase: .running), id = chat.id
        let pane = SidePane(chat: id, network: network, browsers: browsers)
        check(pane.page == nil && SidePane.always == [.browser, .network] && SidePane.Page.network.symbol == NetworkStatus.symbol
              && SidePane.always.allSatisfy { NSImage(systemSymbolName: $0.symbol, accessibilityDescription: nil) != nil },
              "The side pane is closed at first, and has the browser and the network, each with its sign")
        pane.press(.browser, state)
        check(pane.page == .browser && browsers.shown == [id], "With the pane closed a press opens it at the page that was pressed: the browser")
        pane.press(.network, state)
        check(pane.page == .network && browsers.shown == [id], "A press on the other one turns to it, with the browser kept behind it")
        pane.press(.browser, state)
        check(pane.page == .browser && network.tabs.isEmpty, "And back")
        pane.press(.browser, state)
        check(pane.page == nil && browsers.shown.isEmpty, "A press on the page in view closes the pane")
        pane.press(.network, state)
        check(pane.page == .network, "The network opens it at once too, without the browser before it")
        pane.press(.network, state)
        check(pane.page == nil && browsers.shown.isEmpty && network.tabs.isEmpty, "And closes the whole pane, not only its own page")

        // The button at the bar's end opens the pane where it was left, and closes it. In the capsule a press only turns.
        check(pane.next == .network, "The button opens the page that was last in view")
        pane.toggle(state)
        check(pane.page == .network && pane.help == "Hide the side pane (⌃⌘I).", "The button opens it there, and says then that it hides it")
        pane.turn(to: .network, state)
        check(pane.page == .network, "A press on the page in view does nothing")
        pane.turn(to: .browser, state)
        pane.turn(to: .browser, state)
        check(pane.page == .browser, "A press on the other one turns to it")
        pane.toggle(state)
        check(pane.page == nil && pane.next == .browser && pane.help == "Show the browser beside the chat (⌃⌘I). " + NetworkStatus(network, chat: id).help, "The button closes it, and says what it opens and how the chat stands with the network")
        let fresh = SidePane(chat: UUID(), network: network, browsers: browsers)
        check(fresh.next == .browser, "In a chat whose pane was never open it is the browser")
        pane.show(.network)
        pane.toggle(state)
        network.forget(id)
        check(pane.next == .browser, "A chat that was closed leaves nothing behind")

        // The keyboard: from the browser's page, which goes, back to the chat. From anywhere else it stays where it is.
        state.terminals.effects = ChatEffects(active: { true }, bounce: {}, badge: { _ in }, bell: { _ in })
        state.terminals.add(chat)
        state.show(chat)
        let field = BrowserAddressField()
        func asked(_ page: SidePane.Page, _ keyboard: NSResponder?) -> Int {
            let before = state.terminals.focusRequests
            pane.press(page, state, keyboard: keyboard)
            return state.terminals.focusRequests - before
        }
        check(asked(.browser, field) == 0 && asked(.browser, field) == 1, "Closed with the keyboard in the browser's address, the pane gives it back to the chat")
        check(asked(.browser, nil) == 0 && asked(.network, field) == 1 && pane.page == .network, "So it does as it turns to the network, and the address goes")
        check(asked(.browser, NSView()) == 0 && asked(.browser, NSView()) == 0 && pane.page == nil, "A keyboard elsewhere is left where it is")
        state.terminals.close(chat)

        // Where the browser is off in Settings.
        check(pane.help(.browser, harness: "Pi") == "Show the browser (⌥⌘B)." && pane.help(.network, harness: "Pi") == "Show the chat’s connections. " + NetworkStatus(network, chat: id).help,
              "Each sign says what a press does, and the network how the chat stands with it")
        pane.show(.browser)
        check(pane.help(.browser, harness: "Pi") == "The browser is in view (⌥⌘B hides it)." && pane.help(.network, harness: "Pi").hasPrefix("Show the chat’s connections. "), "The one in view says that it is")
        pane.show(.network)
        check(pane.help(.browser, harness: "Pi") == "Show the browser (⌥⌘B)." && pane.help(.network, harness: "Pi").hasPrefix("The chat’s connections are in view. "), "And so does the network")
        pane.press(.network, state)
        browsers.policy.enabled = false
        pane.press(.browser, state)
        check(pane.page == nil && !pane.has(.browser) && pane.has(.network) && pane.help(.browser, harness: "Pi") == SidePane.off, "With the browser off in Settings a press on it opens nothing, and its tooltip says why")
        check(pane.next == .network && fresh.next == .network, "The button opens the connections then, whatever was last in view")
        pane.press(.network, state)
        check(pane.page == .network, "The connections are there all the same")
    }

    // MARK: In the window

    private static func headerWindow(_ temp: URL) async throws {
        let root = temp.appendingPathComponent("header")
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        // Start runs the engine's own tool. Here it is a stand-in that notes that it ran.
        let note = root.appendingPathComponent("started").path, tool = root.appendingPathComponent("omlx-cli").path
        try "#!/bin/sh\necho \"$@\" >> '\(note)'\n".write(toFile: tool, atomically: true, encoding: .utf8)
        try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: tool)
        let engine = FakeEngine(kind: .omlx, capabilities: [.details, .start], runner: [tool], answer: { _ in Catalog(state: .offline) })
        // What the engine answers next. Nothing left is a check that timed out.
        let answers = Shared<[Catalog]>([]), asked = Shared(0)
        let store = Store(root.appendingPathComponent("settings"))
        let state = PickerState(store: store, handoff: { _ in }, chats: { _ in [] },
                                fetch: { _, _ in
                                    asked.update { $0 += 1 }
                                    var next = Catalog(state: .timeout)
                                    answers.update { if !$0.isEmpty { next = $0.removeFirst() } }
                                    return next
                                }, services: inert, engines: { _, _ in engine })
        // A folder in the home folder, which is only named: nothing in it is read.
        let folder = home + "/Sites/header-check-\(UUID().uuidString.prefix(8))", name = URL(fileURLWithPath: folder).lastPathComponent
        try store.record(folder, time: 1_700_000_000, limit: 10)
        state.projects = [Project(path: folder, time: 1_700_000_000)]
        state.path = folder
        state.catalog = Catalog(state: .ready)
        let terminals = state.terminals
        terminals.effects = ChatEffects(active: { true }, bounce: {}, badge: { _ in }, bell: { _ in })
        let chat = OpenChat.still(folder: folder, model: large, tool: "pi", phase: .running)
        terminals.add(chat)
        state.show(chat)

        enhancedAccessibility(true)
        defer { enhancedAccessibility(false) }
        let window = LauncherWindow.make(root: PickerView(state: state).environment(\.terminalStandIn, AnyView(TerminalPlaceholder())),
                                         size: LauncherLayout.chat)
        defer { window.contentViewController = nil; window.close() }
        func settled() async throws {
            // The room is measured a turn after the toolbar changes, and the toolbar takes the capsule's new width a turn later.
            // The toolbar is outside the content, so it is laid out with the window's frame.
            for _ in 0 ..< 2 {
                try await settle(window)
                window.contentView?.superview?.layoutSubtreeIfNeeded()
            }
        }
        try await settled()
        var found = elements(window)
        // The capsule's parts, which only it has: the engine's words, labelled with its name.
        func part(_ label: String) -> Element? { found.first { $0.text == label && $0.role != "AXButton" } }
        func button(_ label: String) -> Element? { found.first { $0.text == label && $0.role == "AXButton" } }
        /// The status bar's first item.
        func lead() -> Element? {
            // The bar is at the window's foot. Screen coordinates, whose y starts at the screen's foot: a window that is never
            // shown is still kept above the Dock, so its foot is where the screen's visible frame starts, not at 0.
            let parts = found.filter { $0.role == "AXMenuButton" && $0.frame.minY < window.frame.minY + 30 }
            return parts.count == 1 ? parts[0] : nil
        }
        /// What the bar says is so: a button each.
        func fact(_ fact: HeaderFact) -> Element? { found.first { $0.text == fact.words && $0.role == "AXButton" } }
        /// The chat's name, a button with a menu.
        func title() -> Element? { found.first { $0.role == "AXMenuButton" && $0.frame.minY > window.frame.maxY - 60 } }
        let labels = { window.toolbar?.items.map(\.label) ?? [] }
        /// The name is first and the side pane's signs last, and every item is in view, none in the toolbar's menu.
        func inView(_ other: NSWindow? = nil) -> Bool { barInView(other ?? window) }
        /// Chat | Terminal's item, before the side pane's signs. Nil where the bar has none.
        func picker() -> NSToolbarItem? { surfaceItem(window) }
        /// The engine's capsule's item. Nil while it is not there.
        func capsule() -> NSToolbarItem? { window.toolbar?.items.first { $0.view.map { ToolbarMarker.marks($0, .engine) } ?? false } }

        check(window.title == SidebarWords.title(chat) && window.titleVisibility == .hidden && window.subtitle == name
              && title()?.value == "\(window.title), \(name)" && title()?.help == "Pi in ~/Sites/" + name,
              "The window is named after the chat, as its row in the sidebar is; the bar draws the name itself, a button with the folder under it, and says the harness and the path")
        check(inView() && paneButton(found)?.text == "Show Side Pane" && SidePane.always.allSatisfy { paneSign(found, $0) == nil } && !["Keep Mac Awake", "Open Terminal Menu"].contains(where: labels().contains)
              && HeaderFact.allCases.allSatisfy { fact($0) == nil } && capsule() == nil && part("oMLX status") == nil
              && button("Start oMLX") == nil && button("Reload") == nil,
              "On an ordinary day the bar has the name, Chat | Terminal and the side pane's button, and nothing else: \(barSays(window))")
        check(lead()?.value == "oMLX, " + large && lead()?.help.hasPrefix("oMLX runs \(large).") == true,
              "The status bar starts with the engine and the model, one pop-up, which says them in its tooltip")
        check(found.filter { $0.text == large || $0.text.hasSuffix(": " + large) }.isEmpty,
              "The model is not said again after it in the bar")
        terminals.keepAwake(chat, true)
        try await settled()
        found = elements(window)
        check(fact(.awake) != nil && chat.wakeful && inView(), "While the chat keeps the Mac awake, the bar says so")
        // What a press does is seen, not what it says of itself.
        _ = fact(.awake)?.press()
        try await settled()
        found = elements(window)
        check(!chat.keepsAwake && fact(.awake) == nil, "Pressed, it lets the Mac sleep again, and goes")
        state.network.blocked.insert(chat.id)
        try await settled()
        found = elements(window)
        check(fact(.blocked) != nil, "With Block Internet on, the bar says that the internet is blocked · " + barSays(window))
        let meaning = fact(.blocked).map { HeaderRoom.wide ? $0.value : $0.help } ?? "no sign"
        check(meaning.hasPrefix("Block Internet is on"), "And VoiceOver hears what that means: \(meaning)")
        check(inView(), "With it every item stays in view · " + barSays(window))
        _ = fact(.blocked)?.press()
        try await settled()
        found = elements(window)
        check(state.networkShown && fact(.blocked) == nil && inView(), "Pressed, it opens the Network page, which says it then")
        state.toggleNetwork()
        state.network.blocked.remove(chat.id)

        // The lock: only while macOS says that the program that runs is kept, never for the setting alone.
        let held = Shared(false)
        chat.fenceChoice = Fence.Setting(on: true, unasked: false, also: [])
        try await settled()
        found = elements(window)
        check(title()?.value == "\(window.title), \(name)" && !state.headerLine(chat).kept, "Keep to This Folder chosen for the next start shows no lock")
        let run = FenceRun(project: folder, harness: "pi")
        _ = run.ask()
        chat.fence = ChatFence(run, pause: .milliseconds(20), leader: { 1 }, keeps: { _, _ in held.get() })
        state.network.unkept[chat.id] = []
        try await settled()
        check(!state.headerLine(chat).kept, "Nor does a run that is asked to be kept and is not proved")
        held.set(true)
        for _ in 0 ..< 200 where !state.headerLine(chat).kept { try await Task.sleep(for: .milliseconds(10)) }
        try await settled()
        found = elements(window)
        check(title()?.value == "\(window.title), \(name), kept to this folder" && inView(), "Proved, the lock is beside the folder's name")
        chat.fence?.end()
        check(!state.headerLine(chat).kept, "And it goes with the run")
        chat.fence = nil
        chat.fenceChoice = nil

        // Stopped: the capsule, with Start, in the middle of the toolbar.
        state.catalog = Catalog(state: .offline)
        try await settled()
        found = elements(window)
        let start = button("Start oMLX"), status = part("oMLX status")
        check(capsule() != nil && status?.value == "Not running" && status?.help == "oMLX is not running" && ChatHeader.Facts(state).words == "oMLX stopped",
              "Stopped, the capsule says so")
        check(start?.help == "Start oMLX" && found.filter { $0.text == "Start oMLX" }.count == 1 && !labels().contains("Start oMLX")
              && start.map { $0.frame.minX > status!.frame.maxX && abs($0.frame.midY - status!.frame.midY) < 3 } == true,
              "Start is in the capsule, after the engine's words, and not among the toolbar's buttons")
        check(lead()?.value == "oMLX stopped" && inView(), "The status bar's item says it too, without the model, and the tools stay in view")
        check(start?.press() == true, "Start can be pressed")
        for _ in 0 ..< 200 where (try? String(contentsOfFile: note, encoding: .utf8)) == nil { try await Task.sleep(for: .milliseconds(10)) }
        check((try? String(contentsOfFile: note, encoding: .utf8)) == "start\n", "Start runs the engine's own start command")
        for _ in 0 ..< 200 where state.starting { try await Task.sleep(for: .milliseconds(10)) }

        // Waiting after Start: the spinner, and no button.
        state.starting = true
        try await settled()
        found = elements(window)
        check(ChatHeader.Facts(state).engine == .waiting && part("oMLX status")?.value == "Starting…" && button("Start oMLX") == nil && button("Reload") == nil,
              "While the engine starts, the capsule says so, and offers nothing")
        state.starting = false
        // Asked, as the app asks an engine at its start, the toolbar has no capsule: only a start that was asked for shows one.
        state.catalog = Catalog(state: .checking)
        try await settled()
        check(capsule() == nil && ChatHeader.Facts(state).engine == .waiting, "While the engine is only being asked, no capsule")

        // Something else wrong: Reload, which asks the engine again.
        state.catalog = Catalog(state: .auth)
        try await settled()
        found = elements(window)
        let before = asked.get()
        check(button("Reload")?.help == "Reload (⌘R)" && button("Start oMLX") == nil && !labels().contains("Reload")
              && part("oMLX status")?.value == "Check the oMLX API key",
              "With a key to check, Reload is in the capsule, with its key in its tooltip, and not among the toolbar's buttons")
        // Pressed while the engine stays as it is: "Checking…" with a spinner while it is asked again, and a moment after.
        answers.set([Catalog(state: .auth)])
        check(button("Reload")?.press() == true, "Reload can be pressed")
        // Looked for at once and again, as on a slow Mac that moment is over before the window has settled.
        for _ in 0 ..< 100 {
            found = elements(window)
            if button("Checking…") != nil { break }
            try await Task.sleep(for: .milliseconds(10))
        }
        let checking = button("Checking…")
        check(checking?.enabled == false && button("Reload") == nil && checking?.help == "Asking oMLX again…",
              "Pressed, Reload says that the engine is being asked again, and cannot be pressed meanwhile")
        for _ in 0 ..< 200 where asked.get() == before { try await Task.sleep(for: .milliseconds(10)) }
        try await Task.sleep(for: EngineCapsule.linger + .milliseconds(400))
        try await settled()
        found = elements(window)
        check(state.catalog.state == .auth && button("Reload")?.enabled == true && button("Checking…") == nil,
              "Once the answer is in, and a moment after, Reload is back, with the engine as it was")
        let again = asked.get()
        answers.set([Catalog(state: .ready)])
        check(button("Reload")?.press() == true, "Reload can be pressed again")
        for _ in 0 ..< 200 where asked.get() == again { try await Task.sleep(for: .milliseconds(10)) }
        for _ in 0 ..< 200 where state.catalog.state != .ready { try await Task.sleep(for: .milliseconds(10)) }
        check(asked.get() > before && state.catalog.state == .ready, "Reload asks the engine again")
        try await settled()
        check(capsule() == nil, "Running again, the capsule goes")

        // Not answering: three checks in a row without an answer.
        answers.set([])
        for _ in 0 ..< 3 { await state.refresh() }
        try await settled()
        found = elements(window)
        check(state.unresponsive && ChatHeader.Facts(state).words == "oMLX not answering" && part("oMLX status")?.value == "Not responding"
              && part("oMLX status")?.help == "oMLX has not answered for a while. It may be busy with a long prompt."
              && button("Reload") == nil && button("Start oMLX") == nil,
              "Not answering keeps the status's words and tooltip for VoiceOver, with no button while the models are still known")
        answers.set([Catalog(state: .ready)])
        await state.refresh()
        check(!state.unresponsive, "And answering again")

        // The status bar hidden: the model joins the subtitle, and the bar's item is gone with the bar.
        state.setStatusBar(false)
        try await settled()
        found = elements(window)
        check(window.subtitle == name + " · " + large && lead() == nil && inView(), "With the status bar hidden the line under the name says the model too")
        state.setStatusBar(true)
        try await settled()
        check(window.subtitle == name, "Shown again, the model is in the status bar")

        // The sidebar as wide as it can be dragged in the narrowest window: it stops where the toolbar would lose an item. What
        // macOS puts round a sidebar is its own affair, and is in the width measured here.
        state.catalog = Catalog(state: .offline)
        window.setContentSize(LauncherLayout.minimum)
        try await settled()
        func split(_ view: NSView? = nil) -> NSSplitView? {
            guard let view = view ?? window.contentView?.superview else { return nil }
            if let split = view as? NSSplitView { return split }
            for child in view.subviews { if let split = split(child) { return split } }
            return nil
        }
        let beside = split()?.arrangedSubviews.first?.frame.width ?? 0
        split()?.setPosition(SidebarRoom.sidebar.most, ofDividerAt: 0)
        try await settled()
        found = elements(window)
        let dragged = split()?.arrangedSubviews.first?.frame.width ?? 0
        check(inView() && button("Start oMLX") != nil && beside > SidebarRoom.sidebar.least && dragged >= SidebarRoom.sidebar.least
              && window.contentRect(forFrameRect: window.frame).width - dragged >= SidebarRoom.toolbar - 1,
              "Nor does the sidebar, \(beside) points wide and dragged to \(dragged), take the room of an item")
        // Every width, in every state the bar can have: nothing goes into the toolbar's menu, the name keeps some room, and
        // Chat | Terminal stays, in words but with the engine's capsule in the narrowest.
        let long = OpenChat.still(folder: folder + "/clients/acme-corporation/website-redesign-2026", model: large, tool: "codex", phase: .running,
                                  title: "Move the prices to cents everywhere and round once at the very end of the checkout")
        terminals.add(long)
        for (shown, words) in [(chat, "a new chat"), (long, "a long name")] {
            state.show(shown)
            for (facts, engine, hidden) in [(false, true, false), (true, true, false), (true, false, false), (false, true, true), (true, false, true)] {
                terminals.keepAwake(shown, facts)
                if facts { state.network.blocked.insert(shown.id) } else { state.network.blocked.remove(shown.id) }
                state.catalog = Catalog(state: engine ? .ready : .offline)
                state.columns = hidden ? .detailOnly : .all
                var out: [String] = []
                for width in [LauncherLayout.minimum.width, 860, 1000, 1400, 900, LauncherLayout.minimum.width] {
                    window.setContentSize(CGSize(width: width, height: LauncherLayout.minimum.height))
                    try await settled()
                    // What was pushed into the menu comes back a moment later, on a busy Mac more than a moment.
                    for _ in 0 ..< 100 where !inView() { try await Task.sleep(for: .milliseconds(50)) }
                    found = elements(window)
                    let name = ToolbarMarker.item(window, .title)?.view?.frame.width ?? 0, pair = picker()?.view?.frame.width ?? 0
                    if !inView() || name < 60 || pair < (engine || width > 860 ? ChatSurfacePicker.compactWidth : 60) {
                        out.append("\(Int(width)): name \(Int(name)), pair \(Int(pair)), \(HeaderRoom.Probe.hidden(window).count) in the menu, \(barSays(window))")
                    }
                    if facts && !hidden { check(fact(.blocked) != nil && fact(.awake) != nil, "Both facts are there at \(Int(width)) points, in words or as signs") }
                }
                check(out.isEmpty, "Everything is in view at every width, with \(words)\(facts ? ", the internet blocked, the Mac kept awake" : "")\(engine ? "" : ", the engine stopped")\(hidden ? ", the sidebar hidden" : "")" + out.map { " · " + $0 }.joined())
            }
            terminals.keepAwake(shown, false)
            state.network.blocked.remove(shown.id)
        }
        state.columns = .all
        state.catalog = Catalog(state: .ready)
        window.setContentSize(LauncherLayout.chat)
        try await settled()
        // What the plan reckons with is what the views take.
        func taken(_ view: some View) -> CGFloat { NSHostingView(rootView: view).fittingSize.width }
        let pairs = [false, true].map { taken(ChatSurfacePicker(state: state, chat: long, compact: $0)) }
        for compact in [false, true] {
            let reckoned = SidePanePicker.width(compact), real = taken(SidePanePicker(state: state, chat: long, compact: compact).fixedSize())
            state.browsers.shown.insert(long.id)
            let chosen = taken(SidePanePicker(state: state, chat: long, compact: compact).fixedSize())
            state.browsers.shown.remove(long.id)
            check(abs(real - reckoned) < 0.5 && chosen == real, "Browser | Network takes what the bar reckons with, \(compact ? "in signs" : "in words"), and no more while one of them is chosen: \(real) and \(chosen) of \(reckoned) points")
        }
        check(pairs[0] <= ChatSurfacePicker.width && ChatSurfacePicker.width - pairs[0] < 12 && pairs[1] <= ChatSurfacePicker.compactWidth
              && ChatSurfacePicker.compactWidth - pairs[1] < 12, "Chat | Terminal takes what the bar reckons with, in words, \(pairs[0]) points, and in symbols, \(pairs[1])")
        // A move that waits for the reply's end has its clock on the other mode.
        long.movesLater = true
        let waiting = [false, true].map { taken(ChatSurfacePicker(state: state, chat: long, compact: $0)) }
        check(zip(waiting, pairs).allSatisfy { $0 > $1 && $0 - $1 <= ChatSurfacePicker.clock }, "And with the clock of a move that waits, \(waiting[0]) and \(waiting[1])")
        try await settled()
        found = elements(window)
        let clocked = picker()?.view?.frame.width ?? 0
        check(inView() && abs(clocked - waiting[0]) < 1.5 && found.contains { $0.text.contains("It moves when the reply ends") },
              "The clock is in the bar, \(clocked) points of \(waiting[0]), and everything stays in view: \(inView()), VoiceOver \(found.filter { $0.text.contains("Show the conversation") }.map(\.text))")
        long.movesLater = false
        for said in 0 ... 3 {
            let reckoned = HeaderFacts.width(HeaderFact.allCases, said: said), real = taken(HeaderFacts(state: state, chat: long, facts: HeaderFact.allCases, said: said))
            check(reckoned >= real - 1 && reckoned - real < 12, "The facts take what the bar reckons with, \(said) of them in words: \(real) points of \(reckoned)")
        }
        for (trouble, words) in [(Catalog.State.offline, "Start"), (.auth, "Reload")] {
            let facts = ChatHeader.Facts(harness: nil, model: nil, engine: "Custom Endpoint", startable: true, catalog: Catalog(state: trouble, engine: "Custom Endpoint"), starting: false,
                                         unresponsive: false, absent: false, status: "Check the Custom Endpoint API key")
            check(EngineCapsule.width(facts) > 100, "The engine's capsule with \(words) is reckoned with")
        }
        state.catalog = Catalog(state: .offline)
        let reckoned = EngineCapsule.width(ChatHeader.Facts(state)), real = taken(EngineCapsule(state: state))
        check(reckoned >= real - 1 && reckoned - real < 30, "And takes no more than that: \(real) points of \(reckoned)")
        let least = EngineCapsule.least(ChatHeader.Facts(state)), cut = taken(EngineCapsule(state: state, most: least))
        check(least < reckoned && least >= cut - 1 && least - cut < 12, "With less room it says only what is wrong, whole: \(cut) points of \(least)")
        let wide = HeaderTitle<EmptyView>.width(SidebarWords.title(long), state.headerLine(long))
        let whole = taken(HeaderTitle(name: SidebarWords.title(long), line: state.headerLine(long), help: "", width: 2000) { EmptyView() })
        check(wide >= whole - 1 && wide - whole < 8, "So does a name: \(whole) points of \(wide)")
        terminals.close(long)
        try await headerCrowded(root, folder)
        try await headerBack(root)
        state.show(chat)
        state.catalog = Catalog(state: .offline)
        try await settled()
        // A window that opens as narrow as it gets: everything in view from the start.
        let narrowest = LauncherWindow.make(root: PickerView(state: state).environment(\.terminalStandIn, AnyView(TerminalPlaceholder())),
                                            size: LauncherLayout.minimum)
        for _ in 0 ..< 2 {
            try await settle(narrowest)
            narrowest.contentView?.superview?.layoutSubtreeIfNeeded()
        }
        check(inView(narrowest), "A window that opens at the narrowest has the capsule and every tool in view")
        let laidOut = narrowest.contentMinSize
        narrowest.contentMinSize = .zero
        narrowest.minSize = .zero
        let zeroed = narrowest.contentMinSize, frame = narrowest.contentRect(forFrameRect: NSRect(origin: .zero, size: narrowest.minSize)).size
        check(laidOut == LauncherLayout.minimum && zeroed.width >= LauncherLayout.minimum.width && zeroed.height >= LauncherLayout.minimum.height
              && frame.width >= LauncherLayout.minimum.width - 0.5 && frame.height >= LauncherLayout.minimum.height - 0.5,
              "Laid out, the window keeps its least size, \(laidOut), and a least size set lower later, \(zeroed) and \(frame), stays at it: it cannot be dragged smaller")
        let saved = "ShellstarTinyFrameCheck"
        UserDefaults.standard.set("200 300 210 160 0 0 1440 900 ", forKey: "NSWindow Frame " + saved)
        defer { UserDefaults.standard.removeObject(forKey: "NSWindow Frame " + saved) }
        let tiny = LauncherWindow.make(root: Color.clear)
        tiny.setFrameAutosaveName(saved)
        let restored = tiny.contentRect(forFrameRect: tiny.frame)
        check(restored.width >= LauncherLayout.minimum.width && restored.height >= LauncherLayout.minimum.height,
              "A frame saved smaller than the least size, 210 by 160, comes back as large as it, \(restored.size)")
        tiny.contentViewController = nil
        tiny.close()
        narrowest.contentViewController = nil
        narrowest.close()

        // An item's second line, as its subtitle and, as macOS 26 needs it, in its title: the item's own either way.
        for joined in [false, true] {
            let list = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 420, height: 200), styleMask: .borderless, backing: .buffered, defer: false)
            list.isReleasedWhenClosed = false
            list.contentView = NSHostingView(rootView: VStack {
                MenuSwitch(title: "Keep to This Folder", note: "Changes files only in shop", on: .constant(true), joined: joined)
                MenuButton(title: "Allow for This Chat", note: "Until this chat ends", joined: joined) {}
                MenuButton(title: "Commit…", symbol: "checkmark.circle", note: "Everything is committed", off: true, joined: joined) {}
            })
            defer { list.contentView = nil; list.close() }
            try await settle(list)
            let parts = elements(list)
            func item(_ role: String, _ title: String, _ note: String) -> Element? {
                parts.first { $0.role == role && $0.text.hasPrefix(title) && $0.text.hasSuffix(note) && $0.text.contains("\n") == joined }
            }
            check(item("AXCheckBox", "Keep to This Folder", "Changes files only in shop")?.enabled == true && item("AXButton", "Allow for This Chat", "Until this chat ends")?.enabled == true
                  && item("AXButton", "Commit…", "Everything is committed")?.enabled == false && !parts.contains { $0.role == "AXStaticText" },
                  "A menu's second line belongs to its item, \(joined ? "in the title" : "as its subtitle"), and is off only with it: \(parts.map { "\($0.role) \($0.text)" })")
        }
        menuContrast()
        // The menu under the name, drawn as a column, as a menu is only there while it is open.
        func menu(_ chat: OpenChat) async throws -> [Element] {
            let list = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 420, height: 700), styleMask: .borderless, backing: .buffered, defer: false)
            list.isReleasedWhenClosed = false
            list.contentView = NSHostingView(rootView: VStack { HeaderMenu(state: state, chat: chat) {} })
            defer { list.contentView = nil; list.close() }
            try await settle(list)
            return elements(list).filter { ["AXButton", "AXCheckBox"].contains($0.role) }
        }
        let offers = try await menu(chat)
        check(["Keep Mac Awake", "Block Internet", "Show in Finder", "Copy Path", "Close Chat"].allSatisfy { name in offers.contains { $0.text.hasPrefix(name) } }
              && offers.contains { $0.text.hasPrefix("Keep to This Folder") } && !offers.contains { $0.text.hasPrefix("Rename") || $0.text.hasPrefix("Review") },
              "The menu under a terminal chat's name: Keep Mac Awake, Block Internet, Keep to This Folder, Show in Finder, Copy Path and Close Chat · \(offers.map(\.text))")
        let board = NSPasteboard(name: NSPasteboard.Name("header-check-\(UUID().uuidString)"))
        HeaderMenu.copy(folder, to: board)
        check(board.string(forType: .string) == folder, "Copy Path copies the folder's whole path")
        board.releaseGlobally()

        // No model, and no chat.
        state.catalog = Catalog(state: .ready)
        let bare = OpenChat.still(folder: folder, model: "", tool: "openclaw", phase: .running)
        terminals.add(bare)
        state.show(bare)
        try await settled()
        found = elements(window)
        check(title()?.help == "OpenClaw in ~/Sites/" + name && lead()?.value == "oMLX" && picker() == nil && inView(),
              "A chat without a model: the status bar's item has the engine alone, and a harness without a Chat view has no Chat | Terminal")
        terminals.close(bare)
        terminals.close(chat)
        state.catalog = Catalog(state: .offline)
        state.select(state.projects[0])
        try await settled()
        found = elements(window)
        check(window.title == name && window.titleVisibility == .visible && window.subtitle == "The folder isn’t there" && ToolbarMarker.item(window, .tools) == nil && title() == nil
              && button("Look Again") != nil && button("Start oMLX") == nil,
              "With no chat shown the system draws the project's name, the bar has nothing of a chat's, and a project whose folder is gone says so in the subtitle and on its page: \(window.subtitle)")
        let there = root.appendingPathComponent("shop")
        try fm.createDirectory(at: there, withIntermediateDirectories: true)
        state.projects = [Project(path: there.path, time: 1_700_000_000)]
        state.select(state.projects[0])
        try await settled()
        found = elements(window)
        check(window.title == "shop" && window.subtitle == shortened(there.path) && ToolbarMarker.item(window, .tools) == nil
              && part("oMLX status") == nil && button("Start oMLX") != nil,
              "One that is there has its path, and a stopped engine is said on the page, with Start, not in a capsule too: \(window.subtitle)")
        // Its mode is the harness's own while new chats open in the terminal, as they do in these checks.
        check(!found.contains { $0.role == "AXMenuButton" }, "Where new chats open in the terminal the page's field has no mode to choose")
        state.setNewChats(.chat)
        await state.settled()
        try await settled()
        found = elements(window)
        // A menu button has its name as its title, which these elements don't give: its value tells it.
        check(found.filter { $0.role == "AXMenuButton" && $0.value == "Ask First" }.count == 1 && ["Harness", "Model"].allSatisfy { name in found.filter { $0.text == name }.count == 1 },
              "VoiceOver finds each choice in the page's field once, not once for each part of its label: \(found.map { $0.role + " " + $0.text })")
        check(terminals.chats.isEmpty, "The header's checks leave no chat behind")
    }

    /// A chat's folder was away, as on a disk that was unplugged, and is back: Look Again reads its branch and changes again.
    private static func headerBack(_ root: URL) async throws {
        let folder = root.appendingPathComponent("away/shop"), there = Shared(false), store = Store(root.appendingPathComponent("away-settings"))
        var services = inert
        services.repository = { _ in there.get() ? Repository(branch: "main") : nil }
        services.changes = { _ in there.get() ? 3 : nil }
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        try store.record(folder.path, time: 1_700_000_000, limit: 10)
        let engine = FakeEngine(kind: .omlx, answer: { _ in Catalog(state: .ready) })
        let state = PickerState(store: store, handoff: { _ in }, chats: { _ in [] }, fetch: { _, _ in Catalog(state: .ready) }, services: services, engines: { _, _ in engine })
        state.projects = [Project(path: folder.path, time: 1_700_000_000)]
        state.path = folder.path
        state.terminals.effects = ChatEffects(active: { true }, bounce: {}, badge: { _ in }, bell: { _ in })
        let chat = OpenChat.still(folder: folder.path, model: large, tool: "pi", phase: .running)
        state.terminals.add(chat)
        state.show(chat)
        let window = LauncherWindow.make(root: PickerView(state: state).environment(\.terminalStandIn, AnyView(TerminalPlaceholder())), size: LauncherLayout.chat)
        defer { window.contentViewController = nil; window.close(); state.terminals.close(chat) }
        try await settle(window)
        check(state.headerLine(chat).words == "shop", "While a chat's folder is away its line has the project alone")
        there.set(true)
        state.perform(.reload)
        for _ in 0 ..< 200 where state.headerLine(chat).words != "shop · main · 3 changes" { try await Task.sleep(for: .milliseconds(50)) }
        check(state.headerLine(chat).words == "shop · main · 3 changes", "Back again, Look Again has the branch and the changes there too: \(state.headerLine(chat).words)")
    }

    /// A window's state with the engine of the longest name, over a chat with every fact and a long name.
    private static func crowd(_ root: URL, _ folder: String) -> (state: PickerState, chat: OpenChat) {
        // The chat's own, on another computer: of one that isn't the chat's the bar says nothing.
        let far = "http://192.168.1.20:11434", engine = EndpointEngine(settings: EndpointSettings(url: far, confirmed: far), key: "", helper: "/opt/Shellstar", live: EndpointLive())
        let state = PickerState(store: Store(root.appendingPathComponent("crowded")), handoff: { _ in }, chats: { _ in [] },
                                fetch: { _, _ in Catalog(state: .offline, engine: "Custom Endpoint") }, services: inert, engines: { _, _ in engine })
        state.projects = [Project(path: folder, time: 1_700_000_000)]
        state.path = folder
        let ready = Catalog(state: .ready, engine: "Custom Endpoint")
        state.catalog = ready
        let terminals = state.terminals
        terminals.effects = ChatEffects(active: { true }, bounce: {}, badge: { _ in }, bell: { _ in })
        let chat = OpenChat.still(folder: folder, model: large, tool: "claude", phase: .running,
                                  title: "Move the prices to cents everywhere and round once at the very end of the checkout", engine: engine)
        terminals.add(chat)
        state.show(chat)
        terminals.keepAwake(chat, true)
        state.network.blocked.insert(chat.id)
        return (state, chat)
    }

    /// The engine with the longest name, which says the longest things, over a chat with every fact and a long name: in the
    /// narrowest window nothing goes into the toolbar's menu, and it comes and goes with the engine.
    private static func headerCrowded(_ root: URL, _ folder: String) async throws {
        let (state, chat) = crowd(root, folder), terminals = state.terminals
        let window = LauncherWindow.make(root: PickerView(state: state).environment(\.terminalStandIn, AnyView(TerminalPlaceholder())), size: LauncherLayout.minimum)
        defer { window.contentViewController = nil; window.close(); terminals.close(chat) }
        var out: [String] = []
        // Kept Awake and On Its Own never stand beside each other. A chat that is alone has the second in the first's place.
        let stage = AwayStage()
        for (trouble, alone) in [(Catalog.State.offline, false), (.auth, false), (.timeout, true), (.ready, false), (.offline, true), (.ready, true), (.auth, false)] {
            chat.away = alone ? stage.runner : nil
            for hidden in [false, true] {
                state.catalog = Catalog(state: trouble, engine: "Custom Endpoint")
                state.columns = hidden ? .detailOnly : .all
                try await settle(window)
                for _ in 0 ..< 100 where !barInView(window) { try await Task.sleep(for: .milliseconds(50)); window.contentView?.superview?.layoutSubtreeIfNeeded() }
                let found = elements(window), facts = ChatHeader.Facts(state), name = ToolbarMarker.item(window, .title)?.view?.frame.width ?? 0
                let whole = HeaderFact.allCases.allSatisfy { fact in found.contains { $0.text == fact.words } == (fact == .alone ? alone : fact == .awake ? !alone : true) }
                    && (trouble == .ready || found.contains { $0.text == "Custom Endpoint status" && $0.value == facts.status })
                // Whole words, all of them or the short ones: the capsule is as wide as one of the two, drawn by itself, where it
                // takes a point or two more than in a toolbar. The two are dozens of points apart.
                let drawn = ToolbarMarker.item(window, .engine)?.view?.frame.width
                let fits = drawn.map { drawn in [nil, EngineCapsule.least(facts)].contains { abs(NSHostingView(rootView: EngineCapsule(state: state, most: $0)).fittingSize.width - drawn) < 4 } } ?? (trouble == .ready)
                if !barInView(window) || !whole || !fits || name < 44 { out.append("\(facts.words)\(hidden ? ", sidebar hidden" : ""): name \(Int(name)), capsule \(drawn ?? 0) whole \(fits), \(HeaderRoom.Probe.hidden(window).count) in the menu, all said \(whole), \(barSays(window))") }
            }
        }
        check(out.isEmpty, "In the narrowest window the longest engine's name, in every trouble, with every fact and a long name, leaves every item in view" + out.map { " · " + $0 }.joined())
    }

    /// The chat's name is the first of the bar's own items and the side pane's signs the last, and none of them, nor the bell
    /// and New Chat before the name, is in the toolbar's menu.
    static func barInView(_ window: NSWindow) -> Bool {
        guard let toolbar = window.toolbar, let name = ToolbarMarker.item(window, .title), let pane = ToolbarMarker.item(window, .tools),
              let visible = toolbar.visibleItems, let first = toolbar.items.firstIndex(of: name) else { return false }
        let items = toolbar.items[first...].filter { $0.view != nil && $0.itemIdentifier != .flexibleSpace }
        return HeaderRoom.Probe.hidden(window).isEmpty && items.allSatisfy(visible.contains) && items.last == pane
            && HeaderRoom.Probe.corner(window).allSatisfy(visible.contains)
    }
    /// A page of the side pane in the bar's capsule, as VoiceOver finds it. Nil while the pane is closed.
    static func paneSign(_ found: [Element], _ page: SidePane.Page) -> Element? {
        found.first { $0.text == page.rawValue && $0.role == "AXButton" && ["In view", "Behind", "Off"].contains(where: $0.value.hasPrefix) }
    }
    /// Presses that button, and says whether what it is for has happened. In a window that nobody sees the toolbar's own element
    /// for it takes no press, so SwiftUI's inside it is pressed, and else it is clicked.
    static func pressPane(_ window: NSWindow, _ done: () -> Bool) async throws -> Bool {
        guard let item = ToolbarMarker.item(window, .tools)?.view else { return false }
        func settled() async throws { for _ in 0 ..< 2 { try await settle(window); window.contentView?.superview?.layoutSubtreeIfNeeded() } }
        for element in elements(window, from: item) where element.role == "AXButton" {
            _ = element.press()
            try await settled()
            if done() { return true }
        }
        let place = item.convert(NSPoint(x: item.bounds.midX, y: item.bounds.midY), to: nil)
        for kind in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
            guard let event = NSEvent.mouseEvent(with: kind, location: place, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1) else { continue }
            if kind == .leftMouseDown { item.mouseDown(with: event) } else { item.mouseUp(with: event) }
        }
        try await settled()
        if done() { return true }
        print("The side pane's button did nothing: \(elements(window, from: item).map { "\($0.role) \($0.text) \(type(of: $0.object))" })")
        return false
    }
    /// The button that opens and closes the side pane.
    static func paneButton(_ found: [Element]) -> Element? { found.first { ["Show Side Pane", "Hide Side Pane"].contains($0.text) && $0.role == "AXButton" } }
    /// What the bar has, for a check that fails: every item with its width, whether it is in view, and what VoiceOver finds there.
    static func barSays(_ window: NSWindow) -> String {
        let items = (window.toolbar?.items ?? []).map { item in
            guard let view = item.view else { return "[\(item.itemIdentifier.rawValue.suffix(12))]" }
            let kind = [ToolbarMarker.Kind.title, .engine, .surface, .pages, .tools, .sidebar].first { ToolbarMarker.marks(view, $0) }.map { "\($0)" } ?? (item.label.isEmpty ? "_" : item.label)
            let place = view.convert(view.bounds, to: nil)
            return "\(kind) \(Int(place.minX))+\(Int(place.width)) wants \(Int(view.fittingSize.width))\(view.window === window ? "" : " NO WINDOW")\(window.toolbar?.visibleItems?.contains(item) == true ? "" : " NOT VISIBLE")"
        }
        let words = elements(window).filter { $0.frame.minY > window.frame.maxY - 60 && !$0.text.isEmpty }.map { "\($0.role) \($0.text)" }
        func split(_ view: NSView?) -> NSSplitView? { view.flatMap { view in view as? NSSplitView ?? view.subviews.lazy.compactMap { split($0) }.first } }
        let columns = (split(window.contentView?.superview)?.arrangedSubviews ?? []).map { "\(Int($0.convert($0.bounds, to: nil).minX))+\(Int($0.frame.width))" }
        return "window \(Int(window.frame.width)), columns \(columns.joined(separator: " ")): " + items.joined(separator: " | ") + " · says " + words.joined(separator: ", ")
    }
    /// Chat | Terminal's item. Nil where there is none.
    static func surfaceItem(_ window: NSWindow) -> NSToolbarItem? { ToolbarMarker.item(window, .surface) }

    /// The bar and the pane under it: Chat | Terminal ends before the pane's edge as far as its pages begin after it, whichever
    /// way the pane is made wide or narrow, and the button is always in the same place.
    private static func headerParted(_ temp: URL) async throws {
        let root = temp.appendingPathComponent("header-parted"), folder = home + "/Sites/header-parted"
        let state = PickerState(store: Store(root), handoff: { _ in }, chats: { _ in [] }, fetch: { _, _ in Catalog(state: .ready) }, services: inert)
        state.projects = [Project(path: folder, time: 1_700_000_000)]
        state.path = folder
        state.catalog = Catalog(state: .ready)
        state.terminals.effects = ChatEffects(active: { true }, bounce: {}, badge: { _ in }, bell: { _ in })
        let chat = OpenChat.still(folder: folder, model: large, tool: "claude", phase: .running, title: "Move the prices to cents everywhere and round once at the very end of the checkout")
        state.terminals.add(chat)
        state.show(chat)
        let saved = UserDefaults.standard.object(forKey: BrowserSplit.key)
        defer { UserDefaults.standard.set(saved, forKey: BrowserSplit.key); state.terminals.close(chat) }
        UserDefaults.standard.set(0.45, forKey: BrowserSplit.key)
        enhancedAccessibility(true)
        defer { enhancedAccessibility(false) }
        let window = LauncherWindow.make(root: PickerView(state: state).environment(\.terminalStandIn, AnyView(TerminalPlaceholder())), size: LauncherLayout.browsing)
        defer { window.contentViewController = nil; window.close() }
        func settled() async throws {
            for _ in 0 ..< 2 { try await settle(window); window.contentView?.superview?.layoutSubtreeIfNeeded() }
            for _ in 0 ..< 60 where !barInView(window) { try await Task.sleep(for: .milliseconds(50)); window.contentView?.superview?.layoutSubtreeIfNeeded() }
        }
        func place(_ kind: ToolbarMarker.Kind) -> CGRect? { ToolbarMarker.item(window, kind)?.view.map { $0.convert($0.bounds, to: nil) } }
        let pane = SidePane(chat: chat.id, network: state.network, browsers: state.browsers)
        try await settled()
        let closed = place(.tools)
        check(barInView(window) && place(.pages) == nil && closed != nil && surfaceItem(window) != nil, "With the pane closed the bar ends with Chat | Terminal and the button: \(barSays(window))")
        var out: [String] = []
        for page in SidePane.always {
            pane.show(page)
            for (width, share) in [(LauncherLayout.browsing.width, 0.45), (LauncherLayout.browsing.width, 0.3), (LauncherLayout.browsing.width, 0.6), (1700, 0.5), (1100, 0.45), (LauncherLayout.browsing.width, 0.45)] {
                UserDefaults.standard.set(share, forKey: BrowserSplit.key)
                window.setContentSize(CGSize(width: width, height: 800))
                try await settled()
                guard let pages = place(.pages), let pair = place(.surface), let button = place(.tools), let line = divider(window) else { out.append("\(page) \(Int(width)) \(share): something is missing, \(barSays(window))"); continue }
                let before = line.midX - 0.5 - pair.maxX, after = pages.minX - line.midX - 0.5
                if !barInView(window) || abs(before - after) > 1.5 || before < 4 || before > 14 || abs(window.frame.width - button.maxX - (LauncherLayout.browsing.width - (closed?.maxX ?? 0))) > 0.6 || button.width != closed?.width {
                    out.append("\(page) \(Int(width)) \(share): \(before) before the edge and \(after) after it, the button \(button) for \(closed ?? .zero), \(barSays(window))")
                }
            }
        }
        check(out.isEmpty, "At every width the pages begin after the pane's edge as Chat | Terminal ends before it, and the button stays where it was" + out.map { " · " + $0 }.joined())
        // The dot on the button: whole, within its round glass, which cuts off what is outside.
        NetworkTab.show(chat.id, false, network: state.network, browsers: state.browsers)
        _ = state.browsers.tab(for: chat)
        state.browsers.step(chat.id, .click, "Clicked Pay", ok: true)
        try await settled()
        let dot: (count: Int, reach: CGFloat) = ToolbarMarker.item(window, .tools)?.view.map(violet) ?? (0, 0)
        check(dot.count > 20 && dot.reach <= 17.5, "While the agent works in a browser that nobody sees, the button has a dot, whole within its glass: \(dot.count) pixels, up to \(dot.reach) points from its middle")
        pane.show(.network)
        try await settled()
        // While the divider is dragged the bar follows it at once.
        state.paneDrag = 0.35
        let dragged = BrowserSplit.widths(LauncherLayout.browsing.width - (place(.title)?.minX ?? 0) + HeaderRoom.lead, share: 0.35).pane
        try await settled()
        check(place(.pages).map { abs(window.frame.width - $0.minX - dragged) < 20 } == true, "While the divider is dragged the pages follow it: \(place(.pages) ?? .zero), \(dragged)")
        state.paneDrag = nil
        // The browser over the chat.
        pane.show(.browser)
        state.browsers.expanded.insert(chat.id)
        try await settled()
        check(divider(window) == nil, "With the browser over the chat there is no line")
        let over = (place(.surface), place(.pages), place(.tools))
        check(barInView(window) && over.0.map { $0.maxX < (over.1?.minX ?? 0) } == true && over.1.map { ($0.maxX ... $0.maxX + 24).contains(over.2?.minX ?? 0) } == true && over.2?.minX == closed?.minX,
              "With the browser over the chat, Chat | Terminal, the pages and the button stand one after another at the end: \(barSays(window))")
        state.browsers.expanded.remove(chat.id)
        // The button and the capsule, pressed.
        try await settled()
        var found = elements(window)
        check(paneSign(found, .browser)?.value.hasPrefix("In view") == true && paneSign(found, .network)?.value.hasPrefix("Behind") == true && paneButton(found)?.text == "Hide Side Pane", "VoiceOver hears which page is in view, and that the button hides the pane")
        check(paneSign(found, .browser)?.press() == true && pane.page == .browser, "The page in view does nothing when it is pressed")
        check(paneSign(found, .network)?.press() == true && pane.page == .network, "The other one comes to the front")
        try await settled()
        found = elements(window)
        let first = try await pressPane(window) { pane.page == nil }
        try await settled()
        found = elements(window)
        check(first == true && pane.page == nil && place(.tools)?.minX == closed?.minX && place(.pages) == nil && paneButton(found)?.text == "Show Side Pane", "The button closes the pane, and is where it was")
        let second = try await pressPane(window) { pane.page == .network }
        try await settled()
        check(second == true && pane.page == .network && place(.tools)?.minX == closed?.minX, "Pressed again, it opens the page that was in view")
        pane.toggle(state)
    }
    /// The line between the two goes on up through the bar's room to the window's edge, in one colour. Drawn without a bar, which a
    /// window that nobody sees draws over all that is under it.
    private static func headerLine() async throws {
        let bar: CGFloat = 52, size = CGSize(width: 900, height: 300), share = UserDefaults.standard.object(forKey: BrowserSplit.key) as? Double ?? BrowserSplit.standard
        for (look, full) in [(NSAppearance.Name.aqua, false), (.darkAqua, false), (.aqua, true)] {
            let split = BrowserSplitView(open: true, full: full) { BrowserSurface.colour } pane: { BrowserSurface.colour }
                .safeAreaInset(edge: .top, spacing: 0) { Color.clear.frame(height: bar) }.frame(width: size.width, height: size.height).background(BrowserSurface.colour)
            let view = NSHostingView(rootView: split), window = NSWindow(contentRect: CGRect(origin: .zero, size: size), styleMask: .borderless, backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            window.appearance = NSAppearance(named: look)
            window.contentView = view
            defer { window.contentView = nil; window.close() }
            try await settle(window)
            guard let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { check(false, "The split view can be drawn"); continue }
            view.cacheDisplay(in: view.bounds, to: rep)
            let scale = CGFloat(rep.pixelsWide) / size.width, x = BrowserSplit.widths(size.width, share: share).terminal + 0.5
            func light(_ x: CGFloat, _ y: CGFloat) -> CGFloat { rep.colorAt(x: Int(x * scale), y: Int(y * scale))?.usingColorSpace(.sRGB).map { ($0.redComponent + $0.greenComponent + $0.blueComponent) / 3 } ?? -1 }
            let heights = [0, 8, 26, 44, 51, 52, 58, 200].map { CGFloat($0) + 0.5 }, there = heights.map { light(x, $0) }, beside = heights.map { light(x + 4, $0) }
            let one = (there.max() ?? 1) - (there.min() ?? 0) < 0.005, apart = zip(there, beside).map { abs($0 - $1) }
            check(one && (full ? apart.allSatisfy { $0 < 0.005 } : apart.allSatisfy { $0 > 0.02 }),
                  (full ? "With the browser over the chat there is none" : "From the window's upper edge down there is one line between the chat and the pane, \(look == .aqua ? "light" : "dark")") + ": \(zip(there, beside).map { String(format: "%.2f %.2f", $0, $1) })")
        }
    }
    /// How many pixels of a view have the agent's colour, and how far from its middle the farthest is.
    private static func violet(_ view: NSView) -> (count: Int, reach: CGFloat) {
        guard let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return (0, 0) }
        view.cacheDisplay(in: view.bounds, to: rep)
        let scale = CGFloat(rep.pixelsWide) / view.bounds.width
        var count = 0, reach: CGFloat = 0
        for y in 0 ..< rep.pixelsHigh {
            for x in 0 ..< rep.pixelsWide {
                guard let colour = rep.colorAt(x: x, y: y)?.usingColorSpace(.sRGB), colour.alphaComponent > 0.5, colour.saturationComponent > 0.3 else { continue }
                count += 1
                reach = max(reach, hypot((CGFloat(x) + 0.5) / scale - view.bounds.midX, (CGFloat(y) + 0.5) / scale - view.bounds.midY))
            }
        }
        return (count, reach)
    }
    /// The line between the chat and its pane, in the window.
    static func divider(_ window: NSWindow) -> CGRect? {
        elements(window).first { $0.text == "Browser Width" }.map { window.convertFromScreen($0.frame) }
    }

    // MARK: Pictures

    /// The bar over a Claude Code chat in its terminal, in every state: an ordinary day; the internet blocked and the Mac kept
    /// awake; a model elsewhere; the engine stopped, with Start; a long name; the side pane open; the sidebar hidden; and most
    /// of them in the narrowest window. Each picture is the window's top; one more is the status bar at its foot.
    static func renderHeader(_ state: PickerState, _ suffix: String, render: (AnyView, String, CGSize) throws -> Void) throws {
        let terminals = state.terminals, kept = state.catalog, folder = state.projects[0].path
        terminals.effects = ChatEffects(active: { true }, bounce: {}, badge: { _ in }, bell: { _ in })
        let chat = OpenChat.still(folder: folder, model: large, tool: "claude", phase: .running, title: "Why does the cart drop the discount?")
        let long = OpenChat.still(folder: folder, model: large, tool: "claude", phase: .running,
                                  title: "Move the prices to cents everywhere and round once at the very end of the checkout")
        // On an engine on another computer, so that its prompts leave the Mac.
        let elsewhere = OllamaEngine(base: URL(string: "http://192.168.1.20:11434")!, helper: "/opt/Shellstar", folder: URL(fileURLWithPath: folder))
        let away = OpenChat.still(folder: folder, model: "qwen4-480b", tool: "pi", phase: .running, title: "Plan a tasting night", engine: elsewhere)
        for each in [chat, long, away] { terminals.add(each) }
        // Kept to its folder, and proved.
        let run = FenceRun(project: folder, harness: "claude")
        _ = run.ask()
        ChatHeader.drawnActive = true
        defer { ChatHeader.drawnActive = false }
        let window = AnyView(PickerView(state: state).environment(\.terminalStandIn, AnyView(TerminalPlaceholder())))
        func picture(_ name: String, _ size: CGSize, _ shown: OpenChat? = nil, facts: Bool = false, foot: Bool = false) throws {
            let shown = shown ?? chat
            state.show(shown)
            terminals.keepAwake(shown, facts)
            if facts { state.network.blocked.insert(shown.id) } else { state.network.blocked.remove(shown.id) }
            shown.fence = facts ? ChatFence(run, leader: { 1 }, keeps: { _, _ in true }) : nil
            shown.fence?.proves()
            state.network.unkept[shown.id] = []
            // git answers away from the main thread.
            let end = Date(timeIntervalSinceNow: 5)
            Task { await state.places.look(folder, state.services) }
            while state.places.found[folder]?.changes == nil, Date() < end { RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.02)) }
            try render(window, "Header-" + name + "-" + suffix, size)
            try (foot ? bottom : top)("Header-" + name + "-" + suffix, size.width, 64)
        }
        try picture("Day", LauncherLayout.chat)
        try picture("StatusBar", LauncherLayout.chat, foot: true)
        try picture("Facts", LauncherLayout.chat, facts: true)
        try picture("Away", LauncherLayout.chat, away)
        try picture("Long", LauncherLayout.chat, long)
        try picture("Narrow", LauncherLayout.minimum)
        try picture("Narrow-Facts", LauncherLayout.minimum, facts: true)
        try picture("Narrow-Long", LauncherLayout.minimum, long, facts: true)
        state.columns = .detailOnly
        try picture("Hidden", LauncherLayout.minimum)
        state.columns = .all
        SidePane(chat: chat.id, network: state.network, browsers: state.browsers).show(.network)
        try picture("Pane", LauncherLayout.chat)
        NetworkTab.show(chat.id, false, network: state.network, browsers: state.browsers)
        state.columns = .all
        state.catalog = Catalog(state: .offline)
        try picture("Stopped", LauncherLayout.chat)
        try picture("Stopped-Narrow", LauncherLayout.minimum)
        try picture("StatusBar-Stopped", LauncherLayout.chat, foot: true)
        state.catalog = kept
        for each in [chat, long, away] { terminals.close(each) }
        // The most crowded bar there is, in the smallest window.
        let root = fm.temporaryDirectory.appendingPathComponent("header-crowd-\(UUID().uuidString)")
        defer { try? fm.removeItem(at: root) }
        let (crowded, busy) = crowd(root, folder)
        for (trouble, name) in [(Catalog.State.offline, "Offline"), (.timeout, "Silent"), (.auth, "Key")] {
            crowded.catalog = Catalog(state: trouble, engine: "Custom Endpoint")
            try render(AnyView(PickerView(state: crowded).environment(\.terminalStandIn, AnyView(TerminalPlaceholder()))), "Header-Crowded-" + name + "-" + suffix, LauncherLayout.minimum)
            try top("Header-Crowded-" + name + "-" + suffix, LauncherLayout.minimum.width, 64)
        }
        crowded.terminals.close(busy)
        state.select(state.projects[0])
        check(terminals.chats.isEmpty, "The header's pictures leave no chat behind · " + suffix)
    }

    /// Keeps the top of a picture: the toolbar and a little of what is under it.
    private static func top(_ name: String, _ width: CGFloat, _ height: CGFloat) throws { try cut(name, width, height, foot: false) }
    /// Keeps the foot of a picture: the status bar and a little of what is over it.
    private static func bottom(_ name: String, _ width: CGFloat, _ height: CGFloat) throws { try cut(name, width, height, foot: true) }
    private static func cut(_ name: String, _ width: CGFloat, _ height: CGFloat, foot: Bool) throws {
        let url = URL(fileURLWithPath: "build/Preview-" + name + ".png")
        guard let image = NSBitmapImageRep(data: try Data(contentsOf: url))?.cgImage else { fatalError("FAILED: The picture \(name) could not be read") }
        let high = Int(height * CGFloat(image.width) / width)
        guard let part = image.cropping(to: CGRect(x: 0, y: foot ? image.height - high : 0, width: image.width, height: high))
        else { fatalError("FAILED: The picture \(name) could not be cut") }
        try NSBitmapImageRep(cgImage: part).representation(using: .png, properties: [:])!.write(to: url)
    }
}
