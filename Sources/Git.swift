import Foundation
import os

/// What the window shows about the repository a project is in.
struct Repository: Equatable {
    /// The branch, or a short commit hash when HEAD is detached.
    var branch: String
    var detached = false
    /// Files with uncommitted changes. Nil until git has answered, and for good when there is no git.
    var changes: Int? = nil

    var summary: String {
        guard let changes else { return branch }
        return branch + " · " + (changes == 0 ? "no changes" : changes == 1 ? "1 changed file" : "\(changes) changed files")
    }
}

enum Git {
    /// The first line of a small text file. Anything else that has the name is left alone.
    private static func line(_ url: URL) -> String? {
        guard (try? url.resourceValues(forKeys: [.isRegularFileKey]))?.isRegularFile == true,
              let file = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? file.close() }
        guard let data = try? file.read(upToCount: 1024) else { return nil }
        return String(decoding: data, as: UTF8.self).split(whereSeparator: \.isNewline).first.map(String.init)
    }

    /// Where the repository of a folder keeps its data: the folder's own `.git`, or the nearest one above it.
    static func directory(for path: String) -> URL? {
        var dir = URL(fileURLWithPath: path, isDirectory: true).standardizedFileURL
        for _ in 0 ..< 64 {
            let dot = dir.appendingPathComponent(".git")
            if folder(dot.path) { return dot }
            if fm.fileExists(atPath: dot.path) {
                // A worktree or a submodule has a one-line file here that says where its data is.
                guard let line = line(dot), line.hasPrefix("gitdir:") else { return nil }
                let target = line.dropFirst(7).trimmingCharacters(in: .whitespaces)
                return target.isEmpty ? nil : URL(fileURLWithPath: target, relativeTo: dir).standardizedFileURL
            }
            let parent = dir.deletingLastPathComponent()
            if parent.path == dir.path { return nil }
            dir = parent
        }
        return nil
    }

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

    /// How many files in a folder have uncommitted changes. Nil when there is no git, when git refuses
    /// the repository, or when it has not answered in time: a huge repository can take longer than this is worth.
    @concurrent static func changes(_ path: String, tool: String? = Git.tool(), patience: Duration = .seconds(5)) async -> Int? {
        guard let tool else { return nil }
        let process = Process(), pipe = Pipe()
        process.executableURL = URL(fileURLWithPath: tool)
        // A repository's config can name programs for git to run while it looks for changes: a file
        // watcher, filters for the files' contents, a transport for objects it lacks. The folder may be
        // one that was only just dropped on the window, so none of them is run. The filters go with the
        // attributes, which are read from the empty tree instead of the folder.
        process.arguments = ["-C", path, "-c", "core.fsmonitor=false", "--no-optional-locks", "--attr-source=" + emptyTree,
                             "status", "--porcelain", "--", "."]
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
        task.standardError = FileHandle.nullDevice
        do { try task.run() } catch { return false }
        task.waitUntilExit()
        return task.terminationStatus == 0
    }
}
