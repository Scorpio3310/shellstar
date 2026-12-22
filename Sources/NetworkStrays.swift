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

    init(id: String, name: String, port: Int? = nil, sharedBy: String? = nil, unclear: Bool = false) {
        self.id = id; self.name = name; self.port = port; self.sharedBy = sharedBy; self.unclear = unclear
    }
    init(_ stray: ProcessStray) {
        let pid = stray.entry.pid, name = NetChain.name(of: pid)
        id = Self.id(stray.entry)
        self.name = NetChain.words(ProcessTree.arguments(of: pid), name: name)
        port = NetSockets.tcp(of: pid).first { $0.tcp && $0.remotePort == 0 }?.localPort
        if case .shared(let tool) = stray.kind { sharedBy = Harness.named(tool).name }
        unclear = stray.kind == .unclear
    }
    static func id(_ entry: ProcessEntry) -> String { "\(entry.pid)-\(entry.started)" }

    /// Which of the chats' programs no sandbox keeps off the network, by chat. `fenced`: what macOS says of a process.
    @concurrent static func outside(_ chats: [UUID], kin: ProcessKin = .shared,
                                    fenced: @escaping @Sendable (pid_t) -> Bool = { NetworkBlock.fenced($0) }) async -> [UUID: [NetStray]] {
        let table = ProcessTree.table()
        var found: [UUID: [NetStray]] = [:]
        for chat in chats {
            let strays = kin.strays(of: chat, in: table).filter { !fenced($0.entry.pid) }, numbers = Set(strays.map(\.entry.pid))
            // A server's workers and a loop's commands go with it: only the topmost is named.
            let tops = strays.filter { !numbers.contains($0.entry.parent) }.map(NetStray.init)
            if !tops.isEmpty { found[chat] = tops }
        }
        return found
    }
}

extension PickerState {
    /// Every two seconds, for the chats that are to be kept off something: what of theirs still runs outside, so that the page
    /// never says that nothing leaves this Mac while something can.
    func noticeStrays() async {
        func blocked() -> [UUID] { terminals.chats.map(\.id).filter(network.blocked.contains) }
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
        async let unkept = others.isEmpty ? [:] : NetStray.outside(others, fenced: { NetworkBlock.sandboxed($0) })
        let found = await (outside, unkept), certain = ProcessKin.shared.certain
        // A chat may have been closed or switched meanwhile.
        let still = (Set(blocked()), Set(kept())), now = found.0.filter { still.0.contains($0.key) }, loose = found.1.filter { still.1.contains($0.key) }
        if network.outside != now { network.outside = now }
        if network.unkept != loose { network.unkept = loose }
        if network.outsideCertain != certain { network.outsideCertain = certain }
    }
    /// The person's Stop beside one of them. Asked to end first; one that is still there at the next Stop is ended.
    private func stopStray(_ id: NetStray.ID, of chat: UUID) {
        let again = !strayStops.insert(id).inserted
        Task {
            guard let stray = await Task.detached(operation: { ProcessKin.shared.strays(of: chat).first { NetStray.id($0.entry) == id } }).value else { return }
            if again { await ProcessTree.end(ProcessTree.Targets(leftovers: [stray.entry])) } else {
                let all = await Task.detached { ProcessTree.survivors(of: [stray.entry], in: ProcessTree.table()) }.value
                _ = await ProcessKin.end(all.map { ProcessStray(entry: $0, kind: stray.kind) })
            }
            await noticeStrays()
        }
    }
}
