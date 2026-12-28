import AppKit
import SwiftUI
import WebKit

// ⌘K, Go To…: what a few letters find and in which order, that going somewhere starts nothing, who has the keyboard after it, and
// the list of all chats behind it and behind Show All. SHELLSTAR_TEST_ONLY=goto runs these alone. No window is shown.

extension Tests {
    static func goTo(_ temp: URL) async throws {
        goToWords()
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
        check(all.state.roll.unsure == ["opencode"] && all.state.roll.chats.contains { $0.chat.harness == "opencode" }, "goto: a database that can't be read is said, and what was known of it stays")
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
        await state.settled()
        let copies = copies(of: "anzibar", in: world.root)
        check(copies.isEmpty, "goto: no file of the app's has a chat's title for it: \(copies)")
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
