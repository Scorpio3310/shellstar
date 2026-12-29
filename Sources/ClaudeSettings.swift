import Foundation
import Synchronization

/// One of Claude Code's settings files whose `env` block decides where Claude Code sends its requests, with
/// which key, or for which model. oMLX's launch sets those as variables, and Claude Code lets the block win over
/// them (oMLX issue #2715), so the chat quietly goes elsewhere than oMLX.
///
/// Only the names of the variables are kept, and for a base URL whether it is an address on this Mac. A value is
/// never kept, shown, logged or compared with anything: tokens and keys are among them.
struct ClaudeOverride: Identifiable, Equatable, Sendable {
    /// Which of Claude Code's files, in the order it lets them win: managed settings over a project's local
    /// ones, those over the project's shared ones, and those over the person's own.
    enum Place: Int, Comparable, Sendable {
        case managed, local, project, user
        static func < (a: Place, b: Place) -> Bool { a.rawValue < b.rawValue }
    }
    let file: String
    let place: Place
    /// The variables it sets that matter here, in a fixed order: where to, then with what key, then which model.
    let keys: [String]
    /// For `ANTHROPIC_BASE_URL`: whether it names an address on this Mac. Nil when the file does not set it.
    var local: Bool?
    var id: String { file }

    /// The file, as short as it can be said: within the project for a project's own, else its path.
    var name: String {
        switch place {
        case .local: ".claude/settings.local.json in this project"
        case .project: ".claude/settings.json in this project"
        case .user, .managed: shortened(file)
        }
    }
    /// The variables in a phrase: `ANTHROPIC_BASE_URL (not this Mac) and ANTHROPIC_AUTH_TOKEN`.
    var names: String {
        let words = keys.map { $0 == ClaudeSettings.baseURL ? $0 + (local == true ? " (this Mac)" : " (not this Mac)") : $0 }
        guard words.count > 1 else { return words.first ?? "" }
        return words.dropLast().joined(separator: ", ") + " and " + words[words.count - 1]
    }
    /// Why it matters, for a tooltip, with the name of the engine the chat is to run on.
    static func why(_ engine: String) -> String {
        "\(appName) starts Claude Code with \(engine)'s address, key and model. A settings file's env block wins over them, "
            + "so the chat goes where the file says. Remove these from the file's env block to use \(engine)."
    }
    /// One line: `~/.claude/settings.json sets ANTHROPIC_BASE_URL (not this Mac)`.
    var line: String { name + " sets " + names }
    /// Its chats go to another server than the engine's.
    var leaves: Bool { keys.contains(where: ClaudeSettings.elsewhere.contains) || keys.contains(ClaudeSettings.baseURL) && local != true }
    /// What that does to a chat on an engine, in a sentence. What weighs most is said: another server before another
    /// key, and a key before a model.
    func effect(_ engine: String) -> String {
        if leaves {
            return "Claude Code sends its requests there instead of to \(engine)."
        }
        if keys.contains(ClaudeSettings.baseURL) { return "Claude Code sends its requests to that address, which may not be \(engine)'s." }
        if keys.contains(where: ClaudeSettings.credentials.contains) { return "Claude Code sends another key, which \(engine) may refuse." }
        if keys.contains(where: ClaudeSettings.windows.contains) { return "Claude Code uses another context window than \(engine) works out." }
        return "Claude Code asks for another model than the one chosen here."
    }
}

/// Reads the `env` blocks of Claude Code's settings for the variables that take a chat away from oMLX. A file is
/// read again only when it has changed, and the app asks only when it starts, comes to the front, shows another
/// project and starts a Claude Code chat: never in a loop.
enum ClaudeSettings {
    static let baseURL = "ANTHROPIC_BASE_URL"
    /// The switches that send Claude Code to a cloud provider, whatever address it has been given (Claude Code 2.1.353).
    /// Set in the environment, as a shell's startup file for work may do, they are taken away from every chat the app
    /// starts on an engine: by the launcher script, which has the same list (`CLAUDE_PROVIDERS`), and by the recipes. In a
    /// settings file they can't be, and the app warns.
    static let providers = ["CLAUDE_CODE_USE_BEDROCK", "CLAUDE_CODE_USE_VERTEX", "CLAUDE_CODE_USE_FOUNDRY", "CLAUDE_CODE_USE_MANTLE",
                            "CLAUDE_CODE_USE_ANTHROPIC_AWS", "CLAUDE_CODE_USE_ANTHROPIC_GOOGLE_CLOUD", "CLAUDE_CODE_USE_GATEWAY"]
    /// Another provider or another server altogether: the switches, and what counts beside them. Those stay in a chat's
    /// environment, where they do nothing without a switch and the person's own programs may need them.
    static let elsewhere = Set(providers).union(["ANTHROPIC_BEDROCK_BASE_URL", "ANTHROPIC_VERTEX_BASE_URL", "ANTHROPIC_FOUNDRY_BASE_URL",
                                                 "ANTHROPIC_FOUNDRY_RESOURCE", "AWS_BEARER_TOKEN_BEDROCK"])
    /// The key oMLX is sent, which it checks when it has one of its own.
    static let credentials: Set<String> = ["ANTHROPIC_AUTH_TOKEN", "ANTHROPIC_API_KEY", "ANTHROPIC_FOUNDRY_API_KEY"]
    /// The models oMLX's launch names, and the context window it works out from them.
    static let models: Set<String> = ["ANTHROPIC_MODEL", "ANTHROPIC_SMALL_FAST_MODEL", "CLAUDE_CODE_SUBAGENT_MODEL"]
    static let windows: Set<String> = ["CLAUDE_CODE_MAX_CONTEXT_TOKENS", "CLAUDE_CODE_AUTO_COMPACT_WINDOW"]
    /// A settings file larger than this is not Claude Code's and is not read.
    private static let largest = 1 << 20
    private static let cache = Mutex<[String: (stamp: Stamp, found: ClaudeOverride?)]>([:])

    /// Whether a variable is one of those. `ANTHROPIC_DEFAULT_OPUS_MODEL` and its siblings are models as well.
    static func matters(_ key: String) -> Bool {
        key == baseURL || elsewhere.contains(key) || credentials.contains(key) || models.contains(key) || windows.contains(key)
            || key.hasPrefix("ANTHROPIC_DEFAULT_") && key.hasSuffix("_MODEL")
    }
    /// Where to, then with what key, then which model, then the window. Alphabetical within each.
    private static func rank(_ key: String) -> Int {
        key == baseURL ? 0 : elsewhere.contains(key) ? 1 : credentials.contains(key) ? 2 : windows.contains(key) ? 4 : 3
    }

    /// An administrator's settings, which win over everyone's. `SHELLSTAR_CLAUDE_MANAGED_SETTINGS` names another
    /// file, so that the checks and the pictures read one of their own and never this Mac's.
    static var managed: URL {
        URL(fileURLWithPath: env["SHELLSTAR_CLAUDE_MANAGED_SETTINGS"].flatMap { $0.hasPrefix("/") ? $0 : nil }
            ?? "/Library/Application Support/ClaudeCode/managed-settings.json")
    }
    /// The person's own, in Claude Code's folder: `CLAUDE_CONFIG_DIR`, else `~/.claude`.
    static var user: URL { Sessions.root.deletingLastPathComponent().appendingPathComponent("settings.json") }

    /// The files that set any of those variables for a chat in `project`, or for any chat when there is no project.
    static func scan(project: String?, user: URL = user, managed: URL = managed) -> [ClaudeOverride] {
        var files = [(managed, ClaudeOverride.Place.managed)]
        if let project, project.hasPrefix("/") {
            let folder = URL(fileURLWithPath: project, isDirectory: true).appendingPathComponent(".claude", isDirectory: true)
            files += [(folder.appendingPathComponent("settings.local.json"), .local), (folder.appendingPathComponent("settings.json"), .project)]
        }
        files.append((user, .user))
        return files.compactMap { read($0.0, place: $0.1) }.sorted { $0.place < $1.place }
    }

    /// What one file sets. Nil when it sets none of them, is not there, or cannot be read as Claude Code's settings.
    static func read(_ url: URL, place: ClaudeOverride.Place) -> ClaudeOverride? {
        // A regular file only, and a small one: a pipe or a device in a project's folder would keep the read waiting.
        var info = stat()
        guard stat(url.path, &info) == 0, info.st_mode & S_IFMT == S_IFREG, info.st_size > 0, Int(info.st_size) <= largest else { return nil }
        let stamp = Stamp(info)
        let key = "\(place.rawValue):" + url.path
        if let known = cache.withLock({ $0[key] }), known.stamp == stamp { return known.found }
        let found = parse(url, place: place)
        cache.withLock {
            if $0.count > 64 { $0.removeAll() }
            $0[key] = (stamp, found)
        }
        return found
    }
    private static func parse(_ url: URL, place: ClaudeOverride.Place) -> ClaudeOverride? {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? handle.close() }
        guard let data = try? handle.read(upToCount: largest + 1), data.count <= largest,
              let settings = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let block = settings["env"] as? [String: Any] else { return nil }
        let keys = block.keys.filter(matters).sorted { (rank($0), $0) < (rank($1), $1) }
        guard !keys.isEmpty else { return nil }
        // Of all the values, only this one is looked at, and only for whether it points at this Mac.
        let local = block[baseURL].map { ($0 as? String).map(loopback) ?? false }
        return ClaudeOverride(file: url.path, place: place, keys: keys, local: local)
    }

    /// Whether a URL names this Mac: a loopback address, `localhost` or a name under it, or every address (`0.0.0.0`).
    static func loopback(_ text: String) -> Bool {
        guard let url = URL(string: text.trimmingCharacters(in: .whitespaces)), url.scheme != nil,
              let host = url.host(percentEncoded: false)?.lowercased() else { return false }
        let bare = host.hasPrefix("[") && host.hasSuffix("]") ? String(host.dropFirst().dropLast()) : host
        if ["localhost", "::1", "0.0.0.0", "::"].contains(bare) || bare.hasSuffix(".localhost") { return true }
        let parts = bare.split(separator: ".", omittingEmptySubsequences: false)
        return parts.count == 4 && parts[0] == "127" && parts.allSatisfy { UInt8($0) != nil }
    }

    /// What tells a file that has changed from one that has not.
    struct Stamp: Equatable, Sendable {
        let device: Int32, inode: UInt64, size: Int64, seconds: Int, nanoseconds: Int
        init(_ info: stat) {
            device = info.st_dev
            inode = info.st_ino
            size = info.st_size
            seconds = info.st_mtimespec.tv_sec
            nanoseconds = info.st_mtimespec.tv_nsec
        }
    }
}
