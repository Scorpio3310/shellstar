import Foundation

/// What a model server on this Mac takes of its memory, measured from outside: llama-server and LM Studio say only how large
/// a model's weights are, and most other servers say nothing. The program is the one that listens at the engine's port, with
/// everything it started, as Ollama and vLLM run their models in programs of their own.
///
/// Two counters make the figure, for either alone leaves out most of a model. The kernel's footprint, which Activity Monitor
/// shows as Memory and `footprint` prints, has what the program wrote, compressed or not, and its graphics buffers: the
/// context's cache, and the weights where they were read into such a buffer. It leaves out weights that are mapped from
/// their file, as llama.cpp maps them. Those are counted from the program's regions: the pages of mapped files that are in
/// memory and not written to. Programs that map the same file share its pages, and so it counts once.
actor ServerMeter {
    static let shared = ServerMeter()

    /// A program that listens at a port.
    struct Listener: Equatable, Sendable {
        var entry: ProcessEntry
        /// Bound to the address itself rather than to every address: it is the one that answers there.
        var own: Bool
    }
    /// The files a program has mapped, by volume and number, with the bytes of each that are in memory.
    typealias Mapped = [String: Int]
    struct Reading: Sendable {
        var mapped: Mapped
        var resident: UInt64
        var at: ContinuousClock.Instant
    }

    /// Programs that hand a port on to a server elsewhere, on another computer or in a virtual machine. What they take says
    /// nothing of it. The last ones are the helpers of Docker, Podman, Colima and OrbStack.
    static let forwarders: Set<String> = ["ssh", "sshd", "autossh", "kubectl", "socat", "nginx", "caddy", "haproxy", "cloudflared", "tailscaled", "frpc", "ngrok",
                                          "com.docker.backend", "com.docker.vpnkit", "vpnkit-bridge", "gvproxy", "limactl", "OrbStack Helper"]
    /// A server that takes less holds no model, or is none.
    static let least = 128 << 20

    private struct Found { var port: Int, host: String, leader: ProcessEntry, at: ContinuousClock.Instant }
    private var found: Found?
    private var missed: (port: Int, host: String, at: ContinuousClock.Instant)?
    private var readings: [ProcessEntry: Reading] = [:]
    /// How often every program's sockets were read, and a program's mapped files, for the checks.
    private(set) var searches = 0, walks = 0

    /// The memory of the server at a port of this Mac, in bytes. Nil when nobody listens there, when it belongs to another
    /// account, or when what listens is not the server itself. `weights`: what the engine says its loaded models weigh; a
    /// program that takes less than half of that holds them somewhere else.
    func memory(port: Int, host: String, weights: Int = 0, least: Int = ServerMeter.least) -> Int? {
        let table = ProcessTree.table()
        guard let leader = leader(port, host, table) else { readings = [:]; return nil }
        let members = Self.family(of: leader, in: table), now = ContinuousClock.now
        readings = readings.filter { members.contains($0.key) }
        var total = 0, files: Mapped = [:]
        for member in members {
            guard let usage = Self.usage(member.pid) else {
                // The server itself can't be read: then there is no figure, and not a part of one.
                if member == leader { return nil }
                continue
            }
            total += Int(clamping: usage.footprint)
            if readings[member].map({ Self.moved($0, usage.resident, now) }) ?? true {
                walks += 1
                readings[member] = Reading(mapped: Self.mapped(member.pid), resident: usage.resident, at: now)
            }
            files.merge(readings[member]?.mapped ?? [:], uniquingKeysWith: max)
        }
        total += files.values.reduce(0, +)
        return total >= least && total >= weights / 2 ? total : nil
    }

    /// Whether a program's mapped files are to be looked through again. That walks every page, 8 ms for each gigabyte, while
    /// the footprint costs nothing: so only once its resident memory has changed much, ten seconds after the last look at
    /// the soonest, or a minute after it.
    static func moved(_ before: Reading, _ resident: UInt64, _ now: ContinuousClock.Instant) -> Bool {
        let past = now - before.at, change = max(before.resident, resident) - min(before.resident, resident)
        return past > .seconds(60) || past > .seconds(10) && change > max(64 << 20, before.resident / 32)
    }

    // MARK: The program at a port

    /// The program that listens at the port, kept from one look to the next for as long as it does: only that one's
    /// sockets are read then. Every program's are when it has gone, and now and then, as another may answer there by now.
    private func leader(_ port: Int, _ host: String, _ table: [ProcessEntry]) -> ProcessEntry? {
        let now = ContinuousClock.now
        if let found, found.port == port, found.host == host, now - found.at < .seconds(30), table.contains(found.leader),
           !Self.listening(found.leader, port, host).isEmpty { return found.leader }
        if let missed, missed.port == port, missed.host == host, now - missed.at < .seconds(4) { return nil }
        (found, missed) = (nil, nil)
        searches += 1
        let user = getuid()
        guard let leader = Self.first(table.filter { $0.user == user && !$0.zombie }.flatMap { Self.listening($0, port, host) }, in: table),
              !Self.forwarders.contains(((ProcessTree.executable(of: leader.pid) ?? "") as NSString).lastPathComponent) else {
            missed = (port, host, now)
            return nil
        }
        found = Found(port: port, host: host, leader: leader, at: now)
        return leader
    }

    /// Of the programs that listen at a port, the one that answers: bound to the address itself before one bound to all.
    /// Several with one socket, as a server's workers have it, stand for the program that started them. Nil when two
    /// strangers are left, as one on IPv4 and one on IPv6 for `localhost`: which one answers can't be told.
    static func first(_ listeners: [Listener], in table: [ProcessEntry]) -> ProcessEntry? {
        let own = listeners.filter(\.own)
        var tops: [ProcessEntry] = []
        for entry in (own.isEmpty ? listeners : own).map(\.entry) where !tops.contains(entry) {
            if tops.contains(where: { family(of: $0, in: table).contains(entry) }) { continue }
            let family = family(of: entry, in: table)
            tops.removeAll(where: family.contains)
            tops.append(entry)
        }
        return tops.count == 1 ? tops[0] : nil
    }

    /// The program and everything it started, by who started whom. Never this app.
    static func family(of leader: ProcessEntry, in table: [ProcessEntry]) -> [ProcessEntry] {
        var pids: Set<pid_t> = [leader.pid], grew = true
        while grew {
            grew = false
            for entry in table where entry.pid > 1 && pids.contains(entry.parent) && pids.insert(entry.pid).inserted { grew = true }
        }
        let own = getpid()
        return table.filter { pids.contains($0.pid) && $0.pid != own && !$0.zombie }
    }

    /// The sockets of a program that listen at a port for an address of this Mac: `127.0.0.1`, `::1` or `localhost`.
    /// Empty for a program that may not be read.
    static func listening(_ entry: ProcessEntry, _ port: Int, _ host: String) -> [Listener] {
        let stride = MemoryLayout<proc_fdinfo>.stride, needed = proc_pidinfo(entry.pid, PROC_PIDLISTFDS, 0, nil, 0)
        guard needed > 0 else { return [] }
        var list = [proc_fdinfo](repeating: proc_fdinfo(), count: Int(needed) / stride + 16)
        let filled = proc_pidinfo(entry.pid, PROC_PIDLISTFDS, 0, &list, Int32(list.count * stride))
        guard filled > 0 else { return [] }
        let six = host.contains("::1"), four = host == "127.0.0.1", size = Int32(MemoryLayout<socket_fdinfo>.size)
        var result: [Listener] = []
        for item in list.prefix(Int(filled) / stride) where item.proc_fdtype == UInt32(PROX_FDTYPE_SOCKET) {
            var info = socket_fdinfo()
            guard proc_pidfdinfo(entry.pid, item.proc_fd, PROC_PIDFDSOCKETINFO, &info, size) == size,
                  info.psi.soi_kind == Int32(SOCKINFO_TCP), info.psi.soi_proto.pri_tcp.tcpsi_state == Int32(TSI_S_LISTEN) else { continue }
            let socket = info.psi.soi_proto.pri_tcp.tcpsi_ini
            guard Int(UInt16(bigEndian: UInt16(truncatingIfNeeded: socket.insi_lport))) == port else { continue }
            let takesFour = socket.insi_vflag & UInt8(INI_IPV4) != 0, takesSix = socket.insi_vflag & UInt8(INI_IPV6) != 0
            if takesFour, !takesSix {
                let address = UInt32(bigEndian: socket.insi_laddr.ina_46.i46a_addr4.s_addr)
                guard !six, address == 0 || address == INADDR_LOOPBACK else { continue }
                result.append(Listener(entry: entry, own: address != 0))
            } else {
                // One bound to every IPv6 address takes IPv4 too, unless it says it doesn't.
                let bytes = withUnsafeBytes(of: socket.insi_laddr.ina_6) { Array($0) }
                let every = bytes.allSatisfy { $0 == 0 }, loop = bytes.dropLast().allSatisfy { $0 == 0 } && bytes.last == 1
                guard every ? !four || takesFour : loop && !four else { continue }
                result.append(Listener(entry: entry, own: !every))
            }
        }
        return result
    }

    // MARK: What one program takes

    /// The footprint of a program and its resident memory. Nil for one that has gone or that may not be read.
    static func usage(_ pid: pid_t) -> (footprint: UInt64, resident: UInt64)? {
        var info = rusage_info_v4()
        let result = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) { proc_pid_rusage(pid, RUSAGE_INFO_V4, $0) }
        }
        return result == 0 ? (info.ri_phys_footprint, info.ri_resident_size) : nil
    }

    /// The bytes that are in memory of each file a program has mapped, without the pages it wrote to, which its footprint has.
    /// They are all of the file's pages that memory holds, where `vmmap` counts those that the program itself has touched.
    /// Its own code and its libraries are left out, which are no model, and which other programs may have mapped as well.
    static func mapped(_ pid: pid_t) -> Mapped {
        var files: Mapped = [:], code: Set<String> = [], address: UInt64 = 0, info = proc_regionwithpathinfo()
        let size = Int32(MemoryLayout<proc_regionwithpathinfo>.size), page = Int(getpagesize())
        // Far more regions than any program has: a map that changes meanwhile can't hold the look for ever.
        for _ in 0 ..< 200_000 {
            guard proc_pidinfo(pid, PROC_PIDREGIONPATHINFO, address, &info, size) == size else { break }
            let region = info.prp_prinfo, next = region.pri_address + region.pri_size
            guard next > address else { break }
            address = next
            let file = info.prp_vip.vip_vi.vi_stat
            guard file.vst_ino != 0 else { continue }
            let name = "\(file.vst_dev) \(file.vst_ino)"
            if region.pri_protection & UInt32(VM_PROT_EXECUTE) != 0 { code.insert(name) }
            guard region.pri_pages_resident > region.pri_pages_dirtied else { continue }
            // One file mapped twice has its pages in memory once.
            let whole = (Int(clamping: file.vst_size) + page - 1) / page * page
            files[name] = min(whole, files[name, default: 0] + Int(region.pri_pages_resident - region.pri_pages_dirtied) * page)
        }
        return files.filter { !code.contains($0.key) }
    }
}

/// What a server was found to take, by the engine's identity.
struct ServerWeight: Equatable, Sendable {
    var engine: String
    var bytes: Int
}

extension Engine {
    /// Where this engine's server listens on this Mac, for a look at its program. Nil for oMLX, which says what its models
    /// take and may take, and for a server on another computer.
    var listens: (port: Int, host: String)? {
        guard kind != .omlx, local, let port = port() else { return nil }
        let host = (self as? OllamaEngine)?.base.host ?? (self as? SplashEngine)?.base.host ?? (self as? EndpointEngine)?.settings.address?.host
        return host.map { (port, $0.lowercased()) }
    }
}

extension PickerState {
    /// The engine whose server the bar has a figure of: the shown chat's, which may be another than the window's. Nil while
    /// no bar shows a model's memory where it can be seen.
    var weighed: (any Engine)? {
        guard statusBar, attended, onScreen, statusItems.contains(.modelMemory), let chat = terminals.shown, statusBar(under: chat) else { return nil }
        let engine = chat.engine ?? engine
        return engine.listens == nil ? nil : engine
    }
    /// Reads what the server of the shown chat's engine takes. What was known of another one is dropped at once.
    func weigh() async {
        guard let asked = weighed else {
            if server != nil { server = nil }
            return
        }
        if server != nil, server?.engine != asked.identity { server = nil }
        let weights = asked.identity == engine.identity ? catalog.models.compactMap { $0.loaded && !$0.cloud ? $0.size : nil }.reduce(0, +) : 0
        let bytes = await services.server(asked, weights)
        guard asked.identity == weighed?.identity else { return }
        // One that reads the same is not handed on, or the bar would be drawn again each second for nothing.
        if server.map({ Catalog.bytes($0.bytes) }) != bytes.map(Catalog.bytes) { server = bytes.map { ServerWeight(engine: asked.identity, bytes: $0) } }
    }
}
