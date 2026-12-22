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
// A chat with single sites blocked (`NetRules.sites`) has a wall of its own kind (`sites`), sealed the same way: everything
// loads but those sites, the names under them, and addresses on the internet by their number, which could be theirs.
@MainActor final class BrowserWall {
    /// The sites it keeps out. Nil for Block Internet, which keeps out all that is not on this Mac.
    let sites: Set<String>?
    /// The rules, once compiled.
    private(set) var list: WKContentRuleList?
    private var making: Task<WKContentRuleList?, Never>?
    private let folder: URL
    /// `folder`: where WebKit keeps the compiled rules. Not in its own folder in the Library.
    init(folder: URL, sites: Set<String>? = nil) {
        self.folder = folder
        self.sites = sites
        identifier = sites.map { "sites-" + Recipe.digest($0.sorted().joined(separator: "\n")).prefix(16) } ?? Self.identifier
        source = sites.map(Self.rules) ?? Self.rules
    }
    let identifier: String
    private let source: String
    /// The wall of a chat with these sites blocked, beside this one.
    func beside(_ sites: Set<String>) -> BrowserWall { BrowserWall(folder: folder, sites: sites) }

    /// The rules, compiled the first time they are asked for. Nil when WebKit does not take them.
    func rules() async -> WKContentRuleList? {
        if let list { return list }
        let task = making ?? Task { @MainActor [folder, identifier, source] in
            guard (try? BrowserHub.guarded(folder)) != nil, let store = WKContentRuleListStore(url: folder) else { return nil }
            return try? await store.compileContentRuleList(forIdentifier: identifier, encodedContentRuleList: source)
        }
        making = task
        let made = await task.value
        list = made
        if made == nil { making = nil }
        return made
    }

    /// Whether a page or a part of one may load behind this wall.
    func allows(_ url: URL) -> Bool { sites.map { Self.bar(url, $0) == nil } ?? Self.allows(url) }

    /// What keeps an address out of the browser of a chat with sites blocked.
    enum Bar: Equatable {
        /// It is on this site, or under it.
        case site(String)
        /// It is on the internet, and goes by a number or by what only a look-up takes for a name.
        case unnamed
    }
    nonisolated static func bar(_ url: URL, _ sites: Set<String>) -> Bar? {
        guard !sites.isEmpty, ["http", "https", "ws", "wss"].contains(url.scheme?.lowercased() ?? ""), let host = url.host(percentEncoded: false) else { return nil }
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
    nonisolated static func rules(_ sites: Set<String>) -> String {
        let number = #"[0-9]+\\.[0-9]+\\.[0-9]+\\.[0-9]+"#
        let named = sites.sorted().map { $0.replacingOccurrences(of: ".", with: #"\\."#) }.flatMap { name in
            ["", #"[^/]*\\."#, "[^/]*@"].flatMap { before in ["", #"\\."#].map { "^[a-z]+://\(before)\(name)\($0)[:/]" } }
        }
        let barred = named + ["", "[^/]*@"].flatMap { ["^[a-z]+://\($0)\(number)[:/]", #"^[a-z]+://\#($0)\\["#] }
        let two = #"[0-9]+\\.[0-9]+"#
        let near = [#"127\\.[0-9]+\\."# + two, #"10\\.[0-9]+\\."# + two, #"192\\.168\\."# + two, #"169\\.254\\."# + two]
            + (16 ... 31).map { #"172\\.\#($0)\\."# + two } + [#"\\[::1\\]"#, #"\\[f[cd][0-9a-f:]+\\]"#, #"\\[fe[89ab][0-9a-f:]+\\]"#]
        let passed = near.flatMap { ["^[a-z]+://\($0)/", "^[a-z]+://\($0):[0-9]+/"] }
        let lines = barred.map { #"{"trigger":{"url-filter":"\#($0)"},"action":{"type":"block"}}"# }
            + passed.map { #"{"trigger":{"url-filter":"\#($0)"},"action":{"type":"ignore-previous-rules"}}"# }
        return "[" + lines.joined(separator: ",\n") + "]"
    }

    nonisolated static let identifier = "this-mac"
    /// Whether a page or a part of one may load: from this Mac, or from no server at all.
    nonisolated static func allows(_ url: URL) -> Bool {
        switch url.scheme?.lowercased() {
        case "http", "https", "ws", "wss": BrowserTab.loopback(url.host(percentEncoded: false) ?? "")
        case "file", "about", "data", "blob", "javascript": true
        default: false
        }
    }
    /// The same for WebKit: everything is blocked but what follows. An address is matched up to the slash after its host
    /// and port, so that a name in front of an @ is no way past.
    nonisolated static let rules: String = {
        let hosts = [#"localhost"#, #"[a-z0-9._-]+\\.localhost"#, #"127\\.[0-9]+\\.[0-9]+\\.[0-9]+"#, #"\\[::1\\]"#]
        let passed = hosts.flatMap { ["^[a-z]+://\($0)/", "^[a-z]+://\($0):[0-9]+/"] } + ["^file:", "^about:", "^data:", "^blob:"]
        let lines = [#"{"trigger":{"url-filter":".*"},"action":{"type":"block"}}"#]
            + passed.map { #"{"trigger":{"url-filter":"\#($0)"},"action":{"type":"ignore-previous-rules"}}"# }
            // A new window is refused by the tab, which can say so; what it would load is under the rules above.
            + [#"{"trigger":{"url-filter":".*","resource-type":["popup"]},"action":{"type":"ignore-previous-rules"}}"#]
        return "[" + lines.joined(separator: ",\n") + "]"
    }()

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
        // Only this Mac's pages load, so there is no address to look up among the harmful ones.
        preferences.isFraudulentWebsiteWarningEnabled = !on
        return sealed.isSubset(of: done)
    }

    // MARK: Words

    nonisolated static let reason = "Block Internet is on for this chat, so its browser opens only this Mac."
    /// The same for a chat with sites blocked.
    nonisolated static func refused(_ url: URL, _ bar: Bar) -> String {
        let shown = BrowserHub.site(url)
        return switch bar {
        case .site(let site): "\(shown) did not open. " + (shown.hasSuffix("//" + site) || shown == site ? "It" : site) + " is blocked for this chat, on its Network page."
        case .unnamed: "\(shown) did not open. While sites are blocked for this chat, its browser opens the others by name, not by number."
        }
    }
    nonisolated static func agent(_ sites: Set<String>) -> String {
        "Blocked for this chat, with every name under \(sites.count == 1 ? "it" : "them"): \(sites.sorted().prefix(20).joined(separator: ", "))"
            + (sites.count > 20 ? " and \(sites.count - 20) more" : "") + ". \(sites.count == 1 ? "It does" : "They do") not open, and the person is not asked."
    }
    nonisolated static let unshut = "No site is blocked for this chat any more."
    /// In the pane, when a page did not open.
    nonisolated static func refused(_ url: URL) -> String { "\(BrowserHub.site(url)) did not open. " + reason }
    /// In the pane, when a page on this Mac asked for something elsewhere.
    nonisolated static func withheld(_ url: URL) -> String {
        "Block Internet is on for this chat, so this page can't load from \(BrowserHub.site(url))."
    }
    /// In the pane, when Block Internet was switched on with pages open that are not of this Mac.
    nonisolated static func emptied(_ sites: [String]) -> String {
        "\(BrowserSettings.listed(sites)) closed. " + reason
    }
    /// For the agent, in `status` and the news.
    nonisolated static let agent = "Block Internet is on for this chat: the browser opens and loads only this Mac (localhost, 127.0.0.1). "
        + "Sites beyond it do not open, and the person is not asked."
}

// MARK: - The hub's part

extension BrowserHub {
    /// Whether Block Internet keeps the address out of the chat's browser.
    func barred(_ chat: UUID, _ url: URL) -> Bool { offline.contains(chat) ? !BrowserWall.allows(url) : bar(chat, url) != nil }
    /// The same of the sites blocked for the chat.
    func bar(_ chat: UUID, _ url: URL) -> BrowserWall.Bar? { shut[chat].flatMap { BrowserWall.bar(url, $0) } }
    /// Which of the two keeps an address out, for the agent and for the pane.
    func barring(_ chat: UUID) -> Refusal.Reason { offline.contains(chat) ? .internet : .site }
    func barredWords(_ chat: UUID, _ url: URL) -> String {
        if !offline.contains(chat), let bar = bar(chat, url) { return BrowserWall.refused(url, bar) }
        return BrowserWall.refused(url)
    }
    /// What holds the chat's pages. Nil when nothing does.
    func wall(of chat: UUID) -> BrowserWall? { offline.contains(chat) ? wall : fences[chat] }

    /// The person blocked other sites for the chat. Its tabs keep to that from the next load on, and what is open from a site
    /// that is blocked now closes. With Block Internet on, nothing changes until that is off.
    func shutChanged(_ chat: UUID, _ before: Set<String>) {
        let sites = shut[chat] ?? []
        fences[chat] = sites.isEmpty ? nil : wall.beside(sites)
        guard !offline.contains(chat) else { return }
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
        if let offer = offers[chat], !BrowserWall.allows(offer) { offers[chat] = nil }
        withheld.remove(chat)
        stopDownloads(chat)
        var gone: [String] = []
        for record in records(chat) {
            record.tab.setWall(wall)
            guard let url = record.tab.enclose() else { continue }
            let site = Self.site(url)
            if !gone.contains(site) { gone.append(site) }
        }
        if !gone.isEmpty { tabProblems[chat] = BrowserWall.emptied(gone) }
        tell(chat, BrowserWall.agent + (gone.isEmpty ? "" : " \(BrowserSettings.listed(gone)) closed."), replacing: "Block Internet is off")
    }
    /// Switched off again: from the next page on, the chat's tabs load what others do.
    func release(_ chat: UUID) {
        for record in records(chat) { record.tab.setWall(fences[chat]) }
        if tabProblems[chat]?.contains("Block Internet is on") == true { tabProblems[chat] = nil }
        withheld.remove(chat)
        tell(chat, "Block Internet is off for this chat: sites beyond this Mac can open again.", replacing: BrowserWall.agent)
    }
    /// A page asked for something beyond this Mac. The pane says so once, since a page may ask for a hundred things;
    /// the console names each.
    func keptOut(_ record: Record, _ url: URL) {
        guard offline.contains(record.chat), tabProblems[record.chat] == nil, withheld.insert(record.chat).inserted else { return }
        tabProblems[record.chat] = BrowserWall.withheld(url)
    }
}
