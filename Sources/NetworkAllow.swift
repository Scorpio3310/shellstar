import Foundation

// MARK: What is let through beside Block Internet

/// One site that the person lets a chat with Block Internet reach, although the rest stays blocked: by its name, with or without
/// "www." before it, and no other name under it. It stands in the chat's list, or in its project's (`OwnSite.pass`), and is kept in
/// the Keychain alone (`NetworkBook`): what opens is never believed from a file. While Block Internet is off it rests.
///
/// The chat's proxy alone decides it, for each connection (`ChatNetwork`): the sandbox's profile stays as it is, so what
/// does not go through the proxy stays blocked. Only a connection to port 443 through a tunnel is let through, and only
/// to an address on the internet (`NetAddress.global`), which is looked up once, here, and is the one connected to.
///
/// What it can't keep out: whatever the chat's programs can read they can send to that site. And with some providers another
/// of their sites can be reached through it, which is tried first (`NetworkTry`). The question to the person says both.
struct NetAllowance: Sendable, Hashable, Codable {
    /// In small letters, without a dot at its end; one with other letters as its `xn--` name, as the program asked for it.
    let host: String
    /// For commands the agent runs; else for the harness's own program, when a web tool or an MCP server asked. The one
    /// does not open the site for the other: `npm install` gets its registry, and the harness's update check does not.
    let commands: Bool

    /// Nil for what is no name of a site: an address by its number in any way it can be written, this Mac and its
    /// network's names, and letters that a name on the wire does not have.
    init?(host: String, commands: Bool) {
        guard let name = Self.name(host) else { return nil }
        self.host = name
        self.commands = commands
    }

    static func name(_ host: String) -> String? {
        var name = host.lowercased()
        if name.hasSuffix(".") { name.removeLast() }
        let labels = name.split(separator: ".", omittingEmptySubsequences: false)
        guard name.count <= 253, labels.count >= 2, labels.allSatisfy(label), let last = labels.last, let first = last.first,
              // The look-up takes `127.1` and `0x7f.0x1` for addresses. No domain begins with a digit.
              first.isLetter, !local.contains(String(last)) else { return nil }
        return name
    }
    private static let local: Set<String> = ["localhost", "local", "internal", "lan", "home", "arpa"]
    private static func label(_ label: Substring) -> Bool {
        !label.isEmpty && label.count <= 63 && !label.hasPrefix("-") && !label.hasSuffix("-")
            && label.utf8.allSatisfy { (0x61 ... 0x7A).contains($0) || (0x30 ... 0x39).contains($0) || $0 == 0x2D || $0 == 0x5F }
    }
}

/// Which addresses are on the internet, and not this Mac, its network or a use of their own.
enum NetAddress {
    /// Whether an address by its number is one of the internet's. False for anything else, and for this Mac's own.
    static func global(_ address: String) -> Bool {
        let bare = NetEngine.bare(address)
        let own = NetSockets.ownAddresses()
        guard !own.contains(bare) else { return false }
        var four = in_addr(), six = in6_addr()
        if inet_pton(AF_INET, bare, &four) == 1 { return global(four: UInt32(bigEndian: four.s_addr)) }
        guard inet_pton(AF_INET6, bare, &six) == 1 else { return false }
        let bytes = withUnsafeBytes(of: &six) { Array($0) }
        // With IPv6 the Mac's network has addresses that look like the internet's: what shares its first half with one of
        // this Mac's own is next to it.
        let near = own.contains { mine in
            var other = in6_addr()
            return inet_pton(AF_INET6, mine, &other) == 1 && withUnsafeBytes(of: &other) { Array($0.prefix(8)) } == Array(bytes.prefix(8))
        }
        return !near && global(six: bytes)
    }
    private static func global(four: UInt32) -> Bool {
        let kept: [(UInt32, Int)] = [
            (0x0000_0000, 8), (0x0A00_0000, 8), (0x6440_0000, 10), (0x7F00_0000, 8), (0xA9FE_0000, 16), (0xAC10_0000, 12), (0xC000_0000, 24),
            (0xC000_0200, 24), (0xC058_6300, 24), (0xC0A8_0000, 16), (0xC612_0000, 15), (0xC633_6400, 24), (0xCB00_7100, 24), (0xE000_0000, 3),
        ]
        return !kept.contains { net, bits in four >> (32 - bits) == net >> (32 - bits) }
    }
    private static func global(six bytes: [UInt8]) -> Bool {
        func inner(_ at: Int) -> Bool { global(four: bytes[at ..< at + 4].reduce(0) { $0 << 8 | UInt32($1) }) }
        // NAT64, as a network without IPv4 has it, with the IPv4 address at its end.
        if Array(bytes[0 ..< 12]) == [0, 0x64, 0xFF, 0x9B, 0, 0, 0, 0, 0, 0, 0, 0] { return inner(12) }
        // Everything else on the internet is under 2000::/3; what is mapped, local or for many is not.
        guard bytes[0] >> 5 == 1 else { return false }
        // 6to4 holds an IPv4 address; Teredo, benchmarks, ORCHID and the examples are none of a site's.
        if bytes[0] == 0x20, bytes[1] == 0x02 { return inner(2) }
        if bytes[0] == 0x20, bytes[1] == 0x01, bytes[2] < 0x02 || bytes[2] == 0x0D && bytes[3] == 0xB8 { return false }
        return !(bytes[0] == 0x3F && bytes[1] == 0xFF)
    }
}

extension NetAllowance {
    /// Both for a site: the commands that the agent runs, and the harness itself. None for what can't be let through.
    static func both(_ host: String) -> Set<NetAllowance> { Set([true, false].compactMap { NetAllowance(host: host, commands: $0) }) }
    /// The site it is of, as the person's list has it: without the "www." that most sites have beside their own name.
    var site: String {
        guard host.hasPrefix("www."), let bare = NetSite.listed(String(host.dropFirst(4))) else { return host }
        return bare
    }
}

/// Why a connection that was stopped can't be let through, for its row.
extension NetworkWords {
    static let onlySecure = "Only a secure connection to a site can be allowed."
    static let onlyNamed = "Only a site with a name can be allowed, not a number."
    static let searched = "The model’s server searches, not the chat, so it can’t be blocked for itself. With Block Internet on, the chat has no web search."
    static let nameless = "Only a site with a name can be blocked, not a number."
    static let nearby = "It is a device on your network. With Block Internet on, Local Network decides about it."
    static func many(_ name: String) -> String { "Many people’s sites are at \(NetName.cut(name)), so it can’t be blocked as one." }
    static let lanOff = "It is a device on your network, and Local Network is off. Its switch is above."
    static let cloud = "A cloud model runs there. Choose it for the chat with Block Internet off."
    static func under(_ above: String) -> String { "You blocked \(NetName.cut(above)), with everything under it." }
    static let ownProxy = "It would go through a proxy of your own, where nobody here sees which site it reaches."
    static let statistics = "The harness’s own statistics or updates. No chat needs them."
    static func gateway(_ harness: String) -> String {
        "Single sites can’t be allowed for \(harness): one program runs the tools of all its chats, and the app can’t tell them apart." + (NetworkBlock.unheld.keys.contains { Harness.named($0).name == harness } ? "" : " Block Internet works, for all of them.")
    }
}

extension NetworkHub {
    /// What the person could let through of a connection that Block Internet stopped. Nil when it isn't offered: the proxy
    /// can't tell enough of it (`ChatNetwork`), or the harness's statistics are meant. `unoffered` says why.
    func offer(_ flow: NetFlow) -> NetAllowance? {
        guard flow.outcome == .blocked, let allowance = flow.allowance, blocked.contains(flow.chat), refuses?(allowance.host) != true,
              NetSite.listed(allowance.site) != nil, list(flow.chat).above(allowance.site) == nil, !lets(flow.chat, allowance) else { return nil }
        return allowance
    }
    /// Why not, in a sentence. Nil when it is offered, and for one that nothing of this stopped.
    func unoffered(_ flow: NetFlow) -> String? {
        guard flow.outcome == .blocked, flow.service == nil else { return nil }
        // No site's rule stopped a device. Once its switch is on there is nothing left to say.
        if flow.stopped == .lan { return lan(flow.chat) == true ? nil : NetworkWords.lanOff }
        guard blocked.contains(flow.chat), offer(flow) == nil else { return nil }
        let host = flow.host ?? "", site = NetAllowance(host: host, commands: true)?.site
        if flow.allowance.map({ lets(flow.chat, $0) }) == true { return nil }
        if let why = allowsNone?(flow.chat) { return why }
        if let site, let above = list(flow.chat).above(site) { return NetworkWords.under(above) }
        if case .address = NetSite.host(host) { return NetworkWords.onlyNamed }
        guard site != nil, flow.port == 443 else { return NetworkWords.onlySecure }
        if refuses?(host) == true { return NetworkWords.cloud }
        if case .harness(let what) = flow.cause, what.map(NetCauses.aside.contains) == true { return NetworkWords.statistics }
        return flow.allowance == nil ? NetworkWords.ownProxy : nil
    }
    /// Why Block isn't offered for a connection that went out, in a sentence. Nil when it is, and where the page has said why already.
    func unblockable(_ flow: NetFlow) -> String? {
        if flow.seenBy == .server { return NetworkWords.searched }
        guard flow.outcome != .blocked, flow.service == nil, flow.online, !flow.modelElsewhere, !blocked.contains(flow.chat), ruleable(flow.chat), canBlock(flow) == nil else { return nil }
        if flow.near { return NetworkWords.nearby }
        guard let host = flow.host, case .name(let name) = NetSite.host(host) else { return NetworkWords.nameless }
        // One that is blocked by now has Unblock.
        if (rules[flow.chat] ?? NetRules()).covering(name) != nil { return nil }
        return NetSite.shared(name) == nil ? nil : NetworkWords.many(name)
    }
    /// Whether the person lets it through, by the site's own name or with "www." before it.
    func lets(_ chat: UUID, _ asked: NetAllowance) -> Bool { list(chat).passes[asked.site]?.covers(asked) == true }
    /// The person let a site through for a chat, on the question that names it. Not one with a blocked name above it.
    func allow(_ chat: UUID, _ asked: Set<NetAllowance>, shares: Bool = false, given: Bool = false) {
        for (site, passes) in Dictionary(grouping: asked, by: \.site) {
            guard let name = NetSite.listed(site), refuses?(name) != true, list(chat).above(name) == nil else { continue }
            arrange(chat, allowing: true) { $0.allow(name, SitePass(Set(passes), shares: shares), given: given) }
        }
    }
    /// The person took back what they said of a site: open connections to it end.
    func takeBack(_ chat: UUID, _ name: String) { arrange(chat, allowing: true) { $0.remove(name) } }
    /// The chat's programs start again as the person has it, although nothing was switched: what started in the sandbox for a site stays in
    /// it until then (`enclosed`). While a reply is written it waits for its end, as a switch does.
    func startAgain(_ chat: UUID) { restart?(chat, wanted(chat)) }
    /// A site is let through no longer, and stays in the list (`ChatSites.takeBack`).
    func shutAgain(_ chat: UUID, _ name: String) {
        // Its project had it blocked, which this chat can't have (`ruleable`).
        let blocks = ruleable(chat)
        arrange(chat, allowing: true) { list in
            if !blocks { list.passes[name]?.shut = false }
            list.takeBack(name)
        }
    }
    /// Another address for a site of the list (`SiteChange`). `pass`: what lets the new one through, which the person has said yes to. Where
    /// it can't be let through nothing changes, and the old one stays. In one step, so that nothing is open or shut in between.
    func change(_ chat: UUID, _ old: String, to name: String, pass: SitePass?, given: Bool = false) {
        arrange(chat, allowing: true) { list in
            guard let made = list.changed(old, to: name, pass: pass, given: given), pass == nil || refuses?(name) != true else { return }
            list = made
        }
    }
    /// The sites let through for a chat, by name.
    func allowedHosts(_ chat: UUID) -> [String] { list(chat).passes.keys.sorted() }
}

/// A row of Your Sites: what the person said of a site, and what it is.
struct SiteStand: Equatable, Identifiable, Sendable {
    enum Word: Equatable, Sendable { case allowed(Set<NetAllowance>), blocked, unsaid }
    var name: String
    var word: Word
    /// The project's word, and not only this chat's.
    var always = false
    var keeping = NetworkBook.Keeping.kept
    /// A name of this Mac that nothing keeps the chat from.
    var here = false
    /// A name of this Mac, blocked or not. A block holds for the name alone: its server is reached by number (`NetworkWords.limitsHere`).
    var own = false
    /// The provider would open other sites through it too, or nobody could tell.
    var shares = false
    var id: String { name }

    init(_ site: OwnSite, always: Bool, keeping: NetworkBook.Keeping) {
        (name, self.always, self.keeping) = (site.name, always, keeping)
        word = site.pass.map { .allowed($0.passes(site.name)) } ?? (site.on ? .unsaid : .blocked)
        own = LocalNames.here(site.name)
        // One that the person blocked is blocked, wherever it leads.
        (here, shares) = (word != .blocked && own, site.pass?.shares == true)
    }
}
