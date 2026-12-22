import Foundation

/// The app's end of the helper's socket. It accepts connections from this user's processes only, works out
/// from the connecting process which chat in the window it belongs to, and hands each request to the hub.
@MainActor final class BrowserControl {
    let socket: URL
    /// The chats' shells, read again for every request.
    private let leaders: @MainActor () -> [Shell]
    /// The hub, for a chat known by its id. Nil when that chat is no longer in the window.
    private let serve: @MainActor (BrowserRequest, UUID) async -> BrowserReply?
    /// Whether a process is a gateway of Hermes Agent's, where Hermes runs its chats' commands. Asked off the main actor.
    nonisolated let gateway: @Sendable (ProcessEntry) -> Bool

    private var listener: Int32 = -1
    private var acceptor: DispatchSourceRead?
    /// Accepting waits a moment after the process ran out of descriptors.
    private var paused = false
    /// The socket file this control made, so that `stop` never removes one that came later.
    private var bound: (device: dev_t, inode: ino_t)?
    private var pool: Pool?

    /// The most connections at once; a connection beyond them is closed as it comes. A helper keeps one per
    /// harness, so this is far more than the window has chats, and it leaves most of an app's descriptors
    /// (often 256) to its terminals and web views.
    nonisolated static let connections = 64

    /// A chat's shell. `started` tells it from a later process with the same number, where it is known.
    struct Shell: Sendable {
        let id: UUID
        let pid: pid_t
        let started: Int64?
        /// The pass its commands carry when they run outside its shell: a Hermes Agent chat's. Nil for every other.
        var pass: String? = nil
        /// The conversation of a Hermes Agent chat by the id Hermes gave it: in the Chat view, and in a terminal that resumed one.
        var session: String? = nil
        /// The pass that conversation had in the Chat view, now that it goes on in the terminal (see `OpenChat.formerPass`).
        var former: String? = nil
    }
    /// Which chat a request is for.
    enum Route: Equatable, Sendable {
        case chat(UUID)
        case none
    }

    init(socket: URL, chats: @escaping @MainActor () -> [OpenChat],
         perform: @escaping @MainActor (BrowserRequest, OpenChat) async -> BrowserReply) {
        self.socket = socket
        leaders = {
            chats().compactMap { chat in
                chat.process.map {
                    Shell(id: chat.id, pid: $0.pid, started: $0.started, pass: chat.browserPass?.code,
                          session: chat.tool == HermesBrowser.tool ? chat.conversation?.session ?? chat.session : nil, former: chat.formerPass)
                }
            }
        }
        serve = { request, id in
            guard let chat = chats().first(where: { $0.id == id }) else { return nil }
            return await perform(request, chat)
        }
        gateway = { HermesBrowser.gateway($0) }
    }
    /// Chats as their ids and their shells' numbers, and the hub as a function of the id. For the checks,
    /// which have processes to stand for chats but no terminals. `passes` gives a chat its pass, by its id, and
    /// `gateway` says which processes stand for Hermes's gateway.
    init(socket: URL, leaders: @escaping @MainActor () -> [(id: UUID, leader: pid_t)],
         passes: @escaping @MainActor () -> [UUID: String] = { [:] }, sessions: @escaping @MainActor () -> [UUID: String] = { [:] },
         gateway: @escaping @Sendable (ProcessEntry) -> Bool = { _ in false },
         perform: @escaping @MainActor (BrowserRequest, UUID) async -> BrowserReply) {
        self.socket = socket
        self.leaders = {
            let given = passes(), named = sessions()
            return leaders().map { Shell(id: $0.id, pid: $0.leader, started: nil, pass: given[$0.id], session: named[$0.id]) }
        }
        serve = { request, id in await perform(request, id) }
        self.gateway = gateway
    }
    isolated deinit { stop() }

    /// Binds the socket (mode 0600, a stale file from an earlier run replaced) and starts accepting.
    func start() throws {
        guard acceptor == nil else { return }
        let path = socket.path
        var address = try Self.address(path)
        try Self.check(folder: socket.deletingLastPathComponent().path)
        try Self.clear(path, address: address)

        let descriptor = Darwin.socket(AF_UNIX, SOCK_STREAM, 0)
        guard descriptor >= 0 else { throw BrowserControlError.system("socket", errno) }
        // At once, and on the thread where the terminal forks the chats' shells: a shell that inherited
        // the listening socket could accept other chats' connections and answer in the app's name.
        guard Self.closeOnExec(descriptor), Self.nonBlocking(descriptor) else {
            let failure = errno
            Darwin.close(descriptor)
            throw BrowserControlError.system("fcntl", failure)
        }
        // The file is made by bind. With this mask it is never readable or writable by anyone else, not
        // even for a moment, and connecting to a Unix socket takes write permission on its file.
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
        guard lstat(path, &info) == 0, info.st_mode & S_IFMT == S_IFSOCK, info.st_uid == geteuid() else {
            Darwin.close(descriptor)
            throw BrowserControlError.notSocket(path)
        }
        // The mask is the process's, and another thread may have set its own in the meantime.
        guard info.st_mode & 0o777 == 0o600 || fchmodat(AT_FDCWD, path, 0o600, AT_SYMLINK_NOFOLLOW) == 0 else {
            let failure = errno
            Darwin.close(descriptor)
            unlink(path)
            throw BrowserControlError.system("chmod", failure)
        }
        guard listen(descriptor, SOMAXCONN) == 0 else {
            let failure = errno
            Darwin.close(descriptor)
            unlink(path)
            throw BrowserControlError.system("listen", failure)
        }
        bound = (info.st_dev, info.st_ino)
        listener = descriptor
        pool = Pool { [weak self] line, peer in await BrowserControl.respond(to: line, from: peer, control: self) }
        let acceptor = DispatchSource.makeReadSource(fileDescriptor: descriptor, queue: .main)
        acceptor.setEventHandler { [weak self] in MainActor.assumeIsolated { self?.acceptWaiting() } }
        acceptor.setCancelHandler { Darwin.close(descriptor) }
        self.acceptor = acceptor
        acceptor.activate()
    }

    /// Stops accepting, ends every connection and removes the socket file.
    func stop() {
        guard let acceptor else { return }
        // A suspended source never runs its cancel handler, and that is what closes the socket.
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

    /// The chat whose shell the process descends from, by walking up the parents in `table`.
    nonisolated static func chat(owning pid: pid_t, leaders: [(id: UUID, leader: pid_t)], table: [ProcessEntry]) -> UUID? {
        guard pid > 1 else { return nil }
        var shells: [pid_t: UUID] = [:], twice: Set<pid_t> = []
        for (id, leader) in leaders where leader > 1 {
            if let other = shells[leader], other != id { twice.insert(leader) }
            shells[leader] = id
        }
        // A number two chats claim says nothing about either of them.
        for leader in twice { shells[leader] = nil }
        guard !shells.isEmpty else { return nil }
        var parents: [pid_t: pid_t] = [:]
        for entry in table where !entry.zombie { parents[entry.pid] = entry.parent }
        guard parents[pid] != nil else { return nil }
        var current = pid
        // The kernel's parents make no loops. A table that did would still end here.
        for _ in 0 ... parents.count {
            if let id = shells[current] { return id }
            guard let parent = parents[current], parent > 1 else { return nil }
            current = parent
        }
        return nil
    }
    /// The process at the other end of a connected Unix socket.
    nonisolated static func peer(of descriptor: Int32) -> pid_t? {
        var pid: pid_t = 0
        var size = socklen_t(MemoryLayout<pid_t>.size)
        guard descriptor >= 0, getsockopt(descriptor, SOL_LOCAL, LOCAL_PEERPID, &pid, &size) == 0,
              size == socklen_t(MemoryLayout<pid_t>.size), pid > 0 else { return nil }
        return pid
    }

    /// The shells that still run as the table has them. One whose number now belongs to a later process is left out.
    nonisolated static func living(_ shells: [Shell], in table: [ProcessEntry]) -> [(id: UUID, leader: pid_t)] {
        alive(shells, in: table).map { ($0.id, $0.pid) }
    }
    nonisolated static func alive(_ shells: [Shell], in table: [ProcessEntry]) -> [Shell] {
        shells.filter { shell in
            table.contains { $0.pid == shell.pid && !$0.zombie && (shell.started == nil || $0.started == shell.started) }
        }
    }
    /// The chat a request is for. The process that sent it decides: a process below a chat's shell is that chat's,
    /// whatever pass it carries. Hermes Agent runs its chats' commands in a gateway of its own, which launchd started,
    /// so they are outside every chat and carry their chat's pass instead. A pass counts only for a process outside
    /// every chat that is `served`: its parents lead up to such a gateway. Then it names the one living chat that was
    /// given it. A process whose number is not known names no chat, whatever it carries: the pass alone never decides.
    /// A command of a session in the Chat view says which session it is of, and that goes before the pass: Hermes gives
    /// such a session the `PATH` of its gateway, which is the one of the chat that started it, with that chat's pass.
    nonisolated static func route(_ pid: pid_t?, pass: String?, session: String? = nil, served: Bool, shells: [Shell], table: [ProcessEntry]) -> Route {
        guard let pid else { return .none }
        let living = alive(shells, in: table)
        if let id = chat(owning: pid, leaders: living.map { ($0.id, $0.pid) }, table: table) { return .chat(id) }
        guard served else { return .none }
        if let session, !session.isEmpty {
            let named = Set(living.filter { $0.pid > 1 && $0.session == session }.map(\.id))
            if named.count == 1, let id = named.first { return .chat(id) }
        }
        guard let pass, !pass.isEmpty else { return .none }
        // A pass is made at random for one chat. Should two chats ever have the same, it names neither.
        let given = Set(living.filter { $0.pid > 1 && ($0.pass == pass || $0.former == pass) }.map(\.id))
        guard given.count == 1, let id = given.first else { return .none }
        return .chat(id)
    }
    /// Whether a process descends from a gateway of Hermes Agent's: one of its parents, walked up in `table`, is one.
    /// Not the process itself, and not when it or a parent on the way is not in the table: then nothing is known of
    /// where it came from, as of a process that has gone. One that launchd took over when its parent ended has
    /// launchd for its parent, and is served by nothing.
    nonisolated static func served(_ pid: pid_t, table: [ProcessEntry], gateway: (ProcessEntry) -> Bool) -> Bool {
        var entries: [pid_t: ProcessEntry] = [:]
        for entry in table where !entry.zombie { entries[entry.pid] = entry }
        guard pid > 1, var current = entries[pid]?.parent else { return false }
        // The kernel's parents make no loops. A table that did would still end here.
        for _ in 0 ... entries.count {
            guard current > 1, let entry = entries[current] else { return false }
            if gateway(entry) { return true }
            current = entry.parent
        }
        return false
    }
    /// Whether the process with this number started before the connection came in. If it did and still runs,
    /// it is the one that connected, and not a later process that got the number of one that has gone.
    nonisolated static func started(_ pid: pid_t, before accepted: UInt64) -> Bool {
        var info = rusage_info_v2()
        let found = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) { proc_pid_rusage(pid, RUSAGE_INFO_V2, $0) }
        }
        return found == 0 && info.ri_proc_start_abstime <= accepted
    }

    /// A request that cannot be served as it came, with the reply that says why.
    struct Rejection: Error, Sendable {
        let reply: BrowserReply
    }
    /// One line of the wire as a request. Fields a request leaves out get their defaults, and unknown ones are
    /// ignored. A request from another version of the protocol is told so before anything else is read from it.
    nonisolated static func parse(_ line: Data) -> Result<BrowserRequest, Rejection> {
        func reject(_ id: Int, _ error: BrowserFailure, _ text: String) -> Result<BrowserRequest, Rejection> {
            .failure(Rejection(reply: .failure(id, error, text)))
        }
        let decoder = JSONDecoder()
        guard let head = try? decoder.decode(Head.self, from: line) else {
            return reject(0, .badRequest, "The request is not a JSON object on one line.")
        }
        let id = head.id ?? 0
        if let version = head.version, version != BrowserWire.version {
            return reject(id, .version, "This shellstar-browser speaks version \(version) of the browser's protocol and \(appName) "
                          + "speaks version \(BrowserWire.version). Start the chat again from \(appName)'s window to get the matching helper.")
        }
        let body: Body
        do { body = try decoder.decode(Body.self, from: line) } catch { return reject(id, .badRequest, describe(error)) }
        let commands = BrowserCommand.allCases.map(\.rawValue).joined(separator: ", ")
        guard let name = body.command else { return reject(id, .badRequest, "The request names no command. The commands: \(commands).") }
        guard let command = BrowserCommand(rawValue: name) else {
            return reject(id, .badRequest, "There is no command \"\(shown(name))\". The commands: \(commands).")
        }
        return .success(BrowserRequest(version: body.version ?? BrowserWire.version, id: body.id ?? 0, command: command,
                                       arguments: body.arguments ?? BrowserArguments(), client: body.client, pass: body.pass,
                                       session: body.session))
    }
    /// A reply as one line of the wire, newline included. One too long for the wire says so instead.
    nonisolated static func encode(_ reply: BrowserReply) -> [UInt8] {
        let encoder = JSONEncoder()
        if let data = try? encoder.encode(reply), data.count <= BrowserWire.lineLimit { return Array(data) + [10] }
        let short = BrowserReply.failure(reply.id, .failed, "The answer was too long to send. Ask for less, for example with scope or amount.")
        return Array((try? encoder.encode(short)) ?? Data()) + [10]
    }

    private struct Head: Decodable {
        var id: Int?
        var version: Int?
        enum CodingKeys: String, CodingKey { case id, version }
        init(from decoder: Decoder) throws {
            // Anything but an object throws here. The fields themselves are only a hint for the reply.
            let fields = try decoder.container(keyedBy: CodingKeys.self)
            id = try? fields.decodeIfPresent(Int.self, forKey: .id)
            version = try? fields.decodeIfPresent(Int.self, forKey: .version)
        }
    }
    private struct Body: Decodable {
        var version: Int?
        var id: Int?
        var command: String?
        var arguments: BrowserArguments?
        var client: String?
        var pass: String?
        var session: String?
    }
    private nonisolated static func describe(_ error: Error) -> String {
        let context: DecodingError.Context?
        switch error as? DecodingError {
        case .typeMismatch(_, let found), .valueNotFound(_, let found), .dataCorrupted(let found): context = found
        case .keyNotFound(let key, let found): context = DecodingError.Context(codingPath: found.codingPath + [key], debugDescription: "")
        default: context = nil
        }
        let field = context?.codingPath.map(\.stringValue).joined(separator: ".") ?? ""
        return field.isEmpty ? "The request does not fit the browser's protocol."
                             : "The request's field \"\(shown(field))\" does not fit the browser's protocol: check its type."
    }
    /// A word from the request, short and without control characters, for a reply that names it.
    private nonisolated static func shown(_ text: String) -> String {
        String(String.UnicodeScalarView(text.unicodeScalars.filter { !CharacterSet.controlCharacters.contains($0) }).prefix(40))
    }

    private nonisolated static func address(_ path: String) throws -> sockaddr_un {
        var address = sockaddr_un()
        let bytes = Array(path.utf8)
        // The path and its terminating zero have to fit in sun_path.
        guard !bytes.isEmpty, !bytes.contains(0), bytes.count < MemoryLayout.size(ofValue: address.sun_path) else {
            throw BrowserControlError.longPath(path)
        }
        address.sun_len = UInt8(MemoryLayout<sockaddr_un>.size)
        address.sun_family = sa_family_t(AF_UNIX)
        withUnsafeMutableBytes(of: &address.sun_path) { $0.copyBytes(from: bytes) }
        return address
    }
    /// The socket's folder has to be this user's, or one where nobody can remove another's files. Elsewhere
    /// someone else could swap the socket for one of their own, and the chats' helpers would talk to that.
    private nonisolated static func check(folder: String) throws {
        var info = stat()
        guard stat(folder, &info) == 0 else { throw BrowserControlError.system("stat", errno) }
        let shared = info.st_mode & (S_IWGRP | S_IWOTH) != 0, sticky = info.st_mode & S_ISVTX != 0
        guard info.st_mode & S_IFMT == S_IFDIR, info.st_uid == geteuid() || info.st_uid == 0, !shared || sticky else {
            throw BrowserControlError.unsafeFolder(folder)
        }
    }
    /// Makes room for the socket: nothing there, or a socket of this user's that nobody listens on any more.
    private nonisolated static func clear(_ path: String, address: sockaddr_un) throws {
        var info = stat()
        guard lstat(path, &info) == 0 else {
            if errno == ENOENT { return }
            throw BrowserControlError.system("lstat", errno)
        }
        guard info.st_mode & S_IFMT == S_IFSOCK, info.st_uid == geteuid() else { throw BrowserControlError.notSocket(path) }
        guard !answers(address) else { throw BrowserControlError.inUse(path) }
        guard unlink(path) == 0 || errno == ENOENT else { throw BrowserControlError.system("unlink", errno) }
    }
    /// Whether something listens on the socket: another copy of the app, whose chats would lose their browser.
    private nonisolated static func answers(_ address: sockaddr_un) -> Bool {
        let probe = Darwin.socket(AF_UNIX, SOCK_STREAM, 0)
        guard probe >= 0 else { return false }
        defer { Darwin.close(probe) }
        guard closeOnExec(probe), nonBlocking(probe), noSignal(probe) else { return false }
        var address = address
        let done = withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { connect(probe, $0, socklen_t(MemoryLayout<sockaddr_un>.size)) }
        }
        return done == 0 || [EAGAIN, EINPROGRESS, EALREADY, EISCONN].contains(errno)
    }

    /// Takes every connection that waits. Here, on the main thread, the terminal forks the chats' shells, so a
    /// new descriptor is close-on-exec before any shell can inherit it. The rest happens off the main thread.
    private func acceptWaiting() {
        guard let acceptor, let pool, !paused else { return }
        for _ in 0 ..< 64 {
            let descriptor = Darwin.accept(listener, nil, nil)
            guard descriptor < 0 else {
                let accepted = mach_absolute_time()
                guard Self.closeOnExec(descriptor) else { Darwin.close(descriptor); continue }
                pool.adopt(descriptor, accepted: accepted)
                continue
            }
            switch errno {
            case EINTR, ECONNABORTED, EPROTO: continue
            case EMFILE, ENFILE, ENOBUFS, ENOMEM:
                // The waiting connection would wake this up again at once, for as long as nothing frees a descriptor.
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

    /// One line in, one line out. Decoding, the process table and encoding happen off the main actor;
    /// only the chat's lookup and the hub's work happen on it.
    @concurrent private nonisolated static func respond(to line: [UInt8], from peer: Peer, control: BrowserControl?) async -> [UInt8] {
        let request: BrowserRequest
        switch parse(Data(line)) {
        case .failure(let rejection): return encode(rejection.reply)
        case .success(let parsed): request = parsed
        }
        guard let control else { return encode(.failure(request.id, .failed, Words.stopped)) }
        let table = ProcessTree.table()
        // Asked after the table was read: a process that started before the connection and runs now, ran then.
        let pid = peer.pid.flatMap { started($0, before: peer.accepted) ? $0 : nil }
        // Where a pass came, whether its process runs below Hermes's gateway. The processes' words are read here, off the main actor.
        let gateway = control.gateway
        let below = (request.pass != nil || request.session != nil) && pid.map { BrowserControl.served($0, table: table, gateway: gateway) } == true
        return encode(await control.answer(request, from: pid, served: below, table: table))
    }
    private func answer(_ request: BrowserRequest, from pid: pid_t?, served: Bool, table: [ProcessEntry]) async -> BrowserReply {
        guard pool != nil else { return .failure(request.id, .failed, Words.stopped) }
        let id: UUID
        switch Self.route(pid, pass: request.pass, session: request.session, served: served, shells: leaders(), table: table) {
        case .chat(let chat): id = chat
        case .none: return .failure(request.id, .notChat, Words.notChat)
        }
        guard var reply = await serve(request, id) else { return .failure(request.id, .notChat, Words.notChat) }
        // The helper pairs replies with requests by this number.
        reply.id = request.id
        return reply
    }

    nonisolated static func closeOnExec(_ descriptor: Int32) -> Bool {
        let flags = fcntl(descriptor, F_GETFD)
        return flags >= 0 && fcntl(descriptor, F_SETFD, flags | FD_CLOEXEC) == 0
    }
    nonisolated static func nonBlocking(_ descriptor: Int32) -> Bool {
        let flags = fcntl(descriptor, F_GETFL)
        return flags >= 0 && fcntl(descriptor, F_SETFL, flags | O_NONBLOCK) == 0
    }
    /// A write to a connection whose other end has gone fails instead of ending the app with SIGPIPE.
    nonisolated static func noSignal(_ descriptor: Int32) -> Bool {
        var on: Int32 = 1
        return setsockopt(descriptor, SOL_SOCKET, SO_NOSIGPIPE, &on, socklen_t(MemoryLayout<Int32>.size)) == 0
    }
}

/// Why the control socket did not start.
enum BrowserControlError: LocalizedError, Equatable {
    case longPath(String)
    case unsafeFolder(String)
    case notSocket(String)
    case inUse(String)
    case system(String, Int32)

    var errorDescription: String? {
        switch self {
        case .longPath(let path): "The browser's socket path is longer than a socket's path can be (103 bytes): \(path)"
        case .unsafeFolder(let path): "Other users can change the folder of the browser's socket, so it is not made there: \(path)"
        case .notSocket(let path): "Something other than a socket of this user's is in the way of the browser's socket, and it is left alone: \(path)"
        case .inUse(let path): "Another copy of \(appName) already serves the browser at \(path)"
        case .system(let call, let code): "The browser's socket could not be made (\(call): \(String(cString: strerror(code))))"
        }
    }
}

private enum Words {
    static let notChat = "This process is not part of a chat in \(appName)'s window. The browser works only in chats started there."
    static let stopped = "\(appName)'s browser has stopped."
}

/// Who connected: the process, as far as the kernel says, and when the connection was taken (mach absolute time).
private struct Peer: Sendable {
    let pid: pid_t?
    let accepted: UInt64
}

/// The connections, all on one serial queue off the main actor. Nothing here waits: every descriptor is
/// non-blocking, and the hub's work runs in tasks of its own.
private final class Pool: @unchecked Sendable {
    private let queue = DispatchQueue(label: "shellstar.browser.control", qos: .userInitiated)
    private let serve: @Sendable ([UInt8], Peer) async -> [UInt8]
    private var channels: [ObjectIdentifier: Channel] = [:]
    private var closed = false

    init(serve: @escaping @Sendable ([UInt8], Peer) async -> [UInt8]) { self.serve = serve }

    func adopt(_ descriptor: Int32, accepted: UInt64) {
        queue.async { self.take(descriptor, accepted: accepted) }
    }
    func shutdown() {
        queue.async {
            self.closed = true
            let all = self.channels.values
            self.channels = [:]
            for channel in all { channel.close() }
        }
    }
    private func take(_ descriptor: Int32, accepted: UInt64) {
        // Only this user's processes. The file's mode already keeps others out; root is not let in either.
        var uid: uid_t = 0, gid: gid_t = 0
        guard !closed, channels.count < BrowserControl.connections, BrowserControl.nonBlocking(descriptor), BrowserControl.noSignal(descriptor),
              getpeereid(descriptor, &uid, &gid) == 0, uid == geteuid() else {
            Darwin.close(descriptor)
            return
        }
        let peer = Peer(pid: BrowserControl.peer(of: descriptor), accepted: accepted)
        let channel = Channel(descriptor, peer: peer, queue: queue, serve: serve) { [weak self] gone in
            self?.channels[ObjectIdentifier(gone)] = nil
        }
        channels[ObjectIdentifier(channel)] = channel
        channel.start()
    }
}

/// One connection: lines come in, and every line gets one reply line, in order. While a request is with the
/// hub a further line waits, and nothing more is read until its turn: a client cannot pile up work or memory.
private final class Channel: @unchecked Sendable {
    private let descriptor: Int32
    private let peer: Peer
    private let queue: DispatchQueue
    private let serve: @Sendable ([UInt8], Peer) async -> [UInt8]
    private let gone: (Channel) -> Void

    private var reader: DispatchSourceRead?
    private var writer: DispatchSourceWrite?
    private var readerPaused = false
    private var writerPaused = false
    /// Sources whose cancel handler has not run yet. The descriptor is closed after the last one.
    private var sources = 0
    private var input: [UInt8] = []
    /// How much of `input` is known to hold no newline, so that a long line is not searched again and again.
    private var searched = 0
    private var output: [UInt8] = []
    private var sent = 0
    /// A request is with the hub, or its reply is still being written.
    private var busy = false
    /// The other end sends no more.
    private var ended = false
    private var overflowed = false
    /// Close as soon as the reply being written has gone.
    private var finishing = false
    private var closed = false
    private var task: Task<Void, Never>?

    init(_ descriptor: Int32, peer: Peer, queue: DispatchQueue, serve: @escaping @Sendable ([UInt8], Peer) async -> [UInt8],
         gone: @escaping (Channel) -> Void) {
        self.descriptor = descriptor
        self.peer = peer
        self.queue = queue
        self.serve = serve
        self.gone = gone
    }

    func start() {
        let reader = DispatchSource.makeReadSource(fileDescriptor: descriptor, queue: queue)
        reader.setEventHandler { [weak self] in self?.readable() }
        // Holds the channel until the source is done with the descriptor.
        reader.setCancelHandler { self.release() }
        sources += 1
        self.reader = reader
        reader.activate()
    }

    func close() {
        guard !closed else { return }
        closed = true
        // The hub's work for a client that has gone stops, a long wait included.
        task?.cancel()
        task = nil
        discard()
        output = []
        // A suspended source never runs its cancel handler.
        if let reader {
            if readerPaused { reader.resume(); readerPaused = false }
            reader.cancel()
        }
        if let writer {
            if writerPaused { writer.resume(); writerPaused = false }
            writer.cancel()
        }
        gone(self)
    }
    private func release() {
        sources -= 1
        guard sources == 0 else { return }
        Darwin.close(descriptor)
        reader = nil
        writer = nil
    }

    private func readable() {
        guard !closed, !readerPaused else { return }
        var failure: Int32 = 0
        let count = withUnsafeTemporaryAllocation(byteCount: 1 << 16, alignment: 1) { buffer -> Int in
            let count = Darwin.read(descriptor, buffer.baseAddress, buffer.count)
            failure = errno
            if count > 0 { input.append(contentsOf: buffer.prefix(count)) }
            return count
        }
        if count == 0 {
            ended = true
            pauseReading()
            // A client that only shut its writing side still reads the reply. One that has gone entirely does not,
            // and the hub need not finish what it asked for.
            if Self.hungUp(descriptor) { close(); return }
        } else if count < 0 {
            if failure == EINTR || failure == EAGAIN || failure == EWOULDBLOCK { return }
            close()
            return
        }
        pump()
    }

    /// Works through what has arrived, one request at a time.
    private func pump() {
        while !closed && !busy && !overflowed && !finishing, let line = next() {
            if !Self.blank(line) { begin(line) }
        }
        guard !closed, !finishing else { return }
        if busy && !overflowed && newline() == nil && input.count > BrowserWire.lineLimit { overflowed = true }
        if overflowed {
            discard()
            pauseReading()
            if !busy { refuse() }
        } else if busy {
            // Another whole line waits for its turn: nothing more is read meanwhile. A part of a line may grow,
            // up to the limit, so that a long request is already in when its turn comes.
            if newline() != nil { pauseReading() } else { resumeReading() }
        } else if ended {
            // A last line without a newline still counts.
            if Self.blank(input) {
                close()
            } else {
                let line = input
                discard()
                begin(line)
            }
        } else {
            // What a long line took is given back.
            if input.isEmpty { discard() }
            resumeReading()
        }
    }
    private func discard() {
        input = []
        searched = 0
    }
    /// The next whole line, without its line break. A line longer than the limit sets `overflowed` instead.
    private func next() -> [UInt8]? {
        guard let end = newline() else {
            if input.count > BrowserWire.lineLimit { overflowed = true }
            return nil
        }
        var line = Array(input[..<end])
        input.removeSubrange(...end)
        searched = 0
        if line.last == 13 { line.removeLast() }
        guard line.count <= BrowserWire.lineLimit else { overflowed = true; return nil }
        return line
    }
    private func newline() -> Int? {
        if let end = input[searched...].firstIndex(of: 10) { return end }
        searched = input.count
        return nil
    }
    private static func blank(_ bytes: [UInt8]) -> Bool { bytes.allSatisfy { $0 == 32 || $0 == 9 || $0 == 13 || $0 == 10 } }

    private func begin(_ line: [UInt8]) {
        busy = true
        let serve = serve, peer = peer
        task = Task { [weak self] in
            let reply = await serve(line, peer)
            guard let self else { return }
            self.queue.async { self.send(reply) }
        }
    }
    /// The line that overflowed gets its reply after the ones before it, and then the connection ends: what
    /// follows of it cannot be told from a new request.
    private func refuse() {
        busy = true
        finishing = true
        send(BrowserControl.encode(.failure(0, .badRequest,
            "The request is longer than \(BrowserWire.lineLimit) bytes. Ask for less at a time; a screenshot travels as a file.")))
    }
    private func send(_ reply: [UInt8]) {
        guard !closed else { return }
        task = nil
        output = reply
        sent = 0
        flush()
    }
    private func flush() {
        while sent < output.count {
            let count = output.withUnsafeBytes { Darwin.write(descriptor, $0.baseAddress! + sent, $0.count - sent) }
            let failure = errno
            if count > 0 { sent += count; continue }
            if count < 0 && failure == EINTR { continue }
            if count == 0 || failure == EAGAIN || failure == EWOULDBLOCK { awaitWritable(); return }
            close()
            return
        }
        output = []
        sent = 0
        pauseWriting()
        busy = false
        if finishing { close() } else { pump() }
    }
    private func writable() {
        guard !closed, !writerPaused else { return }
        guard sent < output.count else { pauseWriting(); return }
        flush()
    }

    private func pauseReading() {
        guard let reader, !readerPaused else { return }
        reader.suspend()
        readerPaused = true
    }
    private func resumeReading() {
        guard let reader, readerPaused, !ended else { return }
        reader.resume()
        readerPaused = false
    }
    private func awaitWritable() {
        if let writer {
            if writerPaused { writer.resume(); writerPaused = false }
            return
        }
        let writer = DispatchSource.makeWriteSource(fileDescriptor: descriptor, queue: queue)
        writer.setEventHandler { [weak self] in self?.writable() }
        writer.setCancelHandler { self.release() }
        sources += 1
        self.writer = writer
        writer.activate()
    }
    private func pauseWriting() {
        guard let writer, !writerPaused else { return }
        writer.suspend()
        writerPaused = true
    }

    /// Whether the other end has closed the connection, not only its writing side.
    private static func hungUp(_ descriptor: Int32) -> Bool {
        var address = sockaddr_storage()
        var size = socklen_t(MemoryLayout<sockaddr_storage>.size)
        return withUnsafeMutablePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { getpeername(descriptor, $0, &size) }
        } != 0
    }
}
