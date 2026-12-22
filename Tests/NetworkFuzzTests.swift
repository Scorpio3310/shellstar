import Foundation
import Synchronization

// Bytes that any program of a chat can send the app: to the chat's proxy, in a tunnel, as a name server's answer, and over the sockets of the
// hooks and of the browser's helper. A trap in what reads them would end the app with every chat in it, and this program with it.
extension Tests {
    /// The same numbers in every run.
    struct FuzzNumbers {
        var state: UInt64
        mutating func next() -> UInt64 {
            state &+= 0x9E37_79B9_7F4A_7C15
            var mixed = state
            mixed = (mixed ^ (mixed >> 30)) &* 0xBF58_476D_1CE4_E5B9
            mixed = (mixed ^ (mixed >> 27)) &* 0x94D0_49BB_1331_11EB
            return mixed ^ (mixed >> 31)
        }
        mutating func below(_ count: Int) -> Int { count > 0 ? Int(next() % UInt64(count)) : 0 }
        mutating func one<T>(of list: [T]) -> T { list[below(list.count)] }
    }
    private static let fuzzWords = ["", ":", "::", ": ", " :", "\r\n", "\n", "\r", "\t", " ", "-1", "-5", "0", "-0", "65536", "9223372036854775807", "9223372036854775808", "-9223372036854775808", "99999999999999999999", "0x10", "1e400", "-1e400", "1e18", "NaN",
                                    "Content-Length: -5", "content-length:", "Host", "Host:", "Host: a", "host:b", "Transfer-Encoding: chunked", "Connection: host", "CONNECT", "POST", "GET", "/upstream", "http://", "http:///", "http://[", "http://]", "http://[]:", "http://a:b@c/", "[", "]", "[::1]", "[::1]:", "a:",
                                    ":443", "a:443", "%", "é", "\u{0}", "\u{200B}", "HTTP/1.1", "HTTP/", "HTTP/1.", "?", "#", "\u{1F469}\u{200D}\u{1F4BB}", "\"", "{", "}", "[]", "{}", "null", "true", "\\ud800"]
    private static let fuzzShapes = ["GET http://shop.test/a HTTP/1.1\r\nHost: shop.test\r\nConnection: keep-alive, x\r\n\r\n", "CONNECT example.org:443 HTTP/1.1\r\nHost: example.org:443\r\n\r\n", "POST /upstream HTTP/1.1\r\nContent-Length: 12\r\n\r\nhttp://a:1\n\n",
                                     "GET / HTTP/1.1\r\nHost: example.org\r\nAccept: */*\r\n\r\n", "\r\n\r\nPRI * HTTP/2.0\r\n\r\nSM\r\n\r\n", "5\r\nhello\r\n0\r\n\r\n",
                                     #"{"version":1,"harness":"claude","event":"PreToolUse","tool":{"phase":"pre","name":"Bash","id":"x","command":"npm i","host":"a.example"},"context":{"used":12,"window":200000}}"#,
                                     #"{"version":1,"id":7,"command":"click","arguments":{"x":1.5,"y":2,"timeout":3,"amount":4,"tab":"t1","text":"a","width":300,"height":200},"client":"c"}"#]
    private static func fuzzed(_ numbers: inout FuzzNumbers) -> [UInt8] {
        var bytes: [UInt8]
        switch numbers.below(10) {
        case 0: bytes = hello([numbers.one(of: ["example.org", "a", "", "b.example"])], record: numbers.one(of: [1, 7, 40, 16_000]), lists: numbers.below(2) == 0, hidden: numbers.below(2) == 0)
        case 1: bytes = (0 ..< numbers.below(200)).map { _ in UInt8(truncatingIfNeeded: numbers.next()) }
        case 2: bytes = (0 ..< 1 + numbers.below(12)).flatMap { _ in Array(numbers.one(of: fuzzWords).utf8) }
        case 3:
            bytes = NameServer.question("shop.test", type: 1, id: 7) ?? []
            (bytes[2], bytes[7]) = (0x80, UInt8(numbers.below(4)))
            for _ in 0 ..< numbers.below(4) { bytes += [0xC0, 12, 0, 1, 0, 1, 0, 0, 0, 0, 0, 4, 127, 0, 0, 1] }
        default: bytes = Array(numbers.one(of: fuzzShapes).utf8)
        }
        for _ in 0 ..< numbers.below(6) {
            let at = numbers.below(bytes.count + 1)
            switch numbers.below(6) {
            case 0: if at < bytes.count { bytes[at] = UInt8(truncatingIfNeeded: numbers.next()) }
            case 1: bytes.insert(contentsOf: Array(numbers.one(of: fuzzWords).utf8), at: at)
            case 2: bytes.removeSubrange(at ..< min(bytes.count, at + numbers.below(12)))
            case 3: bytes = Array(bytes.prefix(at))
            case 4: let end = min(bytes.count, at + numbers.below(40)); bytes.insert(contentsOf: Array(bytes[at ..< end]), at: numbers.below(bytes.count + 1))
            default: if at < bytes.count { bytes[at] = numbers.one(of: [0, 0x3A, 0x20, 0x0A, 0x0D, 0xFF, 0xC0, 0x2D]) }
            }
        }
        return bytes
    }

    static func networkFuzz(_ root: URL) async throws {
        // The two that ended the app, and what is like them.
        check(NetHello.read(Array("GET / HTTP/1.1\r\n:x\r\n\r\n".utf8)) == .broken && NetHello.read(Array("GET / HTTP/1.1\r\n: \r\n\r\n".utf8)) == .broken, "A field without a name is none")
        func length(_ text: String) -> Int? { BenchProxy.Head.parse(Array("POST /upstream HTTP/1.1\r\nContent-Length: \(text)".utf8)[...]).map(ChatNetwork.Core.length) }
        check(length("-5") == 0 && length("-9223372036854775808") == 0 && length("9223372036854775807") == 16 << 10 && length("99999999999999999999") == 0 && length("12") == 12, "A length below nothing is nothing, and none is taken above what is read")
        check(HookPrint.key(String(repeating: "é", count: 32)) == nil && HookPrint.key("a" + String(repeating: "é", count: 31) + "b") == nil, "A key of other letters is none")

        var numbers = FuzzNumbers(state: 0x5E11_57A2), read = 0
        for _ in 0 ..< 50_000 {
            let bytes = fuzzed(&numbers)
            _ = NetHello.read(bytes)
            if let cut = Wire.blank(in: bytes), let head = BenchProxy.Head.parse(bytes[..<cut]), head.words.count == 3 {
                read += 1
                _ = Array(bytes[(cut + 4)...]).prefix(ChatNetwork.Core.length(head))
                if let target = ChatNetwork.Core.target(head) {
                    _ = ChatNetwork.Core.forwarded(head, target: target, upstream: false)
                    let host = NetSite.host(target.host)
                    _ = (NetSite.device(host), NetAllowance(host: target.host, commands: true)?.site, LocalNames.here(target.host), ChatNetwork.mine(target.host), NetworkHistory.hostOnly(target.host))
                }
            }
            for type in [UInt16(1), 28] { _ = NameServer.read(bytes, id: 7, type: type) }
            _ = HookControl.parse(bytes)
            _ = BrowserControl.parse(Data(bytes))
            let text = String(decoding: bytes, as: UTF8.self)
            _ = (NetSite.typed(text), NetSite.listed(text), HookPrint.key(text), NameServer.question(text, type: 1, id: 1))
        }
        check(read > 5_000, "50,000 requests, hellos, answers and messages of every shape are read or refused, and none ends the app: \(read) had a whole head")

        // And over the wire, as a program of the chat sends them.
        let server = try NetServer(size: 300), reports = NetReports(), chat = UUID()
        defer { server.stop() }
        var setup = netSetup(reports)
        let port = server.port
        setup.connect = { _, _ in Wire.connect("127.0.0.1", port, patience: 5) }
        setup.resolve = { _ in ["93.184.215.14"] }
        setup.allowed = { _, _ in true }
        reports.blocked.withLock { $0 = [chat] }
        let network = try ChatNetwork(setup), file = root.appendingPathComponent("fuzz.txt"), program = root.appendingPathComponent("fuzz.pl")
        defer { network.end() }
        // Half of them in a tunnel to a site that is let through, after its answer.
        let sent = (0 ..< 1_200).map { index in (index % 2 == 0 ? "0 " : "1 ") + hex(fuzzed(&numbers)) } + ["1 " + hex(Array("GET / HTTP/1.1\r\n:x\r\n\r\n".utf8)), "0 " + hex(Array("POST /upstream HTTP/1.1\r\nContent-Length: -5\r\n\r\n".utf8))]
        try sent.joined(separator: "\n").write(to: file, atomically: true, encoding: .utf8)
        try #"""
            use IO::Socket::INET; my ($port) = $ENV{HTTPS_PROXY} =~ /:(\d+)$/; my $done = 0; $SIG{PIPE} = 'IGNORE';
            open my $in, '<', $ARGV[0]; while (<$in>) { chomp; my ($tunnel, $bytes) = split / /; $bytes //= '';
                my $s = IO::Socket::INET->new(PeerAddr => '127.0.0.1', PeerPort => $port) or next; $s->autoflush(1); my $b;
                if ($tunnel) { print $s "CONNECT example.org:443 HTTP/1.1\r\n\r\n"; my $h = ''; while (sysread($s, $b, 1)) { $h .= $b; last if $h =~ /\r\n\r\n$/ } }
                syswrite $s, pack('H*', $bytes); shutdown($s, 1); my $w = ''; vec($w, fileno($s), 1) = 1; sysread $s, $b, 4096 if select($w, undef, undef, 0.05); close $s; $done++ }
            print "sent $done";
            """#.write(to: program, atomically: true, encoding: .utf8)
        let (_, said) = try await netChat("/usr/bin/perl \(program.path) \(file.path); /usr/bin/curl -s -m 20 -o /dev/null -w ' %{http_code}' --noproxy '' http://127.0.0.1:3000/", environment: network.harnessEnvironment()) { network.begin(chat: chat, leader: $0) }
        check(said.hasPrefix("sent \(sent.count)") && said.hasSuffix(" 200"), "Sent to the chat's proxy one after another, it still answers: \(said)")
    }
}
