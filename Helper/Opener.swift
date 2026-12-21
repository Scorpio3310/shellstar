import Foundation

/// `shellstar-browser --browser <url>`: what `BROWSER` in a chat comes to (through `BrowserOpen/shellstar-open.js`). A page on
/// this Mac, such as a dev server that starts with `--open`, opens in the chat's browser pane; anything else, and
/// anything the app does not take, goes on to the person's own browser as it would have without Shellstar.
enum Opener {
    /// The fallback command, set by the app from the chat's own `BROWSER` when it had one.
    static let fallbackVariable = "SHELLSTAR_BROWSER_FALLBACK"
    static let open = "/usr/bin/open"
    /// Opening a page beside the chat is quick; a program that waits on its browser should not wait long.
    static let patience: Double = 30

    /// Exit status 0 when the pane took the page. Otherwise the fallback's own, as this process becomes it.
    static func run(_ address: String, link: BrowserLink, environment: [String: String]) -> Int32 {
        if local(address) {
            let folder = FileManager.default.currentDirectoryPath
            let request = BrowserRequest(id: 1, command: .open, arguments: BrowserArguments(url: address), client: BrowserWire.openerClient)
            let outcome = link.send(request, patience: patience)
            // A socket path too long for an address is reached from inside its folder. The fallback runs where it was asked.
            _ = chdir(folder)
            if case .success(let reply) = outcome, reply.ok { return 0 }
        }
        return fallback(address, environment: environment)
    }

    /// The fallback's words: `%s` in them is the address, else the address is the last word. Without a fallback, `open`.
    /// A fallback that is no program, such as `firefox` or `Google Chrome`, is an app's name, as Vite and other Node
    /// tools read `BROWSER`: `open -a` opens the page in it.
    static func command(_ address: String, environment: [String: String]) -> [String] {
        guard let given = environment[fallbackVariable], let split = words(given), !split.isEmpty else { return [open, address] }
        if !given.contains("%s"), !given.contains("/"), !program(split[0], path: environment["PATH"]) {
            return [open, "-a", given.trimmingCharacters(in: .whitespacesAndNewlines), address]
        }
        guard split.contains(where: { $0.contains("%s") }) else { return split + [address] }
        return split.map { $0.replacingOccurrences(of: "%s", with: address) }
    }
    /// Whether a word names a program that a shell would find on PATH.
    static func program(_ name: String, path: String?) -> Bool {
        let folders = (path ?? "/usr/bin:/bin:/usr/sbin:/sbin").split(separator: ":", omittingEmptySubsequences: false)
        return folders.contains { folder in
            let file = (folder.isEmpty ? "." : String(folder)) + "/" + name
            var facts = stat()
            return stat(file, &facts) == 0 && facts.st_mode & S_IFMT != S_IFDIR && access(file, X_OK) == 0
        }
    }

    /// Runs the fallback in this process's place, so its exit status is this one's. The address is one word of its own
    /// and no shell ever reads it.
    static func fallback(_ address: String, environment: [String: String]) -> Int32 {
        let words = command(address, environment: environment)
        // A fallback that comes back here, through a script that runs `shellstar-browser --browser`, ends at `open` then.
        var inherited = environment
        inherited[fallbackVariable] = nil
        var attributes: posix_spawnattr_t?
        posix_spawnattr_init(&attributes)
        defer { posix_spawnattr_destroy(&attributes) }
        // The helper ignores SIGPIPE for itself. The program in its place gets the usual signals.
        var defaults = sigset_t()
        sigemptyset(&defaults)
        sigaddset(&defaults, SIGPIPE)
        posix_spawnattr_setsigdefault(&attributes, &defaults)
        posix_spawnattr_setflags(&attributes, Int16(POSIX_SPAWN_SETEXEC | POSIX_SPAWN_SETSIGDEF))
        let arguments = words.map { strdup($0) } + [nil]
        let variables = inherited.map { strdup($0.key + "=" + $0.value) } + [nil]
        defer {
            arguments.forEach { free($0) }
            variables.forEach { free($0) }
        }
        var child = pid_t()
        // posix_spawnp looks the program up on PATH, as a shell would. With SETEXEC it returns only when it failed.
        let status = posix_spawnp(&child, words[0], nil, &attributes, arguments, variables)
        CLI.standardError("shellstar-browser: \(words[0]) does not start: \(String(cString: strerror(status)))\n")
        return status == ENOENT ? 127 : 126
    }

    /// An http or https address of this Mac: 127.0.0.0/8, `[::1]` (and IPv4 loopback written as IPv6), `localhost`
    /// and the names under it, `.test` names, and `0.0.0.0` and `[::]`, which a server that listens on every address
    /// prints and the app opens as loopback. The app's policy judges it again, and knows whose a `.test` name is; an
    /// address this misses, or the app turns down, goes to the person's browser, as it did before Shellstar.
    static func local(_ address: String) -> Bool {
        guard address.utf8.allSatisfy({ $0 > 0x20 && $0 < 0x7F && $0 != UInt8(ascii: "\\") }) else { return false }
        let lower = address.lowercased()
        let rest: Substring
        if lower.hasPrefix("http://") {
            rest = lower.dropFirst(7)
        } else if lower.hasPrefix("https://") {
            rest = lower.dropFirst(8)
        } else {
            return false
        }
        var authority = rest.prefix { $0 != "/" && $0 != "?" && $0 != "#" }
        // A name and password end at the last "@": whatever comes before it is not the host.
        if let at = authority.lastIndex(of: "@") { authority = authority[authority.index(after: at)...] }
        let port: Substring
        let here: Bool
        if authority.hasPrefix("[") {
            guard let close = authority.firstIndex(of: "]") else { return false }
            let after = authority[authority.index(after: close)...]
            guard after.isEmpty || after.hasPrefix(":") else { return false }
            port = after.dropFirst()
            var parsed = in6_addr()
            guard inet_pton(AF_INET6, String(authority.dropFirst()[..<close]), &parsed) == 1 else { return false }
            let bytes = withUnsafeBytes(of: &parsed) { Array($0) }
            here = bytes == Array(repeating: 0, count: 15) + [1] || bytes.allSatisfy { $0 == 0 }
                || bytes[0 ..< 10].allSatisfy { $0 == 0 } && bytes[10] == 0xFF && bytes[11] == 0xFF && bytes[12] == 127
        } else {
            let name = authority.prefix { $0 != ":" }
            port = authority.dropFirst(name.count + 1)
            var parsed = in_addr()
            if inet_pton(AF_INET, String(name), &parsed) == 1 {
                here = withUnsafeBytes(of: &parsed) { $0[0] } == 127 || parsed.s_addr == 0
            } else {
                let host = name.hasSuffix(".") ? name.dropLast() : name
                let labels = host.split(separator: ".", omittingEmptySubsequences: false)
                // A last label of digits is an IPv4 address in a form the browser reads and this does not: not a name.
                guard let last = labels.last, !last.allSatisfy(\.isNumber), labels.allSatisfy({ label in
                    !label.isEmpty && label.allSatisfy { $0.isLetter || $0.isNumber || $0 == "-" || $0 == "_" }
                }) else { return false }
                here = host == "localhost" || host.hasSuffix(".localhost") || host.hasSuffix(".test")
            }
        }
        guard here else { return false }
        return port.isEmpty || port.count <= 5 && port.allSatisfy(\.isNumber) && Int(port).map { $0 <= 65535 } == true
    }

    /// A command split into words as a shell splits it, quotes and backslashes included, with nothing expanded or
    /// run. Nil when a quote is left open.
    static func words(_ command: String) -> [String]? {
        var words: [String] = []
        var word = "", started = false
        var quote: Character?
        let characters = Array(command)
        var index = 0
        while index < characters.count {
            let character = characters[index]
            index += 1
            if quote == "'" {
                if character == "'" { quote = nil } else { word.append(character) }
            } else if quote == "\"" {
                if character == "\"" {
                    quote = nil
                } else if character == "\\", index < characters.count, "\"\\$`".contains(characters[index]) {
                    word.append(characters[index])
                    index += 1
                } else {
                    word.append(character)
                }
            } else if character == "'" || character == "\"" {
                quote = character
                started = true
            } else if character == "\\" {
                if index < characters.count {
                    word.append(characters[index])
                    index += 1
                } else {
                    word.append(character)
                }
                started = true
            } else if character.isWhitespace {
                if started { words.append(word) }
                word = ""
                started = false
            } else {
                word.append(character)
                started = true
            }
        }
        guard quote == nil else { return nil }
        if started { words.append(word) }
        return words
    }
}
