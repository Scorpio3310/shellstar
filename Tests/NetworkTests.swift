import Foundation

// What the chats send and get over the network: the hub here, the watching in NetworkWatchTests.swift, the toolbar's
// icon, the tab and the history in NetworkViewTests.swift, Block Internet and Quiet in NetworkBlockTests.swift, and where
// a chat's model and the person's proxy are in NetworkPlaceTests.swift.
// `SHELLSTAR_TEST_ONLY=network`.
extension Tests {
    static func network(_ temp: URL) async throws {
        networkHub()
        try await networkAllow(temp)
        try await networkRules(temp)
        try await localNames(temp)
        try await networkServers(temp)
        try await networkWatch(temp)
        try await networkViews(temp)
        try await networkBlock(temp)
        try await engineDoor(temp)
        try await networkRevival(temp)
        try await networkPlaces(temp)
    }

    /// What went online stays counted, by name and number, once a busy chat's older connections have gone, and those to this Mac go first.
    private static func networkLetGo() {
        let hub = NetworkHub(), chat = UUID(), full = NetworkHub.limit + NetworkHub.spare
        var next: Int64 = 0
        func add(_ host: String, _ cause: NetCause = .command("npm test"), sent: Int64 = 1, outcome: NetOutcome = .closed) {
            next += 1
            hub.record(NetFlow(id: next, chat: chat, started: Date(), host: host, address: host + ":443", port: 443, seenBy: .proxy, chain: ["claude", "zsh", "npm"], cause: cause, sent: sent, received: 2, outcome: outcome))
        }
        add("registry.npmjs.org", .command("npm install"), sent: 100)
        add("telemetry.example", outcome: .blocked)
        for _ in 0 ..< full + 50 { add("127.0.0.1") }
        let kept = hub.flows[chat]?.prefix(2).map(\.name) ?? [], local = hub.summary(chat)
        check(kept == ["registry.npmjs.org", "telemetry.example"] && (hub.dropped[chat] ?? 0) > 0 && local == NetSummary(hosts: 1, sent: 100, received: 2, blocked: 1),
              "Tests against a server on this Mac don't push out what went online: \(kept), \(local)")
        for _ in 0 ..< full + 50 { add("a.example") }
        for _ in 0 ..< full + 50 { add("127.0.0.1") }
        let all = hub.summary(chat), answer = NetworkAnswer(all, blocked: false)
        check(hub.flows[chat]?.contains { $0.name == "registry.npmjs.org" } == false && all == NetSummary(hosts: 2, sent: Int64(100 + full + 50), received: Int64(2 + 2 * (full + 50)), blocked: 1),
              "And what has gone all the same stays counted, by name and number: \(all)")
        check(answer.title == "2 sites were reached", "So the headline never takes back that something left: \(answer.title)")
        // One that is still open comes back with its next news, and would count twice.
        let open = UUID()
        func one(_ id: Int64, _ host: String, _ outcome: NetOutcome, sent: Int64) { hub.record(NetFlow(id: id, chat: open, started: Date(), host: host, address: host + ":443", port: 443, seenBy: .proxy, chain: ["claude"], cause: .unknown, sent: sent, received: 0, outcome: outcome)) }
        one(1, "stream.example", .open, sent: 5)
        for id in 2 ... Int64(full + 1) { one(id, "b.example", .closed, sent: 0) }
        one(1, "stream.example", .closed, sent: 9)
        check(hub.summary(open).sent == 9 && hub.summary(open).hosts == 2, "An open one is not let go: \(hub.summary(open))")
        // The browser's places, of which there are at most a thousand and some.
        let pages = UUID(), most = NetworkHub.mostVisits + NetworkHub.spare + 1
        for page in 0 ..< most { hub.visited(pages, BrowserVisit(url: URL(string: page == 0 ? "https://first.example/" : "https://later.example/")!, page: "\(page)")) }
        check(hub.visits[pages]?.count == NetworkHub.mostVisits && hub.summary(pages).pane == 2 && hub.dropped[pages] == NetworkHub.spare + 1, "Nor does the browser's count fall: \(hub.summary(pages))")
        for each in [chat, open, pages] { hub.forget(each) }
        check(hub.summary(chat) == NetSummary() && hub.summary(pages) == NetSummary(), "It goes with the chat")
    }

    static func networkHub() {
        let hub = NetworkHub(), chat = UUID(), start = Date()
        func flow(_ id: Int64, _ host: String, _ cause: NetCause, sent: Int64, received: Int64,
                  outcome: NetOutcome = .closed, seen: NetSource = .proxy) -> NetFlow {
            NetFlow(id: id, chat: chat, started: start, host: host, address: host + ":443", port: 443, seenBy: seen,
                    chain: ["claude"], cause: cause, sent: sent, received: received, outcome: outcome)
        }
        hub.record(flow(1, "api.anthropic.com", .harness("telemetry"), sent: 300, received: 16))
        hub.record(flow(2, "127.0.0.1", .model, sent: 1_200, received: 640))
        hub.record(flow(3, "registry.npmjs.org", .command("npm install"), sent: 9, received: 1_200))
        hub.record(flow(4, "downloads.claude.ai", .harness("update"), sent: 0, received: 0, outcome: .blocked))
        hub.record(flow(5, "20.250.119.72", .unknown, sent: 2, received: 10, seen: .socket))
        hub.record(flow(3, "registry.npmjs.org", .command("npm install"), sent: 10, received: 1_300))
        let summary = hub.summary(chat)
        check(hub.flows[chat]?.count == 5 && hub.latest(chat).first?.id == 5,
              "The hub keeps one entry per connection, updated by its id, and lists the newest first")
        check(summary == NetSummary(hosts: 3, sent: 312, received: 1_326, blocked: 1, modelSent: 1_200, modelReceived: 640, direct: 1),
              "What a chat's connections come to: hosts off the Mac, bytes, the blocked, the local model apart, and the direct")
        check(NetFlow.local("127.0.0.1:8000") && NetFlow.local("localhost") && NetFlow.local("[::1]:8000") && !NetFlow.local("example.com"),
              "Loopback is local")
        // A chat with thousands: the oldest go together, and the rest is found by its id.
        let busy = UUID(), most = NetworkHub.limit + NetworkHub.spare
        func many(_ ids: some Sequence<Int>, sent: Int64 = 1) { for id in ids { var made = flow(Int64(id), "a.example", .command("curl"), sent: sent, received: 1); made.chat = busy; hub.record(made) } }
        many(1 ... most)
        let whole = hub.flows[busy]?.count == most && hub.dropped[busy] == nil
        many([most + 1])
        check(whole && hub.flows[busy]?.count == NetworkHub.limit && hub.dropped[busy] == NetworkHub.spare + 1 && hub.flows[busy]?.first?.id == Int64(NetworkHub.spare + 2), "Past the limit and what is spare the oldest go at once: \(hub.flows[busy]?.count ?? 0), \(hub.dropped[busy] ?? 0)")
        many([most, NetworkHub.spare + 2, most + 2], sent: 7)
        check(hub.flows[busy]?.count == NetworkHub.limit + 1 && [most, NetworkHub.spare + 2, most + 2].allSatisfy { hub.known(busy, Int64($0))?.sent == 7 } && hub.known(busy, 1) == nil && hub.flows[busy]?.map(\.id) == (hub.flows[busy]?.map(\.id).sorted() ?? []),
              "and news of one that is there changes that one")
        hub.forget(busy)
        networkLetGo()
        // Tried, and nobody there: not reached, until something answers.
        let lost = UUID()
        func tried(_ id: Int64, _ host: String, _ outcome: NetOutcome, received: Int64 = 0) { var made = flow(id, host, .command("curl"), sent: 0, received: received, outcome: outcome); made.chat = lost; hub.record(made) }
        tried(10, "gone.example", .refused)
        tried(11, "gone.example", .failed("timed out"))
        let none = hub.summary(lost), row = NetPlace.list(hub.flows[lost] ?? [], harness: "Claude Code")
        check(none == NetSummary(unanswered: 1) && NetworkAnswer(none, blocked: false).title == "Nothing was reached" && NetworkAnswer(none, blocked: false).line == "1 address didn’t answer." && row.first?.amount == "No answer" && row.ends == nil
              && NetworkStatus(summary: none, blocked: false, watched: true).help == "Nothing that this chat tried online has answered so far.", "A site that nobody answered at was not reached: \(NetworkAnswer(none, blocked: false))")
        tried(12, "gone.example", .closed, received: 20)
        tried(13, "off.example", .refused)
        let one = hub.summary(lost)
        check(one.hosts == 1 && one.unanswered == 1 && NetworkAnswer(one, blocked: false).title == "1 site was reached" && NetPlace.list(hub.flows[lost] ?? [], harness: "Claude Code").ends == "1 site", "One that answered in the end was: \(one)")
        var asked: (Bool, Bool)?
        hub.restart = { asked = ($1.blocked, $1.quiet) }
        hub.change(chat, blocked: true, quiet: false)
        check(asked.map { $0 == (true, false) } == true, "Switching Block Internet restarts the chat through the window")
        hub.restart = nil
        hub.change(chat, blocked: true, quiet: true)
        hub.visited(chat, BrowserVisit(url: URL(string: "https://example.org/")!))
        check(hub.visits[chat]?.map(\.host) == ["example.org"], "What the browser beside a chat reached is kept beside its connections")
        hub.forget(chat)
        check(hub.flows[chat] == nil && hub.visits[chat] == nil && !hub.blocked.contains(chat) && !hub.quiet.contains(chat), "A closed chat's connections go")
    }
}
