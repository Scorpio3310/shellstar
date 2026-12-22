import Foundation
import Synchronization

// MARK: Sockets, as libproc lists them

/// A TCP or UDP socket of a process, as the kernel lists it.
struct NetSocket: Sendable, Equatable, Hashable {
    var pid: pid_t
    var tcp: Bool
    var localPort: Int
    /// The far end's address, without brackets. Empty for a socket that is connected to nothing.
    var remote: String
    var remotePort: Int

    /// `ip:port`, with brackets around an IPv6 address.
    var address: String { ChatNetwork.joined(remote, remotePort) }
}

enum NetSockets {
    /// The characters of a C string, up to its zero.
    static func text(_ characters: [CChar]) -> String {
        String(decoding: characters.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }, as: UTF8.self)
    }
    /// A process's internet sockets. Empty for one that has gone or belongs to another account.
    static func tcp(of pid: pid_t) -> [NetSocket] { read(pid) ?? [] }
    /// The ports a process listens at. Nil when macOS does not say.
    static func listening(_ pid: pid_t) -> Set<Int>? { read(pid).map { Set($0.filter { $0.tcp && $0.remotePort == 0 }.map(\.localPort)) } }
    private static func read(_ pid: pid_t) -> [NetSocket]? {
        let needed = proc_pidinfo(pid, PROC_PIDLISTFDS, 0, nil, 0)
        guard needed > 0 else { return nil }
        let stride = MemoryLayout<proc_fdinfo>.stride
        var list = [proc_fdinfo](repeating: proc_fdinfo(), count: Int(needed) / stride + 16)
        let filled = proc_pidinfo(pid, PROC_PIDLISTFDS, 0, &list, Int32(list.count * stride))
        guard filled > 0 else { return nil }
        var result: [NetSocket] = []
        let size = Int32(MemoryLayout<socket_fdinfo>.size)
        for item in list.prefix(Int(filled) / stride) where item.proc_fdtype == UInt32(PROX_FDTYPE_SOCKET) {
            var info = socket_fdinfo()
            guard proc_pidfdinfo(pid, item.proc_fd, PROC_PIDFDSOCKETINFO, &info, size) == size else { continue }
            let socket = info.psi
            guard socket.soi_family == AF_INET || socket.soi_family == AF_INET6 else { continue }
            let internet: in_sockinfo, tcp: Bool
            if socket.soi_kind == Int32(SOCKINFO_TCP) {
                internet = socket.soi_proto.pri_tcp.tcpsi_ini
                tcp = true
            } else if socket.soi_kind == Int32(SOCKINFO_IN), socket.soi_protocol == IPPROTO_UDP {
                internet = socket.soi_proto.pri_in
                tcp = false
            } else { continue }
            result.append(NetSocket(pid: pid, tcp: tcp, localPort: Int(UInt16(bigEndian: UInt16(truncatingIfNeeded: internet.insi_lport))),
                                    remote: remote(internet), remotePort: Int(UInt16(bigEndian: UInt16(truncatingIfNeeded: internet.insi_fport)))))
        }
        return result
    }
    /// Where a process has bound sockets in the file system, as it named the places: some name them from its own folder.
    static func unix(of pid: pid_t) -> [String] {
        let needed = proc_pidinfo(pid, PROC_PIDLISTFDS, 0, nil, 0)
        guard needed > 0 else { return [] }
        let stride = MemoryLayout<proc_fdinfo>.stride, size = Int32(MemoryLayout<socket_fdinfo>.size)
        var list = [proc_fdinfo](repeating: proc_fdinfo(), count: Int(needed) / stride + 16)
        let filled = proc_pidinfo(pid, PROC_PIDLISTFDS, 0, &list, Int32(list.count * stride))
        guard filled > 0 else { return [] }
        var places = Set<String>()
        for item in list.prefix(Int(filled) / stride) where item.proc_fdtype == UInt32(PROX_FDTYPE_SOCKET) {
            var info = socket_fdinfo()
            guard proc_pidfdinfo(pid, item.proc_fd, PROC_PIDFDSOCKETINFO, &info, size) == size, info.psi.soi_family == AF_UNIX, info.psi.soi_kind == Int32(SOCKINFO_UN) else { continue }
            let path = withUnsafeBytes(of: &info.psi.soi_proto.pri_un.unsi_addr.ua_sun.sun_path) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }
            if !path.isEmpty { places.insert(path) }
        }
        return places.sorted()
    }
    private static func remote(_ internet: in_sockinfo) -> String {
        var text = [CChar](repeating: 0, count: Int(INET6_ADDRSTRLEN))
        if internet.insi_vflag & UInt8(INI_IPV4) != 0 {
            var address = internet.insi_faddr.ina_46.i46a_addr4
            guard address.s_addr != 0 else { return "" }
            inet_ntop(AF_INET, &address, &text, socklen_t(text.count))
        } else {
            var address = internet.insi_faddr.ina_6
            guard !withUnsafeBytes(of: address, { $0.allSatisfy { $0 == 0 } }) else { return "" }
            inet_ntop(AF_INET6, &address, &text, socklen_t(text.count))
        }
        let name = NetSockets.text(text)
        // An IPv4 address in IPv6 form is the IPv4 address.
        return name.hasPrefix("::ffff:") && name.contains(".") ? String(name.dropFirst(7)) : name
    }
    /// The port in a `sockaddr`.
    static func port(_ data: Data) -> Int { data.count >= 4 ? data.withUnsafeBytes { (raw: UnsafeRawBufferPointer) -> Int in Int(raw[2]) << 8 | Int(raw[3]) } : 0 }

    private static let own = Mutex<(time: ContinuousClock.Instant, addresses: Set<String>)?>(nil)
    /// The addresses this Mac's interfaces have now, read again after ten seconds.
    static func ownAddresses() -> Set<String> {
        own.withLock { known in
            let now = ContinuousClock.now
            if let known, now - known.time < .seconds(10) { return known.addresses }
            var found = Set<String>(), first: UnsafeMutablePointer<ifaddrs>?
            if getifaddrs(&first) == 0 {
                var next = first
                while let item = next?.pointee {
                    next = item.ifa_next
                    guard let address = item.ifa_addr, [AF_INET, AF_INET6].contains(Int32(address.pointee.sa_family)) else { continue }
                    var text = [CChar](repeating: 0, count: Int(NI_MAXHOST))
                    guard getnameinfo(address, socklen_t(address.pointee.sa_len), &text, socklen_t(text.count), nil, 0, NI_NUMERICHOST) == 0 else { continue }
                    // A link-local address names its interface after a "%".
                    found.insert(String(NetSockets.text(text).prefix { $0 != "%" }))
                }
                freeifaddrs(first)
            }
            known = (now, found)
            return found
        }
    }
    /// This Mac's own name on the local network, in small letters: `someones-mac.local`.
    static let ownName: String = {
        var text = [CChar](repeating: 0, count: Int(MAXHOSTNAMELEN) + 1)
        guard gethostname(&text, text.count - 1) == 0 else { return "" }
        return NetSockets.text(text).lowercased()
    }()

    /// The address in a `sockaddr` as NetworkStatistics hands it over, and its port.
    static func address(_ data: Data) -> (String, Int)? {
        guard data.count >= 4 else { return nil }
        return data.withUnsafeBytes { raw -> (String, Int)? in
            let family = Int32(raw[1]), port = Int(UInt16(raw[2]) << 8 | UInt16(raw[3]))
            var text = [CChar](repeating: 0, count: Int(INET6_ADDRSTRLEN))
            if family == AF_INET, data.count >= 8 {
                var address = raw.loadUnaligned(fromByteOffset: 4, as: in_addr.self)
                guard address.s_addr != 0 else { return nil }
                inet_ntop(AF_INET, &address, &text, socklen_t(text.count))
            } else if family == AF_INET6, data.count >= 24 {
                var address = raw.loadUnaligned(fromByteOffset: 8, as: in6_addr.self)
                inet_ntop(AF_INET6, &address, &text, socklen_t(text.count))
            } else { return nil }
            let name = NetSockets.text(text)
            return (name.hasPrefix("::ffff:") && name.contains(".") ? String(name.dropFirst(7)) : name, port)
        }
    }
}

// MARK: Watching the sockets

/// Sees the connections the chats' programs make without their proxy: to the chat's model, which they reach
/// directly, and around the proxy, as some programs do. It listens to NetworkStatistics, which tells of every
/// connection of this account's programs with its bytes, as `nettop` shows them; where that framework cannot be
/// loaded, it looks at the chats' processes' sockets once a second instead, which finds connections without their
/// bytes and misses the shortest ones.
///
/// It runs only while a watched chat runs. Measured with a chat open: NetworkStatistics costs this app about
/// 1 ms of processor time a second; see `NetworkWatchTests`.
final class NetworkSockets: @unchecked Sendable {
    /// Every name is used only on `queue`.
    /// Not behind the Mac's other work: a short program is over soon, and whose its connection was is known best while it runs.
    private let queue = DispatchQueue(label: "Shellstar.network.sockets", qos: .userInitiated)
    private let report: @Sendable (NetFlow) -> Void
    private let trouble: @Sendable (String?) -> Void
    /// A program that was over before anybody could tell whose it was has reached another computer: it may have been any of these chats'.
    private let untraced: @Sendable ([UUID]) -> Void
    private var chats: [ObjectIdentifier: ChatNetwork] = [:]
    /// Each watched chat's processes, as of the last look.
    private var owners: [pid_t: ChatNetwork] = [:]
    /// All processes, as of the last look.
    private var table: [ProcessEntry] = []
    /// Processes found to be no chat's since the last look.
    private var strangers: Set<pid_t> = []
    private var timer: DispatchSourceTimer?
    private var statistics: NetStatistics?
    /// Connections seen, by NetworkStatistics's source or by the socket.
    private var seen: [AnyHashable: Seen] = [:]
    /// Visits to the chats' own servers, which are told of nowhere, with the look they were last seen at. Kept as long
    /// as the connection is: it may be described again when the server that listened has gone.
    private var visits: [AnyHashable: Int] = [:]
    /// Counts of sources that are not described yet.
    private var uncounted: [AnyHashable: (received: Int64, sent: Int64)] = [:]
    /// Set by the checks: look at sockets, as if NetworkStatistics could not be loaded.
    let scanOnly: Bool

    struct Seen {
        var flow: NetFlow
        var network: ChatNetwork
        var changed: Bool
        /// The look it was last seen at, by a scan.
        var look: Int
    }
    private var look = 0

    init(scanOnly: Bool = false, report: @escaping @Sendable (NetFlow) -> Void, trouble: @escaping @Sendable (String?) -> Void = { _ in },
         untraced: @escaping @Sendable ([UUID]) -> Void = { _ in }) {
        self.scanOnly = scanOnly
        self.untraced = untraced
        self.report = report
        self.trouble = trouble
    }

    /// Starts watching a chat whose shell has started.
    func watch(_ network: ChatNetwork) {
        queue.async { [self] in
            chats[ObjectIdentifier(network)] = network
            start()
            tick()
        }
    }
    /// Stops watching a chat that has ended: what it had open is closed.
    func forget(_ network: ChatNetwork) {
        queue.async { [self] in
            guard chats.removeValue(forKey: ObjectIdentifier(network)) != nil else { return }
            let now = Date()
            for (key, item) in seen where item.network === network {
                var flow = item.flow
                if flow.ended == nil { flow.ended = now; flow.outcome = .closed; report(flow) }
                seen[key] = nil
            }
            owners = owners.filter { $0.value !== network }
            if chats.isEmpty { stop() }
        }
    }
    /// Waits until what was asked before has been done. For the checks.
    func settle() { queue.sync {} }
    /// Looks now, rather than at the next second. For the checks.
    func lookNow() { queue.sync { tick() } }
    var watching: Int { queue.sync { chats.count } }
    var usesStatistics: Bool { queue.sync { statistics != nil } }

    private func start() {
        guard timer == nil else { return }
        if !scanOnly, statistics == nil {
            statistics = NetStatistics(queue: queue) { [weak self] event in self?.handle(event) }
        }
        // Without NetworkStatistics, libproc has to work: it lists the app's own descriptors at least.
        trouble(statistics == nil && proc_pidinfo(getpid(), PROC_PIDLISTFDS, 0, nil, 0) <= 0
                ? "\(appName) can't see the chats' connections on this Mac." : nil)
        let timer = DispatchSource.makeTimerSource(queue: queue)
        timer.schedule(deadline: .now() + 1, repeating: 1, leeway: .milliseconds(200))
        timer.setEventHandler { [weak self] in self?.tick() }
        timer.resume()
        self.timer = timer
    }
    private func stop() {
        timer?.cancel()
        timer = nil
        statistics = nil
        seen = [:]
        visits = [:]
        uncounted = [:]
        owners = [:]
        table = []
        strangers = []
    }

    /// Once a second: which processes are the chats', what NetworkStatistics counted since, or what sockets the
    /// chats' processes have; and news of every connection that changed.
    private func tick() {
        guard !chats.isEmpty else { return }
        look += 1
        table = ProcessTree.table()
        owners = [:]
        strangers = []
        for network in chats.values {
            guard let leader = network.leader else { continue }
            if table.contains(where: { $0.pid == leader.pid && $0.started != leader.started }) { continue }
            for member in ProcessTree.members(of: leader.pid, in: table) { owners[member.pid] = network }
            // What the chat left in the background is its own as well, and goes around the proxy as often as not.
            guard let chat = network.chat else { continue }
            for stray in ProcessKin.shared.strays(of: chat, in: table) where stray.kind == .own && owners[stray.entry.pid] == nil { owners[stray.entry.pid] = network }
        }
        if let statistics {
            statistics.query()
        } else {
            scan()
        }
        flush()
    }
    private func flush() {
        for (key, item) in seen where item.changed {
            seen[key]?.changed = false
            report(item.flow)
        }
    }

    /// Which watched chat a process belongs to, if any: one of its processes as of the last look, or one started since.
    private func owner(_ pid: pid_t) -> ChatNetwork? {
        if let found = owners[pid] { return found }
        guard pid > 1, !strangers.contains(pid) else { return nil }
        if let chat = ProcessKin.shared.chat(of: pid), let network = chats.values.first(where: { $0.chat == chat }) {
            owners[pid] = network
            return network
        }
        // One that is over, and that nobody saw start: whose it was can't be told any more.
        if ProcessTree.entry(pid) == nil, !table.contains(where: { $0.pid == pid }) { return nil }
        var current = pid, steps = 0
        while current > 1, steps < 32, let entry = ProcessTree.entry(current) {
            if let network = chats.values.first(where: { $0.leader?.pid == entry.pid && $0.leader?.started == entry.started }) {
                owners[pid] = network
                return network
            }
            if let found = owners[entry.parent] {
                owners[pid] = found
                return found
            }
            current = entry.parent
            steps += 1
        }
        strangers.insert(pid)
        return nil
    }

    /// A new connection of a chat's program, unless it goes to the chat's own proxy, which tells of it itself, or came
    /// in from this Mac to a server of the chat's, as each page of its dev server in a browser does: `mine` is the port
    /// at this end. One that came in from another computer is told of, since what it gets leaves the Mac.
    /// `called`: its program's name, as macOS has it.
    private func begin(_ key: AnyHashable, pid: pid_t, remote: String, port: Int, mine: Int, called: String? = nil) -> (NetFlow, ChatNetwork)? {
        guard !remote.isEmpty, port > 0 else { return nil }
        let here = ChatNetwork.here(remote)
        guard let network = owner(pid), let chat = network.chat else {
            if !here, !strangers.contains(pid), !ProcessKin.shared.saw(pid) { untraced(chats.values.compactMap(\.chat)) }
            return nil
        }
        if here && port == network.port { return nil }
        let visit = serves(network, on: mine)
        if visit && here {
            visits[key] = look
            return nil
        }
        var now = ProcessTree.table()
        if !now.contains(where: { $0.pid == pid }) {
            // It is over already: its place is known from the last look, and from what was seen as it started.
            let there = Set(now.map(\.pid))
            now += (table + ProcessKin.shared.seen(of: chat)).filter { !there.contains($0.pid) }
        }
        let origin = network.leader.map { NetChain.origin(pid, leader: $0.pid, table: now, tool: network.setup.tool, called: called) }
        let host = network.name(for: remote)
        let cause = NetCauses.cause(tool: network.setup.tool, host: host ?? remote, port: port, origin: origin, engine: network.setup.engine)
        let flow = NetFlow(id: NetworkWatch.newID(), chat: chat, run: network.run, started: Date(), host: host,
                           address: ChatNetwork.joined(remote, port), port: port, seenBy: .socket, chain: origin?.chain ?? [network.setup.tool],
                           cause: cause, detail: visit ? "A visit to this chat's own server on port \(mine)" : nil)
        return (flow, network)
    }
    /// Whether one of the chat's programs listens on a port. A server's workers need not hold the listening socket.
    private func serves(_ network: ChatNetwork, on port: Int) -> Bool {
        port > 0 && owners.contains { pid, owner in
            owner === network && NetSockets.tcp(of: pid).contains { $0.tcp && $0.localPort == port && $0.remotePort == 0 }
        }
    }

    private func handle(_ event: NetStatistics.Event) {
        switch event {
        case .described(let source, let pid, let remote, let port, let mine, let called):
            guard seen[source] == nil, visits[source] == nil else { return }
            let early = uncounted.removeValue(forKey: source)
            guard let (found, network) = begin(source, pid: pid, remote: remote, port: port, mine: mine, called: called) else { return }
            var flow = found
            // The counts that came before the description, and the latest at once: a short connection may end before
            // the next second's.
            if let early { flow.received = early.received; flow.sent = early.sent }
            seen[source] = Seen(flow: flow, network: network, changed: true, look: look)
            statistics?.count(source)
        case .counted(let source, let received, let sent):
            guard var item = seen[source] else {
                if visits[source] != nil { return }
                // Not described yet. Kept for a moment, for the description to find.
                if uncounted.count < 4_096 { uncounted[source] = (received, sent) }
                return
            }
            if item.flow.received != received || item.flow.sent != sent {
                item.flow.received = received
                item.flow.sent = sent
                item.changed = true
                seen[source] = item
            }
        case .removed(let source):
            uncounted[source] = nil
            visits[source] = nil
            guard var item = seen.removeValue(forKey: source) else { return }
            item.flow.ended = Date()
            item.flow.outcome = .closed
            report(item.flow)
        }
    }

    /// The fallback: the chats' processes' connected sockets, compared with the last look's.
    private func scan() {
        var mine = Set<pid_t>(owners.keys)
        mine.remove(getpid())
        for pid in mine {
            for socket in NetSockets.tcp(of: pid) where socket.tcp && !socket.remote.isEmpty && socket.remotePort > 0 {
                let key = AnyHashable(NetSocketKey(pid: pid, socket: socket))
                if seen[key] != nil { seen[key]?.look = look; continue }
                if visits[key] != nil { visits[key] = look; continue }
                guard let (flow, network) = begin(key, pid: pid, remote: socket.remote, port: socket.remotePort, mine: socket.localPort) else { continue }
                seen[key] = Seen(flow: flow, network: network, changed: true, look: look)
            }
        }
        visits = visits.filter { $0.value == look }
        let now = Date()
        for (key, item) in seen where key.base is NetSocketKey && item.look != look {
            var flow = item.flow
            flow.ended = now
            flow.outcome = .closed
            report(flow)
            seen[key] = nil
        }
    }
    private struct NetSocketKey: Hashable {
        var pid: pid_t
        var socket: NetSocket
    }
}

// MARK: NetworkStatistics

/// The private framework behind `nettop`, loaded when it is there. Without a privilege it tells of this account's
/// connections only, which is what the app needs. Every block runs on the queue it was made with.
final class NetStatistics {
    enum Event {
        /// `mine` is the port at this end, 0 when it is not told. `called`: the program's name.
        case described(AnyHashable, pid: pid_t, remote: String, port: Int, mine: Int, called: String?)
        case counted(AnyHashable, received: Int64, sent: Int64)
        case removed(AnyHashable)
    }
    private typealias Raw = UnsafeMutableRawPointer
    private typealias Create = @convention(c) (UnsafeRawPointer?, Raw, Raw) -> Raw?
    private typealias Manager = @convention(c) (Raw) -> Void
    private typealias ManagerBlock = @convention(c) (Raw, Raw?) -> Void
    private typealias SourceBlock = @convention(c) (Raw, Raw) -> Void
    private typealias Source = @convention(c) (Raw) -> Void

    private struct Library {
        let create: Create, addTCP: Manager, destroy: Manager, queryAll: ManagerBlock
        let setDescription: SourceBlock, setCounts: SourceBlock, setRemoved: SourceBlock, describe: Source, counts: Source?
        let pid: String, received: String, sent: String, remote: String, local: String?, called: String?
    }
    private static let library: Library? = {
        guard let handle = dlopen("/System/Library/PrivateFrameworks/NetworkStatistics.framework/NetworkStatistics", RTLD_NOW) else { return nil }
        func function<T>(_ name: String, _ type: T.Type) -> T? { dlsym(handle, name).map { unsafeBitCast($0, to: type) } }
        func key(_ name: String) -> String? { dlsym(handle, name).map { $0.assumingMemoryBound(to: CFString.self).pointee as String } }
        guard let create = function("NStatManagerCreate", Create.self), let addTCP = function("NStatManagerAddAllTCP", Manager.self),
              let destroy = function("NStatManagerDestroy", Manager.self),
              let queryAll = function("NStatManagerQueryAllSources", ManagerBlock.self),
              let setDescription = function("NStatSourceSetDescriptionBlock", SourceBlock.self),
              let setCounts = function("NStatSourceSetCountsBlock", SourceBlock.self),
              let setRemoved = function("NStatSourceSetRemovedBlock", SourceBlock.self),
              let describe = function("NStatSourceQueryDescription", Source.self),
              let pid = key("kNStatSrcKeyPID"), let received = key("kNStatSrcKeyRxBytes"), let sent = key("kNStatSrcKeyTxBytes"),
              let remote = key("kNStatSrcKeyRemote") else { return nil }
        return Library(create: create, addTCP: addTCP, destroy: destroy, queryAll: queryAll, setDescription: setDescription,
                       setCounts: setCounts, setRemoved: setRemoved, describe: describe, counts: function("NStatSourceQueryCounts", Source.self),
                       pid: pid, received: received, sent: sent,
                       remote: remote, local: key("kNStatSrcKeyLocal"), called: key("kNStatSrcKeyProcessName"))
    }()
    static var available: Bool { library != nil }

    private let library: Library
    private let manager: Raw
    private let queue: DispatchQueue
    /// The block that hears of each new source, which the manager keeps for as long as it lives.
    private let added: AnyObject

    /// Starts listening, on `queue`. Nil when the framework or one of its functions is missing.
    init?(queue: DispatchQueue, handle: @escaping (Event) -> Void) {
        guard let library = Self.library else { return nil }
        let onSource: @convention(block) (Raw?, Raw?) -> Void = { source, _ in
            guard let source else { return }
            let key = AnyHashable(UInt(bitPattern: source))
            let described: @convention(block) (CFDictionary?) -> Void = { values in
                guard let values = values as? [String: Any], let pid = (values[library.pid] as? NSNumber)?.int32Value,
                      let data = values[library.remote] as? Data, let (remote, port) = NetSockets.address(data) else { return }
                let mine = library.local.flatMap { values[$0] as? Data }.map(NetSockets.port) ?? 0
                handle(.described(key, pid: pid, remote: remote, port: port, mine: mine, called: library.called.flatMap { values[$0] as? String }))
            }
            let counted: @convention(block) (CFDictionary?) -> Void = { values in
                guard let values = values as? [String: Any] else { return }
                let received = (values[library.received] as? NSNumber)?.int64Value ?? 0
                let sent = (values[library.sent] as? NSNumber)?.int64Value ?? 0
                handle(.counted(key, received: received, sent: sent))
            }
            let removed: @convention(block) () -> Void = { handle(.removed(key)) }
            // The framework copies the blocks it keeps, as every C function that takes a block does.
            let blocks = (unsafeBitCast(described, to: AnyObject.self), unsafeBitCast(counted, to: AnyObject.self),
                          unsafeBitCast(removed, to: AnyObject.self))
            withExtendedLifetime(blocks) {
                library.setDescription(source, Unmanaged.passUnretained(blocks.0).toOpaque())
                library.setCounts(source, Unmanaged.passUnretained(blocks.1).toOpaque())
                library.setRemoved(source, Unmanaged.passUnretained(blocks.2).toOpaque())
                library.describe(source)
            }
        }
        added = unsafeBitCast(onSource, to: AnyObject.self)
        guard let manager = library.create(nil, Unmanaged.passUnretained(queue as AnyObject).toOpaque(),
                                           Unmanaged.passUnretained(added).toOpaque()) else { return nil }
        self.library = library
        self.manager = manager
        self.queue = queue
        // TCP only: what the chats' programs send goes over TCP, and name lookups go through the system's resolver.
        library.addTCP(manager)
    }
    deinit { library.destroy(manager) }

    /// Asks for one connection's counts now, by the key its events carry. Only on the queue, before it is removed.
    func count(_ key: AnyHashable) {
        guard let counts = library.counts, let number = key.base as? UInt, let source = Raw(bitPattern: number) else { return }
        counts(source)
    }
    /// Asks for every connection's counts, which come to the blocks on the queue.
    func query() {
        let done: @convention(block) () -> Void = {}
        let block = unsafeBitCast(done, to: AnyObject.self)
        withExtendedLifetime(block) { library.queryAll(manager, Unmanaged.passUnretained(block).toOpaque()) }
    }
}
