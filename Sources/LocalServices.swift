import Foundation
import Synchronization
import SystemConfiguration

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

/// The person's own services on this Mac that run commands for whoever reaches them. A chat that is held, off the internet or in
/// its folder, reaches this Mac, and they run outside its sandbox: what they do for it is not held. So the profile shuts the ones that nobody
/// needs for work on this Mac, by their port or by the file that holds their key; where a harness's own is meant, it is
/// looked at instead (`NetworkGateway`).
///
/// Shut without a word here: every Unix socket but the ones the profile names, and with them Docker's, tmux's, an editor's, the
/// agents for ssh's and gpg's keys, Codex's shared server and Hermes's gateway; programs with set-user-ID, such as crontab and at,
/// which macOS starts for nobody in a sandbox; and launchd's `submit`. Left open, as local work needs them: databases, a
/// build's daemon that already runs, a browser opened for remote control, and a server of the person's own. The guide says so.
enum LocalServices {
    /// What is shut, and why, for the person whose command was refused.
    enum Kind: String, CaseIterable, Sendable, Codable {
        case docker, ssh, jupyter, editor, openclaw, hermes, harness, login, names, proxy, engine

        var name: String {
            switch self {
            case .docker: "Docker"
            case .ssh: "SSH to this Mac"
            case .jupyter: "Your Jupyter servers"
            case .editor: "The link to your editor"
            case .openclaw: "OpenClaw’s gateway"
            case .hermes: "Hermes Agent’s server"
            case .harness: "Another chat’s harness"
            case .login: "Login items"
            case .names: "This Mac’s name server"
            case .proxy: "Your own proxy"
            case .engine: "The model’s server"
            }
        }
        /// In the row's details on the Network page, for a chat that is held in one way or another.
        func words(_ why: Why) -> String {
            let (shut, doer) = switch self {
            case .docker: ("Docker is shut", "a container")
            case .ssh: ("SSH to this Mac is shut", "what runs there")
            case .jupyter: ("Jupyter servers that run already are shut", "a notebook there")
            case .editor: ("The link to your editor is shut", "what the editor runs")
            case .openclaw: ("OpenClaw’s gateway is shut", "a command it runs")
            case .hermes: ("The key of Hermes Agent’s server is shut", "a command it runs")
            case .harness: ("The harness of another chat is shut", "a command it runs")
            case .login: ("No login item can be added", "what it starts")
            case .names: ("The name server on this Mac is shut", "a question that it hands on")
            case .proxy: ("Your own proxy on this Mac is shut", "what goes through it")
            // The model itself is reached by the chat's own way (`EngineDoor`).
            case .engine: ("The model’s server is shut but for the model itself", "what it looks up")
            }
            return shut + " while " + why.rawValue + ": " + doer + " would " + (why == .folder ? "not be." : why == .sites ? "reach them." : "reach it.")
                + (self == .jupyter ? " One that this chat starts works." : "")
        }
    }
    /// What holds the chat, the strictest first.
    enum Why: String, CaseIterable, Sendable {
        case internet = "the internet is blocked", sites = "sites are blocked", network = "the local network is off", folder = "the chat is kept to its folder"

        init?(_ switches: NetSwitches, kept: Bool) {
            if switches.blocked { self = .internet } else if !switches.rules.sites.isEmpty { self = .sites }
            else if switches.enclosed { self = .network } else if kept { self = .folder } else { return nil }
        }
    }
    /// The word a rule puts into macOS's log with each refusal: the chat's run and what it was.
    ///
    /// Never a rule without any. In a profile of a few lines, after a rule that opens every port of this Mac, macOS 27.3 took one that
    /// shuts a single port only where it says something more, such as this: of 74 ports, 42 stayed open, always the same. In the
    /// app's own profiles none did, and nobody knows why.
    static func mark(_ tag: String?, _ kind: Kind) -> String { "(with " + (tag.map { "message \"" + Fence.tag($0) + "." + kind.rawValue + "\"" } ?? "no-report") + ") " }
    /// What one message of the log says was refused to a run, and to which program. Nil for another's.
    static func refused(_ message: String, tag: String) -> (kind: Kind, program: String)? {
        guard let at = message.range(of: Fence.tag(tag) + "."), let kind = Kind(rawValue: String(message[at.upperBound...].prefix { $0.isLetter })) else { return nil }
        let program = message.firstMatch(of: /Sandbox: ([^\s(]+)\(\d+\)/).flatMap { NetChain.clean(String($0.1)) }
        return (kind, program ?? "?")
    }

    /// `tool`: the harness of the chat, whose own files stay readable. `tag`: its run, for the log.
    static func lines(tool: String, home: String, environment: [String: String] = env, tag: String? = nil) throws -> [String] {
        // Where the app's own variables say it is, and where it is without any: the person's shell may say another.
        func file(_ path: String, usual: String, _ kind: Kind) throws -> String {
            let at = (try Set([path, BenchSandbox.real(path)]).sorted().map { "(literal " + (try quoted($0)) + ")" }.joined(separator: " ")) + " (regex #\"" + usual + "\")"
            // Who only asks whether it is there, as a helper of the app's own does at its start, is refused without a word: it has not tried to read it.
            return "(deny file-read* file-write* " + mark(tag, kind) + at + ")\n(deny file-read-metadata " + mark(nil, kind) + at + ")"
        }
        return ["; The person's services that run commands, by the files with their keys and by their sockets.",
                docker(tag: tag)]
            // oMLX's key, which opens all that it does. The chat has a key of its own (`EngineDoor`).
            + [try file(LocalSettings.location().file.path, usual: #"/\.omlx/settings\.json$"#, .engine)]
            // Its token, and what it runs with it. An OpenClaw chat needs both.
            + (tool == "openclaw" ? [] : [try file(NetworkGateway.settings(environment: environment, user: home), usual: #"/\.openclaw/openclaw\.json$"#, .openclaw)])
            // The key of Hermes Agent's HTTP server, for who has turned it on.
            + (tool == "hermes" ? [] : [try file(HermesBrowser.home(environment: environment, user: home) + "/.env", usual: #"/\.hermes/(profiles/[^/]+/)?\.env$"#, .hermes)])
            // The keys of the notebook servers and kernels that run. The chat's own are in its temporary folder (`runtime`).
            + ["(deny file-read* file-write* " + mark(tag, .jupyter) + (try paths(home + "/Library/Jupyter/runtime")) + ")",
               editor(tag: tag),
               // What launchd would start as the person signs in the next time.
               "(deny file-write* " + mark(tag, .login) + (try paths(home + "/Library/LaunchAgents")) + ")"]
    }
    /// Every socket outside the chat's own places is shut already. This one has its word in the log.
    static func docker(tag: String?) -> String { "(deny network-outbound " + mark(tag, .docker) + #"(remote unix-socket (path-regex #"/docker\.sock$")))"# }
    /// The token of an editor's server, by which Claude Code has it run code.
    static func editor(tag: String?) -> String { "(deny file-read-data " + mark(tag, .editor) + #"(regex #"/\.claude/ide/[^/]*\.lock$"))"# }
    /// The ports a chat that is held does not reach, blocked or kept to its folder: SSH to this very Mac, Docker's where somebody
    /// has opened one, OpenClaw's gateway but for its own chats, and the servers of other harnesses: the app's, and OpenCode's
    /// usual one, at which the person's own may listen. `own`: the ports of the chat's harness and of its way to its engine, which are not shut.
    ///
    /// `closed`: the internet is, or some of it. Then what would ask the internet for the chat is shut as well: the name servers
    /// on this Mac, which hand a question on to others, the person's own proxy, and the engines, which have the internet themselves.
    ///
    /// The one list for a chat: its sandbox has it, and so has its proxy, which is outside and could reach them for it.
    static func shut(tool: String, home: String, own: Set<Int> = [], closed: Bool = false, environment: [String: String] = env) -> [Int: Kind] {
        var ports: [Int: Kind] = [:]
        if closed {
            if let proxy = NetUpstream.current(), ChatNetwork.mine(proxy.host) || ChatNetwork.loopback(proxy.host) { ports[proxy.port] = .proxy }
            for port in nameServers() { ports[port] = .names }
            for port in EngineDoor.ports.withLock({ $0 }) { ports[port] = .engine }
        }
        for port in HarnessPort.pool { ports[port] = .harness }
        for port in HarnessPort.others.withLock({ $0 }) { ports[port] = .harness }
        ports[4096] = .harness
        if tool != "openclaw" { ports[NetworkGateway.port(environment: environment, user: home)] = .openclaw }
        (ports[22], ports[2375], ports[2376]) = (.ssh, .docker, .docker)
        for port in own { ports[port] = nil }
        return ports
    }
    /// "localhost" is this Mac by every address it has. The same port of another computer is another matter: git over ssh, for one.
    /// By TCP and by UDP, over IPv4 and IPv6: `remote ip` has all of them.
    static func rules(_ ports: [Int: Kind], tag: String? = nil) -> [String] {
        ports.sorted { $0.key < $1.key }.filter { (1 ... 65_535).contains($0.key) }.map { "(deny network-outbound " + mark(tag, $0.value) + "(remote ip \"localhost:\($0.key)\"))" }
    }

    /// The ports at which a name server on this Mac may listen: the usual ones, and those that this Mac is set up with.
    static func nameServers() -> Set<Int> { usualNamePorts.union(setNamePorts()).union(named.withLock { $0 }) }
    /// DNS and macOS's own for the local network, and where the programs that hand names on listen beside those: dnsmasq, cloudflared,
    /// dnscrypt-proxy, unbound, stubby, CoreDNS and Tor, by their own pages.
    private static let usualNamePorts: Set<Int> = [53, 5353, 1053, 5053, 5054, 5300, 5335, 5354, 8053, 9053, 10_053]
    /// What macOS itself asks on this Mac: by a file in `/etc/resolver`, and by the settings of the network or a VPN.
    private static func setNamePorts() -> Set<Int> {
        var ports: Set<Int> = []
        let folder = "/etc/resolver"
        for file in (try? FileManager.default.contentsOfDirectory(atPath: folder)) ?? [] {
            for line in ((try? String(contentsOfFile: folder + "/" + file, encoding: .utf8)) ?? "").split(whereSeparator: \.isNewline) {
                let words = line.split(whereSeparator: \.isWhitespace)
                if words.count > 1, words[0] == "port", let port = Int(words[1]) { ports.insert(port) }
            }
        }
        let set = SCDynamicStoreCopyMultiple(nil, nil, ["State:/Network/.*/DNS", "Setup:/Network/.*/DNS"] as CFArray) as? [String: [String: Any]] ?? [:]
        for one in set.values {
            guard let port = one["ServerPort"] as? Int, (one["ServerAddresses"] as? [String] ?? []).contains(where: ChatNetwork.mine) else { continue }
            ports.insert(port)
        }
        return ports
    }
    /// Where such programs of the person's own listen now, wherever they were told to. As last looked, before each start.
    static let named = Mutex<Set<Int>>([])
    static func lookForNameServers() {
        let programs: Set<String> = ["dnsmasq", "cloudflared", "dnscrypt-proxy", "unbound", "stubby", "coredns", "named", "kresd", "knot-resolver", "AdGuardHome", "nextdns", "smartdns", "tor", "dnsproxy", "routedns"]
        let me = getuid()
        var ports: Set<Int> = []
        for entry in ProcessTree.table() where entry.user == me {
            // Herd's is called dnsmasq-arm64.
            guard let path = ProcessTree.executable(of: entry.pid), case let name = (path as NSString).lastPathComponent,
                  programs.contains(where: { name == $0 || name.hasPrefix($0 + "-") }) else { continue }
            ports.formUnion(NetSockets.tcp(of: entry.pid).filter { $0.tcp && $0.remotePort == 0 && $0.localPort > 0 }.map(\.localPort))
        }
        named.withLock { $0 = ports }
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

extension PickerState {
    /// A command of a chat that is held asked for a service that is shut. The Network page lists it with why, once in a run for each:
    /// without that the person sees only that Docker does not work.
    func refusedService(_ chat: UUID, run: UUID, _ kind: LocalServices.Kind, program: String) {
        guard let row = terminals.chats.first(where: { $0.id == chat }), let why = LocalServices.Why(network.switches(of: chat), kept: row.fence?.on == true), !network.latest(chat).contains(where: { $0.run == run && $0.service == kind }) else { return }
        let now = Date()
        _ = network.record(NetFlow(id: NetworkWatch.newID(), chat: chat, run: run, started: now, ended: now, host: kind.name, address: kind.name, port: 0, seenBy: .proxy,
                                   chain: [row.tool, program], cause: .command(program), outcome: .blocked, detail: kind.words(why), service: kind))
    }
}
