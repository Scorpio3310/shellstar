import Darwin
import Foundation
import Synchronization

// Chats without a project. The app keeps one folder for them, Chats, and it is a project like any other: the same list,
// page, harnesses and records. What is of its own is here: where the folder is and how it is made, what its first chat
// runs on, how a chat starts there without a question, and how one goes on in a project (the files it takes along, and
// the first message there). The views are in GoOnInProject.swift, the small window in QuickChatPanel.swift.
//
// The folder and everything in it is the person's work. Nothing here, and nothing elsewhere in the app, removes, sweeps
// or writes over a file in it.

/// The folder of the chats without a project, and what the first chat there runs on.
enum LooseChats {
    /// Names another folder for them: the checks' own, which never touch the person's.
    static let variable = "SHELLSTAR_CHATS_DIR"
    /// What the sidebar, the page and the small window call the folder.
    static let symbol = "bubble.left"

    /// `~/Library/Application Support/Shellstar/Chats`: in the backups, as it is the person's work, and the same for as
    /// long as the app runs. Its last part gives the project its name (`Project.name`).
    #if TESTING
    static var folder: String {
        let named = getenv(variable).map { String(cString: $0) }
        // Looked at once: every row of a sidebar asks.
        if let named, fit.withLock({ $0.contains(named) }) { return place(named) }
        if let why = unfit(named) {
            // Not a crash, which would leave a report on the Mac the checks run on.
            fflush(stdout)
            fputs("FAILED: \(why)\n", stderr)
            exit(1)
        }
        if let named { fit.withLock { _ = $0.insert(named) } }
        return place(named)
    }
    private static let fit = Mutex<Set<String>>([])
    /// Why the checks may not use this folder: none is named, or it is the person's, or holds it, or lies in it.
    static func unfit(_ named: String?, homes: [String] = [home, account]) -> String? {
        guard let named, named.hasPrefix("/") else { return "a check asked for the folder of the chats without \(variable)" }
        let folder = ChatChanges.resolved(named)
        for home in homes {
            let real = ChatChanges.resolved(place(nil, home: home))
            if ChatChanges.within(folder, real) || ChatChanges.within(real, folder) { return "\(variable) names the person's own folder of chats" }
        }
        return nil
    }
    private static let account = getpwuid(getuid()).map { String(cString: $0.pointee.pw_dir) } ?? NSHomeDirectory()
    #else
    static let folder = place(env[variable])
    #endif

    /// The folder that `named` names, a whole path, else the usual one.
    static func place(_ named: String?, home: String = home) -> String {
        guard var named, named.hasPrefix("/") else { return home + "/Library/Application Support/Shellstar/Chats" }
        while named.count > 1, named.hasSuffix("/") { named.removeLast() }
        return named
    }

    /// Whether a project's folder is the one for chats without a project, also by a path with a link in it. A folder in
    /// it is a project of its own.
    static func `is`(_ path: String) -> Bool {
        let folder = folder
        if path == folder { return true }
        // Most projects are told apart by their names, without asking the disk.
        guard (path as NSString).lastPathComponent.caseInsensitiveCompare((folder as NSString).lastPathComponent) == .orderedSame else { return false }
        return ChatChanges.resolved(path) == ChatChanges.resolved(folder)
    }

    // MARK: Making it

    /// The folder could not be made.
    struct Refusal: LocalizedError, Equatable, Sendable {
        /// A sentence: "The disk is full."
        var reason: String
        static let title = "Could not make the folder for chats"
        var errorDescription: String? { Self.title + ". " + reason }
    }

    /// Makes the folder when it is not there, for the person alone (0700), and the ones above it that are missing. Asked
    /// before every start: a folder deleted meanwhile is made again. One that is there stays as it is, its mode too.
    @discardableResult
    static func prepare(_ folder: String = LooseChats.folder) throws(Refusal) -> String {
        var missing: [String] = [], path = folder
        while true {
            var info = stat()
            if stat(path, &info) == 0 {
                guard info.st_mode & S_IFMT == S_IFDIR else { throw Refusal(reason: "A file is in its place: \(shortened(path)).") }
                break
            }
            let code = errno
            guard code == ENOENT else { throw Refusal(reason: words(code, path)) }
            // Such as one to a disk that is not connected. Another folder in its place would hide the chats there.
            if lstat(path, &info) == 0 { throw Refusal(reason: "\(shortened(path)) is a link to a folder that isn't there.") }
            missing.append(path)
            path = (path as NSString).deletingLastPathComponent
        }
        for path in missing.reversed() where mkdir(path, 0o700) != 0 {
            let code = errno
            if code != EEXIST { throw Refusal(reason: words(code, (path as NSString).deletingLastPathComponent)) }
        }
        guard access(folder, R_OK | W_OK | X_OK) == 0 else { throw Refusal(reason: words(errno, folder)) }
        return folder
    }

    /// What went wrong at a place, as a sentence.
    static func words(_ code: Int32, _ place: String) -> String {
        switch code {
        case ENOSPC, EDQUOT: return "The disk is full."
        case EACCES, EPERM: return "\(appName) may not write in \(shortened(place))."
        case EROFS: return "The disk can only be read."
        default:
            let text = String(cString: strerror(code))
            return text.prefix(1).uppercased() + text.dropFirst() + "."
        }
    }

    // MARK: What the first chat runs on

    /// The harness of the first chat here: Pi when it is installed and runs on the engine, as it sends the model the
    /// least before the first question, else the one used last. `last`: the harnesses used, the newest first. `limit`: the
    /// longest context window among the engine's models. Nil when none can start. From then on it is the row's choice.
    static func harness(of all: [Harness], last: [String], limit: Int? = nil) -> String? {
        let able = all.filter { harness in
            guard harness.usable else { return false }
            guard let floor = harness.minimum, let limit else { return true }
            return limit >= floor
        }
        let viewed = able.filter { ChatSurface.begins($0.id) }
        if viewed.contains(where: { $0.id == "pi" }) { return "pi" }
        if let used = last.first(where: { id in able.contains { $0.id == id } }) { return used }
        return (viewed.first ?? able.first)?.id
    }

    /// The model of the first chat here, so that no question comes before the first answer: the one used last, else one
    /// that is loaded, else the first that fits in memory. Never one that runs on another computer: a chat goes there only
    /// when the person chooses it. `last`: the models used, the newest first. Nil when the person has to choose.
    static func model(in catalog: Catalog, last: [String]) -> Model? {
        let own = catalog.models.filter { !$0.blocked && !$0.cloud }
        for id in last { if let used = catalog.model(id), own.contains(where: { $0.id == used.id }) { return used } }
        let fitting = own.filter(catalog.fits)
        return fitting.first(where: \.loaded) ?? fitting.first ?? own.first
    }

    /// Whether Just Chat can start: the engine, the harness and the models of the welcome screen are there.
    static func ready(_ requirements: [Requirement]) -> Bool {
        [.server, .harness, .models].allSatisfy { kind in requirements.contains { $0.kind == kind && $0.met } }
    }
    /// What the welcome screen says beside Just Chat while it is off for want of a model. Nil where another row says it.
    static func need(_ requirements: [Requirement]) -> String? {
        requirements.contains { $0.kind == .models && !$0.met } ? "Choose a model first." : nil
    }

    /// A model's name without its variant, for a line with little room: "Qwen4-35B" of "Qwen4-35B-A3B-oQ6e-mtp". A name
    /// without a size stays whole, but for the folder before it.
    static func short(_ model: String) -> String {
        let name = String(model.split(separator: "/").last ?? "")
        guard let size = name.range(of: #"^.*?[-_:]\d+(\.\d+)?[bB](?=$|[-_:.])"#, options: .regularExpression) else { return name }
        return String(name[size])
    }

    /// What is asked about a folder before a harness starts in it (`ChatFolderTrust.needed`), here. Claude Code, Codex and
    /// Copilot CLI ask about every folder they don't know, also an empty one. This one the app made itself, so it is asked
    /// about only once something in it can run, as in any folder: a chat may have put it there.
    static func asked(_ trust: ChatFolderTrust?, in folder: String) -> ChatFolderTrust? {
        guard let trust, trust.found.isEmpty, `is`(folder) else { return trust }
        return nil
    }

    // MARK: Going on in a project

    /// The files of a chat that can go along: what it changed in its folder and has not deleted, by their paths in it.
    /// One outside the folder is not the chats', and stays out.
    static func files(_ changes: [DiffModel], in folder: String) -> [GoOnFile] {
        var files: [GoOnFile] = []
        for change in changes where !change.deleted {
            guard let name = name(of: change.path, in: folder), printable(name), !files.contains(where: { $0.name == name }) else { continue }
            files.append(GoOnFile(name: name, added: change.added, removed: change.removed))
        }
        return files
    }
    private static func isFolder(_ path: String) -> Bool {
        var directory: ObjCBool = false
        return fm.fileExists(atPath: path, isDirectory: &directory) && directory.boolValue
    }
    /// A file's path in the folder. Nil for one outside it.
    private static func name(of path: String, in folder: String) -> String? {
        let path = ChatChanges.plain(ChatChanges.absolute(path, folder: folder))
        for root in [ChatChanges.plain(folder), ChatChanges.resolved(folder)] where path.hasPrefix(root + "/") { return String(path.dropFirst(root.count + 1)) }
        return nil
    }
    /// The files that the person gave the chat with their messages (`turns`), the ones in its folder and those that stayed
    /// where they were. Of these only what was `sent` in this run of the app: a path from the harness's records may be the
    /// chat's own word. Without folders, elements of a page, and the pictures that the app keeps (in `kept`), as pasted ones.
    static func given(_ turns: [ChatTurn], sent: Set<String>, in folder: String, kept: String) -> [GoOnFile] {
        var files: [GoOnFile] = []
        for turn in turns {
            for item in turn.items where item.parent == nil {
                guard case .user(let message) = item.content else { continue }
                for one in message.attachments where one.kind != .element && !one.path.isEmpty && !isFolder(one.path) {
                    let inside = name(of: one.path, in: folder)
                    guard inside != nil || sent.contains(turn.id) && !ChatChanges.within(one.path, kept) else { continue }
                    let name = inside ?? (one.path as NSString).lastPathComponent
                    guard printable(name), !files.contains(where: { $0.name == name }) else { continue }
                    files.append(GoOnFile(name: name, given: true, source: inside == nil ? one.path : nil))
                }
            }
        }
        return files
    }

    /// The first message of the chat that goes on in a project: what this one came to (`ChatSummary`), with a first
    /// sentence of its own, as the chat had no project and its context need not be full, and the files as they are there.
    static func summary(turns: [ChatTurn], plan: [ChatTodo]?, title: String, harness: String, copied: [String], left: [String]) -> String {
        let name = title.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        var files: [String] = []
        if !copied.isEmpty { files.append("Its files, copied into this folder: \(ChatSummary.list(copied)).") }
        // Said, as a file of the same name here is another one.
        if !left.isEmpty { files.append("Not copied: \(ChatSummary.list(left)).") }
        return ChatSummary.text(turns: turns, plan: plan, files: [], title: "", harness: harness,
                                opening: "This goes on from an earlier \(harness) chat without a project" + (name.isEmpty ? "" : ", “\(name)”") + ". What it came to:",
                                copied: files.isEmpty ? nil : files.joined(separator: "\n"))
    }
}

/// A file of a chat without a project, as the sheet lists it.
struct GoOnFile: Identifiable, Equatable, Sendable {
    /// Its path in the chats' folder.
    var name: String
    var added = 0
    var removed = 0
    /// The person gave it, with a message.
    var given = false
    /// Where it is, when that is not the chats' folder.
    var source: String? = nil
    var id: String { name }

    static func sources(_ files: [GoOnFile]) -> [String: String] {
        Dictionary(files.compactMap { file in file.source.map { (file.name, $0) } }) { first, _ in first }
    }
}

// MARK: - Copying

/// Copies files out of the chats' folder into a project, by their paths, which stay the same there.
///
/// Nothing of the person's is written over: each file is made anew where nothing has its name, and one whose name is
/// taken stays out. Links are not followed, on the way to a file nor at its end, in the chats' folder nor in the project:
/// every folder on the way is opened from the one above it. So nothing is read from outside the one, and nothing written
/// outside the other. When one can't be copied, as with a full disk, those this call made are taken back.
enum LooseCopy {
    /// Why a file is left out.
    enum Left: Error, Equatable, Sendable {
        /// The project has something with this name.
        case taken
        /// A folder on its way is a link or a file in the project, by its name.
        case blocked(String)
        /// The chats' folder has it no more.
        case gone
        /// It, or a folder on its way, is a link.
        case link
        /// A harness, git or a shell runs it, or what it names, in a project the person trusts already.
        case runs
        /// It is no file that can be read.
        case unreadable
        /// Keys are kept there.
        case key
    }
    struct Fault: LocalizedError, Equatable, Sendable {
        var reason: String
        var errorDescription: String? { reason }
    }
    struct Outcome: Equatable, Sendable {
        var copied: [String] = []
        var left: [String: Left] = [:]
    }

    /// What of these would be left out of a copy now, without copying. `given`: where those are that the person gave and that
    /// are not in the chats' folder, by their names.
    static func look(_ names: [String], from: String, to: String, given: [String: String] = [:]) -> [String: Left] {
        guard let source = root(from) else { return Dictionary(names.map { ($0, .gone) }) { first, _ in first } }
        defer { close(source) }
        let target = root(to)
        defer { if let target { close(target) } }
        var left: [String: Left] = [:]
        for name in names {
            guard let parts = parts(name) else { left[name] = .unreadable; continue }
            if runs(parts) { left[name] = .runs; continue }
            switch given[name].map(opened) ?? open(parts, in: source) {
            case .failure(let why): left[name] = why
            case .success(let file):
                close(file)
                if let target { left[name] = occupied(parts, in: target) }
            }
        }
        return left
    }

    /// Copies the files, each into a folder of the same name, made when it is missing. Throws when the project can't
    /// take one, with nothing of this call left there. `meanwhile` is called for each file once nothing was in its way and
    /// before it is made: the checks put something there then, as another program may.
    static func copy(_ names: [String], from: String, to: String, given: [String: String] = [:], meanwhile: (String) -> Void = { _ in }) throws(Fault) -> Outcome {
        guard !names.isEmpty else { return Outcome() }
        guard let source = root(from) else { throw Fault(reason: "The chats' folder isn't there any more.") }
        defer { close(source) }
        guard let target = root(to) else { throw Fault(reason: LooseChats.words(errno, to)) }
        defer { close(target) }
        guard !same(source, target) else { throw Fault(reason: "This is the folder the chat is in. Choose another.") }
        var outcome = Outcome(), made: [Made] = []
        for name in names {
            guard let parts = parts(name) else { outcome.left[name] = .unreadable; continue }
            if runs(parts) { outcome.left[name] = .runs; continue }
            let file: Int32
            switch given[name].map(opened) ?? open(parts, in: source) {
            case .failure(let why): outcome.left[name] = why; continue
            case .success(let found): file = found
            }
            defer { close(file) }
            do {
                if let why = try put(file, parts, in: target, made: &made, meanwhile: { meanwhile(name) }) { outcome.left[name] = why } else { outcome.copied.append(name) }
            } catch {
                undo(made, in: target)
                throw Fault(reason: LooseChats.words(error.code, to))
            }
        }
        return outcome
    }

    // MARK: Names

    /// A path's parts. Nil for one that is empty, whole, or goes up.
    static func parts(_ name: String) -> [String]? {
        guard printable(name), !name.hasPrefix("/") else { return nil }
        let parts = name.split(separator: "/", omittingEmptySubsequences: false).map(String.init)
        return parts.contains { $0.isEmpty || $0 == "." || $0 == ".." } ? nil : parts
    }
    /// Files that a harness, git or a shell runs as it starts in a folder, or whose words it runs. The Chat view asks
    /// before a harness starts in a folder that brings any (`ChatFolderTrust`), but not again in a project that is trusted
    /// already: a copy would go around that question. So a file in a hidden folder is left out, where git's hooks and the
    /// harnesses' settings are, and so are the few that lie open.
    static func runs(_ parts: [String]) -> Bool {
        if parts.dropLast().contains(where: { $0.hasPrefix(".") }) { return true }
        return parts.last.map { lying.contains($0.lowercased()) } ?? false
    }
    private static let lying: Set<String> = {
        let named = ChatFolderTrust.asked.flatMap(ChatFolderTrust.names).filter { !$0.contains("/") }
        return Set(named.map { $0.lowercased() }).union([".git", ".envrc"])
    }()

    // MARK: The disk

    /// What this call made in the project: a folder or a file, and which one it is there.
    private struct Made {
        var parts: [String]
        var folder: Bool
        var device: dev_t
        var number: ino_t
    }
    private struct Failed: Error { var code: Int32 }

    /// A project's folder itself may be reached by a link, as the person gave it.
    private static func root(_ path: String) -> Int32? {
        let found = Darwin.open(path, O_RDONLY | O_DIRECTORY | O_CLOEXEC)
        return found >= 0 ? found : nil
    }
    private static func same(_ a: Int32, _ b: Int32) -> Bool {
        var one = stat(), two = stat()
        return fstat(a, &one) == 0 && fstat(b, &two) == 0 && one.st_dev == two.st_dev && one.st_ino == two.st_ino
    }
    /// The folder `name` in the folder `above`, itself and not what a link of that name points to.
    private static func enter(_ name: String, in above: Int32) -> Int32 {
        openat(above, name, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
    }
    /// The folder a file is in, from `root` down. Nil when one on the way is not there, or is a link or a file, with
    /// `errno` and its name.
    private static func parent(_ parts: [String], in root: Int32) -> (folder: Int32?, stopped: String, code: Int32) {
        var here = dup(root)
        guard here >= 0 else { return (nil, "", errno) }
        for name in parts.dropLast() {
            let next = enter(name, in: here), code = errno
            close(here)
            guard next >= 0 else { return (nil, name, code) }
            here = next
        }
        return (here, "", 0)
    }

    /// Opens a plain file to read, no link followed.
    private static func open(_ parts: [String], in root: Int32) -> Result<Int32, Left> {
        let way = parent(parts, in: root)
        guard let folder = way.folder else { return .failure(way.code == ENOENT ? .gone : way.code == ENOTDIR || way.code == ELOOP ? .link : .unreadable) }
        defer { close(folder) }
        // Without waiting: a pipe with this name would hold the app until someone writes into it.
        let file = openat(folder, parts[parts.count - 1], O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC)
        guard file >= 0 else { return .failure(errno == ENOENT ? .gone : errno == ELOOP ? .link : .unreadable) }
        var info = stat()
        guard fstat(file, &info) == 0, info.st_mode & S_IFMT == S_IFREG else { close(file); return .failure(.unreadable) }
        return .success(file)
    }

    /// Opens a file of the person's, wherever it is, by the rules of a file that goes with a message (`LooseFiles.open`): none
    /// under a name that a harness, git or a shell would run or take for instructions, and never a key.
    private static func opened(_ path: String) -> Result<Int32, Left> {
        let name = (path as NSString).lastPathComponent
        guard LooseFiles.names(name).first == name else { return .failure(.runs) }
        do throws(LooseFiles.Shut) { return .success(try LooseFiles.open(path)) } catch {
            switch error {
            case .key: return .failure(.key)
            case .gone: return .failure(.gone)
            case .folder, .unreadable: return .failure(.unreadable)
            }
        }
    }

    /// What in the project is in a file's way. A name counts as the disk counts it, whatever its case, and so does a link
    /// that points nowhere.
    private static func occupied(_ parts: [String], in root: Int32) -> Left? {
        let way = parent(parts, in: root)
        guard let folder = way.folder else { return way.code == ENOENT ? nil : .blocked(way.stopped) }
        defer { close(folder) }
        var info = stat()
        return fstatat(folder, parts[parts.count - 1], &info, AT_SYMLINK_NOFOLLOW) == 0 ? .taken : nil
    }

    /// Writes a file into the project, where nothing has its name. The answer is what was in its way, if anything was.
    private static func put(_ file: Int32, _ parts: [String], in root: Int32, made: inout [Made], meanwhile: () -> Void) throws(Failed) -> Left? {
        // Asked first, so that no folder is made for a file that stays out.
        if let why = occupied(parts, in: root) { return why }
        meanwhile()
        var here = dup(root)
        guard here >= 0 else { throw Failed(code: errno) }
        defer { close(here) }
        for (index, name) in parts.dropLast().enumerated() {
            if mkdirat(here, name, 0o755) == 0 {
                let next = enter(name, in: here)
                guard next >= 0 else { throw Failed(code: errno) }
                // As a folder made there in Finder is: the app itself makes files for the person alone (`umask`).
                fchmod(next, 0o755)
                note(next, Array(parts.prefix(index + 1)), folder: true, &made)
                close(here)
                here = next
                continue
            }
            guard errno == EEXIST else { throw Failed(code: errno) }
            let next = enter(name, in: here)
            guard next >= 0 else { return .blocked(name) }
            close(here)
            here = next
        }
        let copy = openat(here, parts[parts.count - 1], O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC, 0o600)
        guard copy >= 0 else {
            if errno == EEXIST { return .taken }
            throw Failed(code: errno)
        }
        note(copy, parts, folder: false, &made)
        var info = stat()
        let runs = fstat(file, &info) == 0 && info.st_mode & 0o111 != 0
        // That a file came from the internet stays with it, where the disk can keep that.
        fcopyfile(file, copy, nil, copyfile_flags_t(COPYFILE_XATTR))
        guard fcopyfile(file, copy, nil, copyfile_flags_t(COPYFILE_DATA)) == 0, fchmod(copy, runs ? 0o755 : 0o644) == 0 else {
            let code = errno
            close(copy)
            throw Failed(code: code)
        }
        // A disk on the network may say only now that it is full.
        guard close(copy) == 0 else { throw Failed(code: errno) }
        return nil
    }
    private static func note(_ opened: Int32, _ parts: [String], folder: Bool, _ made: inout [Made]) {
        var info = stat()
        guard fstat(opened, &info) == 0 else { return }
        made.append(Made(parts: parts, folder: folder, device: info.st_dev, number: info.st_ino))
    }
    /// Takes back what this call made, the newest first: only the very file or folder it made, and a folder only when
    /// nothing else is in it.
    private static func undo(_ made: [Made], in root: Int32) {
        for item in made.reversed() {
            guard let folder = parent(item.parts, in: root).folder else { continue }
            defer { close(folder) }
            var info = stat()
            let name = item.parts[item.parts.count - 1]
            guard fstatat(folder, name, &info, AT_SYMLINK_NOFOLLOW) == 0, info.st_dev == item.device, info.st_ino == item.number else { continue }
            unlinkat(folder, name, item.folder ? AT_REMOVEDIR : 0)
        }
    }
}

extension LooseCopy.Left {
    /// Why the file stays out, under its name in the sheet. `project`: the project's name.
    func words(_ project: String) -> String {
        switch self {
        case .taken: "\(project) has one already, so this one is not copied"
        case .blocked(let name): "\(name) is a link or a file in \(project), so this one is not copied"
        case .gone: "It isn't there any more"
        case .link: "It is a link, so it is not copied"
        case .runs: "It can run commands in a project, so it is not copied"
        case .unreadable: "It can't be read, so it is not copied"
        case .key: "Keys are kept there, so it is not copied"
        }
    }
}
