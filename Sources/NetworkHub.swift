import Foundation
import SwiftUI

// MARK: What a chat sends and gets over the network

/// One connection a chat's programs made, or tried to make: the harness, a tool of it, a command the agent ran, or
/// the way to the chat's model. Only where it went and how much: never what was in it.
struct NetFlow: Sendable, Equatable, Identifiable, Codable {
    /// Unique in this run of the app. The history gives its own.
    var id: Int64
    var chat: UUID
    /// The run of the chat it belongs to: a chat may start again in its row (see `ChatNetwork.run`). Nil: its only one.
    var run: UUID? = nil
    var started: Date
    /// Nil while it is open.
    var ended: Date? = nil
    /// The name it asked for: from the proxy's CONNECT or request, or guessed from the names the proxy resolved for
    /// the chat. Nil when only the address is known.
    var host: String?
    /// The address it was connected to, `ip:port`, or the host and port as asked when the proxy refused it.
    var address: String
    var port: Int
    /// How the app saw it.
    var seenBy: NetSource
    /// The program that opened it, by its executable's name, and the programs above it up to the chat's harness,
    /// the harness first: `["claude", "zsh", "npm", "node"]`. Pids are not kept.
    var chain: [String] = []
    var cause: NetCause = .unknown
    /// Bytes out and in, as the connection has carried them so far.
    var sent: Int64 = 0
    var received: Int64 = 0
    var outcome: NetOutcome = .open
    /// What the cause was in words, when the app knows it: the tool call's command or URL, as the hooks or the
    /// harness's transcript say it. Shown in the row's details.
    var detail: String? = nil
    /// The service on this Mac that Block Internet shuts, for a program that asked for one (`LocalServices`).
    var service: LocalServices.Kind? = nil
    /// What the person can let through of a connection that Block Internet stopped, or let through of one that passed
    /// although it is on. Nil for every other. See `NetAllowance`.
    var allowance: NetAllowance? = nil
    /// By which rule the chat's proxy stopped it.
    var stopped: NetStop? = nil

    /// The program that opened it.
    var process: String { chain.last ?? "" }
    /// The host, or the address when there is none.
    var name: String { host ?? address }
    /// Left the Mac: anything but this Mac's own addresses. The chat's model counts too when its server is elsewhere.
    /// A name that this Mac answers for leads where it was connected to. With a proxy of the person's own in between the port is another, and
    /// what its name server said last counts.
    var online: Bool {
        if let host, LocalNames.known(host), case let there = NetworkHistory.hostOnly(address), ChatNetwork.numeric(there), address == ChatNetwork.joined(there, port) { return !NetFlow.local(there) }
        return !NetFlow.local(host ?? address)
    }
    /// To the chat's model, on another computer.
    var modelElsewhere: Bool { cause == .model && online }
    /// To a device on this Mac's own network, by its number or its `.local` name. A site whose name leads there is not told
    /// from others here: only what was asked for is looked at.
    var near: Bool {
        guard online, !modelElsewhere, let asked = (host ?? NetworkHistory.hostOnly(address)).lowercased() as String? else { return false }
        return asked.hasSuffix(".local") || NetFlow.near(asked) || LocalNames.known(asked) && NetFlow.near(NetworkHistory.hostOnly(address))
    }
    /// Whether an address by its number is of a network like the one at home or at work, or of one cable or radio.
    static func near(_ address: String) -> Bool {
        let bare = NetEngine.bare(address)
        var four = in_addr(), six = in6_addr()
        if inet_pton(AF_INET, bare, &four) == 1 {
            let number = UInt32(bigEndian: four.s_addr)
            return number >> 24 == 10 || number >> 20 == 0xAC1 || number >> 16 == 0xC0A8 || number >> 16 == 0xA9FE
        }
        guard inet_pton(AF_INET6, bare, &six) == 1 else { return false }
        let first = withUnsafeBytes(of: &six) { UInt16($0[0]) << 8 | UInt16($0[1]) }
        return first >> 9 == 0xFC >> 1 || first >> 6 == 0xFE80 >> 6
    }
    /// It ends at the engine on this Mac, which passes it on (see `NetworkHub.modelPlace`).
    var passedOn: Bool { modelElsewhere && NetFlow.local(address) }
    /// An attempt that nobody answered: nothing went there, nor came from there.
    var silent: Bool {
        switch outcome {
        case .refused, .failed: sent + received == 0
        case .open, .closed, .blocked: false
        }
    }
    /// It went around the chat's proxy. One to the engine on this Mac was never to go through it.
    var direct: Bool { seenBy == .socket && !passedOn }
    /// Its cause as the chip says it.
    var why: String { modelElsewhere ? NetCause.modelElsewhere : cause.label }

    /// This Mac itself, with or without a port: loopback by its number or its name, one of the Mac's own addresses, or
    /// its own name. Not a name that only starts like one: `127.example.com` is somewhere else.
    static func local(_ host: String) -> Bool {
        let name = NetEngine.bare(NetworkHistory.hostOnly(host))
        return ChatNetwork.here(name) || !name.isEmpty && (name == NetSockets.ownName || LocalNames.leads(name))
    }
}

enum NetSource: String, Sendable, Codable {
    /// Through the chat's own proxy, which knows the name asked for.
    case proxy
    /// By the browser beside the chat, whose pages don't go through the chat's proxy. What it carried is not known.
    case pane
    /// By the model's server, which looked something up on the internet for the harness. The app hears of it by the tool's call alone.
    case server
    /// Seen as a socket of a chat's program that did not go through the proxy: an address, and a name only if the
    /// proxy resolved it for the chat before.
    case socket
}

/// Why a connection was made, as the history and the tab group it.
enum NetCause: Sendable, Equatable, Hashable, Codable {
    /// To the chat's engine: the model.
    case model
    /// The harness's own: telemetry, an update check, a model list, a plugin install. The words say which, when known.
    case harness(String?)
    /// A tool of the harness that reads the web, by its name: `WebFetch`, `web_search`.
    case tool(String)
    /// A command the agent ran, by its first words: `npm install`, `git clone`.
    case command(String)
    /// An MCP server, by its name.
    case mcp(String)
    /// Not known (yet).
    case unknown

    enum Kind: String, Sendable, CaseIterable, Codable { case model, harness, tool, command, mcp, unknown }
    var kind: Kind {
        switch self {
        case .model: .model
        case .harness: .harness
        case .tool: .tool
        case .command: .command
        case .mcp: .mcp
        case .unknown: .unknown
        }
    }
    /// The chip's words: `Harness · telemetry`, `Tool · WebFetch`.
    var label: String {
        switch self {
        case .model: "Model"
        case .harness(let what): what.map { "Harness · " + NetCause.said($0).lowercased() } ?? "Harness"
        case .tool(let name): "Tool · \(name)"
        case .command(let words): "Command · \(words)"
        case .mcp(let name): "MCP server · \(name)"
        case .unknown: "Reason not known"
        }
    }
    /// The chip's words for a model on another computer.
    static let modelElsewhere = "Model · elsewhere"
    /// What a harness did by itself, in the words the window has for it. The word itself is the history's.
    static func said(_ what: String) -> String {
        switch what {
        case "telemetry": "Usage statistics"
        case "update": "Looks for updates"
        case "model list": "Its list of models"
        case "plugins", "plugin marketplace": "Its plugins"
        case "sign-in": "Renews its sign-in"
        default: what.prefix(1).uppercased() + what.dropFirst()
        }
    }
}

enum NetOutcome: Sendable, Equatable, Codable {
    case open
    case closed
    /// Refused by the far end, or no such host.
    case refused
    /// Stopped by Block Internet.
    case blocked
    case failed(String)
}

/// What a chat's connections come to, for the toolbar's icon and its menu.
struct NetSummary: Sendable, Equatable {
    /// Hosts reached that are not on this Mac.
    var hosts = 0
    /// Of those, the devices on this Mac's own network.
    var near = 0
    var sent: Int64 = 0
    var received: Int64 = 0
    /// Asked for, with no answer: nobody was there, or no such name. They are none of the hosts reached.
    var unanswered = 0
    /// What only the pages of the browser beside the chat reached, and none of its programs: sites, and devices on this Mac's own network.
    var pane = 0
    var paneNear = 0
    /// What the model's server looked up on the internet for the chat, and that server's name.
    var searches = 0
    var searcher: String? = nil
    /// The browser went somewhere, whether a program of the chat did too. What it carried is in none of the figures.
    var browsed = false
    /// Attempts Block Internet stopped.
    var blocked = 0
    /// To and from the chat's model.
    var modelSent: Int64 = 0
    var modelReceived: Int64 = 0
    /// Where the model is, when it is not on this Mac: then it is among the hosts and the bytes above as well.
    var modelHost: String? = nil
    /// Of what went to a model, what went there. A chat may have been on another engine before.
    var modelHostSent: Int64 = 0
    /// Some of what went to a model left this Mac, also when the chat's model is on it by now.
    var modelLeft = false
    /// Connections that went around the proxy.
    var direct = 0
}

/// Adds connections up, one after the other, to what a chat's come to (`NetworkHub.summary`).
struct NetTally: Sendable {
    private var sum = NetSummary()
    private var hosts: Set<String> = [], silent: Set<String> = [], near: Set<String> = []
    /// Of the browser beside the chat.
    private var pages: Set<String> = [], devices: Set<String> = []
    private var there: [String: Int64] = [:]
    /// Where the chat's models elsewhere were, the last one at the end.
    private var models: [Model] = []
    private struct Model: Equatable { var host: String; var passedOn: Bool }

    mutating func add(_ flow: NetFlow) {
        switch flow.seenBy {
        case .server: sum.searches += 1
        case .pane:
            if flow.outcome == .blocked { sum.blocked += 1; return }
            sum.browsed = true
            if flow.near { devices.insert(flow.name) } else { pages.insert(flow.name) }
        case .proxy, .socket: program(flow)
        }
    }
    private mutating func program(_ flow: NetFlow) {
        // A service on this Mac that is shut was no attempt to go online.
        if flow.service != nil { return }
        if flow.outcome == .blocked { sum.blocked += 1; return }
        // Nothing was reached, whatever the device would have said.
        if flow.stopped == .macos { return }
        let online = flow.online
        if flow.cause == .model {
            sum.modelSent += flow.sent
            sum.modelReceived += flow.received
            if online {
                sum.modelLeft = true
                let model = Model(host: NetworkHistory.hostOnly(flow.name), passedOn: flow.passedOn)
                there[NetEngine.bare(model.host), default: 0] += flow.sent
                if models.last != model {
                    models.removeAll { $0 == model }
                    models.append(model)
                }
            }
        }
        guard online else { return }
        if flow.silent { silent.insert(flow.name); return }
        if hosts.insert(flow.name).inserted, flow.near { near.insert(flow.name) }
        sum.sent += flow.sent
        sum.received += flow.received
        if flow.direct { sum.direct += 1 }
    }
    /// `now`: where the chat's model runs. `still`: an engine on this Mac passes its requests on, as far as that isn't known.
    func summary(now: NetworkHub.ModelNow?, still: @autoclosure () -> Bool, searcher: String?) -> NetSummary {
        var made = sum
        // A connection says where the model was. The chat may have gone on with one on this Mac, or on another engine.
        made.modelHost = models.last { model in
            switch now {
            case .here: false
            case .elsewhere(let place): NetEngine.bare(place) == NetEngine.bare(model.host)
            case nil: !model.passedOn || still()
            }
        }?.host
        made.modelHostSent = made.modelHost.flatMap { there[NetEngine.bare($0)] } ?? 0
        made.searcher = sum.searches > 0 ? searcher : nil
        (made.pane, made.paneNear) = (pages.subtracting(hosts).count, devices.subtracting(hosts).count)
        (made.hosts, made.near) = (hosts.count, near.count)
        made.unanswered = silent.subtracting(hosts).subtracting(pages).subtracting(devices).count
        return made
    }
}

/// What the app watches and keeps, and how new chats start. Saved by the app with its other settings.
struct NetworkPolicy: Sendable, Equatable, Codable {
    /// Watch the chats' connections at all.
    var watch = true
    /// Keep a history of them on disk: hosts, bytes and times, never contents.
    var keepHistory = true
    /// New chats start with Quiet.
    var quietNewChats = false
    /// New chats start with Block Internet.
    var blockNewChats = false
}

// MARK: The hub

/// The window's chats' connections, as the app sees them while the chats run, and whether each chat's network is
/// blocked. The history on disk is kept apart from this (`NetworkHistory`).
@MainActor @Observable final class NetworkHub {
    /// Each running chat's latest connections, the oldest first: `limit`, and at most `spare` more.
    private(set) var flows: [UUID: [NetFlow]] = [:]
    /// How many were let go per chat, past the limit.
    private(set) var dropped: [UUID: Int] = [:]
    /// What those come to, so that a site that was reached stays counted when its row has gone.
    private var letGo: [UUID: NetTally] = [:]
    /// The other computers that the pages of the browser beside each chat went to or were kept from, the oldest first: one for each page and
    /// place. The pages don't go through the chat's proxy, so `flows` has none of them, and the history neither.
    private(set) var visits: [UUID: [NetFlow]] = [:]
    @ObservationIgnored private var visited: [UUID: Set<String>] = [:]
    /// A page can ask hundreds of places.
    static let mostVisits = 1_000
    /// A page beside the chat loaded something from there, sent something to it, or was kept from it.
    func visited(_ chat: UUID, _ visit: BrowserVisit) {
        let scheme = visit.url.scheme?.lowercased() ?? ""
        guard ["http", "https", "ws", "wss"].contains(scheme), var host = visit.url.host(percentEncoded: false)?.lowercased() else { return }
        while host.hasSuffix(".") { host.removeLast() }
        let port = visit.url.port ?? (["https", "wss"].contains(scheme) ? 443 : 80), place = "\(visit.page) \(host) \(port) \(visit.stopped?.rawValue ?? "")"
        // This Mac is nowhere else, unless the person blocked one of its names.
        guard !host.isEmpty, visited[chat]?.contains(place) != true, visit.stopped != nil || !BrowserTab.here(host) && !NetFlow.local(host) else { return }
        visited[chat, default: []].insert(place)
        let now = Date()
        visits[chat, default: []].append(NetFlow(id: NetworkWatch.newID(), chat: chat, started: now, ended: now, host: host, address: ChatNetwork.joined(host, port), port: port, seenBy: .pane,
                                                 outcome: visit.stopped == nil ? .closed : .blocked, stopped: visit.stopped))
        guard let list = visits[chat], list.count > Self.mostVisits + Self.spare else { return }
        let extra = list.count - Self.mostVisits
        for old in list.prefix(extra) { letGo[chat, default: NetTally()].add(old) }
        visits[chat]?.removeFirst(extra)
        dropped[chat, default: 0] += extra
    }
    /// Who answers a chat's web searches in place of its harness: the model's server, and where that looks. Nil where the harness searches by
    /// itself, whose connections the chat's proxy sees. Set by the window, which knows the engine.
    @ObservationIgnored var searches: (@MainActor (UUID) -> (server: String, place: String?)?)?
    /// The harness had a web search answered.
    func searched(_ chat: UUID, from: Date, to: Date) {
        guard let (server, place) = searches?(chat) else { return }
        visits[chat, default: []].append(NetFlow(id: NetworkWatch.newID(), chat: chat, started: from, ended: to, host: nil, address: "Web search", port: 443, seenBy: .server, cause: .tool("WebSearch"), outcome: .closed,
                                                 detail: "By \(server)" + (place.map { ", which asks \($0)" } ?? "")))
    }
    /// Everything of a chat for its page: its programs' connections, and the browser's.
    func all(_ chat: UUID) -> [NetFlow] {
        guard let pages = visits[chat], !pages.isEmpty else { return flows[chat] ?? [] }
        return ((flows[chat] ?? []) + pages).sorted { $0.started < $1.started }
    }
    /// The chats that run with Block Internet: only the Mac itself and the local model are reachable.
    var blocked: Set<UUID> = [] {
        didSet { if blocked != oldValue { blocks?(blocked) } }
    }
    /// Where a chat's model runs when the engine on this Mac only passes its requests on, as Ollama does with its cloud
    /// models: that host, and the engine's name. Nil for a model that runs where the engine is. Set by the window.
    @ObservationIgnored var modelPlace: (@MainActor (UUID) -> (host: String, engine: String)?)?
    /// Where a chat's model runs now, by the engine it is on. Nil where that is not known, as for a chat that has closed: then
    /// its connections say it.
    @ObservationIgnored var modelNow: (@MainActor (UUID) -> ModelNow?)?
    enum ModelNow: Equatable { case here, elsewhere(String) }
    /// What a chat started that runs outside its sandbox now, such as a server from before Block Internet was switched on: it
    /// can still reach what the chat can't. Only for the chats that are to be kept off something, and those whose page is open
    /// (see `noticeStrays`). Nil for one that nobody has looked for yet.
    var outside: [UUID: [NetStray]] = [:]
    /// The same for the chats that are kept to their folder: what of theirs still runs outside that fence.
    var unkept: [UUID: [NetStray]] = [:]
    /// False where the app can't be sure that it knows of all of them (`ProcessKin.certain`).
    var outsideCertain = true
    /// The chats that are blocked because nobody can say whether the person had blocked them: the Keychain has not answered, or
    /// can't be read. With what the app's files say, which may be another program's word, and whether they come from an older version.
    var untold: [UUID: Untold] = [:]
    struct Untold: Equatable {
        var own = OwnSwitches()
        var older = false
        /// A new chat: what nobody can say is whether those are to begin blocked.
        var new = false
    }
    /// Whether new chats begin blocked because nobody can say whether the person wanted them to (`NetworkBook.newChats`).
    var newChatsUntold = false
    /// The chats whose switches the person has just used, until that is written down.
    @ObservationIgnored var said: Set<UUID> = []
    /// The conversation each chat was opened with, or had when that was last written down.
    @ObservationIgnored var heldAs: [UUID: String] = [:]
    /// The chats that a connection to another computer may have been of, whose program was over before anybody could tell.
    private(set) var untraced: Set<UUID> = []
    /// Not one that runs in the sandbox: nothing of it gets out but through its proxy, which knows who asks.
    func lost(_ chats: [UUID]) {
        let open = chats.filter { !switches(of: $0).enclosed && !untraced.contains($0) }
        if !open.isEmpty { untraced.formUnion(open) }
    }
    /// Ends one of those, as the person asks. Set by the window.
    @ObservationIgnored var stopOutside: (@MainActor (UUID, NetStray.ID) -> Void)?
    /// What came of that.
    var strayStops: [NetStray.ID: NetStray.Stop] = [:]
    /// Told of the chats with Block Internet each time that changes. Set by the window, for the browser beside them.
    @ObservationIgnored var blocks: (@MainActor (Set<UUID>) -> Void)?
    /// The chats that run with Quiet: the harness was told, by its own settings, not to send telemetry or look for
    /// updates.
    var quiet: Set<UUID> = []
    /// The chats whose switches the app has said, for `next`: of any other it is not known what it is to start with.
    @ObservationIgnored var told: Set<UUID> = []
    /// What each chat has of its own, which it keeps when it is opened again. See `OwnSwitches`.
    @ObservationIgnored var own: [UUID: OwnSwitches] = [:]
    /// The chats from the app's last run, and of conversations opened again, that have started nothing yet.
    @ObservationIgnored var revived: Set<UUID> = []
    /// The chats that an older version left, of which only the person knows whether Block Internet was on (`PickerState.olderChat`).
    /// Until they have said it, one that starts all the same starts with it.
    var older: Set<UUID> = []
    /// The switches that wait for a running chat's reply to end (see `NetworkWait`). Its programs run on as `blocked` and
    /// `quiet` say, which is what every view shows of it.
    var waiting: [UUID: NetworkWait] = [:]
    /// The sites that the person lets a chat with Block Internet reach, and for whom (see `NetAllowance`). They are in its list,
    /// and rest while Block Internet is off.
    var allowed: [UUID: Set<NetAllowance>] {
        listed.compactMapValues { list in list.passes.isEmpty ? nil : list.passes.reduce(into: []) { $0.formUnion($1.value.passes($1.key)) } }
    }
    /// Each chat's blocked sites, and the local network (see `NetRules`). `block`, `unblock` and `setLAN` change them.
    var rules: [UUID: NetRules] = [:] {
        didSet { if rules != oldValue { gates?(rules); walls?(rules) } }
    }
    /// What a chat's list has beside its rules: the sites that are on, and which it has from its project (see `list`).
    var listed: [UUID: ChatSites] = [:] {
        didSet { if listed != oldValue { allowances?(listed.mapValues(\.passes)); doors?(listed.compactMapValues { $0.passes.isEmpty ? nil : Set($0.passes.keys) }) } }
    }
    /// The chats whose programs started in the sandbox of Block Internet, for that or for their rules.
    var enclosed: Set<UUID> = []
    /// Told of the rules at once, for the chats' proxies and browsers. Set by the watch and the window.
    @ObservationIgnored var gates: (@MainActor ([UUID: NetRules]) -> Void)?
    @ObservationIgnored var walls: (@MainActor ([UUID: NetRules]) -> Void)?
    /// Told of the sites let through beside Block Internet, for the chats' browsers. Set by the window.
    @ObservationIgnored var doors: (@MainActor ([UUID: Set<String>]) -> Void)?
    /// A chat's rules changed: the window notes them, and starts the chat again where they don't hold for all of it yet.
    @ObservationIgnored var ruled: (@MainActor (UUID) -> Void)?
    /// Whether a chat can have none (`ruleable`). Set by the window, which knows its harness and its engine.
    @ObservationIgnored var unruled: (@MainActor (UUID) -> Bool)?
    /// What new chats of the chat's project start with, but for its sites. Set by the window.
    @ObservationIgnored var usual: (@MainActor (UUID) -> NetSwitches?)?
    /// Told of them at once, for the chats' proxies: what is taken back ends there. Set by the watch.
    @ObservationIgnored var allowances: (@MainActor ([UUID: [String: SitePass]]) -> Void)?
    /// Whether a site is one that no chat may be let through to: where a cloud model runs. Set by the window.
    @ObservationIgnored var refuses: (@MainActor (String) -> Bool)?
    /// Why a chat can have no site let through at all, in a sentence. Set by the window, which knows its harness.
    @ObservationIgnored var allowsNone: (@MainActor (UUID) -> String?)?
    /// Why the app cannot watch, when it cannot. Nil while it can.
    var problem: String?
    /// What may be watched and kept, and how new chats start.
    var policy = NetworkPolicy()
    /// What each chat's pane shows in the browser's place: its connections, or its agents. Without one it is the browser's.
    var covers: [UUID: SidePane.Page] = [:]
    /// The chats whose pane beside the terminal shows the Network tab. See `NetworkTab`.
    var tabs: Set<UUID> {
        get { Set(covers.lazy.filter { $0.value == .network }.map(\.key)) }
        set {
            for chat in tabs.subtracting(newValue) { covers[chat] = nil }
            for chat in newValue.subtracting(tabs) { covers[chat] = .network }
        }
    }
    /// Brings the browser to the front of a chat's pane.
    func uncover(_ chat: UUID) { if covers[chat] != nil { covers[chat] = nil } }
    /// The page each chat's pane had in view as it was last closed: its button opens it there again.
    var lastPages: [UUID: SidePane.Page] = [:]
    /// The chats that run without a proxy of their own, whose connections the app does not see: started while Watch
    /// Network Traffic was off, or when their proxy could not start.
    var unwatched: Set<UUID> = [] {
        didSet { for chat in oldValue.subtracting(unwatched) { reasons[chat] = nil } }
    }
    /// Why, for a chat whose reason is its own.
    var reasons: [UUID: String] = [:]
    /// Starts the chat again with Block Internet and Quiet as given: either one changes how the chat's programs are
    /// started, so switching restarts the chat. Set by the window.
    @ObservationIgnored var restart: (@MainActor (UUID, NetSwitches) -> Void)?
    /// Each chat's recent tool calls, as its hooks told of them, which say what its connections were for. See
    /// NetworkTools.swift.
    @ObservationIgnored var toolCalls: [UUID: [ToolCall]] = [:]
    /// Names a connection's cause from what else the app knows of the chat, such as the harness's tool calls. It gets
    /// each connection the watch reports, with the cause the watch found or the one it was given before, and returns
    /// it with a better cause and detail, or as it was. See `watched` and `relabel`.
    @ObservationIgnored var labeller: (@MainActor (NetFlow) -> NetFlow)?
    /// The history on disk, while Keep Network History is on. Set by the app's watch.
    @ObservationIgnored var history: NetworkHistory?
    /// A chat's run began or ended: the window hears of the services that Block Internet refuses it. Set by the window.
    @ObservationIgnored var serves: (@MainActor (_ chat: UUID, _ run: UUID, _ began: Bool) -> Void)?

    /// The person switched Block Internet or Quiet for a chat. Asked for what it is to have already, nothing happens.
    func change(_ chat: UUID, blocked: Bool, quiet: Bool) {
        let made = wanted(chat).turned(blocked: blocked, quiet: quiet)
        guard made != wanted(chat) else { return }
        if let restart { restart(chat, made); return }
        choose(chat, made)
        set(chat, made)
    }
    @ObservationIgnored private var index: [UUID: [Int64: Int]] = [:]
    static let limit = 2_000
    /// So many more come before the oldest go, together: the index is made anew each time some do.
    static let spare = 200

    /// A connection as the hub has it.
    func known(_ chat: UUID, _ id: Int64) -> NetFlow? {
        guard let at = index[chat]?[id], let list = flows[chat], at < list.count, list[at].id == id else { return nil }
        return list[at]
    }
    /// A new connection, or news of one already known by its id. Returns the connection as the hub keeps it, with what the chat's tool calls say it was for.
    @discardableResult func record(_ flow: NetFlow) -> NetFlow {
        // What it was for, as the chat's tool calls tell it.
        let flow = Self.label(flow, calls: toolCalls[flow.chat] ?? [])
        // In place: a copy of the whole list for each piece of news is what a busy chat would cost.
        if let at = index[flow.chat]?[flow.id], known(flow.chat, flow.id) != nil {
            flows[flow.chat]?[at] = flow
            return flow
        }
        flows[flow.chat, default: []].append(flow)
        let count = flows[flow.chat]?.count ?? 0
        guard count > Self.limit + Self.spare else {
            index[flow.chat, default: [:]][flow.id] = count - 1
            return flow
        }
        let gone = Self.spared(flows[flow.chat] ?? [], count - Self.limit)
        for at in gone { if let old = flows[flow.chat]?[at] { letGo[flow.chat, default: NetTally()].add(old) } }
        flows[flow.chat]?.remove(atOffsets: gone)
        dropped[flow.chat, default: 0] += gone.count
        index[flow.chat] = Dictionary(uniqueKeysWithValues: (flows[flow.chat] ?? []).enumerated().map { ($1.id, $0) })
        return flow
    }

    /// Which of a chat's connections go when there are too many: the oldest that stayed on this Mac first, then the oldest that left it. One that
    /// is still open goes last, as it would come back with its next news.
    private static func spared(_ list: [NetFlow], _ count: Int) -> IndexSet {
        let ranks = list.map { $0.outcome == .open ? 2 : $0.online ? 1 : 0 }
        return IndexSet(ranks.indices.sorted { (ranks[$0], $0) < (ranks[$1], $1) }.prefix(count))
    }

    /// The chat's connections, the newest first.
    func latest(_ chat: UUID) -> [NetFlow] { (flows[chat] ?? []).reversed() }

    func summary(_ chat: UUID) -> NetSummary {
        var tally = letGo[chat] ?? NetTally()
        for flow in flows[chat] ?? [] { tally.add(flow) }
        for visit in visits[chat] ?? [] { tally.add(visit) }
        return tally.summary(now: modelNow?(chat), still: modelPlace.map { $0(chat) != nil } ?? true, searcher: searches?(chat)?.server)
    }

    /// The chat closed: what is shown of it goes. The history keeps its own.
    func forget(_ chat: UUID) {
        lastPages[chat] = nil
        flows[chat] = nil
        visits[chat] = nil
        visited[chat] = nil
        dropped[chat] = nil
        letGo[chat] = nil
        index[chat] = nil
        toolCalls[chat] = nil
        blocked.remove(chat)
        outside[chat] = nil
        untraced.remove(chat)
        untold[chat] = nil
        said.remove(chat)
        heldAs[chat] = nil
        unkept[chat] = nil
        quiet.remove(chat)
        waiting[chat] = nil
        rules[chat] = nil
        listed[chat] = nil
        enclosed.remove(chat)
        told.remove(chat)
        older.remove(chat)
        own[chat] = nil
        revived.remove(chat)
        covers[chat] = nil
        unwatched.remove(chat)
    }
}

extension EnvironmentValues {
    /// The chats' connections. Nil: the window's own. The checks and the pictures set a hub of their own.
    @Entry var networkHub: NetworkHub? = nil
}
