import Foundation
import Synchronization

// MARK: Where the chat's model and the person's own proxy are

/// Where a chat's engine listens. What goes there is the local model's, which never goes through the chat's proxy.
struct NetEngine: Sendable, Equatable {
    var host: String
    var port: Int
    /// The engine's name, as the history keeps it: oMLX, Ollama, Custom Endpoint.
    var name: String

    /// Whether a connection to this address and port goes to the engine. Every loopback name is the same place.
    func serves(_ address: String, _ port: Int) -> Bool {
        guard port == self.port else { return false }
        let asked = NetEngine.bare(address), mine = NetEngine.bare(host)
        return asked == mine || (NetFlow.local(asked) && NetFlow.local(mine))
    }
    /// A host without the brackets of an IPv6 address, in small letters.
    static func bare(_ host: String) -> String {
        host.trimmingCharacters(in: CharacterSet(charactersIn: "[]")).lowercased()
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
        /// Hears of each connection as it opens, carries bytes and ends.
        var report: @Sendable (NetFlow) -> Void = { _ in }
        /// Whether the chat runs with Block Internet, asked at each request.
        var blocked: @Sendable (UUID) -> Bool = { _ in false }
        /// The chat's shell started, and the chat ended.
        var began: @Sendable (ChatNetwork) -> Void = { _ in }
        var ended: @Sendable (ChatNetwork) -> Void = { _ in }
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
    /// The app's words to the script, which no chat may take from the app's own environment.
    static let words: Set<String> = [proxyVariable, bypassVariable]

    let port: Int
    let setup: Setup
    private let core: Core

    /// Starts listening at once, on a random port of 127.0.0.1.
    init(_ setup: Setup) throws {
        let listener = try BenchProxy.listen()
        port = listener.port
        self.setup = setup
        core = Core(listener: listener.fd, port: listener.port, setup: setup)
        let core = core
        Thread.detachNewThread { core.accepting() }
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

    private final class Core: Sendable {
        struct State {
            var chat: UUID?
            var leader: ProcessEntry?
            var stopped = false
            var ended = false
            var connections = 0
            /// Sockets of connections under way, shut down when the chat ends.
            var sockets: Set<Int32> = []
            /// Address → the name it was looked up for, the newest at the end of `order`.
            var names: [String: String] = [:]
            var order: [String] = []
        }
        static let most = 256
        static let rememberedNames = 4_096
        let listener: Int32
        let port: Int
        let setup: Setup
        let state = Mutex(State())

        init(listener: Int32, port: Int, setup: Setup) {
            self.listener = listener
            self.port = port
            self.setup = setup
        }

        func stop() {
            state.withLock { state in
                state.stopped = true
                for socket in state.sockets { shutdown(socket, SHUT_RDWR) }
            }
        }

        func accepting() {
            while !state.withLock({ $0.stopped }) {
                guard Wire.wait(listener, Int16(POLLIN), 0.2) else { continue }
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
        }

        /// A socket of a connection under way, which the chat's end shuts down. False once the chat has ended.
        private func hold(_ fd: Int32) -> Bool {
            state.withLock { state in
                guard !state.stopped else { return false }
                state.sockets.insert(fd)
                return true
            }
        }
        private func release(_ fd: Int32) {
            state.withLock { _ = $0.sockets.remove(fd) }
            close(fd)
        }

        /// What a name was looked up as, for the socket observer. Not this Mac's own addresses, which many names share.
        private func remember(_ addresses: [String], for host: String) {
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
        static func answer(_ status: Int, _ text: String) -> [UInt8] {
            let body = Array((text + "\n").utf8)
            let reason = switch status {
            case 400: "Bad Request"
            case 403: "Forbidden"
            case 502: "Bad Gateway"
            default: "Service Unavailable"
            }
            let head = "HTTP/1.1 \(status) \(reason)\r\nContent-Type: text/plain; charset=utf-8\r\nContent-Length: \(body.count)\r\n"
                + "Connection: close\r\n\r\n"
            return Array(head.utf8) + body
        }
        private func refuse(_ client: Int32, _ status: Int, _ text: String) {
            _ = Wire.send(client, Core.answer(status, text), within: 5)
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
            if head.value("host") == nil { lines.append("Host: " + (target.host.contains(":") ? "[\(target.host)]" : target.host) + (target.port == 80 ? "" : ":\(target.port)")) }
            for field in head.fields where !hop.contains(field.name.lowercased()) && !named.contains(field.name.lowercased()) {
                lines.append(field.name + ": " + field.value)
            }
            lines.append("Connection: close")
            return Array((lines.joined(separator: "\r\n") + "\r\n\r\n").utf8)
        }

        /// One connection: whose it is, where it asks to go, and then the bytes both ways.
        func serve(_ client: Int32) {
            let started = Date()
            keepAlive(client)
            guard let (chat, leader) = state.withLock({ state in state.chat.flatMap { chat in state.leader.map { (chat, $0) } } }) else {
                return refuse(client, 403, "This proxy serves one \(appName) chat, which has not started.")
            }
            guard let peer = Core.peerPort(client),
                  let origin = NetChain.client(port: peer, proxyPort: port, leader: leader, mark: "HTTPS_PROXY=http://127.0.0.1:\(port)",
                                               tool: setup.tool) else {
                return refuse(client, 403, "This proxy serves one \(appName) chat, and this program is not part of it.")
            }
            var buffer: [UInt8] = []
            guard case .found(let end) = Wire.head(client, &buffer, limit: 64 << 10, patience: 60) else { return }
            guard let head = BenchProxy.Head.parse(buffer[..<end]), head.words.count == 3, head.words[2].hasPrefix("HTTP/1."),
                  let target = Core.target(head) else {
                return refuse(client, 400, "The chat's proxy takes CONNECT, and plain HTTP requests in absolute form.")
            }
            let early = Array(buffer[(end + 4)...])
            var flow = NetFlow(id: NetworkWatch.newID(), chat: chat, started: started, host: target.host,
                               address: ChatNetwork.joined(target.host, target.port), port: target.port, seenBy: .proxy, chain: origin.chain,
                               cause: NetCauses.cause(tool: setup.tool, host: target.host, port: target.port, origin: origin, engine: setup.engine))
            if setup.blocked(chat) && !ChatNetwork.loopback(target.host) && setup.engine?.serves(target.host, target.port) != true {
                refuse(client, 403, "Block Internet is on for this chat in \(appName): only this Mac and the local model are reachable.")
                flow.outcome = .blocked
                flow.ended = Date()
                setup.report(flow)
                return
            }

            // The far end: the person's proxy, or the host itself.
            let through = setup.upstream.flatMap { $0.bypasses(target.host) ? nil : $0 }
            let remote: Int32
            switch open(target, through: through) {
            case .connected(let fd, let address):
                remote = fd
                flow.address = address
            case .failed(let outcome, let why):
                refuse(client, 502, why)
                flow.outcome = outcome
                flow.ended = Date()
                setup.report(flow)
                return
            }
            defer { release(remote) }
            guard hold(remote) else { return }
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
                if !early.isEmpty {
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

        enum Opened {
            case connected(Int32, String)
            case failed(NetOutcome, String)
        }
        /// A connection to the host, or to the person's proxy, trying each address the name has.
        private func open(_ target: Target, through: NetUpstream?) -> Opened {
            let host = through?.host ?? target.host, port = through?.port ?? target.port
            let addresses = ChatNetwork.numeric(host) ? [host] : setup.resolve(host)
            guard !addresses.isEmpty else {
                return .failed(.refused, through == nil ? "No such host: \(host)." : "The proxy this Mac uses (\(host)) could not be found.")
            }
            if through == nil { remember(addresses, for: target.host) }
            for address in addresses {
                if let fd = Wire.connect(address, port, patience: 15) { return .connected(fd, ChatNetwork.joined(address, port)) }
            }
            return .failed(.refused, "\(host) refused the connection, or did not answer.")
        }

        /// Carries bytes both ways until both sides are done, and tells of the connection at most once a second.
        private func relay(_ client: Int32, _ remote: Int32, _ flow: inout NetFlow) {
            var clientOpen = true, remoteOpen = true
            var buffer = [UInt8](repeating: 0, count: 65536)
            let clock = ContinuousClock()
            var told = clock.now, changed = false
            while clientOpen || remoteOpen {
                var polls: [pollfd] = []
                if clientOpen { polls.append(pollfd(fd: client, events: Int16(POLLIN), revents: 0)) }
                if remoteOpen { polls.append(pollfd(fd: remote, events: Int16(POLLIN), revents: 0)) }
                let ready = poll(&polls, nfds_t(polls.count), 1000)
                if ready < 0 && errno != EINTR { break }
                for item in polls where item.revents != 0 {
                    let fromClient = item.fd == client
                    let count = read(item.fd, &buffer, buffer.count)
                    if count < 0 && (errno == EINTR || errno == EAGAIN) { continue }
                    if count <= 0 {
                        // That side has finished sending: the other is told, and may still answer.
                        if fromClient { clientOpen = false; shutdown(remote, SHUT_WR) } else { remoteOpen = false; shutdown(client, SHUT_WR) }
                        if count < 0 { clientOpen = false; remoteOpen = false }
                        continue
                    }
                    guard Wire.send(fromClient ? remote : client, Array(buffer[0 ..< count]), within: 300) else {
                        clientOpen = false; remoteOpen = false
                        break
                    }
                    if fromClient { flow.sent += Int64(count) } else { flow.received += Int64(count) }
                    changed = true
                }
                if changed, clock.now - told >= .seconds(1) {
                    setup.report(flow)
                    told = clock.now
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

    /// This Mac's own address: `localhost`, or a loopback address by its number. Not a name that only starts like one.
    static func loopback(_ host: String) -> Bool {
        let name = NetEngine.bare(host)
        if name == "localhost" || name == "::1" { return true }
        var address = in_addr()
        return inet_pton(AF_INET, name, &address) == 1 && UInt32(bigEndian: address.s_addr) >> 24 == 127
    }

    /// An address by its number, which needs no looking up.
    static func numeric(_ host: String) -> Bool {
        var four = in_addr(), six = in6_addr()
        return inet_pton(AF_INET, host, &four) == 1 || inet_pton(AF_INET6, host, &six) == 1
    }

    /// `host:port`, with brackets around an IPv6 address.
    static func joined(_ host: String, _ port: Int) -> String { (host.contains(":") ? "[\(host)]" : host) + ":\(port)" }
}
