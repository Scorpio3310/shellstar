import Foundation

/// ripgrep for OpenCode's searches. OpenCode takes it from the `PATH`, else from `opencode/bin/rg` in its cache, else it
/// downloads it from GitHub at the first search. Where it has no network, or may not write to its cache, `grep` and `glob`
/// then fail each time with "ripgrep execution failed". So the person's own copy is put where that OpenCode looks: in a
/// run of the benchmark, whose folders are new, and in a chat that is shut in. Nothing is ever fetched for it.
enum OpenCodeSearch {
    /// The person's own ripgrep: on `path`, the `PATH` of their login shell where the caller knows it, else in OpenCode's
    /// cache (`caches`), in `opencode/bin/rg`, where 1.x keeps it, or the newest in `opencode/bin/ripgrep/<version>/rg`,
    /// where 2.x does and 1.x doesn't look. A link counts as what it leads to. Nil when this Mac has none there.
    static func own(path: String? = nil, caches: URL = caches) -> URL? {
        let bin = caches.appendingPathComponent("opencode/bin"), deeper = bin.appendingPathComponent("ripgrep")
        let named = (path ?? "").split(separator: ":").filter { $0.hasPrefix("/") }.map { URL(fileURLWithPath: String($0)).appendingPathComponent("rg") }
        let versions = ((try? fm.contentsOfDirectory(atPath: deeper.path)) ?? []).sorted { $0.compare($1, options: .numeric) == .orderedDescending }
        let places = named + [bin.appendingPathComponent("rg")] + versions.map { deeper.appendingPathComponent($0).appendingPathComponent("rg") }
        return places.lazy.map { $0.resolvingSymlinksInPath() }
            .first { ProjectNeeds.kind($0.path) == .file && fm.isExecutableFile(atPath: $0.path) }
    }

    /// Puts a copy of `program` into `folder` as `rg`, making the folder, in the place of one that is there. `folder` is
    /// the `opencode/bin` of the cache that the OpenCode in question is given (`XDG_CACHE_HOME`), never the person's own.
    /// Whether it is there now.
    @discardableResult static func put(_ program: URL, in folder: URL) -> Bool {
        let target = folder.appendingPathComponent("rg")
        do {
            try fm.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            try? fm.removeItem(at: target)
            try fm.copyItem(at: program, to: target)
            return true
        } catch { return false }
    }

    /// The person's own caches, as OpenCode finds them.
    static var caches: URL {
        env["XDG_CACHE_HOME"].flatMap { $0.hasPrefix("/") ? URL(fileURLWithPath: $0) : nil } ?? homeURL.appendingPathComponent(".cache")
    }
}
