import CryptoKit
import Foundation

/// The gateways of Hermes Agent and OpenClaw: a program of the harness's own that runs the tools of all its chats, and
/// that a chat starts when none runs. One that a chat with Block Internet starts is in that chat's sandbox, as everything
/// the chat starts. One that runs already is not, and a chat that uses it has its tools on the internet, whatever sandbox
/// the chat itself is in. So such a chat starts only when no gateway runs or the one that runs is in a sandbox, and it is
/// ended when another takes its place (`PickerState.watchGateways`). The other way round a chat that is to have the
/// internet does not start on a gateway that has none.
///
/// What macOS says of the very process counts (`NetworkBlock.fenced`), not a name or a file.
///
/// The rule behind all this: with Block Internet a chat never talks to a program of its harness that was started outside.
/// Those that listen at a Unix socket can't be reached, as the sandbox lets the chat reach no socket but the app's:
/// Codex's shared server, which its terminal is also told to leave alone (the launcher script's `codex_shares`), and Oh My
/// Pi's background program, for which such a chat has a folder of its own (`realm`), since it does not start without one.
enum NetworkGateway {
    enum State: Equatable, Sendable {
        /// None runs.
        case none
        /// The ones that run are kept off the internet by a sandbox, as those of a chat with Block Internet are.
        case fenced([ProcessEntry])
        /// One runs that is not, or that belongs to nobody the app can ask about.
        case open
    }
    static let harnesses: Set<String> = ["hermes", "openclaw"]

    /// The gateway that a chat of the harness would use now. Looks at processes and, for one that listens, connects to it
    /// and hangs up again. Away from the main actor.
    @concurrent static func state(_ tool: String, environment: [String: String] = env, user: String = NSHomeDirectory()) async -> State {
        switch tool {
        case "hermes": hermes(home: HermesBrowser.home(environment: environment, user: user), environment: environment)
        case "openclaw": openclaw(port: port(environment: environment, user: user))
        default: .none
        }
    }
    /// What the processes come to. `strangers`: one listens that is not among them.
    static func judge(_ found: [ProcessEntry], strangers: Bool = false, fenced: (pid_t) -> Bool = { NetworkBlock.fenced($0) }) -> State {
        if strangers || found.contains(where: { !fenced($0.pid) }) { return .open }
        return found.isEmpty ? .none : .fenced(found)
    }

    // MARK: What a chat may start with

    /// Why a chat can't start as it is to, with the gateway that runs, in words for the person. Nil when it can.
    static func problem(_ tool: String, blocked: Bool, _ state: State) -> String? {
        let name = Harness.named(tool).name
        switch state {
        case .open where blocked:
            return "\(name) runs the tools of all its chats in one gateway, and the one that runs now is not kept off the internet. "
                + "Quit your other \(name) chats and stop it with “\(tool) gateway stop”, then start this chat again."
        case .fenced where !blocked:
            return "\(name) runs the tools of all its chats in one gateway, and the one that runs now belongs to a chat with Block Internet. "
                + "End that chat first, or start this one with Block Internet too."
        default: return nil
        }
    }
    /// What the window says when a chat with Block Internet was ended, as its gateway was no longer in the sandbox.
    static func ended(_ tool: String) -> String {
        "The \(Harness.named(tool).name) chat was ended. A gateway that is not kept off the internet has taken over, and would have run its tools."
    }
    /// What of the harness's work Block Internet's words and the list of connections leave out.
    static func gap(_ tool: String) -> String? {
        guard harnesses.contains(tool) else { return nil }
        if NetworkBlock.unheld[tool] != nil { return "\(Harness.named(tool).name) runs its tools in a gateway of its own, whose connections may be missing in this list." }
        return "\(Harness.named(tool).name) runs its tools in a gateway of its own. With Block Internet that is kept off the internet too, "
            + "but its connections may be missing in this list."
    }
    /// Ends gateways that a chat with Block Internet left behind: Hermes's stays for ten minutes after its last chat. They
    /// are asked to end, not made to. Whether they went.
    @concurrent static func retire(_ left: [ProcessEntry], patience: Duration = .seconds(6)) async -> Bool {
        for entry in left where ProcessTree.alive(entry) && NetworkBlock.fenced(entry.pid) { kill(entry.pid, SIGTERM) }
        let clock = ContinuousClock(), end = clock.now + patience
        while left.contains(where: ProcessTree.alive) {
            guard clock.now < end else { return false }
            try? await Task.sleep(for: .milliseconds(50))
        }
        return true
    }

    /// Whether a gateway of the harness is a service that launchd starts as the person signs in, by its file. Nothing in it is
    /// read, and the app never writes one.
    static func kept(_ tool: String, user: String = NSHomeDirectory()) -> Bool {
        let start = ["hermes": "ai.hermes.gateway", "openclaw": "ai.openclaw."][tool]
        return start.map { start in ((try? fm.contentsOfDirectory(atPath: user + "/Library/LaunchAgents")) ?? []).contains { $0.hasPrefix(start) && $0.hasSuffix(".plist") } } ?? false
    }
    /// Stops a harness's gateway with its own command, in the shell a chat starts in, and waits until none runs with the
    /// internet. A gateway that launchd keeps is only stopped that way: ended, it would come back.
    @concurrent static func stop(_ tool: String, setup: ChatSetup, patience: Duration = .seconds(12)) async -> Bool {
        guard harnesses.contains(tool) else { return false }
        let values = ChatEnvironment.make(setup.environment, version: setup.release)
        _ = await BenchProcess.run([setup.shell.path] + setup.shell.arguments([tool, "gateway", "stop"]), environment: values,
                                   directory: values["HOME"].flatMap { $0.hasPrefix("/") && folder($0) ? $0 : nil } ?? "/", patience: .seconds(20))
        let clock = ContinuousClock(), end = clock.now + patience
        while await state(tool) == .open {
            guard clock.now < end else { return false }
            try? await Task.sleep(for: .milliseconds(200))
        }
        return true
    }

    // MARK: Oh My Pi

    /// Where the background program of a harness lives for the chats with Block Internet, and the variable that leads the
    /// harness there: one that such a chat starts is in its sandbox, outlives it, and serves the next one. Oh My Pi 19.7
    /// ends at its start when it can't reach the account's own (`~/.omp/run/daemon/daemon.sock`), and keeps it by
    /// `XDG_STATE_HOME`, when an `omp` folder is there. A short path, as a socket's may have 103 bytes.
    static func realm(_ tool: String, home: String = homeURL.path) throws -> (variable: String, folder: String)? {
        guard tool == "omp" else { return nil }
        let folder = home + "/Library/Caches/" + appName + "/Block"
        try fm.createDirectory(atPath: folder + "/omp", withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        return ("XDG_STATE_HOME", folder)
    }

    // MARK: Hermes Agent

    /// The control sockets of the gateway of one Hermes home, which a chat needs to find it and the gateway to be found:
    /// `gateway.sock` there; for a home whose path is too long for a socket's, a short one in a temporary folder, which
    /// `gateway.sock.path` in the home then names (`resolve_server_socket_path` in Hermes's `gateway/control_socket.py`).
    static func sockets(hermes home: String, environment: [String: String] = env) -> [String] {
        let direct = home + "/gateway.sock"
        if direct.utf8.count <= 100 { return [direct] }
        let digest = SHA256.hash(data: Data(BenchSandbox.real(home).utf8)).map { String(format: "%02x", $0) }.joined().prefix(16)
        var folders = [environment["XDG_RUNTIME_DIR"], environment["TMPDIR"], "/tmp"].compactMap { $0 }.filter { $0.hasPrefix("/") }
        folders = folders.map { $0.count > 1 && $0.hasSuffix("/") ? String($0.dropLast()) : $0 }
        return folders.map { $0 + "/hermes-gw-" + digest + "/control.sock" }
    }
    /// Hermes's gateway for a home: who listens at its socket, and every process that is a gateway of that home, as one
    /// that is only starting does not listen yet.
    static func hermes(home: String, environment: [String: String], table: [ProcessEntry] = ProcessTree.table(),
                       gateway: (ProcessEntry) -> Bool = { HermesBrowser.gateway($0) }) -> State {
        // A blocked chat's gateway, for a home whose path is too long, listens in the temporary folder of such chats.
        let theirs = environment["TMPDIR"].map { sockets(hermes: home, environment: ["TMPDIR": $0 + ($0.hasSuffix("/") ? "" : "/") + "shellstar-block"]) } ?? []
        let listeners = Set(sockets(hermes: home, environment: environment) + theirs).compactMap(listener), place = BenchSandbox.real(home)
        let running = table.filter { entry in
            guard gateway(entry) else { return false }
            guard let named = ProcessTree.environment(of: entry.pid).first(where: { $0.hasPrefix("HERMES_HOME=") })?.dropFirst(12), !named.isEmpty else { return true }
            return BenchSandbox.real(String(named)) == place
        }
        let known = Set(running.map(\.pid)), others = listeners.filter { !known.contains($0) }
        let found = others.compactMap { pid in table.first { $0.pid == pid } }
        return judge(running + found, strangers: found.count < others.count)
    }
    /// The gateway of the harness that a process runs below. Nil for a process of anything else. By what the kernel says of
    /// the gateway, as `state` does: Hermes's by its program and its words, OpenClaw's by the port it listens at.
    static func above(_ entry: ProcessEntry, tool: String, table: [ProcessEntry], gateway: ((ProcessEntry) -> Bool)? = nil) -> ProcessEntry? {
        guard harnesses.contains(tool) else { return nil }
        let theirs = gateway ?? (tool == "hermes" ? { HermesBrowser.gateway($0) } : serves(openclaw: port(environment: env, user: NSHomeDirectory())))
        let known = Dictionary(table.map { ($0.pid, $0) }, uniquingKeysWith: { first, _ in first })
        var next = known[entry.parent], seen: Set<pid_t> = [entry.pid]
        while let one = next, one.pid > 1, seen.insert(one.pid).inserted {
            if theirs(one) { return one }
            next = known[one.parent]
        }
        return nil
    }
    private static func serves(openclaw port: Int) -> (ProcessEntry) -> Bool {
        let user = getuid()
        return { entry in
            entry.user == user && !entry.zombie && NetSockets.tcp(of: entry.pid).contains { $0.tcp && $0.localPort == port && $0.remotePort == 0 }
        }
    }
    /// What the list says of a connection whose chat is not sure (`NetOrigin.shared`).
    static func shared(_ tool: String) -> String {
        "\(Harness.named(tool).name) runs the commands of all its chats in one gateway, so this may be another chat’s."
    }
    /// The process that listens at a socket's path: 0 for one that is not known, nil when nobody does.
    ///
    /// macOS says "refused" of a socket whose queue is full too, as of one that nobody has: a busy gateway is there all the
    /// same. So nobody is there only when it says so three times.
    static func listener(_ path: String) -> pid_t? {
        for attempt in 0 ..< 3 {
            if attempt > 0 { usleep(60_000) }
            switch ask(path) {
            case .listens(let pid): return pid
            case .nobody: return nil
            case .refused: continue
            }
        }
        return nil
    }
    private enum Listener { case listens(pid_t), nobody, refused }
    private static func ask(_ path: String) -> Listener {
        var address = sockaddr_un()
        let bytes = Array(path.utf8)
        guard bytes.count < MemoryLayout.size(ofValue: address.sun_path) else { return .nobody }
        address.sun_len = UInt8(MemoryLayout<sockaddr_un>.size)
        address.sun_family = sa_family_t(AF_UNIX)
        withUnsafeMutableBytes(of: &address.sun_path) { $0.copyBytes(from: bytes) }
        let made = socket(AF_UNIX, SOCK_STREAM, 0)
        guard made >= 0 else { return .listens(0) }
        defer { Darwin.close(made) }
        let reached = withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { connect(made, $0, socklen_t(MemoryLayout<sockaddr_un>.size)) }
        }
        // Nobody listens at a socket that is not there or that a program left as it ended. Any other answer is of one that is.
        if reached != 0 {
            switch errno {
            case ECONNREFUSED: return .refused
            case ENOENT, ENOTSOCK, ENOTDIR: return .nobody
            default: return .listens(0)
            }
        }
        var pid: pid_t = 0, size = socklen_t(MemoryLayout<pid_t>.size)
        // SOL_LOCAL and LOCAL_PEERPID, which Swift does not import.
        return .listens(getsockopt(made, 0, 2, &pid, &size) == 0 && pid > 0 ? pid : 0)
    }

    // MARK: OpenClaw

    /// The port of OpenClaw's gateway, as OpenClaw finds it: `OPENCLAW_GATEWAY_PORT`, then `gateway.port` in its settings,
    /// then its own default. Nothing else of the settings is kept: they hold the gateway's key.
    static func port(environment: [String: String], user: String) -> Int {
        func plain(_ value: Any?) -> Int? { (value as? Int ?? (value as? String).flatMap(Int.init)).flatMap { (1 ... 65535).contains($0) ? $0 : nil } }
        if let said = plain(environment["OPENCLAW_GATEWAY_PORT"]) { return said }
        let settings = (try? Data(contentsOf: URL(fileURLWithPath: settings(environment: environment, user: user)))).flatMap { try? JSONSerialization.jsonObject(with: $0, options: .json5Allowed) }
        return plain(((settings as? [String: Any])?["gateway"] as? [String: Any])?["port"]) ?? 18789
    }
    /// Where OpenClaw keeps its settings, and its gateway's key in them.
    static func settings(environment: [String: String], user: String) -> String {
        func named(_ name: String) -> String? { environment[name].flatMap { $0.isEmpty ? nil : ($0 as NSString).expandingTildeInPath } }
        return named("OPENCLAW_CONFIG_PATH") ?? (named("OPENCLAW_STATE_DIR") ?? (named("OPENCLAW_HOME") ?? user) + "/.openclaw") + "/openclaw.json"
    }
    /// OpenClaw's gateway: whoever listens at its port on this Mac.
    static func openclaw(port: Int, table: [ProcessEntry] = ProcessTree.table()) -> State {
        let found = table.filter(serves(openclaw: port))
        return judge(found, strangers: found.isEmpty && answers(port))
    }
    /// Whether anything takes a connection at a port on this Mac.
    private static func answers(_ port: Int) -> Bool {
        let made = socket(AF_INET, SOCK_STREAM, 0)
        guard made >= 0 else { return false }
        defer { Darwin.close(made) }
        var address = sockaddr_in()
        address.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        address.sin_family = sa_family_t(AF_INET)
        address.sin_port = in_port_t(truncatingIfNeeded: port).bigEndian
        address.sin_addr.s_addr = inet_addr("127.0.0.1")
        return withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { connect(made, $0, socklen_t(MemoryLayout<sockaddr_in>.size)) }
        } == 0
    }
}
