import Foundation

/// A harness that could be newer: the version its own program says it is, and the newest there is.
struct Upgrade: Equatable {
    let harness: Harness
    let installed: String
    let newest: String
}

/// Version numbers as harnesses print them and as a registry lists them. oMLX starts a harness with
/// its own updater turned off, so a harness that is only ever started from here stays as old as it
/// was installed. The launcher installs nothing by itself: it says when there is something newer,
/// and on request runs the program's own update command where it can be read.
enum HarnessVersion {
    /// The first version number in what a program prints for `--version`:
    /// "2.1.346 (Claude Code)", "codex-cli 0.177.4", "Hermes Agent v1.0.3 (2026.9.24)".
    /// A number with something after it, as in "1.2.3-beta.1" or "1.2.3rc1", is still read as far as it is plain.
    static func read(_ text: String) -> String? {
        let head = String(text.prefix(400))
        // Two to four numbers with dots between, not in the middle of a word or of a longer number.
        guard let pattern = try? NSRegularExpression(pattern: #"(?<![0-9A-Za-z.])v?([0-9]{1,6}(?:\.[0-9]{1,8}){1,3})(?![0-9A-Za-z]|\.[0-9])"#),
              let match = pattern.firstMatch(in: head, range: NSRange(head.startIndex..., in: head)),
              let range = Range(match.range(at: 1), in: head) else { return nil }
        return String(head[range])
    }
    /// Two to four numbers with dots between, and nothing else. Only such a version is compared or shown.
    static func plain(_ text: String) -> Bool {
        let parts = text.split(separator: ".", omittingEmptySubsequences: false)
        return (2 ... 4).contains(parts.count) && parts.allSatisfy { (1 ... 8).contains($0.count) && $0.allSatisfy { ("0" ... "9").contains($0) } }
    }
    /// Whether `one` is a later version than `other`, number by number. A number that is missing counts as zero.
    static func newer(_ one: String, than other: String) -> Bool {
        guard plain(one), plain(other) else { return false }
        let left = one.split(separator: ".").map { Int($0) ?? 0 }, right = other.split(separator: ".").map { Int($0) ?? 0 }
        for index in 0 ..< max(left.count, right.count) {
            let a = index < left.count ? left[index] : 0, b = index < right.count ? right[index] : 0
            if a != b { return a > b }
        }
        return false
    }
    /// What the npm registry answers for a package's tags, such as `{"latest":"2.1.346","stable":"2.1.332"}`.
    /// A newest version that is not a plain one, as a preview is, counts as none.
    static func latest(in data: Data) -> String? {
        guard data.count <= HarnessRegistry.most, let tags = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let version = tags["latest"] as? String, plain(version) else { return nil }
        return version
    }
    /// A package name as npm takes it, with or without a scope.
    static func package(_ name: String) -> Bool {
        let parts = name.split(separator: "/", omittingEmptySubsequences: false)
        func word(_ text: Substring) -> Bool {
            guard let first = text.unicodeScalars.first, text.count <= 80, ("a" ... "z").contains(first) || ("0" ... "9").contains(first) else { return false }
            return text.unicodeScalars.allSatisfy { ("a" ... "z").contains($0) || ("0" ... "9").contains($0) || "._-".unicodeScalars.contains($0) }
        }
        switch parts.count {
        case 1: return word(parts[0])
        case 2: return parts[0].hasPrefix("@") && word(parts[0].dropFirst()) && word(parts[1])
        default: return false
        }
    }
}

/// Where the newest version of a harness is looked up: the npm registry, which most of them are
/// published to. This is the only request the app makes to anything but oMLX on this Mac. It names
/// a package and nothing else: no key, no cookie, nothing about the person or their projects.
enum HarnessRegistry {
    static let standard = "https://registry.npmjs.org"
    /// The most that is read of an answer. A package's tags are a few hundred bytes, a few thousand at most.
    static let most = 512 * 1024

    /// `SHELLSTAR_HARNESS_REGISTRY` names another place, for the checks and the demo. Only a server on this
    /// Mac is taken, and anything else there means that nothing is asked.
    static func source(_ environment: [String: String] = ProcessInfo.processInfo.environment) -> String? {
        guard let named = environment["SHELLSTAR_HARNESS_REGISTRY"] else { return standard }
        guard let parts = URLComponents(string: named), parts.scheme == "http", let host = parts.host, ["127.0.0.1", "localhost"].contains(host),
              let port = parts.port, (1 ... 65535).contains(port), parts.path.isEmpty || parts.path == "/", parts.query == nil,
              parts.user == nil, parts.fragment == nil else { return nil }
        return "http://\(host):\(port)"
    }
    static func address(of package: String, at source: String) -> URL? {
        guard HarnessVersion.package(package) else { return nil }
        return URL(string: source + "/-/package/" + package + "/dist-tags")
    }
    /// The version the registry calls the latest. Nil when it does not answer or says nothing usable.
    @concurrent static func newest(of package: String, at source: String? = source()) async -> String? {
        guard let source, let url = address(of: package, at: source) else { return nil }
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 8
        config.timeoutIntervalForResource = 12
        config.urlCache = nil
        config.httpCookieStorage = nil
        config.httpShouldSetCookies = false
        config.httpAdditionalHeaders = ["Accept": "application/json", "User-Agent": "Shellstar"]
        // The stand-in of the checks is on this Mac. A proxy has no part in reaching it.
        if source != standard { config.connectionProxyDictionary = [:] }
        let session = URLSession(configuration: config, delegate: NoRedirect(), delegateQueue: nil)
        defer { session.invalidateAndCancel() }
        guard let (bytes, response) = try? await session.bytes(from: url),
              (response as? HTTPURLResponse)?.statusCode == 200 else { return nil }
        var data = Data()
        do {
            for try await byte in bytes {
                data.append(byte)
                if data.count > most { return nil }
            }
        } catch { return nil }
        return HarnessVersion.latest(in: data)
    }
}
