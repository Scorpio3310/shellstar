import Foundation

// MARK: Single sites and the local network

/// What a chat's own proxy lets through beside Block Internet: the sites the person blocked for the chat while the rest is
/// open, and whether it reaches the local network.
///
/// A chat with any such rule runs in Block Internet's sandbox (`NetSwitches.enclosed`), so that its proxy is the only way
/// out for every program it starts, also for those that ask no proxy. What stays possible: another site can show what is on
/// a blocked one, a server of the person's on this Mac can fetch it, and what an encrypted connection carries is not seen.
struct NetRules: Sendable, Equatable, Hashable {
    /// Names as `NetSite.name` has them. Each covers the names under it.
    var sites: Set<String> = []
    /// The person's own choice. Nil: reached while the internet is, and not with Block Internet.
    var lan: Bool? = nil

    var isEmpty: Bool { sites.isEmpty && lan == nil }
    /// The blocked site that a name is, or is under.
    func covering(_ name: String) -> String? {
        sites.contains(name) ? name : sites.first { name.hasSuffix("." + $0) }
    }
}

/// Why a chat's proxy stopped a connection.
enum NetStop: String, Sendable, Codable {
    /// Block Internet, or a harness that is kept to its folder with the internet closed.
    case internet
    /// A site the person blocked.
    case site
    /// The local network, which is off for the chat.
    case lan
    /// An address by its number, or a name in letters of its own, where names are what the rules go by.
    case unnamed
    /// What was sent named another site than the one asked for.
    case other
    /// macOS, which has not been told yet that the app may reach the local network, or was told that it may not.
    case macos
}

/// A site as the rules know it: by its name.
enum NetSite {
    /// Whether an address is a device's on the local network, as Local Network means it for commands and for the browser: a number
    /// of such a network, or a name that is asked for there alone, such as `nas.local`. A name on the internet is none, wherever it leads.
    static func device(_ host: Host) -> Bool {
        switch host {
        case .address(let number): NetAddress.near(number)
        case .name(let name): name.hasSuffix(".local") && name.split(separator: ".").count == 2
        case .odd: false
        }
    }
    /// A host as a program asks for it.
    enum Host: Equatable {
        case name(String)
        /// By its number, in the one way it is written.
        case address(String)
        /// A number written in another way, which a look-up would still take for one (`0x7f.1`), or other letters.
        case odd
    }
    static func host(_ text: String) -> Host {
        let bare = NetEngine.bare(text)
        if ChatNetwork.numeric(bare) { return .address(bare) }
        var name = bare
        while name.hasSuffix(".") { name.removeLast() }
        guard !name.isEmpty, name.count <= 253, name.utf8.allSatisfy({ (0x61 ... 0x7A).contains($0) || (0x30 ... 0x39).contains($0) || [0x2D, 0x2E, 0x5F].contains($0) }),
              // No domain begins with a digit, and what the look-up takes for a number ends in one that does.
              let last = name.split(separator: ".", omittingEmptySubsequences: false).last, let first = last.first, !first.isNumber,
              !name.contains("..") else { return .odd }
        return .name(name)
    }
    /// The name of a site that can be blocked: of the internet or of the person's network, with a dot in it. A name without
    /// one would cover all that ends in it.
    static func name(_ text: String) -> String? {
        guard case .name(let name) = host(text), name.contains("."), !name.hasPrefix("."), !ChatNetwork.loopback(name) else { return nil }
        return name
    }
}

extension NetAddress {
    /// An address on the network this Mac is in, by its number: private, or given out by the link itself. Not every one
    /// that isn't the internet's (`global`): a VPN's shared range reaches other places.
    static func near(_ address: String) -> Bool {
        let bare = NetEngine.bare(address).prefix { $0 != "%" }
        var four = in_addr(), six = in6_addr()
        if inet_pton(AF_INET, String(bare), &four) == 1 {
            let number = UInt32(bigEndian: four.s_addr)
            return [(UInt32(0x0A00_0000), 8), (0xAC10_0000, 12), (0xC0A8_0000, 16), (0xA9FE_0000, 16)].contains { number >> (32 - $1) == $0 >> (32 - $1) }
        }
        guard inet_pton(AF_INET6, String(bare), &six) == 1 else { return false }
        let bytes = withUnsafeBytes(of: &six) { Array($0) }
        return bytes[0] & 0xFE == 0xFC || bytes[0] == 0xFE && bytes[1] & 0xC0 == 0x80
    }
}

// MARK: What the first bytes say

/// What a program's first bytes in a tunnel say of the site they are for. A tunnel is asked for by one name, and on servers
/// that many sites share the bytes in it can open another: the TLS hello and a plain request both name the site.
enum NetHello: Equatable {
    /// Not enough yet to tell.
    case more
    /// TLS, with the name in its hello. Nil when it has none.
    case tls(String?)
    /// The same with a second hello in it that is encrypted (ECH). A provider that can open it goes by the name in there, which nobody
    /// here sees. Browsers send one that says nothing, too, and nobody but the server can tell the two apart.
    case hidden(String?)
    /// Plain HTTP, with the name it asks for.
    case http(String?)
    /// Something else, which names no site.
    case other
    /// It begins as one of them and can't be read, or names two.
    case broken

    static let most = 64 << 10

    static func read(_ bytes: [UInt8]) -> NetHello {
        guard let first = bytes.first(where: { $0 != 0x0D && $0 != 0x0A }) else { return bytes.count > 64 ? .other : .more }
        let hello = first == 0x16 && bytes[0] == 0x16 ? tls(bytes) : text(bytes)
        return hello == .more && bytes.count > most ? .broken : hello
    }

    /// The hello may come in several records, and in as many pieces as the sender likes.
    private static func tls(_ bytes: [UInt8]) -> NetHello {
        var message: [UInt8] = [], at = 0
        while true {
            guard bytes.count >= at + 5 else { return at + 1 < bytes.count && (bytes[at] != 0x16 || bytes[at + 1] != 3) ? .broken : .more }
            let length = Int(bytes[at + 3]) << 8 | Int(bytes[at + 4])
            guard bytes[at] == 0x16, bytes[at + 1] == 3, (1 ... 16_640).contains(length) else { return .broken }
            message += bytes[(at + 5) ..< min(bytes.count, at + 5 + length)]
            if message.count >= 4 {
                guard message[0] == 1 else { return .broken }
                let whole = 4 + (Int(message[1]) << 16 | Int(message[2]) << 8 | Int(message[3]))
                guard whole <= most else { return .broken }
                if message.count >= whole { return named(Array(message[4 ..< whole])) }
            }
            guard bytes.count >= at + 5 + length else { return .more }
            at += 5 + length
        }
    }
    private static func named(_ hello: [UInt8]) -> NetHello {
        var at = 0
        func number(_ size: Int) -> Int? {
            guard hello.count >= at + size else { return nil }
            defer { at += size }
            return hello[at ..< at + size].reduce(0) { $0 << 8 | Int($1) }
        }
        func skip(_ count: Int?) -> Bool {
            guard let count, hello.count >= at + count else { return false }
            at += count
            return true
        }
        // Its version and random bytes, the session, the ciphers and the compression.
        guard skip(34), skip(number(1)), skip(number(2)), skip(number(1)) else { return .broken }
        if at == hello.count { return .tls(nil) }
        guard let size = number(2), at + size == hello.count else { return .broken }
        var name: String?, hidden = false
        while at < hello.count {
            guard let kind = number(2), let length = number(2), hello.count >= at + length else { return .broken }
            let end = at + length
            if kind == 0 {
                guard name == nil, let list = number(2), at + list == end, number(1) == 0, let count = number(2), at + count == end, count > 0,
                      let said = site(hello[at ..< end]) else { return .broken }
                name = said
            }
            // Encrypted Client Hello, and the draft before it that hid the name alone.
            if kind == 0xFE0D || kind == 0xFFCE { hidden = true }
            at = end
        }
        return hidden ? .hidden(name) : .tls(name)
    }

    /// The first line says whether it is HTTP. A server passes over empty lines before it.
    private static func text(_ bytes: [UInt8]) -> NetHello {
        let rest = bytes.drop { $0 == 0x0D || $0 == 0x0A }
        guard let first = rest.first, first > 0x20, first < 0x7F else { return .other }
        guard let end = rest.firstIndex(of: 0x0A) else {
            return rest.allSatisfy { $0 >= 0x20 || $0 == 0x0D || $0 == 0x09 } ? .more : .other
        }
        let line = String(decoding: rest[..<end], as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        let words = line.split(whereSeparator: { $0 == " " || $0 == "\t" })
        guard words.count >= 2, let version = words.last, version.uppercased().hasPrefix("HTTP/") else { return .other }
        // HTTP/2 without TLS, whose names are not in plain text.
        guard version.hasPrefix("HTTP/1."), words.count == 3 else { return .broken }
        var names: Set<String?> = [], line_ = rest.index(after: end), done = false
        while let stop = bytes[line_...].firstIndex(of: 0x0A) {
            let field = bytes[line_ ..< stop].last == 0x0D ? bytes[line_ ..< (stop - 1)] : bytes[line_ ..< stop]
            line_ = stop + 1
            if field.isEmpty { done = true; break }
            // A field that goes on in the next line, or has a space before its colon, is read in different ways.
            guard let colon = field.firstIndex(of: 0x3A), colon > field.startIndex, let start = field.first, start != 0x20, start != 0x09, field[colon - 1] != 0x20, field[colon - 1] != 0x09 else { return .broken }
            if String(decoding: field[..<colon], as: UTF8.self).lowercased() == "host" { names.insert(authority(String(decoding: field[(colon + 1)...], as: UTF8.self))) }
        }
        guard done else { return .more }
        // The address in the first line counts for more than the field, where it has the site too.
        if let scheme = words[1].range(of: "://") {
            names.insert(authority(String(words[1][scheme.upperBound...].prefix { !"/?#".contains($0) })))
        }
        guard names.count <= 1, let said = names.first else { return names.isEmpty ? .http(nil) : .broken }
        return said.map { .http($0) } ?? .broken
    }
    private static func authority(_ text: String) -> String? {
        let text = text.trimmingCharacters(in: .whitespaces)
        guard !text.contains("@") else { return nil }
        let host = text.hasPrefix("[") ? String(text.prefix { $0 != "]" }) : String(text.prefix { $0 != ":" })
        return site(ArraySlice(host.utf8))
    }
    private static func site(_ bytes: ArraySlice<UInt8>) -> String? {
        switch NetSite.host(String(decoding: bytes, as: UTF8.self)) {
        case .name(let name), .address(let name): name
        case .odd: nil
        }
    }
}

// MARK: The switches

extension NetSwitches {
    /// The chat's programs run in the sandbox: they reach this Mac, and beyond it only what the chat's proxy lets through.
    var enclosed: Bool { blocked || !rules.sites.isEmpty || rules.lan == false }
    /// The same with Block Internet or Quiet switched. What opened the local network goes with Block Internet, as an allowed
    /// site does; what closed it stays.
    func turned(blocked: Bool, quiet: Bool) -> NetSwitches {
        var made = self
        made.blocked = blocked
        made.quiet = quiet
        if blocked != self.blocked, made.rules.lan == true { made.rules.lan = nil }
        return made
    }
    /// Both of them: whatever either closes is closed.
    func closed(with other: NetSwitches) -> NetSwitches {
        NetSwitches(blocked: blocked || other.blocked, quiet: quiet || other.quiet,
                    rules: NetRules(sites: rules.sites.union(other.rules.sites), lan: rules.lan == false || other.rules.lan == false ? false : nil))
    }
}

extension NetworkHub {
    /// The site that Block This Site is offered for on a connection. Nil when it isn't: the site has no name or is this
    /// Mac's own, it is blocked already, or the chat can't have rules of its own (`unruled`).
    func canBlock(_ flow: NetFlow) -> String? {
        guard flow.service == nil, !blocked.contains(flow.chat), ruleable(flow.chat), let host = flow.host, let name = NetSite.listed(host),
              (rules[flow.chat] ?? NetRules()).covering(name) == nil else { return nil }
        // As typed into the list: of www.example.com it is example.com that is meant. Another name in front is a site of its own.
        return name.hasPrefix("www.") ? NetSite.listed(String(name.dropFirst(4))) ?? name : name
    }
    /// Whether the chat can have rules: its proxy sees its connections, and is the only way out for all its programs once
    /// they start in the sandbox.
    func ruleable(_ chat: UUID) -> Bool { !unwatched.contains(chat) && unruled?(chat) != true }

    /// The sites blocked for each chat while the rest is open.
    var sites: [UUID: Set<String>] { rules.compactMapValues { $0.sites.isEmpty ? nil : $0.sites } }
    /// The person blocked a site for a chat. It counts for the programs that use the proxy at once, and for all of them once
    /// they have started again (`holds`).
    func block(_ chat: UUID, site: String) {
        guard let name = NetSite.listed(site) else { return }
        arrange(chat) { $0.set(name, on: false) }
    }
    func unblock(_ chat: UUID, site: String) {
        arrange(chat) { $0.set(site, on: true) }
    }
    /// Whether the chat reaches the local network, as the person switched it or as Block Internet has it. Nil when it can't
    /// be switched for the chat.
    func lan(_ chat: UUID) -> Bool? {
        guard ruleable(chat) else { return nil }
        return rules[chat]?.lan ?? !blocked.contains(chat)
    }
    func setLAN(_ chat: UUID, _ on: Bool) {
        guard ruleable(chat) else { return }
        // As it is by itself, nothing is said of it.
        rule(chat) { $0.lan = on == !blocked.contains(chat) ? nil : on }
    }
    /// Whether the chat's rules hold for every program of it: those that run were started in the sandbox.
    func holds(_ chat: UUID) -> Bool { !switches(of: chat).enclosed || enclosed.contains(chat) }

    func rule(_ chat: UUID, _ change: (inout NetRules) -> Void) {
        var made = rules[chat] ?? NetRules()
        let before = made
        change(&made)
        guard made != before else { return }
        rules[chat] = made.isEmpty ? nil : made
        choose(chat, switches(of: chat))
        // What waits for the reply's end, and what the chat goes back to without it, have them too.
        if waiting[chat] != nil {
            waiting[chat]?.switches.rules = made
            waiting[chat]?.before.ruled(made)
        }
        ruled?(chat)
    }
}

extension OwnSwitches {
    /// What the chat keeps of its rules. The local network open beside Block Internet is in the files too, but counts from there
    /// for nothing: only the person's own word does, which is in the Keychain (`PickerState.held`).
    mutating func ruled(_ rules: NetRules) {
        sites = rules.sites.isEmpty ? nil : rules.sites.sorted()
        lan = rules.lan
    }
    /// What of it the Keychain is to have: what is closed, and the local network where the person opened it.
    var vouched: ProjectNetwork {
        ProjectNetwork(blocked: blocked == true ? true : nil, lan: blocked == true && lan == true ? true : nil, sites: sites.map { $0.map { OwnSite(name: $0) } })
    }
    /// The rest of its list, which holds nothing: what is on, and what the project gave.
    var listed: ChatSites? {
        let made = ChatSites(on: Set((on ?? []).compactMap(NetSite.listed)), given: Set(given ?? []))
        return made.on.isEmpty && made.given.isEmpty ? nil : made
    }
    /// As a record says them, whoever wrote it.
    var rules: NetRules { NetRules(sites: Set((sites ?? []).compactMap(NetSite.name)), lan: lan == false ? false : nil) }
}
