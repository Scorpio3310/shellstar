import Foundation

// A repository inside the project has pictures of its own, in a store of its own beside the project's (`TurnUndo.portray`): so the
// files that a turn changed there are known one by one, with their lines, and Review can take them back. Undo leaves them.
//
// The person's repository itself is never written to, and nothing that it names is ever run: no hook, no filter, no monitor.

/// What a turn changed in one repository inside the project.
struct UndoInner: Codable, Equatable, Sendable {
    /// The repository's folder in the pictures, and as the person knows it, from the project's folder.
    var path: UndoPath
    var shown: String
    /// The outermost repository on the way to it, or itself: that one's store has it.
    var via: UndoPath
    /// The first few files, by their names in the project, and how many there are with how many lines.
    var files: [UndoFile] = []
    var count = 0
    var added = 0
    var removed = 0
}

/// The person's own repository at a folder inside the project. The first picture there begins with its list of files: what those
/// hold is here already and isn't copied, and what a file held before a turn is read here at the turn's end.
///
/// It is only read: the list as a file, and the contents by a git whose own repository is the app's. That one knows where these are
/// by its environment, and only for commands that write nothing. A git that writes takes contents it finds there for its own and
/// gives their files a new time.
struct UndoLender: Equatable, Sendable {
    let data: URL
    let objects: String

    /// `common` is what linked worktrees share.
    init?(_ data: URL, common: URL) {
        let objects = common.appendingPathComponent("objects").path
        var folder: ObjCBool = false
        guard fm.fileExists(atPath: objects, isDirectory: &folder), folder.boolValue, !objects.contains("\n") else { return nil }
        // One whose digests are of another kind has nothing that a picture can use.
        let settings = (try? String(contentsOf: common.appendingPathComponent("config"), encoding: .utf8))?.lowercased() ?? ""
        guard settings.range(of: #"objectformat\s*=\s*"?sha256"#, options: .regularExpression) == nil else { return nil }
        self.data = data
        self.objects = objects
    }
    /// The folder of contents as git reads it from `GIT_ALTERNATE_OBJECT_DIRECTORIES`, where a colon parts one from the next.
    var variable: String {
        guard objects.contains(":") || objects.hasPrefix("\"") else { return objects }
        return "\"" + objects.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"") + "\""
    }
    /// The list of files, with the ones it is split into where the person has git do that: by their names.
    func lists() -> [(name: String, data: Data)] {
        guard let index = try? Data(contentsOf: data.appendingPathComponent("index")) else { return [] }
        let shared = ((try? fm.contentsOfDirectory(atPath: data.path)) ?? []).filter { $0.hasPrefix("sharedindex.") }
        return [("index", index)] + shared.compactMap { name in (try? Data(contentsOf: data.appendingPathComponent(name))).map { (name, $0) } }
    }
}

extension UndoPath {
    /// A path in a repository, as the pictures around that have it.
    func inside(_ repository: UndoPath) -> UndoPath { UndoPath(repository.bytes + [0x2F] + bytes) }
    /// And the other way. Nil for one that isn't in it.
    func from(_ repository: UndoPath) -> UndoPath? { below(repository) ? UndoPath(bytes.dropFirst(repository.bytes.count + 1)) : nil }
}
