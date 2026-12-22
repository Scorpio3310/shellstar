import Foundation

// What a chat left running outside its block, the whole way: found by the window, on the page, stopped by the person. With
// real programs of the checks' own, of which one ignores that it is asked to end.
extension Tests {
    static func networkStrays(_ root: URL) async throws {
        ProcessKin.shared.start()
        defer { ProcessKin.shared.stop() }
        // Each has a session of its own, as a daemon has, so that it is in the chat's tree no more once what started it has ended.
        // Two minutes at most.
        let loop = "echo $$ > \"$0\"; i=0; while [ $i -lt 400 ]; do sleep 0.3; i=$((i+1)); done"
        let (state, folder, _) = try await networkWaitWindow(root, "strays", plan: """
            leave() { /usr/bin/perl -MPOSIX -e 'if (fork) { sleep 1; exit } setsid(); exec @ARGV' /bin/sh -c "$1" "$2" </dev/null >/dev/null 2>&1; }
            leave '\(loop)' "$3/gentle"
            leave 'trap "" TERM; \(loop)' "$3/stubborn"
            \(console)
            """, watched: true)
        let hub = state.network
        func until(_ limit: Duration = .seconds(20), _ done: () async -> Bool) async -> Bool { await networkWaitUntil(limit, done) }
        func program(_ name: String) -> ProcessEntry? {
            ((try? String(contentsOf: folder.appendingPathComponent(name), encoding: .utf8)) ?? "").split(separator: "\n").first.flatMap { pid_t($0) }.flatMap(ProcessTree.entry)
        }
        state.launch("new")
        await state.settled()
        guard await until(.seconds(20), { program("gentle") != nil && program("stubborn") != nil && state.terminals.chats.first.map { screen($0).contains("READY") } == true }),
              let chat = state.terminals.chats.first, let gentle = program("gentle"), let stubborn = program("stubborn") else { return check(false, "A chat runs, with two programs it left: \(state.notice)") }
        defer { for entry in [gentle, stubborn] where ProcessTree.alive(entry) { kill(entry.pid, SIGKILL) } }
        let id = chat.id, one = NetStray.id(gentle), other = NetStray.id(stubborn)

        await state.noticeStrays()
        check(hub.outside[id] == nil && hub.stopOutside != nil, "Nobody looks after a chat that is not blocked and whose page is closed")
        hub.tabs = [id]
        await state.noticeStrays()
        check(Set((hub.outside[id] ?? []).map(\.id)).isSuperset(of: [one, other]) && hub.outside[id]?.filter { [one, other].contains($0.id) }.allSatisfy(\.counted) == true,
              "Its page open, what it left is known, and counted as the chat's: \(hub.outside[id] ?? [])")
        hub.tabs = []
        hub.set(id, NetSwitches(blocked: true))
        await state.noticeStrays()
        let found = (hub.outside[id] ?? []).filter { [one, other].contains($0.id) }
        check(found.count == 2 && found.allSatisfy { $0.since.map { abs($0.timeIntervalSinceNow) < 120 } == true && $0.alone },
              "Blocked, both are named, with since when they run: \(hub.outside[id] ?? [])")
        let answer = NetworkAnswer(hub.summary(id), blocked: true, outside: found)
        check(answer.title == "2 programs of this chat can still reach the internet" && answer.looks, "and the page says so: \(answer.title)")

        hub.stopOutside?(id, one)
        check(hub.strayStops[one] == .asked, "Stop asks, and the row says that it did")
        check(await until { !ProcessTree.alive(gentle) && hub.outside[id]?.contains { $0.id == one } == false && hub.strayStops[one] == nil }, "One that ends is gone from the page: \(hub.outside[id] ?? [])")
        hub.stopOutside?(id, other)
        check(await until(.seconds(40)) { hub.strayStops[other] == .stayed } && ProcessTree.alive(stubborn) && hub.outside[id]?.contains { $0.id == other } == true,
              "One that doesn't is not ended for good by the first Stop, and the row says that it still runs: \(String(describing: hub.strayStops[other]))")
        hub.stopOutside?(id, other)
        check(await until(.seconds(40)) { !ProcessTree.alive(stubborn) && hub.outside[id]?.contains { $0.id == other } == false && hub.strayStops.isEmpty }, "Force Stop ends it: \(hub.outside[id] ?? [])")
        for each in state.terminals.chats { state.terminals.close(each) }
        await state.noticeStrays()
        check(hub.outside.isEmpty && hub.strayStops.isEmpty, "With the chat closed nothing is kept")
    }
}
