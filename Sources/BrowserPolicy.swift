import SwiftUI

/// A site the agent asked to open that is not allowed yet.
struct BrowserApproval: Identifiable, Sendable, Equatable {
    enum Answer: Sendable { case once, always, deny }
    let id = UUID()
    let url: URL
    /// `example.com` or `example.com:8080`.
    let site: String
    /// The tab that asks, such as `t2`.
    var tab = ""
}

extension BrowserApproval {
    /// The question for a URL the policy asks about. Nil when the URL has no site a person could allow.
    init?(asking url: URL) {
        guard let site = BrowserPolicy.site(url) else { return nil }
        self.init(url: url, site: site)
    }
}

enum BrowserVerdict: Sendable, Equatable { case allow, ask, deny }

/// What the agents may do in the browser. Saved in the configuration folder as `browser.json`.
///
/// WebKit reads every address by the WHATWG URL standard, and asks the policy with the URL it is about to open.
/// The policy reads addresses the same way, so that the host it judges is the host the page comes from, and
/// it refuses what it cannot read for certain rather than guess.
struct BrowserPolicy: Sendable, Equatable {
    static let file = "browser.json"
    /// Settings › Browser for Agents › Let Agents Use a Browser. Off: no chat is told of the browser, and the socket answers `off`.
    var enabled = true
    /// `eval` runs only when this is on.
    var scripts = false
    /// New chats start with the browser's tools allowed in their harness, so that it does not ask before each call.
    /// Sites beyond this Mac still ask in the pane. Off unless the file says on: it lets the agent act without a
    /// word from the person.
    var unasked = false
    /// A page on this Mac that a chat's program opens, prints or links to, such as a dev server, opens beside the chat.
    var devServers = true
    /// A click or key of the person's in a page the agent has pauses the agent and asks whether to take over, instead of
    /// taking the browser over at once. The press does not reach the page either way until they answer.
    var askBeforeTakeOver = true
    /// Sites allowed per project folder, beyond the ones that are always allowed.
    var sites: [String: Set<String>] = [:]

    /// The project's own machine: loopback, `localhost`, `*.localhost`, `*.test`, and `file:` inside the project.
    static func local(_ url: URL, project: String) -> Bool {
        switch Address(url) {
        case .blank: true
        case .web(let host, _): host.loopback
        case .file(let path): inside(path, project: project)
        case .refused: false
        }
    }

    func verdict(for url: URL, project: String) -> BrowserVerdict {
        switch Address(url) {
        case .blank: return .allow
        // A file outside the project is no site a person could allow for good, and the agent can read files anyway.
        case .file(let path): return Self.inside(path, project: project) ? .allow : .deny
        case .web(let host, let port):
            if host.loopback { return .allow }
            return sites[Self.key(project)]?.contains(Self.site(host, port)) == true ? .allow : .ask
        case .refused: return .deny
        }
    }

    /// Always Allow: the URL's site opens without asking in this project from now on. Pages that are allowed
    /// anyway, and URLs without a site, change nothing.
    mutating func allow(_ url: URL, project: String) {
        guard case .web(let host, let port) = Address(url), !host.loopback else { return }
        sites[Self.key(project), default: []].insert(Self.site(host, port))
    }

    /// The site of an http or https URL: its host, lowercased and in the form the browser uses, and its port
    /// when that is not the scheme's own. Nil for other schemes and for addresses the browser would not open.
    static func site(_ url: URL) -> String? {
        guard case .web(let host, let port) = Address(url) else { return nil }
        return site(host, port)
    }

    /// The sites allowed in any project, each once, in order.
    var allowedSites: [String] { Set(sites.values.joined()).sorted() }

    /// The folder as the policy files it, so that `/a/b/` and `/a/./b` are one project. Only the text counts,
    /// never the disk, so the same folder always gets the same key.
    static func key(_ project: String) -> String {
        guard project.hasPrefix("/") else { return project }
        var parts: [Substring] = []
        for part in project.split(separator: "/") where part != "." {
            if part == ".." { if !parts.isEmpty { parts.removeLast() } } else { parts.append(part) }
        }
        return "/" + parts.joined(separator: "/")
    }

    // MARK: Addresses

    /// What a URL opens, as far as the policy is concerned.
    enum Address: Equatable {
        case blank
        /// http or https. The port is nil when it is the scheme's own.
        case web(Host, port: Int?)
        /// The file's absolute path, unescaped, without `.` and `..` segments.
        case file(String)
        /// Another scheme, or an address the browser would not open or the policy cannot read for certain.
        case refused

        init(_ url: URL) {
            let string = url.absoluteString
            // Foundation hands over URLs escaped to plain ASCII. Anything else here is something the two parsers
            // could read differently: spaces and tabs, which the browser drops, or a backslash, which it takes for a slash.
            guard string.utf8.allSatisfy({ $0 > 0x20 && $0 < 0x7F && $0 != UInt8(ascii: "\\") }),
                  let colon = string.firstIndex(of: ":") else { self = .refused; return }
            let scheme = string[..<colon].lowercased(), rest = string[string.index(after: colon)...]
            switch scheme {
            case "about":
                self = rest.prefix { $0 != "?" && $0 != "#" } == "blank" ? .blank : .refused
            case "http", "https":
                self = Address.reading(web: rest, standard: scheme == "http" ? 80 : 443)
            case "file":
                self = Address.reading(file: url.absoluteURL)
            default:
                self = .refused
            }
        }

        /// The authority of an http or https URL, read as the WHATWG standard reads it.
        private static func reading(web rest: Substring, standard: Int) -> Address {
            // The standard skips any number of slashes after the scheme: `http:localhost` is `http://localhost/`.
            var authority = rest.drop { $0 == "/" }
            authority = authority.prefix { $0 != "/" && $0 != "?" && $0 != "#" }
            // A name and password end at the last "@". Whatever comes before it is not the host.
            if let at = authority.lastIndex(of: "@") { authority = authority[authority.index(after: at)...] }
            let name: Substring, port: Substring?
            if authority.hasPrefix("[") {
                guard let close = authority.firstIndex(of: "]") else { return .refused }
                name = authority[...close]
                let after = authority[authority.index(after: close)...]
                guard after.isEmpty || after.hasPrefix(":") else { return .refused }
                port = after.isEmpty ? nil : after.dropFirst()
            } else if let separator = authority.firstIndex(of: ":") {
                name = authority[..<separator]
                port = authority[authority.index(after: separator)...]
            } else {
                name = authority
                port = nil
            }
            guard let host = Host(name) else { return .refused }
            // An empty port is the scheme's own, and leading zeros are allowed.
            guard let digits = port, !digits.isEmpty else { return .web(host, port: nil) }
            let significant = digits.drop { $0 == "0" }
            guard digits.allSatisfy({ $0.isASCII && $0.isNumber }), significant.count <= 5,
                  let number = significant.isEmpty ? 0 : Int(significant), number <= 65535 else { return .refused }
            return .web(host, port: number == standard ? nil : number)
        }

        /// A file URL's path. The browser removes `.` and `..` segments from the URL before it opens the file, and
        /// takes `%2e` for a dot there, so the path is judged in that form.
        private static func reading(file url: URL) -> Address {
            // `file://localhost/` is the same as `file:///`. Any other host would be another machine.
            let host = url.host(percentEncoded: true)?.lowercased() ?? ""
            let path = url.path(percentEncoded: true)
            guard host.isEmpty || host == "localhost", path.hasPrefix("/") else { return .refused }
            var segments: [String] = []
            for part in path.dropFirst().split(separator: "/", omittingEmptySubsequences: false) {
                let dots = part.lowercased().replacingOccurrences(of: "%2e", with: ".")
                if dots == ".." {
                    // The standard never takes away a drive letter such as `C:` that starts the path.
                    if !segments.isEmpty && !(segments.count == 1 && drive(segments[0])) { segments.removeLast() }
                } else if dots != "." {
                    // A slash or a zero byte inside a name would make another path of it for the system than for the URL.
                    guard var name = String(part).removingPercentEncoding, !name.contains("/"), !name.contains("\0") else { return .refused }
                    // The standard writes a first `C|` as `C:`.
                    if segments.isEmpty && name.count == 2 && name.hasSuffix("|") && drive(String(name.prefix(1)) + ":") {
                        name = String(name.prefix(1)) + ":"
                    }
                    // Empty segments stay until the dots are done: `a//..` is `a`, as the browser has it.
                    segments.append(name)
                }
            }
            return .file("/" + segments.joined(separator: "/"))
        }

        /// A Windows drive letter as the standard knows it, which file URLs treat apart even on a Mac.
        private static func drive(_ segment: String) -> Bool {
            let scalars = Array(segment.unicodeScalars)
            return scalars.count == 2 && scalars[0].isASCII && scalars[0].properties.isAlphabetic && scalars[1] == ":"
        }
    }

    /// A host as the browser reads it: an IPv4 address, an IPv6 address, or a lowercased ASCII name.
    enum Host: Hashable {
        case ipv4(UInt32)
        case ipv6([UInt16])
        /// Without a trailing dot: `example.com.` is the same server as `example.com`.
        case name(String)

        init?(_ text: Substring) {
            if text.hasPrefix("[") {
                guard text.count > 2, text.hasSuffix("]"), let pieces = Host.ipv6(text.dropFirst().dropLast()) else { return nil }
                self = .ipv6(pieces)
                return
            }
            // The browser unescapes a host and maps it to lowercase ASCII. A name that is not ASCII then would
            // need the IDNA rules, which Foundation has already applied to every URL it made.
            guard !text.isEmpty, let plain = String(text).removingPercentEncoding, !plain.isEmpty,
                  plain.utf8.allSatisfy({ $0 > 0x20 && $0 < 0x7F }) else { return nil }
            let lower = plain.lowercased()
            // A host whose last label is a number is an IPv4 address in any of its forms (`127.1`, `0x7f000001`),
            // or no address at all. Never a name.
            if Host.endsInNumber(lower) {
                guard let address = Host.ipv4(lower) else { return nil }
                self = .ipv4(address)
                return
            }
            let name = lower.hasSuffix(".") ? String(lower.dropLast()) : lower
            let labels = name.split(separator: ".", omittingEmptySubsequences: false)
            guard name.utf8.count <= 253, labels.allSatisfy({ label in
                !label.isEmpty && label.utf8.count <= 63 && label.utf8.allSatisfy {
                    (UInt8(ascii: "a") ... UInt8(ascii: "z")).contains($0) || (UInt8(ascii: "0") ... UInt8(ascii: "9")).contains($0)
                        || $0 == UInt8(ascii: "-") || $0 == UInt8(ascii: "_")
                }
            }) else { return nil }
            self = .name(name)
        }

        /// This Mac: 127.0.0.0/8, ::1 and the IPv4 loopback written as IPv6, `localhost` and the names under it,
        /// and the `.test` names, which are reserved for testing and never public.
        var loopback: Bool {
            switch self {
            case .ipv4(let address): return address >> 24 == 127
            case .ipv6(let pieces):
                return pieces == [0, 0, 0, 0, 0, 0, 0, 1] || pieces[0 ..< 5].allSatisfy { $0 == 0 } && pieces[5] == 0xFFFF && pieces[6] >> 8 == 127
            case .name(let name):
                return name == "localhost" || name.hasSuffix(".localhost") || name.hasSuffix(".test")
            }
        }

        /// The host as the browser writes it: dotted decimal, compressed IPv6 in brackets, or the name.
        var text: String {
            switch self {
            case .ipv4(let address):
                return [24, 16, 8, 0].map { String(address >> $0 & 0xFF) }.joined(separator: ".")
            case .ipv6(let pieces):
                // The first longest run of two or more zero pieces becomes "::".
                var run: (start: Int, length: Int)?, index = 0
                while index < 8 {
                    guard pieces[index] == 0 else { index += 1; continue }
                    var end = index
                    while end < 8 && pieces[end] == 0 { end += 1 }
                    if end - index > 1 && end - index > (run?.length ?? 0) { run = (index, end - index) }
                    index = end
                }
                var output = "", skipping = false
                for index in 0 ..< 8 {
                    if skipping && pieces[index] == 0 { continue }
                    skipping = false
                    if run?.start == index {
                        output += index == 0 ? "::" : ":"
                        skipping = true
                        continue
                    }
                    output += String(pieces[index], radix: 16) + (index == 7 ? "" : ":")
                }
                return "[" + output + "]"
            case .name(let name):
                return name
            }
        }

        /// The standard's test: the last label, after one trailing dot, is decimal digits or an IPv4 number.
        static func endsInNumber(_ host: String) -> Bool {
            var parts = host.split(separator: ".", omittingEmptySubsequences: false)
            if parts.last?.isEmpty == true {
                guard parts.count > 1 else { return false }
                parts.removeLast()
            }
            guard let last = parts.last, !last.isEmpty else { return false }
            return last.utf8.allSatisfy { (UInt8(ascii: "0") ... UInt8(ascii: "9")).contains($0) } || number(last) != nil
        }

        /// The standard's IPv4 parser: one to four parts in decimal, octal (leading 0) or hex (0x), the last one
        /// filling the bytes that are left.
        static func ipv4(_ host: String) -> UInt32? {
            var parts = host.split(separator: ".", omittingEmptySubsequences: false)
            if parts.last?.isEmpty == true && parts.count > 1 { parts.removeLast() }
            guard parts.count <= 4 else { return nil }
            var numbers: [UInt64] = []
            for part in parts {
                guard let value = number(part) else { return nil }
                numbers.append(value)
            }
            guard let last = numbers.last, numbers.dropLast().allSatisfy({ $0 <= 255 }),
                  last < 1 << (8 * UInt64(5 - numbers.count)) else { return nil }
            var address = last
            for (index, value) in numbers.dropLast().enumerated() { address += value << (8 * UInt64(3 - index)) }
            return UInt32(address)
        }

        /// One part of an IPv4 address. Values too large for any address come back as one that is too large.
        static func number(_ part: Substring) -> UInt64? {
            guard !part.isEmpty else { return nil }
            var digits = part, radix: UInt64 = 10
            if digits.count >= 2 && (digits.hasPrefix("0x") || digits.hasPrefix("0X")) {
                digits = digits.dropFirst(2)
                radix = 16
            } else if digits.count >= 2 && digits.hasPrefix("0") {
                digits = digits.dropFirst()
                radix = 8
            }
            var value: UInt64 = 0
            for character in digits {
                guard let digit = character.hexDigitValue, UInt64(digit) < radix else { return nil }
                value = min(value * radix + UInt64(digit), 1 << 40)
            }
            return value
        }

        /// The standard's IPv6 parser, step for step: up to eight hex pieces, one "::" and an IPv4 tail.
        static func ipv6(_ text: Substring) -> [UInt16]? {
            let input = Array(text.utf8), colon = UInt8(ascii: ":"), dot = UInt8(ascii: ".")
            func at(_ index: Int) -> UInt8? { index < input.count ? input[index] : nil }
            func decimal(_ byte: UInt8?) -> Int? {
                guard let byte, (UInt8(ascii: "0") ... UInt8(ascii: "9")).contains(byte) else { return nil }
                return Int(byte - UInt8(ascii: "0"))
            }
            var address = [UInt16](repeating: 0, count: 8), piece = 0, compress: Int?, pointer = 0
            if at(pointer) == colon {
                guard at(pointer + 1) == colon else { return nil }
                pointer += 2
                piece += 1
                compress = piece
            }
            while at(pointer) != nil {
                guard piece < 8 else { return nil }
                if at(pointer) == colon {
                    guard compress == nil else { return nil }
                    pointer += 1
                    piece += 1
                    compress = piece
                    continue
                }
                var value = 0, length = 0
                while length < 4, let byte = at(pointer), let digit = Character(UnicodeScalar(byte)).hexDigitValue {
                    value = value * 16 + digit
                    pointer += 1
                    length += 1
                }
                if at(pointer) == dot {
                    guard length > 0, piece <= 6 else { return nil }
                    pointer -= length
                    var seen = 0
                    while at(pointer) != nil {
                        if seen > 0 {
                            guard at(pointer) == dot, seen < 4 else { return nil }
                            pointer += 1
                        }
                        guard var part = decimal(at(pointer)) else { return nil }
                        pointer += 1
                        while let digit = decimal(at(pointer)) {
                            guard part != 0 else { return nil }
                            part = part * 10 + digit
                            guard part <= 255 else { return nil }
                            pointer += 1
                        }
                        address[piece] = address[piece] << 8 | UInt16(part)
                        seen += 1
                        if seen == 2 || seen == 4 { piece += 1 }
                    }
                    guard seen == 4 else { return nil }
                    break
                } else if at(pointer) == colon {
                    pointer += 1
                    guard at(pointer) != nil else { return nil }
                } else if at(pointer) != nil {
                    return nil
                }
                address[piece] = UInt16(value)
                piece += 1
            }
            if let compress {
                var swaps = piece - compress
                piece = 7
                while piece != 0 && swaps > 0 {
                    address.swapAt(piece, compress + swaps - 1)
                    piece -= 1
                    swaps -= 1
                }
            } else if piece != 8 {
                return nil
            }
            return address
        }
    }

    static func site(_ host: Host, _ port: Int?) -> String { host.text + (port.map { ":\($0)" } ?? "") }

    /// Whether a site key is one the policy itself would have written, for an http or an https URL.
    static func canonical(_ site: String) -> Bool {
        ["http://", "https://"].contains { scheme in URL(string: scheme + site).flatMap { Self.site($0) } == site }
    }

    // MARK: Files

    /// Whether a path is the project folder or inside it, once the system has followed every symlink of both.
    static func inside(_ path: String, project: String) -> Bool {
        guard project.hasPrefix("/"), let root = real(project).path, let target = resolved(path) else { return false }
        let base = root.split(separator: "/"), parts = target.split(separator: "/")
        return parts.count >= base.count && Array(parts.prefix(base.count)) == base
    }

    /// The real path of what exists of a path. A part that does not exist yet has no links to follow, so it is
    /// added as it is. A link that points nowhere could point anywhere tomorrow, and refuses the path.
    private static func resolved(_ path: String) -> String? {
        var parts = path.split(separator: "/").map(String.init), missing: [String] = []
        while true {
            let head = "/" + parts.joined(separator: "/"), found = real(head)
            if let real = found.path {
                let below = missing.reversed().joined(separator: "/")
                return below.isEmpty ? real : (real == "/" ? "" : real) + "/" + below
            }
            guard found.error == ENOENT, !parts.isEmpty else { return nil }
            var info = stat()
            let present = lstat(head, &info) == 0 || errno != ENOENT
            guard !present else { return nil }
            missing.append(parts.removeLast())
        }
    }

    /// The system's real path, or why there is none.
    private static func real(_ path: String) -> (path: String?, error: Int32) {
        guard let resolved = realpath(path, nil) else { return (nil, errno) }
        defer { free(resolved) }
        return (String(cString: resolved), 0)
    }

    // MARK: Saving

    /// No policy file is larger. Anything larger is not one.
    static let largest = 1 << 20

    private struct Saved: Codable {
        var enabled: Bool?
        var scripts: Bool?
        var unasked: Bool?
        var devServers: Bool?
        var askBeforeTakeOver: Bool?
        var sites: [String: [String]]?
    }

    private enum Reading { case missing, read(BrowserPolicy), damaged }

    private static func reading(_ url: URL) -> Reading {
        var info = stat()
        guard stat(url.path, &info) == 0 else { return errno == ENOENT ? .missing : .damaged }
        guard info.st_mode & S_IFMT == S_IFREG, Int(info.st_size) <= largest, let data = try? Data(contentsOf: url) else { return .damaged }
        guard !data.isEmpty else { return .read(BrowserPolicy()) }
        guard let saved = try? JSONDecoder().decode(Saved.self, from: data) else { return .damaged }
        var policy = BrowserPolicy()
        policy.enabled = saved.enabled ?? policy.enabled
        policy.scripts = saved.scripts ?? policy.scripts
        policy.unasked = saved.unasked ?? policy.unasked
        policy.devServers = saved.devServers ?? policy.devServers
        policy.askBeforeTakeOver = saved.askBeforeTakeOver ?? policy.askBeforeTakeOver
        // An entry the app could not have written would never match, so it is dropped, not kept.
        for (project, sites) in saved.sites ?? [:] where project.hasPrefix("/") && printable(project) {
            let kept = Set(sites.filter(canonical))
            if !kept.isEmpty { policy.sites[key(project), default: []].formUnion(kept) }
        }
        return .read(policy)
    }

    /// The saved policy. A missing file is the defaults, and so is one that cannot be read, which stays as it
    /// is until the next save sets it aside.
    static func load(from store: Store) -> BrowserPolicy {
        if case .read(let policy) = reading(store.file(file)) { return policy }
        return BrowserPolicy()
    }

    /// Writes the policy whole, readable by this user only. Only the app writes this file, and only one copy of
    /// the app has the window for a configuration folder, so it needs no lock.
    func save(to store: Store) throws {
        try fm.createDirectory(at: store.dir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let target = store.file(Self.file)
        if case .damaged = Self.reading(target) {
            // Whatever is in there may be the only copy of what the person chose. Set it aside, as `Store` does.
            let stamp = Int(Date().timeIntervalSince1970), stem = String(Self.file.dropLast(5))
            var copy = store.file("\(stem).damaged-\(stamp).json"), n = 1
            while fm.fileExists(atPath: copy.path) { n += 1; copy = store.file("\(stem).damaged-\(stamp)-\(n).json") }
            try fm.moveItem(at: target, to: copy)
        }
        let saved = Saved(enabled: enabled, scripts: scripts, unasked: unasked, devServers: devServers, askBeforeTakeOver: askBeforeTakeOver,
                          sites: sites.filter { !$0.value.isEmpty }.mapValues { $0.sorted() })
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        try Self.write(encoder.encode(saved) + Data("\n".utf8), to: target)
    }

    /// A new file made with mode 0600 from the start, then renamed over the old one, so that no reader sees half
    /// of it and nobody else can read it even for a moment.
    static func write(_ data: Data, to target: URL) throws {
        let draft = target.deletingLastPathComponent()
            .appendingPathComponent(".\(target.lastPathComponent).\(getpid()).\(UUID().uuidString.prefix(8))")
        func failure() -> POSIXError { POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
        let fd = open(draft.path, O_WRONLY | O_CREAT | O_EXCL | O_CLOEXEC | O_NOFOLLOW, 0o600)
        guard fd >= 0 else { throw failure() }
        var done = false
        defer { if !done { unlink(draft.path) } }
        // The umask can only take bits away. This puts back exactly read and write for the owner.
        guard fchmod(fd, 0o600) == 0 else { let error = failure(); close(fd); throw error }
        let written = data.withUnsafeBytes { bytes -> Bool in
            var offset = 0
            while offset < bytes.count {
                let count = Darwin.write(fd, bytes.baseAddress! + offset, bytes.count - offset)
                if count < 0 && errno == EINTR { continue }
                guard count > 0 else { return false }
                offset += count
            }
            return true
        }
        guard written, fsync(fd) == 0 else { let error = failure(); close(fd); throw error }
        guard close(fd) == 0 else { throw failure() }
        guard rename(draft.path, target.path) == 0 else { throw failure() }
        done = true
    }

    // MARK: Page content

    /// Page content for the model, between markers that name its source. What the markers mean is said once, in the
    /// server's instructions, the tools' descriptions and the skill (`BrowserWire.untrusted`), not in every reply.
    static func untrusted(_ text: String, source: String) -> String {
        let body = neutralised(text)
        return "<untrusted-content source=\"\(attribute(source))\">\n"
            + body + (body.isEmpty || body.hasSuffix("\n") ? "" : "\n") + "</untrusted-content>"
    }

    /// The source as a quoted attribute: escaped, on one line, and not too long.
    static func attribute(_ source: String) -> String {
        let cut = source.prefix(301).count > 300 ? source.prefix(300) + "…" : source
        var escaped = ""
        for scalar in cut.unicodeScalars {
            switch scalar {
            case "&": escaped += "&amp;"
            case "\"": escaped += "&quot;"
            case "<": escaped += "&lt;"
            case ">": escaped += "&gt;"
            default:
                let category = scalar.properties.generalCategory
                let invisible = [.control, .format, .lineSeparator, .paragraphSeparator].contains(category)
                escaped.unicodeScalars.append(invisible ? " " : scalar)
            }
        }
        // What is left could still be a bracket that only looks like one.
        return neutralised(escaped)
    }

    /// The text with everything that reads as an opening or closing marker taken apart: its bracket becomes
    /// `&lt;`. Brackets, slashes and letters that look alike, mixed case, spaces and invisible characters
    /// between them, all count, so that a page cannot end the untrusted part early and speak as Shellstar.
    static func neutralised(_ text: String) -> String {
        let scalars = Array(text.unicodeScalars)
        let starts = scalars.indices.filter { Marker.opens(scalars[$0]) && Marker.follows(scalars, after: $0) }
        guard !starts.isEmpty else { return text }
        var output = String.UnicodeScalarView(), next = starts.makeIterator(), start = next.next(), after = false
        for (index, scalar) in scalars.enumerated() {
            if index == start {
                output.append(contentsOf: "&lt;".unicodeScalars)
                start = next.next()
                after = true
            } else if after && Marker.invisible(scalar) {
                // A mark that rode on the bracket would ride on the semicolon instead. It goes with the bracket.
                continue
            } else {
                output.append(scalar)
                after = false
            }
        }
        return String(output)
    }

    /// Whether the text still holds something that would read as a marker.
    static func marked(_ text: String) -> Bool {
        let scalars = Array(text.unicodeScalars)
        return scalars.indices.contains { Marker.opens(scalars[$0]) && Marker.follows(scalars, after: $0) }
    }

    /// Reads markers loosely, the way a model might.
    private enum Marker {
        static let first = Array("untrusted".unicodeScalars), second = Array("content".unicodeScalars)
        /// "<", its full-width and small forms, and brackets that only look like it. Every bracket of a page is
        /// looked up here, so this is a set rather than a normalisation of each character.
        static let brackets: Set<UnicodeScalar> = ["<", "\u{FF1C}", "\u{FE64}", "\u{2039}", "\u{3008}", "\u{2329}", "\u{27E8}",
                                                   "\u{276E}", "\u{02C2}", "\u{1438}"]
        static let slashes: Set<UnicodeScalar> = ["/", "\\", "\u{2044}", "\u{2215}", "\u{29F8}", "\u{2571}", "\u{FF0F}", "\u{FF3C}"]
        static let joiners: Set<UnicodeScalar> = ["-", "_", ".", ":", "\u{2010}", "\u{2011}", "\u{2012}", "\u{2013}", "\u{2014}",
                                                  "\u{2015}", "\u{2212}", "\u{FE58}", "\u{FE63}", "\u{FF0D}", "\u{FF3F}", "\u{30FC}"]
        /// Digits written for the letters of the marker.
        static let digits: [UnicodeScalar: UnicodeScalar] = ["0": "o", "3": "e", "5": "s", "7": "t"]

        /// The plain lowercase ASCII a character stands for, where it stands for one.
        static func fold(_ scalar: UnicodeScalar) -> UnicodeScalar {
            if scalar.isASCII { return UnicodeScalar(UInt8(ascii: scalar).lowercased) }
            let mapped = String(scalar).precomposedStringWithCompatibilityMapping.unicodeScalars
            guard mapped.count == 1, let only = mapped.first, only.isASCII else { return scalar }
            return UnicodeScalar(UInt8(ascii: only).lowercased)
        }
        /// Characters a reader does not see, or sees as part of the one before.
        static func invisible(_ scalar: UnicodeScalar) -> Bool {
            switch scalar.properties.generalCategory {
            case .format, .nonspacingMark, .spacingMark, .enclosingMark: true
            case .control: !scalar.properties.isWhitespace
            default: false
            }
        }
        static func opens(_ scalar: UnicodeScalar) -> Bool { brackets.contains(scalar) }

        /// After a bracket: an optional slash, then "untrusted", any joiners, "content", with spaces around the
        /// slash and invisible characters anywhere.
        static func follows(_ scalars: [UnicodeScalar], after start: Int) -> Bool {
            var index = start + 1
            func skip(_ also: (UnicodeScalar) -> Bool) {
                while index < scalars.count && (invisible(scalars[index]) || also(scalars[index])) { index += 1 }
            }
            func spell(_ word: [UnicodeScalar]) -> Bool {
                for letter in word {
                    skip { _ in false }
                    guard index < scalars.count else { return false }
                    let scalar = scalars[index], folded = fold(scalar)
                    // A letter from another script may stand in for a Latin one that looks the same.
                    guard folded == letter || digits[folded] == letter || !folded.isASCII && scalar.properties.isAlphabetic else { return false }
                    index += 1
                }
                return true
            }
            skip { $0.properties.isWhitespace }
            if index < scalars.count && (slashes.contains(scalars[index]) || fold(scalars[index]) == "/") {
                index += 1
                skip { $0.properties.isWhitespace }
            }
            guard spell(first) else { return false }
            skip { joiners.contains($0) || joiners.contains(fold($0)) || $0.properties.isWhitespace }
            return spell(second)
        }
    }
}

private extension UInt8 {
    var lowercased: UInt8 { (UInt8(ascii: "A") ... UInt8(ascii: "Z")).contains(self) ? self + 32 : self }
}

/// The question in the pane when the agent wants a site that is not allowed: Allow Once, Always Allow, Don't Allow.
struct BrowserApprovalBar: View {
    let state: PickerState
    let chat: OpenChat
    /// The checks' and the pictures' hub, in place of the window's.
    @Environment(\.browserHub) private var standIn
    var body: some View {
        let hub = standIn ?? state.browsers
        if let approval = hub.approvals[chat.id] {
            // With two tabs or more, the question says which one asks.
            let tab = hub.records(chat.id).count > 1 ? approval.tab : nil
            BrowserApprovalQuestion(approval: approval, harness: chat.harness.name, tab: tab) { hub.decide(chat.id, approval.tab, $0) }
        }
    }
}

/// The question itself, apart from the hub, so that it can be drawn and answered with any approval.
struct BrowserApprovalQuestion: View {
    let approval: BrowserApproval
    let harness: String
    /// The tab that asks, named while the chat has two tabs or more.
    var tab: String? = nil
    let answer: (BrowserApproval.Answer) -> Void

    struct Choice: Identifiable {
        let title: String
        let answer: BrowserApproval.Answer
        /// What the button says when the pointer rests on it.
        let help: String
        var id: String { title }
    }

    /// The buttons in their order.
    static func choices(harness: String, site: String) -> [Choice] {
        [Choice(title: "Don't Allow", answer: .deny, help: "\(harness) does not open \(site), and is told that you said no"),
         Choice(title: "Allow Once", answer: .once, help: "\(harness) opens \(site) this time, and asks again next time"),
         Choice(title: "Always Allow", answer: .always, help: "\(harness) opens \(site) now, and from now on in this project without asking")]
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Image(systemName: "globe").foregroundStyle(.tint).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text("\(tab.map { "In \($0), " } ?? "")\(harness) wants to open \(Text(approval.site).bold())")
                        .fixedSize(horizontal: false, vertical: true)
                    // The whole address, so that the person sees the page as well as the site.
                    Text(approval.url.absoluteString)
                        .font(.caption).foregroundStyle(.secondary)
                        .lineLimit(1).truncationMode(.middle)
                        .help(approval.url.absoluteString)
                }
            }
            // Three buttons side by side need about 300 points. A narrower pane makes them smaller, then stacks them.
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 8) { Spacer(minLength: 0); buttons }
                HStack(spacing: 6) { Spacer(minLength: 0); buttons }.controlSize(.small)
                VStack(alignment: .trailing, spacing: 6) { buttons }.controlSize(.small).frame(maxWidth: .infinity, alignment: .trailing)
            }
        }
        .padding(.horizontal, 12).padding(.vertical, 10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .contain)
    }

    // No button answers Return: the keyboard belongs to the terminal beside the pane, and a person must not
    // allow a site by pressing a key meant for the chat.
    @ViewBuilder private var buttons: some View {
        ForEach(Self.choices(harness: harness, site: approval.site)) { choice in
            Button(choice.title) { answer(choice.answer) }.help(choice.help)
        }
    }
}

/// The words of Settings › Browser for Agents that the checks and the agent's own texts share, and what
/// Forget Allowed Sites… does. Every change of the pane goes through the hub, which saves it and tells new chats.
enum BrowserSettings {
    static let explanation = "Pages on this Mac open without asking. Other sites ask you first."

    /// The harnesses that ask before each tool call and that Shellstar can tell otherwise. The others either never
    /// ask, or ask only where the person's own configuration says so.
    static let askingHarnesses = ["Claude Code", "Codex", "Copilot CLI", "Mistral Vibe"]
    static let unaskedTitle = "Use Browser Tools Without Asking"
    // A harness learns what it may do when it starts, so a change cannot reach the chats already open.
    static let unaskedHelp = "New chats start with the browser's tools allowed in \(listed(askingHarnesses)), so that they do not ask you "
        + "before each step. Chats already open keep asking. Sites beyond this Mac still ask you in the pane first."
    static let devServersTitle = "Open Dev Servers Beside the Chat"
    // Links and printed addresses follow the setting at once. `BROWSER` is in a chat's environment from its start.
    static let devServersHelp = "Pages on this Mac that a chat's program opens, prints or links to, such as a dev server, open in the chat's "
        + "browser instead of your default browser. For programs that open a browser themselves, a change applies to new chats."

    static let askBeforeTakeOverTitle = "Ask Before Taking Over"
    // Scrolling never takes over, so a click or a key is all it is about.
    static let askBeforeTakeOverHelp = "When you click or type in a page the agent is using, ask first whether to take over. "
        + "Off, a click takes over at once."

    static let forgetHelp = "Agents ask again before they open a site you chose Always Allow for"

    static let hermesTitle = "Browser Skill for Hermes Agent"
    // Hermes takes no MCP server or skill for one chat, and runs its commands outside the chat. See HermesBrowser.
    static let hermesHelp = "Hermes Agent learns of the browser only from a skill in its own folder. On, \(appName) puts its "
        + "shellstar-browser skill in ~/.hermes/skills (or the active profile's), and Hermes chats started here use the browser "
        + "with it. Off removes the skill again. Nothing else of Hermes Agent's changes, and Reset to Defaults leaves the skill as it is. "
        + "Hermes runs the commands of all its sessions in one gateway, outside the chats, so each Hermes chat gives them a script with "
        + "a pass of its own. Another session of that gateway, also one \(appName) did not start, can read that script and use the "
        + "chat's browser while the chat runs."
    static let hermesDetail = "Adds a skill to Hermes Agent's folder, so its chats use the browser."
    static let hermesTheirs = "Hermes Agent already has a skill of its own named shellstar-browser."

    /// "A, B and C", as the other help texts write a list.
    static func listed(_ names: [String]) -> String {
        guard let last = names.last else { return "" }
        return names.count == 1 ? last : names.dropLast().joined(separator: ", ") + " and " + last
    }

    /// What the row of allowed sites says beside its button. The tooltip lists them all.
    static func summary(_ policy: BrowserPolicy) -> String {
        let all = policy.allowedSites
        guard let first = all.first else { return "None" }
        return all.count == 1 ? first : "\(all.count) sites"
    }

    /// Forget Allowed Sites, once the person has confirmed it. Nothing else changes.
    @MainActor static func forget(_ state: PickerState) {
        var policy = state.browsers.policy
        policy.sites = [:]
        state.browsers.update(policy)
    }

    /// One of the pane's switches changes the policy the hub keeps.
    @MainActor static func change(_ state: PickerState, _ edit: (inout BrowserPolicy) -> Void) {
        var policy = state.browsers.policy
        edit(&policy)
        state.browsers.update(policy)
    }
}

/// The trailing end of the Allowed Sites row: how many there are, and the button that forgets them after asking.
struct AllowedSitesControl: View {
    let state: PickerState
    @State private var forgetting = false

    var body: some View {
        let policy = state.browsers.policy
        HStack(spacing: 8) {
            // The list is the summary's tooltip only: on the whole row it would hide the button's own.
            Text(BrowserSettings.summary(policy)).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                .help(policy.allowedSites.isEmpty ? "No site is allowed beyond the pages on this Mac" : policy.allowedSites.joined(separator: ", "))
            Button("Forget Allowed Sites…") { forgetting = true }
                .disabled(policy.sites.isEmpty)
                .help(BrowserSettings.forgetHelp)
        }
        .alert("Forget Allowed Sites?", isPresented: $forgetting) {
            Button("Forget", role: .destructive) { BrowserSettings.forget(state) }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Agents will ask again before they open the sites you allowed. Pages on this Mac still open without asking.")
        }
    }
}
