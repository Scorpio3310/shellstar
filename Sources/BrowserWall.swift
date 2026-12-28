import AppKit
import WebKit

// The browser beside a chat with Block Internet: its pages reach this Mac alone, as the chat's programs do.
//
// WebKit loads pages in processes of its own, which no sandbox of the chat's holds, so each web view is held in itself:
// - the hub opens no page beyond this Mac and asks nobody about one (`BrowserHub.offline`),
// - rules compiled into WebKit keep every load a page makes on this Mac: pictures, scripts, frames, requests, WebSockets,
//   beacons, workers and redirects,
// - what those rules do not reach is off: WebRTC, WebTransport, connections made ahead of a load, and the workers that
//   pages of one site share, which would go on under the rules of another chat's page.
//
// Until the rules are in place, and where one of the parts cannot be switched off, no page loads at all.
//
// With Local Network on beside it (`BrowserHub.near`) the pages reach the devices there too, by the same addresses as a command:
// numbers of the local network, and plain `.local` names. What those pages load from the internet stays shut.
//
// Sites that the person let through beside Block Internet (`NetAllowance`) open here as well: by their very names, and only over a
// secure connection. What such a page loads from anywhere else stays shut.
//
// A chat with single sites blocked (`NetRules.sites`) has a wall of its own kind (`sites`), sealed the same way: everything
// loads but those sites, the names under them, and addresses on the internet by their number, which could be theirs.
@MainActor final class BrowserWall {
    /// The sites it keeps out. Nil for Block Internet, which keeps out all that is not on this Mac.
    let sites: Set<String>?
    /// The local network is open beside Block Internet.
    let near: Bool
    /// The names that the person let through beside it, each as it is (`hosts`).
    let allowed: Set<String>
    /// The sites that the person blocked, beside Block Internet: a name of this Mac's is among them too, and their word goes first.
    let barred: Set<String>
    /// The rules, once compiled.
    private(set) var list: WKContentRuleList?
    private var making: Task<WKContentRuleList?, Never>?
    private let folder: URL
    /// `folder`: where WebKit keeps the compiled rules. Not in its own folder in the Library.
    init(folder: URL, sites: Set<String>? = nil, near: Bool = false, allowed: Set<String> = [], barred: Set<String> = []) {
        self.folder = folder
        self.sites = sites
        self.near = near
        self.allowed = allowed
        self.barred = barred
        (names, whole) = sites == nil ? LocalNames.patterns : ([], true)
        others = sites == nil ? Self.others(LocalNames.proved()) : []
        engines = EngineDoor.ports.withLock { $0 }
        (identifier, source) = Self.made(sites, near, names, others, allowed, barred, engines)
    }
    private(set) var identifier: String
    private var source: String
    /// The names this Mac answers for, as the rules have them, and whether that is all of them (`LocalNames.patterns`).
    private var names: [String], whole: Bool
    /// What of them the files say otherwise about.
    private var others: [Other]
    /// The ports of this Mac at which engines listen. They have the internet, and the chat has a way of its own to its model (`EngineDoor`).
    private var engines: Set<Int>
    /// Goes up as the names change, and the rules with them.
    private(set) var edition = 0
    private static func made(_ sites: Set<String>?, _ near: Bool, _ names: [String], _ others: [Other], _ allowed: Set<String>, _ barred: Set<String>, _ engines: Set<Int>) -> (String, String) {
        let ports = engines.sorted().map { ":\($0)" }
        if let sites { return ("sites-" + Recipe.digest((sites.sorted() + ports).joined(separator: "\n")).prefix(16), rules(sites, engines: engines)) }
        // The names are in the identifier: WebKit keeps compiled rules by it, also past the app's end.
        let all = names + others.map { ($0.open ? "+" : "-") + $0.pattern } + allowed.sorted().map { "=" + $0 } + barred.sorted().map { "!" + $0 } + ports, added = all.isEmpty ? "" : "-" + Recipe.digest(all.joined(separator: "\n")).prefix(16)
        return ((near ? identifier + "-and-network" : identifier) + added, rules(near: near, names: names, others: others, allowed: allowed, barred: barred, engines: engines))
    }
    /// A name, or a domain, that the pattern of a domain covers and that leads somewhere else than that domain: `192.0.2.1 old.test`
    /// in `/etc/hosts` beside `/etc/resolver/test`. macOS goes by the line for the very name, then by the longest domain.
    struct Other: Equatable {
        let pattern: String, open: Bool
    }
    /// In the order the rules need them, as the last that matches counts: the domains, shorter ones first, then the names.
    nonisolated static func others(_ book: LocalNames.Book) -> [Other] {
        func written(_ name: String) -> String { name.replacingOccurrences(of: ".", with: #"\\."#) }
        let domains = book.domains.sorted { ($0.name.count, $0.name) < ($1.name.count, $1.name) }.flatMap { domain -> [Other] in
            let over = book.domains.filter { !$0.name.isEmpty && domain.name.hasSuffix("." + $0.name) }.max { $0.name.count < $1.name.count }
            guard let over, over.servers.isEmpty != domain.servers.isEmpty else { return [] }
            return ["", #"[a-z0-9._-]+\\."#].map { Other(pattern: $0 + written(domain.name), open: !domain.servers.isEmpty) }
        }
        let names = book.names.keys.sorted().compactMap { name -> Other? in
            guard let domain = book.domain(of: name), case let own = LocalNames.here(name, in: book), own == domain.servers.isEmpty,
                  name.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || ".-_".contains($0)) }) else { return nil }
            return Other(pattern: written(name), open: own)
        }
        return domains + names
    }
    /// Takes in what has changed in `/etc/hosts` and `/etc/resolver`.
    func refresh() {
        guard sites == nil else { return }
        let now = LocalNames.patterns, others = Self.others(LocalNames.proved())
        whole = now.whole
        let engines = EngineDoor.ports.withLock { $0 }
        guard now.names != names || others != self.others || engines != self.engines else { return }
        (names, self.others, self.engines) = (now.names, others, engines)
        (identifier, source) = Self.made(nil, near, names, others, allowed, barred, engines)
        (list, making) = (nil, nil)
        edition += 1
    }
    /// The wall of a chat with these sites blocked, beside this one.
    func beside(_ sites: Set<String>) -> BrowserWall { BrowserWall(folder: folder, sites: sites) }
    /// The wall of a chat with Block Internet that has sites let through or blocked, beside this one.
    func beside(allowed: Set<String>, barred: Set<String>, near: Bool) -> BrowserWall { BrowserWall(folder: folder, near: near, allowed: allowed, barred: barred) }
    /// The one with the local network open.
    private(set) lazy var wider = BrowserWall(folder: folder, near: true)

    /// The rules, compiled the first time they are asked for. Nil when WebKit does not take them.
    func rules() async -> WKContentRuleList? {
        if let list { return list }
        let task = making ?? Task { @MainActor [folder, identifier, source] in
            guard (try? BrowserHub.guarded(folder)) != nil, let store = WKContentRuleListStore(url: folder) else { return nil }
            return try? await store.compileContentRuleList(forIdentifier: identifier, encodedContentRuleList: source)
        }
        making = task
        let mine = edition, made = await task.value
        // The names changed while these were made.
        guard mine == edition else { return await rules() }
        list = made
        if made == nil { making = nil }
        return made
    }

    /// Whether a page or a part of one may load behind this wall.
    func allows(_ url: URL) -> Bool {
        if let sites { return Self.bar(url, sites) == nil }
        return !EngineDoor.serves(url) && (Self.allows(url, near: near) && !crowded(url) || Self.passes(url, allowed)) && Self.site(url, barred) == nil
    }
    /// The blocked site that an address is on or under. Nil for one that goes by a number.
    nonisolated static func site(_ url: URL, _ barred: Set<String>) -> String? {
        guard case .site(let site) = bar(url, barred) else { return nil }
        return site
    }
    /// The names that sites let through go by: each one's own and with "www." before it, but none that the person blocked.
    nonisolated static func hosts(_ sites: some Sequence<String>, but shut: Set<String>) -> Set<String> {
        let rules = NetRules(sites: shut)
        return Set(sites.compactMap(NetSite.listed).flatMap { [$0, "www." + $0] }.filter { rules.covering($0) == nil })
    }
    /// Whether an address is on one of these names, over a secure connection to the port of the web. Nothing under them, and none
    /// with a name in front of an @.
    nonisolated static func passes(_ url: URL, _ allowed: Set<String>) -> Bool {
        guard !allowed.isEmpty, ["https", "wss"].contains(url.scheme?.lowercased() ?? ""), url.port ?? 443 == 443, url.user == nil, url.password == nil,
              let host = url.host(percentEncoded: false)?.lowercased() else { return false }
        return allowed.contains(host)
    }
    /// Whether an address goes by a name of `/etc/hosts` that the rules don't have, as there are too many.
    func crowded(_ url: URL) -> Bool {
        guard sites == nil, !whole, let host = url.host(percentEncoded: false)?.lowercased(), !BrowserTab.loopback(host), LocalNames.leads(host) else { return false }
        // The rules are text in JSON, where a backslash is two.
        return !names.contains { host.range(of: "^" + $0.replacingOccurrences(of: #"\\"#, with: #"\"#) + "$", options: .regularExpression) != nil }
    }

    /// What keeps an address out of the browser of a chat with sites blocked.
    enum Bar: Equatable {
        /// It is on this site, or under it.
        case site(String)
        /// It is on the internet, and goes by a number or by what only a look-up takes for a name.
        case unnamed
        /// The model's server, which could read such a site for the chat.
        case engine
    }
    nonisolated static func bar(_ url: URL, _ sites: Set<String>) -> Bar? {
        guard !sites.isEmpty, ["http", "https", "ws", "wss"].contains(url.scheme?.lowercased() ?? ""), let host = url.host(percentEncoded: false) else { return nil }
        if EngineDoor.serves(url) { return .engine }
        switch NetSite.host(host) {
        case .name(let name):
            return NetRules(sites: sites).covering(name).map(Bar.site)
        case .address(let number): return BrowserTab.loopback(number) || NetAddress.near(number) ? nil : .unnamed
        case .odd: return .unnamed
        }
    }
    /// The same for WebKit, which has an address with its host in small letters, and a number written in the one way. The
    /// names are a list's own (`NetSite.listed`): letters, digits, dots, hyphens and underscores. An address of this Mac or its
    /// network is matched up to the slash after its port, so that one in front of an @ is no way past.
    nonisolated static func rules(_ sites: Set<String>, engines: Set<Int> = []) -> String {
        let number = #"[0-9]+\\.[0-9]+\\.[0-9]+\\.[0-9]+"#
        let barred = named(sites) + ["", "[^/]*@"].flatMap { ["^[a-z]+://\($0)\(number)[:/]", #"^[a-z]+://\#($0)\\["#] }
        let passed = ([#"127\\.[0-9]+\\.[0-9]+\\.[0-9]+"#, #"\\[::1\\]"#] + nearby).flatMap { ["^[a-z]+://\($0)/", "^[a-z]+://\($0):[0-9]+/"] }
        let lines = barred.map { #"{"trigger":{"url-filter":"\#($0)"},"action":{"type":"block"}}"# }
            + passed.map { #"{"trigger":{"url-filter":"\#($0)"},"action":{"type":"ignore-previous-rules"}}"# }
            + shut(engines)
        return "[" + lines.joined(separator: ",\n") + "]"
    }

    /// The engines' ports by every way this Mac is called.
    private nonisolated static func shut(_ engines: Set<Int>, names: [String] = []) -> [String] {
        guard !engines.isEmpty else { return [] }
        let own = NetSockets.ownAddresses().filter { ChatNetwork.numeric($0) }.sorted().map { $0.contains(":") ? #"\\["# + $0 + #"\\]"# : $0.replacingOccurrences(of: ".", with: #"\\."#) }
        let hosts = [#"localhost"#, #"[a-z0-9._-]+\\.localhost"#, #"127\\.[0-9]+\\.[0-9]+\\.[0-9]+"#, #"0\\.0\\.0\\.0"#, #"\\[::1?\\]"#] + own + names
        return engines.sorted().flatMap { port in hosts.flatMap { host in ["", "[^/]*@"].map { #"{"trigger":{"url-filter":"^[a-z]+://\#($0)\#(host):\#(port)/"},"action":{"type":"block"}}"# } } }
    }

    /// The sites with every name under them.
    private nonisolated static func named(_ sites: Set<String>) -> [String] {
        sites.sorted().map { $0.replacingOccurrences(of: ".", with: #"\\."#) }.flatMap { name in
            ["", #"[^/]*\\."#, "[^/]*@"].flatMap { before in ["", #"\\."#].map { "^[a-z]+://\(before)\(name)\($0)[:/]" } }
        }
    }

    /// The local network by its numbers, as WebKit's rules have them.
    private nonisolated static let nearby: [String] = {
        let two = #"[0-9]+\\.[0-9]+"#
        return [#"10\\.[0-9]+\\."# + two, #"192\\.168\\."# + two, #"169\\.254\\."# + two]
            + (16 ... 31).map { #"172\\.\#($0)\\."# + two } + [#"\\[f[cd][0-9a-f:]+\\]"#, #"\\[fe[89ab][0-9a-f:]+\\]"#]
    }()
    #if TESTING
    /// A host that counts as a device on the local network. The checks have none: they must not reach for one.
    nonisolated(unsafe) static var device: (host: String, rule: String)?
    #endif
    /// Whether the host of an address is a device's on the local network (`NetSite.device`).
    nonisolated static func device(_ url: URL) -> Bool {
        guard ["http", "https", "ws", "wss"].contains(url.scheme?.lowercased() ?? ""), let host = url.host(percentEncoded: false) else { return false }
        #if TESTING
        if let device, device.host == host { return true }
        #endif
        return NetSite.device(NetSite.host(host))
    }

    nonisolated static let identifier = "this-mac"
    /// Whether a page or a part of one may load: from this Mac, from a device on the local network with `near`, or from no server
    /// at all.
    nonisolated static func allows(_ url: URL, near: Bool = false) -> Bool {
        switch url.scheme?.lowercased() {
        case "http", "https", "ws", "wss": BrowserTab.here(url.host(percentEncoded: false) ?? "") || near && device(url)
        case "file", "about", "data", "blob", "javascript": true
        default: false
        }
    }
    /// The same for WebKit: everything is blocked but what follows. An address is matched up to the slash after its host
    /// and port, so that a name in front of an @ is no way past.
    /// `names`: those this Mac answers for. `others`: what of them leads elsewhere after all, or here.
    /// `allowed`: the names let through beside. `barred`: the sites the person blocked, which come last, as the last rule that matches
    /// counts.
    nonisolated static func rules(near: Bool, names: [String] = [], others: [Other] = [], allowed: Set<String> = [], barred: Set<String> = [], engines: Set<Int> = []) -> String {
        var hosts = [#"localhost"#, #"[a-z0-9._-]+\\.localhost"#, #"127\\.[0-9]+\\.[0-9]+\\.[0-9]+"#, #"\\[::1\\]"#] + names
        if near { hosts += nearby + [#"[a-z0-9_-]+\\.local\\.?"#] }
        #if TESTING
        if near, let device { hosts.append(device.rule) }
        #endif
        let passed = hosts.flatMap { ["^[a-z]+://\($0)/", "^[a-z]+://\($0):[0-9]+/"] } + ["^file:", "^about:", "^data:", "^blob:"]
        let lines = [#"{"trigger":{"url-filter":".*"},"action":{"type":"block"}}"#]
            + passed.map { #"{"trigger":{"url-filter":"\#($0)"},"action":{"type":"ignore-previous-rules"}}"# }
            + others.flatMap { other in
                ["^[a-z]+://\(other.pattern)/", "^[a-z]+://\(other.pattern):[0-9]+/"].map { #"{"trigger":{"url-filter":"\#($0)"},"action":{"type":"\#(other.open ? "ignore-previous-rules" : "block")"}}"# }
            }
            + allowed.sorted().map { $0.replacingOccurrences(of: ".", with: #"\\."#) }.flatMap { name in
                ["https", "wss"].flatMap { ["^\($0)://\(name)/", "^\($0)://\(name):443/"] }.map { #"{"trigger":{"url-filter":"\#($0)"},"action":{"type":"ignore-previous-rules"}}"# }
            }
            + named(barred).map { #"{"trigger":{"url-filter":"\#($0)"},"action":{"type":"block"}}"# }
            + shut(engines, names: names)
            // A new window is refused by the tab, which can say so; what it would load is under the rules above.
            + [#"{"trigger":{"url-filter":".*","resource-type":["popup"]},"action":{"type":"ignore-previous-rules"}}"#]
        return "[" + lines.joined(separator: ",\n") + "]"
    }

    /// What the rules do not reach, by WebKit's own names for its features. All of them are on for other chats.
    nonisolated static let sealed: Set<String> = ["PeerConnectionEnabled", "ServiceWorkersEnabled", "SharedWorkerEnabled", "LinkPreconnect"]
    /// The same, for those that not every macOS 26 and 27 has.
    nonisolated static let alsoSealed: Set<String> = ["WebTransportEnabled", "LinkPreconnectEarlyHintsEnabled",
                                                      "SpeculationRulesPrefetchEnabled", "DNSPrefetchingEnabled"]
    /// Switches them off, or on again. False when one of `sealed` cannot be. They count from the next page on.
    static func seal(_ preferences: WKPreferences, _ on: Bool) -> Bool {
        let all = NSSelectorFromString("_features"), set = NSSelectorFromString("_setEnabled:forFeature:")
        let kind = WKPreferences.self as AnyObject
        guard kind.responds(to: all), preferences.responds(to: set),
              let features = kind.perform(all)?.takeUnretainedValue() as? [NSObject] else { return false }
        typealias Setter = @convention(c) (AnyObject, Selector, Bool, AnyObject) -> Void
        let setter = unsafeBitCast(preferences.method(for: set), to: Setter.self)
        var done: Set<String> = []
        for feature in features where feature.responds(to: NSSelectorFromString("key")) {
            guard let key = feature.value(forKey: "key") as? String, sealed.contains(key) || alsoSealed.contains(key) else { continue }
            // On again as WebKit has it by itself.
            let standard = (feature.value(forKey: "defaultValue") as? NSNumber)?.boolValue ?? true
            setter(preferences, set, on ? false : standard, feature)
            done.insert(key)
        }
        // Only this Mac's pages load, and sites the person named: no address is to be looked up among the harmful ones, which asks
        // the internet.
        preferences.isFraudulentWebsiteWarningEnabled = !on
        return sealed.isSubset(of: done)
    }

    // MARK: Words

    nonisolated static let reason = reason(near: false)
    /// `near`: the local network is open beside it.
    /// `some`: sites are let through beside it.
    nonisolated static func reason(near: Bool, some: Bool = false) -> String {
        "Block Internet is on for this chat, so its browser opens only this Mac" + (some ? (near ? ", your network" : "") + " and the sites you allowed." : near ? " and your network." : ".")
    }
    /// For a site that is let through, asked for without a secure connection, or at a port of its own.
    nonisolated static func unsecured(_ url: URL) -> String {
        "\(BrowserHub.site(url)) did not open. A site you allowed beside Block Internet opens only over https://, and at no other port than the usual one." + (BrowserTab.secured(url).map { " Try \($0) instead." } ?? "")
    }
    /// For a name of this Mac's that the rules can't have.
    nonisolated static let crowd = "This Mac’s /etc/hosts has more names than Block Internet can let through one by one, so names from it don’t open while it is on."
    /// For a device while the local network is off: the switch that would let it through.
    nonisolated static let unreached = "Local Network is off for this chat, on its Network page."
    /// The same for a chat with sites blocked.
    nonisolated static func refused(_ url: URL, _ bar: Bar) -> String {
        let shown = BrowserHub.site(url)
        return switch bar {
        case .site(let site): "\(shown) did not open. " + (shown.hasSuffix("//" + site) || shown == site ? "It" : site) + " is blocked for this chat, on its Network page."
        case .unnamed: "\(shown) did not open. While sites are blocked for this chat, its browser opens the others by name, not by number."
        case .engine: "\(shown) did not open. It is the model's server, which has the internet, and this chat is kept off it or off some sites. The chat's model works all the same."
        }
    }
    nonisolated static func agent(_ sites: Set<String>) -> String {
        "Blocked for this chat, with every name under \(sites.count == 1 ? "it" : "them"): \(sites.sorted().prefix(20).joined(separator: ", "))"
            + (sites.count > 20 ? " and \(sites.count - 20) more" : "") + ". \(sites.count == 1 ? "It does" : "They do") not open, and the person is not asked."
    }
    nonisolated static let unshut = "No site is blocked for this chat any more."
    /// In the pane, when a page did not open.
    nonisolated static func refused(_ url: URL, near: Bool = false, allowed: Set<String> = []) -> String {
        if url.host(percentEncoded: false).map({ allowed.contains($0.lowercased()) }) == true { return unsecured(url) }
        return "\(BrowserHub.site(url)) did not open. " + (!near && device(url) ? unreached : reason(near: near, some: !allowed.isEmpty))
    }
    /// In the pane, when Block Internet was switched on with pages open that are not of this Mac.
    nonisolated static func emptied(_ sites: [String], near: Bool = false, some: Bool = false) -> String {
        "\(BrowserSettings.listed(sites)) closed. " + reason(near: near, some: some)
    }
    /// For the agent, in `status` and the news.
    nonisolated static func agent(near: Bool, allowed: [String] = []) -> String {
        guard allowed.isEmpty else {
            return "\(blocks): the browser opens and loads only this Mac (localhost, 127.0.0.1)" + (near ? ", devices on the local network" : "")
                + " and the sites the person allowed, over https and by these names alone: \(allowed.prefix(20).joined(separator: ", "))" + (allowed.count > 20 ? " and \(allowed.count - 20) more" : "")
                + ". What their pages load from other sites stays shut. Other sites do not open, and the person is not asked about those." + (near ? "" : " Local Network is off too.")
        }
        return "\(blocks): the browser opens and loads only this Mac (localhost, 127.0.0.1)" + (near ? " and devices on the local network, by number or by their .local names. " : ". ")
            + "Sites beyond \(near ? "them" : "it") do not open, and the person is not asked about those." + (near ? "" : " Local Network is off too.")
    }
    nonisolated static let blocks = "Block Internet is on for this chat"
}

// MARK: - The hub's part

extension BrowserHub {
    /// Whether Block Internet keeps the address out of the chat's browser.
    func barred(_ chat: UUID, _ url: URL) -> Bool {
        guard offline.contains(chat) else { return bar(chat, url) != nil }
        return EngineDoor.serves(url) || !BrowserWall.allows(url, near: near.contains(chat)) && !BrowserWall.passes(url, hosts(chat)) || blockedHere(chat, url) != nil
    }
    /// The site that keeps an address out which Block Internet leaves open: a name of this Mac's or its network's that the person blocked.
    func blockedHere(_ chat: UUID, _ url: URL) -> BrowserWall.Bar? {
        guard offline.contains(chat), BrowserWall.allows(url, near: near.contains(chat)), let site = BrowserWall.site(url, shut[chat] ?? []) else { return nil }
        return .site(site)
    }
    /// The names let through for the chat beside Block Internet. None while that is off: they rest.
    func hosts(_ chat: UUID) -> Set<String> {
        guard offline.contains(chat), let sites = passes[chat], !sites.isEmpty else { return [] }
        return BrowserWall.hosts(sites, but: shut[chat] ?? [])
    }
    /// The sites of those, for the agent: without the "www." beside each.
    func passed(_ chat: UUID) -> [String] { let hosts = hosts(chat); return hosts.filter { !$0.hasPrefix("www.") || !hosts.contains(String($0.dropFirst(4))) }.sorted() }
    /// What the agent hears of Block Internet.
    func offlineWords(_ chat: UUID) -> String {
        let sites = (shut[chat] ?? []).filter { LocalNames.here($0) || LocalNames.here("www." + $0) }
        return BrowserWall.agent(near: near.contains(chat), allowed: passed(chat)) + (sites.isEmpty ? "" : " " + BrowserWall.agent(sites))
    }
    /// The same of the sites blocked for the chat.
    func bar(_ chat: UUID, _ url: URL) -> BrowserWall.Bar? { shut[chat].flatMap { BrowserWall.bar(url, $0) } }
    /// Which of the two keeps an address out, for the agent and for the pane.
    func barring(_ chat: UUID, _ url: URL) -> Refusal.Reason { offline.contains(chat) && blockedHere(chat, url) == nil ? .internet : .site }
    func barredWords(_ chat: UUID, _ url: URL) -> String {
        if EngineDoor.serves(url) { return BrowserWall.refused(url, .engine) }
        if let bar = offline.contains(chat) ? blockedHere(chat, url) : bar(chat, url) { return BrowserWall.refused(url, bar) }
        return BrowserWall.refused(url, near: near.contains(chat), allowed: hosts(chat))
    }
    /// What holds the chat's pages. Nil when nothing does.
    func wall(of chat: UUID) -> BrowserWall? {
        guard offline.contains(chat) else { return fences[chat] }
        let hosts = hosts(chat), near = near.contains(chat), barred = shut[chat] ?? []
        guard !hosts.isEmpty || !barred.isEmpty else { return near ? wall.wider : wall }
        if let door = doors[chat], door.allowed == hosts, door.barred == barred, door.near == near { return door }
        let door = wall.beside(allowed: hosts, barred: barred, near: near)
        doors[chat] = door
        return door
    }

    /// The person blocked other sites for the chat. Its tabs keep to that from the next load on, and what is open from a site
    /// that is blocked now closes. With Block Internet on, nothing changes until that is off.
    func shutChanged(_ chat: UUID, _ before: Set<String>) {
        let sites = shut[chat] ?? []
        fences[chat] = sites.isEmpty ? nil : wall.beside(sites)
        guard !offline.contains(chat) else {
            // A name that was let through may be among them now, or one of this Mac's.
            reachChanged(chat, "Blocked for this chat, on its Network page.")
            return
        }
        for approval in questions[chat] ?? [] where barred(chat, approval.url) {
            if let record = groups[chat]?.record(approval.tab) { conclude(record, .deny, .site) }
        }
        if let offer = offers[chat], barred(chat, offer) { offers[chat] = nil }
        stopDownloads(chat)
        var gone: [String] = []
        for record in records(chat) {
            // What the seal switches off is off from a page's start on, so with the first site each page begins anew.
            let begins = record.tab.wall == nil && !sites.isEmpty
            record.tab.setWall(fences[chat])
            // It was open: nobody is asked about it a second time.
            if begins, let url = record.tab.url, Self.web(url), !barred(chat, url) { record.visit = Self.site(url) }
            guard begins || record.tab.url.map({ barred(chat, $0) }) == true, let url = record.tab.enclose() else { continue }
            let site = Self.site(url)
            if !gone.contains(site) { gone.append(site) }
        }
        if !gone.isEmpty { tabProblems[chat] = "\(BrowserSettings.listed(gone)) closed: blocked for this chat, on its Network page." }
        tell(chat, sites.isEmpty ? BrowserWall.unshut : BrowserWall.agent(sites) + (gone.isEmpty ? "" : " \(BrowserSettings.listed(gone)) closed."),
             replacing: before.isEmpty ? BrowserWall.unshut : BrowserWall.agent(before))
    }

    /// Block Internet was switched on: the chat's tabs reach this Mac alone from now on. What was open from elsewhere
    /// closes, and a question about such a site is over.
    func enclose(_ chat: UUID) {
        for approval in questions[chat] ?? [] {
            if let record = groups[chat]?.record(approval.tab) { conclude(record, .deny, .internet) }
        }
        if let offer = offers[chat], barred(chat, offer) { offers[chat] = nil }
        quieted[chat] = nil
        stopDownloads(chat)
        var gone: [String] = []
        for record in records(chat) {
            record.tab.setWall(wall(of: chat))
            guard let url = record.tab.enclose() else { continue }
            let site = Self.site(url)
            if !gone.contains(site) { gone.append(site) }
        }
        if !gone.isEmpty { tabProblems[chat] = BrowserWall.emptied(gone, near: near.contains(chat), some: !hosts(chat).isEmpty) }
        tell(chat, offlineWords(chat) + (gone.isEmpty ? "" : " \(BrowserSettings.listed(gone)) closed."), replacing: "Block Internet is off")
    }
    /// Local Network was switched beside Block Internet. The pages that are open stay, under the new rules from now on, but for one
    /// of a device that is out of reach now.
    func nearChanged(_ chat: UUID) { reachChanged(chat, BrowserWall.unreached) }
    /// The same for the sites that are let through beside it: one that the person took back closes.
    func reachChanged(_ chat: UUID, _ why: String = "Block Internet is on for this chat, and you no longer allow it there.") {
        if passes[chat] == nil, shut[chat] == nil { doors[chat] = nil }
        for approval in questions[chat] ?? [] where barred(chat, approval.url) {
            if let record = groups[chat]?.record(approval.tab) { conclude(record, .deny, .internet) }
        }
        if let offer = offers[chat], barred(chat, offer) { offers[chat] = nil }
        stopDownloads(chat)
        var gone: [String] = []
        for record in records(chat) {
            record.tab.setWall(wall(of: chat))
            guard record.tab.url.map({ barred(chat, $0) }) == true, let url = record.tab.enclose() else {
                Task { await record.tab.raiseWall() }
                continue
            }
            let site = Self.site(url)
            if !gone.contains(site) { gone.append(site) }
        }
        // What was said of a device or of what is reached is no longer so.
        landed(chat)
        if !gone.isEmpty { tabProblems[chat] = "\(BrowserSettings.listed(gone)) closed. " + why }
        tell(chat, offlineWords(chat) + (gone.isEmpty ? "" : " \(BrowserSettings.listed(gone)) closed."), replacing: BrowserWall.blocks)
    }
    /// The next page is there: what the pane said of one that did not open, or of what an earlier one was missing, goes.
    func landed(_ chat: UUID) {
        guard let line = unopenedLines.removeValue(forKey: chat), tabProblems[chat] == line else { return }
        tabProblems[chat] = nil
    }
    /// Says it in the pane until the next page is there.
    func say(unopened line: String, _ chat: UUID) {
        tabProblems[chat] = line
        unopenedLines[chat] = line
    }
    /// Switched off again: from the next page on, the chat's tabs load what others do.
    func release(_ chat: UUID) {
        for record in records(chat) { record.tab.setWall(fences[chat]) }
        if let line = tabProblems[chat], line.contains("Block Internet is on") || line.contains("Local Network is off") { tabProblems[chat] = nil }
        quieted[chat] = nil
        tell(chat, "Block Internet is off for this chat: sites beyond this Mac can open again.", replacing: BrowserWall.blocks)
    }
}
