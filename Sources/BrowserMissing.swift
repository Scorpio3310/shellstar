import SwiftUI

// What a page is without while Block Internet is on, such as its font: a line over the page says it for as long as the page that is
// open lacks it, and Allow… lets the site through once the person says so. Nothing else does: an address can carry words out, a font
// service's too.

/// A place that a page beside a chat went to, or was kept from.
struct BrowserVisit: Equatable {
    let url: URL
    /// The page it was for. However much of it comes from one place, that counts once.
    var page = ""
    /// What kept it out. Nil for one that was reached.
    var stopped: NetStop?
}

/// What Block Internet kept from the page that is open in a tab.
struct BrowserMissing: Equatable {
    /// One site, by the name that the page asked for.
    struct Site: Hashable, Sendable {
        let host: String
        /// The page asked for it over a secure connection at the usual port. Only that can be let through.
        var secure = true
        /// A device on the local network, which Local Network decides about.
        var device = false
    }
    /// The document it is of (`BrowserTab.generation`).
    let page: Int
    var sites: [Site] = []
    /// A page may ask for a hundred things. The console names each.
    static let most = 40

    mutating func add(_ site: Site) {
        guard let at = sites.firstIndex(where: { $0.host == site.host }) else {
            if sites.count < Self.most { sites.append(site) }
            return
        }
        if site.secure { sites[at].secure = true }
    }

    /// Font services whose stylesheet is on the one name and whose files are on the others. The page asks for those only once it has the
    /// first, so the person would be asked twice. Both stand in the one question.
    static let partners = ["fonts.googleapis.com": ["fonts.gstatic.com"], "api.fontshare.com": ["cdn.fontshare.com"]]

    /// The line over the page. `open`: they could load by now, and the page only has to be loaded again.
    static func line(_ sites: [Site], open: Bool) -> String {
        let named = sites.contains { !$0.device } ? sites.filter { !$0.device } : sites
        guard let first = named.first.map({ NetName.cut($0.host) }) else { return "" }
        let names = named.count == 2 ? "\(first) and \(NetName.cut(named[1].host))" : named.count > 2 ? "\(first) and \(named.count - 1) other sites" : first
        if open { return "This page was loaded without \(names)." }
        return named[0].device ? "Local Network is off, so this page is without \(names)." : "Block Internet kept out \(names)."
    }
    /// For the agent, beside the names: a model that sees another font would mend the page's code.
    static let agent = "Block Internet is on for this chat and kept these sites out of the page, so a font, a style, a script or a picture from there is missing. "
        + "The page's code is not at fault: don't change it for that. The person sees it too, and only they can allow a site."
}

// MARK: - The hub's part

extension BrowserHub {
    /// A page asked for something that Block Internet keeps out.
    func keptOut(_ record: Record, _ url: URL) {
        visited(record, url, stopped: true)
        guard offline.contains(record.chat), let host = url.host(percentEncoded: false)?.lowercased(), !host.isEmpty else { return }
        let page = record.tab.generation, scheme = url.scheme?.lowercased() ?? ""
        var now = missing[record.chat]?[record.name] ?? BrowserMissing(page: page)
        if now.page != page { now = BrowserMissing(page: page) }
        now.add(.init(host: host, secure: ["https", "wss"].contains(scheme) && url.port ?? 443 == 443, device: BrowserWall.device(url)))
        guard missing[record.chat]?[record.name] != now else { return }
        missing[record.chat, default: [:]][record.name] = now
    }
    /// Whether a site that a page was without is out of its reach still.
    func isKeptOut(_ chat: UUID, _ site: BrowserMissing.Site) -> Bool {
        guard offline.contains(chat) else { return false }
        if site.device { return !near.contains(chat) }
        guard site.secure, let url = URL(string: "https://\(site.host)/") else { return true }
        return barred(chat, url)
    }
    /// What the page in front is without, but for what the person has sent away. `open`: all of it could load by now.
    func lacking(_ chat: UUID) -> (sites: [BrowserMissing.Site], open: Bool)? {
        guard let record = groups[chat]?.frontRecord, let missing = missing[chat]?[record.name], missing.page == record.tab.generation else { return nil }
        let left = missing.sites.filter { quieted[chat]?.contains($0.host) != true }, still = left.filter { isKeptOut(chat, $0) }
        return left.isEmpty ? nil : still.isEmpty ? (left, true) : (still, false)
    }
    /// The person sent the line away: these sites are not named again in this chat, as long as Block Internet stays on.
    func quiet(_ chat: UUID) {
        guard let lacking = lacking(chat) else { return }
        quieted[chat, default: []].formUnion(lacking.sites.map(\.host))
    }
    /// The page in front loads again, now that more of it may.
    func loadAgain(_ chat: UUID) {
        guard let record = groups[chat]?.frontRecord else { return }
        reload(chat, record.name)
    }
    /// What the agent hears of it, once for each page.
    func missingWords(_ record: Record) -> [String] {
        guard let missing = missing[record.chat]?[record.name], missing.page == record.tab.generation, record.lacks != missing.page else { return [] }
        let still = missing.sites.filter { isKeptOut(record.chat, $0) && !$0.device }
        guard !still.isEmpty else { return [] }
        record.lacks = missing.page
        let names = still.prefix(10).map { NetName.cut($0.host, 60) }.joined(separator: ", ") + (still.count > 10 ? " and \(still.count - 10) more" : "")
        return [BrowserPolicy.untrusted("Kept out: " + names, source: Self.display(record.page.url ?? URL(string: "about:blank")!)), BrowserMissing.agent]
    }
}

// MARK: - The window's part

extension PickerState {
    /// Which sites that a page is without the person can let through for the browser, each with those it needs beside it, as one question
    /// names them. `why`: a sentence for when it is none.
    func offers(_ sites: [BrowserMissing.Site], in chat: OpenChat, on hub: NetworkHub? = nil) -> (asks: [[String]], why: String?) {
        let network = hub ?? network
        if let why = allowRefused(chat, on: hub) { return ([], why) }
        var asks: [[String]] = [], why: String?
        for site in sites where !site.device {
            guard let name = NetAllowance.name(site.host), let listed = Self.listed(name) else {
                if case .address = NetSite.host(site.host) { why = why ?? NetworkWords.onlyNamed } else { why = why ?? NetSite.shared(site.host) }
                continue
            }
            guard site.secure else { why = why ?? NetworkWords.onlySecure; continue }
            if network.refuses?(name) == true { why = why ?? NetworkWords.cloud; continue }
            if let above = network.list(chat.id).above(listed) { why = why ?? NetworkWords.under(above); continue }
            guard !asks.contains(where: { $0.contains(name) }) else { continue }
            let others = (BrowserMissing.partners[name] ?? []).filter { browsers.isKeptOut(chat.id, .init(host: $0)) }
            asks.removeAll { $0.allSatisfy(others.contains) }
            asks.append([name] + others)
        }
        return (asks, asks.isEmpty ? why : nil)
    }
    /// The name a list has a site by, without the "www." before it.
    private static func listed(_ host: String) -> String? { NetAllowance(host: host, commands: true).flatMap { NetSite.listed($0.site) } }
    /// The person let sites through for the browser beside a chat, and for nothing else of it: neither the harness nor its commands get
    /// there by this.
    func allowInBrowser(_ names: [String], in chat: OpenChat, always: Bool, shares: Bool, on hub: NetworkHub? = nil) {
        guard allowRefused(chat, on: hub) == nil else { return }
        let network = hub ?? network
        let pass = SitePass(browser: true, shares: shares)
        for site in names.compactMap(Self.listed) where network.refuses?(site) != true && network.list(chat.id).above(site) == nil {
            let takes = always && !networks.of(chat.folder).network.off.contains { site.hasSuffix("." + $0) }
            if takes { networks.save(chat.folder) { $0.allow(site, pass) } }
            network.arrange(chat.id, allowing: true) { $0.allow(site, pass, given: takes) }
        }
        noteSwitches()
    }
}

// MARK: - The line

/// The line over the page, with the question that its Allow… opens. The button is the app's own, over the page and not in it: what the
/// agent clicks and types goes to the page alone.
struct BrowserMissingBar: View {
    let state: PickerState
    let chat: OpenChat
    @State private var asking: [String]?

    var body: some View {
        let hub = state.browsers
        if let lacking = hub.lacking(chat.id) {
            let offers = lacking.open ? (asks: [], why: nil) : state.offers(lacking.sites, in: chat)
            BrowserMissingLine(sites: lacking.sites, open: lacking.open, asks: offers.asks, why: offers.why, asking: $asking, question: question, again: { hub.loadAgain(chat.id) }, dismiss: { hub.quiet(chat.id) })
                .modifier(BrowserBannerPlace())
        }
    }
    private func question(_ names: [String]) -> NetQuestion {
        NetQuestion(site: names.first ?? "", others: Array(names.dropFirst()), browser: true, whom: [], harness: chat.harness.name, project: state.projectName(of: chat), keeps: state.networks.keepingChats != .unkept,
                    tryOut: state.tryOut, allow: { scope, shares in
                        state.allowInBrowser(names, in: chat, always: scope == .always, shares: shares)
                        state.browsers.loadAgain(chat.id)
                    }, close: { asking = nil })
    }
}

struct BrowserMissingLine: View {
    let sites: [BrowserMissing.Site]
    var open = false
    var asks: [[String]] = []
    var why: String?
    /// The sites whose question is up, and that question.
    var asking: Binding<[String]?> = .constant(nil)
    var question: (([String]) -> NetQuestion)?
    var again: () -> Void = {}
    var dismiss: () -> Void = {}

    private var line: String { BrowserMissing.line(sites, open: open) + (why.map { " " + $0 } ?? "") }
    /// All of them, for the pointer.
    private var help: String { sites.count > 1 ? line + "\n" + sites.map { NetName.cut($0.host, 60) }.joined(separator: "\n") : line }

    var body: some View {
        BrowserBanner(symbol: open ? "arrow.clockwise" : "shield.fill", colour: open ? .accentColor : .orange, dismissHelp: "Don't say it again in this chat", dismiss: dismiss) {
            Text(line).lineLimit(3).fixedSize(horizontal: false, vertical: true).help(help)
        } action: {
            if open {
                Button("Reload", action: again).buttonStyle(BrowserProminentButtonStyle()).help("Load the page again, with what it was without")
            } else if !asks.isEmpty {
                Group {
                    if asks.count == 1 {
                        Button("Allow…") { asking.wrappedValue = asks[0] }.help("Allow " + Self.named(asks[0]) + " for this chat, or always in its project")
                    } else {
                        Menu("Allow…") { ForEach(asks, id: \.self) { names in Button(Self.named(names) + "…") { asking.wrappedValue = names } } }.help("Allow one of these sites")
                    }
                }
                .controlSize(.small).fixedSize()
                .panel(isPresented: Binding(get: { asking.wrappedValue != nil }, set: { if !$0 { asking.wrappedValue = nil } }), arrowEdge: .bottom) {
                    // It stands over the page, whose colours would shine through and take the words' contrast.
                    if let names = asking.wrappedValue, let question { question(names).presentationBackground(BrowserSurface.colour) }
                }
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Missing from the page")
    }
    static func named(_ names: [String]) -> String { names.map { NetName.cut($0) }.joined(separator: " and ") }
}
