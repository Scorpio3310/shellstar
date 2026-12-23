import AppKit
import SwiftUI

/// Who has the keyboard in the main window: whichever way one comes to a page or a chat, what is typed next is written there,
/// and never in another chat (`WritingField`). The window is made and never shown, and each key takes the steps that the
/// app's own look at the keys takes. SHELLSTAR_TEST_ONLY=keyboard runs these alone.
extension Tests {
    static func windowKeyboard(_ root: URL) async throws {
        try await keyboardWays(root)
        try await keyboardEarly(root)
        try await keyboardCarried(root)
        try keyboardSource()
    }

    /// A check. With SHELLSTAR_KEEP_GOING the next ones run after one that fails, so that one build says all there is to say.
    private static func sees(_ holds: Bool, _ what: String) {
        guard !holds, ProcessInfo.processInfo.environment["SHELLSTAR_KEEP_GOING"] != nil else { return check(holds, what) }
        print("FAILS " + what)
    }

    /// The window with a Mac's projects, a keyboard and a mouse.
    @MainActor private final class Desk {
        let mac: PageMac, window: NSWindow
        var state: PickerState { mac.state }

        init(_ mac: PageMac) {
            self.mac = mac
            window = LauncherWindow.make(root: PickerView(state: mac.state).environment(\.terminalStandIn, AnyView(Color.gray)), size: LauncherLayout.chat, appearance: nil)
            window.contentView?.layoutSubtreeIfNeeded()
        }
        func close() { window.contentViewController = nil; window.close() }

        private func views(_ view: NSView) -> [NSView] { [view] + view.subviews.flatMap(views) }
        private var everything: [NSView] { (window.contentView?.superview ?? window.contentView).map(views) ?? [] }
        var list: NSOutlineView? { everything.lazy.compactMap { $0 as? NSOutlineView }.first }
        var search: NSSearchField? {
            everything.lazy.compactMap { $0 as? NSSearchField }.first
                ?? window.toolbar?.items.lazy.compactMap { ($0 as? NSSearchToolbarItem)?.searchField ?? $0.view as? NSSearchField }.first
        }
        /// The field on show has the keyboard.
        var writes: Bool { WritingField.holds(window) }
        var focus: String { "\(Swift.type(of: window.firstResponder ?? window)), going through \(state.drafts.passing ?? "nothing")" }

        func soon(_ limit: Duration = .seconds(10), _ done: () async -> Bool) async -> Bool {
            let end = ContinuousClock.now + limit
            while await !done() {
                if ContinuousClock.now >= end { return false }
                window.contentView?.layoutSubtreeIfNeeded()
                try? await Task.sleep(for: .milliseconds(10))
            }
            return true
        }
        func key(_ code: UInt16, _ letter: String, _ flags: NSEvent.ModifierFlags = []) {
            let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags, timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                                         context: nil, characters: letter, charactersIgnoringModifiers: letter, isARepeat: false, keyCode: code)!
            // As in `AppDelegate.show`.
            if WritingField.takes(event, in: window, state) { return }
            // A list or a window that has no use for the key only beeps.
            if !state.key(event, focus: KeyFocus(window.firstResponder)), !WritingField.free(window) { window.sendEvent(event) }
        }
        /// Typed as fast as a program types: no wait between the letters, nor before Return.
        func type(_ words: String) { for letter in words { letter == "\n" ? key(36, "\r") : key(0, String(letter)) } }
        /// A click on a row, as AppKit has it: the list takes the keyboard with the press.
        func click(_ row: String) async {
            guard let list, let index = state.sidebarRows.firstIndex(where: { $0.id == row }) else { fatalError("FAILED: no row \(row)") }
            _ = await soon { list.numberOfRows > index }
            window.makeFirstResponder(list)
            WritingField.clicked(in: window)
            if list.selectedRow != index || state.terminals.shown != nil {
                if let project = state.projects.first(where: { $0.path == row }) { state.visit(project, click: true) }
                else if let chat = state.terminals.chats.first(where: { SidebarRow.tag($0.id) == row }) { state.show(chat, focus: true) }
            }
        }
        /// What each chat was sent, the oldest chat first.
        func sent() async -> [[String]] {
            var all: [[String]] = []
            for engine in mac.engines { all.append(await engine.asked.filter { $0.hasPrefix("send ") }.map { String($0.dropFirst(5)) }) }
            return all
        }
        func sent(_ wanted: [[String]]) async -> Bool { await soon { await sent() == wanted } }
        /// Ends the turns that run, so that a chat takes its next message at once.
        func rest() async { for engine in mac.engines { await engine.say(.turnEnded(.endTurn, usage: nil)) } }
    }

    private static func keyboardWays(_ root: URL) async throws {
        let mac = try await PageMac(root, "keyboard", projects: ["shop", "notes", "peak"]), state = mac.state, desk = Desk(mac)
        let shop = mac.path("shop"), notes = mac.path("notes")
        state.visit(state.projects.first { $0.path == shop }!, click: true)
        sees(await desk.soon { desk.writes }, "The page of a project that is clicked has the keyboard in its field: \(desk.focus)")
        desk.type("Page one\n")
        sees(await desk.sent([["Page one"]]), "What is typed there is the first message of a chat: \(await desk.sent())")
        await desk.rest()

        // The case it was found with: the chat's name begins with the letter that is typed next.
        await desk.click(shop)
        desk.type("Page two, sent at once\n")
        sees(await desk.sent([["Page one"], ["Page two, sent at once"]]),
              "From a chat begun on the page back to it by a click, what is typed at once begins a new chat, whole, and goes to no other: \(await desk.sent()), \(desk.focus)")
        await desk.rest()
        await desk.click(shop)
        sees(await desk.soon { desk.writes && state.terminals.shown == nil }, "and with a pause the field has the cursor: \(desk.focus)")
        // On the row that is chosen already, of which the list says nothing.
        await desk.click(shop)
        sees(await desk.soon { desk.writes }, "A click on the row of the page on show gives it back too: \(desk.focus)")
        desk.type("Page three\n")
        sees(await desk.sent([["Page one"], ["Page two, sent at once"], ["Page three"]]), "and it is written there: \(await desk.sent())")
        await desk.rest()

        // To a chat by its row, and by its row again.
        let first = state.terminals.chats.first { $0.conversation?.lastMessage == "Page one" } ?? state.terminals.chats[0]
        await desk.click(SidebarRow.tag(first.id))
        desk.type("More for one\n")
        sees(await desk.sent([["Page one", "More for one"], ["Page two, sent at once"], ["Page three"]]), "A chat that is clicked is written in: \(await desk.sent())")
        await desk.rest()
        await desk.click(SidebarRow.tag(first.id))
        sees(await desk.soon { desk.writes }, "also when it was on show: \(desk.focus)")

        // New Chat, each way there is, from the page and from a chat, typed at once and after a while: it is the page's field.
        let ways: [(String, () -> Void)] = [("⌘N", { state.perform(.newChat) }), ("the row's plus", { state.newChat(in: state.projects.first { $0.path == shop }!) }),
                                            ("⌘N again", { state.perform(.newChat) })]
        for (index, way) in ways.enumerated() {
            await desk.click(index == 0 ? shop : SidebarRow.tag(first.id))
            sees(await desk.soon { desk.writes && (state.terminals.shown == nil) == (index == 0) }, "The keyboard is there before \(way.0)")
            let count = state.terminals.chats.count
            way.1()
            if index > 0 { _ = await desk.soon(.milliseconds(700)) { false }; sees(desk.writes, "By \(way.0) the page's field has the cursor: \(desk.focus)") }
            desk.type("First words")
            sees(await desk.soon { state.drafts.chats[shop]?.conversation?.draft == "First words" } && state.terminals.shown == nil && state.terminals.chats.count == count
                 && first.conversation?.draft.isEmpty == true, "and what is typed is written there, in no chat yet: \(state.drafts.chats[shop]?.conversation?.draft ?? "-"), \(desk.focus)")
            state.drafts.chats[shop]?.conversation?.draft = ""
        }

        // Find in the chat, and out of it by Escape.
        await desk.click(SidebarRow.tag(first.id))
        _ = await desk.soon { desk.writes }
        first.conversation?.find.open()
        sees(await desk.soon { (desk.window.firstResponder as? NSTextView) != nil && !desk.writes }, "Find has the keyboard while it is open: \(desk.focus)")
        desk.key(53, "\u{1B}")
        sees(await desk.soon { desk.writes && first.conversation?.find.shown == false }, "Once it is closed the composer has it: \(desk.focus)")

        // By the keys of the menu bar: the next chat, and back to the page by Back.
        state.perform(.nextChat)
        sees(await desk.soon { desk.writes }, "The next chat, by its command, has the keyboard: \(desk.focus)")
        state.terminals.show(nil)
        state.goBack(to: notes)
        desk.type("For the notes")
        sees(await desk.soon { state.drafts.chats[notes]?.conversation?.draft == "For the notes" }, "Back to another project's page: \(state.drafts.chats[notes]?.conversation?.draft ?? "-"), \(desk.focus)")

        // A worktree's page has no row of its own.
        let tree = mac.root.appendingPathComponent("shop-worktrees/idea")
        try fm.createDirectory(at: tree, withIntermediateDirectories: true)
        state.choose(tree.path)
        await state.settled()
        sees(await desk.soon { state.path == tree.path && desk.writes }, "A worktree's page has the keyboard: \(desk.focus)")
        await desk.click(notes)
        desk.type(", more")
        sees(await desk.soon { state.drafts.chats[notes]?.conversation?.draft == "For the notes, more" },
              "From a worktree's page to a project's, what is typed goes on at the end of what waits there: \(state.drafts.chats[notes]?.conversation?.draft ?? "-")")

        // And at a person's pace, there and back: each page keeps its own words, whole.
        await desk.click(shop)
        _ = await desk.soon { desk.writes }
        _ = await desk.soon(.milliseconds(400)) { false }
        desk.type("Shop's own")
        await desk.click(notes)
        _ = await desk.soon(.milliseconds(400)) { false }
        desk.type("!")
        sees(await desk.soon { state.drafts.chats[notes]?.conversation?.draft == "For the notes, more!" } && state.drafts.chats[shop]?.conversation?.draft == "Shop's own",
              "Each page keeps its own words as one goes from one to the other: \(state.drafts.chats[notes]?.conversation?.draft ?? "-"), \(state.drafts.chats[shop]?.conversation?.draft ?? "-")")
        state.drafts.chats[shop]?.conversation?.draft = ""

        // The arrow keys go through the list, and nothing is written while they do.
        desk.window.makeFirstResponder(desk.list)
        state.drafts.passing = notes
        desk.key(125, "\u{F701}")
        let there = state.path
        _ = await desk.soon(.milliseconds(400)) { false }
        sees(there != notes && !desk.writes, "The arrows go on through the list, which keeps the keyboard: \(desk.focus)")
        let before = await desk.sent(), chats = state.terminals.chats.count
        desk.type("page")
        _ = await desk.soon(.milliseconds(300)) { false }
        sees(desk.list?.allowsTypeSelect == false && state.path == there && state.terminals.shown == nil && state.drafts.chats[there]?.conversation?.draft.isEmpty != false && state.terminals.chats.count == chats,
              "A letter finds nothing in the list, and brings no chat")
        desk.key(36, "\r")
        sees(await desk.soon { desk.writes } && state.terminals.chats.count == chats, "Return in the list goes to the field, and starts nothing: \(desk.focus)")
        desk.type("Now here")
        sees(await desk.soon { state.drafts.chats[there]?.conversation?.draft == "Now here" }, "where it is written")
        state.drafts.chats[there]?.conversation?.draft = ""
        // Onto a chat with the arrows: the same.
        await desk.click(shop)
        _ = await desk.soon { desk.writes }
        desk.window.makeFirstResponder(desk.list)
        state.drafts.passing = shop
        desk.key(125, "\u{F701}")
        _ = await desk.soon(.milliseconds(400)) { false }
        let passed = state.terminals.shown
        desk.type("x\n")
        let returned = await desk.soon { desk.writes }
        sees(passed != nil && returned && passed?.conversation?.draft == "", "A chat the arrows come to leaves them the keyboard, until Return: \(desk.focus)")
        sees(await desk.sent() == before, "and is sent nothing: \(await desk.sent())")

        // The search keeps the keyboard, and gives it to what is clicked.
        await desk.click(shop)
        _ = await desk.soon { desk.writes }
        guard let search = desk.search else { fatalError("FAILED: no search field") }
        // Both, in a window that is never the key one: SwiftUI is told, and AppKit does it.
        state.searching = true
        desk.window.makeFirstResponder(search)
        let heard = await desk.soon { (desk.window.firstResponder as? NSTextView)?.delegate === search }
        state.search = "peak"
        _ = await desk.soon(.milliseconds(500)) { false }
        sees(state.path == mac.path("peak") && !desk.writes && (desk.window.firstResponder as? NSTextView)?.delegate === search,
              "While one types in the search, the page it comes to takes the keyboard from nobody: \(desk.focus), \(heard)")
        await desk.click(mac.path("peak"))
        sees(await desk.soon { desk.writes }, "A click on what it found is to write there: \(desk.focus)")
        state.search = ""
        state.searching = false
        desk.close()

        // A window of its own: SwiftUI keeps what it was asked for the search until a window is the key one, which this never is.
        let later = Desk(mac)
        defer { later.close() }
        sees(await later.soon { later.writes }, "A window that opens has the keyboard in the field of its page: \(later.focus)")
        // After a sheet the list may have it: the page has it again.
        later.window.makeFirstResponder(later.list)
        NotificationCenter.default.post(name: NSWindow.didEndSheetNotification, object: later.window)
        sees(await later.soon { later.writes }, "After a sheet the page has it: \(later.focus), searching \(state.searching)")
        // Escape gives it to the list, until something is written or clicked.
        later.key(53, "\u{1B}")
        _ = await later.soon(.milliseconds(300)) { false }
        sees(!later.writes && state.drafts.passing == state.path, "Escape in the field gives the keyboard to the list: \(later.focus)")
        // Faster than SwiftUI hears that the field has the keyboard: a letter brings it there from the list, and Escape follows
        // in the same turn. Pressed any later, it is as above.
        for round in 1 ... 5 {
            state.drafts.passing = nil
            later.window.makeFirstResponder(later.list)
            _ = await later.soon(.milliseconds(150)) { false }
            later.window.makeFirstResponder(later.list)
            later.key(0, "x")
            let had = later.writes
            later.key(53, "\u{1B}")
            _ = await later.soon(.milliseconds(300)) { false }
            sees(had && !later.writes && state.drafts.passing == state.path, "So does an Escape at once after the field has it, \(round): \(later.focus)")
        }
        sees(state.draft?.conversation?.draft == "xxxxx", "and the letters are in the field: \(state.draft?.conversation?.draft ?? "-")")
        // It lets go that once, and not when somebody comes back to it.
        later.key(36, "\r")
        sees(await later.soon { later.writes }, "Return goes back into it: \(later.focus)")
        _ = await later.soon(.milliseconds(700)) { false }
        sees(later.writes, "where the keyboard stays: \(later.focus)")
        await later.rest()
        for chat in state.terminals.chats { state.terminals.close(chat) }
    }

    /// Words that go from one of the page's chats to another, whose field is the same one: another model, and a worktree.
    private static func keyboardCarried(_ root: URL) async throws {
        let mac = try await PageMac(root, "keyboard-carried", projects: ["shop"]), state = mac.state, desk = Desk(mac)
        // As in the app, where the window is the key one: the field that has the keyboard is known by it.
        let before = ChatComposerKeys.writing
        ChatComposerKeys.writing = { [weak window = desk.window] in window?.firstResponder as? NSTextView }
        defer { ChatComposerKeys.writing = before; desk.close() }
        let shop = mac.path("shop"), tree = mac.path("shop-totals")
        try fm.createDirectory(atPath: tree, withIntermediateDirectories: true)
        mac.repositories.set([shop, tree])
        mac.trees.set([ProjectTree(path: tree, branch: "totals")])
        state.terminals.chatMode.trust = ChatFolderGate(ask: { harness, folder in folder == tree ? ChatFolderTrust(harness: harness, folder: folder) : nil }, keep: { _ in })
        await desk.click(shop)
        _ = await desk.soon { desk.writes }
        desk.type("Fix the total")
        sees(await desk.soon { state.draft?.conversation?.draft == "Fix the total" }, "Something is written: \(desk.focus)")
        let first = state.draft
        state.pickModel(medium)
        await state.settled()
        state.settleDraft()
        _ = await desk.soon(.milliseconds(500)) { false }
        sees(state.draft !== first && state.draft?.conversation?.draft == "Fix the total", "For another model the page's chat is made again, and the words stay in the field: \(state.draft?.conversation?.draft ?? "-")")
        state.place = .tree(tree)
        desk.key(36, "\r")
        _ = await desk.soon { state.path == tree && state.draft?.conversation?.folderTrust != nil }
        _ = await desk.soon(.milliseconds(500)) { false }
        sees(state.path == tree && state.draft?.conversation?.draft == "Fix the total" && state.drafts.chats[shop]?.conversation?.draft.isEmpty != false,
             "In a worktree that is not trusted yet the words wait in the field for the answer: \(state.draft?.conversation?.draft ?? "-"), \(state.path == tree)")
    }

    /// Words that are typed before there is a field.
    private static func keyboardEarly(_ root: URL) async throws {
        let mac = try await PageMac(root, "keyboard-early", projects: ["shop"]), state = mac.state, desk = Desk(mac)
        defer { desk.close() }
        setenv(LooseChats.variable, root.appendingPathComponent("keyboard-early/Chats").path, 1)
        defer { setenv(LooseChats.variable, root.appendingPathComponent("loose-chats").path, 1) }
        let folder = try LooseChats.prepare()
        try state.store.assign(folder, model: large)
        state.reload()
        await state.settled()
        desk.window.makeFirstResponder(nil)
        state.chatWithoutProject()
        _ = await desk.soon { state.loose.starting || state.path == folder }
        desk.type("What is a monad?\n")
        sees(await desk.sent([["What is a monad?"]]) && state.terminals.chats.count == 1 && state.terminals.chats[0].folder == folder,
              "A question typed before the page of the chats without a project is there waits for it, and begins one chat there: \(await desk.sent()), \(state.terminals.chats.map(\.folder)), \(desk.focus)")
        await desk.rest()
        await desk.click(mac.path("shop"))
        desk.type("Back in the shop\n")
        sees(await desk.sent([["What is a monad?"], ["Back in the shop"]]), "From a chat without a project to a project's page: \(await desk.sent())")
        await desk.rest()
        for chat in state.terminals.chats { state.terminals.close(chat) }

        // ⌃⌘N on the page of the chats without a project stays on it: no chat is made before something is said.
        await desk.click(folder)
        sees(await desk.soon { desk.writes && state.path == folder && state.terminals.shown == nil }, "The page of the chats without a project has the keyboard: \(desk.focus)")
        let count = state.terminals.chats.count
        desk.type("Why")
        _ = await desk.soon { state.draft?.conversation?.draft == "Why" }
        state.perform(.looseChat)
        _ = await desk.soon(.milliseconds(700)) { false }
        sees(desk.writes && state.terminals.chats.count == count && state.terminals.shown == nil, "New Chat Without a Project on their page leaves the keyboard there and begins none: \(desk.focus), \(state.terminals.chats.count - count)")
        desk.type("?")
        sees(await desk.soon { state.draft?.conversation?.draft == "Why?" }, "and one writes on where one was: \(state.draft?.conversation?.draft ?? "-")")
        // From a project's page, and at once: what is typed is the question, not the project's.
        await desk.click(mac.path("shop"))
        state.perform(.looseChat)
        desk.type("And how?")
        sees(await desk.soon { state.path == folder && state.draft?.conversation?.draft == "Why?And how?" } && state.terminals.chats.count == count,
              "Typed at once after it, on a project's page, the words stand on the page that comes: \(state.draft?.conversation?.draft ?? "-")")
        for chat in state.terminals.chats { state.terminals.close(chat) }

        func pressed(_ letter: String, _ flags: NSEvent.ModifierFlags = []) -> Bool {
            WritingField.writes(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags, timestamp: 0, windowNumber: 0, context: nil, characters: letter,
                                                 charactersIgnoringModifiers: letter, isARepeat: false, keyCode: 0)!)
        }
        sees(["a", "Č", "7", "/", "@", ""].allSatisfy { pressed($0) } && pressed("v", .command) && pressed("e", .option), "Letters, figures, signs, an accent that begins and a paste are written")
        sees(["\r", "\t", " ", "\u{1B}", "\u{7F}", "\u{F700}", "\u{F72D}"].allSatisfy { !pressed($0) } && !pressed("n", .command) && !pressed("v", [.command, .shift]) && !pressed("a", .control),
              "Return, Tab, Space, Escape, Delete, the arrows and the commands are not")
    }

    private static func keyboardSource() throws {
        let launcher = try String(contentsOfFile: "Sources/Launcher.swift", encoding: .utf8)
        let ours = launcher.range(of: "WritingField.takes(event, in: main"), keys = launcher.range(of: "self.state.key(event, focus:")
        sees(ours != nil && keys != nil && ours!.lowerBound < keys!.lowerBound, "The app asks for the field before it deals with a key")
        let list = try String(contentsOfFile: "Sources/SidebarTop.swift", encoding: .utf8)
        sees(list.contains("found.allowsTypeSelect = false"), "The sidebar's list finds nothing by letters")
    }
}
