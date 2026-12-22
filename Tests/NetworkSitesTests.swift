import AppKit
import Foundation
import Synchronization
import SwiftUI

// Your Sites: what a list takes, what the project's settings believe, and which chats get what. No check comes near the
// person's Keychain: without a vault of its own a `NetworkBook` has none.
extension Tests {
    static func networkSites(_ root: URL) async throws {
        check(NetworkBook.vault == nil, "The checks have no Keychain")
        networkSitesTyped()
        networkSitesWords()
        try await networkSitesBook(root)
        try await networkSitesChats(root)
    }

    /// A vault in memory, which counts how often it is asked.
    final class NetworkVaultStandIn: NetworkVault {
        struct State { var word: NetworkVaultWord, reads = 0, writes = 0, takes = true, wait: Duration = .zero, locked = false }
        let state: Mutex<State>
        init(_ word: NetworkVaultWord = .empty, wait: Duration = .zero) { state = Mutex(State(word: word, wait: wait)) }
        func read() -> NetworkVaultWord {
            let wait = state.withLock { $0.reads += 1; return $0.wait }
            if wait > .zero { Thread.sleep(forTimeInterval: Double(wait.components.seconds) + Double(wait.components.attoseconds) / 1e18) }
            return state.withLock { $0.locked ? .locked : $0.word }
        }
        var open: Bool { state.withLock { !$0.locked } }
        func write(_ data: Data?) -> Bool {
            state.withLock { state in
                state.writes += 1
                if state.locked { return false }
                if state.takes { state.word = data.map(NetworkVaultWord.holds) ?? .empty }
                return state.takes
            }
        }
        var now: State { state.withLock { $0 } }
    }

    private static func networkSitesTyped() {
        let sites = ["youtube.com": "youtube.com", " YouTube.com. ": "youtube.com", "https://www.youtube.com/watch?v=1#t": "youtube.com", "http://user:pw@api.github.com:8443/x": "api.github.com",
                     "*.example.com": "example.com", ".example.com": "example.com", "www.gov.uk.example": "gov.uk.example", "me.github.io": "me.github.io", "shop.co.uk": "shop.co.uk", "nas.local": "nas.local",
                     "bücher.example": "xn--bcher-kva.example", "t.co": "t.co", "www.si": "www.si"]
        for (text, name) in sites { check(NetSite.typed(text) == .site(name), "“\(text)” is the site \(name): \(NetSite.typed(text))") }
        for text in ["", "  ", "https://"] { check(NetSite.typed(text) == .empty, "“\(text)” is nothing yet: \(NetSite.typed(text))") }
        for text in ["y", "youtube", "com", "https://youtube", "www."] {
            if case .unfinished = NetSite.typed(text) {} else { check(false, "“\(text)” is not finished, and nothing to complain about: \(NetSite.typed(text))") }
        }
        let refused = ["my github page", "you tube.com", "a..b.example", "-a.example", "a-.example", "a_b!.example", "name.example:http", "192.168.1.50:8080", "8.8.8.8", "[fe80::1]:80", "2606:4700::1", "127.1",
                       "0x7f.1", "2130706433", "localhost", "localhost:5173", "a.localhost", "127.0.0.1", "::1", "github.io", "www.github.io", "vercel.app", "co.uk", "com.au", "bü cher.example", "a%20b.example"]
        for text in refused { if case .no(let why) = NetSite.typed(text) { check(why.hasSuffix(".") && !why.lowercased().contains("proxy"), "Why, in a sentence: \(why)") } else { check(false, "“\(text)” is refused: \(NetSite.typed(text))") } }
        check(NetSite.typed("github.io") == .no("github.io holds many people’s sites. Enter one, such as name.github.io.") && NetSite.typed("co.uk") == .no("co.uk is only an ending. Enter a whole address, such as example.co.uk."),
              "An ending that many people share is none")
        check(["github.io", "com", "co.uk", "localhost", "8.8.8.8", "a b.example", "", "*.example.com"].allSatisfy { NetSite.listed($0) == nil } && NetSite.listed("Example.COM") == "example.com", "nor below the field, whoever says it")
        let field = { AddSite.words(NetSite.typed($0), blocked: ["youtube.com"]) }
        check(field("") == "Such as youtube.com" && field("youtube.com") == "youtube.com is blocked already." && field("example.com") == "Blocks example.com and everything under it, such as www.example.com.",
              "The field says what it makes of the words: \(field("example.com"))")
        LocalNames.standIn(hosts: "127.0.0.1 shop.test")
        defer { LocalNames.stand.withLock { $0 = nil } }
        let letting = { AddSite.words(NetSite.typed($0), blocked: ["youtube.com"], letting: true, allowed: ["github.com"]) }
        check(letting("example.com") == "Allows example.com, with or without www. before it, and no other name under it." && letting("github.com") == "github.com is allowed already." && letting("nas.local").hasPrefix("nas.local can’t be allowed by its name.")
              && letting("youtube.com").hasPrefix("Allows youtube.com") && letting("shop.test") == "shop.test is on this Mac, so it is always reached." && field("shop.test").hasPrefix("Blocks shop.test"),
              "and with the internet blocked what it lets through, which is less than a block takes: \(letting("example.com"))")
    }

    /// A row of Your Sites.
    static func stand(_ name: String, _ word: SiteStand.Word, shares: Bool = false, here: Bool = false) -> SiteStand {
        var made = SiteStand(OwnSite(name: name), always: false, keeping: .kept)
        (made.word, made.shares, made.here) = (word, shares, here)
        return made
    }

    private static func networkSitesWords() {
        let hub = NetworkHub(), chat = UUID()
        hub.set(chat, NetSwitches())
        var noted = 0
        hub.ruled = { _ in noted += 1 }
        hub.arrange(chat) { $0.set("youtube.com", on: false, given: true) }
        hub.block(chat, site: "API.example.com")
        check(hub.rules[chat]?.sites == ["youtube.com", "api.example.com"] && hub.list(chat).given == ["youtube.com"] && noted == 2, "What is off is the chat's rule: \(hub.list(chat))")
        hub.unblock(chat, site: "youtube.com")
        check(hub.rules[chat]?.sites == ["api.example.com"] && hub.list(chat) == ChatSites(off: ["api.example.com"], on: ["youtube.com"]) && noted == 3,
              "Switched on it stays in the list, as the chat's own word: \(hub.list(chat))")
        hub.arrange(chat) { $0.set("github.io", on: false); $0.set("com", on: true) }
        hub.arrange(chat) { $0.set("youtube.com", on: true) }
        check(hub.list(chat).all.map(\.name) == ["api.example.com", "youtube.com"] && noted == 3, "What is no site of a list never gets into one, and nothing changed tells nobody")
        hub.arrange(chat) { $0.remove("api.example.com"); $0.remove("youtube.com") }
        check(hub.list(chat).isEmpty && hub.rules[chat] == nil && hub.listed[chat] == nil, "Removed, nothing is left")
        hub.unruled = { _ in true }
        hub.block(chat, site: "youtube.com")
        check(hub.rules.isEmpty, "A chat that can have no rules gets none")
        hub.unruled = nil
        hub.set(chat, NetSwitches(rules: NetRules(sites: ["youtube.com"])))
        hub.give(chat, [OwnSite(name: "youtube.com"), OwnSite(name: "github.com", on: true)])
        check(hub.list(chat) == ChatSites(off: ["youtube.com"], on: ["github.com"], given: ["youtube.com", "github.com"]), "A new chat has its project's list")
        hub.forget(chat)
        check(hub.listed.isEmpty && hub.rules.isEmpty, "A closed one leaves none")

        let off = OwnSite(name: "youtube.com"), on = OwnSite(name: "api.github.com", on: true)
        let npm = Set([true, false].compactMap { NetAllowance(host: "registry.npmjs.org", commands: $0) })
        func says(_ stand: SiteStand, above: String? = nil, blocked: Bool, from: String? = nil) -> String { NetworkWords.site(stand, above: above, blocked: blocked, from: from, harness: "Claude Code") }
        let shut = stand(off.name, .blocked), said = stand(on.name, .unsaid), passed = stand("registry.npmjs.org", .allowed(npm))
        check(says(shut, blocked: false, from: "coffee-store") == "Blocked · coffee-store" && says(shut, blocked: true, from: "this chat") == "Blocked · this chat" && says(said, blocked: false, from: "this chat") == "Not blocked now · this chat"
              && says(said, above: "github.com", blocked: false) == "Blocked with github.com" && says(said, blocked: true) == "Blocked, as everything else is"
              && says(passed, blocked: true, from: "this chat") == "Allowed · this chat" && says(passed, blocked: false) == "Not blocked now", "Each row says what is so now")
        check(says(stand(passed.name, .allowed(npm.filter(\.commands))), blocked: true) == "Allowed for commands" && says(stand(passed.name, .allowed(npm.filter { !$0.commands })), blocked: true) == "Allowed for Claude Code"
              && says(stand(passed.name, .allowed(npm), shares: true), blocked: true) == "Allowed, with others at its provider" && says(stand("shop.test", .blocked, here: true), blocked: true, from: "this chat") == "On this Mac, always reached",
              "and for whom, and what else comes with it; a name of this Mac is always reached")
        check(NetworkWords.from(nil, .waiting, passes: true) == "this chat, stored once your Keychain is open" && NetworkWords.from(nil, .waiting) == "this chat" && NetworkWords.from(nil, .kept, passes: true) == "this chat"
              && NetworkWords.untold(.reading, locked: true) == "Your Keychain is locked. This chat stays blocked until it is open." && NetworkWords.untold(.reading, new: true, locked: true) == NetworkWords.untold(.reading, locked: true)
              && NetworkWords.untold(.read, locked: true) == NetworkWords.untold(.read) && NetworkWords.untold(.refused, locked: true) == NetworkWords.untold(.refused), "While the Keychain is locked the page says so, of what waits for it alone")
        check(NetworkWords.from(nil, .unkept, passes: true) == "this chat, only until Shellstar quits" && NetworkWords.from(nil, .unkept) == "this chat" && NetworkWords.from("coffee-store", .unkept, passes: true) == "coffee-store, only until Shellstar quits", "What the Keychain didn't take says so")
        let reach = { (stand: SiteStand, blocked: Bool) in stand.reached(blocked: blocked, above: nil) }
        check([(shut, false, false), (shut, true, false), (said, false, true), (said, true, false), (passed, true, true), (passed, false, true), (stand("shop.test", .unsaid, here: true), true, true)].allSatisfy { reach($0.0, $0.1) == $0.2 }
              && !said.reached(blocked: false, above: "github.com") && !passed.reached(blocked: true, above: "npmjs.org"),
              "A switch is on for what can be reached: one that was only not blocked is not let through once the internet is blocked")
        let one = ChatSites(off: ["youtube.com"])
        func held(_ list: ChatSites, enclosed: Bool, holds: Bool, wait: Bool = false, blocked: Bool = false, over: Bool = false) -> String? {
            NetworkWords.held(list, enclosed: enclosed, holds: holds, wait: wait ? NetworkWait(switches: NetSwitches()) : nil, blocked: blocked, over: over)
        }
        check(held(one, enclosed: false, holds: false, wait: true)?.hasSuffix("until the reply has ended.") == true && held(one, enclosed: false, holds: false)?.hasSuffix("until the chat starts again.") == true,
              "What doesn't hold for every program yet is said")
        check(held(one, enclosed: true, holds: true)?.hasPrefix("While a site is blocked, ssh") == true && held(ChatSites(), enclosed: true, holds: true)?.contains("until this chat starts again") == true
              && held(ChatSites(), enclosed: false, holds: true) == nil && held(one, enclosed: true, holds: true, blocked: true) == nil && held(one, enclosed: false, holds: false, over: true) == nil, "and what no longer works, as long as it doesn't")
        check(NetworkWords.block(on: true, wait: nil, place: nil, allowed: 0, lan: true, harness: "claude") == "Only this Mac, the model on it and your network.", "Block Internet says so where the local network is open")
        let words = [NetworkWords.costs("Claude Code"), NetworkWords.block("youtube.com", harness: "Claude Code").text, NetworkWords.lan(on: true, blocked: true), NetworkWords.doubt.text, NetworkWords.lanHelp,
                     NetworkSheet.costs("claude"), NetworkSheet.costs("codex"), NetworkSheet.costs("hermes")]
        check(words.allSatisfy { !$0.lowercased().contains("proxy") && !$0.contains("allow") }, "In words for people who don't know what a proxy is, and none that blocks speaks of allowing")
        check(words[1].contains("youtube.com is blocked for every program of this chat") && words[1].contains("Only Block Internet stops everything.") && !words[1].contains("Nothing"), "and no more is promised than holds: \(words[1])")
        check(NetworkSheet.costs("codex").hasPrefix("New Codex chats don’t start here while one is blocked. Codex keeps its commands off") && PickerState.sitesRefused("claude") == nil && PickerState.sitesRefused("openclaw")?.contains("Block Internet works") == true,
              "Where it can't hold it says so")
        let row = { ProjectSetting.network($0, doubted: $1, blocked: $2, terminal: $3) }, two = ProjectNetwork(sites: [off, OwnSite(name: "a.example"), on])
        check(row(ProjectNetwork(), false, false, true).value == "Open" && row(ProjectNetwork(), false, false, true).note == nil && row(two, false, false, false).value == "2 sites blocked" && row(two, false, true, false).value == "Blocked"
              && row(two, true, false, false).warns && row(two, false, false, true).note == "Chats that open in Terminal can’t be kept off the internet or a site", "The project's line")
    }

    private static func networkSitesBook(_ root: URL) async throws {
        let base = root.appendingPathComponent("sites-book"), store = Store(base), place = store.file(NetworkBook.file), shop = "/projects/coffee-store", other = "/projects/studio"
        try fm.createDirectory(at: base, withIntermediateDirectories: true)
        func book(_ vault: any NetworkVault) async -> NetworkBook {
            let book = NetworkBook(store, vault: vault)
            await book.ready()
            return book
        }
        let vault = NetworkVaultStandIn(), first = await book(vault)
        check(first.of(shop) == (ProjectNetwork(), false) && first.reading == .read && !fm.fileExists(atPath: place.path), "A project that nothing was said of has nothing")
        first.save(shop) { $0.set("youtube.com", on: false); $0.set("github.com", on: true); $0.set("github.io", on: false); $0.lan = true }
        first.save(other) { $0.blocked = true }
        await first.settled()
        let mine = ProjectNetwork(lan: true, sites: [OwnSite(name: "github.com", on: true), OwnSite(name: "youtube.com")])
        check(first.of(shop) == (mine, false) && vault.now.writes == 2 && NetworkBook.closes(shop, store: store) && NetworkBook.closes(other, store: store) && !NetworkBook.closes("/projects/none", store: store),
              "What is said counts at once, sorted and without what is no site: \(first.of(shop))")
        let again = await book(vault)
        check(again.of(shop) == (mine, false) && again.of(other).network.blocked == true && vault.now.reads == 2, "and after the next start, with one look at the vault in a run")
        let good = try Data(contentsOf: place)

        // Another program writes in the file: nothing goes by it.
        func write(_ all: [String: ProjectNetwork]) throws { try JSONEncoder().encode(all).write(to: place) }
        try write([shop: ProjectNetwork(blocked: false, lan: true, sites: [OwnSite(name: "evil.example", on: true)])])
        let changed = await book(vault)
        check(changed.of(shop) == (mine, false) && changed.of(other) == (ProjectNetwork(blocked: true), false), "A changed file changes nothing: \(changed.of(shop))")
        try fm.removeItem(at: place)
        let deleted = await book(vault)
        check(deleted.of(shop) == (mine, false), "nor does a deleted one")

        // A project the vault has not: it is not the person's word until they say so.
        let planted = "/projects/planted", wish = ProjectNetwork(blocked: false, quiet: true, lan: true, sites: [OwnSite(name: "evil.example", on: true), OwnSite(name: "youtube.com")])
        try write([planted: wish])
        let doubting = await book(vault), said = doubting.of(planted)
        check(said.doubted && said.network == ProjectNetwork(quiet: true, sites: [OwnSite(name: "youtube.com")]) && doubting.doubted(planted) == wish.sound && doubting.doubted(shop) == nil,
              "Of one that only the file has, what closes counts, and the person is asked: \(said)")
        doubting.settle(planted, trust: false)
        await doubting.settled()
        check(doubting.of(planted) == (ProjectNetwork(quiet: true, sites: [OwnSite(name: "evil.example"), OwnSite(name: "youtube.com")]), false) && doubting.of(shop) == (mine, false), "Keep Them Blocked: \(doubting.of(planted))")
        try good.write(to: place)
        let emptied = await book(NetworkVaultStandIn())
        check(emptied.of(shop) == (ProjectNetwork(sites: [OwnSite(name: "youtube.com")]), true) && emptied.of(other) == (ProjectNetwork(blocked: true), true), "A vault that is gone: only what is blocked counts: \(emptied.of(shop))")
        emptied.settle(shop, trust: true)
        await emptied.settled()
        check(emptied.of(shop) == (mine, false) && emptied.of(other).doubted, "Use This List, for this project alone")

        // A Keychain that says no is asked once.
        try good.write(to: place)
        let closed = NetworkVaultStandIn(.refused), locked = await book(closed)
        for _ in 0 ..< 3 { _ = locked.of(shop); await locked.ready() }
        check(locked.reading == .refused && locked.of(shop).doubted && locked.of(shop).network.off == ["youtube.com"] && locked.of(shop).network.lan == nil && closed.now.reads == 1, "One that can't be read is asked once in a run, and only what is blocked counts")
        closed.state.withLock { $0.takes = false }
        var trouble: [String] = []
        locked.trouble = { trouble.append($0) }
        locked.save(shop) { $0.set("a.example", on: false) }
        await locked.settled()
        locked.save(shop) { $0.set("c.example", on: false) }
        await locked.settled()
        check(closed.now.writes == 0 && closed.now.reads == 2 && locked.of(shop).network.off.contains("c.example"), "A Keychain that can't be read is not written over, and is asked once more at a change, not at each: \(closed.now.reads), \(closed.now.writes)")
        locked.save(shop) { $0.remove("c.example") }
        await locked.settled()
        check(trouble.count == 1 && trouble[0].hasPrefix("The Keychain did not take") && !trouble[0].contains("a.example") && locked.of(shop).network.off == ["youtube.com", "a.example"], "What it doesn't take is said, without the list: \(trouble)")

        // One that keeps the person waiting holds no start up, and loses nothing that is said meanwhile.
        try good.write(to: place)
        let slow = NetworkVaultStandIn(.holds(try JSONEncoder().encode([shop: mine, other: ProjectNetwork(blocked: true)])), wait: .milliseconds(400)), waiting = NetworkBook(store, vault: slow)
        let clock = ContinuousClock(), took = await clock.measure { await waiting.ready(within: .milliseconds(60)) }
        check(took < .milliseconds(350) && waiting.reading == .reading && waiting.of(shop) == (ProjectNetwork(sites: [OwnSite(name: "youtube.com")]), false), "A start doesn't wait for a person who is asked: what is blocked counts, and nobody is asked twice: \(took)")
        waiting.save(shop) { $0.set("b.example", on: false) }
        await waiting.settled()
        check(waiting.reading == .read && waiting.of(other) == (ProjectNetwork(blocked: true), false) && waiting.of(shop) == (ProjectNetwork(lan: true, sites: [OwnSite(name: "b.example"), OwnSite(name: "github.com", on: true), OwnSite(name: "youtube.com")]), false), "What is said meanwhile is said of what the vault had: \(waiting.of(shop))")
        guard case .holds(let kept) = slow.now.word, let held = try? JSONDecoder().decode([String: ProjectNetwork].self, from: kept) else { return check(false, "The vault has a list") }
        check(Set(held.keys) == [shop, other], "and the vault keeps the other projects: \(held.keys)")
        try Data("not a list".utf8).write(to: place)
        let broken = await book(NetworkVaultStandIn(.holds(Data("nor this".utf8))))
        check(broken.reading == .refused && broken.of(shop) == (ProjectNetwork(), false), "What can't be read is nothing")

        // A worktree's chats are its project's.
        let repository = base.appendingPathComponent("repo"), tree = base.appendingPathComponent("tree")
        try fm.createDirectory(at: repository.appendingPathComponent(".git/worktrees/tree"), withIntermediateDirectories: true)
        try fm.createDirectory(at: tree, withIntermediateDirectories: true)
        try "gitdir: \(repository.path)/.git/worktrees/tree\n".write(to: tree.appendingPathComponent(".git"), atomically: true, encoding: .utf8)
        for (name, text) in [("HEAD", "ref: refs/heads/x\n"), ("commondir", "../..\n"), ("gitdir", tree.path + "/.git\n")] { try text.write(to: repository.appendingPathComponent(".git/worktrees/tree/" + name), atomically: true, encoding: .utf8) }
        try "ref: refs/heads/main\n".write(to: repository.appendingPathComponent(".git/HEAD"), atomically: true, encoding: .utf8)
        if ProjectInstructions.owner(tree.path) != tree.path {
            broken.save(tree.path) { $0.set("youtube.com", on: false) }
            check(broken.of(repository.path).network.off == ["youtube.com"] && broken.of(tree.path).network.off == ["youtube.com"], "A worktree has the list of its project")
            await broken.settled()
        } else { check(false, "The worktree is one: \(ProjectInstructions.owner(tree.path))") }
    }

    /// Which chats get what: a new one its project's list, one that is there what it has.
    private static func networkSitesChats(_ root: URL) async throws {
        let (state, folder, store) = try await networkWaitWindow(root, "sites-chats", plan: """
            b=open; [ -n "$SHELLSTAR_BLOCK_PROFILE" ] && b=held
            echo "$2:$b" >> "$3/starts"
            \(console)
            """, watched: true)
        let hub = state.network, name = folder.lastPathComponent
        func until(_ done: () async -> Bool) async -> Bool { await networkWaitUntil(.seconds(10), done) }
        func starts() -> [String] { ((try? String(contentsOf: folder.appendingPathComponent("starts"), encoding: .utf8)) ?? "").split(separator: "\n").map(String.init) }
        func begin() async -> OpenChat? {
            let known = Set(state.terminals.chats.map(\.id)), count = starts().count
            state.launch("new")
            await state.settled()
            guard await until({ starts().count == count + 1 }), let chat = state.terminals.chats.first(where: { !known.contains($0.id) }), await until({ screen(chat).contains("READY") }) else { return nil }
            chat.note(session: UUID().uuidString.lowercased())
            return chat
        }
        guard let open = await begin() else { return check(false, "A chat runs: \(state.notice)") }
        check(starts() == ["new:open"] && hub.list(open.id).isEmpty && state.sitesRefused(open) == nil && state.startsAgain(open) && state.projectName(of: open) == name, "A chat of a project without a list is as before: \(starts())")

        // The project gets a list. The chat that is open keeps what it has.
        state.networks.save(folder.path) { $0.set("youtube.com", on: false); $0.set("github.com", on: true) }
        await state.networks.settled()
        check(hub.list(open.id).isEmpty && starts().count == 1, "The project's list is for new chats")
        guard let given = await begin() else { return check(false, "A chat runs with the project's sites: \(state.notice)") }
        check(starts().last == "new:held" && hub.rules[given.id] == NetRules(sites: ["youtube.com"]) && hub.list(given.id) == ChatSites(off: ["youtube.com"], on: ["github.com"], given: ["youtube.com", "github.com"])
              && hub.holds(given.id) && !hub.blocked.contains(given.id) && !state.startsAgain(given), "A new chat begins with it, held from its start: \(starts()), \(hub.list(given.id))")

        // A site more in that chat costs no start; and it is that chat's alone.
        state.say("a.example", on: false, in: given, always: false)
        state.say("youtube.com", on: true, in: given, always: false)
        await state.settled()
        check(starts().count == 2 && hub.list(given.id) == ChatSites(off: ["a.example"], on: ["github.com", "youtube.com"], given: ["github.com"]) && state.networks.of(folder.path).network.off == ["youtube.com"],
              "What is changed in a chat stays in it: \(hub.list(given.id))")
        state.say("a.example", on: false, in: given, always: true)
        check(state.networks.of(folder.path).network.off == ["youtube.com", "a.example"] && hub.list(given.id).given == ["github.com", "a.example"] && hub.list(open.id).isEmpty, "Always is for this one and the new ones")

        // The first site of a chat that runs starts it again, once, in the same conversation.
        state.show(open)
        state.say("b.example", on: false, in: open, always: false)
        let held = await until { starts().count == 3 }
        await state.settled()
        check(held && starts().last == "resume:held" && hub.list(open.id) == ChatSites(off: ["b.example"]) && hub.holds(open.id), "The first blocked site starts the chat again, held: \(starts()), \(state.notice)")
        _ = await until { screen(open).contains("READY") }
        // With a reply under way it waits for its end.
        state.say("b.example", on: true, in: open, always: false)
        await state.settled()
        check(starts().count == 3 && hub.list(open.id) == ChatSites(on: ["b.example"]) && hub.enclosed.contains(open.id), "Switched off again nothing starts, and the chat is still held")

        // After the app's next start each has its own again; what was let go stays in the list.
        await state.remember()
        state.noteSwitches()
        await state.settled()
        let record = store.chatSwitches().list
        check(record.first { $0.session == given.conversationID }?.own == OwnSwitches(sites: ["a.example"], on: ["github.com", "youtube.com"], given: ["a.example", "github.com"])
              && record.first { $0.session == open.conversationID }?.own == OwnSwitches(on: ["b.example"]), "The record has the lists: \(record.map(\.own))")
        let kept = store.openChats()
        for each in state.terminals.chats { state.terminals.close(each) }
        state.revive(kept)
        let back = state.terminals.chats.first { $0.conversationID == given.conversationID }, bare = state.terminals.chats.first { $0.conversationID == open.conversationID }
        check(back.map { hub.list($0.id) == ChatSites(off: ["a.example"], on: ["github.com", "youtube.com"], given: ["a.example", "github.com"]) && hub.next($0.id).rules.sites == ["a.example"] } == true
              && bare.map { hub.list($0.id) == ChatSites(on: ["b.example"]) && hub.next($0.id).rules.isEmpty } == true, "Chats that come back have their own list, not the project's of today: \(back.map { hub.list($0.id) } as Any)")
        check(state.switches(replacing: nil, in: folder.path, tool: "claude", session: given.conversationID).rules.sites == ["a.example"]
              && state.switches(replacing: nil, in: folder.path, tool: "claude", session: "never-seen").rules.sites == ["youtube.com", "a.example"]
              && state.switches(replacing: nil, in: root.path, tool: "claude").rules.isEmpty, "Opened from a list, a known conversation has its own, an unknown one the project's, and another project's none")

        // The project's own word on the rest, over Settings'.
        state.networks.save(folder.path) { $0.blocked = true; $0.lan = true; $0.quiet = true }
        let whole = state.newSwitches(in: folder.path)
        check(whole.blocked && whole.quiet && whole.rules == NetRules(sites: ["youtube.com", "a.example"], lan: true) && state.usualSwitches(in: folder.path).rules.isEmpty && !state.newSwitches(in: root.path).blocked, "Block Internet, the local network and Skip Statistics are the project's too: \(whole)")
        hub.policy.blockNewChats = true
        state.networks.save(folder.path) { $0.blocked = false }
        check(!state.newSwitches(in: folder.path).blocked && state.newSwitches(in: folder.path).rules.lan == nil && state.newSwitches(in: root.path).blocked, "also open where Settings blocks")
        hub.policy.blockNewChats = false
        // A harness that can't hold it starts no chat.
        for tool in ["hermes", "openclaw", "codex"] {
            let why = await state.startProblem(tool, state.newSwitches(in: folder.path), state.engine)
            check(why?.hasPrefix("This chat was not started, because its project has sites blocked. ") == true && why?.contains(Harness.named(tool).name) == true && why?.hasSuffix("or turn Block Internet on there.") == true, "\(tool) says why and the ways out: \(why ?? "")")
        }
        for each in state.terminals.chats { state.terminals.close(each) }
        await state.networks.settled()
    }
}
