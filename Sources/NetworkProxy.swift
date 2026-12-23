import Foundation
import Synchronization

// MARK: Where the chat's model and the person's own proxy are

/// Where a chat's engine listens. What goes there is the model's, which never goes through the chat's proxy.
struct NetEngine: Sendable, Equatable {
    var host: String
    var port: Int
    /// The engine's name, as the history keeps it: oMLX, Ollama, Custom Endpoint.
    var name: String

    /// Whether a connection to this address and port goes to the engine. Every loopback name is the same place.
    func serves(_ address: String, _ port: Int) -> Bool {
        guard port == self.port else { return false }
        let asked = NetEngine.bare(address), mine = NetEngine.bare(host)
        return asked == mine || (ChatNetwork.loopback(asked) && ChatNetwork.loopback(mine))
    }
    /// Why a chat with Block Internet can't have this engine: its server is not on this Mac, or is named in a way that
    /// takes a look-up, which the block refuses as well. Nil when the chat can reach it.
    /// `running`: the chat runs without it, and goes on as it is.
    static func outside(_ engine: (any Engine)?, running: Bool = false) -> String? {
        guard let place = engine.flatMap(of), !ChatNetwork.here(place.host) else { return nil }
        return outside(host: place.host, running: running)
    }
    /// The host an engine answers at when that is not this Mac.
    static func elsewhere(_ engine: any Engine) -> String? {
        of(engine).flatMap { ChatNetwork.here($0.host) ? nil : $0.host }
    }
    static func outside(host: String, running: Bool = false) -> String {
        "Block Internet lets a chat reach only this Mac, and this chat's model is at \(host), "
            + (running ? "so it was not switched on. Choose a model on this Mac first."
                : "so the chat was not started. Turn Block Internet off for it, or choose a model on this Mac.")
    }
    /// A host without the brackets of an IPv6 address, in small letters.
    static func bare(_ host: String) -> String {
        host.trimmingCharacters(in: CharacterSet(charactersIn: "[]")).lowercased()
    }

    /// Its address when that is one of this Mac's own in a network, which a list of hosts to reach around a proxy has to
    /// name beside 127.0.0.1 (`around_proxy` in Shellstar.command). Nil for any other.
    static func own(_ engine: any Engine) -> String? {
        of(engine).map(\.host).flatMap { ChatNetwork.here($0) && ChatNetwork.numeric($0) && !["127.0.0.1", "0.0.0.0", "::1"].contains($0) ? $0 : nil }
    }

    /// Where an engine listens, as it says now. Nil when it cannot say.
    static func of(_ engine: any Engine) -> NetEngine? {
        guard let port = engine.port() else { return nil }
        let host: String
        if let endpoint = engine as? EndpointEngine {
            host = endpoint.settings.address?.host ?? "127.0.0.1"
        } else if let ollama = engine as? OllamaEngine {
            host = ollama.base.host ?? "127.0.0.1"
        } else if engine.kind == .omlx {
            host = (try? LocalSettings.load())?.host ?? "127.0.0.1"
        } else {
            host = "127.0.0.1"
        }
        return NetEngine(host: bare(host), port: port, name: engine.name)
    }
}

/// A proxy the person uses already, which a chat's proxy hands its connections on to. Only a plain HTTP proxy, with
/// no password and no automatic configuration.
struct NetUpstream: Sendable, Equatable {
    var host: String
    var port: Int
    /// The hosts it is not used for, as NO_PROXY or the system's exceptions list them.
    var bypass: [String] = []

    /// Whether a host is reached directly: this Mac, and what the person's own list leaves out.
    func bypasses(_ target: String) -> Bool {
        let name = NetEngine.bare(target)
        if NetFlow.local(name) { return true }
        return bypass.contains { entry in
            var rule = entry.trimmingCharacters(in: .whitespaces).lowercased()
            if rule == "*" { return true }
            if rule.hasPrefix("*") { rule.removeFirst() }
            if rule.hasPrefix(".") { return name.hasSuffix(rule) || name == String(rule.dropFirst()) }
            return !rule.isEmpty && (name == rule || name.hasSuffix("." + rule))
        }
    }

    /// `http://host:port`, or `host:port`. Nil for another scheme, a password, or no host.
    static func address(_ text: String) -> (host: String, port: Int)? {
        let trimmed = text.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty, printable(trimmed) else { return nil }
        guard let url = URL(string: trimmed.contains("://") ? trimmed : "http://" + trimmed),
              url.scheme?.lowercased() == "http", url.user == nil, url.password == nil,
              let host = url.host, !host.isEmpty else { return nil }
        let port = url.port ?? 1080
        guard (1 ... 65535).contains(port) else { return nil }
        return (NetEngine.bare(host), port)
    }

    /// A proxy that the person's shell files name for a chat's programs.
    enum Theirs: Equatable {
        /// The chat's proxy hands its connections on to it.
        case chain(NetUpstream)
        /// The chat's proxy can't: the chat keeps it, and goes around the chat's own. What it is, for the person to read.
        case leave(String)
    }
    /// What can be done with a value of HTTPS_PROXY or one like it, and of NO_PROXY. Nil for an empty one.
    static func theirs(_ value: String, bypass: String) -> Theirs? {
        let text = value.trimmingCharacters(in: .whitespaces)
        guard !text.isEmpty else { return nil }
        if let (host, port) = address(text) {
            return .chain(NetUpstream(host: host, port: port, bypass: bypass.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }))
        }
        let scheme = text.range(of: "://").map { text[..<$0.lowerBound].lowercased() } ?? "http"
        if scheme.hasPrefix("socks") { return .leave("a SOCKS proxy") }
        if scheme == "https" { return .leave("a proxy over HTTPS") }
        return .leave(text.contains("@") ? "a proxy with a password" : "a proxy \(appName) can't use")
    }

    /// The person's proxy variables, as the app was started with them. When the app runs in a watched chat, they are
    /// that chat's proxy, which takes the connections of every program of that chat, this app's included.
    static func from(environment values: [String: String]) -> NetUpstream? {
        for name in ["HTTPS_PROXY", "https_proxy", "HTTP_PROXY", "http_proxy", "ALL_PROXY", "all_proxy"] {
            guard let value = values[name], let (host, port) = address(value) else { continue }
            let list = values["NO_PROXY"] ?? values["no_proxy"] ?? ""
            return NetUpstream(host: host, port: port, bypass: list.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) })
        }
        return nil
    }
    /// The system's proxy settings: an HTTPS proxy, else an HTTP one. None while an automatic configuration is on.
    static func system() -> NetUpstream? {
        guard let settings = CFNetworkCopySystemProxySettings()?.takeRetainedValue() as? [String: Any] else { return nil }
        func on(_ key: CFString) -> Bool { (settings[key as String] as? NSNumber)?.boolValue == true }
        guard !on(kCFNetworkProxiesProxyAutoConfigEnable), !on(kCFNetworkProxiesProxyAutoDiscoveryEnable) else { return nil }
        let bypass = settings[kCFNetworkProxiesExceptionsList as String] as? [String] ?? []
        for (enable, host, port) in [(kCFNetworkProxiesHTTPSEnable, kCFNetworkProxiesHTTPSProxy, kCFNetworkProxiesHTTPSPort),
                                     (kCFNetworkProxiesHTTPEnable, kCFNetworkProxiesHTTPProxy, kCFNetworkProxiesHTTPPort)] where on(enable) {
            guard let name = settings[host as String] as? String, !name.isEmpty, printable(name),
                  let number = (settings[port as String] as? NSNumber)?.intValue, (1 ... 65535).contains(number) else { continue }
            return NetUpstream(host: NetEngine.bare(name), port: number, bypass: bypass)
        }
        return nil
    }
    /// What a chat's proxy hands on to: the person's variables, else the system's settings.
    static func current() -> NetUpstream? { from(environment: env) ?? system() }
}

// MARK: A chat's proxy

/// One run of a chat's way out to the network: a proxy on this Mac's loopback address, on a port of its own, which
/// the chat's programs are told of through the proxy variables. It takes CONNECT and plain HTTP requests in absolute
/// form, never decrypts anything, and keeps only where each connection went, which of the chat's programs made it,
/// and how many bytes went each way: no header, no path and nothing of what was sent.
///
/// Only the chat's programs may use it: a connection from any other program is refused, found by its port among the
/// sockets of the chat's processes. With Block Internet on, every request that does not stay on this Mac is refused,
/// and counted.
final class ChatNetwork: Sendable, Equatable {
    struct Setup: Sendable {
        /// The chat's harness, by oMLX's name for it.
        var tool: String
        var folder = ""
        var model = ""
        var engine: NetEngine? = nil
        /// The person's own proxy, which connections go on through.
        var upstream: NetUpstream? = nil
        /// How a name is looked up. The checks hand in one that knows only their own names.
        var resolve: @Sendable (String) -> [String] = ChatNetwork.lookUp
        /// Where a name leads that this Mac itself answers for. Nil for any other, which nobody is asked about.
        var named: @Sendable (String) -> [String]? = LocalNames.addresses
        /// Hears of each connection as it opens, carries bytes and ends.
        var report: @Sendable (NetFlow) -> Void = { _ in }
        /// Whether the chat runs with Block Internet, asked at each request.
        var blocked: @Sendable (UUID) -> Bool = { _ in false }
        /// The chat is kept to its folder with the internet closed to its harness and its commands, as Codex's own sandbox
        /// closes it (`FenceHarness.offline`). Its sandbox lets it reach this Mac, and so this proxy.
        var sealed = false
        /// The chat is kept to its folder.
        var kept = false
        /// The ports of this Mac that a chat which is held does not reach, with the internet closed to it or not: its sandbox's own
        /// list. The proxy is outside that, and would reach them for it. Nil: as they are for its harness now.
        var shut: (@Sendable (_ closed: Bool) -> [Int: LocalServices.Kind])?
        /// Whether the person lets the chat through to a site although it does (see `NetAllowance`), asked at each request.
        var allowed: @Sendable (UUID, NetAllowance) -> Bool = { _, _ in false }
        /// The sites the person blocked for the chat, and whether it reaches the local network, asked at each request.
        var rules: @Sendable (UUID) -> NetRules = { _ in NetRules() }
        /// Whether an address is on the internet, and how it is connected to. The checks have their own.
        var global: @Sendable (String) -> Bool = NetAddress.global
        var connect: @Sendable (String, Int) -> Int32? = { Wire.connect($0, $1, patience: 15) }
        /// Whether macOS is what keeps the app from a device on the local network, asked once a connection to one has failed. The
        /// app's own chats have `LocalNetworkAsk.holds`; a check never makes macOS ask the person.
        var held: @Sendable (String, Int) -> Bool = { _, _ in false }
        /// The chat's shell started, and the chat ended.
        var began: @Sendable (ChatNetwork) -> Void = { _ in }
        var ended: @Sendable (ChatNetwork) -> Void = { _ in }
        /// The chat's programs keep a proxy of the person's instead of this one, and what that is.
        var apart: @Sendable (UUID, String) -> Void = { _, _ in }
    }

    /// The variables that send a program's connections to the proxy, as the programs read them.
    static let variables = ["HTTPS_PROXY", "HTTP_PROXY", "ALL_PROXY", "https_proxy", "http_proxy", "all_proxy"]
    /// The hosts that go around it: this Mac and the engine.
    static let bypassVariables = ["NO_PROXY", "no_proxy"]
    /// Node 24 reads the proxy variables only with this.
    static let nodeVariable = "NODE_USE_ENV_PROXY"
    /// The app's word to the launcher script, which puts the variables back just before the harness starts, after
    /// the person's shell files ran (see `network_proxy` in Shellstar.command).
    static let proxyVariable = "SHELLSTAR_NET_PROXY", bypassVariable = "SHELLSTAR_NET_NO_PROXY"
    /// Where the script asks this proxy what to do with one of the person's own (see `Core.learn`).
    static let upstreamPath = "/upstream"
    /// The app's words to the script, which no chat may take from the app's own environment.
    static let words: Set<String> = [proxyVariable, bypassVariable]

    let port: Int
    let setup: Setup
    /// This run of the chat, which the history keeps apart from the chat's other runs in the same row.
    let run: UUID
    private let core: Core

    /// Starts listening at once, on a random port of 127.0.0.1.
    init(_ setup: Setup, run: UUID = UUID()) throws {
        self.run = run
        let listener = try BenchProxy.listen()
        port = listener.port
        self.setup = setup
        core = Core(listener: listener.fd, port: listener.port, setup: setup, run: run)
        let core = core
        Thread.detachNewThread { core.accepting() }
        // A model elsewhere is reached around the proxy, and a connection seen there has only its address: the name is
        // looked up once, so that the connection is known for the model's.
        if let host = setup.engine.map({ NetEngine.bare($0.host) }), !Self.numeric(host), !Self.loopback(host) {
            Thread.detachNewThread { core.remember(setup.resolve(host), for: host) }
        }
    }
    deinit { core.stop() }
    static func == (a: ChatNetwork, b: ChatNetwork) -> Bool { a === b }

    /// The proxy, as the variables name it.
    var address: String { "http://127.0.0.1:\(port)" }
    /// What every process of the chat carries in the environment it was started with, which marks it as the chat's
    /// when it has left the chat's process tree.
    var mark: String { "HTTPS_PROXY=" + address }
    /// This Mac, and the engine wherever it is.
    var bypass: String {
        var hosts = ["localhost", "127.0.0.1", "::1"]
        if let host = setup.engine.map({ NetEngine.bare($0.host) }), !host.isEmpty, !hosts.contains(host),
           host.unicodeScalars.allSatisfy({ CharacterSet.alphanumerics.contains($0) || ".:-".unicodeScalars.contains($0) }) {
            hosts.append(host)
        }
        return hosts.joined(separator: ",")
    }
    /// What the app hands the launcher script. The person's shell files run with their own proxy variables, and the
    /// script sets the chat's just before the harness starts (`harnessEnvironment`).
    func environment() -> [String: String] { [Self.proxyVariable: address, Self.bypassVariable: bypass] }
    /// The variables the harness starts with, and everything it runs.
    func harnessEnvironment() -> [String: String] {
        var result: [String: String] = [:]
        for name in Self.variables { result[name] = address }
        for name in Self.bypassVariables { result[name] = bypass }
        result[Self.nodeVariable] = "1"
        return result
    }
    /// The chat's shell has started: from now on its programs may use the proxy.
    func begin(chat: UUID, leader: ProcessEntry) {
        core.state.withLock { $0.chat = chat; $0.leader = leader }
        setup.began(self)
    }
    /// The chat has ended: the proxy stops listening, and every connection through it is closed.
    func end() {
        let first = core.state.withLock { state -> Bool in
            defer { state.ended = true }
            return !state.ended && state.chat != nil
        }
        core.stop()
        if first { setup.ended(self) }
    }
    /// A program that the app itself runs for the chat, such as its project's check, by its first process.
    struct Guest: Sendable {
        let id: UUID
        let entry: ProcessEntry
        /// What it is called in the chat's list, as a command of the chat's is: its first words.
        let name: String
        /// Whether it asked the proxy for anything, and what the rules stopped of that.
        fileprivate(set) var used = false
        fileprivate(set) var refused: [Refusal] = []
    }
    /// Where one of its connections was to go, and which rule stopped it.
    struct Refusal: Sendable, Equatable {
        var host: String
        var rule: NetStop
    }
    /// Lets such a program use the proxy, as the chat's own programs do and with the same rules. Only the app can say it, and
    /// says it before the program runs its first line. Nil once the chat has ended.
    func admit(_ entry: ProcessEntry, as name: String) -> UUID? {
        core.state.withLock { state in
            guard !state.ended, !state.stopped, state.chat != nil else { return nil }
            let guest = Guest(id: UUID(), entry: entry, name: name)
            state.guests.append(guest)
            return guest.id
        }
    }
    /// It is over: nothing of it is let in any more. What the proxy saw of it.
    @discardableResult func dismiss(_ id: UUID) -> Guest? {
        core.state.withLock { state in
            state.guests.firstIndex { $0.id == id }.map { state.guests.remove(at: $0) }
        }
    }
    /// The person took back a site that the chat was let through to, or blocked one: connections to it that are open end.
    func cut() { core.cut() }
    var chat: UUID? { core.state.withLock { $0.chat } }
    var leader: ProcessEntry? { core.state.withLock { $0.leader } }
    var stopped: Bool { core.state.withLock { $0.stopped } }
    /// The name the proxy looked up for an address, for a connection that went around it.
    func name(for address: String) -> String? { core.state.withLock { $0.names[NetEngine.bare(address)] } }
    /// Connections under way.
    var connections: Int { core.state.withLock { $0.connections } }

    /// The system's resolver: every address of a name, IPv4 first. A number is its own address.
    static func lookUp(_ host: String) -> [String] {
        var hints = addrinfo(ai_flags: AI_ADDRCONFIG, ai_family: AF_UNSPEC, ai_socktype: SOCK_STREAM, ai_protocol: IPPROTO_TCP,
                             ai_addrlen: 0, ai_canonname: nil, ai_addr: nil, ai_next: nil)
        var found: UnsafeMutablePointer<addrinfo>?
        guard getaddrinfo(host, nil, &hints, &found) == 0 else { return [] }
        defer { freeaddrinfo(found) }
        var four: [String] = [], six: [String] = []
        var item = found
        while let info = item?.pointee {
            var text = [CChar](repeating: 0, count: Int(NI_MAXHOST))
            if let address = info.ai_addr,
               getnameinfo(address, info.ai_addrlen, &text, socklen_t(text.count), nil, 0, NI_NUMERICHOST) == 0 {
                let name = NetSockets.text(text)
                if info.ai_family == AF_INET6 { if !six.contains(name) { six.append(name) } }
                else if !four.contains(name) { four.append(name) }
            }
            item = info.ai_next
        }
        return four + six
    }

    // MARK: Serving

    final class Core: Sendable {
        struct State {
            var chat: UUID?
            var leader: ProcessEntry?
            var guests: [Guest] = []
            var stopped = false
            var ended = false
            var connections = 0
            /// Sockets of connections under way, shut down when the chat ends.
            var sockets: Set<Int32> = []
            /// Of those, the far ends, as the chat's rules judge them again when they change.
            var reaches: [Int32: Reach] = [:]
            /// Address → the name it was looked up for, the newest at the end of `order`.
            var names: [String: String] = [:]
            var order: [String] = []
            /// The person's own proxy, which connections go on through: as the app knows it, or as their shell files say.
            var upstream: NetUpstream?
            /// A program has used the proxy, or the launcher has said which one the person has: it is settled.
            var settled = false
            /// A pipe that wakes the thread that takes connections.
            var wake: (Int32, Int32)?
        }
        static let most = 256
        static let rememberedNames = 4_096
        let listener: Int32
        let port: Int
        let setup: Setup
        let run: UUID
        let state = Mutex(State())

        init(listener: Int32, port: Int, setup: Setup, run: UUID) {
            self.listener = listener
            self.port = port
            self.setup = setup
            self.run = run
            var ends: [Int32] = [-1, -1]
            if pipe(&ends) == 0 {
                for end in ends { Wire.prepare(end) }
                state.withLock { $0.wake = (ends[0], ends[1]) }
            }
            state.withLock { $0.upstream = setup.upstream }
        }

        func stop() {
            state.withLock { state in
                state.stopped = true
                for socket in state.sockets { shutdown(socket, SHUT_RDWR) }
                if let wake = state.wake { _ = write(wake.1, [1], 1) }
            }
        }

        /// Takes connections until the chat ends. It sleeps until one comes or `stop` wakes it.
        func accepting() {
            let wake = state.withLock { $0.wake }
            while !state.withLock({ $0.stopped }) {
                var polls = [pollfd(fd: listener, events: Int16(POLLIN), revents: 0), pollfd(fd: wake?.0 ?? -1, events: Int16(POLLIN), revents: 0)]
                // Without the pipe it looks for the end itself.
                guard poll(&polls, 2, wake == nil ? 200 : -1) > 0, polls[0].revents != 0 else { continue }
                let client = accept(listener, nil, nil)
                guard client >= 0 else { continue }
                Wire.prepare(client)
                let admitted = state.withLock { state -> Bool in
                    guard !state.stopped, state.connections < Core.most else { return false }
                    state.connections += 1
                    state.sockets.insert(client)
                    return true
                }
                guard admitted else {
                    _ = Wire.send(client, Core.answer(503, "The chat's proxy has too many connections at once."), within: 2)
                    close(client)
                    continue
                }
                Thread.detachNewThread { [self] in
                    serve(client)
                    state.withLock { $0.sockets.remove(client); $0.connections -= 1 }
                    close(client)
                }
            }
            close(listener)
            state.withLock { state in
                if let wake = state.wake { close(wake.0); close(wake.1) }
                state.wake = nil
            }
        }

        /// A socket of a connection under way, which the chat's end shuts down. False once the chat has ended.
        private func hold(_ fd: Int32, as reach: Reach) -> Bool {
            state.withLock { state in
                guard !state.stopped else { return false }
                state.sockets.insert(fd)
                state.reaches[fd] = reach
                return true
            }
        }
        private func release(_ fd: Int32) {
            state.withLock { $0.sockets.remove(fd); $0.reaches[fd] = nil }
            close(fd)
        }
        /// Shuts down what the person no longer lets through. A socket is closed only once it is out of `reaches`.
        func cut() {
            state.withLock { state in
                guard let chat = state.chat else { return }
                let rules = setup.rules(chat), blocked = setup.blocked(chat)
                for (fd, reach) in state.reaches where !stands(reach, chat, rules, blocked) { shutdown(fd, SHUT_RDWR) }
            }
        }

        /// A far end: where the chat asked to go, and what let it.
        struct Reach {
            var host: NetSite.Host
            /// The address it leads to is on the local network. Not known of one that the person's own proxy leads to.
            var near = false
            /// The site the person lets through although the rest is blocked.
            var pass: NetAllowance?
        }
        /// Whether a connection that was let through still would be.
        private func stands(_ reach: Reach, _ chat: UUID, _ rules: NetRules, _ blocked: Bool) -> Bool {
            if let pass = reach.pass { return blocked && setup.allowed(chat, pass) && rules.covering(pass.host) == nil }
            if case .name(let name) = reach.host, rules.covering(name) != nil { return false }
            if reach.near { return rules.lan ?? !blocked }
            if case .address(let number) = reach.host, !rules.sites.isEmpty { return ChatNetwork.here(number) }
            return true
        }

        /// What the chat's rules make of a request.
        enum Gate {
            /// `addresses`: the only ones to connect to. `direct`: not through the person's own proxy.
            case through(Reach, addresses: [String]?, direct: Bool)
            case stop(NetStop, String)
            /// A name in `.local` that no device answers to.
            case missing(String)
        }
        /// The reason in a few words that a header can have: fixed ones, never a name that a program asked for.
        static func phrase(_ rule: NetStop) -> String? {
            switch rule {
            case .internet: "Internet blocked for this chat in \(appName)"
            case .site: "Site blocked for this chat in \(appName)"
            case .lan: "Local network blocked for this chat in \(appName)"
            case .macos: "Local network not allowed in macOS yet"
            case .unnamed, .other: nil
            }
        }
        /// What a port of this Mac belongs to that the chat does not reach, and why. Nil for any other, and in a chat that nothing holds.
        private func shut(_ port: Int, _ chat: UUID) -> (kind: LocalServices.Kind, why: LocalServices.Why)? {
            let switches = NetSwitches(blocked: setup.blocked(chat), rules: setup.rules(chat)), closed = switches.enclosed || setup.sealed
            guard closed || setup.kept, let why = LocalServices.Why(switches, kept: setup.kept || setup.sealed) else { return nil }
            let ports = setup.shut?(closed) ?? LocalServices.shut(tool: setup.tool, home: homeURL.path, closed: closed)
            return ports[port].map { ($0, why) }
        }
        static func offline(_ lan: Bool) -> String {
            "Block Internet is on for this chat in \(appName): only this Mac" + (lan ? ", the local model and devices on the local network" : " and the local model") + " are reachable."
        }
        /// The one place where it is decided what of a chat's connections goes on. In a chat that runs in the sandbox there is
        /// no other way out. This Mac is always reached, also by the names it answers for itself (`LocalNames`). The rules go by names: with a site blocked, a number is refused, which
        /// could be that site's, and so is what only a look-up would take for one.
        ///
        /// With Block Internet no name is looked up but one the person let through, and those the local network answers
        /// itself: a look-up reaches the servers of whoever has the name.
        func gate(_ target: Target, _ origin: NetOrigin, _ upstream: NetUpstream?, chat: UUID, offer: (NetAllowance) -> Void) -> Gate {
            let blocked = setup.blocked(chat), rules = setup.rules(chat), host = NetSite.host(target.host)
            guard !ChatNetwork.here(target.host) else { return .through(Reach(host: host), addresses: nil, direct: false) }
            // Named for who can switch it: a program, or its model, else looks for the fault at the device.
            let lan = rules.lan ?? !blocked, closed = "Local Network is off for this chat in \(appName), so \(target.host) was not reached. The person can switch it on, on the chat's Network page."
            // A name of this Mac's own files is this Mac, on any port, or the device they send it to. It is connected to what was
            // found here, so it can't turn into another place afterwards.
            if blocked || setup.sealed || !rules.isEmpty, case .name(let name) = host, rules.covering(name) == nil, let found = setup.named(name) {
                if found.isEmpty { return .missing("The name server on this Mac does not know \(target.host).") }
                if found.allSatisfy(ChatNetwork.mine) { return .through(Reach(host: host), addresses: found, direct: true) }
                if !setup.sealed, found.allSatisfy({ ChatNetwork.mine($0) || NetAddress.near($0) }) {
                    return lan ? .through(Reach(host: host, near: true), addresses: found, direct: true) : .stop(.lan, closed)
                }
            }
            if setup.sealed, !blocked {
                return .stop(.internet, "Keep to This Folder is on for this chat in \(appName), which closes the internet to \(Harness.named(setup.tool).name) and its commands.")
            }
            if !blocked, rules.isEmpty { return .through(Reach(host: host), addresses: nil, direct: false) }
            if case .name(let name) = host, let site = rules.covering(name) {
                // One that the person blocked by its own name they may let through instead.
                if blocked, let pass = self.offer(target, origin, upstream, chat: chat) { offer(pass) }
                return .stop(.site, "The person blocked \(site) for this chat, on its Network page in \(appName). Don't try another way. If you need it, say so in the chat.")
            }
            if blocked {
                if NetSite.device(host) {
                    guard lan else { return .stop(.lan, closed) }
                    let found = near(host)
                    // Nothing found: macOS may have refused to look, which is no block of the chat's.
                    if found.isEmpty { return setup.held(target.host, target.port) ? .stop(.macos, LocalNetworkAsk.told(target.host)) : .missing(LocalNetworkAsk.missing(target.host)) }
                    if found.allSatisfy(NetAddress.near) { return .through(Reach(host: host, near: true), addresses: found, direct: true) }
                }
                guard let pass = self.offer(target, origin, upstream, chat: chat) else { return .stop(.internet, Self.offline(lan)) }
                offer(pass)
                guard setup.allowed(chat, pass) else { return .stop(.internet, Self.offline(lan)) }
                // Looked up once, and connected to what was found: a name that first says one thing and then another leads
                // nowhere else. One that leads to this Mac or its network, by any of its addresses, is not let through.
                let found = setup.resolve(pass.host)
                guard found.allSatisfy(setup.global) else {
                    return .stop(.internet, "Block Internet is on for this chat in \(appName), and \(pass.host) is on this Mac's own network.")
                }
                return .through(Reach(host: host, pass: pass), addresses: found, direct: true)
            }
            switch host {
            case .odd: return .stop(.unnamed, "This chat has sites blocked, or its local network off, in \(appName): a host is reached by its plain name.")
            case .address(let number):
                let inside = !setup.global(number)
                if inside { return lan ? .through(Reach(host: host, near: true), addresses: nil, direct: false) : .stop(.lan, closed) }
                return rules.sites.isEmpty ? .through(Reach(host: host), addresses: nil, direct: false)
                    : .stop(.unnamed, "This chat has sites blocked in \(appName): the rest is reached by name, not by number.")
            case .name(let name):
                if !lan, NetSite.device(host) { return .stop(.lan, closed) }
                let far = upstream.map { !$0.bypasses(name) } ?? false
                // The person's own proxy looks the name up itself, and what it finds nobody here sees. Here it is asked for
                // too, for a name that leads to the local network by any of its addresses.
                let found = lan && far ? [] : setup.resolve(name)
                if !found.isEmpty, found.allSatisfy(ChatNetwork.mine) { return .through(Reach(host: host), addresses: found, direct: true) }
                let inside = !found.allSatisfy(setup.global)
                if inside, !lan { return .stop(.lan, closed) }
                return .through(Reach(host: host, near: inside), addresses: far ? nil : found, direct: false)
            }
        }
        /// Where a device on the local network is (`NetSite.device`): by its number, or by a name of one word in `.local`, which the
        /// devices of the network answer for themselves. One may say an address elsewhere.
        private func near(_ device: NetSite.Host) -> [String] {
            switch device {
            case .address(let number): [number]
            case .name(let name): setup.resolve(name)
            case .odd: []
            }
        }
        private static let unlet = "macOS did not let it through"

        /// Whether what a program says first in a tunnel is for the site it asked for. A site let through takes TLS alone,
        /// with its own name and no other hidden behind it; with sites blocked, whatever names another site than the one asked for is refused.
        static func fits(_ hello: NetHello, _ reach: Reach) -> Bool {
            if let pass = reach.pass { return hello == .tls(pass.host) }
            switch hello {
            case .tls(let said), .hidden(let said), .http(let said):
                guard let said else { return true }
                if case .name(let name) = reach.host { return said == name }
                return !reach.near ? said == Self.word(reach.host) : true
            case .other: return true
            case .more, .broken: return false
            }
        }
        private static func word(_ host: NetSite.Host) -> String? {
            switch host {
            case .name(let name), .address(let name): name
            case .odd: nil
            }
        }
        /// Holds back what the program sends until it has said whom it is for, and hands it on when that fits. What the far
        /// end says meanwhile goes on: some speak first. Nil when both have to end, else what was sent.
        private func greet(_ client: Int32, _ remote: Int32, _ early: [UInt8], _ reach: Reach, _ flow: inout NetFlow, other: () -> Void) -> Bool {
            var held = early
            while true {
                let hello = NetHello.read(held)
                if hello != .more {
                    guard Self.fits(hello, reach) else {
                        flow.outcome = .blocked
                        flow.stopped = .other
                        other()
                        // TLS's own word for it, access denied, for what waits for an answer in TLS.
                        if held.first == 0x16 { _ = Wire.send(client, [0x15, 3, 3, 0, 2, 2, 49], within: 2) }
                        return false
                    }
                    guard Wire.send(remote, held, within: 300) else { return false }
                    flow.sent += Int64(held.count)
                    return true
                }
                var polls = [pollfd(fd: client, events: Int16(POLLIN), revents: 0), pollfd(fd: remote, events: Int16(POLLIN), revents: 0)]
                guard poll(&polls, 2, -1) >= 0 || errno == EINTR else { return false }
                if polls[1].revents != 0 {
                    guard let said = Wire.receive(remote, patience: 1), !said.isEmpty, Wire.send(client, said, within: 300) else { return false }
                    flow.received += Int64(said.count)
                }
                if polls[0].revents != 0 {
                    guard let more = Wire.receive(client, patience: 1), !more.isEmpty else { return false }
                    held += more
                }
            }
        }

        /// What the person could let through of a connection that Block Internet stops. Nil for one that can't be: only a
        /// tunnel to port 443 of a site by its name is; not to where the chat's model runs, nor to where the harness is
        /// known to send its statistics or to look for updates, when it asked itself. Not through the person's own proxy either, which looks the name
        /// up where nobody here sees it. And not for a harness whose tools run in a gateway: what they ask for does not come
        /// this way, and letting it through would do nothing.
        func offer(_ target: Target, _ origin: NetOrigin, _ upstream: NetUpstream?, chat: UUID) -> NetAllowance? {
            guard target.tunnel, target.port == 443, !NetworkGateway.harnesses.contains(setup.tool),
                  let pass = NetAllowance(host: target.host, commands: origin.command != nil),
                  setup.rules(chat).covering(pass.host).map({ $0 == pass.site }) ?? true, setup.engine.map({ NetAllowance.name($0.host) != pass.host }) ?? true, upstream.map({ $0.bypasses(pass.host) }) ?? true,
                  pass.commands || !NetCauses.aside(tool: setup.tool, host: pass.host) else { return nil }
            return pass
        }

        /// What a name was looked up as, for the socket observer. Not this Mac's own addresses, which many names share.
        func remember(_ addresses: [String], for host: String) {
            guard !ChatNetwork.loopback(host), !addresses.contains(NetEngine.bare(host)) else { return }
            state.withLock { state in
                for address in addresses where !ChatNetwork.loopback(address) {
                    if state.names.updateValue(host, forKey: address) == nil { state.order.append(address) }
                }
                if state.order.count > Core.rememberedNames {
                    for old in state.order.prefix(state.order.count - Core.rememberedNames) { state.names[old] = nil }
                    state.order.removeFirst(state.order.count - Core.rememberedNames)
                }
            }
        }

        /// The proxy's own answer, as plain text.
        /// `rule`: what a refusal is by. For an encrypted address many programs show little of an answer: Python and wget what stands
        /// beside the number (`phrase`), curl, git and Node the number alone. Claude Code's WebFetch says "proxy refused the
        /// connection" whatever stands there, unless the header is one it knows: then it names the site and says that it is blocked.
        static func answer(_ status: Int, _ text: String, rule: NetStop? = nil) -> [UInt8] {
            let body = Array((text + "\n").utf8)
            let reason = switch status {
            case 200: "OK"
            case 400: "Bad Request"
            case 403: "Forbidden"
            case 502: "Bad Gateway"
            default: "Service Unavailable"
            }
            let head = "HTTP/1.1 \(status) \(rule.flatMap(phrase) ?? reason)\r\nContent-Type: text/plain; charset=utf-8\r\nContent-Length: \(body.count)\r\n"
                + (rule == nil || status != 403 ? "" : "X-Proxy-Error: blocked-by-allowlist\r\n") + "Connection: close\r\n\r\n"
            return Array(head.utf8) + body
        }
        /// `unheard`: nothing was read of the client yet. It is read first, though nothing of it goes on: an answer that comes and ends
        /// before a program has noticed that it is connected is taken for no connection at all. On a busy Mac curl said so 210 times
        /// of 3000, and never when it was read first.
        private func refuse(_ client: Int32, _ status: Int, _ text: String, rule: NetStop? = nil, unheard: Bool = false) {
            if unheard { _ = Wire.receive(client, patience: 10) }
            _ = Wire.send(client, Core.answer(status, text, rule: rule), within: 5)
            shutdown(client, SHUT_WR)
            Wire.drain(client, most: 1 << 20, patience: 0.5)
        }

        /// Where a request asks to go.
        struct Target {
            var host: String
            var port: Int
            /// CONNECT: a tunnel. Otherwise the request's head as it goes on, and its first line's path.
            var tunnel: Bool
        }
        /// How long a request says it is, as far as the proxy reads one: any program of the chat can write anything there.
        static func length(_ head: BenchProxy.Head) -> Int { min(max(head.value("content-length").flatMap { Int($0) } ?? 0, 0), 16 << 10) }
        static func target(_ head: BenchProxy.Head) -> Target? {
            let method = head.words[0].uppercased(), uri = head.words[1]
            if method == "CONNECT" {
                guard let (host, port) = hostPort(uri, standard: nil) else { return nil }
                return Target(host: host, port: port, tunnel: true)
            }
            guard uri.lowercased().hasPrefix("http://") else { return nil }
            let rest = uri.dropFirst(7)
            let authority = rest.prefix { $0 != "/" && $0 != "?" && $0 != "#" }
            guard !authority.contains("@"), let (host, port) = hostPort(String(authority), standard: 80) else { return nil }
            return Target(host: host, port: port, tunnel: false)
        }
        /// `host:port`, `[v6]:port`, or a host alone where a port is understood.
        static func hostPort(_ text: String, standard: Int?) -> (String, Int)? {
            var host = text, port = standard
            if text.hasPrefix("[") {
                guard let close = text.firstIndex(of: "]") else { return nil }
                host = String(text[text.index(after: text.startIndex) ..< close])
                let after = text[text.index(after: close)...]
                if after.hasPrefix(":") { port = Int(after.dropFirst()) } else if !after.isEmpty { return nil }
            } else if let colon = text.lastIndex(of: ":") {
                host = String(text[..<colon])
                port = Int(text[text.index(after: colon)...])
            }
            host = host.lowercased()
            guard let port, (1 ... 65535).contains(port), !host.isEmpty, host.count <= 253,
                  host.unicodeScalars.allSatisfy({ CharacterSet.alphanumerics.contains($0) || ".-_:".unicodeScalars.contains($0) }) else { return nil }
            return (host, port)
        }
        /// The head that goes on to the far end: in origin form to a server, as it came to another proxy. The proxy's
        /// own fields go, and the connection carries this one request.
        static func forwarded(_ head: BenchProxy.Head, target: Target, upstream: Bool) -> [UInt8] {
            var uri = head.words[1]
            if !upstream {
                let rest = uri.dropFirst(7)
                let path = rest.drop { $0 != "/" && $0 != "?" }
                uri = path.isEmpty ? "/" : (path.hasPrefix("?") ? "/" + path : String(path))
            }
            let hop: Set<String> = ["proxy-connection", "proxy-authorization", "connection", "keep-alive"]
            let named = Set(head.values("connection").flatMap { $0.split(separator: ",") }.map { $0.trimmingCharacters(in: .whitespaces).lowercased() })
            var lines = ["\(head.words[0]) \(uri) \(head.words[2])"]
            do { lines.append("Host: " + (target.host.contains(":") ? "[\(target.host)]" : target.host) + (target.port == 80 ? "" : ":\(target.port)")) }
            // The site the request is for is the one it was let through to, whatever its own field says.
            for field in head.fields where field.name.lowercased() != "host" && !hop.contains(field.name.lowercased()) && !named.contains(field.name.lowercased()) {
                lines.append(field.name + ": " + field.value)
            }
            lines.append("Connection: close")
            return Array((lines.joined(separator: "\r\n") + "\r\n\r\n").utf8)
        }

        /// One connection: whose it is, where it asks to go, and then the bytes both ways.
        func serve(_ client: Int32) {
            let started = Date()
            keepAlive(client)
            guard let (chat, leader, guests) = state.withLock({ state in state.chat.flatMap { chat in state.leader.map { (chat, $0, state.guests) } } }) else {
                return refuse(client, 403, "This proxy serves one \(appName) chat, which has not started.", unheard: true)
            }
            guard let peer = Core.peerPort(client),
                  let origin = NetChain.client(port: peer, proxyPort: port, leader: leader, guests: guests, mark: "HTTPS_PROXY=http://127.0.0.1:\(port)",
                                               tool: setup.tool) else {
                return refuse(client, 403, "This proxy serves one \(appName) chat, and this program is not part of it.", unheard: true)
            }
            if let guest = origin.guest {
                state.withLock { state in
                    if let index = state.guests.firstIndex(where: { $0.id == guest }) { state.guests[index].used = true }
                }
            }
            var buffer: [UInt8] = []
            guard case .found(let end) = Wire.head(client, &buffer, limit: 64 << 10, patience: 60) else { return }
            let head = BenchProxy.Head.parse(buffer[..<end]).flatMap { $0.words.count == 3 && $0.words[2].hasPrefix("HTTP/1.") ? $0 : nil }
            var early = Array(buffer[(end + 4)...])
            if let head, head.words[0] == "POST", head.words[1] == ChatNetwork.upstreamPath {
                let length = Core.length(head)
                while early.count < length, let more = Wire.receive(client, patience: 5) { early += more }
                return learn(client, String(decoding: early.prefix(length), as: UTF8.self), chat: chat)
            }
            guard let head, let target = Core.target(head) else {
                return refuse(client, 400, "The chat's proxy takes CONNECT, and plain HTTP requests in absolute form.")
            }
            let upstream = state.withLock { $0.settled = true; return $0.upstream }
            var flow = NetFlow(id: NetworkWatch.newID(), chat: chat, run: run, started: started, host: target.host,
                               address: ChatNetwork.joined(target.host, target.port), port: target.port, seenBy: .proxy, chain: origin.chain,
                               cause: NetCauses.cause(tool: setup.tool, host: target.host, port: target.port, origin: origin, engine: setup.engine))
            if origin.shared { flow.detail = NetworkGateway.shared(setup.tool) }
            // Before the program hears of it: it may end at that word, and what it came to is judged by this.
            func note(_ rule: NetStop?) {
                guard let guest = origin.guest, let rule else { return }
                state.withLock { state in
                    guard let index = state.guests.firstIndex(where: { $0.id == guest }), state.guests[index].refused.count < 40 else { return }
                    state.guests[index].refused.append(Refusal(host: target.host, rule: rule))
                }
            }
            func stop(_ status: Int, _ why: String, _ outcome: NetOutcome, _ rule: NetStop? = nil) {
                note(rule)
                refuse(client, status, why, rule: rule)
                flow.outcome = outcome
                flow.stopped = rule
                flow.ended = Date()
                setup.report(flow)
            }
            /// A service on this Mac that is shut: the page lists it with the reason, as one that the sandbox refused.
            func shutStop(_ kind: LocalServices.Kind, _ why: LocalServices.Why) {
                refuse(client, 403, kind.words(why))
                (flow.service, flow.detail, flow.outcome, flow.ended) = (kind, kind.words(why), .blocked, Date())
                setup.report(flow)
            }
            let held = shut(target.port, chat)
            if let held, ChatNetwork.loopback(target.host) || ChatNetwork.mine(target.host) { return shutStop(held.kind, held.why) }
            let reach: Reach, direct: Bool
            var addresses: [String]?
            switch gate(target, origin, upstream, chat: chat, offer: { flow.allowance = $0 }) {
            case .stop(.macos, let why): return stop(502, why, .failed(Self.unlet), .macos)
            case .stop(let rule, let why): return stop(403, why, .blocked, rule)
            case .missing(let why): return stop(502, why, .refused)
            case .through(let made, let known, let straight): (reach, addresses, direct) = (made, known, straight)
            }

            // The far end: the person's proxy, or the host itself.
            let through = direct ? nil : upstream.flatMap { $0.bypasses(target.host) ? nil : $0 }
            // A name that leads to this Mac, or a number only a look-up takes for one. It is connected to what was found: at the next
            // question the name may say something else. The person's own proxy would come back here with it as well.
            if let held {
                let found = addresses ?? setup.resolve(target.host)
                if found.contains(where: ChatNetwork.mine) { return shutStop(held.kind, held.why) }
                if through == nil { addresses = found }
            }
            let remote: Int32
            switch open(target, through: through, at: addresses) {
            case .connected(let fd, let address):
                remote = fd
                flow.address = address
            case .failed(let outcome, let why, let rule): return stop(502, why, outcome, rule)
            }
            defer { release(remote) }
            guard hold(remote, as: reach) else { return }
            // Changed while it was connecting: from here on `cut` finds it.
            let rules = setup.rules(chat), blocked = setup.blocked(chat)
            guard stands(reach, chat, rules, blocked) else {
                return stop(403, "\(appName) no longer lets this chat through to \(target.host).", .blocked, blocked ? .internet : .site)
            }
            keepAlive(remote)

            var leftover: [UInt8] = []
            if target.tunnel {
                if let through {
                    let ask = "CONNECT \(ChatNetwork.joined(target.host, target.port)) HTTP/1.1\r\nHost: \(ChatNetwork.joined(target.host, target.port))\r\n\r\n"
                    var reply: [UInt8] = []
                    guard Wire.send(remote, Array(ask.utf8), within: 30), case .found(let cut) = Wire.head(remote, &reply, limit: 64 << 10, patience: 60),
                          let answer = BenchProxy.Head.parse(reply[..<cut]), answer.words.count >= 2, let status = Int(answer.words[1]) else {
                        refuse(client, 502, "The proxy this Mac uses (\(through.host):\(through.port)) did not answer.")
                        flow.outcome = .failed("no answer from \(through.host)")
                        flow.ended = Date()
                        setup.report(flow)
                        return
                    }
                    guard (200 ..< 300).contains(status) else {
                        refuse(client, 502, "The proxy this Mac uses (\(through.host):\(through.port)) answered \(status).")
                        flow.outcome = .failed("\(through.host) answered \(status)")
                        flow.ended = Date()
                        setup.report(flow)
                        return
                    }
                    leftover = Array(reply[(cut + 4)...])
                }
                guard Wire.send(client, Array("HTTP/1.1 200 Connection Established\r\n\r\n".utf8), within: 30) else { return }
                if reach.pass != nil || !rules.sites.isEmpty {
                    if !leftover.isEmpty, Wire.send(client, leftover, within: 300) { flow.received += Int64(leftover.count) }
                    leftover = []
                    setup.report(flow)
                    guard greet(client, remote, early, reach, &flow, other: { note(.other) }) else {
                        if flow.outcome == .open { flow.outcome = .closed }
                        flow.ended = Date()
                        return setup.report(flow)
                    }
                } else if !early.isEmpty {
                    guard Wire.send(remote, early, within: 300) else { return }
                    flow.sent += Int64(early.count)
                }
            } else {
                let outgoing = Core.forwarded(head, target: target, upstream: through != nil) + early
                guard Wire.send(remote, outgoing, within: 300) else {
                    flow.outcome = .failed("the far end took nothing")
                    flow.ended = Date()
                    setup.report(flow)
                    return
                }
                flow.sent += Int64(outgoing.count)
            }
            if !leftover.isEmpty, Wire.send(client, leftover, within: 300) { flow.received += Int64(leftover.count) }
            setup.report(flow)
            relay(client, remote, &flow)
            flow.ended = Date()
            if flow.outcome == .open { flow.outcome = .closed }
            setup.report(flow)
        }

        /// The launcher script, just before the harness starts, says which proxy the person's shell files name: its address
        /// in the first line and what goes around it in the second. The answer is "use" when the chat's own proxy takes the
        /// chat's connections, and hands them on to that one; "leave" when it can't, and the person's stays as it is. A chat
        /// with Block Internet always uses its own, which refuses what leaves the Mac: another proxy would not.
        private func learn(_ client: Int32, _ text: String, chat: UUID) {
            let lines = text.split(separator: "\n", maxSplits: 2, omittingEmptySubsequences: false).map(String.init)
            var leave: String?
            if !setup.sealed, !setup.blocked(chat), setup.rules(chat).isEmpty, let theirs = NetUpstream.theirs(lines[0], bypass: lines.count > 1 ? lines[1] : "") {
                state.withLock { state in
                    // Once, and before any program of the chat has connected: no program sends the others elsewhere.
                    guard !state.settled else { return }
                    state.settled = true
                    switch theirs {
                    case .chain(let upstream): state.upstream = upstream
                    case .leave(let what): leave = what
                    }
                }
            }
            if let leave { setup.apart(chat, leave) }
            refuse(client, 200, leave == nil ? "use" : "leave")
        }

        enum Opened {
            case connected(Int32, String)
            case failed(NetOutcome, String, NetStop? = nil)
        }
        /// A connection to the host, or to the person's proxy, trying each address the name has.
        /// `at`: its addresses, looked up already, and no others.
        private func open(_ target: Target, through: NetUpstream?, at known: [String]? = nil) -> Opened {
            let host = through?.host ?? target.host, port = through?.port ?? target.port
            // This Mac's own names go to its loopback address, whatever a look-up would say.
            let addresses = known ?? (ChatNetwork.numeric(host) ? [host] : ChatNetwork.loopback(host) ? ["127.0.0.1", "::1"] : setup.resolve(host))
            guard !addresses.isEmpty else {
                if through == nil, NetSite.device(NetSite.host(host)) {
                    return setup.held(host, port) ? .failed(.failed(Self.unlet), LocalNetworkAsk.told(host), .macos) : .failed(.refused, LocalNetworkAsk.missing(host))
                }
                return .failed(.refused, through == nil ? "No such host: \(host)." : "The proxy this Mac uses (\(host)) could not be found.")
            }
            if through == nil { remember(addresses, for: target.host) }
            for address in addresses {
                if let fd = setup.connect(address, port) { return .connected(fd, ChatNetwork.joined(address, port)) }
            }
            if through == nil, let near = addresses.first(where: NetFlow.near), setup.held(near, port) {
                return .failed(.failed(Self.unlet), LocalNetworkAsk.told(host), .macos)
            }
            return .failed(.refused, "\(host) refused the connection, or did not answer.")
        }

        /// One way of a connection: what was read at one end and the other has not taken yet.
        private struct Way {
            var bytes = [UInt8](repeating: 0, count: 65536)
            var start = 0, end = 0
            /// The end it reads from may still send.
            var open = true
            var holds: Bool { start < end }

            /// Reads what is there. False when the connection is broken.
            mutating func fill(from fd: Int32) -> Bool {
                let count = bytes.withUnsafeMutableBytes { read(fd, $0.baseAddress, $0.count) }
                if count < 0 { return errno == EINTR || errno == EAGAIN }
                (start, end) = (0, count)
                if count == 0 { open = false }
                return true
            }
            /// Hands on what the other end takes now, and says how much. Nil when the connection is broken.
            mutating func empty(into fd: Int32) -> Int? {
                let count = bytes.withUnsafeBytes { write(fd, $0.baseAddress! + start, end - start) }
                if count < 0 { return errno == EINTR || errno == EAGAIN ? 0 : nil }
                start += count
                return count
            }
        }
        /// Carries bytes both ways until both sides are done, and tells of the connection at most once a second. Neither way
        /// waits for the other: an end that is busy sending, and takes nothing meanwhile, is still read from.
        private func relay(_ client: Int32, _ remote: Int32, _ flow: inout NetFlow) {
            for fd in [client, remote] { _ = fcntl(fd, F_SETFL, fcntl(fd, F_GETFL) | O_NONBLOCK) }
            var out = Way(), back = Way()
            let clock = ContinuousClock()
            var told = clock.now, moved = told, changed = false
            func events(_ reads: Way, _ writes: Way) -> Int16 {
                (reads.open && !reads.holds ? Int16(POLLIN) : 0) | (writes.holds ? Int16(POLLOUT) : 0)
            }
            /// One end is ready: what the other way holds goes into it, and what it has is read and handed on.
            func turn(_ fd: Int32, _ other: Int32, reads: inout Way, writes: inout Way, sent: inout Int64, received: inout Int64) -> Bool {
                if writes.holds {
                    guard let count = writes.empty(into: fd) else { return false }
                    received += Int64(count)
                }
                if reads.open, !reads.holds {
                    guard reads.fill(from: fd) else { return false }
                    // That side has finished sending: the other is told, and may still answer.
                    if !reads.open { shutdown(other, SHUT_WR) }
                    if reads.holds {
                        guard let count = reads.empty(into: other) else { return false }
                        sent += Int64(count)
                    }
                }
                return true
            }
            while out.open || back.open || out.holds || back.holds {
                let wants = (events(out, back), events(back, out)), before = flow.sent + flow.received
                // An end nothing is wanted of is left out: poll would tell of its hanging up again and again.
                var polls = [pollfd(fd: wants.0 == 0 ? -1 : client, events: wants.0, revents: 0),
                             pollfd(fd: wants.1 == 0 ? -1 : remote, events: wants.1, revents: 0)]
                if poll(&polls, 2, 1000) < 0 && errno != EINTR { break }
                if polls[0].revents != 0 { guard turn(client, remote, reads: &out, writes: &back, sent: &flow.sent, received: &flow.received) else { break } }
                if polls[1].revents != 0 { guard turn(remote, client, reads: &back, writes: &out, sent: &flow.received, received: &flow.sent) else { break } }
                let now = clock.now
                if flow.sent + flow.received != before { changed = true; moved = now }
                if now - moved >= .seconds(300), out.holds || back.holds { break }
                if changed, now - told >= .seconds(1) {
                    setup.report(flow)
                    told = now
                    changed = false
                }
            }
        }

        private func keepAlive(_ fd: Int32) {
            var on: Int32 = 1
            _ = setsockopt(fd, SOL_SOCKET, SO_KEEPALIVE, &on, socklen_t(MemoryLayout<Int32>.size))
        }
        static func peerPort(_ fd: Int32) -> Int? {
            var address = sockaddr_storage(), size = socklen_t(MemoryLayout<sockaddr_storage>.size)
            let got = withUnsafeMutablePointer(to: &address) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { getpeername(fd, $0, &size) } }
            guard got == 0 else { return nil }
            return withUnsafePointer(to: &address) { pointer in
                switch Int32(pointer.pointee.ss_family) {
                case AF_INET: pointer.withMemoryRebound(to: sockaddr_in.self, capacity: 1) { Int(UInt16(bigEndian: $0.pointee.sin_port)) }
                case AF_INET6: pointer.withMemoryRebound(to: sockaddr_in6.self, capacity: 1) { Int(UInt16(bigEndian: $0.pointee.sin6_port)) }
                default: nil
                }
            }
        }
    }

    /// This Mac's own address: `localhost` and names under it, a loopback address by its number, or `0.0.0.0`, which
    /// servers print and a connection takes to this Mac. Not a name that only starts like one.
    static func loopback(_ host: String) -> Bool {
        let name = NetEngine.bare(host)
        if name == "localhost" || name.hasSuffix(".localhost") || name == "::1" || name == "::" || name == "0.0.0.0" { return true }
        var address = in_addr()
        return inet_pton(AF_INET, name, &address) == 1 && UInt32(bigEndian: address.s_addr) >> 24 == 127
    }
    /// This Mac by its number or as `localhost`: loopback, or an address one of its own interfaces has now, which the
    /// sandbox of Block Internet lets through as well.
    static func here(_ host: String) -> Bool {
        let name = NetEngine.bare(host)
        return loopback(name) || numeric(name) && NetSockets.ownAddresses().contains(name)
    }

    /// Whether an address by its number leads to this Mac: loopback in any of its forms, one of its own interfaces', and the
    /// address of none, which a connection takes to this Mac.
    static func mine(_ address: String) -> Bool {
        let bare = String(NetEngine.bare(address).prefix { $0 != "%" })
        var four = in_addr(), six = in6_addr()
        func here(_ number: UInt32) -> Bool { number >> 24 == 127 || number == 0 }
        if inet_pton(AF_INET, bare, &four) == 1 { return here(UInt32(bigEndian: four.s_addr)) || NetSockets.ownAddresses().contains(bare) }
        guard inet_pton(AF_INET6, bare, &six) == 1 else { return false }
        let bytes = withUnsafeBytes(of: &six) { Array($0) }, last = bytes[12...].reduce(UInt32(0)) { $0 << 8 | UInt32($1) }
        // An IPv4 address written for IPv6, in the form of today and in the old one, `::1` and `::` among them.
        if bytes[0 ..< 10].allSatisfy({ $0 == 0 }), [[0xFF, 0xFF], [0, 0]].contains(Array(bytes[10 ..< 12])) {
            return last <= 1 || here(last) || NetSockets.ownAddresses().contains([24, 16, 8, 0].map { String(last >> $0 & 0xFF) }.joined(separator: "."))
        }
        var text = [CChar](repeating: 0, count: Int(INET6_ADDRSTRLEN))
        guard inet_ntop(AF_INET6, &six, &text, socklen_t(text.count)) != nil else { return false }
        return NetSockets.ownAddresses().contains(NetSockets.text(text))
    }

    /// An address by its number, which needs no looking up.
    static func numeric(_ host: String) -> Bool {
        var four = in_addr(), six = in6_addr()
        return inet_pton(AF_INET, host, &four) == 1 || inet_pton(AF_INET6, host, &six) == 1
    }

    /// `host:port`, with brackets around an IPv6 address.
    static func joined(_ host: String, _ port: Int) -> String { (host.contains(":") ? "[\(host)]" : host) + ":\(port)" }
}
