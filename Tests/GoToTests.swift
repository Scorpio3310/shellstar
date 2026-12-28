import AppKit
import SwiftUI
import WebKit

// ⌘K, Go To…: what a few letters find and in which order, that going somewhere starts nothing, who has the keyboard after it, and
// the list of all chats behind it and behind Show All. SHELLSTAR_TEST_ONLY=goto runs these alone. No window is shown.

extension Tests {
    static func goTo(_ temp: URL) async throws {
        goToWords()
        try await goToOrder(temp)
        try await goToTrail(temp)
        try await goToLater(temp)
        try await goToThere(temp)
        try await goToRoll(temp)
        try await goToShelf(temp)
        try goToFolders(temp)
    }

    private static func fit(_ typed: String, _ name: String, _ beside: String...) -> Int? { GoToQuestion(typed).flatMap(GoToWords(name: name, beside: beside).fit) }
    /// A desk with Claude Code's chats: their names, and how long ago each was.
    private static func desk(_ temp: URL, _ name: String, shop: [String], notes: [String] = []) async throws -> LabelDesk {
        let desk = try await LabelDesk(temp, "goto-" + name, fill: false), now = Date().timeIntervalSince1970.rounded(.down)
        for (at, folder) in [(shop, desk.world.shop), (notes, desk.world.notes)].enumerated() {
            for (index, title) in folder.0.enumerated() { try desk.world.claude(at * 1000 + index + 1, [.person(title), .model("Yes.")], in: folder.1, time: now - Double(index + 1) * 86_400) }
        }
        await desk.roll()
        return desk
    }
    private static func names(_ rows: [GoToRow]) -> [String] {
        rows.map { row in
            switch row.what {
            case .project(let project): "project " + project.name
            case .open(let chat): "open " + SidebarWords.title(chat)
            case .command(let command): "command " + command.title
            case .earlier(_, let name, _): name
            case .inside(let words): "inside " + words
            case .openFolder: "folder"
            }
        }
    }

    // MARK: Words

    private static func goToWords() {
        let cases: [(String, String, String, Int?)] = [
            ("commit", "Commit…", "Chat", 1), ("commit", "Commit the cart", "", 2), ("com", "Commit…", "Chat", 2), ("cart com", "Commit the cart", "", 3), ("store", "coffee-store", "", 3),
            ("omm", "Commit…", "", 4), ("cart omm", "Commit the cart", "", 4), ("shop", "Commit…", "shop", 5), ("commit shop", "Commit the cart", "shop · main", 5),
            ("coupon", "Commit…", "Chat", nil), ("commit coupon", "Commit the cart", "shop", nil), ("RESITEV", "Moja rešitev", "", 3), ("rešitev", "Resitev za košarico", "", 2),
            ("login  loop", "Login loop", "", 1), ("/login", "Back at /login", "", 3), ("3 d", "3 doors", "", 2),
        ]
        let wrong = cases.filter { fit($0.0, $0.1, $0.2) != $0.3 }
        check(wrong.isEmpty, "goto: what fits, and how well: \(wrong.map { "\($0.0) in \($0.1): \(fit($0.0, $0.1, $0.2).map(String.init) ?? "nothing")" })")
        check(fit("loop login", "Login loop") == 3 && fit("login loop", "Login loop") == 1, "goto: two words in either order find the same")
        check(GoToQuestion("  ") == nil && GoToQuestion("") == nil, "goto: spaces alone ask nothing")
    }

    // MARK: Order

    private static func goToOrder(_ temp: URL) async throws {
        let desk = try await desk(temp, "order", shop: ["Why is the cart slow?", "Add a discount code", "Commit messages in the shop"], notes: ["The shop's notes", "Shopping list", "Moja rešitev"])
        let state = desk.state, world = desk.world
        let asks = OpenChat.still(folder: world.shop, model: large, phase: .running, title: "Mend the login", attention: true, call: ChatCall(headline: "Claude Code asks for permission", text: "approve Bash: npm test"))
        let calm = OpenChat.still(folder: world.shop, model: large, phase: .running, title: "Compare two pages"), seen = OpenChat.still(folder: world.shop, model: large, phase: .running, title: "Cache the list")
        for chat in [asks, calm, seen] { state.terminals.add(chat) }
        state.show(calm)
        state.trailed(sure: true)
        func found(_ typed: String, _ commands: [GoToCommand] = []) -> [String] { GoToQuestion(typed).map { names(GoTo.find($0, in: state.goToEntries(commands)).rows) } ?? [] }
        let shop = found("shop")
        check(shop == ["project shop", "Shopping list", "The shop's notes", "Commit messages in the shop", "open Mend the login", "open Compare two pages", "open Cache the list", "Why is the cart slow?", "Add a discount code"],
              "goto: a project comes first, then the names that have the word, then its open chats, those that need the person and the one seen last before the others, and its earlier ones by date: \(shop)")
        check(found("resitev") == ["Moja rešitev"] && found("cart why") == ["Why is the cart slow?"] && found("cart coupon").isEmpty, "goto: accents and the order of the words make no difference, and a word that is nowhere finds nothing")
        let bar = NSMenu(), menu = NSMenu(title: "Chat"), target = GoToMenuTarget()
        bar.addItem(withTitle: "Chat", action: nil, keyEquivalent: "").submenu = menu
        menu.autoenablesItems = false
        for (title, on) in [("Commit…", true), ("Compare…", true), ("Merge Back…", false)] {
            let item = menu.addItem(withTitle: title, action: #selector(GoToMenuTarget.hit(_:)), keyEquivalent: "")
            (item.target, item.isEnabled) = (target, on)
        }
        // And the window itself, as macOS puts it into the Window menu.
        let listed = GoToWindow()
        menu.addItem(withTitle: "shop (~/Sites/shop)", action: #selector(NSWindow.makeKeyAndOrderFront(_:)), keyEquivalent: "").target = listed
        let commands = GoToCommand.all(in: bar)
        check(commands.map(\.title) == ["Commit…", "Compare…", "Merge Back…"], "goto: the windows that macOS lists in the menu are no commands: \(commands.map(\.title))")
        check(found("com", commands) == ["open Compare two pages", "command Commit…", "command Compare…", "Commit messages in the shop"], "goto: equally good, open chats come before commands and those before earlier chats: \(found("com", commands))")
        check(found("comm", commands).first == "command Commit…" && found("commit", commands) == ["command Commit…", "Commit messages in the shop"], "goto: the name that is what was typed comes before the ones that begin with it")
        check(found("merge", commands).isEmpty, "goto: a command that can't be used is no row")

        // By the person's name and by the harness's; pinned before the newer ones.
        guard let old = state.roll.chats.first(where: { $0.chat.title == "Commit messages in the shop" }) else { return check(false, "goto: the chat to name") }
        state.setName("The rule we keep", of: NotedChat(old.chat, folder: old.folder))
        check(found("rule") == ["The rule we keep"] && found("commit messages") == ["The rule we keep"], "goto: a chat the person named is found by that name and by its harness's: \(found("commit messages"))")
        state.pin(NotedChat(state.labels.noted([old.chat])[0], folder: old.folder), true)
        check(Array(found("yes shop").prefix(1)).isEmpty && found("claude shop").filter { !$0.hasPrefix("open") } == ["The rule we keep", "Why is the cart slow?", "The shop's notes", "Add a discount code", "Shopping list"],
              "goto: among equals the pinned one is before the newer: \(found("claude shop"))")
        state.hide(NotedChat(state.labels.noted([old.chat])[0], folder: old.folder))
        check(found("rule").isEmpty && found("commit").isEmpty, "goto: a hidden one is not found by either name")
        withExtendedLifetime(target) {}
        await desk.end()
    }

    // MARK: Before a letter

    private static func goToTrail(_ temp: URL) async throws {
        let desk = try await desk(temp, "trail", shop: ["One"]), state = desk.state, world = desk.world
        let first = OpenChat.still(folder: world.shop, model: large, phase: .running, title: "First"), second = OpenChat.still(folder: world.notes, model: large, phase: .running, title: "Second")
        state.trail = []
        for chat in [first, second] { state.terminals.add(chat) }
        await desk.open(world.shop)
        state.trail = []
        let fresh = names(state.goToPlaces())
        check(fresh.prefix(2).sorted() == ["open First", "open Second"] && !fresh.contains("project shop") && fresh.contains("project notes") && fresh.count <= GoTo.places, "goto: after a fresh start the open chats, then the projects, without the one on show: \(fresh)")
        let model = GoToModel(state)
        state.trailed(sure: true)
        state.show(first)
        _ = await desk.soon { state.trail.first == .chat(first.id) }
        state.show(second)
        _ = await desk.soon { state.trail.first == .chat(second.id) }
        model.open(commands: [])
        check(names(model.rows) == ["open First", "project shop"] && model.chosen == model.rows.first?.id, "goto: where the person was, the newest first and chosen: \(names(model.rows))")
        model.go()
        check(state.terminals.shown === first, "goto: Return goes back to the chat before")
        model.open(commands: [])
        check(names(model.rows).first == "open Second", "goto: from there the other is first: \(names(model.rows))")
        model.go()
        check(state.terminals.shown === second, "goto: so ⌘K and Return, twice, are back where they began")
        // Arrows in the sidebar pass a chat, and it counts as soon as the panel opens.
        state.terminals.show(first)
        model.open(commands: [])
        check(names(model.rows).first == "open Second" && state.trail.first == .chat(first.id), "goto: the place on show is noted as the panel opens")
        state.terminals.close(second)
        model.open(commands: [])
        check(!names(model.rows).contains("open Second"), "goto: a chat that was closed is no place any more")
        model.typed = "x"
        model.open(commands: [])
        check(model.typed.isEmpty, "goto: it opens empty each time")
        await desk.end()
    }

    // MARK: What comes later, and nothing

    private static func goToLater(_ temp: URL) async throws {
        let desk = try await desk(temp, "later", shop: (0 ..< 214).map { "Coupon number \($0)" }), state = desk.state, world = desk.world, model = GoToModel(state)
        model.open(commands: [])
        model.typed = "coupon"
        check(model.rows.count == 50 && model.of == 214 && model.foot == "50 of 214", "goto: at most fifty rows, and the foot says of how many: \(model.rows.count), \(model.foot ?? "nothing")")
        for _ in 0 ..< 60 { model.move(1) }
        check(model.chosen == model.rows.last?.id, "goto: the arrows stop at the end")
        for _ in 0 ..< 60 { model.move(-1) }
        check(model.chosen == model.rows.first?.id, "goto: and at the beginning")

        // Found later for the same letters: under what stands, and the chosen row stays.
        model.typed = "number 21"
        model.move(2)
        let before = model.rows.map(\.id), chosen = model.chosen
        try world.claude(900, [.person("Number 21 is new"), .model("Yes.")], time: Date().timeIntervalSince1970 - 60)
        state.roll.look(again: true)
        await state.roll.settled()
        model.more()
        check(Array(model.rows.map(\.id).prefix(before.count)) == before && names(model.rows).last == "Number 21 is new" && model.chosen == chosen, "goto: what is found later stands under the rows there, and the chosen one stays: \(names(model.rows))")
        model.typed = "number 21 "
        model.typed = "number 21"
        check(names(model.rows).first == "Number 21 is new", "goto: the next letter sorts anew")

        // Nothing.
        model.typed = "voucher"
        check(model.rows.isEmpty && model.nothing == "Nothing is called “voucher”." && model.chosen == nil, "goto: nothing is called so: \(model.nothing ?? "-")")
        state.roll.look(again: true)
        model.more()
        check(state.roll.busy && model.nothing == "Nothing yet.", "goto: that is not said while earlier chats are being read: \(model.nothing ?? "-")")
        await state.roll.settled()
        model.more()
        check(model.nothing == "Nothing is called “voucher”.", "goto: but once they are")
        let bar = NSMenu(), menu = NSMenu(title: "Chat"), target = GoToMenuTarget()
        bar.addItem(withTitle: "Chat", action: nil, keyEquivalent: "").submenu = menu
        menu.autoenablesItems = false
        let merge = menu.addItem(withTitle: "Merge Back…", action: #selector(GoToMenuTarget.hit(_:)), keyEquivalent: "")
        (merge.target, merge.isEnabled) = (target, false)
        model.open("merge", commands: GoToCommand.all(in: bar))
        check(model.rows.isEmpty && model.nothing == "“Merge Back…” is in the Chat menu, but can’t be used right now.", "goto: a command that can't be used says so where nothing else is found: \(model.nothing ?? "-")")
        try world.claude(901, [.person("Merge the two lists"), .model("Yes.")])
        state.roll.look(again: true)
        await state.roll.settled()
        model.more()
        check(names(model.rows) == ["Merge the two lists"] && model.nothing == nil, "goto: and not where something is: \(names(model.rows))")
        withExtendedLifetime(target) {}

        // The words that were said, only where that search is on.
        check(await desk.searches(), "goto: the search inside chats is on")
        model.open("voucher", commands: [])
        await state.roll.settled()
        model.more()
        check(names(model.rows) == ["inside voucher"] && model.nothing == "Nothing is called “voucher”.", "goto: with Search Inside Chats on it offers to look there: \(names(model.rows))")
        model.go()
        check(state.search == "voucher" && state.searching, "goto: and puts the words into the sidebar's search")
        await desk.end()
    }

    // MARK: Going there

    private static func goToThere(_ temp: URL) async throws {
        let desk = try await desk(temp, "there", shop: ["Round the totals", "Cookie is gone"], notes: ["Plan the week"]), state = desk.state, world = desk.world, model = GoToModel(state)
        var closed = 0
        model.close = { closed += 1 }
        await desk.open(world.shop)
        state.search = "not"
        model.open("week", commands: [])
        model.go()
        check(await desk.soon { state.terminals.shown != nil }, "goto: Return opens an earlier chat")
        guard let chat = state.terminals.shown, let conversation = chat.conversation else { return check(false, "goto: in the Chat view") }
        _ = await desk.soon { conversation.loaded && !conversation.turns.isEmpty }
        check(chat.surface == .chat && chat.conversationID == SearchWorld.id(1001) && state.path == world.notes && conversation.turns.count == 1 && conversation.phase == .resting, "goto: as it was left, in its project, with its turns read")
        check(desk.started.get() == 0 && desk.handed.get().isEmpty && chat.process == nil && !state.terminals.chats.contains(where: \.running), "goto: and nothing was started: no engine, no harness, no shell")
        check(closed == 1 && state.search.isEmpty, "goto: the panel went, and what was typed in the sidebar's search")
        model.open("week", commands: [])
        check(names(model.rows) == ["open Plan the week"], "goto: open, it is found once, as an open one: \(names(model.rows))")

        // ⌘Return: the project of a chat, and nothing on the others.
        model.go(project: true)
        check(state.terminals.shown == nil && state.path == world.notes && closed == 2, "goto: ⌘Return on a chat shows its project")
        model.open("totals", commands: [])
        model.go(project: true)
        check(state.path == world.shop && state.terminals.shown == nil && state.terminals.chats.count == 1, "goto: on an earlier one too, and it isn't opened")
        let target = GoToMenuTarget(), bar = NSMenu(), menu = NSMenu(title: "File")
        bar.addItem(withTitle: "File", action: nil, keyEquivalent: "").submenu = menu
        let item = menu.addItem(withTitle: "Zebra…", action: #selector(GoToMenuTarget.hit(_:)), keyEquivalent: "")
        item.target = target
        model.open("zebra", commands: GoToCommand.all(in: bar))
        model.go(project: true)
        check(target.hits == 0 && closed == 3, "goto: on a command ⌘Return does nothing")
        model.go()
        check(target.hits == 1 && closed == 4, "goto: Return chooses it, once the panel has gone")
        target.can = false
        model.open("zebra", commands: GoToCommand.all(in: bar))
        check(model.rows.isEmpty, "goto: a command says itself whether it can")
        target.can = true
        model.open("zebra", commands: GoToCommand.all(in: bar))
        target.can = false
        model.go()
        check(target.hits == 1, "goto: and is asked once more before it acts")
        model.open("notes", commands: [])
        model.go()
        check(state.path == world.notes && state.drafts.focus == world.notes, "goto: a project is its page, with the cursor in the field")

        // A chat that is gone from its harness's records.
        await state.roll.settled()
        model.open("cookie", commands: [])
        try fm.removeItem(at: world.transcript(2, world.shop))
        let count = state.terminals.chats.count, before = closed
        model.go()
        model.go()
        check(await desk.soon { model.foot == "That chat is gone. Claude Code doesn’t have it any more." } && state.terminals.chats.count == count && closed == before, "goto: a chat that is gone isn't opened, and it is said: \(model.foot ?? "nothing")")
        model.more()
        check(!names(model.rows).contains("Cookie is gone"), "goto: its row goes")
        model.typed = "co"
        check(model.foot?.hasPrefix("That chat") != true, "goto: and the line with the next letter")
        await desk.end()
    }

    // MARK: The list of all chats

    /// A repository made by hand, with a linked worktree beside it.
    private static func worktree(of project: String, _ branch: String) throws -> String {
        let git = URL(fileURLWithPath: project + "/.git"), tree = URL(fileURLWithPath: project + "-worktrees/" + branch), data = git.appendingPathComponent("worktrees/" + branch)
        for folder in [git, tree, data] { try fm.createDirectory(at: folder, withIntermediateDirectories: true) }
        try "ref: refs/heads/main\n".write(to: git.appendingPathComponent("HEAD"), atomically: true, encoding: .utf8)
        try "ref: refs/heads/\(branch)\n".write(to: data.appendingPathComponent("HEAD"), atomically: true, encoding: .utf8)
        try "../..\n".write(to: data.appendingPathComponent("commondir"), atomically: true, encoding: .utf8)
        try "\(tree.path)/.git\n".write(to: data.appendingPathComponent("gitdir"), atomically: true, encoding: .utf8)
        try "gitdir: \(data.path)\n".write(to: tree.appendingPathComponent(".git"), atomically: true, encoding: .utf8)
        return tree.path
    }

    private static func goToRoll(_ temp: URL) async throws {
        // Every harness's, as its own list has it.
        let all = try await LabelDesk(temp, "goto-all")
        await all.roll()
        let rolled = all.state.roll.chats
        check(Set(rolled.map(\.chat.harness)) == Histories.readable && rolled.count == 10 && all.state.roll.whole && all.state.roll.unsure.isEmpty, "goto: the list has a chat of each of the ten harnesses: \(rolled.map(\.id))")
        for folder in [all.world.shop, SearchWorld.live] {
            await all.open(folder)
            for chat in all.state.chats {
                let own = rolled.first { $0.id == chat.key }
                check(own?.folder == folder && own?.chat.title == chat.title && own?.chat.model == chat.model && own?.chat.tokens == chat.tokens, "goto: \(chat.harness): it is as its harness's own list has it: \(own?.chat.title ?? "-"), \(own?.chat.model ?? "-") \(own?.chat.tokens ?? -1), and there \(chat.title), \(chat.model) \(chat.tokens)")
            }
        }
        try Data("no database".utf8).write(to: all.world.places.acp.opencode)
        all.state.roll.look(again: true)
        await all.state.roll.settled()
        let model = GoToModel(all.state)
        model.open("chat", commands: [])
        await all.state.roll.settled()
        check(all.state.roll.unsure == ["opencode"] && model.foot == "OpenCode’s chats can’t be read right now." && all.state.roll.chats.contains { $0.chat.harness == "opencode" }, "goto: a database that can't be read is said, and what was known of it stays: \(model.foot ?? "nothing")")
        await all.end()

        // More than a page's list holds, and those of a worktree.
        let desk = try await desk(temp, "roll", shop: (1 ... 60).map { "Zanzibar \($0)" }), state = desk.state, world = desk.world
        let tree = try worktree(of: world.shop, "idea")
        try world.claude(700, [.person("Work on the idea"), .model("Yes.")], in: tree)
        state.roll.look(again: true)
        await state.roll.settled()
        await desk.open(world.shop)
        check(state.chats.count == 50 && state.roll.chats.count == 61, "goto: the page has the newest fifty, this list every one: \(state.chats.count), \(state.roll.chats.count)")
        let own = state.roll.chats.first { $0.folder == tree }
        check(own?.place == world.shop && own?.branch == "idea", "goto: a chat in a worktree is its project's, with the branch: \(own?.place ?? "-"), \(own?.branch ?? "-")")
        check(state.roll.chats.map(\.chat.time) == state.roll.chats.map(\.chat.time).sorted(by: >), "goto: the newest first")
        let opened = state.roll.opened
        state.roll.look(again: true)
        await state.roll.settled()
        check(state.roll.opened == opened && state.roll.chats.count == 61, "goto: a second look reads no record that is as it was: \(state.roll.opened - opened)")
        try SearchWorld.add(SearchWorld.claude(SearchWorld.id(5), [.person("More")], from: 9).joined(separator: "\n") + "\n", to: world.transcript(5, world.shop))
        try fm.removeItem(at: world.transcript(6, world.shop))
        state.roll.look(again: true)
        await state.roll.settled()
        check(state.roll.opened == opened + 1 && state.roll.chats.count == 60 && state.roll.chats.first?.chat.id == SearchWorld.id(5), "goto: only the one that changed, and one that is gone leaves: \(state.roll.opened - opened), \(state.roll.chats.count)")
        let looked = state.roll.version
        state.roll.look()
        check(!state.roll.busy && state.roll.version == looked, "goto: and it isn't asked again at every opening")

        // What five thousand of them take in memory, each with a title and an id of its own.
        let before = mstats().bytes_used, many = (0 ..< 5_000).map { number -> RolledChat in
            var chat = Chat(id: SearchWorld.id(number), title: "Made-up chat \(number) with a title as long as most of them", time: now, model: String(decoding: Array("Qwen3.8-27B-\(number)".utf8), as: UTF8.self))
            chat.harness = "claude"
            var one = RolledChat(chat: chat, folder: world.shop, place: world.shop, branch: nil, stamp: "\(number)797400000000000.182736", words: GoToWords())
            one.words = ChatRoll.words(one)
            return one
        }
        let taken = Double(mstats().bytes_used - before) / 1_000_000
        check(many.count == 5_000 && taken < 10, "goto: five thousand chats take less than ten megabytes: \(taken)")

        // Their titles are in memory alone.
        let goto = GoToModel(state)
        goto.open("zanzibar", commands: [])
        await state.settled()
        let copies = copies(of: "anzibar", in: world.root)
        check(goto.of == 59 && copies.isEmpty, "goto: no file of the app's has a chat's title for it: \(goto.of), \(copies)")
        await desk.end()
    }

    /// The files below a folder, but for the harnesses' own, that have the word in their raw bytes.
    private static func copies(of word: String, in root: URL) -> [String] {
        var found: [String] = []
        for case let url as URL in fm.enumerator(at: root, includingPropertiesForKeys: nil) ?? .init() where !url.path.contains("/home/") {
            if let data = try? Data(contentsOf: url), data.range(of: Data(word.utf8)) != nil { found.append(url.lastPathComponent) }
        }
        return found
    }

    // MARK: Show All

    private static func goToShelf(_ temp: URL) async throws {
        let desk = try await desk(temp, "shelf", shop: ["Round the totals", "Cookie is gone", "Add a code"], notes: ["Plan the week"]), state = desk.state, world = desk.world
        let tree = try worktree(of: world.shop, "idea")
        try world.claude(700, [.person("Work on the idea"), .model("Yes.")], in: tree, time: Date().timeIntervalSince1970 - 40)
        await desk.open(world.shop)
        state.roll.look(again: true)
        await state.roll.settled()
        state.perform(.resume)
        await state.roll.settled()
        func shown() -> [String] { state.chatOptions.map(\.name) }
        check(shown() == ["Work on the idea", "Round the totals", "Cookie is gone", "Add a code"], "goto: Show All has the project's chats, those of its worktrees too: \(shown())")
        state.shelf.everywhere = true
        check(shown().count == 5 && shown().contains("Plan the week"), "goto: and with All Projects those of every project: \(shown())")
        state.chatSearch = "week plan"
        check(shown() == ["Plan the week"] && state.shelf.made(state).groups.map(\.title) == [nil], "goto: its search finds as Go To… does, without headings: \(shown())")
        guard let week = state.chatOptions.first else { return check(false, "goto: another project's chat") }
        state.setChatPlace(.terminal)
        await state.settled()
        state.resume(week)
        _ = await desk.soon { !desk.handed.get().isEmpty || !state.notice.isEmpty }
        let went = desk.handed.get().last ?? []
        check(went.contains(world.notes) && went.last == SearchWorld.id(1001) && state.path == world.notes && state.screen == .projects, "goto: another project's chat goes on there: its project is chosen first: \(went), \(state.notice)")
        await desk.open(world.shop)
        state.perform(.resume)
        check(!state.shelf.everywhere && shown().count == 4, "goto: the list opens on its project again")
        state.show(.projects)

        // The headings.
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        calendar.firstWeekday = 2
        let now = Date(timeIntervalSince1970: 1_798_416_000)   // Monday, 28 December 2026, 00:00 UTC, and twelve hours.
        let at = now.addingTimeInterval(43_200)
        func day(_ ago: Double) -> String { ChatShelf.day(at.addingTimeInterval(-ago * 86_400), now: at, calendar: calendar) }
        let days = [0, 0.4, 1, 3, 30, 70, 440].map(day)
        check(days == ["Today", "Today", "Yesterday", "December", "November", "October", "October 2025"], "goto: by day and month, and with the year where it is another: \(days)")
        let friday = at.addingTimeInterval(4 * 86_400)
        check(ChatShelf.day(friday.addingTimeInterval(-3 * 86_400), now: friday, calendar: calendar) == "This Week", "goto: and this week's: \(ChatShelf.day(friday.addingTimeInterval(-3 * 86_400), now: friday, calendar: calendar))")
        await desk.end()
    }

    // MARK: Two hundred folders

    private static func goToFolders(_ temp: URL) throws {
        let store = Store(temp.appendingPathComponent("goto-folders"))
        for number in 1 ... 220 { try store.record(launch: "/tmp/folder-\(number)", time: 1000 + number, shown: 15) }
        let kept = try store.projects().map(\.path)
        check(kept.count == Store.mostFolders && kept.first == "/tmp/folder-220" && kept.contains("/tmp/folder-204"), "goto: the sixteenth folder stays, and the two hundredth: \(kept.count)")
        try store.edit("/tmp/folder-150", operation: "toggle")
        // The Terminal menu, by its own functions.
        let script = try String(contentsOfFile: "Shellstar.command", encoding: .utf8)
        let functions = try ["load_recents", "load_pins", "listable", "is_pinned", "build_items"].map { name -> String in
            guard let from = script.range(of: "\n" + name + "() {"), let to = script[from.upperBound...].range(of: name == "listable" ? "\n" : "\n}\n") else { throw LauncherError.script }
            return String(script[from.lowerBound ..< to.upperBound])
        }.joined(separator: "\n")
        let words = "RECENTS_FILE='\(store.file("recent-folders").path)'; PINS_FILE='\(store.file("pinned-folders").path)'; MAX_RECENTS=15; SEL=0\n" + functions + "\nbuild_items; echo \"$IT_N $NPINS ${IT_P[0]} ${IT_P[1]} ${IT_P[15]}\""
        let task = Process(), pipe = Pipe()
        task.executableURL = URL(fileURLWithPath: "/bin/bash")
        task.arguments = ["-c", words]
        task.standardOutput = pipe
        try task.run()
        let said = String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        task.waitUntilExit()
        check(said == "16 1 /tmp/folder-150 /tmp/folder-220 /tmp/folder-206", "goto: the Terminal menu still shows the pinned one and fifteen: \(said)")
    }
}

/// Where a check's menu sends its items.
@MainActor final class GoToMenuTarget: NSObject, NSMenuItemValidation {
    var hits = 0, last: Int?, can = true
    @objc func hit(_ sender: NSMenuItem) { (hits, last) = (hits + 1, sender.tag) }
    func validateMenuItem(_ item: NSMenuItem) -> Bool { can }
}
