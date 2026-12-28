import AppKit
import SQLite3
import SwiftUI

// How long Go To… takes with five thousand made-up chats in sixty projects, half of them Claude Code's and the rest across the
// other nine. SHELLSTAR_TEST_ONLY=goto-speed, on demand: it writes some 300 MB into the run's own folder and says the figures. Real
// transcripts are larger, and a title that a transcript doesn't have is looked for in its last 4 MB: SHELLSTAR_GOTO_TIMES=4 makes
// them four times as large. SHELLSTAR_TEST_ONLY=goto-pictures draws the panel, the list and the sheets.

extension Tests {
    /// Fills a made-up home. The same chats in every run.
    private static func speedHome(_ world: SearchWorld, chats: Int, projects: Int) throws -> [String] {
        var seed: UInt64 = 88_172_645_463_325_252
        let times = Double(ProcessInfo.processInfo.environment["SHELLSTAR_GOTO_TIMES"] ?? "") ?? 1
        func next(_ below: Int) -> Int { seed ^= seed << 13; seed ^= seed >> 7; seed ^= seed << 17; return Int(seed % UInt64(below)) }
        let words = "cart total price login page button model cache list order code round fix check test build chat file line store coupon server window menu search".split(separator: " ").map(String.init)
        func text(_ count: Int) -> String { (0 ..< count).map { _ in words[next(words.count)] }.joined(separator: " ") }
        let now = Date().timeIntervalSince1970, acp = world.places.acp
        var folders: [String] = []
        for number in 0 ..< projects {
            let folder = world.root.path + "/Projects/project-\(number)"
            try fm.createDirectory(atPath: folder, withIntermediateDirectories: true)
            folders.append(folder)
        }
        // A megabyte to cut replies from, so that writing takes no longer than it must.
        let much = text(180_000), long = Array(much.utf8)
        func piece(_ size: Int) -> String { let from = next(max(1, long.count - size)); return String(decoding: long[from ..< min(long.count, from + size)], as: UTF8.self) }
        var threads: [String] = [searchThreads], open: [String] = [], hermes: [String] = [], goose: [String] = []
        let others = ["codex", "pi", "omp", "qwen", "copilot", "vibe", "opencode", "hermes", "goose"]
        for number in 0 ..< chats {
            let folder = folders[next(projects)], time = now - Double(number) * 1_800 - 60, title = text(3 + next(7)).capitalized, id = SearchWorld.id(number + 1)
            switch number % 2 == 0 ? "claude" : others[(number / 2) % others.count] {
            case "claude":
                // Most are small, some are many megabytes.
                let size = min(12_000_000, Int(times * exp(10.5 + 1.5 * (Double(next(1000) + next(1000) + next(1000) + next(1000)) / 1000 - 2) * 1.7)))
                var lines = SearchWorld.claude(id, [.person(title)], time: time), written = 0, at = 1
                while written < size {
                    let line = SearchWorld.claude(id, [.model(piece(200 + next(12_000)))], from: at, time: time)[0]
                    lines.append(line)
                    if number % 4 == 0 { lines.append(#"{"type":"ai-title","aiTitle":"\#(title)"}"#) }
                    written += line.utf8.count
                    at += 1
                }
                try world.write(world.places.claude.appendingPathComponent(Sessions.folderName(folder)).appendingPathComponent(id + ".jsonl"), lines.joined(separator: "\n") + "\n", time: time)
            case "codex":
                let file = world.places.codex.appendingPathComponent("sessions/2026/12/20/rollout-2026-12-20T18-00-00-\(id).jsonl")
                let usage = #"{"timestamp":"2026-12-20T18:00:01.000Z","type":"event_msg","payload":{"type":"token_count","info":{"last_token_usage":{"total_tokens":12000}}}}"#
                try world.write(file, #"{"timestamp":"2026-12-20T18:00:00.000Z","type":"session_meta","payload":{"id":"\#(id)","cwd":"\#(folder)"}}"# + "\n" + piece(60_000).split(separator: "\n").map { SearchWorld.json(["type": "response_item", "text": String($0)]) }.joined(separator: "\n") + "\n" + usage + "\n", time: time)
                threads.append(searchThread(id, file.path, folder, title, at: Int(time)))
            case "pi", "omp":
                let pi = number / 2 % others.count == 1, root = pi ? world.places.pi : acp.omp, name = (pi ? PiStore.pi : .omp).folderName(folder, home: world.places.home)
                try world.write(root.appendingPathComponent(name).appendingPathComponent("2026-12-21T02-04-57-447Z_\(id).jsonl"), searchPi(id, folder, title, piece(40_000)), time: time)
            case "qwen":
                let asked = SearchWorld.json(["type": "user", "cwd": folder, "timestamp": "2026-12-16T10:00:00.000Z", "uuid": "u", "message": ["role": "user", "parts": [["text": title]]]])
                try world.write(acp.qwen.appendingPathComponent("projects/\(Sessions.folderName(folder))/chats/\(id).jsonl"), asked + "\n" + SearchWorld.json(["type": "assistant", "text": piece(40_000)]) + "\n", time: time)
            case "copilot":
                let place = acp.copilot.appendingPathComponent(id)
                try world.write(place.appendingPathComponent("workspace.yaml"), "id: \(id)\ncwd: \(folder)\nname: \(title)\n", time: time)
                try world.write(place.appendingPathComponent("events.jsonl"), #"{"type":"session.start","data":{"context":{"cwd":"\#(folder)"}}}"# + "\n" + SearchWorld.json(["type": "user.message", "data": ["content": title]]) + "\n", time: time)
            case "vibe":
                let place = acp.vibe.appendingPathComponent("unified/" + id)
                try world.write(place.appendingPathComponent("CURRENT"), "1", time: time)
                try world.write(place.appendingPathComponent("meta.json"), SearchWorld.json(["session_id": id, "title": title, "environment": ["working_directory": folder]]), time: time)
            case "opencode": open.append("INSERT INTO session VALUES ('ses_\(String(format: "%026d", number))', NULL, '\(folder)', '\(title)', \(Int(time * 1000)), NULL)")
            case "hermes": hermes.append("INSERT INTO sessions (id, source, started_at, message_count, cwd, title, last_activity_at, archived, hidden) VALUES ('20261216_\(String(format: "%06d", number))_a1b2c3', 'cli', \(time), 4, '\(folder)', '\(title)', \(time), 0, 0)")
            default:
                goose.append("INSERT INTO sessions VALUES ('20261216_\(number)', '\(title)', 1, 'user', '\(folder)', '2026-12-16 10:00:00', NULL)")
                goose.append("INSERT INTO messages (session_id, role, content_json, created_timestamp) VALUES ('20261216_\(number)', 'user', '[]', \(Int(time)))")
            }
        }
        func book(_ url: URL, _ schema: String, _ more: [String]) throws {
            try fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            sqlite3_close(database(url, [schema, "BEGIN"] + more + ["COMMIT"]))
        }
        try book(world.places.codex.appendingPathComponent("state_5.sqlite"), threads[0], Array(threads.dropFirst()))
        let recorded = URL(fileURLWithPath: "Tests/Fixtures/acp-history", isDirectory: true)
        func schema(_ name: String) throws -> String { try String(contentsOf: recorded.appendingPathComponent(name + ".sql"), encoding: .utf8) }
        try book(acp.hermes, try schema("hermes"), ["source TEXT DEFAULT 'acp'", "started_at REAL DEFAULT 1797820000", "title TEXT DEFAULT 'x'", "message_count INTEGER DEFAULT 8", "last_activity_at REAL",
                                                    "archived INTEGER DEFAULT 0", "hidden INTEGER DEFAULT 0"].map { "ALTER TABLE sessions ADD COLUMN " + $0 } + hermes)
        try book(acp.goose, try schema("goose"), ["CREATE TABLE sessions (id TEXT PRIMARY KEY, name TEXT NOT NULL DEFAULT '', user_set_name BOOLEAN DEFAULT FALSE, session_type TEXT NOT NULL DEFAULT 'user', working_dir TEXT NOT NULL, updated_at TIMESTAMP, archived_at TIMESTAMP)"] + goose)
        try book(acp.opencode, try schema("opencode"), ["CREATE TABLE session (id text PRIMARY KEY, parent_id text, directory text NOT NULL, title text NOT NULL, time_updated integer NOT NULL, time_archived integer)"] + open)
        return folders
    }

    static func goToSpeed(_ temp: URL) async throws {
        let desk = try await LabelDesk(temp, "speed", fill: false), state = desk.state, clock = ContinuousClock()
        let chats = 5_000, folders = try speedHome(desk.world, chats: chats, projects: 60)
        for (index, folder) in folders.enumerated() { try desk.store.record(launch: folder, time: 2_000 - index, shown: 15) }
        state.reload()
        await state.settled()
        state.beginSearch()
        func ms(_ time: Duration) -> Double { time / .milliseconds(1) }
        func say(_ what: String, _ time: Duration, _ aim: String) { print(String(format: "SPEED %@: %.1f ms (aim %@)", what, ms(time), aim)) }

        let places = desk.world.places, ground = RollGround(state.projects.map { ($0.path, $0.pinned) }), listed = ChatRecords.Folders(ground.folders)
        for round in ["first", "second"] { say("all stamps, \(round)", clock.measure { _ = ChatRecords.survey(listed, views: [], places: places).records.count }, "under 1000") }

        // The panel, before anything was read. It is not put on the screen: what is measured is all that comes before that.
        let main = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1200, height: 800), styleMask: [.titled], backing: .buffered, defer: false)
        main.isReleasedWhenClosed = false
        let target = GoToMenuTarget(), menus = MainMenu.make(target: target, action: #selector(GoToMenuTarget.hit(_:)))
        let panel = GoToPanel(state: state)
        (panel.put, panel.take, panel.menu) = ({ _, _ in }, { _, _ in }, { menus.bar })
        say("the panel, made before it is asked for", clock.measure { panel.prepare() }, "-")
        let start = clock.now
        panel.open(over: main)
        panel.window?.contentView?.layoutSubtreeIfNeeded()
        panel.window?.displayIfNeeded()
        say("the panel", start.duration(to: .now), "under 100")
        var newest: Duration?, most = Duration.zero, last = clock.now
        while state.roll.busy {
            try await Task.sleep(for: .milliseconds(2))
            most = max(most, last.duration(to: .now))
            last = clock.now
            if newest == nil, state.roll.chats.count >= 500 { newest = start.duration(to: .now) }
        }
        say("the newest 500 titles", newest ?? .zero, "under 2000")
        say("all \(state.roll.chats.count) titles", start.duration(to: .now), "under 15000")
        say("the longest the window waited meanwhile", most, "under 50")
        panel.close()
        let again = clock.now
        panel.open(over: main)
        panel.window?.contentView?.layoutSubtreeIfNeeded()
        panel.window?.displayIfNeeded()
        say("the panel, once more", again.duration(to: .now), "under 100")
        state.roll.look(again: true)
        let later = clock.now
        await state.roll.settled()
        say("a later look", later.duration(to: .now), "under 300")

        // A letter to its rows, drawn.
        var letters: [Duration] = []
        for words in ["cart total", "login page", "coupon", "x", "project-1 round", "claude cache", "fix the build", "zzz"] {
            for end in 1 ... words.count {
                letters.append(clock.measure { panel.model.typed = String(words.prefix(end)); panel.window?.contentView?.layoutSubtreeIfNeeded(); panel.window?.displayIfNeeded() })
            }
        }
        letters.sort()
        say("a letter to its rows, in the middle", letters[letters.count / 2], "under 16")
        say("a letter to its rows, the slowest", letters[letters.count - 1], "under 50")
        say("finding alone", clock.measure { for _ in 0 ..< 20 { _ = GoTo.find(GoToQuestion("cart total")!, in: state.goToEntries([])) } } / 20, "-")
        say("the sidebar with \(state.projects.count) projects", clock.measure { for _ in 0 ..< 20 { _ = state.sidebar } } / 20, "-")
        state.shelf.open(state)
        state.shelf.everywhere = true
        say("Show All with every project", clock.measure { _ = state.shelf.made(state).rows.count }, "-")
        panel.close()
        main.close()
        withExtendedLifetime(target) {}
        // Beside those the recorded conversation that one of the fixtures brings along.
        let made = state.roll.chats.count { folders.contains($0.folder) }
        check(made == chats, "goto-speed: all of the \(chats) chats are in the list: \(made)")
        await desk.end()
    }

    // MARK: Pictures

    static func goToPictures(_ temp: URL) async throws {
        let folder = URL(fileURLWithPath: "build/goto", isDirectory: true)
        try? fm.removeItem(at: folder)
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        let desk = try await LabelDesk(temp, "pictures", fill: false), state = desk.state, world = desk.world, now = Date().timeIntervalSince1970
        let made: [(String, String, Double)] = [("Move the cart to signals", world.shop, 0.1), ("Add a discount code", world.shop, 2), ("Round totals to whole cents", world.shop, 21), ("Why is the cart slow?", world.shop, 36),
                                                ("Cookie is gone after a restart", world.notes, 15), ("Compare the two checkout pages", world.notes, 24), ("Discounts don’t add up", world.shop, 23)]
        for (index, chat) in made.enumerated() { try world.claude(index + 1, [.person(chat.0), .model("Yes.")], in: chat.1, time: now - chat.2 * 86_400) }
        await desk.roll()
        await desk.open(world.shop)
        state.terminals.add(OpenChat.still(folder: world.shop, model: large, phase: .running, title: "Fix the login loop: after I sign in, I am back at /login.", attention: true, call: ChatCall(headline: "Claude Code asks for permission", text: "approve Bash: npm test -- auth")))
        state.terminals.add(OpenChat.still(folder: world.notes, model: large, phase: .running, title: "Cache the model list, so that it isn’t read twice", activity: .working))
        if let chat = state.chats.first(where: { $0.title.hasPrefix("Round") }) { let noted = NotedChat(chat, folder: world.shop); state.setName("Rounding: the rule we keep", of: noted); state.pin(noted, true) }
        if let chat = state.chats.first(where: { $0.title.hasPrefix("Why") }) { state.hide(NotedChat(chat, folder: world.shop)) }
        await state.settled()
        let target = GoToMenuTarget(), menus = MainMenu.make(target: target, action: #selector(GoToMenuTarget.hit(_:))), commands = GoToCommand.all(in: menus.bar)
        func draw(_ view: some View, _ name: String, _ width: CGFloat, dark: Bool) async throws {
            let host = NSHostingView(rootView: view.padding(14).background(Color(white: dark ? 0.1 : 0.9)).environment(\.colorScheme, dark ? .dark : .light))
            let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: width + 28, height: 600), styleMask: .borderless, backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
            window.contentView = host
            for _ in 0 ..< 6 { host.layoutSubtreeIfNeeded(); try await Task.sleep(for: .milliseconds(40)) }
            window.setContentSize(NSSize(width: width + 28, height: host.fittingSize.height))
            for _ in 0 ..< 4 { host.layoutSubtreeIfNeeded(); try await Task.sleep(for: .milliseconds(40)) }
            guard let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) else { return }
            host.cacheDisplay(in: host.bounds, to: rep)
            try rep.representation(using: .png, properties: [:])?.write(to: folder.appendingPathComponent(name + (dark ? "-dark" : "-light") + ".png"))
            window.contentView = nil
            window.close()
        }
        for dark in [true, false] {
            for (name, typed) in [("Empty", ""), ("Typed", "co"), ("Cart", "cart"), ("Nothing", "voucher"), ("Command", "merge")] {
                let model = GoToModel(state)
                model.open(typed, commands: commands)
                await state.roll.settled()
                model.more()
                try await draw(GoToView(model: model).frame(width: 620), "Panel-" + name, 620, dark: dark)
                if name == "Cart" { try await draw(GoToView(model: model).frame(width: 400), "Panel-Narrow", 400, dark: dark) }
            }
            state.perform(.resume)
            await state.roll.settled()
            try await draw(ChatBrowser(state: state).frame(width: 640, height: 520), "All-Project", 640, dark: dark)
            state.shelf.everywhere = true
            state.shelf.showsHidden = true
            try await draw(ChatBrowser(state: state).frame(width: 640, height: 520), "All-Everywhere", 640, dark: dark)
            state.show(.projects)
            if let chat = state.chats.first(where: \.pinned) { try await draw(ChatNameSheet(name: chat.name, chat: NotedChat(chat, folder: world.shop), harness: "Claude Code", close: {}, save: { _ in }), "Rename", 460, dark: dark) }
        }
        withExtendedLifetime(target) {}
        print("Pictures in \(folder.path)")
        await desk.end()
    }
}
