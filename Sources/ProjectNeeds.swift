import Darwin
import Foundation

/// What a project needs to be built and checked, and git leaves out: `node_modules` and its like. A copy of a project
/// without them checks nothing, so whoever makes one takes them along: a benchmark task of the person's own
/// (BenchOwn.swift), and a folder that a task runs in by itself.
///
/// - `find(in:)` says which of them a project has, and `size(of:in:)` how much each is, which takes a moment longer.
/// - `take(_:from:to:)` puts one into the copy and says what it left out. On the disk that the project is on, the copy
///   takes no room until something in it changes.
/// - `clone(_:to:)` is the same for any file or folder, whole and as it is.
///
/// Only names on the list are ever taken, only from the project's top, and never a link in a folder's place. Files whose
/// names say that they hold a secret stay behind (`secret(_:)`).
enum ProjectNeeds {
    /// The folders that a package manager fills and that work in another place too, in the order they are offered.
    static let names = ["node_modules", "bower_components", "vendor", "Pods", "Carthage", ".build", "deps"]
    /// Folders of the same kind that name their own place inside, and are of no use in another.
    static let placed = [".venv", "venv"]
    /// What of a folder works in another place, where not all of it does. What Swift has built names the folder it was
    /// built in, and the compiler refuses it elsewhere ("compiled with module cache path …"): only the packages it fetched go
    /// along, and it builds anew.
    static let parts = [".build": ["checkouts", "repositories", "artifacts", "workspace-state.json"]]

    enum Fault: LocalizedError, Equatable {
        /// Not a name on the list, or something else than a folder has it.
        case none(String)
        /// Something is there already. Nothing is ever written over.
        case taken(String)
        case copy(String, Int32)
        var errorDescription: String? {
            switch self {
            case .none(let name): "“\(name)” is not a folder that can be taken along."
            case .taken(let name): "The copy already has “\(name)”."
            case .copy(let name, let code): "Can't copy “\(name)”: \(String(cString: strerror(code)))."
            }
        }
    }

    // MARK: Which there are

    /// Those of the project's folders on the list that are not in its git, in the list's order. Without git, or in a
    /// folder that is no repository, every one that is there: nothing says that it is part of the project.
    @concurrent static func find(in project: String, git: String? = Git.tool()) async -> [String] {
        let there = names.filter { kind(project + "/" + $0) == .folder && (parts[$0] == nil || !packages($0, in: project).isEmpty) }
        guard !there.isEmpty, let git, Git.place(for: project) != nil else { return there }
        // It names the ones that git ignores and does not have. Nothing of the repository's own is run for it.
        let command = [git, "-c", "core.fsmonitor=false", "-c", "core.hooksPath=/dev/null", "check-ignore", "--"] + there
        let values = ["HOME": home, "PATH": "/usr/bin:/bin:/usr/sbin:/sbin", "GIT_TERMINAL_PROMPT": "0", "GIT_OPTIONAL_LOCKS": "0"]
        guard let result = await BenchProcess.run(command, environment: values, directory: project, patience: .seconds(20)),
              [0, 1].contains(result.ending.status), !result.ending.timedOut else { return [] }
        let ignored = Set(result.output.split(whereSeparator: \.isNewline).map(String.init))
        return there.filter(ignored.contains)
    }

    /// How many bytes the files in it have together, as far as they are taken along.
    @concurrent static func size(of name: String, in project: String) async -> Int64 {
        if let parts = parts[name] {
            var bytes: Int64 = 0
            for part in parts.map({ name + "/" + $0 }) {
                var info = stat()
                if kind(project + "/" + part) == .file { bytes += lstat(project + "/" + part, &info) == 0 ? Int64(info.st_size) : 0 }
                else { bytes += await size(of: part, in: project) }
            }
            return bytes
        }
        guard let items = fm.enumerator(atPath: project + "/" + name) else { return 0 }
        var bytes: Int64 = 0
        while items.nextObject() != nil {
            if Task.isCancelled { return bytes }
            if let found = items.fileAttributes, found[.type] as? FileAttributeType == .typeRegular { bytes += found[.size] as? Int64 ?? 0 }
        }
        return bytes
    }

    /// The packages that such a folder fetched, by their names. Without any there is nothing in it to take along.
    private static func packages(_ name: String, in project: String) -> [String] {
        ["checkouts", "artifacts"].flatMap { (try? fm.contentsOfDirectory(atPath: project + "/" + name + "/" + $0)) ?? [] }.filter { !$0.hasPrefix(".") }
    }

    /// Brings a folder that git leaves out from the project into a worktree of it. Why it could not, in a sentence.
    @concurrent static func bring(_ name: String, to worktree: String) async -> String? {
        let project = ProjectInstructions.owner(worktree)
        guard project != worktree else { return Fault.none(name).localizedDescription }
        do { try take(name, from: project, to: worktree) } catch { return error.localizedDescription }
        return nil
    }

    // MARK: Taking it along

    /// Puts one of the project's folders into the copy, at the same name. What stayed behind, by its path in the project:
    /// files whose names say that they hold a secret, and repositories inside it, whose settings may name one.
    @discardableResult
    static func take(_ name: String, from project: String, to copy: String) throws -> [String] {
        guard names.contains(name), kind(project + "/" + name) == .folder else { throw Fault.none(name) }
        let target = copy + "/" + name
        if let parts = parts[name] {
            guard kind(target) == .nothing else { throw Fault.taken(name) }
            guard mkdir(target, 0o755) == 0 else { throw Fault.copy(name, errno) }
            do {
                // Never a link in the place of one of them, as with the folder itself.
                for part in parts where [.file, .folder].contains(kind(project + "/" + name + "/" + part)) {
                    try clone(project + "/" + name + "/" + part, to: target + "/" + part)
                }
                try loosen(target)
            } catch {
                BenchSandbox.remove(URL(fileURLWithPath: target))
                throw error
            }
        } else { try clone(project + "/" + name, to: target) }
        // Swift's build folder holds the packages as repositories, and needs them to be some.
        return prune(target, above: name, repositories: name != ".build").map { name + "/" + $0 }
    }

    /// A package that Swift checked out has its history in `repositories` beside it, and names it by its whole path: without
    /// the old place git could read nothing of it. By the way from one to the other it holds wherever the copy goes.
    private static func loosen(_ build: String) throws {
        for name in (try? fm.contentsOfDirectory(atPath: build + "/checkouts")) ?? [] {
            let ways = ["", "/.git", "/.git/objects", "/.git/objects/info"].map { build + "/checkouts/" + name + $0 }, file = ways[3] + "/alternates"
            // Through no link: what lies behind one is not the copy's.
            guard ways.allSatisfy({ kind($0) == .folder }), kind(file) == .file, let text = try? String(contentsOfFile: file, encoding: .utf8) else { continue }
            let lines = text.split(separator: "\n").map { line -> String in
                let parts = line.split(separator: "/")
                guard line.hasPrefix("/"), parts.count > 2, parts[parts.count - 1] == "objects", parts[parts.count - 3] == "repositories",
                      kind(build + "/repositories/" + parts[parts.count - 2]) == .folder else { return String(line) }
                return "../../../../repositories/" + parts[parts.count - 2] + "/objects"
            }
            // It can't be written, as git made it: a new one takes its place.
            do { try (lines.joined(separator: "\n") + "\n").write(toFile: file, atomically: true, encoding: .utf8) } catch { throw Fault.copy(name, EACCES) }
        }
    }

    /// Removes every file under `folder` whose name, or a folder's above it, says that it holds a secret, and says which
    /// they were. `above`: the folder's own path in the project, where it is not the project itself.
    static func prune(_ folder: String, above: String = "", repositories: Bool = false) -> [String] {
        var found: [String] = []
        // From the folder that is taken on, as its own name says whether these are packages.
        let top = above.isEmpty ? "" : above + "/"
        walk(folder) { path, kind in
            let name = (path as NSString).lastPathComponent
            let gone = repositories && name.lowercased() == ".git" || (kind == .folder ? TurnUndo.named(name.lowercased()) : secret(top + path))
            if gone { found.append(path) }
            return !gone
        }
        for path in found { BenchSandbox.remove(URL(fileURLWithPath: folder + "/" + path)) }
        return found
    }

    /// Whether a file's path in the project says that it holds a secret: the one list is Undo's.
    static func secret(_ path: String) -> Bool { TurnUndo.secret(UndoPath(path)) }

    // MARK: Copies

    /// Goes through everything below a folder, by its path in it, and follows no link. `visit` says whether to go on into
    /// a folder. False when the folder can't be read.
    @discardableResult
    static func walk(_ folder: String, _ visit: (_ path: String, _ kind: Kind) throws -> Bool) rethrows -> Bool {
        guard kind(folder) == .folder, let items = fm.enumerator(atPath: folder) else { return false }
        while let path = items.nextObject() as? String {
            let kind = kind(folder + "/" + path)
            // Asked of anything but a folder, the enumerator would leave out all that comes after it in the same folder.
            if try !visit(path, kind), kind == .folder { items.skipDescendants() }
        }
        return true
    }

    enum Kind: Equatable { case nothing, file, folder, link, other }
    /// What is at a path itself, without following a link.
    static func kind(_ path: String) -> Kind {
        var info = stat()
        guard lstat(path, &info) == 0 else { return .nothing }
        return switch info.st_mode & S_IFMT {
        case S_IFREG: .file
        case S_IFDIR: .folder
        case S_IFLNK: .link
        default: .other
        }
    }

    /// A copy of a file, a link or a whole folder, at a path where nothing is. One call for a whole folder: 30,000 files
    /// take a quarter of a second that way, and six seconds one by one. On another disk, or where that call does not do
    /// it, one by one. Links stay links, also those that lead nowhere; sockets and pipes stay behind.
    /// `whole`: false makes the checks go file by file.
    static func clone(_ from: String, to: String, whole: Bool = true) throws {
        let name = (to as NSString).lastPathComponent
        guard kind(to) == .nothing else { throw Fault.taken(name) }
        if whole, clonefile(from, to, UInt32(CLONE_NOFOLLOW)) == 0 { return }
        // What a copy that stopped half way has left is this call's own: nothing was there.
        BenchSandbox.remove(URL(fileURLWithPath: to))
        do { try copy(from, to) } catch {
            BenchSandbox.remove(URL(fileURLWithPath: to))
            throw error
        }
    }
    private static func copy(_ from: String, _ to: String) throws {
        let name = (to as NSString).lastPathComponent
        switch kind(from) {
        case .nothing: throw Fault.copy(name, ENOENT)
        case .other: return
        case .link:
            guard let target = try? fm.destinationOfSymbolicLink(atPath: from), symlink(target, to) == 0 else { throw Fault.copy(name, errno) }
        case .file:
            guard copyfile(from, to, nil, copyfile_flags_t(COPYFILE_CLONE)) == 0 else { throw Fault.copy(name, errno) }
        case .folder:
            var info = stat()
            guard lstat(from, &info) == 0, mkdir(to, 0o700) == 0 else { throw Fault.copy(name, errno) }
            guard let items = try? fm.contentsOfDirectory(atPath: from) else { throw Fault.copy(name, EACCES) }
            for item in items { try copy(from + "/" + item, to + "/" + item) }
            chmod(to, info.st_mode & 0o777)
        }
    }

    /// Makes the way to `path` in `folder` one of plain folders, and clears the place itself: what a program left there,
    /// a link that leads out of the folder above all, is taken away and never followed. For a copy that a harness has
    /// worked in, which the app writes to outside the harness's sandbox.
    static func clear(_ path: String, in folder: String) throws {
        let parts = path.split(separator: "/").map(String.init)
        guard !parts.isEmpty, !path.hasPrefix("/"), parts.allSatisfy({ $0 != "." && $0 != ".." }) else { throw Fault.none(path) }
        var at = folder
        for part in parts.dropLast() {
            at += "/" + part
            if kind(at) == .folder { continue }
            BenchSandbox.remove(URL(fileURLWithPath: at))
            guard mkdir(at, 0o755) == 0 else { throw Fault.copy(path, errno) }
        }
        let place = at + "/" + parts[parts.count - 1]
        if kind(place) != .nothing { BenchSandbox.remove(URL(fileURLWithPath: place)) }
        guard kind(place) == .nothing else { throw Fault.taken(path) }
    }
}
