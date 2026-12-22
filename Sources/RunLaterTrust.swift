import Darwin
import Foundation

/// Whether a task may start in its worktree although the harness was never told to trust that folder.
///
/// The person's yes for the project counts there too, as the app made the worktree from the project's last commit. But only
/// while every file in it that can run something, or let something run without asking, is byte for byte the one in the
/// project the person trusts: the harness's settings with their hooks and MCP servers, its plugins and its skills
/// (`ChatFolderTrust.found`), and the hooks' own files. One that differs or can't be read keeps the task from starting, by
/// its name. A no counts as well.
enum LaterTrust {
    enum Refusal: Error, Equatable, Sendable {
        /// Nobody has said yes for the project yet.
        case unasked
        /// The person told the harness not to trust it.
        case refused
        case differs(String)
        case unreadable(String)
        /// The project has it changed and not committed, so the worktree would have another one. Known before there is one.
        case uncommitted(String)

        func words(harness: String, project: String) -> String {
            let name = Harness.named(harness).name
            return switch self {
            case .unasked: "\(name) asks whether you trust this folder. Start a chat there once and answer."
            case .refused: "\(name) was told not to trust this folder."
            case .differs(let file): "\(file) in its worktree is not the one you trust in \(project)."
            case .unreadable(let file): "\(file) in its worktree can't be compared with the one you trust in \(project)."
            case .uncommitted(let file): "\(file) has changes that are not committed. Commit them, so that the task runs with the file you trust."
            }
        }
    }

    /// Files that run something and that `ChatFolderTrust.names` leaves out, as the settings it names are what runs them.
    static func also(_ harness: String) -> [String] {
        switch harness {
        case "claude": [".claude/hooks", ".claude/plugins"]
        case "codex": [".codex/hooks", ".codex/hooks.json"]
        case "copilot": [".github/copilot"]
        case "opencode": [".opencode/package.json"]
        case "qwen": [".qwen/hooks", ".qwen/extensions"]
        default: []
        }
    }

    /// What the person said of the project. Nil: yes, or the harness keeps a check of its own and is not asked about.
    @MainActor static func project(_ harness: String, _ folder: String, homes: ChatFolderTrust.Homes = .standard,
                                   record: ChatFolderTrust.Record = .init()) -> Refusal? {
        if harness == "codex" {
            let places = ChatFolderTrust.spellings(folder) + (Git.place(for: folder).map { ChatFolderTrust.spellings($0.top.path) } ?? [])
            // Codex loads nothing of such a project. In a folder it does not know, the app's start would have it do so.
            if ChatFolderTrust.codexLevel(places, file: homes.codex.appendingPathComponent("config.toml")) == "untrusted" { return .refused }
        }
        return ChatFolderTrust.needed(harness: harness, folder: folder, homes: homes, record: record) == nil ? nil : .unasked
    }

    /// Why the harness may not start in a task's worktree. Nil: it may. Asked right before it does.
    @MainActor static func refusal(_ harness: String, project: String, worktree: String, homes: ChatFolderTrust.Homes = .standard,
                                   record: ChatFolderTrust.Record = .init()) -> Refusal? {
        // Trusted already, as with a folder above it, or a harness that loads nothing of a folder it does not trust.
        guard ChatFolderTrust.needed(harness: harness, folder: worktree, homes: homes, record: record) != nil else { return nil }
        if let said = Self.project(harness, project, homes: homes, record: record) { return said }
        guard let there = Git.place(for: worktree)?.top.path, let here = Git.place(for: project)?.top.path else { return .unreadable("Its folder") }
        for name in files(harness, folder: worktree, top: there) {
            switch same(there + "/" + name, here + "/" + name, within: there) {
            case true?: continue
            case false?: return .differs(name)
            case nil: return .unreadable(name)
            }
        }
        return nil
    }

    /// Whether the harness, or the app, trusts a place that isn't there yet, as with a folder above it.
    @MainActor static func covers(_ harness: String, _ place: String, homes: ChatFolderTrust.Homes = .standard,
                                  record: ChatFolderTrust.Record = .init()) -> Bool {
        guard ChatFolderTrust.asked.contains(harness) else { return true }
        let places = ChatFolderTrust.spellings(place)
        if record.covers(harness, place) { return true }
        return switch harness {
        case "claude": ChatFolderTrust.claudeTrusts(places, file: homes.claude)
        case "codex": ChatFolderTrust.codexLevel(places, file: homes.codex.appendingPathComponent("config.toml")) == "trusted"
        case "copilot": ChatFolderTrust.copilotTrusts(places, home: homes.copilot)
        case "qwen": ChatFolderTrust.qwenChecks(home: homes.qwen)
        default: false
        }
    }

    /// The files and folders there that can run something, by their paths from the top of the repository.
    static func files(_ harness: String, folder: String, top: String) -> [String] {
        let found = ChatFolderTrust.found(harness, folder: folder, top: top, from: top)
        return found + places(folder, top: top).flatMap { place in also(harness).map { place + $0 } }.filter { name in
            var info = stat()
            return !found.contains(name) && lstat(top + "/" + name, &info) == 0
        }
    }
    /// The same as they could be there, whether they are or not: for a question about a commit.
    static func names(_ harness: String, folder: String, top: String) -> [String] {
        let whole = ["opencode": [".opencode"], "omp": [".omp"]][harness] ?? []
        return places(folder, top: top).flatMap { place in (ChatFolderTrust.names(harness) + also(harness) + whole).map { place + $0 } }
    }
    /// The folder and those above it up to the top, as what stands before a name: "", "packages/", "packages/web/".
    private static func places(_ folder: String, top: String) -> [String] {
        let inner = folder.hasPrefix(top + "/") ? folder.dropFirst(top.count + 1).split(separator: "/") : []
        return (0 ... inner.count).map { inner.prefix($0).map { $0 + "/" }.joined() }
    }

    // MARK: Byte for byte

    /// What one comparison may cost. More than that is no settings folder.
    private struct Room { var files = 5_000, bytes = 100_000_000 }

    /// Whether a file, or all that a folder has, is the same in another place. More in the other place does not matter.
    /// Nil: it can't be told. A link is the same when it says the same and leads to the same.
    static func same(_ path: String, _ other: String, within top: String) -> Bool? {
        var room = Room()
        // The folders above it may be links as well, and lead out of the worktree.
        return leads(path, other, top, &room, 0)
    }
    private static func leads(_ path: String, _ other: String, _ top: String, _ room: inout Room, _ depth: Int) -> Bool? {
        guard depth < 24 else { return nil }
        let real = resolved(path), others = resolved(other)
        // A link to nowhere, in both places: nothing runs there.
        guard let real else { return kind(path) == S_IFLNK && others == nil ? target(path) == target(other) : nil }
        guard let others else { return false }
        if real == others { return true }
        // Out of the worktree it is another place's file, which nobody looked at when the project was trusted.
        guard let top = resolved(top), real == top || real.hasPrefix(top + "/") else { return false }
        return compare(real, others, top, &room, depth)
    }
    private static func compare(_ path: String, _ other: String, _ top: String, _ room: inout Room, _ depth: Int) -> Bool? {
        guard depth < 24 else { return nil }
        guard let mine = kind(path) else { return nil }
        guard let theirs = kind(other) else { return false }
        guard mine == theirs else { return false }
        switch mine {
        case S_IFLNK:
            guard let says = target(path) else { return nil }
            return says == target(other) ? leads(path, other, top, &room, depth + 1) : false
        case S_IFREG:
            room.files -= 1
            guard let a = try? Data(contentsOf: URL(fileURLWithPath: path)), let b = try? Data(contentsOf: URL(fileURLWithPath: other)) else { return nil }
            room.bytes -= a.count
            guard room.files >= 0, room.bytes >= 0 else { return nil }
            return a == b
        case S_IFDIR:
            guard let names = try? fm.contentsOfDirectory(atPath: path) else { return nil }
            for name in names {
                let found = compare(path + "/" + name, other + "/" + name, top, &room, depth + 1)
                if found != true { return found }
            }
            return true
        default: return nil
        }
    }
    private static func kind(_ path: String) -> mode_t? {
        var info = stat()
        return lstat(path, &info) == 0 ? info.st_mode & S_IFMT : nil
    }
    private static func resolved(_ path: String) -> String? {
        realpath(path, nil).map { defer { free($0) }; return String(cString: $0) }
    }
    private static func target(_ path: String) -> String? { try? fm.destinationOfSymbolicLink(atPath: path) }
}
