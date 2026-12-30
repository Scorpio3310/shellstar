import Darwin
import Foundation

// Files from elsewhere for a chat that is kept to its folder (Keep to This Folder): its harness can't read what the person
// adds from the Desktop. So a file is copied to where the harness can, as its message goes, and the harness is told of the
// copy; the person's own is only read. A picture that goes inside the message needs none. A chat without a project gets
// the copy in its folder, and says so. A project's folder is the person's, and no place for copies: they go aside, into the
// app's own folder (ChatCopies.swift), and the composer says before the message goes that it is a copy that goes.

/// What a kept chat can read, and where copies of what it can't go (`ChatModeHost.keptTo`).
struct KeptFiles: Equatable, Sendable {
    /// The folders it can read.
    var readable: [String]
    /// The folder for copies, one of them or in one, which is there.
    var into: String
    /// The conversation says which name a copy has: the person finds it there.
    var tells = true
    /// The folder for copies is the app's, and not the chat's. It is made when the first copy goes there, only the person's
    /// own account can read what is in it, and the chat can't write there.
    var aside = false

    /// Whether a file is somewhere the chat can't read.
    func shuts(_ path: String) -> Bool {
        let real = ChatChanges.resolved(path)
        return !readable.contains { ChatChanges.within(real, ChatChanges.resolved($0)) }
    }
    /// Whether it only looks as if a file lay in a folder of the chat's: a link there leads out of it. The chat could have put
    /// it there, to be handed what it can't read under a name that the person takes for the project's.
    func planted(_ path: String) -> Bool {
        let path = ChatChanges.plain(path)
        return shuts(path) && readable.contains { ChatChanges.within(path, ChatChanges.plain($0)) || ChatChanges.within(path, ChatChanges.resolved($0)) }
    }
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

    /// Why a file of the person's is not opened.
    enum Shut: Error { case key, gone, folder, unreadable }
    /// Opens a file of the person's to read, wherever it is: a plain file, and never one of keys, whatever a link says by the
    /// time it is opened.
    static func open(_ path: String) throws(Shut) -> Int32 {
        guard !Fence.isKey(path) else { throw .key }
        let source = Darwin.open(path, O_RDONLY | O_NONBLOCK | O_CLOEXEC)
        guard source >= 0 else { throw errno == ENOENT ? .gone : .unreadable }
        var info = stat(), name = [CChar](repeating: 0, count: Int(MAXPATHLEN)), why: Shut?
        // Asked again of the file that is open: a link may lead elsewhere by now.
        if fstat(source, &info) != 0 || fcntl(source, F_GETPATH, &name) != 0 { why = .unreadable }
        else if Fence.isKey(place(name)) { why = .key }
        else if info.st_mode & S_IFMT == S_IFDIR { why = .folder }
        else if info.st_mode & S_IFMT != S_IFREG { why = .unreadable }
        if let why { close(source); throw why }
        return source
    }
    private static func place(_ name: [CChar]) -> String { String(decoding: name.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }, as: UTF8.self) }

    /// Copies a file into the folder, under its own name or, where that is taken, one of its own. `known`: the copy an
    /// earlier message had of it, which goes again while neither file has changed since. `aside`: the folder is the app's
    /// (`KeptFiles.aside`). `inside`: the folder that the file must lie in, whatever a link says by the time it is opened.
    static func bring(_ path: String, named wanted: String, into folder: String, known: Copy? = nil, aside: Bool = false, inside: String? = nil) throws(Refusal) -> Copy {
        // The fence keeps the keys shut even inside a folder that a chat may read, and a copy would open them. The path of one
        // may come from the conversation, which the chat writes: a message with it, written again, would hand it over.
        let source: Int32
        do throws(Shut) { source = try open(path) } catch {
            let why = switch error {
            case .key: "\(wanted) is where keys are kept, and a chat that is kept to its folder never reads those."
            case .gone: "\(wanted) is no longer there."
            case .folder: shut(wanted, aside: aside)
            case .unreadable: "Can't read \(wanted)."
            }
            throw Refusal(words: why)
        }
        defer { close(source) }
        var info = stat(), name = [CChar](repeating: 0, count: Int(MAXPATHLEN))
        guard fstat(source, &info) == 0, fcntl(source, F_GETPATH, &name) == 0 else { throw Refusal(words: "Can't read \(wanted).") }
        if let inside, !Fence.within(Fence.real(place(name)), Fence.real(inside)) { throw Refusal(words: planted(wanted)) }
        let original = Stamp(info)
        if let known, known.original == original, lstat(known.path, &info) == 0, info.st_mode & S_IFMT == S_IFREG, Stamp(info) == known.copy { return known }

        func failed(_ code: Int32) -> Refusal {
            Refusal(words: "\(wanted) could not be copied " + (aside ? "for this chat. " : "into this chat's folder. ") + LooseChats.words(code, folder))
        }
        if aside { do { try ChatCopies.make(folder) } catch { throw failed((error as NSError).domain == NSPOSIXErrorDomain ? Int32((error as NSError).code) : EACCES) } }
        let root = Darwin.open(folder, O_RDONLY | O_DIRECTORY | O_CLOEXEC)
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
            fchmod(made, aside ? 0o600 : 0o644)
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

    /// Why a folder from elsewhere does not go.
    static func shut(_ name: String, aside: Bool) -> String {
        aside ? "\(name) is a folder outside this project, and the chat can't read it. Allow it under Keep to This Folder, or add the files it needs."
            : "\(name) is a folder, and this chat can read only its own. Open it as a project instead."
    }
    /// Why a link in the chat's folder that leads out of it does not go.
    static func planted(_ name: String) -> String { "\(name) is a link that leads out of this chat's folder. Add the file it leads to." }
    /// What of a message can't go to a kept chat, and why, before it does: whole folders from elsewhere, and links that lead out.
    static func shut(_ urls: [URL], for kept: KeptFiles?) -> (refused: Set<URL>, words: [String]) {
        guard let kept else { return ([], []) }
        var refused: Set<URL> = [], words: [String] = []
        for url in urls {
            var directory: ObjCBool = false
            let why = kept.planted(url.path) ? planted(url.lastPathComponent)
                : fm.fileExists(atPath: url.path, isDirectory: &directory) && directory.boolValue && kept.shuts(url.path) ? shut(url.lastPathComponent, aside: kept.aside) : nil
            if let why { refused.insert(url); words.append(why) }
        }
        return (refused, words)
    }
    /// What the composer says of files that go as copies, before they do. A copy in the chat's own folder is told of by its
    /// name there, once it is made.
    static func ahead(_ names: [String]) -> String? {
        switch names.count {
        case 0: nil
        case 1: "\(names[0]) goes as a copy: the chat can't change your file."
        default: "\(names.count) files go as copies: the chat can't change yours."
        }
    }

    /// Files dropped on a chat's terminal, as their paths can be typed for a harness that is kept to its folder, and what the
    /// window says of them. `known`: the copies made before, by the files' own paths.
    @concurrent static func given(_ urls: [URL], for kept: KeptFiles, known: [String: Copy]) async -> (urls: [URL], copies: [String: Copy], words: String?) {
        var given: [URL] = [], made: [String: Copy] = [:], names: [(name: String, copy: String)] = []
        var (refused, why) = shut(urls, for: kept)
        for url in urls where !refused.contains(url) {
            guard url.isFileURL, kept.shuts(url.path) else { given.append(url); continue }
            do throws(Refusal) {
                let copy = try bring(url.path, named: url.lastPathComponent, into: kept.into, known: known[url.path], aside: kept.aside)
                given.append(URL(fileURLWithPath: copy.path))
                made[url.path] = copy
                names.append((url.lastPathComponent, copy.name))
            } catch { refused.insert(url); why.append(error.words) }
        }
        let said = why + [names.isEmpty ? nil : kept.aside ? ahead(names.map(\.name)) : words(names)].compactMap { $0 }
        return (given, made, said.isEmpty ? nil : said.joined(separator: " "))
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
    /// A link that leads out of the project goes to no harness. Said before the words leave the field, also where the message will wait; it is
    /// looked at again as it goes (`brought`), as a link can be put there meanwhile.
    func barred(_ attachments: [ChatAttachment]) throws {
        guard let kept = keptTo(), let one = attachments.first(where: { !$0.path.isEmpty && kept.planted($0.path) }) else { return }
        throw LooseFiles.Refusal(words: LooseFiles.planted((one.path as NSString).lastPathComponent))
    }
    /// A message's attachments as the harness can read them. In a kept chat a file from elsewhere is copied to where the
    /// harness can, and goes by its name there; so is a picture that the harness opens itself, as Codex does each, and any
    /// harness one whose model can't see it. The rest go as they are. `opened`: the harness opens every picture itself, as in
    /// its terminal.
    func brought(_ attachments: [ChatAttachment], opened: Bool = false) async throws -> [ChatAttachment] {
        guard let kept = keptTo() else { return attachments }
        var given = attachments, told: [(name: String, copy: String)] = []
        for index in given.indices {
            let one = given[index]
            // A picture that goes in the message is opened by the app, which can read what the link leads to.
            if !one.path.isEmpty, kept.planted(one.path) { throw LooseFiles.Refusal(words: LooseFiles.planted((one.path as NSString).lastPathComponent)) }
            guard needsCopy(one, kept, opened: opened) else { continue }
            // A pasted picture has a made-up name on the disk, and one that says what it is in the message.
            let file = (one.path as NSString).lastPathComponent, kind = (file as NSString).pathExtension
            let name = one.kind == .file || one.name == nil ? file
                : ((one.name! as NSString).pathExtension.isEmpty ? one.name! : (one.name! as NSString).deletingPathExtension) + (kind.isEmpty ? "" : "." + kind)
            let path = one.path, known = copies[path]
            let copy = try await Task.detached { try LooseFiles.bring(path, named: name, into: kept.into, known: known, aside: kept.aside) }.value
            given[index].path = copy.path
            if copy != known {
                copies[path] = copy
                told.append((name, copy.name))
            }
        }
        if kept.tells, !told.isEmpty { toldOf = (toldOf ?? []) + told }
        return given
    }
    /// These open a picture themselves, also where it comes with the message: Codex by its path, and Copilot CLI 1.0.129 by
    /// the address beside its bytes. Where that is shut to it, it says to the model that there is one, and sends none (VM).
    static let opensPictures: Set<String> = ["codex", "copilot"]
    /// Whether the harness opens an attachment itself, from a place that is shut to it.
    private func needsCopy(_ one: ChatAttachment, _ kept: KeptFiles, opened: Bool = false) -> Bool {
        !one.path.isEmpty && (one.kind == .file || opened || sight == .blind || Self.opensPictures.contains(harness)) && kept.shuts(one.path)
    }
    /// What the composer says, before the message goes, of the person's files that go as copies. A picture that was pasted, or
    /// made smaller, is the app's own already.
    var copying: String? {
        guard !attachments.isEmpty, let kept = keptTo(), kept.aside else { return nil }
        let own = ChatAttachments.folder.path
        return LooseFiles.ahead(attachments.filter { needsCopy($0, kept) && !ChatChanges.within($0.path, own) }.map(\.title))
    }
}
