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
