import Darwin
import Foundation
import Synchronization

/// The names that this Mac itself answers for: a line of `/etc/hosts`, or a domain that a file in `/etc/resolver` sends to a
/// name server on this Mac, as Laravel Valet and Herd do with `.test`. Only an administrator writes these files, and no
/// network does.
///
/// A name that only a look-up would show to lead here, such as one under `localtest.me`, is none of them, and nobody asks. The
/// question itself goes to the servers of whoever has the name: with Block Internet on, a program could write into the
/// names it asks for what it has read.
enum LocalNames {
    /// The files' texts: `/etc/hosts`, and those in `/etc/resolver` by their names.
    struct Files: Equatable, Sendable {
        var hosts = ""
        var resolvers: [String: String] = [:]
    }
    /// A domain with the name servers on this Mac that answer for it.
    struct Domain: Equatable, Sendable {
        var name: String
        var servers: [String]
        var port: Int
    }
    /// What the files say.
    struct Book: Equatable, Sendable {
        /// Every address a name has in `/etc/hosts`.
        var names: [String: [String]] = [:]
        /// The domains of `/etc/resolver`, with no server for one that is sent elsewhere.
        var domains: [Domain] = []

        init(_ files: Files) {
            for words in Self.lines(files.hosts) where words.count > 1 {
                for name in words.dropFirst() { names[LocalNames.plain(name), default: []].append(words[0].lowercased()) }
            }
            for (file, text) in files.resolvers.sorted(by: { $0.key < $1.key }) {
                let words = Self.lines(text)
                func said(_ word: String) -> [String] { words.filter { $0.first == word }.compactMap { $0.dropFirst().first } }
                // The file may answer for another domain than its name says.
                let servers = said("nameserver"), here = !servers.isEmpty && servers.allSatisfy(LocalNames.loopback)
                domains.append(Domain(name: LocalNames.plain(said("domain").last ?? file), servers: here ? servers : [], port: said("port").last.flatMap { Int($0) } ?? 53))
            }
        }
        private static func lines(_ text: String) -> [[String]] {
            text.split(whereSeparator: \.isNewline).map { line in
                line.prefix { $0 != "#" && $0 != ";" }.split(whereSeparator: \.isWhitespace).map(String.init)
            }
        }
        /// The domain a name is under, or is itself, the longest of them, as macOS chooses it. A name of one word is under none.
        func domain(of name: String) -> Domain? {
            guard name.contains(".") else { return nil }
            return domains.filter { !$0.name.isEmpty && (name == $0.name || name.hasSuffix("." + $0.name)) }.max { $0.name.count < $1.name.count }
        }
    }

    /// Whether a name is this Mac's by what the files say. Asks nobody and never waits.
    static func here(_ name: String) -> Bool { here(name, in: book()) }
    static func here(_ name: String, in book: Book) -> Bool {
        let name = plain(name)
        if let there = book.names[name] { return mine(there) }
        return book.domain(of: name)?.servers.isEmpty == false
    }
    /// Whether these are a name's addresses, and every one of them is this Mac's.
    private static func mine(_ addresses: [String]) -> Bool { !addresses.isEmpty && addresses.allSatisfy(own) }
    /// Whether the files say where a name leads, wherever that is.
    static func known(_ name: String) -> Bool {
        let name = plain(name), book = book()
        return book.names[name] != nil || book.domain(of: name)?.servers.isEmpty == false
    }
    /// Where a name of these leads: by `/etc/hosts`, or as the name server on this Mac says it, which is asked not to ask any other.
    /// May wait for that. Nil for a name that this Mac does not answer for, none for one that it does not know.
    static func addresses(_ name: String) -> [String]? {
        let name = plain(name), book = book()
        if let own = book.names[name] { return own }
        guard let domain = book.domain(of: name), !domain.servers.isEmpty else { return nil }
        #if TESTING
        if let answers = stand.withLock({ $0?.answers }) { return answers(name) }
        #endif
        for server in domain.servers { if let found = NameServer.ask(name, at: server, port: domain.port) { return found } }
        return []
    }
    /// The same names as WebKit's rules have hosts. `whole` is false where `/etc/hosts` has more than rules are good for, as a list
    /// against advertisements does. The domains that a name server on this Mac has are always there, and of the others
    /// the ones that are for this alone come first, under `.test` and `.localhost`.
    static var patterns: (names: [String], whole: Bool) { patterns(in: proved()) }
    static func patterns(in book: Book, most: Int = 500) -> (names: [String], whole: Bool) {
        func written(_ name: String) -> String { name.replacingOccurrences(of: ".", with: #"\\."#) }
        func own(_ name: String) -> Int { name.hasSuffix(".test") || name.hasSuffix(".localhost") ? 0 : 1 }
        let domains = book.domains.filter { !$0.servers.isEmpty }
        let made = domains.map { #"[a-z0-9._-]+\\."# + written($0.name) }.sorted() + domains.filter { $0.name.contains(".") }.map { written($0.name) }.sorted()
        // One under a domain that is there already needs no pattern of its own.
        let names = book.names.filter { name, there in
            mine(there) && book.domain(of: name)?.servers.isEmpty != false && name.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || ".-_".contains($0)) }
        }.map(\.key).sorted { (own($0), $0) < (own($1), $1) }
        return (made + names.prefix(most).map(written), names.count <= most)
    }

    // MARK: Where a name leads, for the browser

    /// WebKit looks a name up by itself and can't be held to an address, as a chat's proxy can. And a name server on this Mac may only
    /// hand the question on, as one for a company's names does: what it is asked for then leads wherever another one says. So for the
    /// browser a name counts as this Mac's by where it leads, which is asked anew each time it is opened.
    private struct Told {
        /// The domains whose every name leads here: one that nobody has does too.
        var domains: Set<String> = []
        /// Where single names led, the last asked at the end. No address: the server does not know the name, or did not answer.
        var names: [(name: String, addresses: [String])] = []
    }
    private static let told = Mutex(Told())
    private static let mostTold = 200

    /// Whether a name server on this Mac has to say where a name leads. Without a name: whether there is one for any.
    static func asks(_ name: String? = nil) -> Bool { !asked(name, book()).isEmpty }
    private static func asked(_ name: String?, _ book: Book) -> [String] {
        guard let name = name.map(plain) else { return book.domains.filter { !$0.servers.isEmpty }.map(\.name) }
        return book.names[name] == nil ? [book.domain(of: name)].compactMap { $0 }.filter { !$0.servers.isEmpty }.map(\.name) : []
    }
    /// Asks where a name leads, and whether every name of its domain leads here. Without a name: of each domain.
    static func look(_ name: String? = nil) async {
        let domains = asked(name, book())
        guard !domains.isEmpty else { return }
        await withCheckedContinuation { done in
            DispatchQueue.global(qos: .userInitiated).async {
                learn(name.map(plain), domains)
                done.resume()
            }
        }
    }
    /// The same of an address, where there is something to ask.
    @MainActor static func look(at url: URL) async {
        if let host = url.host(percentEncoded: false), asks(host) { await look(host) }
    }
    /// May wait for the server.
    private static func learn(_ name: String?, _ domains: [String]) {
        let there = name.map { addresses($0) ?? [] }
        if let name, let there {
            told.withLock {
                $0.names.removeAll { $0.name == name }
                $0.names.append((name, there))
                if $0.names.count > mostTold { $0.names.removeFirst() }
            }
        }
        // A server that has just not answered is not asked twice more.
        for domain in domains {
            let nobody = "shellstar-" + UUID().uuidString.prefix(8).lowercased() + "." + domain
            let whole = there?.isEmpty != true && mine(addresses(nobody) ?? []) && (!domain.contains(".") || mine(addresses(domain) ?? []))
            told.withLock { if whole { $0.domains.insert(domain) } else { $0.domains.remove(domain) } }
        }
    }
    /// Whether a name leads to this Mac, by the files and by what its name server said last. One that was not asked for yet does where
    /// all of its domain does. Never waits.
    static func leads(_ name: String) -> Bool {
        let name = plain(name), book = book()
        if let there = book.names[name] { return mine(there) }
        guard let domain = book.domain(of: name), !domain.servers.isEmpty else { return false }
        return told.withLock { told in told.names.last { $0.name == name }.map { mine($0.addresses) } ?? told.domains.contains(domain.name) }
    }
    /// What the files say, as far as `leads` does: for WebKit's rules.
    static func proved() -> Book {
        let book = book()
        guard asks() else { return book }
        let told = told.withLock { $0 }
        var held = book
        for index in held.domains.indices where !told.domains.contains(held.domains[index].name) { held.domains[index].servers = [] }
        for (name, there) in told.names where book.names[name] == nil && book.domain(of: name)?.servers.isEmpty == false { held.names[name] = there }
        return held
    }

    // MARK: The files

    #if TESTING
    /// In place of the Mac's own: its files, and what its name server says. The checks never ask the real one.
    static let stand = Mutex<(files: Files, answers: @Sendable (String) -> [String])?>(nil)
    static func standIn(hosts: String = "", resolvers: [String: String] = [:], answers: @escaping @Sendable (String) -> [String] = { _ in ["127.0.0.1"] }) {
        stand.withLock { $0 = (Files(hosts: hosts, resolvers: resolvers), answers) }
        // As the app asks once it is there.
        told.withLock { $0 = Told() }
        learn(nil, asked(nil, book()))
    }
    #endif
    private static let kept = Mutex<(stamp: [String], book: Book, looked: ContinuousClock.Instant)?>(nil)
    /// Read again once a file has changed, which is looked at once a second at most: a page of the window asks for each of its rows.
    static func book() -> Book {
        #if TESTING
        return Book(stand.withLock { $0?.files } ?? Files(hosts: "127.0.0.1 localhost\n::1 localhost"))
        #else
        let clock = ContinuousClock.now
        if let kept = kept.withLock({ $0 }), clock - kept.looked < .seconds(1) { return kept.book }
        let folder = "/etc/resolver", files = ((try? FileManager.default.contentsOfDirectory(atPath: folder)) ?? []).filter { !$0.hasPrefix(".") }.sorted()
        func stamp(_ path: String) -> String {
            var info = stat()
            return stat(path, &info) == 0 ? "\(path) \(info.st_ino) \(info.st_size) \(info.st_mtimespec.tv_sec).\(info.st_mtimespec.tv_nsec)" : path
        }
        let now = (["/etc/hosts"] + files.map { folder + "/" + $0 }).map(stamp)
        if let book = kept.withLock({ kept -> Book? in
            guard kept?.stamp == now else { return nil }
            kept?.looked = clock
            return kept?.book
        }) { return book }
        func read(_ path: String) -> String { (try? String(contentsOfFile: path, encoding: .utf8)) ?? "" }
        let made = Book(Files(hosts: read("/etc/hosts"), resolvers: Dictionary(files.map { ($0, read(folder + "/" + $0)) }) { first, _ in first }))
        kept.withLock { $0 = (now, made, clock) }
        return made
        #endif
    }
    /// Whether an address is this Mac: loopback, or one that it has itself. Not `0.0.0.0`, by which lists against advertisements say
    /// that a name is to lead nowhere.
    static func own(_ address: String) -> Bool { !["0.0.0.0", "::"].contains(address) && ChatNetwork.numeric(address) && ChatNetwork.here(address) }
    private static func plain(_ name: String) -> String {
        let name = name.lowercased()
        return name.hasSuffix(".") ? String(name.dropLast()) : name
    }
    fileprivate static func loopback(_ address: String) -> Bool {
        var four = in_addr()
        return address == "::1" || inet_pton(AF_INET, address, &four) == 1 && UInt32(bigEndian: four.s_addr) >> 24 == 127
    }
}

/// One question to a name server on this Mac, with the wish that it asks no other. One that knows the name by its own settings
/// answers; `dnsmasq` refuses any other then, and nothing of it leaves the Mac.
enum NameServer {
    /// The addresses of a name, IPv4 first. Nil when the server does not answer.
    static func ask(_ name: String, at server: String, port: Int) -> [String]? {
        let four = ask(name, type: 1, at: server, port: port), six = ask(name, type: 28, at: server, port: port)
        return four == nil && six == nil ? nil : (four ?? []) + (six ?? [])
    }
    private static func ask(_ name: String, type: UInt16, at server: String, port: Int) -> [String]? {
        let id = UInt16.random(in: 1 ... .max)
        guard LocalNames.loopback(server), (1 ... 65_535).contains(port), let question = question(name, type: type, id: id) else { return nil }
        let six = server.contains(":"), fd = socket(six ? AF_INET6 : AF_INET, SOCK_DGRAM, 0)
        guard fd >= 0 else { return nil }
        defer { close(fd) }
        _ = fcntl(fd, F_SETFD, FD_CLOEXEC)
        // Connected, so that only this server's answers are read.
        let reached: Int32
        if six {
            var place = sockaddr_in6()
            (place.sin6_len, place.sin6_family, place.sin6_port) = (UInt8(MemoryLayout<sockaddr_in6>.size), sa_family_t(AF_INET6), in_port_t(port).bigEndian)
            inet_pton(AF_INET6, server, &place.sin6_addr)
            reached = withUnsafePointer(to: &place) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { connect(fd, $0, socklen_t(MemoryLayout<sockaddr_in6>.size)) } }
        } else {
            var place = sockaddr_in()
            (place.sin_len, place.sin_family, place.sin_port) = (UInt8(MemoryLayout<sockaddr_in>.size), sa_family_t(AF_INET), in_port_t(port).bigEndian)
            inet_pton(AF_INET, server, &place.sin_addr)
            reached = withUnsafePointer(to: &place) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { connect(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size)) } }
        }
        guard reached == 0, question.withUnsafeBufferPointer({ send(fd, $0.baseAddress, $0.count, 0) }) == question.count else { return nil }
        let end = ContinuousClock.now + .seconds(2)
        while ContinuousClock.now < end, Wire.wait(fd, Int16(POLLIN), (end - ContinuousClock.now) / .seconds(1)) {
            var buffer = [UInt8](repeating: 0, count: 4096)
            let count = recv(fd, &buffer, buffer.count, 0)
            guard count > 0 else { return nil }
            if let found = read(Array(buffer[..<count]), id: id, type: type) { return found }
        }
        return nil
    }
    /// Without the bit that asks the server to ask on (RD).
    static func question(_ name: String, type: UInt16, id: UInt16) -> [UInt8]? {
        var bytes: [UInt8] = [UInt8(id >> 8), UInt8(id & 0xFF), 0, 0, 0, 1, 0, 0, 0, 0, 0, 0]
        guard name.utf8.count <= 253 else { return nil }
        for label in name.split(separator: ".", omittingEmptySubsequences: false) {
            guard !label.isEmpty, label.utf8.count <= 63 else { return nil }
            bytes += [UInt8(label.utf8.count)] + Array(label.utf8)
        }
        return bytes + [0, UInt8(type >> 8), UInt8(type & 0xFF), 0, 1]
    }
    /// The addresses in an answer to that question. None for a name that the server does not know or refuses; nil for bytes that are
    /// no answer to it.
    static func read(_ bytes: [UInt8], id: UInt16, type: UInt16) -> [String]? {
        func word(_ at: Int) -> Int? { at + 1 < bytes.count ? Int(bytes[at]) << 8 | Int(bytes[at + 1]) : nil }
        guard bytes.count >= 12, word(0) == Int(id), bytes[2] & 0x80 != 0, let asked = word(4), let answers = word(6) else { return nil }
        guard bytes[3] & 0x0F == 0 else { return [] }
        var at = 12
        /// Past a name, which is not read: a pointer ends it.
        func skip() -> Bool {
            while at < bytes.count {
                let length = Int(bytes[at])
                if length == 0 { at += 1; return true }
                if length >= 0xC0 { at += 2; return at <= bytes.count }
                guard length < 64 else { return false }
                at += 1 + length
            }
            return false
        }
        for _ in 0 ..< asked { guard skip() else { return nil }; at += 4 }
        var found: [String] = []
        for _ in 0 ..< answers {
            guard skip(), let kind = word(at), let length = word(at + 8), at + 10 + length <= bytes.count else { return nil }
            let data = Array(bytes[(at + 10) ..< (at + 10 + length)])
            if kind == Int(type), length == (type == 1 ? 4 : 16) {
                var text = [CChar](repeating: 0, count: Int(INET6_ADDRSTRLEN))
                if data.withUnsafeBytes({ inet_ntop(type == 1 ? AF_INET : AF_INET6, $0.baseAddress, &text, socklen_t(text.count)) }) != nil {
                    found.append(String(decoding: text.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }, as: UTF8.self))
                }
            }
            at += 10 + length
        }
        return found
    }
}
