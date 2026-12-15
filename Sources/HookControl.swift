import CryptoKit
import Foundation

/// The app's end of the hooks' socket. A connection brings one report and gets "ok" back, or the question of the
/// app's own launcher for the key of the engine its chat runs on, and gets the key back (see `HookAsk`). Either is
/// taken from this user's processes only, and only from one that descends from a chat's shell in the window: the
/// report, or the key, is that chat's, whatever the line itself says. The rest is dropped without an answer.
@MainActor final class HookControl {
    let socket: URL
    private let leaders: @MainActor () -> [BrowserControl.Shell]
    private let deliver: @MainActor (HookReport, UUID, UInt64) -> Void
    /// The key of the engine a chat runs on: the custom endpoint's, as it was when the chat started. Nil for a chat
    /// on another engine.
    private let keys: @MainActor (UUID) -> String?

    private var listener: Int32 = -1
    private var acceptor: DispatchSourceRead?
    private var paused = false
    /// The socket file this control made, so that `stop` never removes one that came later.
    private var bound: (device: dev_t, inode: ino_t)?
    private var pool: HookPool?

    /// The most connections at once. A hook's connection lasts a few milliseconds; more at once are refused.
    nonisolated static let connections = 32
    /// How long a connection may take to say its line.
    nonisolated static let patience = 3.0

    init(socket: URL, chats: @escaping @MainActor () -> [OpenChat]) {
        self.socket = socket
        leaders = { chats().compactMap { chat in chat.process.map { BrowserControl.Shell(id: chat.id, pid: $0.pid, started: $0.started) } } }
        deliver = { report, id, started in chats().first { $0.id == id }?.hookReported(report, started: started) }
        keys = { id in (chats().first { $0.id == id }?.engine as? EndpointEngine)?.key }
    }
    /// Chats as their ids and their shells' numbers. For the checks, which have processes to stand for chats.
    init(socket: URL, leaders: @escaping @MainActor () -> [(id: UUID, leader: pid_t)],
         deliver: @escaping @MainActor (HookReport, UUID, UInt64) -> Void, keys: @escaping @MainActor (UUID) -> String? = { _ in nil }) {
        self.socket = socket
        self.leaders = { leaders().map { BrowserControl.Shell(id: $0.id, pid: $0.leader, started: nil) } }
        self.deliver = deliver
        self.keys = keys
    }
    isolated deinit { stop() }

    /// Starts the socket in the app's folder and tells new chats of it, with the helper. Nil when either is not
    /// there: the chats then start as they did before there were hooks.
    static func start(store: Store, helper: String, chats: @escaping @MainActor () -> [OpenChat]) -> HookControl? {
        HookWiring.activate(nil)
        guard fm.isExecutableFile(atPath: helper) else { return nil }
        let files = store.file("hooks")
        let control = HookControl(socket: socket(in: store), chats: chats)
        do {
            try BrowserHub.guarded(store.dir)
            try BrowserHub.guarded(files)
            try BrowserHub.guarded(control.socket.deletingLastPathComponent())
            try control.start()
        } catch {
            return nil
        }
        HookWiring.activate(HookWiring.Setup(helper: helper, socket: control.socket.path, files: files.path))
        return control
    }
    /// In the configuration folder, or in a short folder of the temporary directory when that path is too long for a socket.
    nonisolated static func socket(in store: Store) -> URL {
        let standard = store.file(HookWire.socketName)
        if standard.path.utf8.count <= 103 { return standard }
        let digest = SHA256.hash(data: Data(store.dir.standardizedFileURL.path.utf8))
        let tag = digest.prefix(6).map { String(format: "%02x", $0) }.joined()
        let short = FileManager.default.temporaryDirectory.appendingPathComponent("shellstar-hooks-\(tag)", isDirectory: true)
            .appendingPathComponent(HookWire.socketName)
        if short.path.utf8.count <= 103 { return short }
        return URL(fileURLWithPath: "/tmp/shellstar-hooks-\(getuid())-\(tag)", isDirectory: true).appendingPathComponent(HookWire.socketName)
    }

    /// Binds the socket (mode 0600, a stale file from an earlier run replaced) and starts accepting.
    func start() throws {
        guard acceptor == nil else { return }
        let path = socket.path
        let bytes = Array(path.utf8)
        var address = sockaddr_un()
        guard !bytes.isEmpty, bytes.count < MemoryLayout.size(ofValue: address.sun_path) else { throw BrowserControlError.longPath(path) }
        address.sun_len = UInt8(MemoryLayout<sockaddr_un>.size)
        address.sun_family = sa_family_t(AF_UNIX)
        withUnsafeMutableBytes(of: &address.sun_path) { $0.copyBytes(from: bytes) }
        try Self.clear(path, address: address)

        let descriptor = Darwin.socket(AF_UNIX, SOCK_STREAM, 0)
        guard descriptor >= 0 else { throw BrowserControlError.system("socket", errno) }
        // At once, and on the thread where the terminal forks the chats' shells: a shell must not inherit it.
        guard BrowserControl.closeOnExec(descriptor), BrowserControl.nonBlocking(descriptor) else {
            Darwin.close(descriptor)
            throw BrowserControlError.system("fcntl", errno)
        }
        // Made by bind with this mask, the file is never open to anyone else, not even for a moment.
        let mask = umask(0o177)
        let done = withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { bind(descriptor, $0, socklen_t(MemoryLayout<sockaddr_un>.size)) }
        }
        let failure = errno
        umask(mask)
        guard done == 0 else {
            Darwin.close(descriptor)
            throw failure == EADDRINUSE ? BrowserControlError.inUse(path) : BrowserControlError.system("bind", failure)
        }
        var info = stat()
        guard lstat(path, &info) == 0, info.st_mode & S_IFMT == S_IFSOCK, info.st_uid == geteuid(),
              info.st_mode & 0o777 == 0o600 || fchmodat(AT_FDCWD, path, 0o600, AT_SYMLINK_NOFOLLOW) == 0,
              listen(descriptor, SOMAXCONN) == 0 else {
            Darwin.close(descriptor)
            unlink(path)
            throw BrowserControlError.notSocket(path)
        }
        bound = (info.st_dev, info.st_ino)
        listener = descriptor
        pool = HookPool { [weak self] line, peer in await HookControl.receive(line, from: peer, control: self) }
        let acceptor = DispatchSource.makeReadSource(fileDescriptor: descriptor, queue: .main)
        acceptor.setEventHandler { [weak self] in MainActor.assumeIsolated { self?.acceptWaiting() } }
        acceptor.setCancelHandler { Darwin.close(descriptor) }
        self.acceptor = acceptor
        acceptor.activate()
    }

    /// Stops accepting, ends every connection, removes the socket file, and new chats get no hooks.
    func stop() {
        guard let acceptor else { return }
        HookWiring.activate(nil)
        if paused { acceptor.resume(); paused = false }
        acceptor.cancel()
        self.acceptor = nil
        listener = -1
        pool?.shutdown()
        pool = nil
        var info = stat()
        if let bound, lstat(socket.path, &info) == 0, info.st_dev == bound.device, info.st_ino == bound.inode {
            unlink(socket.path)
        }
        bound = nil
    }

    /// One line as a report. Nil for anything else: not JSON, another version, or a report with nothing in it.
    nonisolated static func parse(_ line: [UInt8]) -> HookReport? {
        guard line.count <= HookWire.lineLimit, let report = try? JSONDecoder().decode(HookReport.self, from: Data(line)),
              report.version == HookWire.version, !report.empty else { return nil }
        return report
    }

    /// Nothing there, or a socket of this user's that nobody listens on any more.
    private nonisolated static func clear(_ path: String, address: sockaddr_un) throws {
        var info = stat()
        guard lstat(path, &info) == 0 else {
            if errno == ENOENT { return }
            throw BrowserControlError.system("lstat", errno)
        }
        guard info.st_mode & S_IFMT == S_IFSOCK, info.st_uid == geteuid() else { throw BrowserControlError.notSocket(path) }
        let probe = Darwin.socket(AF_UNIX, SOCK_STREAM, 0)
        if probe >= 0 {
            defer { Darwin.close(probe) }
            var address = address
            _ = BrowserControl.nonBlocking(probe)
            let done = withUnsafePointer(to: &address) {
                $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { connect(probe, $0, socklen_t(MemoryLayout<sockaddr_un>.size)) }
            }
            if done == 0 || [EAGAIN, EINPROGRESS, EALREADY, EISCONN].contains(errno) { throw BrowserControlError.inUse(path) }
        }
        guard unlink(path) == 0 || errno == ENOENT else { throw BrowserControlError.system("unlink", errno) }
    }

    /// Takes every connection that waits, close-on-exec before any shell can inherit it.
    private func acceptWaiting() {
        guard let acceptor, let pool, !paused else { return }
        for _ in 0 ..< 64 {
            let descriptor = Darwin.accept(listener, nil, nil)
            guard descriptor < 0 else {
                let accepted = mach_absolute_time()
                guard BrowserControl.closeOnExec(descriptor) else { Darwin.close(descriptor); continue }
                pool.adopt(descriptor, accepted: accepted)
                continue
            }
            switch errno {
            case EINTR, ECONNABORTED, EPROTO: continue
            case EMFILE, ENFILE, ENOBUFS, ENOMEM:
                paused = true
                acceptor.suspend()
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { [weak self] in
                    MainActor.assumeIsolated {
                        guard let self, self.paused, let acceptor = self.acceptor else { return }
                        self.paused = false
                        acceptor.resume()
                    }
                }
                return
            default: return
            }
        }
    }

    /// Reads the line and the process table away from the main actor, and finds the chat on it. The answer, or nil
    /// for none.
    @concurrent private nonisolated static func receive(_ line: [UInt8], from peer: HookPeer, control: HookControl?) async -> [UInt8]? {
        guard let control else { return nil }
        let asked = HookAsk.parse(line)
        let report = asked ? nil : parse(line)
        guard asked || report != nil else { return nil }
        let table = ProcessTree.table()
        // Asked after the table was read: a process that started before the connection and runs now, ran then.
        guard let pid = peer.pid, let started = begun(pid), started <= peer.accepted else { return nil }
        if asked { return await control.key(for: pid, table: table) }
        guard let report, await control.take(report, from: pid, started: started, table: table) else { return nil }
        return Array("ok\n".utf8)
    }
    private func take(_ report: HookReport, from pid: pid_t, started: UInt64, table: [ProcessEntry]) -> Bool {
        guard pool != nil,
              let id = BrowserControl.chat(owning: pid, leaders: BrowserControl.living(leaders(), in: table), table: table) else { return false }
        deliver(report, id, started)
        return true
    }
    /// The key as a line, for a process in a chat on the custom endpoint.
    private func key(for pid: pid_t, table: [ProcessEntry]) -> [UInt8]? {
        guard pool != nil, let id = BrowserControl.chat(owning: pid, leaders: BrowserControl.living(leaders(), in: table), table: table),
              let key = keys(id), let line = try? JSONEncoder().encode(HookAsk.Answer(key: key)) else { return nil }
        return Array(line) + [10]
    }
    /// When a process started, in mach absolute time. For a hook that is when the harness started it, which puts
    /// reports in the order of the harness's events.
    nonisolated static func begun(_ pid: pid_t) -> UInt64? {
        var info = rusage_info_v2()
        let found = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) { proc_pid_rusage(pid, RUSAGE_INFO_V2, $0) }
        }
        return found == 0 ? info.ri_proc_start_abstime : nil
    }
}

/// Who connected, as far as the kernel says, and when the connection was taken (mach absolute time).
private struct HookPeer: Sendable {
    let pid: pid_t?
    let accepted: UInt64
}

/// The connections, on one serial queue off the main actor. Each is read until its line has come, then answered
/// and closed. One that says nothing in time, or more than a line, is closed without an answer.
private final class HookPool: @unchecked Sendable {
    let queue = DispatchQueue(label: "shellstar.hooks", qos: .userInitiated)
    let receive: @Sendable ([UInt8], HookPeer) async -> [UInt8]?
    private var open: [ObjectIdentifier: HookConnection] = [:]
    private var closed = false

    init(receive: @escaping @Sendable ([UInt8], HookPeer) async -> [UInt8]?) { self.receive = receive }

    func adopt(_ descriptor: Int32, accepted: UInt64) {
        queue.async { self.take(descriptor, accepted: accepted) }
    }
    func shutdown() {
        queue.async {
            self.closed = true
            let all = self.open.values
            self.open = [:]
            for connection in all { connection.close() }
        }
    }
    func gone(_ connection: HookConnection) { open[ObjectIdentifier(connection)] = nil }

    private func take(_ descriptor: Int32, accepted: UInt64) {
        // Only this user's processes. The file's mode already keeps others out; root is not let in either.
        var uid: uid_t = 0, gid: gid_t = 0
        guard !closed, open.count < HookControl.connections, BrowserControl.nonBlocking(descriptor), BrowserControl.noSignal(descriptor),
              getpeereid(descriptor, &uid, &gid) == 0, uid == geteuid() else {
            Darwin.close(descriptor)
            return
        }
        let connection = HookConnection(descriptor, peer: HookPeer(pid: BrowserControl.peer(of: descriptor), accepted: accepted), pool: self)
        open[ObjectIdentifier(connection)] = connection
        connection.start()
    }
}

/// One hook's connection. Everything here happens on the pool's queue.
private final class HookConnection: @unchecked Sendable {
    private let descriptor: Int32
    private let peer: HookPeer
    private weak var pool: HookPool?
    private let queue: DispatchQueue
    private var source: DispatchSourceRead?
    private var input: [UInt8] = []
    /// The line has come, or the connection is over: nothing more is read.
    private var done = false
    private var suspended = false

    init(_ descriptor: Int32, peer: HookPeer, pool: HookPool) {
        self.descriptor = descriptor
        self.peer = peer
        self.pool = pool
        queue = pool.queue
    }

    func start() {
        let source = DispatchSource.makeReadSource(fileDescriptor: descriptor, queue: queue)
        source.setEventHandler { [weak self] in self?.readable() }
        let descriptor = descriptor
        source.setCancelHandler { Darwin.close(descriptor) }
        self.source = source
        source.activate()
        queue.asyncAfter(deadline: .now() + HookControl.patience) { [weak self] in
            guard let self, !self.done else { return }
            self.close()
        }
    }
    func close() {
        done = true
        guard let source else { return }
        self.source = nil
        // A suspended source never runs its cancel handler, and that is what closes the descriptor.
        if suspended { source.resume(); suspended = false }
        source.cancel()
        pool?.gone(self)
    }

    private func readable() {
        guard !done, let source else { return }
        var buffer = [UInt8](repeating: 0, count: 4096)
        let count = Darwin.read(descriptor, &buffer, buffer.count)
        if count < 0 && (errno == EINTR || errno == EAGAIN) { return }
        if count > 0 { input += buffer[..<count] }
        let end = input.firstIndex(of: 10)
        guard end != nil || count <= 0 || input.count > HookWire.lineLimit else { return }
        done = true
        guard let end, end <= HookWire.lineLimit, let pool else { close(); return }
        // Nothing more is read while the report is with the app. The connection stays, so that the sender is still
        // there to be found among the chats' processes.
        source.suspend()
        suspended = true
        let line = Array(input[..<end]), peer = peer, receive = pool.receive
        Task { [weak self] in
            let answer = await receive(line, peer)
            guard let self else { return }
            self.queue.async {
                if let answer, self.source != nil {
                    _ = answer.withUnsafeBufferPointer { Darwin.write(self.descriptor, $0.baseAddress, $0.count) }
                }
                self.close()
            }
        }
    }
}

/// The app's own launcher, `--run endpoint launch …` in a chat's shell, asks the app for the custom endpoint's key
/// here rather than reading the Keychain itself: a launcher that anyone can start would hand the key to any program
/// called by a harness's name. The app answers only a process in one of its chats on the endpoint.
enum HookAsk {
    /// The question, a line of its own.
    static let line = #"{"version":1,"ask":"key"}"#
    struct Question: Codable { var version: Int; var ask: String }
    struct Answer: Codable { var key: String }

    nonisolated static func parse(_ line: [UInt8]) -> Bool {
        guard line.count <= 64, let question = try? JSONDecoder().decode(Question.self, from: Data(line)) else { return false }
        return question.version == HookWire.version && question.ask == "key"
    }

    /// The key from the app that listens on `socket`. Nil when none answers, as when the app does not run or the asker
    /// is not in one of its chats on the endpoint. Blocks for at most `within` seconds.
    nonisolated static func key(socket: URL, within seconds: Int = 5) -> String? {
        let bytes = Array(socket.path.utf8)
        var address = sockaddr_un()
        guard !bytes.isEmpty, bytes.count < MemoryLayout.size(ofValue: address.sun_path) else { return nil }
        address.sun_len = UInt8(MemoryLayout<sockaddr_un>.size)
        address.sun_family = sa_family_t(AF_UNIX)
        withUnsafeMutableBytes(of: &address.sun_path) { $0.copyBytes(from: bytes) }
        let descriptor = Darwin.socket(AF_UNIX, SOCK_STREAM, 0)
        guard descriptor >= 0 else { return nil }
        defer { Darwin.close(descriptor) }
        _ = BrowserControl.noSignal(descriptor)
        var wait = timeval(tv_sec: seconds, tv_usec: 0)
        setsockopt(descriptor, SOL_SOCKET, SO_RCVTIMEO, &wait, socklen_t(MemoryLayout<timeval>.size))
        setsockopt(descriptor, SOL_SOCKET, SO_SNDTIMEO, &wait, socklen_t(MemoryLayout<timeval>.size))
        let connected = withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { Darwin.connect(descriptor, $0, socklen_t(MemoryLayout<sockaddr_un>.size)) }
        }
        let question = Array(line.utf8) + [10]
        guard connected == 0, question.withUnsafeBufferPointer({ Darwin.write(descriptor, $0.baseAddress, $0.count) }) == question.count
        else { return nil }
        var input: [UInt8] = [], buffer = [UInt8](repeating: 0, count: 4096)
        while input.count <= HookWire.lineLimit, !input.contains(10) {
            let count = Darwin.read(descriptor, &buffer, buffer.count)
            if count < 0 && errno == EINTR { continue }
            guard count > 0 else { break }
            input += buffer[..<count]
        }
        guard let end = input.firstIndex(of: 10),
              let answer = try? JSONDecoder().decode(Answer.self, from: Data(input[..<end])) else { return nil }
        return answer.key
    }
}
