import Foundation
import Synchronization

// MARK: How a chat gets its proxy

/// What gives each new chat a proxy of its own, read as each chat starts: nil while the app does not watch, and in
/// the checks unless they set their own (`ChatSetup.network`).
enum NetworkWiring {
    struct Setup: Sendable {
        /// Hears of each connection, from any thread.
        var report: @Sendable (NetFlow) -> Void
        /// Whether a chat runs with Block Internet, asked at each request.
        var blocked: @Sendable (UUID) -> Bool = { _ in false }
        /// Whether the person lets it through to a site all the same, asked at each request.
        var allowed: @Sendable (UUID, NetAllowance) -> Bool = { _, _ in false }
        /// The chat's blocked sites, and its local network, asked at each request.
        var rules: @Sendable (UUID) -> NetRules = { _ in NetRules() }
        /// Whether macOS keeps the app from a device on the local network, asked where a connection to one failed.
        var held: @Sendable (String, Int) -> Bool = { _, _ in false }
        /// The person's own proxy, as it is when a chat starts.
        var upstream: @Sendable () -> NetUpstream? = { NetUpstream.current() }
        var began: @Sendable (ChatNetwork) -> Void = { _ in }
        var ended: @Sendable (ChatNetwork) -> Void = { _ in }
        /// A chat's programs keep the person's own proxy, which is not one the chat's proxy can hand on to.
        var apart: @Sendable (UUID, String) -> Void = { _, _ in }
        /// A proxy could not be started: the chat runs unwatched.
        var trouble: @Sendable (String) -> Void = { _ in }
    }
    private static let state = Mutex<Setup?>(nil)
    static var active: Setup? { state.withLock { $0 } }
    static func activate(_ setup: Setup?) { state.withLock { $0 = setup } }

    /// What of this Mac's ports a chat's proxy shuts, with the internet closed or open: as the chat's sandbox has them from this start on, and
    /// the engines' as the app knows them at each request. One that was started since has the internet as well.
    static func ports(tool: String, home: String, own: Set<Int>) -> @Sendable (_ closed: Bool) -> [Int: LocalServices.Kind] {
        let open = LocalServices.shut(tool: tool, home: home, own: own), closed = LocalServices.shut(tool: tool, home: home, own: own, closed: true)
        return { asked in
            guard asked else { return open }
            return closed.merging(EngineDoor.ports.withLock { $0 }.subtracting(own).map { ($0, .engine) }) { old, _ in old }
        }
    }
    /// A chat's proxy and the variables that send the chat's programs to it. Nil without a setup, or when no
    /// proxy could be started.
    static func make(_ setup: Setup?, tool: String, folder: String, model: String, engine: (any Engine)?, door: EngineDoor? = nil, sealed: Bool = false, kept: Bool = false, own: Set<Int> = [],
                     home: String = homeURL.path, run: UUID = UUID()) -> ChatNetwork? {
        guard let setup else { return nil }
        // A chat with a door of its own finds its model there, and what goes there is the model's.
        let place = engine.flatMap(NetEngine.of).map { place in door.map { NetEngine(host: "127.0.0.1", port: $0.port, name: place.name) } ?? place }
        do {
            return try ChatNetwork(ChatNetwork.Setup(tool: tool, folder: folder, model: model, engine: place, upstream: setup.upstream(),
                                                     report: setup.report, blocked: setup.blocked, sealed: sealed, kept: kept, shut: ports(tool: tool, home: home, own: own), allowed: setup.allowed, rules: setup.rules, held: setup.held,
                                                     began: setup.began, ended: setup.ended, apart: setup.apart), run: run)
        } catch {
            setup.trouble("\(appName) could not start a chat's proxy, so that chat's connections are not watched.")
            return nil
        }
    }
}

// MARK: The app's watch

/// Watches the window's chats' connections while Watch Network Traffic is on, and keeps them in the history while
/// Keep Network History is on. The app makes one as it starts; the checks make their own parts.
@MainActor final class NetworkWatch {
    let hub: NetworkHub
    private let shared: Shared
    private let sockets: NetworkSockets
    private let historyFile: URL
    private let wires: Bool
    private var tidying: Task<Void, Never>?

    /// What the proxies' and the socket observer's threads use.
    final class Shared: Sendable {
        struct State {
            var blocked: Set<UUID> = []
            var allowed: [UUID: [String: SitePass]] = [:]
            var rules: [UUID: NetRules] = [:]
            var history: NetworkHistory?
            /// The chats whose proxy runs, by their network.
            var live: [ObjectIdentifier: ChatNetwork] = [:]
            var pending: [Key: NetFlow] = [:]
            var scheduled = false
        }
        struct Key: Hashable { var chat: UUID; var id: Int64 }
        let state = Mutex(State())
        /// Hands what came in to the hub, at most twice a second.
        let deliver: @MainActor @Sendable ([NetFlow]) -> Void

        init(deliver: @escaping @MainActor @Sendable ([NetFlow]) -> Void) { self.deliver = deliver }

        func send(_ flow: NetFlow) {
            let first = state.withLock { state -> Bool in
                state.pending[Key(chat: flow.chat, id: flow.id)] = flow
                defer { state.scheduled = true }
                return !state.scheduled
            }
            guard first else { return }
            Task { @MainActor [self] in
                try? await Task.sleep(for: .milliseconds(500))
                flush()
            }
        }
        @MainActor func flush() {
            let flows = state.withLock { state -> [NetFlow] in
                defer { state.pending = [:]; state.scheduled = false }
                return state.pending.values.sorted { $0.id < $1.id }
            }
            if !flows.isEmpty { deliver(flows) }
        }
    }

    nonisolated private static let counter = Mutex<Int64>(0)
    /// A connection's id, unique in this run of the app.
    nonisolated static func newID() -> Int64 { counter.withLock { $0 += 1; return $0 } }

    /// `wires`: new chats get a proxy from this watch. The checks make chats with their own setup instead.
    init(hub: NetworkHub, historyFile: URL = NetworkHistory.standardFile, wires: Bool = true, scanOnly: Bool = false) {
        self.hub = hub
        self.historyFile = historyFile
        self.wires = wires
        let shared = Shared(deliver: { [weak hub] flows in
            guard let hub else { return }
            for flow in flows { hub.watched(flow) }
        })
        self.shared = shared
        sockets = NetworkSockets(scanOnly: scanOnly, report: { shared.send($0) }, trouble: { [weak hub] text in
            Task { @MainActor in hub?.problem = text }
        }, untraced: { [weak hub] chats in
            Task { @MainActor in hub?.lost(chats) }
        })
        // At once, and not at the next look: what is taken back is so from this moment, open connections too.
        hub.allowances = { [shared] allowed in
            let live = shared.state.withLock { state -> [ChatNetwork] in
                state.allowed = allowed
                return Array(state.live.values)
            }
            for network in live { network.cut() }
        }
        hub.allowances?(hub.listed.mapValues(\.passes))
        hub.gates = { [shared] rules in
            let live = shared.state.withLock { state -> [ChatNetwork] in
                state.rules = rules
                return Array(state.live.values)
            }
            for network in live { network.cut() }
        }
        hub.gates?(hub.rules)
        sync()
        // Off, what was kept before still goes when its time is up.
        if hub.history == nil, fm.fileExists(atPath: historyFile.path) { NetworkHistory(file: historyFile)?.tidy() }
        observe()
    }

    /// Starts the app's watch, which follows the hub's policy from then on.
    static func start(hub: NetworkHub) -> NetworkWatch { NetworkWatch(hub: hub) }

    /// Stops watching new chats and closes the history, with what waits written first. Chats that run keep their
    /// proxy until they end.
    func stop() {
        if wires { NetworkWiring.activate(nil) }
        shared.flush()
        hub.history?.settle()
        tidying?.cancel()
        tidying = nil
        setHistory(nil)
    }

    /// What the wiring hands each new chat.
    var setup: NetworkWiring.Setup {
        let shared = shared, sockets = sockets
        return NetworkWiring.Setup(
            report: { shared.send($0) },
            blocked: { chat in shared.state.withLock { $0.blocked.contains(chat) } },
            allowed: { chat, asked in shared.state.withLock { $0.allowed[chat]?[asked.site]?.covers(asked) == true } },
            rules: { chat in shared.state.withLock { $0.rules[chat] ?? NetRules() } },
            held: { LocalNetworkAsk.holds($0, $1) },
            began: { [weak hub] network in
                guard let chat = network.chat else { return }
                let history = shared.state.withLock { state -> NetworkHistory? in
                    state.live[ObjectIdentifier(network)] = network
                    return state.history
                }
                history?.began(NetworkWatch.record(network, chat: chat, blocked: shared.state.withLock { $0.blocked.contains(chat) }))
                sockets.watch(network)
                let run = network.run
                Task { @MainActor in hub?.serves?(chat, run, true) }
            },
            ended: { [weak hub] network in
                sockets.forget(network)
                let history = shared.state.withLock { state -> NetworkHistory? in
                    state.live[ObjectIdentifier(network)] = nil
                    return state.history
                }
                guard let chat = network.chat else { return }
                let run = network.run
                Task { @MainActor in hub?.serves?(chat, run, false) }
                // The connections' last news goes first, so that the history's last word on the chat is its end.
                Task { @MainActor in
                    try? await Task.sleep(for: .milliseconds(600))
                    shared.flush()
                    history?.ended(network.run)
                }
            },
            apart: { [weak hub] chat, what in Task { @MainActor in hub?.apart(chat, what) } },
            trouble: { [weak hub] text in Task { @MainActor in hub?.problem = text } })
    }

    nonisolated static func record(_ network: ChatNetwork, chat: UUID, blocked: Bool) -> NetworkHistory.Chat {
        NetworkHistory.Chat(id: chat, project: network.setup.folder, harness: network.setup.tool, model: network.setup.model,
                            engine: network.setup.engine?.name ?? "", started: Date(), ended: nil, blocked: blocked, run: network.run)
    }

    /// Follows the policy and Block Internet.
    private func observe() {
        withObservationTracking {
            _ = hub.policy
            _ = hub.blocked
        } onChange: { [weak self] in
            Task { @MainActor in
                self?.sync()
                self?.observe()
            }
        }
    }
    private func sync() {
        let blocked = hub.blocked
        shared.state.withLock { $0.blocked = blocked }
        let policy = hub.policy
        if wires { NetworkWiring.activate(policy.watch ? setup : nil) }
        if policy.keepHistory && policy.watch {
            if hub.history == nil { setHistory(NetworkHistory(file: historyFile)) }
        } else if hub.history != nil {
            setHistory(nil)
        }
    }
    private func setHistory(_ history: NetworkHistory?) {
        let live = shared.state.withLock { state -> [ChatNetwork] in
            state.history = history
            return Array(state.live.values)
        }
        hub.history = history
        guard let history else { tidying?.cancel(); tidying = nil; return }
        // Chats that run already are kept from now on.
        let blocked = hub.blocked
        for network in live {
            if let chat = network.chat { history.began(Self.record(network, chat: chat, blocked: blocked.contains(chat))) }
        }
        tidying?.cancel()
        let shared = shared
        tidying = Task { [weak history] in
            while !Task.isCancelled {
                let running = Set(shared.state.withLock { $0.live.values.filter { $0.chat != nil }.map(\.run) })
                history?.tidy(running: running)
                try? await Task.sleep(for: .seconds(6 * 3600))
            }
        }
    }
}

// MARK: The hub's part

extension NetworkHub {
    /// A connection as the watch saw it. A cause the hub has for it already stays, as the labeller or `relabel` may
    /// have named it better; then the labeller has its say, and the history gets it.
    func watched(_ flow: NetFlow) {
        var flow = flow
        let known = known(flow.chat, flow.id)
        if let known {
            flow.cause = known.cause
            flow.detail = known.detail
        }
        // The connection ends at the engine on this Mac, and what it carries may not: it is told as where it goes on to.
        // One that has carried something there stays so, whatever model the chat goes on with.
        if flow.cause == .model, !flow.online {
            if let known, known.modelElsewhere {
                flow.host = known.host
            } else if let place = modelPlace?(flow.chat) {
                (flow.host, flow.detail) = (place.host, "Through \(place.engine) on this Mac")
            }
        }
        if let labeller { flow = labeller(flow) }
        // The history gets the cause the hub keeps, which the chat's tool calls may have named. Recorded by itself:
        // with no history, what `history?.keep` is given is never worked out, and the hub would keep nothing.
        let kept = record(flow)
        history?.keep(kept)
    }
    /// The chat's programs go through a proxy of the person's own that Shellstar can't take part in: the chat is not
    /// watched, and the Network tab says why.
    func apart(_ chat: UUID, _ what: String) {
        unwatched.insert(chat)
        reasons[chat] = "your shell sends them through \(what), which stays in place"
    }
    /// Names a connection's cause from what an outside labeller learnt later, such as the tool call that made it.
    /// The history keeps the new cause; `detail` is shown while the chat runs and never written to disk.
    func relabel(_ chat: UUID, _ id: Int64, cause: NetCause, detail: String? = nil) {
        guard var flow = known(chat, id) else { return }
        flow.cause = cause
        if let detail { flow.detail = detail }
        let kept = record(flow)
        history?.keep(kept)
    }
}

// MARK: Saving the policy

extension NetworkPolicy {
    static let file = "network.json"

    /// The saved policy, or the standard one when there is none or it cannot be read.
    static func load(from store: Store) -> NetworkPolicy {
        guard let data = try? Data(contentsOf: store.file(file)), data.count < 64 << 10,
              let policy = try? JSONDecoder().decode(NetworkPolicy.self, from: data) else { return NetworkPolicy() }
        return policy
    }
    /// Writes the policy whole, readable by this user only.
    func save(to store: Store) throws {
        try fm.createDirectory(at: store.dir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try BrowserPolicy.write(encoder.encode(self), to: store.file(Self.file))
    }
}
