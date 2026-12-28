import Foundation

// A chat's connections as the rows of its Network page: one for each site and reason, in the part of the page that says what
// became of them. What was stopped and what went out are rows of their own, also for one site.

/// The parts of the page, by what became of a connection.
enum NetPart: Int, CaseIterable, Sendable {
    /// Block Internet, a blocked site, the local network's switch or macOS kept it from getting anywhere.
    case stopped
    /// It left this Mac, or tried to and nobody answered.
    case out
    /// It stayed here: a dev server, a database, the model.
    case here

    init(_ flow: NetFlow) {
        if flow.service != nil || flow.outcome == .blocked || flow.stopped == .macos { self = .stopped } else { self = flow.online ? .out : .here }
    }
    var title: String {
        switch self {
        case .stopped: "Stopped"
        case .out: "Went Out"
        case .here: "On This Mac"
        }
    }
    var symbol: String {
        switch self {
        case .stopped: "hand.raised.fill"
        case .out: "arrow.up.right"
        case .here: "laptopcomputer"
        }
    }
}

/// All of a chat's connections to one site for one reason that ended in the same way: a row of the page.
struct NetPlace: Identifiable, Equatable {
    var part: NetPart
    /// The site's name, or its address when no name is known; with its port where that says something.
    var name: String
    /// Who asked and what for, in a few words.
    var why: String
    /// The harness asked, and nothing says what for: a row of one line, after the others.
    var plain = false
    /// To the chat's model.
    var model = false
    /// The browser beside the chat asked: what it carried isn't known, and what lets it through is for the browser.
    var pane: Bool { latest.first?.seenBy == .pane }
    /// The model's server looked something up. How much that was isn't known either.
    var server: Bool { latest.first?.seenBy == .server }
    /// macOS lets it through by now: a newer connection to the same place got further.
    var past = false
    var count = 0
    /// Attempts that got no answer.
    var unanswered = 0
    var sent: Int64 = 0
    var received: Int64 = 0
    /// The newest of them, at most `kept`, the newest first.
    var latest: [NetFlow] = []
    var id: String { "\(part.rawValue) \(name) \(why)" }
    static let kept = 8

    /// A chat's connections, the oldest first, as rows: a new site comes to the top of its part, under what the person has to do
    /// something about, and what nobody knows the reason of comes last. The rows that are there keep their order.
    static func list(_ flows: [NetFlow], harness: String) -> [NetPlace] {
        struct Key: Hashable { var part: NetPart; var name: String; var why: String }
        var at: [Key: Int] = [:], places: [NetPlace] = []
        for flow in flows {
            let part = NetPart(flow), name = name(flow), why = why(flow, part: part, harness: harness)
            let key = Key(part: part, name: name, why: why), index: Int
            if let known = at[key] { index = known } else {
                index = places.count
                at[key] = index
                places.append(NetPlace(part: part, name: name, why: why, plain: plain(flow, part: part), model: flow.cause == .model))
            }
            places[index].count += 1
            places[index].sent += flow.sent
            places[index].received += flow.received
            if flow.silent { places[index].unanswered += 1 }
            places[index].latest.append(flow)
            // Not at each one: a chat has thousands to one site.
            if places[index].latest.count >= kept * 4 { places[index].latest.removeFirst(places[index].latest.count - kept) }
        }
        for index in places.indices { places[index].latest = places[index].latest.suffix(kept).reversed() }
        for index in places.indices where places[index].held {
            let name = places[index].name, last = places[index].latest[0].started
            places[index].past = places.contains { $0.part != .stopped && $0.name == name && ($0.latest.first?.started ?? .distantPast) >= last }
        }
        let rows = Array(places.reversed())
        return rows.filter { $0.rank == 0 } + rows.filter { $0.rank == 1 } + rows.filter { $0.rank == 2 }
    }
    /// What the person has to do something about, or should know first; the rest; and what says nothing.
    private var rank: Int { held || model ? 0 : plain ? 2 : 1 }

    static func name(_ flow: NetFlow) -> String {
        if let service = flow.service { return service.name }
        if flow.seenBy == .server { return "Web search" }
        guard !(flow.cause == .model && !flow.online) else { return "The model" }
        guard let host = flow.host.map(NetName.shown) else { return NetName.shown(flow.address) }
        return [80, 443].contains(flow.port) || flow.modelElsewhere ? host : ChatNetwork.joined(host, flow.port)
    }
    /// The words stand alone, so they say who it was as well: a command by its own words, the harness by its name.
    static func why(_ flow: NetFlow, part: NetPart, harness: String) -> String { NetName.words(asked(flow, part: part, harness: harness), flow.service == nil ? 120 : 400) }
    private static func asked(_ flow: NetFlow, part: NetPart, harness: String) -> String {
        // A service that is shut says so at once: else its row reads as if Docker, say, were broken.
        if flow.service != nil, let detail = flow.detail { return detail }
        if flow.seenBy == .pane { return "The browser beside the chat" }
        if flow.seenBy == .server { return flow.detail ?? "By the model’s server" }
        return switch flow.cause {
        case .model: "Your prompts and the replies"
        case .command(let words): words
        case .tool(let name): name == "WebFetch" ? part == .stopped ? "WebFetch wanted to read a page" : "WebFetch read a page" : "The tool \(name)"
        case .mcp(let name): name + (flow.detail == NetToolServer.project ? ", a tool from this project’s settings" : flow.detail.flatMap(NetToolServer.plugin).map { ", from your plugin \($0)" } ?? ", a tool you added")
        case .harness(let what?): said(what, harness)
        // Its own program, or one that it started: which one is all that is known.
        case .harness(nil), .unknown: flow.chain.count > 1 ? "\(harness)’s program \(flow.process)" : "\(harness) itself"
        }
    }
    private static func said(_ what: String, _ harness: String) -> String {
        switch what {
        case "telemetry": "\(harness)’s usage statistics"
        case "update": "\(harness) looks for updates"
        case "sign-in": "\(harness) renews its sign-in"
        case "model list": "\(harness)’s list of models"
        case "plugins", "plugin marketplace": "\(harness)’s plugins"
        default: "\(harness): \(what)"
        }
    }
    private static func plain(_ flow: NetFlow, part: NetPart) -> Bool {
        guard part != .here, flow.service == nil, ![.pane, .server].contains(flow.seenBy), !flow.near, flow.chain.count < 2 else { return false }
        return flow.cause == .unknown || flow.cause == .harness(nil)
    }

    /// macOS kept the newest attempt from the device, and nothing has got there since.
    var held: Bool { latest.first?.stopped == .macos && !past }
    /// How often, when that is more than once.
    var times: String? { count > 1 && !model ? "\(count) times" : nil }
    /// How much went each way, or that nobody answered. Nil for what was stopped.
    var amount: String? {
        if part == .stopped || pane || server { return nil }
        return unanswered == count ? "No answer" : NetBytes.both(sent: sent, received: received)
    }
    /// Who and why, and what to do about it where macOS is in the way.
    var reason: String { held ? why + " · " + LocalNetworkAsk.words : why }
    /// All of it was stopped by Block Internet itself, and not though the site was let through.
    var before: Bool { part == .stopped && latest.allSatisfy { $0.stopped == nil || $0.stopped == .internet } }
    /// The words under the name.
    var line: String { [reason, times, amount].compactMap { $0 }.joined(separator: " · ") }
    /// How it stands, for VoiceOver.
    var spoken: String {
        if part == .stopped { return "stopped" + (times.map { " " + $0 } ?? "") }
        if pane || server { return times ?? (pane ? "reached" : "once") }
        return [times, unanswered == count ? "no answer" : NetBytes.spoken(sent: sent, received: received)].compactMap { $0 }.joined(separator: ", ")
    }
}

extension [NetPlace] {
    /// "4 sites", "3 sites, 1 device": how many far ends the rows of a part are to, and of what went out, how many were reached. Nil where
    /// they are none, as Docker is.
    var ends: String? {
        let flows = filter { $0.part == .stopped || $0.unanswered < $0.count }.compactMap(\.latest.first).filter { $0.service == nil && $0.seenBy != .server }
        let near = Set(flows.filter(\.near).map(\.name)).count, sites = Set(flows.filter { !$0.near }.map(\.name)).count
        let words = [sites == 0 ? nil : sites == 1 ? "1 site" : "\(sites) sites", near == 0 ? nil : near == 1 ? "1 device" : "\(near) devices"].compactMap { $0 }
        return words.isEmpty ? nil : words.joined(separator: ", ")
    }
    /// The one line that what stayed on this Mac folds into.
    var stayed: String {
        let count = Set(filter { !$0.model }.map(\.name)).count, places = count == 1 ? "1 address" : "\(count) addresses"
        return (contains(where: \.model) ? count == 0 ? "The model" : "The model and " + places : places) + " on this Mac"
    }
}

/// What the person chose for single sites of a chat: let through while the internet is blocked, by the site's own name and for
/// whom, or blocked.
struct NetChoices: Equatable {
    var passes: Set<NetAllowance> = []
    var shut: Set<String> = []
    /// The sites that the browser beside the chat opens: what is let through for anybody of the chat.
    var doors: Set<String> = []

    enum Rule: Equatable { case allowed(NetAllowance), blocked(String) }
    /// The choice that a row is under. A blocked site takes the names under it with it.
    func of(_ place: NetPlace) -> Rule? {
        if place.pane, let asked = place.latest.first?.host.flatMap({ NetAllowance(host: $0, commands: false) }), doors.contains(asked.site) { return .allowed(asked) }
        if let asked = place.latest.lazy.compactMap(\.allowance).first(where: { asked in passes.contains { $0.host == asked.site && $0.commands == asked.commands } }) { return .allowed(asked) }
        guard !shut.isEmpty, let host = place.latest.first?.host, let name = NetAllowance.name(host) else { return nil }
        return shut.filter { name == $0 || name.hasSuffix("." + $0) }.max { $0.count < $1.count }.map(Rule.blocked)
    }
    /// It was stopped before the person let it through, and is over with.
    func past(_ place: NetPlace) -> Bool { if place.before, case .allowed = of(place) { true } else { false } }
    /// The site is let through, but not for whoever asked in this row.
    func other(_ place: NetPlace) -> NetAllowance? {
        guard let asked = place.latest.lazy.compactMap(\.allowance).first else { return nil }
        let same = passes.filter { $0.host == asked.site }
        return same.contains { $0.commands == asked.commands } ? nil : same.first
    }
}

/// Keeps the rows where they are while the pointer is among them, so that no new one pushes another under it: what is there
/// goes on counting, and what is new waits until the pointer has gone, or until the person asks for it.
@MainActor @Observable final class NetStill {
    struct Kept: Equatable {
        var places: [NetPlace]
        /// The person's sites, which stand over the rows.
        var sites: [SiteStand]
        /// The line under the headline as the question opened: it could break anew as attempts are counted.
        var line = ""
    }
    private(set) var kept: Kept?
    @ObservationIgnored private var going: Task<Void, Never>?
    #if TESTING
    /// The one of the page that was drawn last: no check has a pointer.
    static weak var used: NetStill?
    #endif

    func hold(_ now: Kept) {
        going?.cancel()
        going = nil
        if kept == nil { kept = now }
    }
    /// The question opens over them.
    func ask(_ now: Kept) {
        hold(now)
        kept?.line = now.line
    }
    /// The pointer left. Not at once: it may only have crossed the edge. `asked`: the question over a row has closed, and macOS
    /// says that the pointer is back among them only once it moves.
    func release(asked: Bool = false) { release(after: asked ? .seconds(3) : .milliseconds(600)) }
    func release(after pause: Duration) {
        guard kept != nil else { return }
        going?.cancel()
        going = Task { [weak self] in
            try? await Task.sleep(for: pause)
            guard !Task.isCancelled else { return }
            self?.kept = nil
        }
    }
    /// The person asked for the new ones.
    func renew(_ now: Kept) { if kept != nil { kept = now } }

    /// The rows as they stood, with what is known of them now, and how many wait. One that has gone, as when its reason became
    /// known, stands as it was; the connections of an open one don't grow in number.
    func rows(_ all: [NetPlace], of part: NetPart) -> (rows: [NetPlace], new: Int) {
        #if TESTING
        Self.used = self
        #endif
        let now = all.filter { $0.part == part }
        guard let kept else { return (now, 0) }
        let known = Dictionary(now.map { ($0.id, $0) }) { first, _ in first }, stood = kept.places.filter { $0.part == part }
        let rows = stood.map { old in
            guard var row = known[old.id] else { return old }
            row.latest = old.latest
            return row
        }
        return (rows, now.count - stood.count { known[$0.id] != nil })
    }
    struct Card { var part: NetPart, rows: [NetPlace], new: Int }
    /// The cards of these parts, one under the other. The headline counts what is new at once, so it is never the only one that says so: a
    /// part of which nothing stood shows where no other card stands under it, and else its new ones wait at the card that does.
    func cards(_ all: [NetPlace], _ parts: [NetPart]) -> [Card] {
        var cards: [Card] = [], waiting = 0
        for (index, part) in parts.enumerated() {
            let shown = rows(all, of: part), under = parts[(index + 1)...]
            if !shown.rows.isEmpty {
                cards.append(Card(part: part, rows: shown.rows, new: shown.new + waiting))
                waiting = 0
            } else if kept?.places.contains(where: { under.contains($0.part) }) == true { waiting += shown.new } else {
                let now = all.filter { $0.part == part }
                if !now.isEmpty { cards.append(Card(part: part, rows: now, new: 0)) }
            }
        }
        return cards
    }
    /// The person's sites, none more and none fewer: one taken back at a row stays until then, as blocked as everything else.
    func sites(_ all: [SiteStand]) -> [SiteStand] {
        guard let kept else { return all }
        return kept.sites.map { old in
            if let now = all.first(where: { $0.name == old.name }) { return now }
            var gone = old
            (gone.word, gone.always, gone.shares) = (.unsaid, false, false)
            return gone
        }
    }
    /// The person put a site in the list, or changed its address: it is there at once.
    func renew(sites: [SiteStand]) { kept?.sites = sites }
    /// The person took a site off the list itself, where it goes at once.
    func drop(_ site: String) { kept?.sites.removeAll { $0.name == site } }
}
