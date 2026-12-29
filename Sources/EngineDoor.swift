import Foundation
import Synchronization

/// The way of a chat in the network's sandbox to its model: only the model's own requests reach the engine.
///
/// The engine runs outside of every chat's sandbox and has the internet. So such a chat doesn't reach it: its port is shut
/// (`LocalServices.shut`), and the chat has a door of its own instead, on a port of this Mac's loopback address and with a key of its own.
/// The door lets through what a harness asks of a model, by a list of the engine's addresses and of what a request may have in it
/// (`EngineAsk`), puts the engine's key in the place of the chat's, and passes the answer on as it comes. An address that the list doesn't
/// have is shut until the app knows it. A chat whose door can't open is not started.
///
/// The benchmark's proxy (`BenchProxy`) is its elder: how a request is taken apart and put together is that one's.
final class EngineDoor: Sendable, Equatable {
    struct Setup: Sendable {
        /// Where the engine listens on this Mac, and its key as it is at each request.
        var host: String
        var port: Int
        var key: @Sendable () -> String = { "" }
        var name: String
        var routes: Set<BenchProxy.Route>
        /// Whether the chat's internet is blocked as a whole, asked at each request: with only some sites blocked the engine may search the web for it.
        var blocked: @Sendable () -> Bool = { true }
        /// What holds the chat while its internet isn't blocked as a whole, asked at each request.
        var why: @Sendable () -> LocalServices.Why = { .sites }
        /// Its address as a chat without a door is told it. Mistral Vibe knows a conversation's model by that (`Recipe.vibe`).
        var known = ""
        /// Why a model can't be asked while it is: it runs elsewhere.
        var away: @Sendable (String) -> String? = { _ in nil }
        /// The app's folder, where the door has one of its own for what a harness is told of it. Gone with the door.
        var root: URL?
        var limits = Limits()
    }
    /// How much the door takes and how long it waits. The engine may be silent for as long as it likes, as without a door: a long prompt can take it hours.
    struct Limits: Sendable {
        var body = 512 << 20, head = 128 << 10, request = 60.0, connect = 10.0, connections = 128
    }
    enum Fault: LocalizedError, Equatable {
        case shut, tls(String), folder
        var errorDescription: String? {
            switch self {
            case .shut: "\(appName) could not open this chat’s own way to its model, so the chat was not started. Try again."
            case .tls(let name): "This chat is kept off the internet, off some sites or off the local network, and then its model has to answer by http on this Mac. \(name) answers by https, so the chat was not started."
            case .folder: "\(appName) could not write what this chat needs to find its model, so the chat was not started."
            }
        }
    }
    /// What was asked, for the checks and for the app's log: no word of a request or an answer.
    struct Record: Equatable, Sendable {
        var method: String, path: String, status: Int
        var refused: String?
        var cut: [String] = []
    }

    // MARK: The list

    /// The addresses at which an engine answers a harness, and those that the app's own launcher reads before a harness starts.
    static func routes(_ kind: EngineKind) -> Set<BenchProxy.Route> {
        let more: Set<BenchProxy.Route> = switch kind {
        case .omlx: []
        // A model's details and its loading, which the launcher asks for.
        case .ollama: BenchProxy.ollama.union([.init("POST", "/api/show"), .init("POST", "/api/generate")])
        case .splash, .endpoint: BenchProxy.endpoint
        }
        return BenchProxy.routes.union(more)
    }
    /// One model's entry in the list of models: the one address with a name in it.
    static func entry(_ path: String) -> Bool {
        path.hasPrefix("/v1/models/") && !path.contains("..") && path.dropFirst(11).wholeMatch(of: /[A-Za-z0-9]([A-Za-z0-9._:@+\/-]|%2[Ff])*/) != nil
    }
    /// The model that such an address names.
    static func entered(_ path: String) -> String { path.dropFirst(11).replacingOccurrences(of: "%2f", with: "/", options: .caseInsensitive) }

    // MARK: The engines' ports

    /// The ports of this Mac at which engines listen, as last looked: the chat's own and any other, as each of them has the internet. Shut to
    /// every chat in the sandbox (`LocalServices.shut`). Ollama's and LM Studio's usual ones are among them from the start, as the person may start
    /// either any time.
    static let ports = Mutex<Set<Int>>(usual)
    static let usual: Set<Int> = [OllamaEngine.standardPort, 1234]
    /// Looks for them: where the app's engines are said to be, and where programs that serve models listen now. Before each start.
    static func look(_ store: Store = Store(), table: [ProcessEntry] = ProcessTree.table()) {
        var found = usual
        for kind in EngineKind.allCases {
            guard let place = NetEngine.of(Engines.make(kind, store: store)), ChatNetwork.here(place.host) else { continue }
            found.insert(place.port)
        }
        // Each server of Splash's, also one that the app's chats don't use.
        found.formUnion(SplashServer.running(SplashSite.found(store.dir)).map(\.port))
        let me = getuid()
        for entry in table where entry.user == me && !entry.zombie {
            guard let path = ProcessTree.executable(of: entry.pid), serves(path, ProcessTree.arguments(of: entry.pid)) else { continue }
            found.formUnion(NetSockets.tcp(of: entry.pid).filter { $0.tcp && $0.remotePort == 0 && $0.localPort > 0 }.map(\.localPort))
        }
        ports.withLock { $0.formUnion(found) }
    }
    /// Whether a program serves models, by its file and its first words.
    static func serves(_ path: String, _ words: [String]) -> Bool {
        let low = path.lowercased(), name = (low as NSString).lastPathComponent
        return ["ollama", "omlx", "omlx-cli", "llama-server", "llamafile", "koboldcpp", "local-ai", "lms", "llmster"].contains(name)
            || ["/ollama.app/", "/omlx.app/", "/lm studio.app/", "/.lmstudio/"].contains(where: low.contains) || runsSplash(words)
            || words.dropFirst().prefix(3).contains { ["omlx.cli", "omlx", "mlx_lm.server", "mlx_vlm.server", "vllm", "llama_cpp.server"].contains(($0 as NSString).lastPathComponent) }
    }
    /// Splash's server is a program of Python's, by its module or by the launcher that becomes it.
    static func runsSplash(_ words: [String]) -> Bool {
        let first = words.prefix(8)
        return zip(first, first.dropFirst()).contains { $0 == "-m" && $1 == "server.server" } && words.contains("--serve-record")
            || first.contains { $0.hasSuffix("/install/launcher.py") } && first.contains("serve")
    }
    /// Whether an address of the web is one of theirs, for the browser beside such a chat.
    static func serves(_ url: URL) -> Bool {
        guard ["http", "https", "ws", "wss"].contains(url.scheme?.lowercased() ?? ""), let port = url.port, let host = url.host(percentEncoded: false) else { return false }
        return ports.withLock { $0.contains(port) } && (BrowserTab.loopback(host) || LocalNames.here(host) || ChatNetwork.here(host))
    }

    // MARK: Opening

    let setup: Setup
    let port: Int
    let folder: URL?
    /// The chat's key. It opens this door alone.
    let token: String
    private let core: Core
    /// It is Hermes Agent's, which all of its chats have.
    private let shared: Bool
    static func == (a: EngineDoor, b: EngineDoor) -> Bool { a === b }

    /// `place`: the port and the key it is to have, where it can.
    init(_ setup: Setup, at place: (port: Int, token: String)? = nil, shared: Bool = false) throws {
        guard let listener = place.flatMap({ Self.listen($0.port) }) ?? (try? BenchProxy.listen()) else { throw Fault.shut }
        self.setup = setup
        self.shared = shared
        port = listener.port
        folder = setup.root?.appendingPathComponent("doors/\(getpid())-\(listener.port)", isDirectory: true)
        token = place?.token ?? "shellstar-chat-" + BenchProxy.newToken().split(separator: "-").last!
        core = Core(listener: listener.fd, token: Array(token.utf8), setup: setup)
        let core = core
        let gone: @Sendable () -> Void = { [weak self] in
            guard let self, let hears = EngineDoor.fell.withLock({ $0 }) else { return }
            hears(self)
        }
        core.gone.withLock { $0 = gone }
        Thread.detachNewThread { core.accepting() }
        guard let folder else { return }
        do { try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700]) } catch { throw Fault.folder }
    }
    deinit { end() }
    /// The chat's run is over. The one that all chats of a harness have stays as long as one of them or the app has it: another that is open
    /// may still ask by it when the app has gone on to the next.
    func leave() { if !shared { end() } }
    /// Told of a door that takes nobody any more though its chat runs. The chat then has no way to its model, as the engine itself is shut to
    /// it: the app ends it and says so (`PickerState.fell`).
    static let fell = Mutex<(@Sendable (EngineDoor) -> Void)?>(nil)
    static let fallen = "This chat lost its own way to its model, so it was stopped. Nothing went out another way. Start it again to go on."
    #if TESTING
    /// As if macOS had taken its port.
    func breakDown() { core.breakDown() }
    #endif
    /// Nobody gets in any more, and what is under way ends.
    func end() {
        core.stop()
        // Once: Hermes Agent's next door has the same port, and so the same folder.
        guard cleared.withLock({ cleared in defer { cleared = true }; return !cleared }), let root = setup.root else { return }
        Self.clear(port, of: getpid(), in: root)
    }
    private let cleared = Mutex(false)
    /// Whether it still takes anybody.
    var stands: Bool { core.state.withLock { !$0.stopped } }
    /// A door's folder, and what the recipes wrote for its address beside that.
    private static func clear(_ port: Int, of pid: pid_t, in root: URL) {
        for name in ["doors/\(pid)-\(port)"] + Recipe.files(at: "http://127.0.0.1:\(port)") { try? FileManager.default.removeItem(at: root.appendingPathComponent(name)) }
    }
    var address: String { "http://127.0.0.1:\(port)" }

    /// The app's words to its launcher, which starts the harness at the door instead of at the engine (`EngineRun.doored`), and takes them
    /// out of what the harness gets. The key goes by the name that the harness reads it by.
    static let variable = "SHELLSTAR_DOOR", folderVariable = "SHELLSTAR_DOOR_FOLDER", knownVariable = "SHELLSTAR_DOOR_FOR"
    var environment: [String: String] {
        [Self.variable: address, Self.knownVariable: setup.known, Recipe.keyVariable: token].merging(folder.map { [Self.folderVariable: $0.path] } ?? [:]) { $1 }
    }

    /// The door of one run of a chat. Nil where the engine is on another computer: what that one does on the internet is not this Mac's.
    /// Throws where the chat can't have one, and then it isn't started.
    static func open(_ engine: (any Engine)?, tool: String, store: Store = Store(), blocked: @escaping @Sendable () -> Bool,
                     why: @escaping @Sendable () -> LocalServices.Why = { .sites }) throws -> EngineDoor? {
        guard let engine, let place = NetEngine.of(engine), ChatNetwork.here(place.host) else { return nil }
        if let endpoint = engine as? EndpointEngine, endpoint.settings.address?.scheme?.lowercased() == "https" { throw Fault.tls(engine.name) }
        ports.withLock { _ = $0.insert(place.port) }
        // Hermes Agent's chats have one gateway for all, which asks the model: so they have one door, for as long as the app runs.
        let shared = tool == HermesBrowser.tool
        if shared, let known = lasting.withLock({ $0 }), known.setup.port == place.port, known.setup.name == place.name {
            if known.stands { return known }
            // It fell. The next one has its port and its key again, by which Hermes knows its conversations.
            known.end()
        }
        var key: @Sendable () -> String = { "" }
        if engine is OMLXEngine { key = { (try? LocalSettings.load())?.token ?? "" } }
        // The Keychain may answer only after the chat has started.
        if let endpoint = engine as? EndpointEngine { key = { endpoint.key.isEmpty ? EndpointKeys.word(endpoint.settings.account).key : endpoint.key } }
        let clouds = engine.kind == .ollama ? Clouds(host: place.host, port: place.port) : nil
        let names = engine.kind == .endpoint ? Names(host: place.host, port: place.port, name: place.name, key: key) : nil
        var setup = Setup(host: place.host, port: place.port, key: key, name: place.name, routes: routes(engine.kind))
        setup.known = engine.target?.base ?? ""
        if !shared { (setup.blocked, setup.why) = (blocked, why) }
        if let clouds { setup.away = { clouds.away($0) } }
        if let names { setup.away = { names.away($0) } }
        setup.root = store.dir
        let door = try EngineDoor(setup, at: shared ? Self.place(store).map { ($0.port, $0.token) } : nil, shared: shared)
        if engine is OMLXEngine, let folder = door.folder {
            // The launcher reads oMLX's settings, which the sandbox has shut, for where it is and Claude Code's models: these are the chat's own.
            let real = try? LocalSettings.load()
            var tiers: [String: String] = [:]
            for (role, id) in real?.roles ?? [] { tiers[role.lowercased() + "_model"] = id }
            let server: [String: Any] = ["host": "127.0.0.1", "port": door.port]
            let written: [String: Any] = ["version": "1.0", "server": server, "auth": ["api_key": door.token], "claude_code": tiers]
            guard let data = try? JSONSerialization.data(withJSONObject: written, options: .sortedKeys),
                  FileManager.default.createFile(atPath: folder.appendingPathComponent(settings).path, contents: data, attributes: [.posixPermissions: 0o600]) else { throw Fault.folder }
        }
        if shared {
            lasting.withLock { $0 = door }
            keep(door, store)
        }
        return door
    }
    static let settings = "settings.json"
    private static let lasting = Mutex<EngineDoor?>(nil)

    // MARK: Hermes Agent's

    /// Hermes Agent keeps the address and the key of its model with each conversation, and goes on with it there alone. So the door that its
    /// chats share has both again after a quit, from a file that the account alone reads. The key opens this door and nothing else.
    private static let placeFile = "hermes-door"
    ///
    /// `older`: the ports of the doors before it, where that one's was taken. Conversations that began there have no way any more.
    private static func place(_ store: Store) -> (port: Int, token: String, older: [Int])? {
        let words = ((try? String(contentsOf: store.dir.appendingPathComponent(placeFile), encoding: .utf8)) ?? "").split(whereSeparator: \.isWhitespace).map(String.init)
        guard words.count >= 2, let port = Int(words[0]), (1024 ... 65535).contains(port), words[1].wholeMatch(of: /shellstar-chat-[0-9a-f]{64}/) != nil else { return nil }
        return (port, words[1], words.dropFirst(2).compactMap { Int($0) })
    }
    private static func keep(_ door: EngineDoor, _ store: Store) {
        let before = place(store), older = ((before.map { [$0.port] + $0.older } ?? []).filter { $0 != door.port }).prefix(20)
        let words = [String(door.port), door.token] + older.map(String.init)
        FileManager.default.createFile(atPath: store.dir.appendingPathComponent(placeFile).path, contents: Data((words.joined(separator: " ") + "\n").utf8), attributes: [.posixPermissions: 0o600])
    }
    /// Whether somebody else listens where the door is to be again.
    private static func taken(_ port: Int) -> Bool {
        if lasting.withLock({ $0?.port == port && $0?.stands == true }) { return false }
        guard let free = listen(port) else { return true }
        close(free.fd)
        return false
    }
    /// Why a conversation of Hermes Agent's can't go on: it began on the other way to the model. Nil when it can, and where nobody knows.
    /// `began`: the address of the model that Hermes keeps with it.
    static func crosses(_ began: URL?, blocked: Bool, store: Store = Store()) -> String? {
        guard let port = began?.port else { return nil }
        let kept = place(store), door = kept?.port == port
        if kept?.older.contains(port) == true || blocked && door && taken(port) {
            return "Hermes Agent goes on with a conversation only at the address that its model had when it began, and the one it had with Block Internet is gone. Start a new chat for it."
        }
        guard door != blocked else { return nil }
        // One from before 1.0.4 may well have run with Block Internet: it asked the engine itself then. So nothing is said of how it began,
        // and nobody is led to take the block off.
        let why = "Hermes Agent goes on with a conversation only at the address that its model had when it began, and this one's "
        return blocked ? why + "can't be reached with Block Internet on. Start a new chat for it."
            : why + "is there only with Block Internet on. Start a new chat, or switch Block Internet on here to go on."
    }
    /// A listener at this very port. Nil when somebody has it.
    private static func listen(_ port: Int) -> (fd: Int32, port: Int)? {
        let fd = socket(AF_INET, SOCK_STREAM, 0)
        guard fd >= 0 else { return nil }
        Wire.prepare(fd)
        var on: Int32 = 1
        setsockopt(fd, SOL_SOCKET, SO_REUSEADDR, &on, socklen_t(MemoryLayout<Int32>.size))
        var address = sockaddr_in()
        address.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        address.sin_family = sa_family_t(AF_INET)
        address.sin_port = in_port_t(port).bigEndian
        address.sin_addr.s_addr = inet_addr("127.0.0.1")
        let bound = withUnsafePointer(to: &address) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { bind(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size)) } }
        guard bound == 0, Darwin.listen(fd, 64) == 0 else { close(fd); return nil }
        return (fd, port)
    }
    #if TESTING
    /// As if the app had been started again.
    static func forget() {
        guard let door = lasting.withLock({ let door = $0; $0 = nil; return door }) else { return }
        door.end()
        // Its thread lets go of the port within a moment. After a quit nobody has it.
        usleep(400_000)
    }
    #endif

    /// What doors of an earlier run of the app left, as it ended without a word.
    static func sweep(_ store: Store = Store()) {
        for name in (try? FileManager.default.contentsOfDirectory(atPath: store.dir.appendingPathComponent("doors").path)) ?? [] {
            let parts = name.split(separator: "-").compactMap { Int32($0) }
            guard parts.count == 2, parts[0] > 0, kill(parts[0], 0) != 0, errno == ESRCH else { continue }
            clear(Int(parts[1]), of: parts[0], in: store.dir)
        }
    }
    /// Whether a gateway of Hermes Agent's that runs asks the model at the door that its chats have now. One that was left by the app's last
    /// run has a door that is gone.
    static func knows(_ gateway: ProcessEntry) -> Bool {
        guard let folder = lasting.withLock({ $0?.folder }) else { return false }
        return ProcessTree.environment(of: gateway.pid).contains("HERMES_MANAGED_DIR=" + folder.path)
    }

    /// The models that Ollama has on this Mac, as it lists them, asked for when a model is that the door hasn't heard of. Any other is refused:
    /// it runs in Ollama's cloud, or nobody knows where. So is every one while Ollama doesn't give its list.
    private final class Clouds: Sendable {
        private let host: String, port: Int
        private struct Known { var here: Set<String> = [], away: [String: String] = [:] }
        private let known = Mutex(Known())
        init(host: String, port: Int) { (self.host, self.port) = (host, port) }
        func away(_ model: String) -> String? {
            let shown = BenchParser.line(model, 80), choose = " Choose a model on this Mac, or turn Block Internet off."
            func runs(_ host: String) -> String { "\(shown) runs at \(host), and Block Internet is on for this chat." + choose }
            if OllamaEngine.cloud(model) { return runs("ollama.com") }
            let name = OllamaEngine.plain(model)
            if !heard(name), !look() { return "Ollama did not say which models it has on this Mac, so \(shown) was not asked. Block Internet is on for this chat." }
            return known.withLock { known in
                if let far = known.away[name] { return runs(far) }
                return known.here.contains(name) ? nil : "Ollama has no model called \(shown) on this Mac, and Block Internet is on for this chat." + choose
            }
        }
        private func heard(_ name: String) -> Bool { known.withLock { $0.here.contains(name) || $0.away[name] != nil } }
        /// Whether Ollama gave its list. It takes the place of the one before.
        private func look() -> Bool {
            guard let listed = EngineDoor.listed(host, port, "/api/tags")["models"] as? [[String: Any]] else { return false }
            var now = Known()
            for each in listed {
                guard let name = (each["name"] as? String).map(OllamaEngine.plain) else { continue }
                let far = each["remote_host"] as? String ?? "", other = each["remote_model"] as? String ?? ""
                if far.isEmpty && other.isEmpty { now.here.insert(name) } else { now.away[name] = URL(string: far)?.host() ?? "ollama.com" }
            }
            known.withLock { $0 = now }
            return true
        }
    }

    /// The models that a custom endpoint has, as it lists them. Some servers fetch one that they don't have from the internet, by the name that
    /// a request gives it. The chat's own model comes from the same list.
    private final class Names: Sendable {
        private let host: String, port: Int, name: String, key: @Sendable () -> String
        private let known = Mutex<Set<String>>([])
        init(host: String, port: Int, name: String, key: @escaping @Sendable () -> String) { (self.host, self.port, self.name, self.key) = (host, port, name, key) }
        func away(_ model: String) -> String? {
            // LM Studio has all of its models only at an address of its own.
            for path in ["/v1/models", "/api/v1/models"] where !known.withLock({ $0.contains(model) }) {
                let all = EngineDoor.listed(host, port, path, key: key())
                var found: Set<String> = []
                for each in ["data", "models"].flatMap({ all[$0] as? [[String: Any]] ?? [] }) {
                    found.formUnion(["id", "key", "name", "model"].compactMap { each[$0] as? String })
                    found.formUnion(each["aliases"] as? [String] ?? [])
                    found.formUnion((each["loaded_instances"] as? [[String: Any]] ?? []).compactMap { $0["id"] as? String })
                }
                known.withLock { $0.formUnion(found) }
            }
            guard !known.withLock({ $0.contains(model) }) else { return nil }
            return "\(name) has no model called \(BenchParser.line(model, 80)) in its list, and might fetch it from the internet. Block Internet is on for this chat."
        }
    }
    /// What an engine lists at one of its addresses. Empty when it doesn't say.
    private static func listed(_ host: String, _ port: Int, _ path: String, key: String = "") -> [String: Any] {
        guard let fd = Core.reach(host, port, patience: 3) else { return [:] }
        defer { close(fd) }
        let sent = key.isEmpty || !key.utf8.allSatisfy { $0 > 32 && $0 < 127 } ? "" : "Authorization: Bearer \(key)\r\n"
        guard Wire.send(fd, Array("GET \(path) HTTP/1.1\r\nHost: \(host):\(port)\r\n\(sent)Connection: close\r\n\r\n".utf8), within: 3) else { return [:] }
        var all: [UInt8] = [], body: [UInt8] = []
        // Until it is whole, as some keep the connection although asked not to.
        while all.count < 8 << 20, let more = Wire.receive(fd, patience: 5) {
            all += more
            guard let cut = Wire.blank(in: all), let head = BenchProxy.Head.parse(all[..<cut]) else { continue }
            body = Array(all[(cut + 4)...])
            if head.value("transfer-encoding")?.lowercased() == "chunked" {
                var chunks = BenchProxy.Chunks(), whole: [UInt8] = []
                chunks.feed(body[...], into: &whole)
                body = whole
                if chunks.done { break }
            } else if let length = head.value("content-length").flatMap({ Int($0) }), body.count >= length { break }
        }
        return (try? JSONSerialization.jsonObject(with: Data(body)) as? [String: Any]) ?? [:]
    }

    var records: [Record] { core.state.withLock { $0.records } }

    // MARK: Serving

    private final class Core: Sendable {
        struct State {
            var records: [Record] = []
            /// The connections of the chat's programs and to the engine, which end with the door.
            var open: Set<Int32> = []
            var stopped = false
        }
        let listener: Int32, token: [UInt8], setup: Setup
        let state = Mutex(State())
        /// What hears that the door has fallen.
        let gone = Mutex<(@Sendable () -> Void)?>(nil)

        init(listener: Int32, token: [UInt8], setup: Setup) {
            self.listener = listener
            self.token = token
            self.setup = setup
        }
        func stop() {
            state.withLock { state in
                state.stopped = true
                for fd in state.open { shutdown(fd, SHUT_RDWR) }
            }
        }
        /// Whether the connection counts from now on. Not once the door is shut.
        private func enter(_ fd: Int32, most: Int = .max) -> Bool {
            state.withLock { state in
                guard !state.stopped, state.open.count < most else { return false }
                return state.open.insert(fd).inserted
            }
        }
        private func leave(_ fd: Int32) {
            state.withLock { _ = $0.open.remove(fd) }
            close(fd)
        }
        func accepting() {
            defer { close(listener) }
            while !state.withLock({ $0.stopped }) {
                guard Wire.wait(listener, Int16(POLLIN), 0.2) else { continue }
                let client = accept(listener, nil, nil)
                guard client >= 0 else {
                    // Its port is gone, and nobody can ask here any more. Anything else passes: too many open files, a caller who left.
                    if [EBADF, ENOTSOCK, EINVAL, EOPNOTSUPP].contains(errno) {
                        if !state.withLock({ $0.stopped }), let told = gone.withLock({ $0 }) { told() }
                        return stop()
                    }
                    usleep(20_000)
                    continue
                }
                Wire.prepare(client)
                guard enter(client, most: setup.limits.connections * 2) else {
                    if !state.withLock({ $0.stopped }) { _ = Wire.send(client, BenchProxy.answer(503, "Too many requests to the model at once."), within: 2) }
                    close(client)
                    continue
                }
                Thread.detachNewThread { [self] in
                    serve(client)
                    leave(client)
                }
            }
        }

        #if TESTING
        func breakDown() {
            let nothing = Darwin.open("/dev/null", O_RDWR)
            dup2(nothing, listener)
            close(nothing)
        }
        #endif

        private func note(_ record: Record) {
            state.withLock { state in
                state.records.append(record)
                if state.records.count > 500 { state.records.removeFirst(state.records.count - 500) }
            }
        }

        /// The fields of a request's head that go on to the engine. The two with the key get the engine's.
        private static let fields: Set<String> = ["accept", "content-type", "user-agent", "anthropic-version", "anthropic-beta", "authorization", "x-api-key"]

        /// One connection, one request.
        private func serve(_ client: Int32) {
            let limits = setup.limits
            var record = Record(method: "", path: "", status: 0)
            func say(_ status: Int, _ why: String) {
                record.status = status
                record.refused = why
                note(record)
                _ = Wire.send(client, BenchProxy.answer(status, why), within: 5)
                shutdown(client, SHUT_WR)
                Wire.drain(client, most: limits.body, patience: 1)
            }
            var buffer: [UInt8] = []
            let end: Int
            switch Wire.head(client, &buffer, limit: limits.head, patience: limits.request) {
            case .found(let at): end = at
            case .tooLarge: return say(431, "The request's head is too large.")
            case .closed: return
            }
            guard let head = BenchProxy.Head.parse(buffer[..<end]), head.words.count == 3, head.words[2].hasPrefix("HTTP/1."), head.words[1].hasPrefix("/") else {
                return say(400, EngineAsk.unread)
            }
            let method = head.words[0], path = String(head.words[1].prefix { $0 != "?" })
            (record.method, record.path) = (String(method.prefix(16)), BenchParser.line(path, 200))
            // Whether anybody is there: harnesses ask it of the address itself. That is the door's to say, and says nothing.
            if ["GET", "HEAD"].contains(method), path == "/" {
                record.status = 200
                note(record)
                _ = Wire.send(client, Array("HTTP/1.1 200 OK\r\nContent-Type: text/plain\r\nContent-Length: \(method == "HEAD" ? 0 : 2)\r\nConnection: close\r\n\r\n\(method == "HEAD" ? "" : "ok")".utf8), within: 5)
                return
            }
            let route = BenchProxy.Route(method, path)
            if !BenchProxy.open.contains(route) {
                guard let given = BenchProxy.carried(head), BenchProxy.same(given, token) else { return say(401, "This chat's model takes only the key that \(appName) gave the chat.") }
            }
            guard setup.routes.contains(route) || method == "GET" && EngineDoor.entry(path) else {
                return say(403, "\(appName) lets this chat ask \(setup.name) for the model's answers only: \(record.method) \(record.path) is not one.")
            }

            // By a number of this Mac's in a network, that number can be another computer's once the Mac is in another one.
            guard ChatNetwork.here(setup.host) else {
                return say(502, "\(setup.name) is set up at \(setup.host), which is not this Mac any more, so nothing was sent there.")
            }
            // One model's entry names a model as a question to it does.
            if !setup.routes.contains(route), setup.blocked(), let why = setup.away(EngineDoor.entered(path)) { return say(403, why) }

            // The body, whole: what is asked for can stand at its very end.
            let lengths = Set(head.values("content-length")), codings = head.values("transfer-encoding").map { $0.lowercased() }
            guard lengths.count < 2, codings.isEmpty || codings == ["chunked"] && lengths.isEmpty, head.values("content-encoding").allSatisfy({ $0.lowercased() == "identity" }) else {
                return say(400, EngineAsk.unread)
            }
            let large = "The request is larger than \(limits.body >> 20) MB."
            if head.value("expect")?.lowercased() == "100-continue" { _ = Wire.send(client, Array("HTTP/1.1 100 Continue\r\n\r\n".utf8), within: 5) }
            var body: [UInt8] = []
            var rest = Array(buffer[(end + 4)...])
            if !codings.isEmpty {
                var chunks = BenchProxy.Chunks()
                chunks.feed(rest[...], into: &body)
                while !chunks.done {
                    if chunks.failed { return say(400, EngineAsk.unread) }
                    if body.count > limits.body { return say(413, large) }
                    guard let more = Wire.receive(client, patience: limits.request) else { return say(408, "The request did not arrive whole.") }
                    chunks.feed(more[...], into: &body)
                }
            } else if let text = lengths.first {
                guard let length = Int(text), length >= 0 else { return say(400, EngineAsk.unread) }
                guard length <= limits.body else { return say(413, large) }
                rest.reserveCapacity(length)
                while rest.count < length {
                    guard let more = Wire.receive(client, patience: limits.request) else { return say(408, "The request did not arrive whole.") }
                    rest += more
                }
                body = rest.count == length ? rest : Array(rest.prefix(length))
            }
            if method == "POST" {
                let blocked = setup.blocked(), ask = EngineAsk.judge(body, path: path, why: blocked ? .internet : setup.why(), away: blocked ? setup.away : { _ in nil })
                record.cut = ask.cut
                switch ask.verdict {
                case .refuse(let status, let why): return say(status, why)
                case .pass(let other): if let other { body = other }
                }
            } else if !body.isEmpty { return say(400, EngineAsk.unread) }

            guard let engine = Self.reach(setup.host, setup.port, patience: limits.connect) else {
                return say(502, "\(setup.name) does not answer at \(setup.host):\(setup.port).")
            }
            guard enter(engine) else { close(engine); return }
            defer { leave(engine) }
            // Nor does more of the head go on than the engine needs: what stands behind the address, and other fields, can ask for things too.
            var asked = head
            asked.words[1] = path
            asked.fields = head.fields.filter { Self.fields.contains($0.name.lowercased()) }
            let outgoing = BenchProxy.forwarded(asked, host: setup.host, port: setup.port, key: setup.key(), length: method == "POST" ? body.count : nil)
            guard Wire.send(engine, Array(outgoing.utf8) + body, within: 300) else { return say(502, "\(setup.name) did not take the request.") }
            body = []
            relay(engine, client, &record)
            note(record)
        }

        /// The answer, as it comes, until the engine ends it. A harness that hangs up ends the engine's work at once.
        private func relay(_ engine: Int32, _ client: Int32, _ record: inout Record) {
            var reply: [UInt8] = [], begun = false
            while true {
                var polls = [pollfd(fd: engine, events: Int16(POLLIN), revents: 0), pollfd(fd: client, events: Int16(POLLIN), revents: 0)]
                guard poll(&polls, 2, -1) >= 0 || errno == EINTR else { return }
                if polls[1].revents != 0 {
                    var scratch = [UInt8](repeating: 0, count: 4096)
                    if read(client, &scratch, scratch.count) <= 0 { return }
                }
                guard polls[0].revents != 0 else { continue }
                guard let chunk = Wire.receive(engine, patience: 0) else {
                    if !begun { _ = Wire.send(client, BenchProxy.answer(502, "\(setup.name) closed the connection without an answer."), within: 5); record.status = 502 }
                    return
                }
                if begun {
                    guard Wire.send(client, chunk, within: 3600) else { return }
                    continue
                }
                reply += chunk
                while !begun, let cut = Wire.blank(in: reply) {
                    guard let answer = BenchProxy.Head.parse(reply[..<cut]), answer.words.count >= 2, let status = Int(answer.words[1]) else {
                        _ = Wire.send(client, BenchProxy.answer(502, "\(setup.name) did not answer by HTTP."), within: 5)
                        record.status = 502
                        return
                    }
                    let after = Array(reply[(cut + 4)...])
                    guard Wire.send(client, Array(BenchProxy.relayed(answer).utf8) + ((100 ..< 200).contains(status) ? [] : after), within: 300) else { return }
                    record.status = status
                    if (100 ..< 200).contains(status) { reply = after } else { begun = true; reply = [] }
                }
                if !begun, reply.count > setup.limits.head {
                    _ = Wire.send(client, BenchProxy.answer(502, "\(setup.name)'s answer can't be read."), within: 5)
                    record.status = 502
                    return
                }
            }
        }

        /// A connection to the engine. By the name of this Mac it may listen at either of its two addresses.
        static func reach(_ host: String, _ port: Int, patience: Double) -> Int32? {
            let host = NetEngine.bare(host)
            guard ChatNetwork.here(host) else { return nil }
            for place in ChatNetwork.numeric(host) ? [host == "0.0.0.0" ? "127.0.0.1" : host] : ["127.0.0.1", "::1"] {
                if let fd = Wire.connect(place, port, patience: patience) { return fd }
            }
            return nil
        }
    }
}
