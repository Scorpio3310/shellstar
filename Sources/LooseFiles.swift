import Darwin
import Foundation

// Files from elsewhere for a chat that is kept to its folder (Keep to This Folder): its harness can't read what the person
// adds from the Desktop. So a file is copied to where the harness can, as its message goes, and the harness is told of the
// copy; the person's own is only read. A picture that goes inside the message needs none. A chat without a project gets
// the copy in its folder, and says so. A project's folder is the person's, and no place for copies.

/// What a kept chat can read, and where copies of what it can't go (`ChatModeHost.keptTo`).
struct KeptFiles: Equatable, Sendable {
    /// The folders it can read.
    var readable: [String]
    /// The folder for copies, one of them or in one, which is there.
    var into: String
    /// The conversation says which name a copy has: the person finds it there.
    var tells = true
}

enum LooseFiles {
    /// Which file it is and what it was like, to know it again.
    struct Stamp: Equatable, Sendable {
        var device: dev_t
        var number: ino_t
        var size: off_t
        var seconds: Int, nanoseconds: Int

        init(_ info: stat) {
            device = info.st_dev
            number = info.st_ino
            size = info.st_size
            seconds = info.st_mtimespec.tv_sec
            nanoseconds = info.st_mtimespec.tv_nsec
        }
    }
    /// A copy that was made, with what both files were like then.
    struct Copy: Equatable, Sendable {
        var path: String
        var original: Stamp
        var copy: Stamp
        var name: String { (path as NSString).lastPathComponent }
    }
    struct Refusal: LocalizedError, Equatable, Sendable {
        var words: String
        var errorDescription: String? { words }
    }

    /// Copies a file into the folder, under its own name or, where that is taken, one of its own. `known`: the copy an
    /// earlier message had of it, which goes again while neither file has changed since.
    static func bring(_ path: String, named wanted: String, into folder: String, known: Copy? = nil) throws(Refusal) -> Copy {
        let source = open(path, O_RDONLY | O_NONBLOCK | O_CLOEXEC)
        guard source >= 0 else { throw Refusal(words: errno == ENOENT ? "\(wanted) is no longer there." : "Can't read \(wanted).") }
        defer { close(source) }
        var info = stat()
        guard fstat(source, &info) == 0 else { throw Refusal(words: "Can't read \(wanted).") }
        if info.st_mode & S_IFMT == S_IFDIR {
            throw Refusal(words: "\(wanted) is a folder, and this chat can read only its own. Open it as a project instead.")
        }
        guard info.st_mode & S_IFMT == S_IFREG else { throw Refusal(words: "Can't read \(wanted).") }
        let original = Stamp(info)
        if let known, known.original == original, lstat(known.path, &info) == 0, info.st_mode & S_IFMT == S_IFREG, Stamp(info) == known.copy { return known }

        func failed(_ code: Int32) -> Refusal { Refusal(words: "\(wanted) could not be copied into this chat's folder. " + LooseChats.words(code, folder)) }
        let root = open(folder, O_RDONLY | O_DIRECTORY | O_CLOEXEC)
        guard root >= 0 else { throw failed(errno) }
        defer { close(root) }
        for name in names(wanted) {
            // On one disk the copy takes no room and no time, however large the file is. It is made whole or not at all,
            // and never where something has the name, a link neither.
            if fclonefileat(source, root, name, UInt32(CLONE_NOFOLLOW | CLONE_NOOWNERCOPY)) != 0 {
                if errno == EEXIST { continue }
                let code = write(source, name, in: root)
                if code == EEXIST { continue }
                if code != 0 { throw failed(code) }
            }
            let made = openat(root, name, O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC)
            guard made >= 0 else { throw failed(errno) }
            defer { close(made) }
            // A locked file would stay locked, and nobody could change or remove its copy.
            fchflags(made, 0)
            fchmod(made, 0o644)
            guard fstat(made, &info) == 0 else { throw failed(errno) }
            return Copy(path: folder + "/" + name, original: original, copy: Stamp(info))
        }
        throw failed(EEXIST)
    }

    /// Writes the copy byte by byte, for a file on another disk. The answer is why it could not, 0 when it did.
    private static func write(_ source: Int32, _ name: String, in root: Int32) -> Int32 {
        let copy = openat(root, name, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC, 0o600)
        guard copy >= 0 else { return errno }
        var info = stat()
        let known = fstat(copy, &info) == 0
        lseek(source, 0, SEEK_SET)
        var code: Int32 = fcopyfile(source, copy, nil, copyfile_flags_t(COPYFILE_DATA)) == 0 ? 0 : errno
        // That it came from the internet stays with it, where the disk can keep that.
        if code == 0 { fcopyfile(source, copy, nil, copyfile_flags_t(COPYFILE_XATTR)) }
        if close(copy) != 0, code == 0 { code = errno }
        // Half a file is taken back, if it is still the one made here.
        if code != 0, known {
            var now = stat()
            if fstatat(root, name, &now, AT_SYMLINK_NOFOLLOW) == 0, now.st_dev == info.st_dev, now.st_ino == info.st_ino { unlinkat(root, name, 0) }
        }
        return code
    }

    /// Files that every harness of a kind takes for instructions as soon as they lie in its folder.
    private static let instructions: Set<String> = ["agents.md", "agents.override.md", "claude.md", "claude.local.md", "hermes.md", "gemini.md", "qwen.md", "soul.md"]
    /// The names a copy may have, the best first: "beans.txt", "beans 2.txt", "beans 3.txt". Never a hidden one, which the
    /// person would not find in Finder, nor one that a harness, git or a shell would run or take for instructions there:
    /// the file was given to be read.
    static func names(_ wanted: String) -> [String] {
        var name = String(String.UnicodeScalarView(wanted.unicodeScalars.map { CharacterSet.controlCharacters.contains($0) || $0 == "/" || $0 == ":" ? "-" : $0 }))
        while name.hasPrefix(".") { name.removeFirst() }
        let kind = (name as NSString).pathExtension
        var stem = (name as NSString).deletingPathExtension
        // The disk takes names of 255 bytes, and the number needs some.
        while stem.utf8.count + kind.utf8.count > 230, !stem.isEmpty { stem.removeLast() }
        if stem.trimmingCharacters(in: .whitespaces).isEmpty { stem = "File" }
        return (1 ... 1000).map { (stem + ($0 == 1 ? "" : " \($0)")) + (kind.isEmpty ? "" : "." + kind) }
            .filter { !LooseCopy.runs([$0]) && !instructions.contains($0.lowercased()) }
    }

    /// What the conversation says of copies, once each: which name each has there.
    static func words(_ copies: [(name: String, copy: String)]) -> String {
        func said(_ one: (name: String, copy: String), _ word: String) -> String { one.name == one.copy ? one.name : "\(one.name)\(word) as “\(one.copy)”" }
        guard copies.count > 1 else {
            return copies.first.map { "\($0.name) was copied into this chat's folder" + ($0.name == $0.copy ? "." : " as “\($0.copy)”.") } ?? ""
        }
        return "Copied into this chat's folder: " + copies.map { said($0, "") }.joined(separator: ", ") + "."
    }
}

extension ChatSessionController {
    /// A message's attachments as the harness can read them. In a kept chat a file from elsewhere is copied to where the
    /// harness can, and goes by its name there; so is a picture that the harness opens itself, as Codex does each, and any
    /// harness one whose model can't see it. The rest go as they are.
    func brought(_ attachments: [ChatAttachment]) async throws -> [ChatAttachment] {
        guard let kept = keptTo() else { return attachments }
        let roots = kept.readable.map(ChatChanges.resolved)
        var given = attachments, told: [(name: String, copy: String)] = []
        for index in given.indices {
            let one = given[index]
            guard !one.path.isEmpty, one.kind == .file || sight == .blind || harness == "codex",
                  case let real = ChatChanges.resolved(one.path), !roots.contains(where: { ChatChanges.within(real, $0) }) else { continue }
            // A pasted picture has a made-up name on the disk, and one that says what it is in the message.
            let file = (one.path as NSString).lastPathComponent, kind = (file as NSString).pathExtension
            let name = one.kind == .file || one.name == nil ? file
                : ((one.name! as NSString).pathExtension.isEmpty ? one.name! : (one.name! as NSString).deletingPathExtension) + (kind.isEmpty ? "" : "." + kind)
            let path = one.path, folder = kept.into, known = copies[path]
            let copy = try await Task.detached { try LooseFiles.bring(path, named: name, into: folder, known: known) }.value
            given[index].path = copy.path
            if copy != known {
                copies[path] = copy
                told.append((name, copy.name))
            }
        }
        if kept.tells, !told.isEmpty { toldOf = (toldOf ?? []) + told }
        return given
    }
}
