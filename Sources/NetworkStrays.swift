import Foundation

/// A program that a chat started and that runs outside the sandbox the chat has by now.
struct NetStray: Identifiable, Equatable, Sendable {
    /// Its number and its start, which no other program has.
    var id: String
    /// Its program and what it does, as the list of connections names a command: never a path or a value.
    var name: String
    /// The port it serves at, when it is a server.
    var port: Int? = nil
    /// The harness whose other chats use it, by its name.
    var sharedBy: String? = nil
    /// Nobody saw which chat started it: it may be another's.
    var unclear = false
    /// It may hold the person's own work by now: an app, a terminal's server such as tmux, a virtual machine.
    var personal = false
    /// The chat's own and nobody else's: its connections are among the chat's, also those that go around the proxy.
    var counted = false
    /// When it started.
    var since: Date? = nil
    /// Where it and what it runs were seen connected to beyond this Mac, the newest first.
    var reached: [String] = []

    init(id: String, name: String, port: Int? = nil, sharedBy: String? = nil, unclear: Bool = false, personal: Bool = false, counted: Bool = false, since: Date? = nil, reached: [String] = []) {
        self.id = id; self.name = name; self.port = port; self.sharedBy = sharedBy; self.unclear = unclear
        self.personal = personal; self.counted = counted; self.since = since; self.reached = reached
    }
    init(_ stray: ProcessStray, in table: [ProcessEntry]) {
        let pid = stray.entry.pid, name = NetChain.name(of: pid)
        id = Self.id(stray.entry)
        since = stray.entry.started > 0 ? Date(timeIntervalSince1970: Double(stray.entry.started) / 1_000_000) : nil
        counted = stray.kind == .own
        personal = stray.kind == .person
        for entry in ProcessTree.survivors(of: [stray.entry], in: table) {
            for socket in NetSockets.tcp(of: entry.pid) where socket.remotePort > 0 && !socket.remote.isEmpty && !ChatNetwork.here(socket.remote) {
                let there = ChatNetwork.joined(socket.remote, socket.remotePort)
                if !reached.contains(there) { reached.append(there) }
            }
        }
        self.name = NetChain.words(ProcessTree.arguments(of: pid), name: name)
        port = NetSockets.tcp(of: pid).first { $0.tcp && $0.remotePort == 0 }?.localPort
        if case .shared(let tool) = stray.kind { sharedBy = Harness.named(tool).name }
        unclear = stray.kind == .unclear
    }
    /// Stop All leaves the others alone, which are the person's to choose one by one: what other chats use, what may be another
    /// chat's, and what may hold the person's work, as a stop can damage a virtual machine's disk.
    var alone: Bool { sharedBy == nil && !unclear && !personal }
    /// What came of the person's Stop.
    enum Stop: Equatable, Sendable {
        case asked
        /// It still runs after ten seconds.
        case stayed
    }
    /// The same program as at the look before, with what was known of it then. `named`: a site's name for an address.
    func after(_ last: NetStray?, named: (String) -> String?) -> NetStray {
        var made = self, seen: [String] = []
        for there in reached.map({ named($0) ?? $0 }) + (last?.reached ?? []) where !seen.contains(there) { seen.append(there) }
        made.reached = Array(seen.prefix(NetStray.most))
        return made
    }
    static let most = 20
    static func id(_ entry: ProcessEntry) -> String { "\(entry.pid)-\(entry.started)" }

    /// Which of the chats' programs no sandbox keeps off the network, by chat. `fenced`: what macOS says of a process. `folder`:
    /// it is asked for Keep to This Folder, whose fence is around the harness alone (`ProcessKin.loose`).
    @concurrent static func outside(_ chats: [UUID], kin: ProcessKin = .shared, folder: Bool = false,
                                    fenced: @escaping @Sendable (pid_t) -> Bool = { NetworkBlock.fenced($0) }) async -> [UUID: [NetStray]] {
        look(chats, kin: kin, folder: folder, fenced: fenced)
    }
    /// The same at once, for an answer that depends on it.
    static func look(_ chats: [UUID], kin: ProcessKin = .shared, folder: Bool = false, fenced: (pid_t) -> Bool) -> [UUID: [NetStray]] {
        let table = ProcessTree.table()
        var found: [UUID: [NetStray]] = [:]
        for chat in chats {
            let strays = (folder ? kin.loose(of: chat, in: table) : kin.strays(of: chat, in: table)).filter { !fenced($0.entry.pid) }, numbers = Set(strays.map(\.entry.pid))
            // A server's workers and a loop's commands go with it: only the topmost is named.
            found[chat] = strays.filter { !numbers.contains($0.entry.parent) }.map { NetStray($0, in: table) }
        }
        return found
    }
}

extension PickerState {
    /// Every two seconds, for the chats that are to be kept off something: what of theirs still runs outside, so that the page
    /// never says that nothing leaves this Mac while something can.
    func noticeStrays() async {
        // Also those with single sites blocked or the local network closed, which run in the same sandbox; and one whose page is
        // open, for what of it isn't counted.
        func blocked() -> [UUID] { terminals.chats.map(\.id).filter { network.enclosed.contains($0) || network.tabs.contains($0) } }
        func kept() -> [UUID] { terminals.chats.filter { $0.fence?.on == true }.map(\.id) }
        ProcessKin.shared.serve(Set((watchedEngines + [engine]).filter(\.local).compactMap { $0.port() }))
        if network.stopOutside == nil { network.stopOutside = { [weak self] chat, id in self?.stopStray(id, of: chat) } }
        let ones = blocked(), others = kept()
        guard !ones.isEmpty || !others.isEmpty else {
            if !network.outside.isEmpty { network.outside = [:] }
            if !network.unkept.isEmpty { network.unkept = [:] }
            return
        }
        async let outside = ones.isEmpty ? [:] : NetStray.outside(ones)
        async let unkept = others.isEmpty ? [:] : NetStray.outside(others, folder: true, fenced: { NetworkBlock.sandboxed($0) })
        let found = await (outside, unkept), certain = ProcessKin.shared.certain
        // A chat may have been closed or switched meanwhile.
        let still = (Set(blocked()), Set(kept())), now = found.0.filter { still.0.contains($0.key) }, loose = found.1.filter { still.1.contains($0.key) }
        let next = known(now, network.outside), open = known(loose, network.unkept)
        if network.outside != next { network.outside = next }
        if network.unkept != open { network.unkept = open }
        let there = Set((Array(next.values.joined()) + Array(open.values.joined())).map(\.id))
        if network.strayStops.contains(where: { !there.contains($0.key) }) { network.strayStops = network.strayStops.filter { there.contains($0.key) } }
        if network.outsideCertain != certain { network.outsideCertain = certain }
    }
    /// Each with what the look before knew of it, and its addresses by the names that the chat asked for.
    func known(_ found: [UUID: [NetStray]], _ last: [UUID: [NetStray]]) -> [UUID: [NetStray]] {
        Dictionary(uniqueKeysWithValues: found.map { chat, strays in
            let names = Dictionary((network.flows[chat] ?? []).compactMap { flow in flow.host.map { (flow.address, $0) } }) { $1 }
            return (chat, strays.map { stray in stray.after(last[chat]?.first { $0.id == stray.id }) { names[$0] } })
        })
    }
    /// The person's Stop beside one of them. Asked to end first, and the row says when it didn't; the next Stop ends it.
    private func stopStray(_ id: NetStray.ID, of chat: UUID) {
        guard network.strayStops[id] != .asked else { return }
        let again = network.strayStops[id] == .stayed
        network.strayStops[id] = .asked
        Task {
            if let stray = await Task.detached(operation: { ProcessKin.shared.strays(of: chat).first { NetStray.id($0.entry) == id } }).value {
                if again { await ProcessTree.end(ProcessTree.Targets(leftovers: [stray.entry]), engines: true) } else {
                    let all = await Task.detached { ProcessTree.survivors(of: [stray.entry], in: ProcessTree.table()) }.value
                    _ = await ProcessKin.end(all.map { ProcessStray(entry: $0, kind: stray.kind) })
                }
                network.strayStops[id] = ProcessTree.alive(stray.entry) ? .stayed : nil
            } else { network.strayStops[id] = nil }
            await noticeStrays()
        }
    }
}
