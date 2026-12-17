import Foundation

/// One settings file of Codex or OpenCode, as Check Setup reads it: the names of its keys and nothing else.
/// No value is kept, compared or shown, so a key or an address in the file never leaves it.
struct HarnessFile: Identifiable, Equatable, Sendable {
    /// `codex` or `opencode`.
    let harness: String
    let file: String
    /// The project's own file, not the person's.
    let project: Bool
    /// Every key, as a dotted path: `model_provider`, `profiles.fast.model_provider`, `provider.omlx.options.baseURL`.
    let keys: Set<String>
    var id: String { file }
    /// The file, as short as it can be said.
    var name: String { project ? URL(fileURLWithPath: file).pathComponents.suffix(file.contains("/.codex/") ? 2 : 1).joined(separator: "/") + " in this project" : shortened(file) }
}

/// Finds the settings files of Codex and OpenCode that can change where a chat goes or how much of the window it uses.
/// They are read as Claude Code's are: a regular, small file, opened once for its keys. Nothing is ever written to them.
enum HarnessConfigs {
    /// A settings file larger than this is not one of theirs and is not read.
    static let largest = 1 << 20

    /// Codex's own file, in `CODEX_HOME` or `~/.codex`, and the project's `.codex/config.toml`.
    static func codexFiles(project: String?, root: URL = CodexStore.root) -> [(URL, Bool)] {
        var files = [(root.appendingPathComponent("config.toml"), false)]
        if let project, project.hasPrefix("/") {
            files.append((URL(fileURLWithPath: project, isDirectory: true).appendingPathComponent(".codex/config.toml"), true))
        }
        return files
    }
    /// OpenCode's global files, in `XDG_CONFIG_HOME` or `~/.config`, and the project's own.
    static func openCodeFiles(project: String?, config: URL = openCodeConfig) -> [(URL, Bool)] {
        var files = ["opencode.json", "opencode.jsonc", "config.json"].map { (config.appendingPathComponent($0), false) }
        if let project, project.hasPrefix("/") {
            let folder = URL(fileURLWithPath: project, isDirectory: true)
            files += ["opencode.json", "opencode.jsonc"].map { (folder.appendingPathComponent($0), true) }
        }
        return files
    }
    static var openCodeConfig: URL {
        let base = env["XDG_CONFIG_HOME"].flatMap { $0.hasPrefix("/") ? $0 : nil } ?? home + "/.config"
        return URL(fileURLWithPath: base, isDirectory: true).appendingPathComponent("opencode", isDirectory: true)
    }

    /// The files of both harnesses for a chat in `project`, or for any chat when there is none.
    static func scan(project: String?) -> [HarnessFile] {
        codexFiles(project: project).compactMap { read($0.0, harness: "codex", project: $0.1) }
            + openCodeFiles(project: project).compactMap { read($0.0, harness: "opencode", project: $0.1) }
    }

    /// The keys of one file. Nil when it is not there, is not a small regular file, or cannot be read as the harness's.
    static func read(_ url: URL, harness: String, project: Bool) -> HarnessFile? {
        // A regular file only: a pipe or a device in a project's folder would keep the read waiting.
        var info = stat()
        guard stat(url.path, &info) == 0, info.st_mode & S_IFMT == S_IFREG, info.st_size > 0, Int(info.st_size) <= largest,
              let handle = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? handle.close() }
        guard let data = try? handle.read(upToCount: largest + 1), data.count <= largest else { return nil }
        let keys: Set<String>?
        if harness == "codex" {
            keys = String(data: data, encoding: .utf8).map(tomlKeys)
        } else {
            keys = (try? JSONSerialization.jsonObject(with: data, options: [.json5Allowed]) as? [String: Any]).map { jsonKeys($0) }
        }
        guard let keys, !keys.isEmpty else { return nil }
        return HarnessFile(harness: harness, file: url.path, project: project, keys: keys)
    }

    /// The keys of a TOML file as dotted paths, under the table each is in. Values are skipped, multi-line strings
    /// included, so that a line inside one is never taken for a key. Arrays of tables count as their table.
    static func tomlKeys(_ text: String) -> Set<String> {
        var keys = Set<String>(), table: [String] = [], closing: String?
        for raw in text.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline) {
            var line = Substring(raw)
            if let delimiter = closing {
                // Inside a multi-line string: only its end matters.
                if line.contains(delimiter) { closing = nil }
                continue
            }
            line = line.drop { $0 == " " || $0 == "\t" }
            guard let first = line.first, first != "#" else { continue }
            if first == "[" {
                let array = line.hasPrefix("[[")
                var rest = line.dropFirst(array ? 2 : 1)
                guard let parts = dotted(&rest) else { continue }
                rest = rest.drop { $0 == " " || $0 == "\t" }
                guard rest.hasPrefix(array ? "]]" : "]") else { continue }
                table = parts
                continue
            }
            var rest = line
            guard let parts = dotted(&rest) else { continue }
            rest = rest.drop { $0 == " " || $0 == "\t" }
            guard rest.first == "=" else { continue }
            keys.insert((table + parts).joined(separator: "."))
            let value = rest.dropFirst().drop { $0 == " " || $0 == "\t" }
            for delimiter in ["\"\"\"", "'''"] where value.hasPrefix(delimiter) {
                // A string that opens here and does not close on the same line.
                if !value.dropFirst(3).contains(delimiter) { closing = delimiter }
            }
        }
        return keys
    }
    /// A dotted key: bare parts or quoted ones, with blanks around the dots. Nil when the text does not start with one.
    private static func dotted(_ text: inout Substring) -> [String]? {
        var parts: [String] = []
        while true {
            text = text.drop { $0 == " " || $0 == "\t" }
            guard let first = text.first else { return nil }
            if first == "\"" || first == "'" {
                let body = text.dropFirst()
                guard let end = body.firstIndex(of: first) else { return nil }
                parts.append(String(body[..<end]))
                text = body[body.index(after: end)...]
            } else {
                let bare = text.prefix { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "_" || $0 == "-") }
                guard !bare.isEmpty else { return nil }
                parts.append(String(bare))
                text = text.dropFirst(bare.count)
            }
            text = text.drop { $0 == " " || $0 == "\t" }
            guard text.first == "." else { return parts }
            text = text.dropFirst()
        }
    }
    /// The keys of a JSON object as dotted paths, four levels deep: enough for `provider.<name>.options.baseURL`.
    static func jsonKeys(_ object: [String: Any], prefix: String = "", depth: Int = 0) -> Set<String> {
        var keys = Set<String>()
        for (key, value) in object {
            let path = prefix + key
            keys.insert(path)
            if depth < 3, let inner = value as? [String: Any] { keys.formUnion(jsonKeys(inner, prefix: path + ".", depth: depth + 1)) }
        }
        return keys
    }
}
