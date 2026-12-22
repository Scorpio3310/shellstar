import Foundation
import Synchronization

/// The ports for the servers that the app's own harnesses open for themselves, as OpenCode does. One that listens there runs
/// any command it is sent, and a sandbox can't be told of a new port once its chat runs. So they all come from here, and a chat
/// that is held has the whole range shut from its start, but for its own: another chat's harness is no way out of it.
enum HarnessPort {
    static let pool = 47_310 ..< 47_374
    /// The harnesses whose server takes its port from the app.
    static let harnesses: Set<String> = ["opencode"]
    /// The app's word to the launcher script.
    static let variable = "SHELLSTAR_HARNESS_PORT"
    private static let given = Mutex<[Int]>([])

    /// One that nobody listens at. Not one of the last that were given: their servers may not listen yet.
    static func take() -> Int? {
        given.withLock { given in
            guard let port = pool.shuffled().first(where: { !given.contains($0) && free($0) }) else { return nil }
            given = given.suffix(pool.count / 2 - 1) + [port]
            return port
        }
    }
    private static func free(_ port: Int) -> Bool {
        let made = socket(AF_INET, SOCK_STREAM, 0)
        guard made >= 0 else { return false }
        defer { Darwin.close(made) }
        var address = sockaddr_in()
        address.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        address.sin_family = sa_family_t(AF_INET)
        address.sin_port = in_port_t(port).bigEndian
        address.sin_addr.s_addr = inet_addr("127.0.0.1")
        return withUnsafePointer(to: &address) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { bind(made, $0, socklen_t(MemoryLayout<sockaddr_in>.size)) } } == 0
    }

    /// The ports that harnesses of other chats listen at by themselves, as last looked: what a chat that starts now has shut
    /// beside the pool. Set just before each start (`PickerState.startProblem`).
    static let others = Mutex<Set<Int>>([])
    /// Those of these chats' harnesses, by their first program. Not a server that a command of the chat's opened: a dev server
    /// is there to be reached.
    @concurrent static func listening(_ chats: [(leader: ProcessEntry, tool: String)]) async -> Set<Int> {
        let table = ProcessTree.table()
        var ports: Set<Int> = []
        for chat in chats {
            for entry in ProcessTree.members(of: chat.leader.pid, in: table) {
                let open = NetSockets.tcp(of: entry.pid).filter { $0.tcp && $0.remotePort == 0 && $0.localPort > 0 }.map(\.localPort)
                guard !open.isEmpty, NetChain.origin(entry.pid, leader: chat.leader.pid, table: table, tool: chat.tool).command == nil else { continue }
                ports.formUnion(open)
            }
        }
        return ports
    }
}

/// The person's own services on this Mac that run commands for whoever reaches them. A chat with Block Internet reaches this
/// Mac, and they run outside its sandbox: what they do for it has the internet. So the profile shuts the ones that nobody
/// needs for work on this Mac, by their port or by the file that holds their key; where a harness's own is meant, it is
/// looked at instead (`NetworkGateway`).
///
/// Shut without a word here: every Unix socket but the ones the profile names, and with them Docker's, tmux's, an editor's, the
/// agents for ssh's and gpg's keys, Codex's shared server and Hermes's gateway; programs with set-user-ID, such as crontab and at,
/// which macOS starts for nobody in a sandbox; and launchd's `submit`. Left open, as local work needs them: databases, a
/// build's daemon that already runs, a browser opened for remote control, and the engines. The guide says so.
enum LocalServices {
    /// `tool`: the harness of the chat, whose own files stay readable.
    static func lines(tool: String, home: String, environment: [String: String] = env) throws -> [String] {
        var shut: [String] = []
        // Its token, and what it runs with it. An OpenClaw chat needs both.
        if tool != "openclaw" { shut.append(NetworkGateway.settings(environment: environment, user: home)) }
        // The key of Hermes Agent's HTTP server, for who has turned it on.
        if tool != "hermes" { shut.append(HermesBrowser.home(environment: environment, user: home) + "/.env") }
        let files = try Set(shut + shut.map(BenchSandbox.real)).sorted().map { "(literal " + (try quoted($0)) + ")" }
        // The keys of the notebook servers and kernels that run. The chat's own are in its temporary folder (`runtime`).
        let runtime = try paths(home + "/Library/Jupyter/runtime"), agents = try paths(home + "/Library/LaunchAgents")
        return ["; The person's services that run commands, by the files with their keys."]
            + (files.isEmpty ? [] : ["(deny file-read* file-write* " + files.joined(separator: " ") + ")"])
            + ["(deny file-read* file-write* " + runtime + ")",
               // The token of an editor's server, by which Claude Code has it run code.
               #"(deny file-read-data (regex #"/\.claude/ide/[^/]*\.lock$"))"#,
               // What launchd would start as the person signs in the next time.
               "(deny file-write* " + agents + ")"]
    }
    /// The ports a chat that is held does not reach, blocked or kept to its folder: SSH to this very Mac, Docker's where somebody
    /// has opened one, OpenClaw's gateway but for its own chats, and the servers of other harnesses: the app's, and OpenCode's
    /// usual one, at which the person's own may listen. `own`: the port of the chat's harness.
    static func shut(tool: String, home: String, own: Int? = nil, environment: [String: String] = env) -> [Int] {
        var ports = Set([22, 2375, 2376]).union(HarnessPort.pool).union(HarnessPort.others.withLock { $0 })
        if tool != "openclaw" { ports.insert(NetworkGateway.port(environment: environment, user: home)) }
        // Its own server is still there.
        if tool != "opencode" { ports.insert(4096) }
        if let own { ports.remove(own) }
        return ports.sorted()
    }
    static func rules(_ ports: [Int]) -> [String] {
        ports.filter { (1 ... 65_535).contains($0) }.map { "(deny network-outbound (remote tcp \"*:\($0)\"))" }
    }
    /// Where the notebooks of a chat with Block Internet keep the keys of their kernels, in its temporary folder.
    static func runtime(in temporary: String) -> String { "JUPYTER_RUNTIME_DIR=" + temporary + "/jupyter" }

    private static func paths(_ folder: String) throws -> String {
        try Set([folder, BenchSandbox.real(folder)]).sorted().map { "(subpath " + (try quoted($0)) + ")" }.joined(separator: " ")
    }
    private static func quoted(_ path: String) throws -> String {
        guard let quoted = try? BenchSandbox.quoted(path) else { throw NetworkBlock.Fault.unsafe(path) }
        return quoted
    }
}
