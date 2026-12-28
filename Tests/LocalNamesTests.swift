import Foundation
import Synchronization

// The names that this Mac answers for itself (`LocalNames`): what its files say, the question to its name server, and what the
// chat's proxy lets through by them. All of it with stand-ins: the Mac's own files and its name server are not asked.
extension Tests {
    static func localNames(_ base: URL) async throws {
        let root = base.appendingPathComponent("localnames")
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        defer { LocalNames.stand.withLock { $0 = nil } }
        localNamesFiles()
        localNamesAnswers()
        try await localNamesServer()
        try await localNamesProxy(root)
        await localNamesPage()
    }

    private static func localNamesFiles() {
        let book = LocalNames.Book(LocalNames.Files(hosts: """
            127.0.0.1 localhost
            127.0.0.1\tshop.dev www.shop.dev # the shop
            ::1 shop.dev
            192.168.1.20 nas.test
            0.0.0.0 ads.example
            127.0.0.1 half.example
            93.184.215.14 half.example
            127.0.0.1 plain
            """, resolvers: ["test": "nameserver 127.0.0.1\n", "corp": "nameserver 10.0.0.53\n", "lab.corp": "domain lab.corp\nnameserver ::1\nport 5353\n", "empty": "", "mixed": "nameserver 127.0.0.1\nnameserver 9.9.9.9"]))
        let here = ["shop.dev", "WWW.Shop.dev.", "plain", "a.test", "a.b.TEST", "x.lab.corp", "lab.corp", "localhost"]
        let not = ["nas.test", "ads.example", "half.example", "test", "x.corp", "x.empty", "x.mixed", "mytest", "shop.dev.example", "evil-shop.dev", "x.localtest.me", "", "."]
        check(here.allSatisfy { LocalNames.here($0, in: book) }, "This Mac's names, by its hosts and by its name server: \(here.filter { !LocalNames.here($0, in: book) })")
        check(!not.contains { LocalNames.here($0, in: book) }, "No other is: \(not.filter { LocalNames.here($0, in: book) })")
        check(book.domain(of: "x.lab.corp")?.port == 5353 && book.domain(of: "x.lab.corp")?.servers == ["::1"], "The longest domain counts, with its port")
        let (patterns, whole) = LocalNames.patterns(in: book)
        check(patterns.contains(#"shop\\.dev"#) && patterns.contains(#"[a-z0-9._-]+\\.test"#) && patterns.contains(#"lab\\.corp"#) && !patterns.contains { $0.contains("nas") || $0.contains("half") } && whole, "The browser's rules have the same: \(patterns)")
        let long = LocalNames.patterns(in: LocalNames.Book(LocalNames.Files(hosts: (0 ..< 600).map { "127.0.0.1 a\($0).example" }.joined(separator: "\n") + "\n127.0.0.1 z.shop.test zz.localhost", resolvers: ["test": "nameserver 127.0.0.1"])))
        check(!long.whole && long.names.count == 501 && long.names.first == #"[a-z0-9._-]+\\.test"# && long.names[1] == #"zz\\.localhost"#, "Of a list against advertisements only a part, behind the names that are for this alone: \(long.names.count) \(long.names.prefix(3))")
        LocalNames.standIn(hosts: "192.168.1.20 nas.test", resolvers: ["test": "nameserver 127.0.0.1"])
        check(LocalNames.known("nas.test") && !LocalNames.here("nas.test") && LocalNames.addresses("nas.test") == ["192.168.1.20"] && LocalNames.addresses("x.localtest.me") == nil,
              "One that the files send to a device leads there, and of any other nobody is asked")
        check(NetSite.typed("https://shop.test/login") == .site("shop.test") && NetSite.typed("nas.test") == .site("nas.test"), "The person may block it as any other")
    }

    /// The bytes of an answer: `records` as type and data. The names are pointers to the question's.
    nonisolated private static func answer(_ id: UInt16, _ name: String, _ records: [(UInt16, [UInt8])], code: UInt8 = 0, type: UInt16 = 1) -> [UInt8] {
        var bytes = NameServer.question(name, type: type, id: id) ?? []
        (bytes[2], bytes[3], bytes[6], bytes[7]) = (0x80, code, 0, UInt8(records.count))
        for (kind, data) in records { bytes += [0xC0, 12, UInt8(kind >> 8), UInt8(kind & 0xFF), 0, 1, 0, 0, 0, 0, UInt8(data.count >> 8), UInt8(data.count & 0xFF)] + data }
        return bytes
    }
    private static func localNamesAnswers() {
        let asked = NameServer.question("shop.test", type: 1, id: 0x1234)
        check(asked == [0x12, 0x34, 0, 0, 0, 1, 0, 0, 0, 0, 0, 0, 4] + Array("shop".utf8) + [4] + Array("test".utf8) + [0, 0, 1, 0, 1], "The question asks the server not to ask any other")
        check(NameServer.question(String(repeating: "a", count: 64) + ".test", type: 1, id: 1) == nil && NameServer.question("a..test", type: 1, id: 1) == nil, "What is no name is not asked")
        func read(_ bytes: [UInt8], _ type: UInt16 = 1) -> [String]? { NameServer.read(bytes, id: 7, type: type) }
        check(read(answer(7, "shop.test", [(1, [127, 0, 0, 1])])) == ["127.0.0.1"], "Its address is read")
        check(read(answer(7, "shop.test", [(28, [UInt8](repeating: 0, count: 15) + [1])], type: 28), 28) == ["::1"], "and one of IPv6")
        check(read(answer(7, "shop.test", [(5, [3, 0x77, 0x77, 0x77, 0]), (1, [93, 184, 215, 14])])) == ["93.184.215.14"], "Behind another name it is the address that counts")
        check(read(answer(7, "shop.test", [], code: 5)) == [] && read(answer(7, "shop.test", [], code: 3)) == [], "A name that the server refuses or does not know has none")
        let whole = answer(7, "shop.test", [(1, [127, 0, 0, 1]), (1, [127, 0, 0, 2])])
        check(read(answer(8, "shop.test", [(1, [127, 0, 0, 1])])) == nil && (0 ..< whole.count).allSatisfy { read(Array(whole.prefix($0))) == nil }, "What is cut off, or answers another question, is no answer")
        var turned = whole
        for index in turned.indices { let kept = turned[index]; for value in [UInt8(0), 0xC0, 0xFF] { turned[index] = value; _ = read(turned) }; turned[index] = kept }
        check(true, "and no byte of it makes the app fall")
    }

    /// A name server on this Mac, which answers by `say` and counts who wanted it to ask on.
    private final class NameTeller: Sendable {
        let port: Int
        let wanted = Mutex<[Bool]>([])
        private let fd: Int32
        init(_ say: @escaping @Sendable (_ type: UInt16, _ question: [UInt8]) -> [UInt8]?) throws {
            let fd = socket(AF_INET, SOCK_DGRAM, 0)
            defer { _ = fcntl(fd, F_SETFD, FD_CLOEXEC) }
            var place = sockaddr_in(), size = socklen_t(MemoryLayout<sockaddr_in>.size)
            (place.sin_len, place.sin_family, place.sin_addr.s_addr) = (UInt8(size), sa_family_t(AF_INET), inet_addr("127.0.0.1"))
            guard withUnsafePointer(to: &place, { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { bind(fd, $0, size) } }) == 0,
                  withUnsafeMutablePointer(to: &place, { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { getsockname(fd, $0, &size) } }) == 0 else { throw BenchProxy.Fault("No port for the name server.") }
            (self.fd, port) = (fd, Int(UInt16(bigEndian: place.sin_port)))
            Thread.detachNewThread { [weak self] in
                var bytes = [UInt8](repeating: 0, count: 512), from = sockaddr_storage(), size = socklen_t(MemoryLayout<sockaddr_storage>.size)
                while true {
                    let count = withUnsafeMutablePointer(to: &from) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { recvfrom(fd, &bytes, bytes.count, 0, $0, &size) } }
                    guard count > 12 else { return }
                    let question = Array(bytes[..<count])
                    self?.wanted.withLock { $0.append(question[2] & 1 == 1) }
                    guard let answer = say(UInt16(question[count - 4]) << 8 | UInt16(question[count - 3]), question) else { continue }
                    _ = withUnsafePointer(to: &from) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { sendto(fd, answer, answer.count, 0, $0, size) } }
                }
            }
        }
        func stop() { shutdown(fd, SHUT_RDWR); close(fd) }
    }
    private static func localNamesServer() async throws {
        let teller = try NameTeller { type, question in
            let id = UInt16(question[0]) << 8 | UInt16(question[1])
            return answer(id, "shop.test", type == 1 ? [(1, [127, 0, 0, 1])] : [], type: type)
        }
        defer { teller.stop() }
        let port = teller.port
        let found = await Task.detached { NameServer.ask("shop.test", at: "127.0.0.1", port: port) }.value
        check(found == ["127.0.0.1"] && teller.wanted.withLock { $0 } == [false, false], "The name server on this Mac is asked once for each kind of address, and never to ask on: \(found ?? [])")
        check(NameServer.ask("shop.test", at: "9.9.9.9", port: 53) == nil, "Another one is never asked")
        let silent = try NameTeller { _, _ in nil }
        defer { silent.stop() }
        let quiet = silent.port, began = ContinuousClock.now
        let none = await Task.detached { NameServer.ask("shop.test", at: "127.0.0.1", port: quiet) }.value
        check(none == nil && ContinuousClock.now - began < .seconds(15), "One that says nothing is not waited for long")
    }

    private static func localNamesProxy(_ root: URL) async throws {
        let server = try NetServer(size: 300), reports = NetReports(), log = Mutex((asked: [String](), reached: [String]())), chat = UUID(), program = try tunnelProgram(root), port = server.port
        defer { server.stop() }
        let turns = Mutex(0), rules = Mutex(NetRules())
        LocalNames.standIn(hosts: "127.0.0.1 shop.dev plain\n192.168.1.20 nas.test", resolvers: ["test": "nameserver 127.0.0.1"], answers: { name in
            switch name {
            case "shop.test", "api.shop.test": ["127.0.0.1", "::1"]
            // First here, then out on the internet.
            case "turns.test": turns.withLock { $0 += 1; return $0 } == 1 ? ["127.0.0.1"] : ["93.184.215.14"]
            case "half.test": ["127.0.0.1", "93.184.215.14"]
            case "away.test": ["93.184.215.14"]
            case "six.test": ["2606:4700::6810:1822"]
            case "device.test": ["10.0.0.9"]
            default: []
            }
        })
        var setup = netSetup(reports)
        setup.resolve = { name in log.withLock { $0.asked.append(name) }; return name == "x.localtest.me" ? ["127.0.0.1"] : ["93.184.215.14"] }
        setup.connect = { address, asked in log.withLock { $0.reached.append("\(address):\(asked)") }; return Wire.connect("127.0.0.1", port, patience: 5) }
        setup.rules = { _ in rules.withLock { $0 } }
        let network = try ChatNetwork(setup)
        defer { network.end() }
        func ask(_ words: String) async throws -> (said: String, reached: [String], asked: [String], flow: NetFlow?) {
            log.withLock { $0 = ([], []) }
            turns.withLock { $0 = 0 }
            let last = reports.latest.last?.id ?? 0
            let (_, said) = try await netChat(words, environment: network.harnessEnvironment()) { network.begin(chat: chat, leader: $0) }
            let (asked, reached) = log.withLock { $0 }
            return (said.trimmingCharacters(in: .whitespacesAndNewlines), reached, asked, await reports.ended { $0.id > last })
        }
        func tunnel(_ target: String) -> String { "/usr/bin/perl \(program) '\(target)' \(hex(Array("GET / HTTP/1.0\r\n\r\n".utf8)))" }
        func plain(_ url: String, _ more: String = "") -> String { "/usr/bin/curl -s -m 20 -o /dev/null -w '%{http_code}' \(more) '\(url)'" }

        reports.blocked.withLock { $0 = [chat] }
        for (target, reached) in [("shop.test:443", "127.0.0.1:443"), ("SHOP.Test.:8443", "127.0.0.1:8443"), ("shop.dev:3306", "127.0.0.1:3306"), ("plain:80", "127.0.0.1:80"), ("turns.test:443", "127.0.0.1:443")] {
            let one = try await ask(tunnel(target))
            check(one.said == "200/200" && one.reached == [reached] && one.asked.isEmpty && one.flow?.online == false, "With Block Internet a name of this Mac is this Mac, on any port, and is looked up nowhere else: \(target) (\(one.said), \(one.reached), \(one.asked))")
        }
        let page = try await ask(plain("http://shop.test/")), port8 = try await ask(plain("http://shop.test:8000/x"))
        check(page.said == "200" && page.reached == ["127.0.0.1:80"] && port8.reached == ["127.0.0.1:8000"], "Without a tunnel too: \(page.said), \(page.reached), \(port8.reached)")
        for target in ["away.test:443", "six.test:443", "half.test:443", "x.localtest.me:443", "shop.test.example:443", "test:443"] {
            let one = try await ask(tunnel(target))
            check(one.said == "none/403" && one.reached.isEmpty && one.asked.isEmpty, "A name that leads elsewhere, by any of its addresses, opens nothing, and one that only a look-up would show here isn't looked up: \(target) (\(one.said), \(one.reached), \(one.asked))")
        }
        let ssh = try await ask(tunnel("shop.test:22"))
        check(ssh.said == "none/403" && ssh.reached.isEmpty && ssh.flow?.service == .ssh, "A port of this Mac that is shut stays so by these names: \(ssh.said)")
        let missing = try await ask(plain("http://nobody.test/"))
        check(missing.said == "502" && missing.reached.isEmpty, "One that the name server doesn't know says so: \(missing.said)")
        for target in ["device.test:80", "nas.test:80"] {
            let shut = try await ask(tunnel(target))
            rules.withLock { $0 = NetRules(lan: true) }
            let open = try await ask(tunnel(target))
            rules.withLock { $0 = NetRules() }
            check(shut.said == "none/403" && shut.flow?.stopped == .lan && shut.reached.isEmpty && open.said == "200/200" && open.reached.count == 1, "One that leads to a device goes by Local Network: \(target) (\(shut.said), \(open.said), \(open.reached))")
        }
        rules.withLock { $0 = NetRules(sites: ["shop.test"]) }
        let mine = try await ask(tunnel("api.shop.test:443"))
        rules.withLock { $0 = NetRules() }
        let again = try await ask(tunnel("api.shop.test:443"))
        check(mine.said == "none/403" && mine.reached.isEmpty && again.said != "none/403", "What the person blocked is blocked, wherever it leads, and unblocked it is reached at once: \(mine.said), \(again.said)")

        // The rest of the internet open, a site blocked or the local network off.
        reports.blocked.withLock { $0 = [] }
        for made in [NetRules(sites: ["video.example"]), NetRules(lan: false)] {
            rules.withLock { $0 = made }
            let one = try await ask(tunnel("shop.test:443")), other = try await ask(tunnel("x.localtest.me:443"))
            check(one.said == "200/200" && one.reached == ["127.0.0.1:443"] && one.asked.isEmpty && (made.sites.isEmpty == false || other.said == "200/200" && other.reached == ["127.0.0.1:443"]),
                  "So it is while the rest is open, and there a look-up may say it too: \(one.said), \(other.said) \(other.reached)")
        }
    }

    private static func localNamesPage() async {
        LocalNames.standIn(hosts: "192.168.1.20 nas.test", resolvers: ["test": "nameserver 127.0.0.1"])
        func flow(_ host: String, _ address: String) -> NetFlow {
            NetFlow(id: 1, chat: UUID(), started: .now, host: host, address: address, port: 443, seenBy: .proxy, chain: ["curl"], cause: .command("curl"), outcome: .open)
        }
        let shop = flow("shop.test", "127.0.0.1:443"), nas = flow("nas.test", "192.168.1.20:443"), far = flow("shop.example", "93.184.215.14:443")
        check(!shop.online && nas.online && nas.near && far.online && !far.near, "The page has it under this Mac, and a device's name under the network")
        check(SiteStand(OwnSite(name: "shop.test", on: true), always: false, keeping: .kept).here && !SiteStand(OwnSite(name: "shop.test"), always: false, keeping: .kept).here, "One the person blocked stays theirs")
        // A name server on this Mac that hands questions on: a name of its domain is this Mac's only where it leads here.
        LocalNames.standIn(resolvers: ["corp": "nameserver 127.0.0.1"]) { $0 == "here.corp" ? ["127.0.0.1"] : $0 == "away.corp" ? ["93.184.215.14"] : [] }
        check(flow("away.corp", "93.184.215.14:443").online && flow("away.corp", "away.corp:443").online && !flow("here.corp", "127.0.0.1:443").online && flow("away.corp", "127.0.0.1:8888").online,
              "A connection is on this Mac where it was made to this Mac, and one through a proxy of the person's own isn't taken for that")
        let hub = NetworkHub(), chat = UUID()
        if let page = URL(string: "https://away.corp/") { hub.visited(chat, BrowserVisit(url: page)) }
        let answer = NetworkAnswer(hub.summary(chat), blocked: false)
        check(answer.title == "1 site was reached", "Nor does a page there pass for one of this Mac's: \(answer.title)")
        let mine = SiteStand(OwnSite(name: "here.corp", on: true), always: false, keeping: .kept), other = SiteStand(OwnSite(name: "away.corp", on: true), always: false, keeping: .kept)
        for name in [mine.name, other.name] { await LocalNames.look(name) }
        check(mine.here && !other.here && NetworkWords.site(other, blocked: true, harness: "Codex") == "Blocked, as everything else is" && NetworkWords.site(mine, blocked: true, harness: "Codex") == "On this Mac, not blocked",
              "Your Sites says which leads here: \(NetworkWords.site(other, blocked: true, harness: "Codex")), \(NetworkWords.site(mine, blocked: true, harness: "Codex"))")
    }
}
