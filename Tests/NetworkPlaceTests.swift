import Foundation
import Synchronization

// Where things are: what counts as this Mac, a chat's model on another computer, and the person's own proxy; and what the
// history, the proxy and the socket observer make of a chat that starts again, a busy connection and visits to a chat's
// own server. The addresses are this Mac's, or set aside for examples, which no one answers.
extension Tests {
    static func networkPlaces(_ temp: URL) async throws {
        networkHere()
        networkModelElsewhere()
        networkModelMoved()
        try await networkNamedModel()
        try await networkUpstreamAsked()
        networkRuns(temp)
        try await networkBothWays()
        try await networkVisits()
        try await networkMoments()
        try await networkCloudModel(temp)
        try await networkBlockedModel(temp)
    }

    // MARK: This Mac

    private static func networkHere() {
        for host in ["localhost", "localhost:3000", "app.localhost:3000", "127.0.0.1", "127.0.0.1:8000", "127.8.9.1:80", "::1", "[::1]:8000", "0.0.0.0:3000", "LOCALHOST"] {
            check(NetFlow.local(host), "\(host) is this Mac")
        }
        // A name that starts with "127." was taken for this Mac, by the count and by Block Internet's proxy on the engine's port.
        for host in ["127.evil.example:443", "127.0.0.1.example.com", "localhost.example.com", "example.com", "203.0.113.7:443", "192.0.2.1", ""] {
            check(!NetFlow.local(host), "\(host) is not this Mac")
        }
        for address in NetSockets.ownAddresses() where !address.contains(":") {
            check(NetFlow.local(address + ":5173") && ChatNetwork.here(address), "An address of this Mac's own is this Mac")
        }
        check(NetSockets.ownAddresses().contains("127.0.0.1"), "This Mac's addresses are read")
        let engine = NetEngine(host: "127.0.0.1", port: 8000, name: "oMLX")
        check(engine.serves("localhost", 8000) && engine.serves("::1", 8000) && !engine.serves("127.evil.example", 8000) && !engine.serves("localhost", 8001),
              "The model's server is known by this Mac's names on its port, and by no name that only looks like one")
    }

    // MARK: A model on another computer

    /// A chat that went to an engine on another computer and back, and on to a third: the engine it is on now says where its model
    /// is, and only what went there counts for it.
    private static func networkModelMoved() {
        let chat = UUID(), hub = NetworkHub()
        var now: NetworkHub.ModelNow? = .elsewhere("192.168.1.20")
        hub.modelNow = { _ in now }
        func sent(_ id: Int64, _ host: String, _ bytes: Int64) {
            hub.record(NetFlow(id: id, chat: chat, started: Date(), host: host, address: host + ":8000", port: 8000, seenBy: .socket, chain: ["claude"], cause: .model, sent: bytes, received: 10,
                               outcome: .closed))
        }
        sent(1, "192.168.1.20", 879_000)
        let there = hub.summary(chat)
        check(there.modelHost == "192.168.1.20" && NetworkAnswer(there, blocked: false).line.hasSuffix("goes there: 879 KB so far."), "On that engine the page says what went there: \(NetworkAnswer(there, blocked: false).line)")
        now = .here
        sent(2, "127.0.0.1", 400_000)
        let back = hub.summary(chat), free = NetworkAnswer(back, blocked: false), shut = NetworkAnswer(back, blocked: true)
        check(back.modelHost == nil && back.modelLeft && !free.looks && shut.title == "Nothing leaves this Mac" && NetworkStatus(summary: back, blocked: true, watched: true).mode == .offline,
              "Back on this Mac, the prompts no longer leave it, and Block Internet holds: \(free.title), \(shut.title)")
        check(back.modelSent == 1_279_000 && back.hosts == 1 && back.sent == 879_000 && NetPlace.list(hub.flows[chat] ?? [], harness: "Claude Code").contains { $0.name == "192.168.1.20" },
              "What went there before stays in the list under its host")
        now = .elsewhere("gpu.example.net")
        let next = NetworkAnswer(hub.summary(chat), blocked: false, place: "gpu.example.net")
        check(next.title == "Your prompts leave this Mac" && next.line == "The model runs at gpu.example.net. What the chat reads and writes goes there.", "On a third, nothing went there yet: \(next.line)")
        sent(3, "gpu.example.net", 5_000)
        check(hub.summary(chat).modelHostSent == 5_000 && hub.summary(chat).modelHost == "gpu.example.net", "and then only what did: \(hub.summary(chat).modelHostSent)")
        // Of a chat that has closed nobody knows the engine: its connections say it.
        now = nil
        check(hub.summary(chat).modelHost == "gpu.example.net", "Where nobody knows its engine, its newest connection says it")
    }

    private static func networkModelElsewhere() {
        let engine = NetEngine(host: "gpu.example.net", port: 8000, name: "Custom Endpoint"), chat = UUID(), hub = NetworkHub()
        func flow(_ id: Int64, _ host: String, sent: Int64, cause: NetCause? = nil) -> NetFlow {
            NetFlow(id: id, chat: chat, started: Date(), host: host, address: "203.0.113.5:8000", port: 8000, seenBy: .socket, chain: ["claude"],
                    cause: cause ?? NetCauses.cause(tool: "claude", host: host, port: 8000, origin: nil, engine: engine), sent: sent, received: 40_000,
                    outcome: .closed)
        }
        let model = flow(1, "gpu.example.net", sent: 90_000)
        hub.record(model)
        var summary = hub.summary(chat), status = NetworkStatus(summary: summary, blocked: false, watched: true)
        check(model.cause == .model && model.online && model.modelElsewhere && model.why == "Model · elsewhere"
              && summary.hosts == 1 && summary.sent == 90_000 && summary.modelSent == 90_000 && summary.modelHost == "gpu.example.net",
              "A model on another computer is the chat's model, and it is online: \(summary)")
        check(status.mode == .online && status.words == "Online · remote model" && status.count == 1
              && status.help == "This chat's model is at gpu.example.net, not on this Mac. Nothing else has gone online. ↑ 90 KB ↓ 40 KB so far.",
              "The button and the header say so, not Local only: \(status.words). \(status.help)")
        let answer = NetworkAnswer(summary, blocked: false), row = NetPlace.list([model], harness: "Claude Code").first
        check(answer.title == "Your prompts leave this Mac" && answer.line == "The model runs at gpu.example.net. What the chat reads and writes goes there: 90 KB so far." && answer.looks,
              "The page says it first, in the colour that asks for a look: \(answer)")
        check(row?.model == true && row?.part == .out && row?.name == "gpu.example.net" && row?.why == "Your prompts and the replies", "and lists what goes there: \(String(describing: row))")
        hub.record(flow(2, "registry.npmjs.org", sent: 10, cause: .command("npm install")))
        summary = hub.summary(chat)
        status = NetworkStatus(summary: summary, blocked: false, watched: true)
        check(status.words == "Online · 2 hosts" && status.help.hasPrefix("Online · 2 hosts, with this chat's model at gpu.example.net, not on this Mac."),
              "With another host, both are counted: \(status.help)")
        let near = NetFlow(id: 3, chat: UUID(), started: Date(), host: nil, address: "127.0.0.1:8000", port: 8000, seenBy: .socket, cause: .model, sent: 5)
        hub.record(near)
        check(!near.online && near.why == "Model" && NetworkStatus(summary: hub.summary(near.chat), blocked: false, watched: true).words == "Local only",
              "A model on this Mac is still Local only")

        // The history: what went to a model elsewhere left the Mac, and only the rest never did.
        let day = Calendar.current.startOfDay(for: Date())
        func entry(_ host: String, _ cause: NetCause, _ sent: Int64) -> NetworkHistoryEntry {
            NetworkHistoryEntry(day: day, chat: chat, harness: "claude", project: "/p", host: host, cause: cause, flows: 1, sent: sent, received: 0)
        }
        let sums = NetworkHistorySums([entry("127.0.0.1", .model, 700), entry("gpu.example.net", .model, 90_000), entry("github.com", .command("git clone"), 5)])
        check(sums.modelSent == 700 && sums.hosts == 2 && sums.sent == 90_005 && sums.top.first?.name == "gpu.example.net" && sums.top.first?.why == "Model · elsewhere"
              && sums.bars.last == NetworkHistorySums.Bar(kind: .model, sent: 90_000, received: 0, words: ["gpu.example.net"])
              && NetworkHistorySums.title(.model) == "Model · elsewhere",
              "The history counts it online, with a bar and a host of its own, and leaves it out of what never left the Mac: \(sums.bars)")
        check(!NetworkHistorySums([entry("127.0.0.1", .model, 700)]).bars.contains { $0.kind == .model }, "Without one, the bars are as they were")
    }

    /// A model that is reached by a name: its connections go around the proxy, and are seen by their address.
    private static func networkNamedModel() async throws {
        let reports = NetReports()
        var setup = netSetup(reports, engine: NetEngine(host: "gpu.shellstar.invalid", port: 8000, name: "Custom Endpoint"))
        setup.resolve = { $0 == "gpu.shellstar.invalid" ? ["203.0.113.9", "203.0.113.10"] : [] }
        let network = try ChatNetwork(setup)
        defer { network.end() }
        check(await until { network.name(for: "203.0.113.10") == "gpu.shellstar.invalid" }, "The model's name is looked up as the chat starts, so that its addresses are known")
    }

    // MARK: The person's own proxy

    private static func networkUpstreamAsked() async throws {
        check(NetUpstream.theirs("http://proxy.corp:3128", bypass: "intranet, .corp") == .chain(NetUpstream(host: "proxy.corp", port: 3128, bypass: ["intranet", ".corp"]))
              && NetUpstream.theirs("socks5h://127.0.0.1:1080", bypass: "") == .leave("a SOCKS proxy")
              && NetUpstream.theirs("http://@proxy.corp:3128", bypass: "") == .leave("a proxy with a password")
              && NetUpstream.theirs("http://me:secret@proxy.corp:3128", bypass: "") == .leave("a proxy with a password")
              && NetUpstream.theirs("https://proxy.corp:3128", bypass: "") == .leave("a proxy over HTTPS")
              && NetUpstream.theirs(" ", bypass: "") == nil,
              "What the chat's proxy can do with one that the person's shell files name")
        /// As the launcher asks, then the harness's own connection.
        func ask(_ theirs: String, _ network: ChatNetwork, _ chat: UUID, then url: String? = nil) async throws -> String {
            let curl = "/usr/bin/curl -s --max-time 5 --noproxy '*' --data-binary @- \(network.address)\(ChatNetwork.upstreamPath)"
            let after = url.map { "; /usr/bin/curl -s -o /dev/null -w '%{http_code}' \($0)" } ?? ""
            return try await netChat("printf '%s\\n%s\\n' '\(theirs)' 'direct.example' | \(curl)" + after, environment: network.harnessEnvironment(),
                                     started: { network.begin(chat: chat, leader: $0) }).1
        }
        // A plain HTTP proxy: the chat's own takes the connections, and hands them on to it.
        let corporate = try NetServer(size: 77)
        defer { corporate.stop() }
        let reports = NetReports(), chat = UUID(), apart = Mutex<[String]>([])
        var setup = netSetup(reports)
        setup.apart = { _, what in apart.withLock { $0.append(what) } }
        let chained = try ChatNetwork(setup)
        defer { chained.end() }
        let first = try await ask("http://127.0.0.1:\(corporate.port)", chained, chat, then: "http://far.shellstar.invalid/")
        let flow = await reports.ended { $0.host == "far.shellstar.invalid" }
        check(first == "use\n200" && corporate.requests == 1 && flow?.address == "127.0.0.1:\(corporate.port)" && flow?.received ?? 0 > 77,
              "The proxy of the person's shell files is used by the chat's own, which still sees where the chat goes: \(first) \(String(describing: flow))")
        // It is said once, before the harness runs: no program of the chat sends the others elsewhere later.
        let later = try await ask("socks5://127.0.0.1:9", chained, chat, then: "http://far.shellstar.invalid/")
        check(later == "use\n200" && corporate.requests == 2 && apart.withLock { $0.isEmpty }, "Once a program has connected, it no longer changes: \(later)")
        // One it can't hand on to stays, and the chat is not watched.
        let kept = try ChatNetwork(setup)
        defer { kept.end() }
        let second = try await ask("socks5://127.0.0.1:9", kept, chat)
        check(second == "leave\n" && apart.withLock { $0 } == ["a SOCKS proxy"], "A SOCKS proxy stays the chat's: \(second)")
        // With Block Internet it does not: that proxy would let everything out.
        reports.blocked.withLock { _ = $0.insert(chat) }
        let fenced = try ChatNetwork(setup)
        defer { fenced.end() }
        let third = try await ask("socks5://127.0.0.1:9", fenced, chat, then: "http://far.shellstar.invalid/")
        check(third == "use\n403" && apart.withLock { $0.count } == 1 && corporate.requests == 2, "A chat with Block Internet uses its own whatever the shell says: \(third)")
        // Another program can't say it.
        let (_, stranger) = try await netRun("/usr/bin/curl", ["-s", "-o", "/dev/null", "-w", "%{http_code}", "--data-binary", "socks5://127.0.0.1:9",
                                                               kept.address + ChatNetwork.upstreamPath])
        check(stranger == "403", "Only the chat's own programs are answered (\(stranger))")
        // On a busy Mac a program may ask a while after it has connected. It is told no all the same.
        guard let slow = Wire.connect("127.0.0.1", kept.port, patience: 5) else { return check(false, "The proxy takes a connection") }
        try await Task.sleep(for: .milliseconds(900))
        // Not before it has asked: curl takes an answer that is over before it has seen that it is connected for no connection.
        check(!Wire.wait(slow, Int16(POLLIN), 0), "Nobody is answered who has not asked yet")
        let asked = Wire.send(slow, Array("POST /x HTTP/1.1\r\nHost: x\r\nContent-Length: 4\r\n\r\n".utf8), within: 2)
        try await Task.sleep(for: .milliseconds(50))
        let whole = Wire.send(slow, Array("body".utf8), within: 2), answer = Wire.receive(slow, patience: 5).map { String(decoding: $0.prefix(12), as: UTF8.self) }
        Darwin.close(slow)
        check(asked && whole && answer == "HTTP/1.1 403", "One that asks late is told so too: \(asked), \(whole), \(answer ?? "nothing")")

        let hub = NetworkHub()
        hub.apart(chat, "a SOCKS proxy")
        let status = NetworkStatus(hub, chat: chat)
        check(status.words == "Not watched"
              && status.help == "Shellstar does not see this chat's connections: your shell sends them through a SOCKS proxy, which stays in place.",
              "The Network tab says why the chat is not watched: \(status.help)")
        hub.unwatched.remove(chat)
        hub.unwatched.insert(chat)
        check(NetworkStatus(hub, chat: chat).help == "Shellstar does not see this chat's connections. Settings turns watching on.", "A chat that starts again starts without the reason")
    }

    // MARK: A chat that starts again

    private static func networkRuns(_ temp: URL) {
        let now = Date(), old = now.addingTimeInterval(-40 * 86_400), id = UUID()
        func chat(_ run: UUID) -> NetworkHistory.Chat {
            NetworkHistory.Chat(id: id, project: "/p/one", harness: "claude", model: "m", engine: "oMLX", started: old, blocked: false, run: run)
        }
        func flow(_ n: Int64, _ run: UUID, sent: Int64 = 100, ended: Bool = true) -> NetFlow {
            NetFlow(id: n, chat: id, run: run, started: old, ended: ended ? old : nil, host: "github.com", address: "203.0.113.7:443", port: 443, seenBy: .proxy,
                    chain: ["claude"], cause: .unknown, sent: sent, received: 0, outcome: ended ? .closed : .open)
        }
        /// The connections and bytes of the last twelve months, whose older days are kept as sums.
        func year(_ history: NetworkHistory) -> [Int64] {
            history.settle()
            let lines = history.lines(NetworkHistoryQuery(since: now.addingTimeInterval(-365 * 86_400)), now: now)
            return [Int64(lines.reduce(0) { $0 + $1.flows }), lines.reduce(0) { $0 + $1.sent }]
        }
        guard let history = NetworkHistory(file: temp.appendingPathComponent("runs/network.sqlite")) else { fatalError("FAILED: no history") }
        let runs = [UUID(), UUID(), UUID()]
        for (index, run) in runs.enumerated() {
            history.began(chat(run))
            history.keep(flow(Int64(index + 1), run))
            history.ended(run, at: old)
        }
        check(year(history) == [3, 300], "A chat that ran three times in its row is added up once each: \(year(history))")
        check(history.flows(chat: id).flows.count == 3 && history.totals(chat: id).first?.sent == 300 && history.chats(from: old - 1, to: now).map(\.id) == [id, id, id],
              "The chat's own list has the connections of every run")
        // A run's last news and its end come a moment after the next run has begun.
        guard let late = NetworkHistory(file: temp.appendingPathComponent("late/network.sqlite")) else { fatalError("FAILED: no history") }
        late.began(chat(runs[0]))
        late.keep(flow(1, runs[0], ended: false))
        late.began(chat(runs[1]))
        late.keep(flow(1, runs[0], sent: 150))
        late.ended(runs[0], at: old)
        late.keep(flow(2, runs[1]))
        late.tidy(running: [runs[1]], now: old)
        check(late.chats(from: old - 1, to: now).filter { $0.ended == nil }.map(\.run) == [runs[1]], "The end of the first run is not the second's")
        late.ended(runs[1], at: old)
        check(year(late) == [2, 250], "Both are added up, each with its own: \(year(late))")
        // One that goes on being kept, as when Keep Network History is switched off and on, stays as it was.
        late.began(chat(runs[2]))
        late.keep(flow(3, runs[2]))
        late.began(chat(runs[2]))
        late.keep(flow(4, runs[2]))
        late.ended(runs[2], at: old)
        check(year(late) == [4, 450], "A run the history hears of twice is one: \(year(late))")
        // A history from before runs were told apart.
        let past = temp.appendingPathComponent("past/network.sqlite")
        do {
            guard let made = NetworkHistory(file: past) else { fatalError("FAILED: no history") }
            made.began(NetworkHistory.Chat(id: id, project: "/p/one", harness: "claude", model: "m", engine: "oMLX", started: old, blocked: false))
            made.keep(flow(1, id))
            made.settle()
        }
        _ = try? Process.run(URL(fileURLWithPath: "/usr/bin/sqlite3"), arguments: [past.path, "ALTER TABLE chats DROP COLUMN chat"]).waitUntilExit()
        guard let again = NetworkHistory(file: past) else { fatalError("FAILED: an earlier version's history does not open") }
        again.began(chat(runs[0]))
        again.keep(flow(2, runs[0]))
        again.settle()
        check(again.flows(chat: id).flows.count == 2, "An earlier version's history opens, and its chat goes on with the new run: \(again.flows(chat: id).flows.count)")
    }

    // MARK: Both ways at once

    /// A server that sends all it has before it reads, and a client that does the same: each waits for the other, unless
    /// what is between them reads both.
    private static func networkBothWays() async throws {
        let size = 16 << 20, listener = try BenchProxy.listen()
        Thread.detachNewThread {
            guard Wire.wait(listener.fd, Int16(POLLIN), 20) else { return }
            let client = accept(listener.fd, nil, nil)
            Wire.prepare(client)
            var chunk = [UInt8](repeating: 120, count: 65_536), sent = 0, got = 0
            while sent < size { let count = write(client, chunk, chunk.count); if count <= 0 { break }; sent += count }
            while got < size { let count = read(client, &chunk, chunk.count); if count <= 0 { break }; got += count }
            _ = write(client, "done", 4)
            close(client)
            close(listener.fd)
        }
        let client = #"""
        use IO::Socket::INET; my ($proxy, $port, $n) = @ARGV; $proxy =~ /:(\d+)$/;
        my $s = IO::Socket::INET->new(PeerAddr => "127.0.0.1", PeerPort => $1, Proto => "tcp") or die; my ($h, $g) = ("", 0);
        syswrite($s, "CONNECT site.shellstar.invalid:$port HTTP/1.1\r\nHost: x\r\n\r\n");
        while ($h !~ /\r\n\r\n/) { sysread($s, my $c, 1) or die; $h .= $c }
        if (!fork) { my ($c, $k) = ("x" x 65536, 0); while ($k < $n) { my $w = syswrite($s, $c) or last; $k += $w } exit 0 }
        select(undef, undef, undef, 0.3); $SIG{ALRM} = sub { print $g; exit 1 }; alarm 10;
        while ($g < $n + 4) { my $r = sysread($s, my $b, 65536) or last; $g += $r } print $g;
        """#
        let file = fm.temporaryDirectory.appendingPathComponent("both-ways-\(UUID().uuidString).pl")
        try client.write(to: file, atomically: true, encoding: .utf8)
        defer { try? fm.removeItem(at: file) }
        let reports = NetReports(), network = try ChatNetwork(netSetup(reports))
        defer { network.end() }
        let (_, got) = try await netChat("/usr/bin/perl '\(file.path)' \(network.address) \(listener.port) \(size)", environment: network.harnessEnvironment(),
                                         started: { network.begin(chat: UUID(), leader: $0) })
        check(got == String(size + 4), "A server that is still being sent to is read meanwhile: \(got) of \(size + 4) bytes came back")
        let flow = await reports.ended { $0.host == netHost }
        check(flow.map { $0.sent == Int64(size) && $0.received == Int64(size + 4) && $0.outcome == .closed } == true,
              "The bytes of both ways are counted: \(String(describing: flow))")
    }

    // MARK: Visits

    /// What opens a page of a chat's own server on this Mac, as the browser beside the chat does, is no connection of the
    /// chat's. One that a program of the chat makes is.
    private static func networkVisits() async throws {
        func look() -> Duration {
            let network = try? ChatNetwork(netSetup(NetReports())), sockets = NetworkSockets(report: { _ in })
            defer { if let network { sockets.forget(network); network.end() } }
            guard let network, let own = ProcessTree.entry(getpid()) else { return .zero }
            network.begin(chat: UUID(), leader: own)
            sockets.watch(network)
            return ContinuousClock().measure { sockets.lookNow() }
        }
        // The chats of the checks before are still in the app's memory of whose a program is, which doesn't run here: then macOS
        // gives no word, and each look reads the environment of all that runs in the background, for each of them.
        let before = look()
        ProcessKin.shared.stop()
        print("  A look at the chats' programs took \(before) with the chats of the checks before, and \(look()) without.")
        for scanOnly in [false, true] {
            let reports = NetReports(), chat = UUID(), network = try ChatNetwork(netSetup(reports)), away = try NetServer(size: 10, delay: 5)
            let sockets = NetworkSockets(scanOnly: scanOnly, report: { reports.add($0) })
            let port = try BenchProxy.listen()
            close(port.fd)
            // Both ends live until they have been told of, however slow the Mac is: the watch hears of a connection about once a
            // second, and of a program that has ended nobody can say any more whose it was or that it was visited.
            let serve = "/usr/bin/perl -MIO::Socket::INET -e '$SIG{ALRM} = sub { exit 0 }; alarm 40; my $l = IO::Socket::INET->new(LocalAddr => \"127.0.0.1\", "
                + "LocalPort => \(port.port), Listen => 9, ReuseAddr => 1) or die; my @kept; while (my $c = $l->accept) { push @kept, $c; last if @kept == 3 } alarm 4; sleep 9' & "
                + "/bin/sleep 1; /usr/bin/curl -s --noproxy '*' -o /dev/null http://127.0.0.1:\(away.port)/; wait"
            async let run = netChat(serve, environment: ["PATH": "/usr/bin:/bin"], started: { network.begin(chat: chat, leader: $0); sockets.watch(network) })
            try await Task.sleep(for: .seconds(1))
            for _ in 0 ..< 3 { _ = try await netRun("/bin/sh", ["-c", "sleep 1.2 | /usr/bin/nc 127.0.0.1 \(port.port) > /dev/null"]) }
            _ = try await run
            sockets.settle()
            let flows = reports.latest
            check(flows.count == 1 && flows.first?.port == away.port && flows.first?.run == network.run,
                  "Visits to a server of the chat's are not its connections, and its own are (\(scanOnly ? "sockets" : "NetworkStatistics")): \(flows.map(\.address))")
            sockets.forget(network)
            network.end()
            away.stop()
        }
    }

    /// Programs that live for a moment, around the proxy. macOS tells of each connection, but of many when the program is over, and
    /// the shell that ran it too: at a load of 100 of every third.
    private static func networkMoments() async throws {
        ProcessKin.shared.start()
        defer { ProcessKin.shared.stop() }
        let reports = NetReports(), chat = UUID(), network = try ChatNetwork(netSetup(reports)), away = try NetServer(size: 10), count = 120
        let sockets = NetworkSockets(report: { reports.add($0) })
        defer { sockets.forget(network); network.end(); away.stop() }
        let run = "/usr/bin/perl -e 'for (1 .. \(count)) { system(\"/bin/sh\", \"-c\", \"/usr/bin/curl -s --noproxy 127.0.0.1 -o /dev/null http://127.0.0.1:\(away.port)/; true\") } sleep 2'"
        _ = try await netChat(run, environment: ["PATH": "/usr/bin:/bin"], started: {
            network.begin(chat: chat, leader: $0)
            ProcessKin.shared.follow($0, chat: chat, folder: "/")
            sockets.watch(network)
        })
        func told() -> [NetFlow] { sockets.settle(); return reports.latest.filter { $0.port == away.port } }
        for _ in 0 ..< 100 where told().count < away.requests { try await Task.sleep(for: .milliseconds(100)) }
        let flows = told(), odd = flows.filter { $0.cause != .command("curl") || $0.chain.last != "curl" }
        print("  \(flows.filter { !$0.chain.contains("sh") }.count) of \(count) short programs were over when macOS told of their connection. \(ProcessKin.shared.seen(of: chat).count) of \(count * 2 + 1) programs were seen as they ran.")
        check(away.requests == count && flows.count == count, "No connection of a program that lives for a moment is missed: \(flows.count) of \(away.requests)")
        check(odd.isEmpty, "Each is a command's, by its name: \(odd.prefix(3).map { "\($0.chain) \($0.cause)" })")
        let gone = NetChain.origin(99_999_999, leader: getpid(), table: [], tool: "claude", called: "curl")
        check(gone.chain == ["claude", "curl"] && gone.command == nil, "One that is over and was never seen is known by its name alone, and not taken for one that was left running: \(gone.chain)")
        func cause(_ called: String, _ host: String) -> NetCause {
            NetCauses.cause(tool: "claude", host: host, port: 443, origin: NetChain.origin(99_999_999, leader: getpid(), table: [], tool: "claude", called: called), engine: nil)
        }
        check(cause("curl", "example.com") == .command("curl") && cause("node", "example.com") == .unknown && cause("claude", "example.com") == .unknown
              && cause("curl", "downloads.claude.ai") == .harness("update"), "It is a command, unless the harness is known to go there by itself, or its name says only what ran it")
    }

    // MARK: A model that the engine on this Mac passes on

    /// Ollama's cloud models: the harness talks to this Mac alone, and what it says goes on from there.
    private static func networkCloudModel(_ temp: URL) async throws {
        let hub = NetworkHub(), chat = UUID(), near = UUID(), cloud = Mutex(true)
        hub.modelPlace = { $0 == chat && cloud.withLock { $0 } ? ("ollama.com", "Ollama") : nil }
        guard let history = NetworkHistory(file: temp.appendingPathComponent("cloud/network.sqlite")) else { return check(false, "The history opens") }
        hub.history = history
        func flow(_ id: Int64, _ chat: UUID, sent: Int64, cause: NetCause = .model) -> NetFlow {
            NetFlow(id: id, chat: chat, started: Date(), host: nil, address: "127.0.0.1:11434", port: 11434, seenBy: .socket, chain: ["claude"], cause: cause, sent: sent, received: 10)
        }
        for each in [chat, near] {
            history.began(NetworkHistory.Chat(id: each, project: "/p", harness: "claude", model: "m", engine: "Ollama", started: Date(), blocked: false))
        }
        hub.watched(flow(1, chat, sent: 90_000))
        hub.watched(flow(2, near, sent: 700))
        hub.watched(flow(3, chat, sent: 5, cause: .command("curl")))
        let shown = hub.flows[chat]?.first
        check(shown?.name == "ollama.com" && shown?.address == "127.0.0.1:11434" && shown?.why == "Model · elsewhere" && shown?.detail == "Through Ollama on this Mac",
              "A cloud model's connection is told as where it goes on to: \(String(describing: shown))")
        let status = NetworkStatus(summary: hub.summary(chat), blocked: false, watched: true)
        check(status.words == "Online · remote model" && status.help.hasPrefix("This chat's model is at ollama.com, not on this Mac.") && hub.summary(chat).sent == 90_000 && hub.summary(chat).direct == 0 && shown?.direct == false,
              "The chat is not called local: \(status.words). \(status.help)")
        check(NetworkStatus(summary: hub.summary(near), blocked: false, watched: true).words == "Local only", "A chat whose model is on this Mac still is")
        // The harness was told to go on with such a model while Block Internet is on, which no sandbox of the chat's stops.
        let blocked = NetworkStatus(summary: hub.summary(chat), blocked: true, watched: true)
        check(blocked.mode == .online && blocked.words == "Online · remote model" && blocked.help.hasPrefix("Block Internet is on, but this chat's model is at ollama.com, not on this Mac: "),
              "Nor offline, with Block Internet on: \(blocked.help)")
        let line = NetworkWords.block(on: true, wait: nil, place: "ollama.com", allowed: 0, harness: "claude"), told = NetworkAnswer(hub.summary(chat), blocked: true)
        check(line == "It holds the chat’s programs, but the model isn’t on this Mac." && told.title == "Your prompts leave this Mac" && told.looks,
              "The page never says that nothing leaves, whatever is switched on: \(line), \(told)")
        // The chat goes on with a model on this Mac: what went out stays told, and a new connection is local.
        cloud.withLock { $0 = false }
        hub.watched(flow(1, chat, sent: 91_000))
        hub.watched(flow(4, chat, sent: 20))
        check(hub.flows[chat]?.first?.name == "ollama.com" && hub.flows[chat]?.last?.online == false, "A connection that has carried something there stays so, and a later one is local")
        let after = hub.summary(chat)
        check(after.modelHost == nil && after.modelLeft && NetworkStatus(summary: after, blocked: true, watched: true).words == "Offline"
              && NetworkStatus(summary: after, blocked: false, watched: true).words == "Online · 1 host",
              "Block Internet can be switched on then, and the chat is offline: the model is on this Mac now. What went out is still counted: \(after)")
        history.settle()
        let lines = history.lines(NetworkHistoryQuery(since: Date(timeIntervalSinceNow: -3600)))
        let sums = NetworkHistorySums(lines)
        check(lines.contains { $0.host == "ollama.com" && $0.sent == 91_000 } && sums.modelSent == 720 && sums.top.first?.name == "ollama.com" && sums.top.first?.why == "Model · elsewhere",
              "The history says the same: \(lines.map { "\($0.host) \($0.sent)" })")

        // In the window: the engine's list says where a model runs, and a chat with Block Internet does not start on such a one.
        func model(_ id: String, _ remote: String?) -> Model {
            Model(id: id, alias: "", loaded: true, loading: false, favorite: false, limit: 131_072, reason: "", blocked: false, estimated: false, remote: remote)
        }
        let list = Catalog(state: .ready, models: [model("qwen3", nil), model("gpt-oss:120b-cloud", "ollama.com")], engine: "Ollama")
        let (folder, setup) = try networkPlaceSetup(temp, "cloud-model")
        let picker = PickerState(store: Store(temp.appendingPathComponent("cloud-model-settings")), handoff: { _ in fatalError("Unexpected hand-off") },
                                 chats: { _ in [] }, fetch: { _, _ in list }, services: inert, setup: setup, engines: { _, _ in FakeEngine(kind: .ollama, answer: { _ in list }) })
        picker.terminals.effects = ChatEffects(active: { true }, bounce: {}, badge: { _ in }, bell: { _ in })
        picker.choose(folder.path)
        await picker.settled()
        picker.apply(list)
        picker.pickModel("gpt-oss:120b-cloud")
        await picker.settled()
        picker.network.policy.blockNewChats = true
        picker.launch("new")
        await picker.settled()
        check(picker.terminals.chats.isEmpty && picker.notice.hasPrefix("gpt-oss:120b-cloud runs at ollama.com, and Block Internet is on for this chat."),
              "A chat with Block Internet does not start on a cloud model, and the window says why: \(picker.notice)")
        picker.network.policy.blockNewChats = false
        picker.launch("new")
        await picker.settled()
        guard let running = picker.terminals.chats.first else { fatalError("FAILED: no chat opened: \(picker.notice)") }
        check(await until { screen(running).contains("RAN:") } && picker.modelPlace(running.id)?.host == "ollama.com" && picker.network.modelPlace?(running.id)?.engine == "Ollama",
              "Without Block Internet it runs, and its Network view knows where the model is")
        picker.network.change(running.id, blocked: true, quiet: false)
        _ = await until { running.over && picker.notice.contains("ollama.com") }
        check(running.over && picker.network.blocked.contains(running.id) && picker.terminals.chats.count == 1 && picker.notice.contains("ollama.com"),
              "Switched on for a chat that runs, it ends, as its model could not be reached, and stays blocked: \(picker.notice)")
        // Its harness was told to go on with another model: the newest reply says which.
        picker.chatFacts[running.id] = ChatFacts(model: "qwen3")
        check(picker.modelPlace(running.id) == nil, "The model of the newest reply counts")
        let own = FakeEngine(kind: .ollama, answer: { _ in list }), other = FakeEngine(kind: .endpoint, answer: { _ in list })
        check(picker.modelHost(["glm-5:cloud"], on: own) == "ollama.com" && picker.modelHost(["qwen3-coder:480b-cloud"], on: own) == "ollama.com"
              && picker.modelHost(["glm-5:cloud"], on: other) == nil && picker.modelHost(["my-cloud:8b"], on: own) == nil && picker.modelHost([], on: own) == nil,
              "A cloud model that Ollama's list doesn't have yet is known by its tag")
        picker.terminals.endAll()
        _ = await until { !picker.terminals.busy }
    }

    /// A folder for a chat, and a launcher that says it ran and waits.
    private static func networkPlaceSetup(_ temp: URL, _ name: String) throws -> (URL, ChatSetup) {
        let folder = temp.appendingPathComponent(name)
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        let script = temp.appendingPathComponent(name + ".command")
        try "#!/bin/bash\necho \"RAN:${SHELLSTAR_BLOCK_PROFILE:+blocked}\"\nIFS= read -r line\n".write(to: script, atomically: true, encoding: .utf8)
        try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: script.path)
        var setup = ChatSetup()
        setup.script = { script.path }
        setup.shell = ChatShell(path: "/bin/sh", flags: [])
        setup.release = "1.0.0"
        setup.environment = ["HOME": temp.path, "PATH": "/usr/bin:/bin", "TERM": "dumb"]
        return (folder, setup)
    }

    // MARK: Block Internet and a model elsewhere

    private static func networkBlockedModel(_ temp: URL) async throws {
        @Sendable nonisolated func endpoint(_ url: String) -> EndpointEngine {
            EndpointEngine(settings: EndpointSettings(url: url, confirmed: EndpointSettings(url: url).origin), key: "", helper: "/nowhere", live: EndpointLive())
        }
        check(NetEngine.outside(endpoint("http://127.0.0.1:8080")) == nil && NetEngine.outside(endpoint("http://localhost:8080")) == nil && NetEngine.outside(nil) == nil,
              "A model on this Mac can be had with Block Internet")
        let why = "Block Internet lets a chat reach only this Mac, and this chat's model is at 192.0.2.8, so the chat was not started. "
            + "Turn Block Internet off for it, or choose a model on this Mac."
        check(NetEngine.outside(endpoint("http://192.0.2.8:8080")) == why, "One elsewhere can't: \(NetEngine.outside(endpoint("http://192.0.2.8:8080")) ?? "nil")")

        // In the window: the chat does not start, and a running one goes on as it ran.
        let (folder, setup) = try networkPlaceSetup(temp, "blocked-model")
        let result = try Catalog.parse(list, tool: "claude", settings: LocalSettings(), defaultID: large)
        let picker = PickerState(store: Store(temp.appendingPathComponent("blocked-model-settings")), handoff: { _ in fatalError("Unexpected hand-off") },
                                 chats: { _ in [] }, fetch: { _, _ in result }, services: inert, setup: setup, engines: { _, _ in endpoint("http://192.0.2.8:8080") })
        picker.terminals.effects = ChatEffects(active: { true }, bounce: {}, badge: { _ in }, bell: { _ in })
        picker.catalog = result
        picker.choose(folder.path)
        picker.pickModel(large)
        await picker.settled()
        picker.network.policy.blockNewChats = true
        picker.launch("new")
        await picker.settled()
        check(picker.terminals.chats.isEmpty && picker.notice == why, "A new chat that could not reach its model does not start, and the window says why: \(picker.notice)")
        picker.network.policy.blockNewChats = false
        picker.launch("new")
        await picker.settled()
        guard let chat = picker.terminals.chats.first else { fatalError("FAILED: no chat opened: \(picker.notice)") }
        check(await until { screen(chat).contains("RAN:") }, "Without Block Internet it runs")
        picker.network.change(chat.id, blocked: true, quiet: false)
        _ = await until { chat.over && picker.notice.contains("192.0.2.8") }
        check(chat.over && picker.network.blocked.contains(chat.id) && picker.terminals.chats.count == 1 && picker.notice.contains("192.0.2.8"),
              "Switched on for a chat that runs, it ends, as its model could not be reached, and stays blocked: \(picker.notice)")
        picker.terminals.endAll()
        _ = await until { !picker.terminals.busy }
    }
}
