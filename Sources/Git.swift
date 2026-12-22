import Foundation
import os

/// What the window shows about the repository a project is in.
struct Repository: Equatable {
    /// The branch, or a short commit hash when HEAD is detached.
    var branch: String
    var detached = false
    /// The lines of `git status`: one for each changed file, and one for a new folder whatever it holds.
    /// Nil until git has answered, and for good when there is no git, or when asking it would not be
    /// safe or would give a wrong number.
    var changes: Int? = nil

    var summary: String {
        guard let changes else { return branch }
        return branch + " · " + (changes == 0 ? "no changes" : changes == 1 ? "1 change" : "\(changes) changes")
    }
}

enum Git {
    /// The start of a small text file. Anything else that has the name is left alone: a link, a pipe, a folder.
    private static func text(_ url: URL, limit: Int = 1024) -> String? {
        guard (try? url.resourceValues(forKeys: [.isRegularFileKey]))?.isRegularFile == true,
              let file = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? file.close() }
        return (try? file.read(upToCount: limit)).map { String(decoding: $0, as: UTF8.self) }
    }
    private static func line(_ url: URL) -> String? {
        text(url)?.split(whereSeparator: \.isNewline).first.map(String.init)
    }

    /// The repository of a folder: the top folder of its files, which is the folder itself or the nearest
    /// one above it with a `.git`, and where git keeps the data for them.
    static func place(for path: String) -> (top: URL, data: URL)? {
        var dir = URL(fileURLWithPath: path, isDirectory: true).standardizedFileURL
        for _ in 0 ..< 64 {
            let dot = dir.appendingPathComponent(".git")
            if folder(dot.path) { return (dir, dot) }
            if fm.fileExists(atPath: dot.path) {
                // A worktree or a submodule has a one-line file here that says where its data is.
                guard let line = line(dot), line.hasPrefix("gitdir:") else { return nil }
                let target = line.dropFirst(7).trimmingCharacters(in: .whitespaces)
                return target.isEmpty ? nil : (dir, URL(fileURLWithPath: target, relativeTo: dir).standardizedFileURL)
            }
            let parent = dir.deletingLastPathComponent()
            if parent.path == dir.path { return nil }
            dir = parent
        }
        return nil
    }
    static func directory(for path: String) -> URL? { place(for: path)?.data }

    /// What `HEAD` says: a branch, or the commit itself when none is checked out.
    static func head(_ text: String) -> Repository? {
        if text.hasPrefix("ref:") {
            let ref = text.dropFirst(4).trimmingCharacters(in: .whitespaces)
            let name = ref.hasPrefix("refs/heads/") ? String(ref.dropFirst(11)) : ref
            // A reftable repository keeps a placeholder here. Its branch is in a table only git can read.
            return printable(name) && name != ".invalid" ? Repository(branch: name) : nil
        }
        let hash = text.trimmingCharacters(in: .whitespaces)
        guard [40, 64].contains(hash.count), hash.allSatisfy(\.isHexDigit) else { return nil }
        return Repository(branch: String(hash.prefix(7)), detached: true)
    }

    /// The branch of a folder, read from the repository's own files. No process is started for it.
    static func repository(_ path: String) -> Repository? {
        directory(for: path).flatMap { line($0.appendingPathComponent("HEAD")) }.flatMap(head)
    }

    /// Where a real git can be. `/usr/bin/git` is left out on purpose: on a Mac without the developer tools
    /// it is a stand-in that puts up a dialog offering to install them.
    static var candidates: [String] {
        let developer = [env["DEVELOPER_DIR"], try? fm.destinationOfSymbolicLink(atPath: "/var/db/xcode_select_link"),
                         "/Library/Developer/CommandLineTools", "/Applications/Xcode.app/Contents/Developer"]
        return ["/opt/homebrew/bin/git", "/usr/local/bin/git"]
            + developer.compactMap { $0 }.filter { $0.hasPrefix("/") }.map { $0 + "/usr/bin/git" }
    }
    static func tool(among paths: [String] = candidates) -> String? {
        paths.first {
            // A link back to the stand-in is the stand-in.
            fm.isExecutableFile(atPath: $0) && URL(fileURLWithPath: $0).resolvingSymlinksInPath().path != "/usr/bin/git"
        }
    }

    /// The tree with nothing in it, which every repository knows without storing it.
    static let emptyTree = "4b825dc642cb6eb9a060e54bf8d69288fbee4904"

    /// Whether a `.gitattributes` asks git to store other bytes than the file holds: through a filter such
    /// as LFS, as CRLF line ends, with `$Id$` filled in, or in another encoding. `text` and `eol=lf` change
    /// nothing in a file as git itself writes it on a Mac.
    static func converts(_ attributes: String) -> Bool {
        attributes.split(whereSeparator: \.isNewline).contains { line in
            let words = line.split(whereSeparator: \.isWhitespace)
            guard words.first?.hasPrefix("#") == false else { return false }
            return words.dropFirst().contains {
                $0 == "ident" || $0 == "eol=crlf" || $0.hasPrefix("filter=") || $0.hasPrefix("working-tree-encoding=")
            }
        }
    }
    /// Whether anything but an empty file has this name. Asked without opening it or following a link.
    private static func taken(_ path: String) -> Bool {
        var info = stat()
        return lstat(path, &info) == 0 && !(info.st_mode & S_IFMT == S_IFREG && info.st_size == 0)
    }
    private static func owner(_ path: String) -> uid_t? {
        var info = stat()
        return stat(path, &info) == 0 ? info.st_uid : nil
    }
    /// What git is asked, or nil when it must not be asked at all.
    ///
    /// A repository can name programs for git to run while it looks for changes: a file watcher, filters
    /// for the files' contents, hooks, a transport for objects it lacks. The folder may be one that was
    /// only just dropped on the window, so none of them is run:
    /// - git is told which repository to read, the one looked at here. Left to search, it can settle on
    ///   another: past a `.git` it does not accept, or through a link in the path.
    /// - The watcher and the user-wide attributes file are set on the command line, which outranks the
    ///   repository's config and every file it includes.
    /// - Filters are chosen by attributes. Those in the folder are replaced by the empty tree. For those
    ///   in the repository's own `info/attributes` git has no switch, so with such a file it is not started.
    /// - Submodules are compared by their commit only. Looking inside one starts git there, under that
    ///   repository's settings.
    /// - Without the optional locks nothing is written, so no hook has a reason to run.
    static func question(_ path: String, user: uid_t = geteuid()) -> [String]? {
        guard let (top, data) = place(for: path) else { return nil }
        // What linked worktrees share is in another folder, named in a file. git takes all of it but the
        // line ends for the name, so this does too. It gives up on a name with bytes that are not text:
        // those were read as a mark here, and git goes by the bytes. No path is as long as what is read.
        var common = data.path
        if fm.fileExists(atPath: common + "/commondir") {
            guard let whole = text(URL(fileURLWithPath: common + "/commondir"), limit: 4096), !whole.contains("\u{FFFD}") else { return nil }
            var name = whole.unicodeScalars[...]
            while name.last == "\n" || name.last == "\r" { name.removeLast() }
            common = name.first == "/" ? String(name) : common + "/" + String(name)
        }
        // git checks who owns a repository only when it searches for one. Here it is told, so this asks.
        guard [top.path, data.path, common].allSatisfy({ owner($0) == user }), !taken(common + "/info/attributes") else { return nil }
        // With the attributes left out, a file that git converts reads as changed. No count is better than a wrong one.
        if let rules = text(top.appendingPathComponent(".gitattributes"), limit: 1 << 20), converts(rules) { return nil }
        return ["-C", path, "--git-dir=" + data.path, "--work-tree=" + top.path, "-c", "core.fsmonitor=false",
                "-c", "core.attributesFile=/dev/null", "--no-optional-locks", "--attr-source=" + emptyTree,
                "status", "--porcelain", "--ignore-submodules=dirty", "--", "."]
    }

    /// How many changes a folder has that are not committed. Nil when there is no git, when it must not be
    /// asked or refuses the repository, or when it has not answered in time: a huge repository can take
    /// longer than this is worth.
    @concurrent static func changes(_ path: String, tool: String? = Git.tool(), patience: Duration = .seconds(5),
                                    user: uid_t = geteuid()) async -> Int? {
        guard let tool, let arguments = question(path, user: user) else { return nil }
        let process = Process(), pipe = Pipe()
        process.executableURL = URL(fileURLWithPath: tool)
        process.arguments = arguments
        // The variables that redirect git are the app's own, if it was started from a shell that had them.
        // A clone without all its objects would fetch them through whatever program its config names.
        process.environment = env.filter { !$0.key.hasPrefix("GIT_") }
            .merging(["GIT_NO_LAZY_FETCH": "1", "GIT_TERMINAL_PROMPT": "0"]) { $1 }
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice
        do { try process.run() } catch { return nil }
        // Read while git writes. A pipe that fills up would stop git and pass for a slow repository.
        // The reader holds the pipe's end, so the descriptor stays this pipe's for as long as it reads.
        let output = pipe.fileHandleForReading
        let lines = OSAllocatedUnfairLock(initialState: 0), drained = DispatchSemaphore(value: 0)
        DispatchQueue.global(qos: .utility).async {
            var buffer = [UInt8](repeating: 0, count: 1 << 16)
            while case let count = read(output.fileDescriptor, &buffer, buffer.count), count > 0 {
                let found = buffer[..<count].count { $0 == 0x0A }
                lines.withLock { $0 += found }
            }
            drained.signal()
        }
        let deadline = ContinuousClock.now + patience
        var stopped: ContinuousClock.Instant?
        // Foundation notices the exit on a queue of its own, so this can be asked from whichever thread
        // the task resumes on. `waitUntilExit` cannot: it waits on the thread that started git.
        while process.isRunning {
            let now = ContinuousClock.now
            if let stopped {
                // git goes at once when it is told to. Whatever does not is not asked twice.
                if now >= stopped + .seconds(1) { kill(process.processIdentifier, SIGKILL) }
                usleep(5_000)
            } else if Task.isCancelled || now >= deadline {
                // The project on show may have changed while git was working.
                process.terminate()
                stopped = now
            } else {
                try? await Task.sleep(for: .milliseconds(20))
            }
        }
        // The reader ends when git closes the pipe, which it has done by now unless it left something behind.
        let complete = { drained.wait(timeout: .now() + 1) == .success }()
        guard complete, process.terminationReason == .exit, process.terminationStatus == 0 else { return nil }
        return lines.withLock { $0 }
    }
}

/// A new branch with a folder of its own beside the repository: a linked worktree. Several chats can
/// then work on one repository at a time without writing over each other's files.
struct WorktreePlan: Equatable, Sendable {
    /// The project's folder, which git is run for.
    let source: String
    /// Where the worktree goes.
    let folder: String
    /// The project's folder in it: the worktree itself, or the subfolder the project is in its repository.
    let project: String
    let branch: String
    /// Why this cannot be made, in words for whoever typed the branch's name.
    struct Fault: Error, Equatable {
        let text: String
    }
}

extension Git {
    /// A name for the branch that nothing has yet: the day and the minute. It is there to be typed over.
    static func suggestion(_ date: Date = Date(), calendar: Calendar = .current) -> String {
        let parts = calendar.dateComponents([.month, .day, .hour, .minute], from: date)
        return String(format: "chat-%02d%02d-%02d%02d", parts.month ?? 0, parts.day ?? 0, parts.hour ?? 0, parts.minute ?? 0)
    }
    /// Whether git would take this as a branch's name, by the rules it documents for one. git has
    /// the last word when the worktree is made. This only says so sooner.
    static func names(branch: String) -> Bool {
        guard !branch.isEmpty, branch.count <= 100, branch != "@", branch != "HEAD", !branch.hasPrefix("-"),
              branch.rangeOfCharacter(from: .controlCharacters) == nil,
              branch.rangeOfCharacter(from: CharacterSet(charactersIn: " ~^:?*[\\\u{7F}")) == nil,
              !branch.contains(".."), !branch.contains("@{"), !branch.hasSuffix(".") else { return false }
        return branch.split(separator: "/", omittingEmptySubsequences: false).allSatisfy {
            !$0.isEmpty && !$0.hasPrefix(".") && !$0.hasSuffix(".lock")
        }
    }
    /// The branch's name as part of a folder's name: what is not a letter, a digit, a dot, a hyphen
    /// or an underscore becomes a hyphen.
    static func slug(_ branch: String) -> String {
        var result = ""
        for scalar in branch.unicodeScalars {
            let plain = scalar.properties.isAlphabetic || ("0" ... "9").contains(scalar) || "._-".unicodeScalars.contains(scalar)
            if plain { result.unicodeScalars.append(scalar) } else if !result.hasSuffix("-") { result.append("-") }
        }
        while result.hasPrefix(".") || result.hasPrefix("-") { result.removeFirst() }
        while result.hasSuffix("-") || result.hasSuffix(".") { result.removeLast() }
        return result
    }
    /// What linked worktrees share: the repository's own `.git`, wherever the folder's data is.
    private static func common(_ data: URL) -> URL {
        guard let whole = text(data.appendingPathComponent("commondir"), limit: 4096), !whole.contains("\u{FFFD}") else { return data }
        let name = whole.trimmingCharacters(in: .newlines)
        guard !name.isEmpty else { return data }
        return URL(fileURLWithPath: name, relativeTo: data).standardizedFileURL
    }
    /// Whether the repository has a branch of this name already, as far as its own files say.
    private static func has(branch: String, in common: URL) -> Bool {
        if fm.fileExists(atPath: common.appendingPathComponent("refs/heads/" + branch).path) { return true }
        guard let packed = text(common.appendingPathComponent("packed-refs"), limit: 8 << 20) else { return false }
        return packed.split(whereSeparator: \.isNewline).contains { $0.hasSuffix(" refs/heads/" + branch) }
    }

    /// Where a worktree for a new branch would go, and whether it can: beside the repository's first
    /// folder, in `<name>-worktrees/<name>-<branch>`, so that the list of projects says whose it is.
    /// A project that is itself a linked worktree gets its sibling there, not a nest of its own.
    static func plan(for path: String, branch: String) throws -> WorktreePlan {
        let branch = branch.trimmingCharacters(in: .whitespaces)
        guard let (top, data) = place(for: path) else { throw WorktreePlan.Fault(text: "This folder is not in a git repository.") }
        let shared = common(data)
        // A branch that HEAD names and that is not there yet: the repository is new, and has nothing to check out.
        if let head = text(data.appendingPathComponent("HEAD"), limit: 4096)?.trimmingCharacters(in: .whitespacesAndNewlines),
           head.hasPrefix("ref: refs/heads/"), !has(branch: String(head.dropFirst(16)), in: shared) {
            throw WorktreePlan.Fault(text: "This repository has no commit yet, and a worktree starts from one.")
        }
        guard !branch.isEmpty else { throw WorktreePlan.Fault(text: "Give the new branch a name.") }
        guard names(branch: branch) else { throw WorktreePlan.Fault(text: "git does not take this as a branch name.") }
        guard !has(branch: branch, in: shared) else { throw WorktreePlan.Fault(text: "A branch named \(branch) is there already.") }
        // The first work tree is the folder around the shared `.git`. A bare repository has none, and
        // then the worktree goes beside the folder the project is in.
        let first = shared.lastPathComponent == ".git" ? shared.deletingLastPathComponent() : top
        let name = first.lastPathComponent, part = slug(branch)
        guard !part.isEmpty, printable(name), name != "/" else { throw WorktreePlan.Fault(text: "git does not take this as a branch name.") }
        let folder = first.deletingLastPathComponent().appendingPathComponent(name + "-worktrees").appendingPathComponent(name + "-" + part)
        guard !fm.fileExists(atPath: folder.path) else { throw WorktreePlan.Fault(text: "\(shortened(folder.path)) is there already.") }
        // A project that is a folder inside its repository is the same folder inside the worktree.
        let here = URL(fileURLWithPath: path, isDirectory: true).standardizedFileURL.path
        var project = folder.path
        if here.hasPrefix(top.path + "/") { project += String(here.dropFirst(top.path.count)) }
        guard printable(project) else { throw WorktreePlan.Fault(text: LauncherError.unlistable.rawValue) }
        return WorktreePlan(source: path, folder: folder.path, project: project, branch: branch)
    }

    /// Makes the branch and its worktree, from the commit the project's folder is on. Nil when it
    /// worked, else what went wrong.
    ///
    /// This is `git worktree add`, asked for by name, and it is run the way a chat is: through the
    /// account's shell, so that git is the one the person uses and finds what its filters need, such as
    /// Git LFS, without which the files would not be the project's. The repository's hooks and its file
    /// watcher stay off, and no object it lacks is fetched, through a program its config names: nobody
    /// has said yet that the folder is to be trusted. A chat that starts there asks.
    @concurrent static func addWorktree(_ plan: WorktreePlan, tool: String? = Git.tool(), shell: ChatShell = .account,
                                        environment: [String: String] = env, patience: Duration = .seconds(180)) async -> String? {
        guard let tool else { return "git was not found on this Mac." }
        guard names(branch: plan.branch), plan.folder.hasPrefix("/"), plan.source.hasPrefix("/"), printable(plan.folder),
              printable(plan.source), !fm.fileExists(atPath: plan.folder) else { return LauncherError.invalid.rawValue }
        let file = fm.temporaryDirectory.appendingPathComponent("Shellstar-worktree-\(UUID().uuidString)")
        guard fm.createFile(atPath: file.path, contents: nil, attributes: [.posixPermissions: 0o600]),
              let output = FileHandle(forWritingAtPath: file.path) else { return "Could not start git." }
        defer {
            try? output.close()
            try? fm.removeItem(at: file)
        }
        var values = ChatEnvironment.make(environment, version: version)
        values["SHELLSTAR_EMBEDDED"] = nil
        // Nobody is there to answer a question, so git must not wait for one.
        values["GIT_TERMINAL_PROMPT"] = "0"
        values["GIT_NO_LAZY_FETCH"] = "1"
        let process = Process()
        process.executableURL = URL(fileURLWithPath: shell.path)
        process.arguments = shell.arguments([tool, "-c", "core.hooksPath=/dev/null", "-c", "core.fsmonitor=false", "-C", plan.source,
                                             "worktree", "add", "-b", plan.branch, plan.folder, "HEAD"])
        process.environment = values
        process.currentDirectoryURL = URL(fileURLWithPath: values["HOME"].flatMap { folder($0) ? $0 : nil } ?? "/")
        process.standardInput = FileHandle.nullDevice
        // What is printed goes to a file, for the reason `Harness.list` gives.
        process.standardOutput = output
        process.standardError = output
        let late = OSAllocatedUnfairLock(initialState: false)
        let started: Bool = await withCheckedContinuation { done in
            process.terminationHandler = { _ in done.resume(returning: true) }
            do { try process.run() } catch {
                process.terminationHandler = nil
                done.resume(returning: false)
                return
            }
            let pid = process.processIdentifier
            Task.detached {
                try? await Task.sleep(for: patience)
                if process.isRunning {
                    late.withLock { $0 = true }
                    kill(pid, SIGKILL)
                }
            }
        }
        guard started else { return "Could not start git." }
        if process.terminationReason == .exit, process.terminationStatus == 0, folder(plan.folder) { return nil }
        if late.withLock({ $0 }) { return "git did not finish in time. \(shortened(plan.folder)) may be incomplete." }
        // git says what is wrong in a line that starts with "fatal:". A shell's own files may have printed before it.
        let said = (try? Data(contentsOf: file)).map { String(decoding: $0.suffix(16 * 1024), as: UTF8.self) } ?? ""
        let lines = said.split(whereSeparator: \.isNewline).map { TerminalText.plain(String($0), limit: 240) }.filter { !$0.isEmpty }
        let reason = lines.last { $0.hasPrefix("fatal:") || $0.hasPrefix("error:") } ?? lines.last ?? ""
        return reason.isEmpty ? "git could not make the worktree." : "git: " + reason
    }
}

/// The app that "Open in …" hands a project to. The Terminal menu makes the same choice.
enum Editor {
    static let known = ["Cursor", "Visual Studio Code", "Zed", "Nova", "Sublime Text", "Windsurf"]

    /// `EDITOR_APP` from the config when it is set, else the first of the usual editors that is installed.
    static func choose(_ configured: String?, installed: (String) -> Bool = { name in
        ["/Applications", home + "/Applications"].contains { folder($0 + "/" + name + ".app") }
    }) -> String? {
        if let configured, printable(configured), !configured.hasPrefix("-") { return configured }
        return known.first(where: installed)
    }
    /// "Zed" for `Zed` and for `/Applications/Zed.app`.
    static func name(_ editor: String) -> String {
        let last = (editor as NSString).lastPathComponent
        return last.hasSuffix(".app") && last.count > 4 ? String(last.dropLast(4)) : last
    }
    /// `open -a` finds an app by name or by path, as it does for the Terminal menu.
    @concurrent static func open(_ path: String, with editor: String) async -> Bool {
        let task = Process()
        task.executableURL = URL(fileURLWithPath: "/usr/bin/open")
        task.arguments = ["-a", editor, path]
        task.standardInput = FileHandle.nullDevice
        task.standardError = FileHandle.nullDevice
        do { try task.run() } catch { return false }
        task.waitUntilExit()
        return task.terminationStatus == 0
    }
}
