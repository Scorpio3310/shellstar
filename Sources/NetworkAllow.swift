import Foundation

// MARK: Allow for This Chat

/// One site that the person lets a chat with Block Internet reach, although the rest stays blocked: by its exact name, for
/// this chat alone, until it is closed. It is kept in memory only and never becomes a rule.
///
/// The chat's proxy alone decides it, for each connection (`ChatNetwork`): the sandbox's profile stays as it is, so what
/// does not go through the proxy stays blocked. Only a connection to port 443 through a tunnel is let through, and only
/// to an address on the internet (`NetAddress.global`), which is looked up once, here, and is the one connected to.
///
/// What it can't keep out: whatever the chat's programs can read they can send to that site. And on a server that many
/// sites share, the name asked for does not prove which of them answers. The question to the person says the first.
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

extension NetworkHub {
    /// Whether Allow for This Chat is offered at all. Not yet: a tunnel to one site could still open another on the same
    /// servers, as the name inside it is not looked at. The checks switch it on for themselves.
    static var lets = false
    /// What the person could let through of a connection that Block Internet stopped. Nil when it isn't offered: the proxy
    /// can't tell enough of it (`ChatNetwork`), or it was the harness's own doing, such as its telemetry, or nobody knows whose.
    func offer(_ flow: NetFlow) -> NetAllowance? {
        guard Self.lets, flow.outcome == .blocked, let allowance = flow.allowance, blocked.contains(flow.chat), refuses?(allowance.host) != true else { return nil }
        return allowance.commands || [.tool, .mcp].contains(flow.cause.kind) ? allowance : nil
    }
    /// The person let a site through for a chat, on the question that names it.
    func allow(_ chat: UUID, _ allowance: NetAllowance) {
        guard blocked.contains(chat), refuses?(allowance.host) != true else { return }
        allowed[chat, default: []].insert(allowance)
    }
    /// The person took it back: open connections to the site end.
    func disallow(_ chat: UUID, _ allowance: NetAllowance) {
        guard var kept = allowed[chat], kept.remove(allowance) != nil else { return }
        allowed[chat] = kept.isEmpty ? nil : kept
    }
    /// The sites let through for a chat, by name.
    func allowedHosts(_ chat: UUID) -> [String] { Set((allowed[chat] ?? []).map(\.host)).sorted() }
}
