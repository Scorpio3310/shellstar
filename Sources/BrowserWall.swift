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
@MainActor final class BrowserWall {
    /// The rules, once compiled.
    private(set) var list: WKContentRuleList?
    private var making: Task<WKContentRuleList?, Never>?
    private let folder: URL
    /// `folder`: where WebKit keeps the compiled rules. Not in its own folder in the Library.
    init(folder: URL) { self.folder = folder }

    /// The rules, compiled the first time they are asked for. Nil when WebKit does not take them.
    func rules() async -> WKContentRuleList? {
        if let list { return list }
        let task = making ?? Task { @MainActor [folder] in
            guard (try? BrowserHub.guarded(folder)) != nil, let store = WKContentRuleListStore(url: folder) else { return nil }
            return try? await store.compileContentRuleList(forIdentifier: Self.identifier, encodedContentRuleList: Self.rules)
        }
        making = task
        let made = await task.value
        list = made
        if made == nil { making = nil }
        return made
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
    func barred(_ chat: UUID, _ url: URL) -> Bool { offline.contains(chat) && !BrowserWall.allows(url) }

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
        for record in records(chat) { record.tab.setWall(nil) }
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
