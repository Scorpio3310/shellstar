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
