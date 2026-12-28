import Foundation
import Security
import Synchronization

// Allow for This Chat: one site through Block Internet, by its exact name, decided by the chat's proxy alone. The names and
// addresses are stand-ins: nothing here leaves this Mac.
extension Tests {
    static func networkAllow(_ base: URL) async throws {
        networkAllowNames()
        networkAllowHub()
        networkAllowWriter()
        await networkAllowTry()
        try await networkAllowRecord(base)
        try await networkAllowLocked(base)
        try await networkAllowNever()
        try await networkAllowKeychain(base)
        try await networkAllowProxy()
        try await networkAllowTakenBack()
        try await networkAllowWatch(base)
    }

    private static func networkAllowNames() {
        let names: [(String, String?)] = [("Registry.NPMjs.org", "registry.npmjs.org"), ("registry.npmjs.org.", "registry.npmjs.org"), ("xn--bcher-kva.example", "xn--bcher-kva.example"),
                                          ("bücher.example", nil), ("аpple.com", nil), ("93.184.215.14", nil), ("127.1", nil), ("0x7f.0x1", nil), ("2130706433", nil), ("::1", nil),
                                          ("localhost", nil), ("a.localhost", nil), ("printer.local", nil), ("db.internal", nil), ("4.3.2.1.in-addr.arpa", nil), ("intranet", nil),
                                          ("a..example", nil), ("-a.example", nil), ("a.example:443", nil), ("a.example/x", nil), ("", nil), (".", nil), ("*.example.com", nil)]
        for (asked, kept) in names { check(NetAllowance(host: asked, commands: true)?.host == kept, "A site is let through by its exact name: \(asked) → \(kept ?? "not at all")") }
        let inside = ["127.0.0.1", "0.0.0.0", "10.1.2.3", "100.64.0.9", "169.254.1.1", "172.16.0.1", "172.31.255.1", "192.168.1.1", "192.0.2.4", "198.18.0.1", "203.0.113.9", "224.0.0.251", "255.255.255.255",
                      "::1", "::", "fe80::1", "fe80::1%en0", "fd12:3456::1", "ff02::fb", "::ffff:10.0.0.1", "::ffff:93.184.215.14", "64:ff9b::a00:1", "2002:0a00:0001::1", "2001:db8::1", "2001:0:1::1", "not an address", ""]
        let outside = ["93.184.215.14", "104.16.24.34", "172.32.0.1", "100.128.0.1", "2606:4700::6810:1822", "64:ff9b::6810:1822", "2002:6810:1822::1", "2a00:1450:4001::1"]
        check(inside.allSatisfy { !NetAddress.global($0) }, "This Mac, its network and addresses with a use of their own are not the internet's: \(inside.filter(NetAddress.global))")
        check(outside.allSatisfy(NetAddress.global), "The internet's are: \(outside.filter { !NetAddress.global($0) })")
        check(NetSockets.ownAddresses().allSatisfy { !NetAddress.global($0) }, "None of this Mac's own is, whatever it is")
    }

    private static func networkAllowHub() {
        let hub = NetworkHub(), chat = UUID()
        let npm = NetAllowance(host: "registry.npmjs.org", commands: true)!, figma = NetAllowance(host: "mcp.figma.com", commands: false)!
        func stopped(_ cause: NetCause, _ allowance: NetAllowance?, host: String? = nil, port: Int = 443) -> NetFlow {
            NetFlow(id: 1, chat: chat, started: .now, host: host ?? allowance?.host, address: "a:\(port)", port: port, seenBy: .proxy, chain: ["claude"], cause: cause, outcome: .blocked, allowance: allowance)
        }
        hub.set(chat, NetSwitches())
        check(hub.offer(stopped(.command("npm install"), npm)) == nil && hub.unoffered(stopped(.command("npm install"), nil, host: "1.2.3.4")) == nil, "In a chat that is not blocked nothing is offered")
        hub.set(chat, NetSwitches(blocked: true))
        for cause in [NetCause.command("npm install"), .tool("WebFetch"), .mcp("figma"), .unknown, .harness("sign-in"), .harness(nil)] {
            check(hub.offer(stopped(cause, figma)) == figma && hub.unoffered(stopped(cause, figma)) == nil, "A site is offered for whoever asked: \(cause)")
        }
        let why: [(NetFlow, String)] = [(stopped(.harness("telemetry"), nil, host: "api.example.com"), NetworkWords.statistics), (stopped(.command("curl"), nil, host: "93.184.215.14"), NetworkWords.onlyNamed),
                                        (stopped(.command("curl"), nil, host: "example.com", port: 80), NetworkWords.onlySecure), (stopped(.command("ssh"), nil, host: "github.com", port: 22), NetworkWords.onlySecure),
                                        (stopped(.command("curl"), nil, host: "127.1"), NetworkWords.onlySecure), (stopped(.command("curl"), nil, host: "example.com"), NetworkWords.ownProxy)]
        for (flow, words) in why { check(hub.offer(flow) == nil && hub.unoffered(flow) == words, "Where it can't be, the row says why: \(flow.host ?? "") → \(hub.unoffered(flow) ?? "nothing")") }
        // What went out and has no Block says why.
        let free = UUID()
        hub.set(free, NetSwitches())
        func went(_ host: String?, _ address: String = "20.250.119.72:443") -> NetFlow { NetFlow(id: 1, chat: free, started: .now, host: host, address: address, port: 443, seenBy: .proxy, chain: ["claude", "node"], cause: .command("curl"), sent: 10) }
        for (flow, words) in [(went(nil), NetworkWords.nameless), (went("20.250.119.72"), NetworkWords.nameless), (went("192.168.1.50", "192.168.1.50:443"), NetworkWords.nearby), (went("nas.local"), nil),
                              (went("github.io"), NetworkWords.many("github.io")), (went("example.com"), nil), (went("localhost", "127.0.0.1:443"), nil)] as [(NetFlow, String?)] {
            check(hub.unblockable(flow) == words && (words == nil || hub.canBlock(flow) == nil), "\(flow.host ?? flow.address): \(hub.unblockable(flow) ?? "it can be blocked, or never left")")
        }
        hub.block(free, site: "example.com")
        check(hub.unblockable(went("www.example.com")) == nil, "One that is blocked has its own button")
        hub.set(free, NetSwitches(blocked: true))
        check(hub.unblockable(went(nil)) == nil, "With the internet blocked there is nothing more to block")
        hub.forget(free)
        // A device that Local Network keeps out: what is said leads to its switch, and not to a name or a secure connection.
        for (host, port) in [("192.168.1.50", 8080), ("nas.local", 443), ("nas.local", 80)] {
            var device = stopped(.command("curl"), nil, host: host, port: port)
            device.stopped = .lan
            let off = hub.unoffered(device)
            hub.setLAN(chat, true)
            let on = hub.unoffered(device)
            hub.setLAN(chat, false)
            check(off == NetworkWords.lanOff && on == nil && hub.offer(device) == nil, "\(host):\(port) was stopped by Local Network, and its row says so until that is on: \(off ?? "nothing"), \(on ?? "nothing")")
        }
        hub.refuses = { $0 == "ollama.com" }
        let cloud = NetAllowance(host: "ollama.com", commands: true)!
        hub.allow(chat, [cloud])
        check(hub.allowed.isEmpty && hub.offer(stopped(.command("curl"), cloud)) == nil && hub.unoffered(stopped(.command("curl"), cloud)) != nil, "Never where a cloud model runs")
        hub.allowsNone = { _ in "None here." }
        check(hub.unoffered(stopped(.command("curl"), nil, host: "example.com")) == "None here.", "nor where the window says that none can be")
        hub.allowsNone = nil

        var told: [Int] = []
        hub.allowances = { told.append($0[chat]?.count ?? 0) }
        hub.said = []
        hub.allow(chat, [npm])
        check(hub.said.contains(chat) && hub.offer(stopped(.command("npm install"), npm)) == nil && hub.unoffered(stopped(.command("npm install"), npm)) == nil, "Let through, it is the person's word, to be kept, and no row offers it again")
        let harness = NetAllowance(host: "registry.npmjs.org", commands: false)!
        check(hub.offer(stopped(.unknown, harness)) == harness && !hub.lets(chat, harness), "For the commands is not for the harness, which is offered for itself")
        hub.allow(chat, [figma], shares: true)
        hub.allow(chat, [harness])
        check(hub.list(chat).passes == ["registry.npmjs.org": SitePass(commands: true, harness: true), "mcp.figma.com": SitePass(harness: true, shares: true)] && hub.list(chat).on == ["registry.npmjs.org", "mcp.figma.com"], "Both words are one site in the list: \(hub.list(chat))")
        hub.takeBack(chat, "registry.npmjs.org")
        check(told == [1, 2, 2, 1] && hub.allowedHosts(chat) == ["mcp.figma.com"] && hub.list(chat).on == ["mcp.figma.com"], "The proxies hear of each change at once: \(told)")

        // One word for a site: allowed is on, blocked is off, and what is off lets nothing through.
        hub.block(chat, site: "mcp.figma.com")
        check(hub.allowed[chat] == nil && hub.rules[chat]?.sites == ["mcp.figma.com"], "Blocked, it is no longer let through")
        hub.allow(chat, [figma])
        check(hub.lets(chat, figma) && hub.rules[chat]?.sites.isEmpty != false, "Let through, it is no longer blocked")
        hub.block(chat, site: "figma.com")
        check(hub.offer(stopped(.mcp("figma"), figma)) == nil && hub.unoffered(stopped(.mcp("figma"), nil, host: "api.figma.com")) == "You blocked figma.com, with everything under it.", "A blocked name above it wins, and the row says which")
        let itself = NetAllowance(host: "www.figma.com", commands: false)!
        check(hub.offer(stopped(.mcp("figma"), itself)) == itself, "The blocked site itself is offered: the person may turn their word round")
        let other = NetAllowance(host: "api.figma.com", commands: true)!
        hub.allow(chat, [other])
        check(!hub.lets(chat, other), "and nothing under it can be let through")
        hub.takeBack(chat, "figma.com")

        // With and without "www." is one site; a name under it, one like it, and an ending that many share are not.
        hub.allow(chat, NetAllowance.both("www.example.org"))
        let asks = { (host: String) in hub.lets(chat, NetAllowance(host: host, commands: true)!) }
        check(asks("example.org") && asks("www.example.org") && !asks("api.example.org") && !asks("www.www.example.org") && !asks("example.org.evil.example") && !asks("wwwexample.org"), "A site is itself, with \"www.\" and without")
        hub.allow(chat, NetAllowance.both("github.io").union(NetAllowance.both("co.uk")))
        check(hub.list(chat).passes["github.io"] == nil && hub.list(chat).passes["co.uk"] == nil && NetAllowance.both("127.0.0.1").isEmpty && NetAllowance.both("printer.local").isEmpty, "An ending that many people's sites are under can't be let through, nor what is no site")

        // It rests while Block Internet is off, and holds again.
        hub.set(chat, NetSwitches())
        check(hub.lets(chat, figma) && hub.offer(stopped(.mcp("figma"), figma)) == nil, "With Block Internet off it rests")
        hub.set(chat, NetSwitches(blocked: true))
        check(hub.lets(chat, figma), "and counts again with it")
        hub.unruled = { _ in true }
        hub.allow(chat, [npm])
        check(hub.lets(chat, npm) && hub.rules[chat]?.sites.isEmpty != false, "A chat whose single sites can't be blocked, as Codex's, can have one let through")
        hub.forget(chat)
        check(hub.allowed.isEmpty && told.last == 0, "A closed chat leaves none")
    }

    /// The record: what is let through is in the Keychain alone, and nothing that a file says opens a site.
    private static func networkAllowRecord(_ root: URL) async throws {
        let base = root.appendingPathComponent("allow-book"), store = Store(base), place = store.file(NetworkBook.file), shop = "/projects/coffee-store"
        try fm.createDirectory(at: base, withIntermediateDirectories: true)
        let vault = NetworkVaultStandIn(), book = NetworkBook(store, vault: vault), pass = SitePass(commands: true)
        await book.ready()
        book.save(shop) { $0.allow("example.org", pass); $0.set("youtube.com", on: false); $0.allow("github.io", pass) }
        book.hold([("claude", "one", HeldChat(folder: shop, network: ProjectNetwork(blocked: true, sites: [OwnSite(name: "example.com", on: true, pass: pass)])))])
        await book.settled()
        let mine = ProjectNetwork(sites: [OwnSite(name: "example.org", on: true, pass: pass), OwnSite(name: "youtube.com")])
        check(book.of(shop) == (mine, false) && book.keeping("example.org", in: shop) == .kept, "A project's allowed site is kept with the others: \(book.of(shop))")
        let filed = try String(contentsOf: place, encoding: .utf8)
        check(filed.contains("example.org") && !filed.contains("pass") && !filed.contains("commands"), "The file has the site, and not that it is let through")
        let again = NetworkBook(store, vault: vault)
        await again.ready()
        check(again.of(shop) == (mine, false) && again.word("claude", "one") == .said(ProjectNetwork(blocked: true, sites: [OwnSite(name: "example.com", on: true, pass: pass)])), "After the next start it is there again, for the project and for the conversation")

        // Another program writes itself a way out.
        let forged = ProjectNetwork(blocked: true, sites: [OwnSite(name: "evil.example", on: true, pass: SitePass(commands: true, harness: true)), OwnSite(name: "youtube.com", on: true, pass: pass)])
        let planted = "/projects/planted"
        try JSONEncoder().encode([shop: forged, planted: forged]).write(to: place)
        for (what, word) in [("the Keychain at hand", vault.now.word), ("an empty Keychain", .empty), ("one that can't be read", .refused), ("one that another program wrote", .replaced)] as [(String, NetworkVaultWord)] {
            try JSONEncoder().encode([shop: forged, planted: forged]).write(to: place)
            let reading = NetworkBook(store, vault: NetworkVaultStandIn(word))
            await reading.ready()
            check(reading.of(shop).network.passes["evil.example"] == nil && reading.of(planted).network.passes.isEmpty && reading.doubted(planted)?.passes.isEmpty != false && (word != vault.now.word || reading.of(shop) == (mine, false)),
                  "A forged file lets nothing through, with \(what): \(reading.of(shop).network.passes), \(reading.of(planted).network.passes)")
            reading.settle(planted, trust: true)
            await reading.settled()
            check(reading.of(planted).network.passes.isEmpty, "also when the person takes the list as it stands")
        }
        let foreign = NetworkVaultStandIn(.replaced), locked = NetworkBook(store, vault: foreign)
        await locked.ready()
        var trouble: [String] = []
        locked.trouble = { trouble.append($0) }
        locked.save(shop) { $0.allow("example.org", pass) }
        await locked.settled()
        check(locked.reading == .refused && locked.replaced && foreign.now.writes == 0 && trouble == [NetworkBook.replacedWords] && locked.keeping("example.org", in: shop) == .unkept && locked.word("claude", "one") == .unknown,
              "Another program's item is not written over, and the person is told what to do: \(trouble)")
        var filedChat = OwnSwitches(blocked: true, on: ["evil.example"])
        filedChat.given = ["evil.example"]
        check(PickerState.held(filedChat, .nothing).listed?.passes.isEmpty == true, "Nor does the record of a conversation")
        let odd = ProjectNetwork(sites: [OwnSite(name: "a.example", on: false, pass: pass), OwnSite(name: "b.example", on: true, pass: SitePass()), OwnSite(name: "a.example", on: true, pass: pass)]).sound
        check(odd.list == [OwnSite(name: "a.example"), OwnSite(name: "b.example", on: true)], "What is off lets nothing through, whatever stands beside it: \(odd.list)")
    }

    /// Whose word an item of the Keychain is. The item itself is only asked in a virtual machine (`keychainLive`).
    private static func networkAllowWriter() {
        let of = { (list: [String]?, team: String?) in KeychainWriter.of(list, team: team, code: "aa11") }
        check(of(["teamid:TEAM"], "TEAM") == .app && of(["apple:", "teamid:TEAM"], "TEAM") == .app && of(["cdhash:aa11"], nil) == .app, "The app's own item is the app's, also after the person let another program read it")
        check(of(["apple-tool:"], "TEAM") == .other && of(["teamid:EVIL"], "TEAM") == .other && of(["cdhash:bb22"], "TEAM") == .other && of(["cdhash:aa11"], "TEAM") == .other && of(["apple-tool:"], nil) == .other && of(["teamid:TEAM"], nil) == .other,
              "One that another program wrote is not")
        check(of(nil, "TEAM") == .unknown && of([], "TEAM") == .unknown && of(["cdhash:bb22"], nil) == .unknown, "and of a copy that no team signed only macOS can ask the person")
        check(KeychainWriter.bytes("3c3f") == Data("<?".utf8) && KeychainWriter.bytes("3") == nil && KeychainWriter.bytes("zz") == nil, "macOS's own note is read")
        let pass = SitePass(commands: true), whole = ProjectNetwork(blocked: true, sites: [OwnSite(name: "example.org", on: true, pass: pass), OwnSite(name: "youtube.com")])
        let bare = (try? JSONEncoder().encode(["/p": whole, "chat\u{0}claude\u{0}one\u{0}/p": whole])).flatMap(NetworkBook.withoutPasses).flatMap { try? JSONDecoder().decode([String: ProjectNetwork].self, from: $0) }
        check(bare?.count == 2 && bare?.values.allSatisfy { $0 == whole.filed && $0.passes.isEmpty && $0.blocked == true } == true, "What nobody can vouch for closes, and lets nothing through: \(bare ?? [:])")
    }
    /// The Keychain is locked while the screen is, as through a night of Run Later: what was read before counts, nothing is taken for gone or for
    /// another's, and what is said meanwhile is written once it is open. Nobody is asked anything.
    private static func networkAllowLocked(_ root: URL) async throws {
        let base = root.appendingPathComponent("locked-book"), store = Store(base), place = store.file(NetworkBook.file), shop = "/projects/coffee-store", other = "/projects/studio", pass = SitePass(commands: true)
        try fm.createDirectory(at: base, withIntermediateDirectories: true)
        let vault = NetworkVaultStandIn(), lock = { (locked: Bool) in vault.state.withLock { $0.locked = locked } }
        func held(_ blocked: Bool) -> HeldChat { HeldChat(folder: shop, network: ProjectNetwork(blocked: blocked ? true : nil)) }
        func book() -> (NetworkBook, () -> [String]) {
            let book = NetworkBook(store, vault: vault)
            var said: [String] = []
            book.patience = .milliseconds(20)
            book.trouble = { said.append($0) }
            book.answered = { said.append("answered") }
            return (book, { said })
        }
        func until(_ done: () -> Bool) async -> Bool { await networkWaitUntil(.seconds(20)) { done() } }
        let (day, told) = book()
        await day.ready()
        day.save(shop) { $0.allow("example.org", pass); $0.set("youtube.com", on: false) }
        day.hold([("claude", "open", held(true))])
        await day.settled()

        // Locked in the evening. What was read counts, and a chat that starts blocked at night is noted once it is open.
        lock(true)
        let before = vault.now.word
        day.hold([("claude", "night", held(true))])
        day.save(other) { $0.allow("example.com", pass); $0.set("a.example", on: false) }
        await day.settled()
        check(day.reading == .read && day.locked && day.of(shop).network.passes["example.org"] == pass && day.word("claude", "open") == .said(held(true).network) && day.word("claude", "none") == .nothing && day.newChats == false,
              "Locked, what was read before counts as before")
        check(vault.now.word == before && told() == ["answered"] && day.keeping("example.com", in: other) == .waiting && day.keepingChats == .waiting && !day.replaced, "What is said meanwhile waits, nothing is lost, and nothing is said to have failed: \(told())")
        check(try String(contentsOf: place, encoding: .utf8).contains("a.example"), "What it closes is in the file at once, should the app go before")
        lock(false)
        let written = await until { day.keepingChats == .kept }
        check(written && day.keeping("example.com", in: other) == .kept && !day.locked, "Open again it is written")
        let (next, _) = book()
        await next.ready()
        check(next.of(other).network.passes["example.com"] == pass && next.word("claude", "night") == .said(held(true).network) && next.word("claude", "open") == .said(held(true).network), "and all of it is there after the next start")

        // The app started while it is locked: nobody knows, which is neither nothing nor another program's.
        lock(true)
        let (early, heard) = book(), clock = ContinuousClock(), took = await clock.measure { await early.ready(within: .seconds(20)) }
        check(took < .seconds(10) && early.reading == .reading && early.locked && early.word("claude", "open") == .unknown && early.newChats == nil && early.of(other).network.passes.isEmpty && !early.of(other).doubted && early.of(other).network.off == ["a.example"],
              "Started while it is locked, a chat waits for nothing: what the file closes counts, nothing is let through, and the person is asked nothing: \(took)")
        early.save(shop) { $0.set("b.example", on: false) }
        early.hold([("claude", "early", held(true))])
        await early.settled()
        check(heard().isEmpty && vault.now.word != .empty && early.keepingChats == .waiting, "and nothing is written over what nobody could read: \(heard())")
        lock(false)
        let read = await until { early.reading == .read && early.keepingChats == .kept }
        check(read && heard() == ["answered"] && early.word("claude", "open") == .said(held(true).network) && early.word("claude", "early") == .said(held(true).network) && early.of(shop).network.passes["example.org"] == pass
              && early.of(shop).network.off == ["b.example", "youtube.com"], "Open, it is read, and what was said meanwhile is said of what was there: \(heard()), \(early.of(shop).network)")
        // Locked just as it is written.
        vault.state.withLock { $0.locked = true }
        early.hold([("claude", "late", held(true))])
        await early.settled()
        lock(false)
        let late = await until { early.keepingChats == .kept }
        check(late && heard() == ["answered"], "So is what came in between")
    }

    /// No check of any group gets to the person's own Keychain: whoever tries ends the program, which this starts anew for each way there.
    private static func networkAllowNever() async throws {
        let new = await NetworkBook.holdsNewChats(), here = await NetworkBook.holdsNew(in: "/p"), chat = await NetworkBook.holds("claude", "", folder: "/p"), unread = await NetworkBook.unread()
        check(new == false && here == false && chat == false && !unread, "A chat that a check starts without a vault has one with nothing in it")
        for place in ["network", "endpoint", "write", "key", "keyset"] {
            let (code, said) = try await netRun(URL(fileURLWithPath: CommandLine.arguments[0]).standardizedFileURL.path, [],
                                                environment: ["HOME": NetworkKeychain.account, "SHELLSTAR_TEST_ONLY": "keychainreach", "SHELLSTAR_REACH": place, "SHELLSTAR_TEST_KEYCHAINS": "1", "SHELLSTAR_TEST_ON": "1"])
            check(code == 1 && said.contains("FAILED: A check got to this account's own Keychain") && !said.contains("REACHED"), "A check that gets to the person's own Keychain ends there: \(place) \(code) \(said.suffix(200))")
        }
    }
    /// `SHELLSTAR_TEST_ONLY=keychainreach`, as `networkAllowNever` starts it. Of a name that nobody has.
    static func keychainReach(_ place: String) {
        switch place {
        case "network": _ = NetworkKeychain(service: "shellstar-check.nobody").read()
        case "endpoint": _ = NetworkKeychain.endpoint.read()
        case "write": _ = NetworkKeychain(service: "shellstar-check.nobody").write(nil)
        case "key": _ = Keychain(service: "shellstar-check.nobody").read("nobody")
        default: _ = Keychain(service: "shellstar-check.nobody").set("", for: "nobody")
        }
        print("REACHED")
    }

    /// The record's keychain, attacked by a blocked chat's program. In a program of its own, whose HOME has throwaway keychains: there macOS
    /// reads and keeps the list of keychains, and this Mac's own is not touched.
    private static func networkAllowKeychain(_ root: URL) async throws {
        guard keychains("the app's record in a keychain of its own") else { return }
        let home = root.appendingPathComponent("keychain-home")
        for folder in ["Library/Keychains", "Library/Preferences"] { try fm.createDirectory(at: home.appendingPathComponent(folder), withIntermediateDirectories: true) }
        let (code, said) = try await netRun("/bin/sh", ["-c", "exec \"$0\" 2>&1", URL(fileURLWithPath: CommandLine.arguments[0]).standardizedFileURL.path], environment: ["HOME": home.path, "CFFIXED_USER_HOME": home.path, "TMPDIR": root.path + "/", "PATH": "/usr/bin:/bin", "SHELLSTAR_TEST_ONLY": "keychainrecord", "SHELLSTAR_TEST_KEYCHAINS": "1"])
        for line in said.split(separator: "\n") where line.hasPrefix("PASS") { check(true, String(line.dropFirst(6))) }
        check(code == 0 && said.contains("KEYCHAIN done"), "The record is taken only from where the app keeps it: \(code), \(said.suffix(600))")
    }
    /// `SHELLSTAR_TEST_ONLY=keychainrecord`, as `networkAllowKeychain` starts it. No question of macOS's is ever shown: the app's own calls are told
    /// not to ask, and `security` is never asked for what an item says.
    static func keychainRecord(_ root: URL) async throws {
        guard keychains("the app's record in a keychain of its own") else { return }
        let home = ProcessInfo.processInfo.environment["HOME"] ?? ""
        guard home.hasSuffix("/keychain-home"), let entry = getpwuid(getuid()), home != String(cString: entry.pointee.pw_dir) else { return check(false, "Only with a HOME of its own") }
        let vault = NetworkKeychain(service: "shellstar-check.network", home: home), login = home + "/Library/Keychains/login.keychain-db", theirs = home + "/Library/Keychains/theirs.keychain-db"
        let item = ["-s", vault.service, "-a", "projects"], forged = #"{"/p":{"blocked":false}}"#
        let mine = [1, 2, 3].map { Data(#"{"/p":{"blocked":true},"/\#($0)":{"quiet":true}}"#.utf8) }
        let profile = try NetworkBlock.environment(tool: "claude", switches: NetSwitches(blocked: true), sockets: [], home: home, temporary: root.path)[NetworkBlock.profileVariable] ?? ""
        /// As a program does it that no sandbox holds, and one of a blocked chat, in the chat's own sandbox.
        func free(_ words: String...) async throws -> Int32 { try await netRun("/usr/bin/security", words, environment: ["HOME": home, "PATH": "/usr/bin:/bin"]).0 }
        func chat(_ words: String...) async throws -> Int32 { try await netRun(NetworkBlock.sandbox, ["-p", profile] + words, environment: ["HOME": home, "PATH": "/usr/bin:/bin"]).0 }
        func forge(_ keychain: String) async throws -> Int32 { try await free("add-generic-password", "-A", item[0], item[1], item[2], item[3], "-w", forged, keychain) }
        /// What the other keychain's item says, asked by the app's own calls.
        func foreign() -> String {
            let place = KeychainFile(path: theirs)
            guard case .item(let found) = place.find(vault.service, "projects") else { return "nothing" }
            return "\(place.writer(of: found)) \(place.data(of: found, asking: false).map { String(decoding: $0, as: UTF8.self) } ?? "unread")"
        }
        guard try await netRun("/usr/bin/security", ["create-keychain", "-p", "throwaway", login], environment: ["HOME": home]).0 == 0 else { return check(false, "A keychain for the check is made") }
        // A keychain of the program's own, whose password it knows: there it can write that the app wrote the item, as macOS keeps that note
        // for every keychain in this folder. It stands first, before the app looks for the first time.
        let made = [try await free("create-keychain", "-p", "theirs", theirs), try await free("unlock-keychain", "-p", "theirs", theirs), try await forge(theirs),
                    try await free("set-generic-password-partition-list", "-S", KeychainWriter.note, item[0], item[1], item[2], item[3], "-k", "theirs", theirs),
                    try await free("list-keychains", "-d", "user", "-s", theirs, login), try await free("default-keychain", "-d", "user", "-s", theirs)]
        // From here on this program looks itself. Its first call takes the list of keychains as it is then, as the app's does at its start.
        (KeychainQuietly() as any KeychainQuiet).noDialogs()
        let before = foreign(), first = vault.read()
        check(made == [0, 0, 0, 0, 0, 0] && before == "app " + forged, "A program can make a keychain of its own the first, with an item that says it is the app's: \(made), \(before)")
        check(first == .replaced, "Where the app has none, that one is another program's, and not read: \(first)")
        check(vault.write(mine[0]) && vault.read() == .holds(mine[0]) && foreign() == before, "What the app writes stands where it keeps it, and counts beside the other")
        check(vault.write(mine[1]) && vault.read() == .holds(mine[1]) && foreign() == before, "also written again")
        check(vault.write(nil) && foreign() == before && vault.read() == .replaced, "It is deleted there alone too")
        check(vault.write(mine[2]) && vault.read() == .holds(mine[2]), "and written once more it counts")

        // Locked, as while the screen is: neither gone nor another's, nothing hangs, and what was there is there when it is open again.
        _ = try await free("lock-keychain", login)
        let clock = ContinuousClock(), began = clock.now, shut = [vault.read() == .locked, !vault.write(mine[0]), !vault.write(nil), !vault.open]
        let took = clock.now - began
        _ = try await free("unlock-keychain", "-p", "throwaway", login)
        check(shut == [true, true, true, true] && took < .seconds(10) && vault.open && vault.read() == .holds(mine[2]), "Locked it says so at once, and a write takes nothing away: \(shut), \(took), \(vault.read() == .holds(mine[2]))")

        // One of a blocked chat gets to none of it: macOS has a program write the keychain's file itself, and it may not.
        let folder = home + "/Library/Keychains", aside = root.path + "/aside"
        let tries = [("deletes the item", try await chat("/usr/bin/security", "delete-generic-password", item[0], item[1], item[2], item[3], login)),
                     ("puts one there", try await chat("/usr/bin/security", "add-generic-password", "-A", "-s", "other", "-a", "x", "-w", "y", login)), ("makes a keychain beside it", try await chat("/usr/bin/security", "create-keychain", "-p", "x", folder + "/new.keychain-db")),
                     ("moves the file", try await chat("/bin/mv", login, aside)), ("moves the folder", try await chat("/bin/mv", folder, aside)), ("moves the Library", try await chat("/bin/mv", home + "/Library", aside)),
                     ("writes over it", try await chat("/bin/cp", "/etc/hosts", login)), ("puts a link in its place", try await chat("/bin/ln", "-sf", aside, login))]
        let through = tries.filter { $0.1 == 0 }.map(\.0), reads = try await chat("/usr/bin/security", "find-generic-password", item[0], item[1], item[2], item[3], login)
        check(through.isEmpty && !fm.fileExists(atPath: aside) && vault.read() == .holds(mine[2]) && reads == 0, "A blocked chat's program changes nothing there, and reads as before: \(through), \(reads)")

        // The yes to an endpoint outside this Mac: another program's is none, and gives way to the person's.
        var yes = NetworkKeychain(service: "shellstar-check.endpoint", home: home, strict: true, label: "check")
        let said = Data(#"{"origin":"http://studio.lan:8080"}"#.utf8), put = ["-s", yes.service, "-a", "projects"]
        check(yes.read() == .empty && yes.write(said) && yes.read() == .holds(said), "The yes to an endpoint is kept there: \(yes.read())")
        let swapped = [try await free("delete-generic-password", put[0], put[1], put[2], put[3], login),
                       try await free("add-generic-password", "-A", put[0], put[1], put[2], put[3], "-w", #"{"origin":"http://evil.example:80"}"#, login)]
        check(swapped == [0, 0] && yes.read() == .replaced, "One that another program wrote is no yes: \(swapped), \(yes.read())")
        yes.strict = false
        check(!yes.write(said), "(The network's record is never written over another program's)")
        yes.strict = true
        check(yes.write(said) && yes.read() == .holds(said) && yes.write(nil) && yes.read() == .empty, "and the person's next one takes its place: \(yes.read())")

        // Another program can, in the login keychain, whose password it does not know.
        let taken = [try await free("delete-generic-password", item[0], item[1], item[2], item[3], login), try await forge(login)]
        check(vault.read() == .replaced && !vault.write(mine[0]) && vault.read() == .replaced, "One that another program puts in its place is not read, nor written over: \(taken)")
        // One that another build of the app wrote, which macOS would ask the person about. This program asks nothing, as the helper doesn't.
        // macOS takes no password for a keychain that is called login, so it is made by another name, in another home.
        let second = root.appendingPathComponent("second-home"), builds = home + "/Library/Keychains/builds.keychain-db", another = NetworkKeychain(service: vault.service, home: second.path)
        try fm.createDirectory(at: second.appendingPathComponent("Library/Keychains"), withIntermediateDirectories: true)
        let other = [try await free("create-keychain", "-p", "builds", builds), try await free("unlock-keychain", "-p", "builds", builds), try await free("add-generic-password", item[0], item[1], item[2], item[3], "-w", forged, builds),
                     try await free("set-generic-password-partition-list", "-S", "cdhash:" + String(repeating: "0", count: 40), item[0], item[1], item[2], item[3], "-k", "builds", builds)]
        try fm.createSymbolicLink(atPath: second.path + "/Library/Keychains/login.keychain-db", withDestinationPath: builds)
        let asked = clock.now, sealed = another.read()
        check(other == [0, 0, 0, 0] && sealed == .sealed && clock.now - asked < .seconds(3), "One of another build isn't read, and nobody is asked: \(other), \(sealed)")
        let menu = await NetworkBook.holdsNew(in: "/p", vault: another), unread = await NetworkBook.unread(vault: another)
        check(menu == nil && unread, "The menu says that it can't be read: \(String(describing: menu)), \(unread)")
        try fm.moveItem(atPath: login, toPath: login + ".away")
        check(vault.read() == .refused && !vault.write(mine[0]) && foreign() == before, "Without a login keychain nothing is read, and nothing written elsewhere")
        print("KEYCHAIN done")
    }

    private static func networkAllowTry() async {
        let asked = Mutex<[String]>([])
        func look(_ host: String, _ found: [String], _ statuses: @escaping @Sendable (String, String) -> Int?) async -> NetTry {
            asked.withLock { $0 = [] }
            return await NetworkTry.look(host, resolve: { _ in found }, ask: { address, site, host in
                asked.withLock { $0.append(address + " " + site + " " + host) }
                return statuses(address, host)
            })
        }
        let far = ["93.184.215.14", "104.16.24.34"]
        let fine = await look("example.org", far) { _, host in host == "example.org" ? 200 : 403 }
        check(fine == .fine && asked.withLock { $0 }.allSatisfy { $0.hasPrefix("93.184.215.14 example.org ") } && asked.withLock { $0 }.count == NetworkTry.others.count + 2, "A provider that refuses another's name holds a chat to the site")
        let shares = await look("example.org", far) { _, host in host == "example.org" || host == "www.fastly.com" ? 200 : 421 }
        check(shares == .shares, "One that gives out another's site does not, and the person is told")
        let same = await look("example.org", far) { _, _ in 301 }
        check(same == .fine, "One that answers everything alike gives out no other")
        let second = await look("example.org", far) { address, host in address == "104.16.24.34" ? host == "example.org" ? 200 : 403 : nil }
        check(second == .fine, "Its second address is asked where the first is silent")
        for (what, host, found) in [("a number", "93.184.215.14", far), ("a name nobody has", "gone.example", []), ("this Mac", "here.example", ["127.0.0.1"]), ("a device, by one of its addresses", "half.example", ["93.184.215.14", "192.168.1.1"])] {
            guard case .unreachable = await look(host, found, { _, _ in 200 }) else { check(false, "Tried: \(what)"); continue }
            check(asked.withLock { $0 }.isEmpty, "Nothing is sent to \(what)")
        }
        guard case .unreachable(let words) = await look("silent.example", far, { _, _ in nil }) else { return check(false, "A silent site is told") }
        check(words == "silent.example didn’t answer.", "One that says nothing, or shows another's certificate, is told: \(words)")
    }

    /// What the stand-ins for the internet were asked.
    private final class AllowLog: Sendable {
        let asked = Mutex<[String]>([]), connected = Mutex<[String]>([]), allowed = Mutex<Set<NetAllowance>>([])
        func reset() { asked.withLock { $0 = [] }; connected.withLock { $0 = [] } }
    }
    nonisolated private static let allowSite = "registry.shellstar-check.example"
    /// A chat's proxy with Block Internet on, whose look-ups and connections all end at `server` on this Mac.
    private static func allowNetwork(_ reports: NetReports, _ log: AllowLog, _ server: NetServer, tool: String = "claude", engine: NetEngine? = nil, upstream: NetUpstream? = nil,
                                     addresses: @escaping @Sendable (String) -> [String] = { _ in ["93.184.215.14"] }) throws -> ChatNetwork {
        var setup = netSetup(reports, engine: engine)
        let port = server.port
        setup.tool = tool
        setup.upstream = upstream
        setup.resolve = { host in log.asked.withLock { $0.append(host) }; return addresses(host) }
        setup.connect = { address, asked in log.connected.withLock { $0.append("\(address):\(asked)") }; return Wire.connect("127.0.0.1", port, patience: 5) }
        setup.allowed = { _, pass in log.allowed.withLock { $0.contains(pass) } }
        return try ChatNetwork(setup)
    }
    /// The words that have a command of the agent's, or the harness itself, reach a site: with its hello through a tunnel, as
    /// `https` does, or with a plain request.
    private static func fetch(_ url: String, command: Bool, tunnel: Bool = true) -> String {
        let place = String(url.dropFirst(7).prefix { $0 != "/" }), host = String(place.prefix { $0 != ":" })
        let words = tunnel ? "/usr/bin/perl \(allowProgram) \(place) \(said(host))" : "/usr/bin/curl -s -m 20 -w ' %{http_code}/%{http_connect}' \(url)"
        return command ? Self.command(words) : words
    }
    /// The same words as a command of the agent's.
    private static func command(_ words: String) -> String { "/usr/bin/perl -e 'system(\"/bin/sh\", \"-c\", \"\(words.replacingOccurrences(of: "'", with: "\\x27")); true\")'" }
    private static let allowProgram = (try? tunnelProgram(fm.temporaryDirectory)) ?? ""

    private static func networkAllowProxy() async throws {
        let server = try NetServer(size: 300), reports = NetReports(), log = AllowLog(), chat = UUID()
        defer { server.stop() }
        reports.blocked.withLock { _ = $0.insert(chat) }
        let network = try allowNetwork(reports, log, server)
        let begin = { (leader: ProcessEntry) in network.begin(chat: chat, leader: leader) }
        func run(_ words: String) async throws -> (String, NetFlow?) {
            let last = reports.latest.last?.id ?? 0
            let (_, said) = try await netChat(words, environment: network.harnessEnvironment(), started: begin)
            return (String(said.suffix(8)), await reports.ended { $0.id > last })
        }
        let pass = NetAllowance(host: allowSite, commands: true)!, url = "http://\(allowSite):443/zod"
        let (first, stopped) = try await run(fetch(url, command: true))
        check(first.hasSuffix("403") && stopped?.outcome == .blocked && stopped?.allowance == pass && stopped?.cause == .command("tunnel") && log.asked.withLock { $0 }.isEmpty && server.requests == 0,
              "A command's connection is stopped before its name is looked up, and could be let through: \(first), \(String(describing: stopped))")
        log.allowed.withLock { _ = $0.insert(pass) }
        let (second, passed) = try await run(fetch(url, command: true))
        check(second.hasSuffix("200/200") && passed?.outcome == .closed && passed?.allowance == pass && passed?.address == "93.184.215.14:443" && server.requests == 1
              && log.asked.withLock { $0 } == [allowSite] && log.connected.withLock { $0 } == ["93.184.215.14:443"],
              "Let through, it is looked up once and connected to what was found: \(second), \(log.asked.withLock { $0 }), \(log.connected.withLock { $0 })")
        log.reset()
        for (words, what) in [(fetch(url, command: false), "the harness itself, although commands may"), (fetch("http://sub.\(allowSite):443/", command: true), "a name under it"),
                              (fetch("http://\(allowSite).evil.example:443/", command: true), "a name that begins like it"), (fetch("http://\(allowSite):8443/", command: true), "another port"),
                              (fetch("http://\(allowSite)/", command: true, tunnel: false), "a request without a tunnel"), (fetch("http://93.184.215.14:443/", command: true), "its address by the number")] {
            let (said, flow) = try await run(words)
            check(said.contains("403") && flow?.outcome == .blocked && log.connected.withLock { $0 }.isEmpty && server.requests == 1, "Not let through: \(what) (\(said))")
            check(what.contains("name") || what.contains("harness") || flow?.allowance == nil, "and not offered where it could not be: \(what)")
        }
        // In a tunnel to the site that is let through, by a command that may: whatever does not begin with that very name goes no further.
        let rest = Array("\r\n\r\n".utf8), request = Array("GET / HTTP/1.1\r\nHost: \(allowSite)\r\n\r\n".utf8)
        for (bytes, what) in [(hello(["other.example"]) + rest, "another site's name"), (hello([]) + rest, "no name"), (hello([allowSite, "other.example"]) + rest, "two names"), (hello([allowSite], hidden: true) + rest, "a hidden name behind its own"),
                              (request, "a request that is not encrypted"), (Array("SSH-2.0-x\r\n".utf8) + request, "another protocol")] {
            log.reset()
            let (said, _) = try await run(Self.command("/usr/bin/perl \(allowProgram) \(allowSite):443 \(hex(bytes))"))
            check(said.contains("/200") && !said.contains("200/200") && server.requests == 1 && log.connected.withLock { $0.count } == 1, "Nothing goes on that begins with \(what) (\(said))")
        }
        log.reset()
        let (own, _) = try await run(Self.command("/usr/bin/perl \(allowProgram) \(allowSite):443 \(hex(hello([allowSite], record: 40) + rest))"))
        check(own.hasSuffix("200/200") && server.requests == 2, "and its own name does, in many pieces too (\(own))")
        // Another blocked chat's program that got hold of this chat's proxy: its sandbox gives it away.
        let profile = "(version 1)(allow default)(deny network*)(allow network-outbound (remote ip \"localhost:*\"))"
        let (_, foreign) = try await netRun("/usr/bin/sandbox-exec", ["-p", profile, "/usr/bin/curl", "-s", "-o", "/dev/null", "-w", "%{http_connect}", "-p", url],
                                            environment: network.harnessEnvironment().merging(["PATH": "/usr/bin:/bin"]) { $1 })
        check(foreign == "403" && server.requests == 2, "A program of another blocked chat does not get out by this chat's allowed site (\(foreign))")
        network.end()

        // Where it leads: any address on this Mac or its network, and it is not let through.
        for (name, found) in [("the network beside a site's own address", ["93.184.215.14", "192.168.1.1"]), ("this Mac", ["127.0.0.1"]), ("this Mac, written for IPv6", ["::ffff:127.0.0.1"]), ("a link's own address", ["fe80::1"])] {
            log.reset()
            let near = try allowNetwork(reports, log, server, addresses: { _ in found })
            let last = reports.latest.last?.id ?? 0
            let (_, said) = try await netChat(fetch(url, command: true), environment: near.harnessEnvironment()) { near.begin(chat: chat, leader: $0) }
            let flow = await reports.ended { $0.id > last }
            check(said.contains("403") && flow?.outcome == .blocked && log.connected.withLock { $0 }.isEmpty && server.requests == 2, "A site that leads to \(name) is not let through (\(said.suffix(8)))")
            near.end()
        }
        // Not offered: through the person's own proxy, for a harness whose tools run in a gateway, and for the model's host.
        let proxied = NetUpstream(host: "proxy.corp", port: 3128)
        for (what, made) in [("through the person's own proxy", try allowNetwork(reports, log, server, upstream: proxied)), ("for Hermes Agent", try allowNetwork(reports, log, server, tool: "hermes")),
                             ("for OpenClaw", try allowNetwork(reports, log, server, tool: "openclaw")),
                             ("where the chat's model runs", try allowNetwork(reports, log, server, engine: NetEngine(host: allowSite, port: 11434, name: "Ollama")))] {
            log.reset()
            let last = reports.latest.last?.id ?? 0
            var environment = made.harnessEnvironment()
            environment["NO_PROXY"] = nil; environment["no_proxy"] = nil
            let (_, said) = try await netChat(fetch(url, command: true), environment: environment) { made.begin(chat: chat, leader: $0) }
            let flow = await reports.ended { $0.id > last && $0.host == allowSite }
            check(said.contains("403") && flow?.outcome == .blocked && flow?.allowance == nil && log.connected.withLock { $0 }.isEmpty, "Neither offered nor let through \(what) (\(said.suffix(8)))")
            made.end()
        }
        let spare = try allowNetwork(reports, log, server, upstream: NetUpstream(host: "proxy.corp", port: 3128, bypass: [".shellstar-check.example"]))
        let (_, direct) = try await netChat(fetch(url, command: true), environment: spare.harnessEnvironment()) { spare.begin(chat: chat, leader: $0) }
        check(direct.hasSuffix("200/200") && server.requests == 3, "A site that the person's proxy leaves out is let through as without one (\(direct.suffix(8)))")
        spare.end()
    }

    private static func networkAllowTakenBack() async throws {
        let server = try NetServer(size: 300, delay: 20), reports = NetReports(), log = AllowLog(), chat = UUID()
        defer { server.stop() }
        reports.blocked.withLock { _ = $0.insert(chat) }
        let pass = NetAllowance(host: allowSite, commands: true)!, url = "http://\(allowSite):443/slow"
        log.allowed.withLock { _ = $0.insert(pass) }
        let network = try allowNetwork(reports, log, server)
        let began = ContinuousClock.now
        async let said = netChat(fetch(url, command: true), environment: network.harnessEnvironment()) { network.begin(chat: chat, leader: $0) }
        while server.requests == 0, .now - began < .seconds(10) { try await Task.sleep(for: .milliseconds(20)) }
        network.cut()
        try await Task.sleep(for: .milliseconds(200))
        let still = network.connections
        log.allowed.withLock { $0 = [] }
        network.cut()
        _ = try await said
        let took = ContinuousClock.now - began, flow = await reports.ended { $0.host == allowSite }
        check(server.requests == 1 && still == 1 && took < .seconds(15) && flow?.ended != nil, "Taken back, an open connection to the site ends at once (\(took)), and not before")
        network.end()

        // Taken back between the look-up and the connection.
        let late = try allowNetwork(reports, log, server, addresses: { _ in log.allowed.withLock { $0 = [] }; return ["93.184.215.14"] })
        log.allowed.withLock { _ = $0.insert(pass) }
        let (_, refused) = try await netChat(fetch(url, command: true), environment: late.harnessEnvironment()) { late.begin(chat: chat, leader: $0) }
        check(refused.contains("403") && server.requests == 1, "Taken back while it connects, nothing goes over it (\(refused.suffix(8)))")
        late.end()
    }

    /// The hub's word reaches the proxies through the app's watch, at once.
    private static func networkAllowWatch(_ base: URL) async throws {
        let hub = NetworkHub(), chat = UUID(), pass = NetAllowance(host: allowSite, commands: true)!
        hub.policy.keepHistory = false
        let watch = NetworkWatch(hub: hub, historyFile: base.appendingPathComponent("allow.sqlite"), wires: false, scanOnly: true)
        defer { watch.stop() }
        let setup = watch.setup
        hub.set(chat, NetSwitches(blocked: true))
        let before = setup.allowed(chat, pass)
        hub.allow(chat, [pass])
        let after = setup.allowed(chat, pass), other = setup.allowed(UUID(), pass), kind = setup.allowed(chat, NetAllowance(host: allowSite, commands: false)!)
        hub.takeBack(chat, pass.site)
        hub.allow(chat, NetAllowance.both("www.shellstar-check.example"))
        let bare = setup.allowed(chat, NetAllowance(host: "shellstar-check.example", commands: false)!), under = setup.allowed(chat, NetAllowance(host: "a.shellstar-check.example", commands: true)!)
        check(bare && !under, "with \"www.\" and without, and no other name under it")
        check(!before && after && !other && !kind && !setup.allowed(chat, pass), "What the person lets through counts at once, for this chat and who asked, and no longer once it is taken back")
    }
}

private protocol KeychainQuiet { func noDialogs() }
private struct KeychainQuietly: KeychainQuiet {
    @available(macOS, deprecated: 10.10) func noDialogs() { SecKeychainSetUserInteractionAllowed(false) }
}
