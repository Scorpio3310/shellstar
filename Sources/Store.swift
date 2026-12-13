import Foundation

let env = ProcessInfo.processInfo.environment
let fm = FileManager.default
let home = env["HOME"] ?? NSHomeDirectory()
let homeURL = URL(fileURLWithPath: home, isDirectory: true)
/// Info.plist is the one place the version is written. Test binaries run outside a bundle.
let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "dev"

func printable(_ text: String) -> Bool {
    !text.isEmpty && text.rangeOfCharacter(from: .controlCharacters) == nil
}
func folder(_ path: String) -> Bool {
    var dir: ObjCBool = false
    return fm.fileExists(atPath: path, isDirectory: &dir) && dir.boolValue
}
func shortened(_ path: String) -> String {
    if path == home { return "~" }
    return path.hasPrefix(home + "/") ? "~" + path.dropFirst(home.count) : path
}

enum LauncherError: String, LocalizedError {
    case invalid = "Invalid folder or model name."
    case locked = "Could not lock launcher settings."
    case missing = "This folder is unavailable. Check your drive."
    case terminal = "Could not open Terminal."
    case script = "Launcher script is missing. Rebuild the app."
    var errorDescription: String? { rawValue }
}

struct Project: Identifiable, Equatable {
    let path: String
    var time: Int = 0
    var pinned = false
    var id: String { path }
    var name: String { path == home ? "~" : URL(fileURLWithPath: path).lastPathComponent }
}

/// Keep v2's plain-text history. New data never goes into a project or oMLX.
struct Store {
    let dir: URL
    init(_ url: URL? = nil) {
        dir = url ?? env["OCL_CONFIG_DIR"].map { URL(fileURLWithPath: $0) }
            ?? homeURL.appendingPathComponent(".config/omlx-claude-launcher")
    }
    func file(_ name: String) -> URL { dir.appendingPathComponent(name) }
    private func read(_ name: String) throws -> String {
        do { return try String(contentsOf: file(name), encoding: .utf8) }
        catch CocoaError.fileReadNoSuchFile { return "" }
    }
    private func write(_ value: String, _ name: String) throws {
        try Data(value.utf8).write(to: file(name), options: .atomic)
    }
    private func locked(_ changes: () throws -> Void) throws {
        try fm.createDirectory(at: dir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let fd = open(file("state.lock").path, O_CREAT | O_RDWR | O_CLOEXEC, 0o600)
        guard fd >= 0 else { throw LauncherError.locked }
        defer { close(fd) }
        guard flock(fd, LOCK_EX) == 0 else { throw LauncherError.locked }
        defer { flock(fd, LOCK_UN) }
        try changes()
    }
    // Read only literal values from the original config. Do not execute it in the GUI.
    var config: [String: String] {
        var result: [String: String] = [:]
        for line in ((try? read("config")) ?? "").split(separator: "\n") {
            let pair = line.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false)
            guard pair.count == 2, ["MODEL","TOOL","OMLX_CLI","EDITOR_APP"].contains(pair[0]) else { continue }
            var value = String(pair[1])
            if value.hasPrefix("\"") && value.hasSuffix("\"") { value = String(value.dropFirst().dropLast()) }
            result[String(pair[0])] = value.replacingOccurrences(of: "$HOME/", with: home + "/")
        }
        return result
    }
    var tool: String { config["TOOL"] ?? "claude" }
    var terminal: Bool { (try? read("interface").trimmingCharacters(in: .whitespacesAndNewlines)) == "terminal" }
    func setTerminal(_ enabled: Bool) throws {
        try locked { try write(enabled ? "terminal\n" : "window\n", "interface") }
    }
    func assignments() throws -> [String: String] {
        let data = try read("project-models.json")
        guard !data.isEmpty else { return [:] }
        return try JSONDecoder().decode([String:String].self, from: Data(data.utf8))
    }
    func assign(_ path: String, model: String?) throws {
        guard path.hasPrefix("/"), printable(path),
              model.map({ printable($0) && !$0.hasPrefix("-") }) ?? true else { throw LauncherError.invalid }
        try locked {
            var values = try assignments()
            values[path] = model
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
            try encoder.encode(values).write(to: file("project-models.json"), options: .atomic)
        }
    }
    private func history() throws -> [Project] {
        var seen = Set<String>()
        return try read("recent-folders").split(separator: "\n").compactMap { row in
            let pair = row.split(separator: "\t", maxSplits: 1)
            guard let last = pair.last else { return nil }
            var path = String(last)
            if path != "/", path.hasSuffix("/") { path.removeLast() }
            guard path.hasPrefix("/"), printable(path), seen.insert(path).inserted else { return nil }
            return Project(path: path, time: pair.count == 2 ? Int(pair[0]) ?? 0 : 0)
        }
    }
    private func pins() throws -> [String] {
        var seen = Set<String>()
        return try read("pinned-folders").split(separator: "\n").map(String.init)
            .filter { $0.hasPrefix("/") && printable($0) && seen.insert($0).inserted }
    }
    func projects() throws -> [Project] {
        let recents = try history(), pinned = try pins()
        let stamps = Dictionary(uniqueKeysWithValues: recents.map { ($0.path, $0.time) })
        let keys = Set(pinned)
        return pinned.map { Project(path: $0, time: stamps[$0] ?? 0, pinned: true) }
            + recents.filter { !keys.contains($0.path) }
    }
    private func save(_ items: [Project]) throws {
        try write(items.map { "\($0.time)\t\($0.path)\n" }.joined(), "recent-folders")
    }
    func record(_ path: String, time: Int, limit: Int) throws {
        guard printable(path), path.hasPrefix("/") else { throw LauncherError.invalid }
        try locked {
            let items = try history(), pinned = Set(try pins())
            let stamp = max(time, items.first(where: { $0.path == path })?.time ?? 0)
            var remaining = limit
            let combined = [Project(path: path, time: stamp)] + items.filter { $0.path != path }
            try save(combined.sorted { $0.time > $1.time }.filter {
                if pinned.contains($0.path) { return true }
                remaining -= 1
                return remaining >= 0
            })
        }
    }
    func edit(_ path: String, operation: String, restore: (Int, Int)? = nil) throws {
        guard printable(path), path.hasPrefix("/") else { throw LauncherError.invalid }
        try locked {
            var pinned = try pins()
            let old = pinned
            pinned.removeAll { $0 == path }
            if operation == "toggle" && old == pinned { pinned.append(path) }
            if operation == "remove" { try save(history().filter { $0.path != path }) }
            if let (stamp, index) = restore {
                var items = try history()
                if !items.contains(where: { $0.path == path }) {
                    items.append(Project(path: path, time: stamp))
                    try save(items.sorted { $0.time > $1.time })
                }
                if index >= 0 { pinned.insert(path, at: min(index, pinned.count)) }
            }
            if old != pinned { try write(pinned.map { $0 + "\n" }.joined(), "pinned-folders") }
        }
    }
}
