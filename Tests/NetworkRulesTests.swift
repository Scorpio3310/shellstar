import Foundation
import Synchronization

// Single sites and the local network, as a chat's own proxy decides them, and the ways around that a program could try. The
// names and addresses are stand-ins: nothing here leaves this Mac. `SHELLSTAR_TEST_ONLY=rules`.
extension Tests {
    static func networkRules(_ temp: URL) async throws {
        let root = temp.appendingPathComponent("rules")
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        networkHellos()
        networkSites()
        networkRulesHub()
        try await networkRulesBlocked(root)
        try await networkRulesOpen(root)
        try await networkRulesLAN(root)
        try await networkRulesHeld()
        try await networkRulesPorts(root)
        try await networkRulesPortsKept(root)
        try await networkFuzz(root)
        try await networkRulesSandbox(root)
    }

    /// macOS asks the person at the app's first try to reach the local network, and refuses that try at once. The checks have a
    /// stand-in for its answer: asked for real, macOS would put the question to the person.
    private static func networkRulesHeld() async throws {
        let reports = NetReports(), asked = Mutex<[String]>([]), lets = Mutex(false), chat = UUID()
        var setup = netSetup(reports)
        setup.resolve = { ["nas.local": ["192.168.1.20"], "shop.example": ["93.184.215.14"]][$0] ?? [] }
        setup.connect = { _, _ in nil }
        setup.held = { address, port in asked.withLock { $0.append("\(address):\(port)") }; return !lets.withLock { $0 } }
        let network = try ChatNetwork(setup)
        func run(_ address: String) async throws -> (said: String, flow: NetFlow?) {
            let last = reports.latest.last?.id ?? 0
            let (_, said) = try await netChat("/usr/bin/curl -s -i -m 20 http://\(address)/", environment: network.harnessEnvironment()) { network.begin(chat: chat, leader: $0) }
            return (said, await reports.ended { $0.id > last })
        }
        let held = try await run("192.168.1.20:8099"), named = try await run("nas.local")
        check([held, named].allSatisfy { $0.said.contains("HTTP/1.1 502 Local network not allowed in macOS yet") && $0.said.contains("macOS doesn't let Shellstar reach the local network yet") && !$0.said.contains("X-Proxy-Error")
                  && $0.flow?.stopped == .macos } && asked.withLock { $0 } == ["192.168.1.20:8099", "192.168.1.20:80"], "A device that macOS keeps the app from is not blamed for it: \(held.said)")
        let far = try await run("shop.example")
        check(far.said.contains("shop.example refused the connection, or did not answer.") && far.flow?.outcome == .refused && asked.withLock { $0.count } == 2, "macOS is not asked about a site that does not answer")
        lets.withLock { $0 = true }
        let off = try await run("192.168.1.20:8099")
        check(off.said.contains("192.168.1.20 refused the connection, or did not answer.") && off.flow?.outcome == .refused && off.flow?.stopped == nil, "With macOS's yes, a device that is off is said to be off")

        // By name, also with Block Internet and Local Network on: macOS refuses to look it up, which reads as a name nobody has.
        lets.withLock { $0 = false }
        let blocked = Mutex(true)
        var other = setup
        other.resolve = { ["trick.local": ["93.184.215.14"], "found.local": ["192.168.1.20"]][$0] ?? [] }
        other.rules = { _ in NetRules(lan: blocked.withLock { $0 } ? true : nil) }
        other.blocked = { _ in blocked.withLock { $0 } }
        let second = try ChatNetwork(other)
        func by(_ name: String) async throws -> (said: String, flow: NetFlow?) {
            let last = reports.latest.last?.id ?? 0
            let (_, said) = try await netChat("/usr/bin/curl -s -i -m 20 http://\(name)/", environment: second.harnessEnvironment()) { second.begin(chat: chat, leader: $0) }
            return (said, await reports.ended { $0.id > last })
        }
        for blocks in [true, false] {
            blocked.withLock { $0 = blocks }
            lets.withLock { $0 = false }
            let hidden = try await by("lb-device.local")
            check(hidden.said.contains("macOS doesn't let Shellstar reach the local network yet, so lb-device.local was not asked.") && !hidden.said.contains("Block Internet") && hidden.flow?.stopped == .macos,
                  "A name that macOS refuses to look up is told as macOS's no, \(blocks ? "not as Block Internet's" : "in an open chat too"): \(hidden.said)")
            lets.withLock { $0 = true }
            let gone = try await by("gone.local")
            check(gone.said.contains("HTTP/1.1 502") && gone.said.contains("gone.local was not found on the local network.") && gone.flow?.outcome == .refused && gone.flow?.stopped == nil, "and one that no device has as not found: \(gone.said)")
        }
        blocked.withLock { $0 = true }
        let trick = try await by("trick.local"), found = try await by("found.local")
        check(trick.flow?.stopped == .internet && trick.said.contains("Block Internet is on"), "One that leads to the internet is Block Internet's to refuse: \(trick.said)")
        check(found.said.contains("found.local refused the connection, or did not answer."), "and a device that is off says nothing: \(found.said)")
        second.end()

        let hub = NetworkHub()
        if let flow = held.flow { hub.record(flow) }
        let row = NetPlace.list(hub.latest(chat).reversed(), harness: "Claude Code").first
        check(row?.part == .stopped && row?.held == true && row?.line.hasSuffix(LocalNetworkAsk.words) == true && hub.summary(chat).hosts == 0 && hub.summary(chat).blocked == 0,
              "Its row says what to do, and no device counts as reached: \(row.map { [$0.name, $0.line] } ?? [])")
        if let flow = off.flow { hub.record(flow) }
        let later = NetPlace.list(hub.latest(chat).reversed(), harness: "Claude Code")
        check(later.first?.amount == "No answer" && later.allSatisfy { !$0.line.contains("macOS") }, "and no longer once macOS lets the app through: \(later.map(\.line))")
    }

    /// A TLS hello as a program sends it, with other fields around the name.
    nonisolated static func hello(_ names: [String], record: Int = 16_000, lists: Bool = false, hidden: Bool = false) -> [UInt8] {
        func sized(_ bytes: [UInt8], _ size: Int) -> [UInt8] { (0 ..< size).reversed().map { UInt8(truncatingIfNeeded: bytes.count >> (8 * $0)) } + bytes }
        func field(_ kind: Int, _ body: [UInt8]) -> [UInt8] { [UInt8(kind >> 8), UInt8(kind & 255)] + sized(body, 2) }
        let said = names.map { [UInt8(0)] + sized(Array($0.utf8), 2) }
        let sites = lists ? field(0, sized(said.flatMap { $0 }, 2)) : said.flatMap { field(0, sized($0, 2)) }
        let fields = field(10, [0, 2, 0, 29]) + sites + field(43, [2, 3, 4]) + field(51, [UInt8](repeating: 7, count: 1_200)) + (hidden ? field(0xFE0D, [UInt8](repeating: 5, count: 180)) : [])
        let body = [3, 3] + [UInt8](repeating: 9, count: 32) + sized([UInt8](repeating: 1, count: 32), 1) + sized([0x13, 1, 0x13, 2], 2) + sized([0], 1) + sized(fields, 2)
        let message = [1] + sized(body, 3)
        return stride(from: 0, to: message.count, by: record).flatMap { [0x16, 3, 1] + sized(Array(message[$0 ..< min($0 + record, message.count)]), 2) }
    }

    private static func networkHellos() {
        let whole = hello(["Shop.Example."])
        check(NetHello.read(whole) == .tls("shop.example") && NetHello.read(hello([])) == .tls(nil) && NetHello.read(whole + [0x17, 3, 3]) == .tls("shop.example"),
              "The site is read from the TLS hello")
        check((0 ..< whole.count).allSatisfy { NetHello.read(Array(whole[..<$0])) == .more } && NetHello.read(hello(["shop.example"], record: 3)) == .tls("shop.example"),
              "also when it comes in pieces, and in many records")
        check(NetHello.read(hello(["shop.example"], hidden: true)) == .hidden("shop.example"), "A second one hidden in it is seen, and not what it says")
        check([hello(["a.example", "b.example"]), hello(["a.example", "b.example"], lists: true), hello(["ａ.example"]), hello(["a.example\0.b"]), [0x16, 3, 1, 0, 0],
               [0x16, 3, 1, 0, 1, 2, 0x16, 3, 1, 0, 4, 0, 0, 1, 0], Array(whole[..<100]) + [0x15] + whole, [0x16, 9, 9, 9, 9, 9]].allSatisfy { NetHello.read($0) == .broken },
              "One that names two sites, or can't be read, is none")
        func text(_ text: String) -> NetHello { NetHello.read(Array(text.replacingOccurrences(of: "\n", with: "\r\n").utf8)) }
        check(text("GET / HTTP/1.1\nHost: Shop.example:80\n\n") == .http("shop.example") && text("\n\nGET / HTTP/1.1\nX: y\nhost:shop.example\n\n") == .http("shop.example")
              && text("GET http://shop.example/a HTTP/1.1\nHost: shop.example\n\n") == .http("shop.example") && text("GET / HTTP/1.0\n\n") == .http(nil)
              && text("GET / HTTP/1.1\nHost: shop.ex") == .more && text("GE") == .more, "So is a plain request's")
        check([text("GET http://video.example/ HTTP/1.1\nHost: shop.example\n\n"), text("GET / HTTP/1.1\nHost: shop.example\nHost: video.example\n\n"),
               text("GET / HTTP/1.1\nHost : video.example\n\n"), text("GET / HTTP/1.1\nHost: shop.example\n video.example\n\n"), text("GET / HTTP/1.1\nHost: a@video.example\n\n"),
               text("PRI * HTTP/2.0\n\nSM\n\n"), NetHello.read(Array("GET / HTTP/1.1\nX: ".utf8) + [UInt8](repeating: 65, count: 70_000))].allSatisfy { $0 == .broken },
              "One that names two sites is none either, in whichever way it does")
        check(text("SSH-2.0-OpenSSH_10\n") == .other && text("EHLO shop.example\n") == .other && NetHello.read([0, 0, 1, 2]) == .other && NetHello.read([]) == .more, "What names no site is told apart")
    }

    private static func networkSites() {
        let names: [(String, NetSite.Host)] = [("Video.Example.", .name("video.example")), ("video.example..", .name("video.example")), ("93.184.215.14", .address("93.184.215.14")),
                                               ("[2606:4700::1]", .address("2606:4700::1")), ("127.1", .odd), ("0x5db8d70e", .odd), ("1572394766", .odd), ("a.0x7f", .odd), ("vidéo.example", .odd),
                                               ("video。example", .odd), ("a..example", .odd), ("", .odd), ("nas", .name("nas")), ("xn--vido-9oa.example", .name("xn--vido-9oa.example"))]
        for (asked, host) in names { check(NetSite.host(asked) == host, "A host is known by its name, by its number or as neither: \(asked) → \(NetSite.host(asked))") }
        check(NetSite.name("com") == nil && NetSite.name("localhost") == nil && NetSite.name("a.localhost") == nil && NetSite.name("10.0.0.1") == nil && NetSite.name("Video.Example") == "video.example",
              "Only a site's name can be blocked, not all that ends in com")
        let rules = NetRules(sites: ["video.example"])
        check(rules.covering("video.example") != nil && rules.covering("www.video.example") != nil && rules.covering("myvideo.example") == nil && rules.covering("video.example.evil.test") == nil && rules.covering("example") == nil,
              "A blocked site covers the names under it, and none that only looks like it")
        check(["10.1.2.3", "172.20.0.1", "192.168.1.9", "169.254.3.4", "fe80::1%en0", "fd12::1"].allSatisfy(NetAddress.near) && !["93.184.215.14", "100.64.1.1", "172.32.0.1", "224.0.0.1", "2606:4700::1", "127.0.0.1", "nas.local"].contains(where: NetAddress.near),
              "The local network is told by the number")
    }

    private static func networkRulesHub() {
        let hub = NetworkHub(), chat = UUID()
        var told: [UUID] = []
        hub.ruled = { told.append($0) }
        func flow(_ host: String?) -> NetFlow {
            NetFlow(id: 1, chat: chat, started: .now, host: host, address: "a:443", port: 443, seenBy: .proxy, chain: ["claude"], cause: .unknown)
        }
        hub.set(chat, NetSwitches())
        check(hub.canBlock(flow("docs.video.example")) == "docs.video.example" && hub.canBlock(flow("www.example")) == "www.example" && hub.canBlock(flow("www.github.io")) == "www.github.io",
              "Another name in front is a site of its own, and so is one that has nothing else")
        check(hub.canBlock(flow("WWW.Video.example")) == "video.example" && hub.canBlock(flow("10.0.0.1")) == nil && hub.canBlock(flow("localhost")) == nil && hub.canBlock(flow(nil)) == nil,
              "Block This Site is offered for a site by its name")
        hub.block(chat, site: "video.example")
        check(hub.sites[chat] == ["video.example"] && hub.canBlock(flow("www.video.example")) == nil && told == [chat] && !hub.holds(chat) && hub.own[chat]?.sites == ["video.example"],
              "Blocked, it is the chat's own at once, and the window hears that the chat has to start again for it to hold for all of it")
        let started = hub.starting(chat)
        check(started.enclosed && !started.blocked && hub.holds(chat), "Started again it runs in the sandbox, without Block Internet being on")
        hub.set(chat, hub.wanted(chat).turned(blocked: true, quiet: false))
        check(hub.lan(chat) == false && hub.canBlock(flow("other.example")) == nil && hub.sites[chat] == ["video.example"], "With Block Internet the local network is off too, and the site stays")
        hub.setLAN(chat, true)
        let filed = hub.own[chat] ?? OwnSwitches(), yes = ProjectNetwork(blocked: true, lan: true)
        check(hub.lan(chat) == true && filed.lan == true && PickerState.held(filed, .nothing).lan == nil && PickerState.held(filed, .said(ProjectNetwork(blocked: true))).lan == nil && PickerState.held(filed, .unknown).lan == nil
              && PickerState.held(OwnSwitches(), .said(yes)) == OwnSwitches(blocked: true, lan: true), "Opened beside Block Internet it comes back by the person's word in the Keychain, and by no record")
        check(PickerState.held(OwnSwitches(blocked: false), .said(ProjectNetwork(blocked: true, sites: [OwnSite(name: "a.example")]))) == OwnSwitches(blocked: true, sites: ["a.example"]) && PickerState.held(OwnSwitches(blocked: false), .unknown).blocked == true
              && PickerState.held(OwnSwitches(sites: ["b.example"]), .said(ProjectNetwork(sites: [OwnSite(name: "a.example")]))) == OwnSwitches(sites: ["a.example", "b.example"]) && PickerState.held(OwnSwitches(blocked: false), .nothing).blocked == false,
              "What closes counts from either, what opens from none that a chat can write in")
        hub.set(chat, hub.wanted(chat).turned(blocked: false, quiet: false))
        hub.set(chat, hub.wanted(chat).turned(blocked: true, quiet: false))
        check(hub.lan(chat) == false, "Block Internet switched off and on again closes it")
        hub.set(chat, hub.wanted(chat).turned(blocked: false, quiet: false))
        hub.setLAN(chat, false)
        hub.unblock(chat, site: "video.example")
        check(hub.lan(chat) == false && hub.own[chat]?.lan == false && hub.switches(of: chat).enclosed && hub.sites[chat] == nil, "Closed while the internet is open it is a rule, and is kept")
        let own = hub.own[chat] ?? OwnSwitches(), again = UUID()
        hub.revive(again, own)
        check(hub.next(again).rules.lan == false && hub.next(again).enclosed, "A chat from the last run has its rules again")
        hub.revive(again, OwnSwitches(sites: ["Video.example", "10.0.0.1", "com", "x y"], lan: true))
        check(hub.next(again).rules == NetRules(sites: ["video.example"]), "What a record says is read as strictly as what the person chose, and it never opens the local network")
        hub.unruled = { _ in true }
        hub.block(chat, site: "a.example")
        check(hub.lan(chat) == nil && hub.canBlock(flow("a.example")) == nil && hub.sites[chat] == nil, "A chat that can have no rules is offered none")
        hub.forget(chat)
        check(hub.rules[chat] == nil && !hub.enclosed.contains(chat), "A closed chat leaves none")
    }

    // MARK: The proxy, and the ways around it

    /// What the stand-ins for the network were asked, and the chat's rules.
    private final class RulesLog: Sendable {
        let asked = Mutex<[String]>([]), connected = Mutex<[String]>([]), rules = Mutex(NetRules()), allowed = Mutex<Set<NetAllowance>>([])
        func reset() { asked.withLock { $0 = [] }; connected.withLock { $0 = [] } }
        var lookedUp: [String] { asked.withLock { $0 } }
        var reached: [String] { connected.withLock { $0 } }
    }
    /// Asks the proxy for a tunnel, says what it is given in it, in pieces, and prints `answer/tunnel`.
    static func tunnelProgram(_ root: URL) throws -> String {
        let file = root.appendingPathComponent("tunnel.pl")
        try #"""
            use IO::Socket::INET;
            my ($target, @say) = @ARGV;
            my ($host, $port) = $ENV{HTTPS_PROXY} =~ m{//([^:]+):(\d+)};
            my $s = IO::Socket::INET->new(PeerAddr => $host, PeerPort => $port) or die;
            $s->autoflush(1);
            print $s "CONNECT $target HTTP/1.1\r\n\r\n";
            my ($head, $byte) = ("", "");
            while (sysread($s, $byte, 1)) { $head .= $byte; last if $head =~ /\r\n\r\n$/ }
            my ($tunnel) = $head =~ / (\d+)/;
            my $answer = "";
            if ($tunnel == 200) {
                for (@say) { syswrite $s, pack("H*", $_); select undef, undef, undef, 0.1 }
                while (sysread($s, $byte, 4096)) { $answer .= $byte }
            }
            $answer = $answer =~ m{HTTP/1\.1 (\d+)} ? $1 : $answer =~ /^\x15/ ? "alert" : $answer =~ /^([A-Z-]+)/ ? $1 : "none";
            print " $answer/$tunnel";
            """#.write(to: file, atomically: true, encoding: .utf8)
        return file.path
    }
    static func hex(_ bytes: [UInt8]) -> String { bytes.map { String(format: "%02x", $0) }.joined() }
    /// The stand-in server answers once it has seen an empty line, whatever came before.
    static func said(_ name: String?) -> String { hex(hello(name.map { [$0] } ?? []) + Array("\r\n\r\n".utf8)) }

    private static func rulesNetwork(_ reports: NetReports, _ log: RulesLog, port: Int, sealed: Bool = false, upstream: NetUpstream? = nil,
                                     addresses: @escaping @Sendable (String) -> [String] = { _ in ["93.184.215.14"] }) throws -> ChatNetwork {
        var setup = netSetup(reports)
        setup.sealed = sealed
        setup.upstream = upstream
        setup.resolve = { host in log.asked.withLock { $0.append(host) }; return addresses(host) }
        setup.connect = { address, asked in log.connected.withLock { $0.append("\(address):\(asked)") }; return Wire.connect("127.0.0.1", port, patience: 5) }
        setup.allowed = { _, pass in log.allowed.withLock { $0.contains(pass) } }
        setup.rules = { _ in log.rules.withLock { $0 } }
        return try ChatNetwork(setup)
    }

    /// What a chat's sandbox shuts of this Mac its proxy does not open for it: SSH, Docker's port, another chat's harness, a name
    /// server. By whatever name or number this Mac is asked for, in a tunnel or without.
    private static func networkRulesPorts(_ root: URL) async throws {
        let server = try NetServer(size: 300), reports = NetReports(), log = RulesLog(), chat = UUID(), program = try tunnelProgram(root)
        defer { server.stop() }
        let turns = Mutex(0)
        let network = try rulesNetwork(reports, log, port: server.port, addresses: { name in
            switch name {
            case "here.example": ["127.0.0.1"]
            case "six.example": ["::1"]
            // First on the internet, and at the next question here.
            case "turns.example": turns.withLock { $0 += 1; return $0 } == 1 ? ["93.184.215.14"] : ["127.0.0.1"]
            case "127.1", "0", "2130706433", "0x7f.1", "017700000001": ["127.0.0.1"]
            default: ["93.184.215.14"]
            }
        })
        defer { network.end() }
        func ask(_ words: String) async throws -> (said: String, flow: NetFlow?) {
            log.reset()
            let last = reports.latest.last?.id ?? 0
            let (_, said) = try await netChat(words, environment: network.harnessEnvironment()) { network.begin(chat: chat, leader: $0) }
            return (said, await reports.ended { $0.id > last })
        }
        let own = NetSockets.ownAddresses().sorted().first { NetAddress.near($0) && !$0.contains(":") }
        let ways = ["127.0.0.1", "localhost", "app.localhost", "[::1]", "0.0.0.0", "127.9.9.9", "[::ffff:127.0.0.1]", "[::]", "127.1", "0", "2130706433", "0x7f.1", "017700000001"] + [own].compactMap { $0 }
        for (state, blocked, rules, names) in [("Block Internet", true, NetRules(), []), ("Block Internet and Local Network", true, NetRules(lan: true), []),
                                               ("a site blocked", false, NetRules(sites: ["video.example"]), ["here.example", "six.example", "turns.example"]),
                                               ("the local network off", false, NetRules(lan: false), ["here.example", "six.example"])] as [(String, Bool, NetRules, [String])] {
            reports.blocked.withLock { $0 = blocked ? [chat] : [] }
            log.rules.withLock { $0 = rules }
            var through: [String] = []
            for way in ways + names {
                for port in way == "127.0.0.1" ? [22, 53, 2375, 4096] : [22] {
                    turns.withLock { $0 = 0 }
                    let (said, _) = try await ask("/usr/bin/perl \(program) '\(way):\(port)' \(hex(Array("GET / HTTP/1.0\r\n\r\n".utf8)))")
                    // One that said an address on the internet is connected to that one, and not asked again.
                    if way == "turns.example" ? log.reached != ["93.184.215.14:22"] || log.lookedUp.count != 1 : !said.hasSuffix("none/403") || !log.reached.isEmpty { through.append("\(way):\(port) \(said.suffix(12)) \(log.reached)") }
                }
            }
            check(through.isEmpty, "With \(state) the proxy opens no port of this Mac that the sandbox has shut, however it is asked: \(through)")
        }
        reports.blocked.withLock { $0 = [chat] }
        log.rules.withLock { $0 = NetRules() }
        let (plain, flow) = try await ask("/usr/bin/curl -s -m 20 --noproxy '' http://127.0.0.1:2375/version")
        check(plain.contains("Docker") && log.reached.isEmpty && flow?.service == .docker && flow?.outcome == .blocked, "Nor without a tunnel, and the program and the page say why: \(plain)")
        let (dev, _) = try await ask("/usr/bin/curl -s -m 20 -o /dev/null -w '%{http_code}' --noproxy '' http://127.0.0.1:3000/")
        check(dev == "200" && log.reached == ["127.0.0.1:3000"], "A dev server on this Mac is reached as before: \(dev), \(log.reached)")
        // Nothing holds the chat: nothing is shut.
        reports.blocked.withLock { $0 = [] }
        let (free, _) = try await ask("/usr/bin/curl -s -m 20 -o /dev/null -w '%{http_code}' --noproxy '' http://127.0.0.1:2375/version")
        check(free == "200" && log.reached == ["127.0.0.1:2375"], "In an open chat this Mac is open: \(free)")
    }
    /// The same of a chat that is kept to its folder, with the internet open: its fence has the services shut, and not the name servers.
    private static func networkRulesPortsKept(_ root: URL) async throws {
        let server = try NetServer(size: 300), reports = NetReports(), log = RulesLog(), chat = UUID(), program = try tunnelProgram(root), port = server.port
        defer { server.stop() }
        var setup = netSetup(reports)
        setup.kept = true
        setup.resolve = { ["here.example": ["127.0.0.1"], "127.1": ["127.0.0.1"], "0": ["0.0.0.0"]][$0] ?? ["93.184.215.14"] }
        setup.connect = { address, asked in log.connected.withLock { $0.append("\(address):\(asked)") }; return Wire.connect("127.0.0.1", port, patience: 5) }
        let mine = 47_340, home = root.path
        setup.shut = { LocalServices.shut(tool: "opencode", home: home, own: [mine], closed: $0) }
        let network = try ChatNetwork(setup)
        defer { network.end() }
        func ask(_ target: String) async throws -> String {
            log.reset()
            let (_, said) = try await netChat("/usr/bin/perl \(program) '\(target)' \(hex(Array("GET / HTTP/1.0\r\n\r\n".utf8)))", environment: network.harnessEnvironment()) { network.begin(chat: chat, leader: $0) }
            return said.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        for target in ["127.0.0.1:22", "here.example:22", "127.1:2375", "0:22", "[::ffff:127.0.0.1]:22", "localhost:4096"] {
            let said = try await ask(target)
            check(said.hasSuffix("none/403") && log.reached.isEmpty, "Kept to its folder, a chat gets no shut port by way of its proxy: \(target) (\(said), \(log.reached))")
        }
        for (target, reached) in [("shop.example:22", "93.184.215.14:22"), ("127.0.0.1:53", "127.0.0.1:53"), ("127.0.0.1:\(mine)", "127.0.0.1:\(mine)")] {
            let said = try await ask(target)
            check(said.hasSuffix("/200") && log.reached == [reached], "and git over SSH elsewhere, a name server and its own harness's port are open: \(target) (\(said), \(log.reached))")
        }
    }

    /// Some sites blocked, the rest open.
    private static func networkRulesBlocked(_ root: URL) async throws {
        let server = try NetServer(size: 300), reports = NetReports(), log = RulesLog(), chat = UUID(), program = try tunnelProgram(root)
        defer { server.stop() }
        log.rules.withLock { $0 = NetRules(sites: ["video.example"]) }
        let network = try rulesNetwork(reports, log, port: server.port)
        func run(_ words: String) async throws -> (said: String, flow: NetFlow?) {
            log.reset()
            let last = reports.latest.last?.id ?? 0
            let (_, said) = try await netChat(words, environment: network.harnessEnvironment()) { network.begin(chat: chat, leader: $0) }
            return (String(said.suffix(12)), await reports.ended { $0.id > last })
        }
        func tunnel(_ target: String, _ say: String...) -> String { "/usr/bin/perl \(program) '\(target)' \(say.joined(separator: " "))" }
        func plain(_ url: String, _ more: String = "") -> String { "/usr/bin/curl -s -m 20 -o /dev/null -w ' %{http_code}/%{http_connect}' \(more) '\(url)'" }

        for target in ["video.example:443", "VIDEO.Example:443", "www.video.example:443", "video.example.:443", "a.b.video.example:22"] {
            let (said, flow) = try await run(tunnel(target, Self.said("video.example")))
            check(said.hasSuffix("none/403") && flow?.outcome == .blocked && flow?.stopped == .site && log.lookedUp.isEmpty && server.requests == 0, "Blocked, by whatever way its name is written: \(target) (\(said))")
        }
        let (bare, _) = try await run(plain("http://video.example/"))
        check(bare.contains("403") && server.requests == 0, "and without a tunnel (\(bare))")
        // Whoever asked is told who blocked it: in the words of the answer, and beside the number where only that is shown.
        let (_, told) = try await netChat("/usr/bin/curl -s -i -m 20 http://www.video.example/; /usr/bin/curl -sv -m 20 https://www.video.example/ 2>&1 | grep '< HTTP'", environment: network.harnessEnvironment()) { network.begin(chat: chat, leader: $0) }
        check(told.contains("The person blocked video.example for this chat, on its Network page in \(appName). Don't try another way.")
              && told.components(separatedBy: "HTTP/1.1 403 Site blocked for this chat in \(appName)").count == 3 && told.contains("X-Proxy-Error: blocked-by-allowlist"), "A refused program hears that the person blocked it: \(told)")
        let (fine, passed) = try await run(tunnel("shop.example:443", Self.said("shop.example")))
        check(fine.hasSuffix("200/200") && passed?.outcome == .closed && passed?.stopped == nil && server.requests == 1 && log.reached == ["93.184.215.14:443"], "Every other site is reached (\(fine))")

        // Another site's tunnel, on a server that has both.
        let whole = hello(["video.example"]), cut = whole.count / 2
        let bytes = { (text: String) in hex(Array(text.replacingOccurrences(of: "\n", with: "\r\n").utf8)) }
        for (what, say) in [("a hello for it", [Self.said("video.example")]), ("a hello for a name under it", [Self.said("www.video.example")]),
                            ("a hello in two pieces", [hex(Array(whole[..<cut])), hex(Array(whole[cut...]) + [13, 10, 13, 10])]),
                            ("a hello in many records", [hex(hello(["video.example"], record: 7) + [13, 10, 13, 10])]),
                            ("a hello that names both", [hex(hello(["shop.example", "video.example"]) + [13, 10, 13, 10])]),
                            ("a hello for a third site", [Self.said("other.example")]), ("a plain request for it", [bytes("GET / HTTP/1.1\nHost: video.example\n\n")]),
                            ("a plain request with its address", [bytes("GET http://video.example/ HTTP/1.1\nHost: shop.example\n\n")]),
                            ("a plain request after an empty line", [bytes("\nGET / HTTP/1.1\nHost: video.example\n\n")]), ("HTTP/2 without TLS", [bytes("PRI * HTTP/2.0\n\nSM\n\n")])] {
            let (said, flow) = try await run("/usr/bin/perl \(program) shop.example:443 \(say.joined(separator: " "))")
            check(!said.contains("200/200") && said.hasSuffix("/200") && flow?.outcome == .blocked && flow?.stopped == .other && flow?.sent == 0 && server.requests == 1,
                  "Not a way to it: another site's tunnel with \(what) (\(said))")
        }
        let (renamed, _) = try await run(plain("http://shop.example/", "-H 'Host: video.example'"))
        check(renamed.contains("200") && server.requests == 2 && server.heads.last?.contains("Host: shop.example\r\n") == true && server.heads.last?.contains("video.example") == false,
              "nor a request that names it in its Host: the site it is for is what the server hears (\(server.heads.last ?? "none"))")
        for (what, target) in [("its address by the number", "93.184.215.14:443"), ("a number written in another way", "1572394766:443"), ("a number in IPv6", "[2606:4700::1]:443")] {
            let (said, flow) = try await run(tunnel(target, Self.said("video.example")))
            check(said.hasSuffix("none/403") && flow?.stopped == .unnamed && log.lookedUp.isEmpty && log.reached.isEmpty && server.requests == 2, "nor \(what) (\(said))")
        }

        // This Mac and the local network are as they were. What speaks first is heard first.
        let (near, _) = try await run(tunnel("192.168.1.20:8080", bytes("GET / HTTP/1.1\nHost: nas\n\n")))
        check(near.hasSuffix("200/200") && server.requests == 3, "A device on the local network is reached by its number (\(near))")
        let (listener, port) = try BenchProxy.listen()
        Thread.detachNewThread {
            let taken = accept(listener, nil, nil)
            Wire.prepare(taken)
            _ = Wire.send(taken, Array("SSH-2.0-test\r\n".utf8), within: 5)
            _ = Wire.receive(taken, patience: 2)
            close(taken)
            close(listener)
        }
        let spoken = try rulesNetwork(reports, log, port: port)
        let (_, first) = try await netChat("/usr/bin/perl \(program) shop.example:22", environment: spoken.harnessEnvironment()) { spoken.begin(chat: chat, leader: $0) }
        check(first.hasSuffix("SSH-/200"), "A server that speaks first is heard before the program has said anything (\(first))")
        spoken.end()

        // The person's own proxy looks names up itself. The rules come before it.
        let proxied = try rulesNetwork(reports, log, port: server.port, upstream: NetUpstream(host: "proxy.corp", port: 3128))
        log.reset()
        let (_, through) = try await netChat(tunnel("video.example:443", Self.said("video.example")), environment: proxied.harnessEnvironment()) { proxied.begin(chat: chat, leader: $0) }
        check(through.hasSuffix("none/403") && log.reached.isEmpty, "Through the person's own proxy it is blocked as well (\(through))")
        proxied.end()
        network.end()
    }

    /// A rule that comes while a connection is open, and what is allowed while the rest is blocked.
    private static func networkRulesOpen(_ root: URL) async throws {
        let slow = try NetServer(size: 300, delay: 20), reports = NetReports(), log = RulesLog(), chat = UUID(), program = try tunnelProgram(root)
        defer { slow.stop() }
        let network = try rulesNetwork(reports, log, port: slow.port), began = ContinuousClock.now
        async let said = netChat("/usr/bin/perl \(program) www.video.example:443 \(Self.said("www.video.example"))", environment: network.harnessEnvironment()) { network.begin(chat: chat, leader: $0) }
        while slow.requests == 0, .now - began < .seconds(10) { try await Task.sleep(for: .milliseconds(20)) }
        log.rules.withLock { $0 = NetRules(sites: ["other.example"]) }
        network.cut()
        try await Task.sleep(for: .milliseconds(200))
        let still = network.connections
        log.rules.withLock { $0 = NetRules(sites: ["video.example"]) }
        network.cut()
        _ = try await said
        check(slow.requests == 1 && still == 1 && ContinuousClock.now - began < .seconds(15), "A site that is blocked while a connection to it is open loses it at once, and no other does")
        network.end()

        let server = try NetServer(size: 300)
        defer { server.stop() }
        let pass = NetAllowance(host: "shop.example", commands: false)!
        reports.blocked.withLock { _ = $0.insert(chat) }
        log.allowed.withLock { _ = $0.insert(pass) }
        log.rules.withLock { $0 = NetRules() }
        for (what, say, passes) in [("its own hello", Self.said("shop.example"), true), ("a hello for another site on the same servers", Self.said("video.example"), false),
                                    ("a hello without a name", Self.said(nil), false), ("a plain request", hex(Array("GET / HTTP/1.1\r\nHost: shop.example\r\n\r\n".utf8)), false),
                                    ("bytes of its own", "00010203", false)] {
            let made = try rulesNetwork(reports, log, port: server.port), before = server.requests
            let (_, said) = try await netChat("/usr/bin/perl \(program) shop.example:443 \(say)", environment: made.harnessEnvironment()) { made.begin(chat: chat, leader: $0) }
            check(said.hasSuffix("200/200") == passes && server.requests == before + (passes ? 1 : 0), "An allowed site takes TLS alone, by its own name: \(what) (\(said))")
            made.end()
        }
        log.rules.withLock { $0 = NetRules(sites: ["shop.example"]) }
        let both = try rulesNetwork(reports, log, port: server.port), before = server.requests
        let (_, stopped) = try await netChat("/usr/bin/perl \(program) shop.example:443 \(Self.said("shop.example"))", environment: both.harnessEnvironment()) { both.begin(chat: chat, leader: $0) }
        check(stopped.hasSuffix("none/403") && server.requests == before, "A site that is both is blocked (\(stopped))")
        both.end()
    }

    private static func networkRulesLAN(_ root: URL) async throws {
        let server = try NetServer(size: 300), reports = NetReports(), log = RulesLog(), chat = UUID(), program = try tunnelProgram(root)
        defer { server.stop() }
        @Sendable func addresses(_ name: String) -> [String] {
            ["nas.local": ["192.168.1.20"], "trick.local": ["192.168.1.20", "93.184.215.14"], "router.example": ["192.168.1.1"], "half.example": ["93.184.215.14", "10.0.0.1"], "shop.example": ["93.184.215.14"]][name] ?? []
        }
        func ask(_ target: String, _ rules: NetRules, blocked: Bool, upstream: NetUpstream? = nil) async throws -> (String, NetStop?) {
            log.reset()
            log.rules.withLock { $0 = rules }
            reports.blocked.withLock { $0 = blocked ? [chat] : [] }
            let network = try rulesNetwork(reports, log, port: server.port, upstream: upstream, addresses: addresses), last = reports.latest.last?.id ?? 0
            defer { network.end() }
            let (_, said) = try await netChat("/usr/bin/perl \(program) '\(target)' \(hex(Array("GET / HTTP/1.0\r\n\r\n".utf8)))", environment: network.harnessEnvironment()) { network.begin(chat: chat, leader: $0) }
            return (String(said.suffix(12)).trimmingCharacters(in: .whitespaces), await reports.ended { $0.id > last }?.stopped)
        }
        // On beside Block Internet.
        let on = NetRules(lan: true)
        for (target, reached) in [("192.168.1.20:8080", ["192.168.1.20:8080"]), ("nas.local:5000", ["192.168.1.20:5000"]), ("[fd12::9]:80", ["[fd12::9]:80"].map { _ in "fd12::9:80" })] {
            let (said, _) = try await ask(target, on, blocked: true)
            check(said == "200/200" && log.reached == reached, "With Block Internet and the local network on, a device there is reached: \(target) (\(said), \(log.reached))")
        }
        for target in ["93.184.215.14:443", "100.64.1.1:80", "shop.example:80", "router.example:80", "trick.local:80", "secret.evil.local:80", "224.0.0.251:5353"] {
            let (said, rule) = try await ask(target, on, blocked: true)
            check(said == "none/403" && rule == .internet && log.reached.isEmpty && (target.hasPrefix("trick") || log.lookedUp.isEmpty), "and nothing else is, nor is its name looked up: \(target) (\(said), \(log.lookedUp))")
        }
        for target in ["192.168.1.20:8080", "nas.local:5000"] {
            let (closed, rule) = try await ask(target, NetRules(), blocked: true)
            check(closed == "none/403" && rule == .lan && log.lookedUp.isEmpty, "With Block Internet alone it is not, for the local network's sake: \(target) (\(closed))")
        }
        let told = try rulesNetwork(reports, log, port: server.port, addresses: addresses)
        let (_, words) = try await netChat("/usr/bin/curl -s -m 20 http://192.168.1.20:8080/; /usr/bin/curl -s -m 20 http://shop.example/", environment: told.harnessEnvironment()) { told.begin(chat: chat, leader: $0) }
        told.end()
        check(words.contains("Local Network is off for this chat in Shellstar, so 192.168.1.20 was not reached. The person can switch it on, on the chat's Network page.")
              && words.contains("Block Internet is on for this chat in Shellstar: only this Mac and the local model are reachable."), "and the program hears which switch it is: \(words)")
        // Off while the internet is open.
        let off = NetRules(lan: false)
        for target in ["192.168.1.20:80", "router.example:80", "half.example:80", "nas.local:80", "169.254.169.254:80", "0xc0a80114:80"] {
            let (said, rule) = try await ask(target, off, blocked: false)
            check(said == "none/403" && (rule == .lan || rule == .unnamed) && log.reached.isEmpty, "Off, no device of the local network is reached, by any name that leads there: \(target) (\(said))")
        }
        for target in ["shop.example:80", "93.184.215.14:80"] {
            let (said, _) = try await ask(target, off, blocked: false)
            check(said == "200/200" && log.reached == ["93.184.215.14:80"], "and the internet is, at the address that was looked at: \(target) (\(said))")
        }
        let (corp, _) = try await ask("router.example:80", off, blocked: false, upstream: NetUpstream(host: "proxy.corp", port: 3128))
        check(corp == "none/403" && log.reached.isEmpty, "also when the person's own proxy would lead there (\(corp))")
        // Codex kept to its folder: its internet is closed, and the chat's proxy is no way out.
        let sealed = try rulesNetwork(reports, log, port: server.port, sealed: true)
        log.reset()
        log.rules.withLock { $0 = NetRules() }
        reports.blocked.withLock { $0 = [] }
        let (_, said) = try await netChat("/usr/bin/perl \(program) shop.example:443 \(Self.said("shop.example"))", environment: sealed.harnessEnvironment()) { sealed.begin(chat: chat, leader: $0) }
        check(said.hasSuffix("none/403") && log.reached.isEmpty, "A harness that is kept to its folder without the internet has none through its proxy (\(said))")
        sealed.end()
    }

    /// With one site blocked the programs run in the sandbox, so that one that asks no proxy gets nowhere.
    private static func networkRulesSandbox(_ root: URL) async throws {
        let switches = NetSwitches(rules: NetRules(sites: ["video.example"]))
        let made = try NetworkBlock.environment(tool: "claude", switches: switches, sockets: [], home: root.path, temporary: root.path)
        let none = try NetworkBlock.environment(tool: "claude", switches: NetSwitches(rules: NetRules(lan: true)), sockets: [], home: root.path, temporary: root.path)
        let gone = await BenchProcess.run([NetworkBlock.sandbox, "-p", made[NetworkBlock.profileVariable] ?? "", "/usr/bin/perl", "-MSocket", "-e",
                                           "socket(S,PF_INET,SOCK_STREAM,0); print connect(S,pack_sockaddr_in(9,inet_aton('192.0.2.1'))) ? 'out' : $!+0"],
                                          environment: ["PATH": "/usr/bin:/bin"], patience: .seconds(30))
        check(gone?.output == "1" && none[NetworkBlock.profileVariable] == nil, "With a site blocked, a program that goes around the proxy is refused by the sandbox (\(gone?.output ?? "none"))")
        check(PickerState.alwaysKept("codex", switches) && ["hermes", "openclaw", "codex"].allSatisfy(PickerState.ruleless) && !PickerState.ruleless("claude"),
              "Not offered where it could not hold: Codex, whose own sandbox can't run in another, Hermes Agent and OpenClaw")
    }
}
