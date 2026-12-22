import SwiftUI
import AppKit
import Synchronization

// From done to merged: a commit, a merge and the end of a worktree, against real repositories in a folder of the checks'
// own, with a home and git settings of their own. Whatever must be left alone is compared as a whole, before and after:
// every file with its bytes, the index, the refs, the stash, the settings and the names of all that git keeps.

/// A home, git settings, a Trash and repositories of one check's own.
struct GitLab: Sendable {
    let root: URL
    let git: String
    var home: String { root.appendingPathComponent("home").path }
    var bin: String { root.appendingPathComponent("bin").path }
    var trashed: URL { root.appendingPathComponent("trash") }

    init(_ temp: URL, _ name: String, settings: String = "[user]\n\tname = Mara Test\n\temail = mara@example.invalid\n[init]\n\tdefaultBranch = main\n") throws {
        root = URL(fileURLWithPath: GitPlace.real(temp.path)!).appendingPathComponent("git " + name)
        git = Git.tool()!
        for folder in ["home", "bin", "trash"] { try fm.createDirectory(at: root.appendingPathComponent(folder), withIntermediateDirectories: true) }
        try settings.write(toFile: home + "/.gitconfig", atomically: true, encoding: .utf8)
    }
    /// One that another program of the checks has made.
    init(root: URL) { (self.root, git) = (root, Git.tool()!) }
    var environment: [String: String] {
        // What the app may have been started with, and must not hand to git.
        ["HOME": home, "PATH": bin + ":/usr/bin:/bin", "GIT_CONFIG_NOSYSTEM": "1", "LANG": "en_US.UTF-8",
         "GIT_DIR": "/nowhere", "GIT_INDEX_FILE": "/nowhere/index", "GIT_AUTHOR_NAME": "Leftover"]
    }
    var work: GitWork {
        let trashed = trashed
        return GitWork(tool: git, shell: ChatShell(path: "/bin/sh", flags: []), environment: environment, patience: .seconds(600),
                       trash: { try fm.moveItem(at: $0, to: trashed.appendingPathComponent($0.lastPathComponent)) })
    }

    /// Runs a command to its end, in a folder. `fails`: it is meant to.
    @discardableResult
    func run(_ command: [String], in folder: String, fails: Bool = false) -> String {
        let process = Process(), out = root.appendingPathComponent("out-" + UUID().uuidString)
        fm.createFile(atPath: out.path, contents: nil)
        defer { try? fm.removeItem(at: out) }
        let handle = FileHandle(forWritingAtPath: out.path)!
        process.executableURL = URL(fileURLWithPath: command[0])
        process.arguments = Array(command.dropFirst())
        process.environment = ["HOME": home, "PATH": bin + ":/usr/bin:/bin", "GIT_CONFIG_NOSYSTEM": "1", "GIT_EDITOR": "true"]
        process.currentDirectoryURL = URL(fileURLWithPath: folder)
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = handle
        process.standardError = handle
        try! process.run()
        process.waitUntilExit()
        try? handle.close()
        let said = String(decoding: fm.contents(atPath: out.path) ?? Data(), as: UTF8.self)
        guard fails || process.terminationStatus == 0 else { fatalError("\(command.joined(separator: " ")): \(said)") }
        return said.hasSuffix("\n") ? String(said.dropLast()) : said
    }
    @discardableResult func git(_ words: String..., in folder: String, fails: Bool = false) -> String { run([git] + words, in: folder, fails: fails) }

    /// A repository with a.txt, b.txt and c.txt in one commit.
    func repository(_ name: String, _ options: String...) -> String {
        let path = root.appendingPathComponent(name).path
        run([git, "init", "-q", "-b", "main"] + options + [path], in: root.path)
        for (file, text) in ["a.txt": "1\n2\n3\n4\n5\n6\n7\n8\n9\n", "b.txt": "b\n", "c.txt": "c\n"] { write(text, path + "/" + file) }
        git("add", ".", in: path)
        git("commit", "-qm", "Start", in: path)
        return path
    }
    /// A worktree of it, on a branch of its own.
    func worktree(_ branch: String, of path: String) -> String {
        let folder = path + "-worktrees/" + (path as NSString).lastPathComponent + "-" + branch
        git("worktree", "add", "-q", "-b", branch, folder, in: path)
        return folder
    }
    func write(_ text: String, _ path: String) {
        try! fm.createDirectory(atPath: (path as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
        // In place, as an editor may: the file stays the same one.
        guard fm.createFile(atPath: path, contents: nil) else { fatalError(path) }
        try! Data(text.utf8).write(to: URL(fileURLWithPath: path))
    }
    func read(_ path: String) -> String { String(decoding: fm.contents(atPath: path) ?? Data("(none)".utf8), as: UTF8.self) }
    func program(_ text: String, _ path: String) {
        write("#!/bin/sh\n" + text + "\n", path)
        chmod(path, 0o755)
    }
    func hook(_ name: String, _ text: String, in path: String) { program(text, path + "/.git/hooks/" + name) }
    /// Waits for something that is sure to come, however busy the Mac is.
    nonisolated(nonsending) func until(_ holds: () -> Bool) async { while !holds() { try? await Task.sleep(for: .milliseconds(20)) } }
    /// Waits for a hook that writes its number in `hook`, stops the step, and says which hook it was and whether that ended
    /// within a minute.
    nonisolated(nonsending) func stopsSoon(_ going: GitRun) async -> (hook: String?, soon: Bool) {
        let file = root.path + "/hook"
        await until { read(file).hasSuffix("\n") }
        let pid = pid_t(read(file).dropLast()) ?? 0
        func there() -> Bool { ProcessTree.entry(pid).map { !$0.zombie } ?? false }
        // git writes the hook down as it starts it, and the hook may be quicker.
        var hook = await going.hook()
        for _ in 0 ..< 500 where hook == nil {
            try? await Task.sleep(for: .milliseconds(20))
            hook = await going.hook()
        }
        guard there() else { return (hook, false) }
        going.stop()
        return (hook, await within(.seconds(60)) { !there() })
    }
    /// Whether it comes to hold at all, for what a fault would let wait for ever.
    nonisolated(nonsending) func within(_ limit: Duration = .seconds(120), _ holds: () -> Bool) async -> Bool {
        let clock = ContinuousClock(), end = clock.now + limit
        while !holds() {
            if clock.now > end { return false }
            try? await Task.sleep(for: .milliseconds(20))
        }
        return true
    }

    /// All there is in a folder: every file with its mode and its bytes. Of git's own, without the objects and the log,
    /// which only ever grow: those are asked for by name.
    func all(_ folder: String, besides: Set<String> = []) -> [String: Data] {
        var found: [String: Data] = [:]
        for case let name as String in fm.enumerator(atPath: folder)! {
            let parts = name.split(separator: "/").map(String.init)
            if let dot = parts.firstIndex(of: ".git"), parts.count > dot + 1, ["objects", "logs", "COMMIT_EDITMSG"].contains(parts[dot + 1]) { continue }
            if besides.contains(name) { continue }
            var info = stat()
            let path = folder + "/" + name
            guard lstat(path, &info) == 0 else { continue }
            let text = switch info.st_mode & S_IFMT {
            case S_IFREG: fm.contents(atPath: path) ?? Data("unreadable".utf8)
            case S_IFLNK: Data(((try? fm.destinationOfSymbolicLink(atPath: path)) ?? "").utf8)
            default: Data()
            }
            found[name] = Data(String(info.st_mode, radix: 8).utf8) + text
        }
        return found
    }
    /// What git says of the repository besides: the refs, the stash, the commits that lead somewhere, and no fault.
    func refs(_ path: String) -> String {
        [git("for-each-ref", in: path), git("stash", "list", in: path), git("worktree", "list", "--porcelain", in: path),
         git("config", "--list", "--local", in: path), git("symbolic-ref", "-q", "HEAD", in: path, fails: true),
         git("fsck", "--connectivity-only", "--no-dangling", in: path)].joined(separator: "\n--\n")
    }
    /// How many objects the repository has.
    func objects(_ path: String) -> Int {
        (fm.enumerator(atPath: path + "/.git/objects")?.allObjects as? [String] ?? []).count
    }
    struct Whole: Equatable { let files: [String: Data], refs: String }
    func whole(_ paths: String...) -> [Whole] { paths.map { Whole(files: all($0), refs: refs($0)) } }
    /// The names of what is not the same.
    static func different(_ a: [Whole], _ b: [Whole]) -> String {
        zip(a, b).map { a, b in
            Set(a.files.keys).union(b.files.keys).filter { a.files[$0] != b.files[$0] }.sorted().joined(separator: ", ") + (a.refs == b.refs ? "" : " refs: \(a.refs) | \(b.refs)")
        }.joined(separator: "; ")
    }
}

extension GitState {
    func file(_ path: String) -> GitChange? { changes.first { $0.path == GitPath(path) } }
    var names: [String] { changes.map(\.path.text) }
    func files(_ paths: String...) -> [GitChange] { paths.map { file($0)! } }
}

extension Tests {
    static func same(_ before: [GitLab.Whole], _ after: [GitLab.Whole], _ label: String) {
        check(before == after, label + (before == after ? "" : " (not the same: \(GitLab.different(before, after)))"))
    }

    /// Commit, merge and remove, in repositories of the checks' own.
    static func gitWork(_ temp: URL) async throws {
        check(Git.tool() != nil, "The checks of git have a git")
        try await gitRunner(temp)
        try await gitListing(temp)
        try await gitCommits(temp)
        try await gitCommitFailures(temp)
        try await gitSecrets(temp)
        try await gitTries(temp)
        try await gitMerges(temp)
        try await gitMergeFailures(temp)
        try await gitRemovals(temp)
        try await gitGlances(temp)
    }

    // MARK: Running git

    private static func gitRunner(_ temp: URL) async throws {
        let lab = try GitLab(temp, "runner"), path = lab.repository("shop")
        var work = lab.work
        let place = await work.place(path)!
        check(place.top == path && place.data == path + "/.git" && place.common == place.data && !place.linked && !place.sha256 && !place.filtered,
              "A folder's place in its repository is read from the repository's files")
        check(GitPlace.of(lab.root.path) == nil && GitPlace.of(path + "/.git") == nil, "A folder in no repository, and git's own folder, have no place")
        check(GitPlace.of(path, user: 12345) == nil, "A repository of another account is not touched")

        // The person's shell files say something, and set what would send git elsewhere.
        lab.program("echo hello from the profile; echo 'fatal: not of git' >&2; export GIT_DIR=/elsewhere GIT_INDEX_FILE=/elsewhere/index GIT_WORK_TREE=/\nwhile [ \"$1\" != -c ]; do shift; done\nshift; script=$1; shift 2; eval \"$script\"", lab.bin + "/noisy")
        work.shell = ChatShell(path: lab.bin + "/noisy", flags: ["-l"])
        let said = await work.run(["-C", path, "rev-parse", "--show-toplevel"], fenced: nil)
        check(said.ok && String(decoding: said.output, as: UTF8.self) == path + "\n" && said.said.isEmpty,
              "What a shell's own files print is not taken for git's, and their variables do not send git elsewhere")
        let wrong = await work.run(["-C", path, "rev-parse", "--verify", "nothing-like-it"], fenced: nil)
        check(wrong.end == .exit(128) && wrong.fault("?") == "git: fatal: Needed a single revision", "A fault is told in git's own words")
        work.shell = ChatShell(path: "/usr/bin/false", flags: [])
        let never = await work.run(["--version"], fenced: nil)
        check(never.end == .unstarted && never.fault("?") == "Could not start git.", "A shell that never gets to git is no answer of git's")
        work = lab.work
        work.tool = nil
        let none = await work.run(["--version"], fenced: nil), asked = await work.ask(["--version"], place)
        check(none.end == .missing && asked.end == .missing && none.fault("?") == "git was not found on this Mac.", "Without git, that is what is said")

        // A shell that starts git at the very moment it is told to stop, and is gone: git goes with it, before there is an answer.
        work = lab.work
        work.patience = .seconds(1)
        lab.program("trap : INT\necho $$ > \"\(lab.root.path)/on\"\nwhile :; do sleep 0.05; done", lab.bin + "/last")
        lab.program("trap 'last & exit 0' INT\nwhile :; do sleep 0.05; done", lab.bin + "/last-moment")
        repeat {
            try? fm.removeItem(atPath: lab.root.path + "/on")
            work.fence = { _, _ in ["last-moment"] }
            let stopped = await work.run(["--version"], fenced: [path])
            // One that still ran would have said so by then.
            try? await Task.sleep(for: .milliseconds(500))
            let last = pid_t(lab.read(lab.root.path + "/on").trimmingCharacters(in: .whitespacesAndNewlines)).flatMap(ProcessTree.entry)
            if let last { kill(last.pid, SIGKILL) }
            check(stopped.end == .late && last == nil, "What a stopped shell started last is gone too when the answer comes")
            work.patience *= 2
        } while !fm.fileExists(atPath: lab.root.path + "/on")

        // The fence.
        work = lab.work
        work.fence = { _, _ in nil }
        let open = await work.run(["-C", path, "rev-parse", "HEAD"], fenced: [path])
        check(open.end == .unfenced && open.output.isEmpty, "A fence that can't be put up keeps git from being started")
        let seen = Shared<[[String]]>([])
        work.fence = { command, folders in
            seen.update { $0 += [command, folders] }
            return ["/usr/bin/env", "FENCED=yes"] + command
        }
        let inside = await work.run(["-C", path, "-c", "alias.x=!printf %s \"$FENCED\"", "x"], fenced: [path, place.common])
        check(inside.ok && inside.line == "yes" && seen.get()[1] == [path, place.common] && seen.get()[0].first == lab.git,
              "The fence is put around git itself, and is told the folders")

        // A git that does not end.
        work = lab.work
        lab.program("trap 'echo stopped > \"\(lab.root.path)/stopped\"; exit 1' INT\necho began > \"\(lab.root.path)/began\"\nwhile :; do sleep 0.05; done", lab.bin + "/hang")
        var patience = 1
        repeat {
            for name in ["began", "stopped"] { try? fm.removeItem(atPath: lab.root.path + "/" + name) }
            work.patience = .seconds(patience)
            let late = await work.run(["-C", path, "-c", "alias.x=!hang", "x"], fenced: nil)
            check(late.end == .late && late.fault("?") == "git did not finish in time.", "A git that does not end is stopped")
            patience *= 2
        } while lab.read(lab.root.path + "/began") != "began\n"
        check(lab.read(lab.root.path + "/stopped") == "stopped\n", "It is stopped as Control-C does, so that what it runs can put things back")

        // One at a time.
        let order = Shared<[Int]>([])
        await withTaskGroup(of: Void.self) { group in
            for number in 0 ..< 8 {
                group.addTask {
                    await GitQueue.shared.alone(place) {
                        order.update { $0.append(number) }
                        await Task.yield()
                        try? await Task.sleep(for: .milliseconds(3))
                        order.update { $0.append(number) }
                    }
                }
            }
        }
        let run = order.get()
        check(run.count == 16 && stride(from: 0, to: 16, by: 2).allSatisfy { run[$0] == run[$0 + 1] }, "One thing at a time is done in a repository")
        check(GitPath("a\nb\u{202E}c").shown == "a␊b\u{FFFD}c" && GitPath("a/b/c").parents == [GitPath("a"), GitPath("a/b")]
              && GitPath("web/x").within(GitPath("web")) && !GitPath("webx").within(GitPath("web")), "A path shows its odd characters and knows its folders")
    }

    // MARK: What has changed

    private static let odd = [":x", "*", "new\nline", "-dash", "sp ace", "qu\"o'te", "čaj 茶", "q?", "[z]", ":(top)y", "back\\slash", "deep/er/f", " lead"]

    private static func gitListing(_ temp: URL) async throws {
        let lab = try GitLab(temp, "listing"), work = lab.work, path = lab.repository("shop")
        for name in ["ren.txt", "gone.txt", "both.txt", "undone.txt", "kept.txt", "bin.dat", "script"] { lab.write((1 ... 20).map { "\(name) \($0)\n" }.joined(), path + "/" + name) }
        lab.git("add", ".", in: path); lab.git("commit", "-qm", "More", in: path)
        for name in odd { lab.write("one\ntwo", path + "/" + name) }
        lab.git("mv", "ren.txt", "moved.txt", in: path)
        lab.write("x\n" + lab.read(path + "/moved.txt"), path + "/moved.txt")
        try fm.removeItem(atPath: path + "/gone.txt")
        lab.write("staged\n", path + "/both.txt"); lab.git("add", "both.txt", in: path); lab.write("staged\nand not\n", path + "/both.txt")
        // Staged, and then put back.
        let undone = lab.read(path + "/undone.txt")
        lab.write("other\n", path + "/undone.txt"); lab.git("add", "undone.txt", in: path); lab.write(undone, path + "/undone.txt")
        lab.write("n\n", path + "/never.txt"); lab.git("add", "never.txt", in: path); try fm.removeItem(atPath: path + "/never.txt")
        lab.git("rm", "-q", "--cached", "kept.txt", in: path); lab.write("kept, and changed\n", path + "/kept.txt")
        try Data([0, 1, 2, 10]).write(to: URL(fileURLWithPath: path + "/bin.dat"))
        chmod(path + "/script", 0o755)
        lab.git("init", "-q", "inner", in: path)
        lab.write("ignored\n", path + "/.env.local"); lab.write(".env.local\n", path + "/.git/info/exclude")
        try fm.createSymbolicLink(atPath: path + "/link", withDestinationPath: "nowhere")

        let before = lab.whole(path), count = lab.objects(path), place = await work.place(path)!
        let state = try await work.state(place)
        same(before, lab.whole(path), "Looking at what has changed changes nothing")
        check(lab.objects(path) == count, "And leaves no object behind")
        check(state.branch == "main" && state.head == lab.git("rev-parse", "HEAD", in: path) && state.unfinished == nil && state.obstacle == nil, "The branch and its last commit are known")
        check(Set(state.names) == Set(odd + ["moved.txt", "gone.txt", "both.txt", "kept.txt", "bin.dat", "script", "inner", "link"]),
              "Every file that differs from the last commit is listed, whatever its name, and none that doesn't: \(state.names)")
        for name in odd {
            let file = state.file(name)!
            check(file.kind == .created && file.fresh && file.added == 2 && file.removed == 0 && file.mark != nil && !file.partly, "A new file named \(GitPath.shown(name)) is listed with its lines")
        }
        let moved = state.file("moved.txt")!, both = state.file("both.txt")!
        check(moved.from == GitPath("ren.txt") && moved.kind == .changed && moved.added == 1 && moved.removed == 0 && moved.paths.count == 2 && moved.partly, "A renamed file is one, with both its names")
        check(both.partly && both.added == 2 && both.removed == 20, "A file staged in part says so, and counts as a whole")
        check(state.file("gone.txt")!.kind == .deleted && state.file("gone.txt")!.removed == 20 && state.file("gone.txt")!.mark == nil, "A deleted file is listed")
        check(state.file("kept.txt")!.fresh && state.file("kept.txt")!.kind == .changed, "A file taken out of the index that is still there is one that changed")
        check(state.file("bin.dat")!.added == nil && state.file("script")!.added == 0 && state.file("inner")!.kind == .nested && state.file("link")!.added == 1, "What is not text has no lines; a new mode is a change; a repository in it is told apart")

        // A project in a folder of its repository.
        for name in ["web/one", "web/two", "webs/three"] { lab.write("w\n", path + "/" + name) }
        let web = await work.place(path + "/web")!
        check(web.inner == GitPath("web") && web.top == path && web.folder == path + "/web", "A project can be a folder in its repository")
        let part = try await work.state(web), whole = try await work.state(web, whole: true)
        check(part.names == ["web/one", "web/two"] && whole.names.contains("webs/three"), "Then only what is in it is listed")

        // Repositories of other kinds.
        let empty = lab.root.path + "/empty"
        lab.git("init", "-q", "-b", "main", empty, in: lab.root.path)
        lab.write("1\n", empty + "/one"); lab.write("2\n", empty + "/two"); lab.git("add", "two", in: empty)
        let first = try await work.state(await work.place(empty)!)
        check(first.head == nil && first.branch == "main" && first.names == ["one", "two"] && first.file("two")!.added == 1, "A repository without a commit lists its files")
        let big = lab.repository("sha", "--object-format=sha256"), bigPlace = await work.place(big)!
        lab.write("b2\n", big + "/b.txt")
        let long = try await work.state(bigPlace)
        check(bigPlace.sha256 && long.head?.count == 64 && long.names == ["b.txt"], "A repository with SHA-256 names does too")
        lab.git("clone", "-q", "--bare", path, lab.root.path + "/bare.git", in: lab.root.path)
        check(GitPlace.of(lab.root.path + "/bare.git") == nil, "A bare repository has no files to commit")

        // What is under way.
        func under(_ name: String, _ words: [String], fails: Bool = true, _ options: String...) async throws -> GitState {
            let path = lab.root.path + "/" + name
            lab.run([lab.git, "init", "-q", "-b", "main"] + options + [path], in: lab.root.path)
            for (branch, text) in [("main", "1\n"), ("other", "2\n"), ("main", "3\n")] {
                lab.run([lab.git, "checkout", "-q"] + (branch == "other" ? ["-b"] : text == "3\n" ? [] : ["-B"]) + [branch], in: path)
                lab.write(text, path + "/a.txt"); lab.git("add", ".", in: path); lab.git("commit", "-qm", text, in: path)
            }
            lab.run([lab.git] + words, in: path, fails: fails)
            return try await work.state(await work.place(path)!)
        }
        let merge = try await under("merge", ["merge", "other"]), rebase = try await under("rebase", ["rebase", "other"])
        let pick = try await under("pick", ["cherry-pick", "other"]), revert = try await under("revert", ["revert", "--no-edit", "HEAD~1"])
        let bisect = try await under("bisect", ["bisect", "start"], fails: false), table = try await under("table", ["cherry-pick", "other"], "--ref-format=reftable")
        check(merge.unfinished == .merge && merge.obstacle == "A merge is under way in this repository. Finish it in the terminal first.", "A merge under way is seen")
        check(rebase.unfinished == .rebase && pick.unfinished == .cherryPick && revert.unfinished == .revert && bisect.unfinished == .bisect && table.unfinished == .cherryPick,
              "So are a rebase, a cherry-pick, a revert and a bisect, also where the refs are in a table")
        let popped = lab.repository("popped")
        lab.write("stash\n", popped + "/b.txt"); lab.git("stash", "-q", in: popped); lab.write("mine\n", popped + "/b.txt"); lab.git("commit", "-qam", "Mine", in: popped)
        lab.git("stash", "pop", in: popped, fails: true)
        let conflict = try await work.state(await work.place(popped)!)
        check(conflict.unfinished == .conflicts, "And conflicts that a stash left")
        lab.git("checkout", "-q", "--detach", in: big)
        let detached = try await work.state(bigPlace)
        check(detached.branch == nil && detached.obstacle == GitState.noBranch, "A folder on no branch says so")
    }

    // MARK: Committing

    private static func gitCommits(_ temp: URL) async throws {
        let lab = try GitLab(temp, "commits"), work = lab.work, path = lab.repository("shop")
        // The person's own: staged for one file, staged in part for another, changed, new, stashed, and a setting.
        lab.write("stashed\n", path + "/c.txt"); lab.git("stash", "-q", in: path)
        lab.write("b staged\n", path + "/b.txt"); lab.git("add", "b.txt", in: path); lab.write("b staged\nb not\n", path + "/b.txt")
        lab.write("mine\n", path + "/mine.txt"); lab.write("c changed\n", path + "/c.txt")
        lab.write("new, staged\n", path + "/n.txt"); lab.git("add", "n.txt", in: path)
        for name in odd { lab.write("one\n", path + "/" + name) }
        lab.write(lab.read(path + "/a.txt") + "10\n", path + "/a.txt")
        lab.git("config", "commit.cleanup", "strip", in: path)
        lab.hook("pre-commit", "printf '%s ' \"$GIT_LITERAL_PATHSPECS$GIT_DIR\" > \"\(lab.root.path)/seen\"", in: path)

        let place = await work.place(path)!, state = try await work.state(place)
        let staged = lab.git("diff", "--cached", in: path), files = lab.all(path + "/."), refs = lab.git("stash", "list", in: path)
        let before = lab.git("rev-parse", "HEAD", in: path)
        let ticked = state.files("a.txt") + odd.map { state.file($0)! }
        let end = await work.commit(ticked, message: "  Refuse codes that have ended  \r\n\r\n#12: a line of its own\u{1B}\n\n\n", as: state, in: place)
        let head = lab.git("rev-parse", "HEAD", in: path)
        check(end == .done(commit: lab.git("rev-parse", "--short", "HEAD", in: path)) && lab.git("rev-parse", "HEAD~", in: path) == before, "A commit is made on top of the last one")
        check(Set(lab.git("show", "--format=", "--name-only", "-z", "HEAD", in: path).split(separator: "\0").map(String.init)) == Set(odd + ["a.txt"]),
              "It has the ticked files and no other, whatever their names")
        check(lab.git("log", "-1", "--format=%B|%an|%ae", in: path) == "  Refuse codes that have ended\n\n#12: a line of its own\n|Mara Test|mara@example.invalid",
              "Its message is what was typed, a line with # too, and its author the person")
        check(lab.git("diff", "--cached", in: path) == staged && !staged.isEmpty, "What was staged of other files is staged as before, also of one staged in part")
        check(Set(lab.git("status", "--porcelain", in: path).split(separator: "\n")) == [" M c.txt", "MM b.txt", "A  n.txt", "?? mine.txt"], "The rest is as it was")
        check(lab.all(path + "/.").filter { !$0.key.hasPrefix(".git") } == files.filter { !$0.key.hasPrefix(".git") }, "No file was written")
        check(lab.git("stash", "list", in: path) == refs && !fm.fileExists(atPath: path + "/.git/index.lock"), "The stash is as it was")
        check(try fm.contentsOfDirectory(atPath: path + "/.git").allSatisfy { !$0.hasPrefix("shellstar-") && !$0.hasPrefix("next-index") }, "Nothing of the app's is left in git's folder")
        check(lab.read(lab.root.path + "/seen").hasPrefix(" ") || lab.read(lab.root.path + "/seen") == ".git ", "A hook does not inherit how the app names files")
        check(lab.git("fsck", in: path).contains("error") == false && head != before, "And the repository is sound")

        // Again with the same list: it is old now.
        let old = await work.commit(ticked, message: "Again", as: state, in: place)
        check(old == .moved && lab.git("rev-parse", "HEAD", in: path) == head, "A list from before another commit commits nothing")

        // A file staged in part is taken whole; a rename and a deletion are taken as they are.
        lab.git("mv", "c.txt", "d.txt", in: path); try fm.removeItem(atPath: path + "/a.txt")
        let second = try await work.state(place)
        let next = await work.commit(second.files("b.txt", "d.txt", "a.txt"), message: "Second", as: second, in: place)
        guard case .done(_, nil) = next else { check(false, "\(next)"); return }
        check(lab.git("show", "--format=", "--name-status", "--no-renames", "HEAD", in: path).split(separator: "\n").count == 4 && lab.git("show", "HEAD:b.txt", in: path) == "b staged\nb not"
              && lab.git("ls-tree", "--name-only", "HEAD", "a.txt", "c.txt", "d.txt", in: path) == "d.txt", "A file staged in part goes in whole, a renamed one under its new name, a deleted one out")
        check(Set(lab.git("status", "--porcelain", in: path).split(separator: "\n")) == ["A  n.txt", "?? mine.txt"], "What was not ticked is as it was")

        // A hook that rewrites what is committed, and adds a file of its own.
        lab.hook("pre-commit", "for f in one.js; do tr a-z A-Z < $f > t && mv t $f && git add $f; done; echo made > made.txt; echo o > own.txt; git add made.txt", in: path)
        lab.write("abc\n", path + "/one.js")
        let third = try await work.state(place), formatted = await work.commit(third.files("one.js"), message: "Third", as: third, in: place)
        guard case .done(_, nil) = formatted else { check(false, "\(formatted)"); return }
        check(lab.git("show", "HEAD:one.js", in: path) == "ABC" && lab.read(path + "/one.js") == "ABC\n", "A hook may write a file over as it is committed")
        check(Set(lab.git("status", "--porcelain", in: path).split(separator: "\n")) == ["A  n.txt", "?? mine.txt", "?? own.txt"], "Then nothing of it is left staged, nor of a file the hook added")

        // A project in a folder, a repository without a commit, one with SHA-256 names, a split index.
        lab.write("w\n", path + "/web/w.txt"); lab.write("o\n", path + "/out.txt")
        try fm.removeItem(atPath: path + "/.git/hooks/pre-commit")
        let web = await work.place(path + "/web")!, inWeb = try await work.state(web)
        _ = await work.commit(inWeb.changes, message: "Web", as: inWeb, in: web)
        check(lab.git("show", "--format=%s", "--name-only", "HEAD", in: path) == "Web\n\nweb/w.txt", "A project's folder commits its own files")
        for (name, options) in [("empty", []), ("sha", ["--object-format=sha256"]), ("split", ["--ref-format=reftable"])] as [(String, [String])] {
            let new = lab.root.path + "/" + name
            lab.run([lab.git, "init", "-q", "-b", "main"] + options + [new], in: lab.root.path)
            lab.git("config", "core.splitIndex", "true", in: new)
            lab.write("1\n", new + "/one"); lab.write("2\n", new + "/two"); lab.git("add", "two", in: new)
            let place = await work.place(new)!, state = try await work.state(place)
            let end = await work.commit(state.files("one"), message: "First", as: state, in: place)
            guard case .done(_, nil) = end else { check(false, "\(name): \(end)"); return }
            check(lab.git("show", "--format=%s", "--name-only", "HEAD", in: new) == "First\n\none" && lab.git("status", "--porcelain", in: new) == "A  two",
                  "The first commit of a repository leaves what was staged out and staged (\(name))")
            let again = try await work.state(place)
            _ = await work.commit(again.files("two"), message: "Second", as: again, in: place)
            check(lab.git("rev-list", "--count", "HEAD", in: new) == "2" && lab.git("status", "--porcelain", in: new) == "", "And the next one takes it (\(name))")
        }
        // A worktree has an index of its own.
        let tree = lab.worktree("fix", of: path), treePlace = await work.place(tree)!
        lab.write("t\n", tree + "/t.txt")
        let main = lab.whole(path), inTree = try await work.state(treePlace)
        _ = await work.commit(inTree.changes, message: "In the worktree", as: inTree, in: treePlace)
        check(treePlace.linked && lab.git("log", "-1", "--format=%s", "fix", in: path) == "In the worktree", "A worktree commits to its own branch")
        check(lab.whole(path)[0].files.filter { !$0.key.hasPrefix(".git/") } == main[0].files.filter { !$0.key.hasPrefix(".git/") } && lab.all(path)[".git/index"] == main[0].files[".git/index"],
              "And the repository's own folder and index are as they were")

        // Files that a filter keeps elsewhere, as Git LFS does. The program is only in the shell's PATH.
        lab.program("sed s/plain/stored/", lab.bin + "/clean-it"); lab.program("sed s/stored/plain/", lab.bin + "/smudge-it")
        let lfs = lab.repository("lfs")
        lab.git("config", "filter.big.clean", "clean-it", in: lfs); lab.git("config", "filter.big.smudge", "smudge-it", in: lfs); lab.git("config", "filter.big.required", "true", in: lfs)
        lab.write("*.big filter=big\n", lfs + "/deep/.gitattributes"); lab.write("plain\n", lfs + "/deep/x.big")
        let fenced = Shared(0)
        var filtering = work
        filtering.fence = { command, _ in fenced.update { $0 += 1 }; return command }
        let lfsPlace = await filtering.place(lfs)!, lfsState = try await filtering.state(lfsPlace)
        check(lfsPlace.filtered && fenced.get() >= 2, "A repository whose files go through a program is read inside the fence")
        _ = await filtering.commit(lfsState.changes, message: "Big", as: lfsState, in: lfsPlace)
        check(lab.git("cat-file", "blob", "HEAD:deep/x.big", in: lfs) == "stored" && lab.read(lfs + "/deep/x.big") == "plain\n", "And its files are committed through it")
        let settled = try await filtering.state(lfsPlace)
        check(settled.changes.isEmpty, "After that nothing is left to commit")
    }

    private static func gitCommitFailures(_ temp: URL) async throws {
        let lab = try GitLab(temp, "failures"), path = lab.repository("shop")
        var work = lab.work
        lab.write("stashed\n", path + "/c.txt"); lab.git("stash", "-q", in: path)
        lab.write("b staged\n", path + "/b.txt"); lab.git("add", "b.txt", in: path); lab.write("b staged\nb not\n", path + "/b.txt")
        lab.write("mine\n", path + "/mine.txt"); lab.write("new\n", path + "/new.txt"); lab.write("changed\n", path + "/a.txt")
        let place = await work.place(path)!
        var state = try await work.state(place)
        /// One try that has to leave everything as it was.
        func fails(_ label: String, _ wanted: (GitCommitEnd) -> Bool, files: [String] = ["a.txt", "b.txt", "new.txt"], message: String = "Text", as seen: GitState? = nil,
                   prepare: () throws -> Void = {}) async throws {
            try prepare()
            let before = lab.whole(path), head = lab.git("rev-parse", "HEAD", in: path)
            let end = await work.commit(files.map { state.file($0)! }, message: message, as: seen ?? state, in: place)
            check(wanted(end), "\(label): \(end)")
            same(before, lab.whole(path), label + ": files, index, branches, stash and settings are as they were")
            check(lab.git("rev-parse", "HEAD", in: path) == head, label + ": no commit")
        }
        func failed(_ text: String) -> (GitCommitEnd) -> Bool { { $0 == .failed(text) } }

        for hook in ["pre-commit", "prepare-commit-msg", "commit-msg"] {
            lab.hook(hook, "echo 'src/a.ts'; printf '\\033[31m  12:3  error\\033[0m  no-magic\\n' >&2; git status > /dev/null; exit 3", in: path)
            try await fails("A \(hook) hook that refuses", { $0 == .refused(hook: hook, output: ["src/a.ts", "  12:3  error  no-magic"]) })
            try fm.removeItem(atPath: path + "/.git/hooks/" + hook)
        }
        lab.hook("reference-transaction", "[ \"$1\" = prepared ] && [ -n \"$REFUSE\" ] && exit 1; exit 0", in: path)
        work.environment["REFUSE"] = "yes"
        try await fails("A reference-transaction hook that refuses", { if case .refused("reference-transaction", _) = $0 { true } else { false } })
        work.environment["REFUSE"] = nil
        try fm.removeItem(atPath: path + "/.git/hooks/reference-transaction")
        lab.git("config", "commit.gpgsign", "true", in: path); lab.git("config", "gpg.program", "/usr/bin/false", in: path)
        try await fails("A signature that fails", { if case .failed(let text) = $0 { text.hasPrefix("git: fatal: failed to write commit object") } else { false } })
        work.fence = { command, _ in ["/usr/bin/env"] + command }
        try await fails("A signature that fails in the fence", failed(GitWork.unsigned))
        work.fence = { _, _ in nil }
        try await fails("A fence that can't be put up", failed(GitAnswer.unfenced))
        work.fence = { command, _ in command }
        lab.git("config", "--unset", "commit.gpgsign", in: path); lab.git("config", "--unset", "gpg.program", in: path)

        try "".write(toFile: lab.home + "/.gitconfig", atomically: true, encoding: .utf8)
        try await fails("No name and no email", failed(GitWork.nameless))
        try "[user]\n\tname = Mara Test\n\temail = mara@example.invalid\n".write(toFile: lab.home + "/.gitconfig", atomically: true, encoding: .utf8)

        try await fails("An empty message", failed(GitWork.nothing), message: " \n\t\n")
        try await fails("No files", failed(GitWork.nothing), files: [])
        lab.write("", path + "/.git/index.lock")
        try await fails("Another git at work", failed(GitWork.locked))
        try fm.removeItem(atPath: path + "/.git/index.lock")

        // The disk is full: git can write no file longer than a block.
        lab.program("while [ \"$1\" != -c ]; do shift; done\nulimit -f 8\nshift; script=$1; shift 2; eval \"$script\"", lab.bin + "/full")
        var random = SystemRandomNumberGenerator()
        try Data((0 ..< 200_000).map { _ in UInt8.random(in: 0 ... 255, using: &random) }).write(to: URL(fileURLWithPath: path + "/a.txt"))
        state = try await work.state(place)
        work.shell = ChatShell(path: lab.bin + "/full", flags: ["-l"])
        try await fails("A disk that is full", { if case .failed = $0 { true } else { false } })
        work = lab.work

        // A hook that never ends: git is stopped with its lock in its hand.
        lab.hook("pre-commit", "echo began > \"\(lab.root.path)/began\"; while :; do sleep 0.05; done", in: path)
        var patience = 1
        repeat {
            work.patience = .seconds(patience)
            patience *= 2
            try await fails("A hook that never ends") { $0 == .failed("The repository's pre-commit hook did not finish in time. Nothing was committed.") || $0 == .failed("git did not finish in time. Nothing was committed.") }
        } while !fm.fileExists(atPath: lab.root.path + "/began")
        // And one that can't be stopped but by force, so that git leaves its things behind.
        lab.program("trap '' INT HUP TERM\nexec \"$@\"", lab.bin + "/deaf")
        work.fence = { command, _ in ["deaf"] + command }
        try fm.removeItem(atPath: lab.root.path + "/began")
        patience = 1
        repeat {
            work.patience = .seconds(patience)
            patience *= 2
            try await fails("A git that has to be killed") { if case .failed(let text) = $0 { text.hasSuffix(" did not finish in time. Nothing was committed.") } else { false } }
        } while !fm.fileExists(atPath: lab.root.path + "/began")
        work = lab.work
        // The person stops it: before git has begun, and in the hook, which goes too.
        lab.hook("pre-commit", "echo $$ > \"\(lab.root.path)/hook\"; while :; do sleep 0.05; done", in: path)
        work.patience = .seconds(180)
        for early in [true, false] {
            let going = GitRun(), before = lab.whole(path)
            try? fm.removeItem(atPath: lab.root.path + "/hook")
            if early { going.stop() }
            let stopping = Task {
                guard !early else { return (String?.none, true) }
                return await lab.stopsSoon(going)
            }
            let end = await work.commit(["a.txt", "b.txt", "new.txt"].map { state.file($0)! }, message: "Text", as: state, in: place, going: going), (hook, soon) = await stopping.value
            check(soon, "Stop ends git and the hook, long before their time is over")
            check(end == .failed("Stopped. Nothing was committed."), "A commit that the person stops \(early ? "at once" : "while a hook hangs"): \(end)")
            check(hook == (early ? nil : "pre-commit"), "The hook it was at is known: \(hook ?? "none")")
            same(before, lab.whole(path), "And all is as it was")
        }
        work = lab.work
        try fm.removeItem(atPath: path + "/.git/hooks/pre-commit")

        // Something changed since the list was shown.
        let shown = state
        lab.write("changed again\n", path + "/a.txt")
        try await fails("A file changed since it was listed", { $0 == .moved }, as: shown)
        try await fails("One that is not ticked may", { if case .moved = $0 { true } else { false } }, files: ["a.txt"], as: shown)
        state = try await work.state(place)
        lab.write("b staged\nb not\nand more\n", path + "/b.txt")
        lab.git("checkout", "-q", "-b", "elsewhere", in: path)
        try await fails("Another branch than the one shown", { $0 == .moved }, files: ["a.txt"])
        lab.git("checkout", "-q", "main", in: path)
        let end = await work.commit(state.files("a.txt"), message: "Now", as: state, in: place)
        guard case .done = end else { check(false, "\(end)"); return }
        check(lab.git("show", "--format=", "--name-only", "HEAD", in: path) == "a.txt", "Another file may change meanwhile, and stays out")

        // A git that ends badly after the commit was made did commit.
        lab.hook("post-commit", "kill -9 $PPID", in: path)
        lab.write("once more\n", path + "/a.txt")
        state = try await work.state(place)
        let killed = await work.commit(state.files("a.txt"), message: "Once more", as: state, in: place)
        guard case .done = killed else { check(false, "\(killed)"); return }
        check(lab.git("log", "-1", "--format=%s", in: path) == "Once more" && !lab.git("status", "--porcelain", in: path).contains("a.txt"), "A commit that was made is never told as one that wasn't")
        try fm.removeItem(atPath: path + "/.git/hooks/post-commit")

        // Nothing is committed in the middle of something.
        lab.git("stash", "-q", "-u", in: path)
        lab.git("bisect", "start", in: path)
        lab.write("x\n", path + "/a.txt")
        state = try await work.state(place)
        try await fails("In the middle of a bisect", failed(state.unfinished!.words), files: ["a.txt"])
        lab.git("bisect", "reset", in: path); lab.git("checkout", "-q", "--detach", in: path)
        state = try await work.state(place)
        try await fails("On no branch", failed(GitState.noBranch), files: ["a.txt"])
    }

    // MARK: Secrets

    private static func gitSecrets(_ temp: URL) async throws {
        let secret = [".env", ".env.local", "web/.ENV", ".env.production", "prod.env", "server.pem", "keys/tls.key", "id_rsa", "ID_ED25519", ".netrc", ".npmrc", "credentials", "credentials.json",
                      "config/secrets.yml", ".ssh/config", ".aws/anything", "service-account-prod.json", "release.keystore", "a.p12", "terraform.tfstate", ".secrets", ".git-credentials"]
        let plain = [".env.example", ".env.sample", ".env.template", "id_rsa.pub", "keyboard.ts", "environment.ts", "monkey", "key.ts", "src/env.ts", "identity.swift", "secretary.md", "pem.md", "id.txt"]
        for name in secret { check(GitSecret.likely(GitPath(name)), "\(name) looks like a secret") }
        for name in plain { check(!GitSecret.likely(GitPath(name)), "\(name) does not look like a secret") }
        check(GitChange(path: GitPath("notes.txt"), from: GitPath(".env")).secret, "A renamed secret is one still")
    }

    // MARK: Trying a merge

    /// A repository with a worktree on `fix` that has one commit more: `a.txt` changed and `new/n.txt` new.
    static func pair(_ lab: GitLab, _ name: String = "shop") -> (shop: String, tree: String) {
        let shop = lab.repository(name), tree = lab.worktree("fix", of: shop)
        lab.write("one\n2\n3\n4\n5\n6\n7\n8\n9\n", tree + "/a.txt"); lab.write("n\n", tree + "/new/n.txt")
        lab.git("add", ".", in: tree); lab.git("commit", "-qm", "Fix", in: tree)
        return (shop, tree)
    }

    private static func gitTries(_ temp: URL) async throws {
        let lab = try GitLab(temp, "tries"), work = lab.work, (shop, tree) = pair(lab)
        let place = await work.place(tree)!
        /// One try, which has to leave everything as it was.
        func tries(_ label: String, _ work: GitWork, working: @escaping @Sendable (String) async -> Bool = { _ in false }, _ wanted: (GitMergeTry) -> Bool) async throws {
            let before = lab.whole(shop, tree), count = lab.objects(shop)
            let tried = try await work.tryMerge(place, working: working)
            check(wanted(tried), "\(label): \(tried.finding)")
            same(before, lab.whole(shop, tree), label + ": the try changes nothing")
            check(lab.objects(shop) == count, label + ": and leaves no object behind")
        }
        func clean(_ tried: GitMergeTry) -> Bool { if case .clean = tried.finding { true } else { false } }

        try await tries("A branch that only went on", work) {
            clean($0) && $0.branch == "fix" && $0.target == "main" && $0.commits == 1 && $0.files == 2 && $0.into.top == shop && $0.base == lab.git("rev-parse", "main", in: shop) && $0.tip == lab.git("rev-parse", "fix", in: shop)
        }
        try await tries("A chat working in the shop", work, working: { $0 == shop }) { $0.finding == .working }
        try await tries("A chat working elsewhere", work, working: { $0 != shop }, clean)
        // An older git, and none that can tell.
        lab.program("[ \"$1\" = --version ] && { echo 'git version 2.37.1 (Test)'; exit; }\nexec \"\(lab.git)\" \"$@\"", lab.bin + "/old-git")
        var old = work
        old.tool = lab.bin + "/old-git"
        try await tries("git before 2.38", old) { $0.finding == .obstacle("Merge Back needs git 2.38 or later.") }
        lab.write("x\n", tree + "/x.txt"); lab.write("x\n", tree + "/y.txt")
        try await tries("Files that are not committed", work) { $0.finding == .uncommitted([GitPath("x.txt"), GitPath("y.txt")]) && $0.left.isEmpty }
        lab.write("KEY=1\n", tree + "/.env.local")
        try await tries("A secret beside them", work) { $0.finding == .uncommitted([GitPath("x.txt"), GitPath("y.txt")]) }
        for name in ["x.txt", "y.txt"] { try fm.removeItem(atPath: tree + "/" + name) }
        try await tries("A new secret alone stays behind, by its name", work) { clean($0) && $0.left == [GitPath(".env.local")] }
        lab.git("add", ".env.local", in: tree)
        try await tries("Once it is staged it is the person's to decide", work) { $0.finding == .uncommitted([GitPath(".env.local")]) }
        lab.git("rm", "-q", "--cached", ".env.local", in: tree)
        try fm.removeItem(atPath: tree + "/.env.local")

        // The person's own in the shop.
        lab.write("mine\n", shop + "/c.txt"); lab.write("mine\n", shop + "/mine.txt")
        try await tries("Changes to other files", work, clean)
        lab.write("mine\n", shop + "/a.txt")
        try await tries("Changes to the same file", work) { $0.finding == .inTheWay([GitPath("a.txt")]) }
        lab.git("add", "a.txt", in: shop)
        try await tries("The same, staged", work) { $0.finding == .inTheWay([GitPath("a.txt")]) }
        lab.git("reset", "-q", in: shop); lab.git("checkout", "-q", "a.txt", in: shop)
        lab.git("add", "c.txt", in: shop)
        try await tries("Another file staged, and the branch only goes on", work, clean)
        lab.git("config", "merge.ff", "false", in: shop)
        try await tries("Another file staged, and a merge commit is wanted", work) { $0.finding == .inTheWay([GitPath("c.txt")]) }
        lab.git("config", "--unset", "merge.ff", in: shop)
        lab.write("d\n", shop + "/d.txt"); lab.git("add", "d.txt", in: shop); lab.git("commit", "-qm", "D", "d.txt", in: shop)
        try await tries("Another file staged, and the two have to be joined", work) { $0.finding == .inTheWay([GitPath("c.txt")]) }
        lab.git("reset", "-q", in: shop)
        lab.write("mine\n", shop + "/new/n.txt")
        try await tries("A file of the person's where a new one comes", work) { $0.finding == .inTheWay([GitPath("new/n.txt")]) }
        lab.write("new/\n", shop + "/.git/info/exclude")
        try await tries("The same, and git ignores it", work) { $0.finding == .inTheWay([GitPath("new/n.txt")]) }
        try fm.removeItem(atPath: shop + "/new"); lab.write("a file\n", shop + "/new"); lab.write("new\n", shop + "/.git/info/exclude")
        try await tries("An ignored file where a folder comes", work) { $0.finding == .inTheWay([GitPath("new")]) }
        try fm.removeItem(atPath: shop + "/new"); lab.write("", shop + "/.git/info/exclude")
        try await tries("With it gone", work, clean)

        // A folder of ignored files where a file comes, and a file that only changes its case.
        lab.write("f\n", tree + "/out"); lab.git("mv", "b.txt", "B.TXT", in: tree); lab.git("add", ".", in: tree); lab.git("commit", "-qm", "Out", in: tree)
        try await tries("A file that only changes its case", work, clean)
        lab.write("made\n", shop + "/out/made"); lab.write("out/\n", shop + "/.git/info/exclude")
        try await tries("A folder of ignored files where a file comes", work) { $0.finding == .inTheWay([GitPath("out")]) }
        try fm.removeItem(atPath: shop + "/out")

        // Conflicts.
        lab.write("uno\n2\n3\n4\n5\n6\n7\n8\n9\n", shop + "/a.txt"); lab.git("commit", "-qm", "Uno", "a.txt", in: shop)
        try await tries("Both changed the same lines", work) { $0.finding == .conflicts([GitPath("a.txt")]) && $0.commits == 2 && $0.files == 4 }
        lab.git("checkout", "-q", "--detach", in: shop)
        let words = try? await work.tryMerge(place)
        check(words == nil, "A shop with no branch open has nothing to merge into")
        lab.git("checkout", "-q", "main", in: shop); lab.git("bisect", "start", in: shop)
        try await tries("A bisect under way in the shop", work) { $0.finding == .obstacle(GitState.Unfinished.bisect.words) }
        lab.git("bisect", "reset", in: shop)

        // Merged already, and squashed.
        lab.git("reset", "-q", "--hard", "fix", in: shop)
        try await tries("Everything there already", work) { $0.finding == .merged(squashed: false) }
        lab.git("reset", "-q", "--hard", "HEAD~2", in: shop); lab.git("merge", "-q", "--squash", "fix", in: shop); lab.git("commit", "-qm", "All of it", in: shop)
        try await tries("Everything there by what is in the files", work) { $0.finding == .merged(squashed: true) }
        let main = await work.place(shop)!
        let own = try? await work.tryMerge(main)
        check(own == nil, "The repository's own folder has nowhere to merge back to")
    }

    // MARK: Merging

    private static func gitMerges(_ temp: URL) async throws {
        let lab = try GitLab(temp, "merges"), work = lab.work, (shop, tree) = pair(lab)
        let place = await work.place(tree)!, start = lab.git("rev-parse", "--short", "main", in: shop)
        lab.write("stashed\n", shop + "/c.txt"); lab.git("stash", "-q", in: shop)
        lab.write("b staged\n", shop + "/b.txt"); lab.git("add", "b.txt", in: shop); lab.write("mine\n", shop + "/mine.txt")
        lab.git("config", "branch.main.mergeOptions", "--squash", in: shop); lab.git("config", "merge.autoStash", "true", in: shop)
        let staged = lab.git("diff", "--cached", in: shop), stash = lab.git("stash", "list", in: shop)
        let tried = try await work.tryMerge(place), end = await work.merge(tried)
        check(end == .done(before: start) && lab.git("rev-parse", "main", in: shop) == lab.git("rev-parse", "fix", in: shop), "A branch that only went on is moved on to: \(end)")
        check(lab.read(shop + "/a.txt").hasPrefix("one\n") && lab.read(shop + "/new/n.txt") == "n\n" && lab.git("diff", "--cached", in: shop) == staged && lab.git("stash", "list", in: shop) == stash
              && lab.read(shop + "/mine.txt") == "mine\n", "Its files come, and the person's own stay as they were, staged and stashed too")

        // Two that have to be joined, with changes of the person's beside.
        lab.git("commit", "-qm", "B", in: shop); lab.write("c, not committed\n", shop + "/c.txt")
        lab.write("t\n", tree + "/t.txt"); lab.git("add", ".", in: tree); lab.git("commit", "-qm", "T", in: tree)
        let second = try await work.tryMerge(place), joined = await work.merge(second), base = lab.git("rev-parse", "main~", in: shop)
        guard case .done = joined else { check(false, "\(joined)"); return }
        check(lab.git("log", "-1", "--format=%s|%p", "main", in: shop).hasPrefix("Merge branch 'fix'|") && lab.git("rev-parse", "main^2", in: shop) == second.tip && base == second.base,
              "Two that went apart are joined by a merge commit")
        check(Set(lab.git("status", "--porcelain", in: shop).split(separator: "\n")) == [" M c.txt", "?? mine.txt"] && lab.read(shop + "/c.txt") == "c, not committed\n", "And the person's changes are as they were")
        check(lab.git("log", "-1", "--format=%s", "fix", in: shop) == "T" && lab.git("remote", in: shop) == "", "The branch stays where it was, and nothing is pushed")
        let nothing = await work.merge(second)
        if case .moved(let now) = nothing { check(now.finding == .merged(squashed: false), "Merging it again does nothing") } else { check(false, "\(nothing)") }

        // Names that mean something to a shell, to git or to its settings.
        for branch in ["feat/it's=\"$(touch>x)\"", "ž-veja"] {
            let folder = shop + "-worktrees/odd " + Git.slug(branch)
            lab.git("worktree", "add", "-q", "-b", branch, folder, in: shop)
            lab.write("o\n", folder + "/" + Git.slug(branch)); lab.git("add", ".", in: folder); lab.git("commit", "-qm", "Odd", in: folder)
            let end = await work.merge(try await work.tryMerge(await work.place(folder)!))
            guard case .done = end else { check(false, "\(branch): \(end)"); return }
            check(fm.fileExists(atPath: shop + "/" + Git.slug(branch)) && !fm.fileExists(atPath: shop + "/x"), "A branch named \(branch) is merged like any other")
        }
    }

    private static func gitMergeFailures(_ temp: URL) async throws {
        let lab = try GitLab(temp, "undone"), (shop, tree) = pair(lab)
        var work = lab.work
        lab.write("stashed\n", shop + "/c.txt"); lab.git("stash", "-q", in: shop)
        lab.write("b\n2\n", shop + "/b.txt"); lab.git("commit", "-qm", "B", "b.txt", in: shop)
        lab.write("not committed\n", shop + "/c.txt"); lab.write("mine\n", shop + "/mine.txt")
        lab.write("z\n", tree + "/z.slow"); lab.git("add", ".", in: tree); lab.git("commit", "-qm", "Z", in: tree)
        lab.git("update-ref", "ORIG_HEAD", "HEAD~", in: shop)
        let place = await work.place(tree)!
        /// One merge that has to leave everything as it was. The index is compared by its entries: git writes the files' dates anew.
        func fails(_ label: String, tried: GitMergeTry? = nil, working: @escaping @Sendable (String) async -> Bool = { _ in false }, _ wanted: (GitMergeEnd) -> Bool) async throws {
            var known = tried
            if known == nil { known = try await work.tryMerge(place) }
            func whole() -> [GitLab.Whole] {
                lab.whole(shop, tree).map { GitLab.Whole(files: $0.files.filter { $0.key != ".git/index" }, refs: $0.refs + lab.git("ls-files", "--stage", "-v", in: shop) + lab.git("status", "--porcelain=v2", in: shop)) }
            }
            let before = whole(), end = await work.merge(known!, working: working)
            check(wanted(end), "\(label): \(end)")
            same(before, whole(), label + ": files, index, branches, stash and settings are as they were")
        }
        for hook in ["pre-merge-commit", "commit-msg"] {
            lab.hook(hook, "echo 'not today'; exit 1", in: shop)
            try await fails("A \(hook) hook that refuses", { $0 == .refused(hook: hook, output: ["not today", "Not committing merge; use 'git commit' to complete the merge."]) || $0 == .refused(hook: hook, output: ["not today"]) })
            try fm.removeItem(atPath: shop + "/.git/hooks/" + hook)
        }
        lab.git("config", "commit.gpgsign", "true", in: shop); lab.git("config", "gpg.program", "/usr/bin/false", in: shop)
        try await fails("A signature that fails") { if case .failed(let text) = $0 { text.contains("failed to write commit object") } else { false } }
        work.fence = { command, _ in ["/usr/bin/env"] + command }
        try await fails("A signature that fails in the fence") { $0 == .failed(GitWork.unsigned) }
        work.fence = { _, _ in nil }
        try await fails("A fence that can't be put up") { $0 == .failed(GitAnswer.unfenced) }
        work.fence = { command, _ in command }
        lab.git("config", "--unset", "commit.gpgsign", in: shop); lab.git("config", "--unset", "gpg.program", in: shop)
        lab.git("config", "merge.ff", "only", in: shop)
        try await fails("A repository that only moves on") { if case .failed(let text) = $0 { text.hasPrefix("git: fatal: Not possible to fast-forward") } else { false } }
        lab.git("config", "--unset", "merge.ff", in: shop)
        lab.write("", shop + "/.git/index.lock")
        try await fails("Another git at work") { $0 == .failed(GitWork.locked) }
        try fm.removeItem(atPath: shop + "/.git/index.lock")
        let calls = Shared(0)
        try await fails("A chat that begins to work right before", working: { _ in calls.update { $0 += 1 }; return calls.get() > 1 }) { if case .moved(let now) = $0 { now.finding == .working } else { false } }

        // A git that is stopped while it writes the files. A filter that never ends holds it there.
        lab.program("echo began > \"\(lab.root.path)/began\"; while :; do sleep 0.05; done", lab.bin + "/slow")
        lab.git("config", "filter.slow.smudge", "slow", in: shop); lab.write("*.slow filter=slow\n", shop + "/.git/info/attributes")
        let filtered = await work.place(tree)!
        lab.program("trap '' INT HUP TERM\nexec \"$@\"", lab.bin + "/deaf")
        for deaf in [false, true] {
            if deaf { work.fence = { command, _ in ["deaf"] + command } }
            var patience = 2
            try? fm.removeItem(atPath: lab.root.path + "/began")
            repeat {
                // Only the merge is cut off: what puts the folder back has its own time, as in the app.
                work.mergePatience = .seconds(patience)
                patience *= 2
                let tried = try await work.tryMerge(filtered)
                // Taking it back runs no filter over files that are the shop's own.
                try await fails(deaf ? "A git killed half way" : "A git stopped half way", tried: tried) { if case .failed(let text) = $0 { text.hasPrefix("git did not finish in time. Nothing was merged.") } else { false } }
                try? fm.removeItem(atPath: shop + "/.git/index.lock")
            } while !fm.fileExists(atPath: lab.root.path + "/began")
        }
        work = lab.work
        lab.git("config", "--remove-section", "filter.slow", in: shop); try fm.removeItem(atPath: shop + "/.git/info/attributes")

        // The person stops a merge while a hook hangs.
        lab.hook("pre-merge-commit", "echo $$ > \"\(lab.root.path)/hook\"; while :; do sleep 0.05; done", in: shop)
        try? fm.removeItem(atPath: lab.root.path + "/hook")
        work.mergePatience = .seconds(180)
        let going = GitRun(), stood = lab.git("ls-files", "--stage", "-v", in: shop) + lab.git("status", "--porcelain=v2", in: shop) + lab.git("for-each-ref", in: shop)
        let stopping = Task {
            return await lab.stopsSoon(going)
        }
        let halted = await work.merge(try await work.tryMerge(place), going: going), (at, soon) = await stopping.value
        check(soon, "Stop ends git and the hook of a merge, long before their time is over")
        check(halted == .failed("Stopped. Nothing was merged.") && at == "pre-merge-commit", "A merge that the person stops while a hook hangs: \(halted), \(at ?? "no hook")")
        check(stood == lab.git("ls-files", "--stage", "-v", in: shop) + lab.git("status", "--porcelain=v2", in: shop) + lab.git("for-each-ref", in: shop) && !fm.fileExists(atPath: shop + "/.git/MERGE_HEAD"), "And all is as it was")
        work = lab.work
        try fm.removeItem(atPath: shop + "/.git/hooks/pre-merge-commit"); lab.git("update-ref", "ORIG_HEAD", "HEAD~", in: shop)

        // So is what they write in a file of the merge's while git is still at it, before there is a merge that could be ended.
        lab.git("config", "filter.slow.smudge", "slow", in: shop); lab.write("*.slow filter=slow\n", shop + "/.git/info/attributes")
        for (label, line) in [("under what the merge has of it", "echo mine >> a.txt"), ("over all of it", "echo mine > a.txt")] {
            lab.program("cd '\(shop)'; \(line); while :; do sleep 0.05; done", lab.bin + "/slow")
            let whole = lab.git("ls-files", "--stage", "-v", in: shop) + lab.git("status", "--porcelain=v2", in: shop)
            work.mergePatience = .seconds(3)
            let end = await work.merge(try await work.tryMerge(place)), at = lab.git("rev-parse", "--short", "main", in: shop)
            check(lab.read(shop + "/a.txt").hasSuffix("mine\n"), "What is written \(label) while git writes the files is not written over: \(end)")
            let restore = "git -C '\(shop)' restore --source=\(at) -- a.txt"
            check(end == .half("git stopped half way, and shop could not be put back as it was: look at a.txt. main has not moved: it is at \(at). This brings a.txt back, without what was changed in it since:", command: restore), "And it is told, with what brings the file back: \(end)")
            lab.run(["/bin/sh", "-c", restore], in: lab.root.path)
            check(whole == lab.git("ls-files", "--stage", "-v", in: shop) + lab.git("status", "--porcelain=v2", in: shop), "Which it does")
            work.mergePatience = nil
        }
        lab.git("config", "--remove-section", "filter.slow", in: shop); try fm.removeItem(atPath: shop + "/.git/info/attributes")
        // What the person writes while a hook runs is theirs, whatever the hook says then.
        lab.hook("pre-merge-commit", "echo 'gone on' > c.txt; mkdir -p later; echo new > later/new.txt; exit 1", in: shop)
        let meanwhile = await work.merge(try await work.tryMerge(place))
        check(meanwhile == .refused(hook: "pre-merge-commit", output: []), "Refused, and no more than that, when the person wrote meanwhile: \(meanwhile)")
        check(lab.read(shop + "/c.txt") == "gone on\n" && lab.read(shop + "/later/new.txt") == "new\n", "What the person wrote while the hook ran is not written over")
        check(lab.read(shop + "/a.txt").hasPrefix("1\n") && !fm.fileExists(atPath: shop + "/new") && !fm.fileExists(atPath: shop + "/.git/MERGE_HEAD"), "And the merge is taken back around it")
        lab.write("not committed\n", shop + "/c.txt"); try fm.removeItem(atPath: shop + "/later")
        // Another git has a lock for a moment, as an editor's has.
        lab.hook("pre-merge-commit", "touch \"$GIT_DIR/ORIG_HEAD.lock\" .git/ORIG_HEAD.lock; (sleep 1; rm -f .git/ORIG_HEAD.lock) > /dev/null 2>&1 & exit 1", in: shop)
        try await fails("A lock that another git has for a moment") { if case .refused(hook: "pre-merge-commit", _) = $0 { true } else { false } }
        // A file the merge has changed, which the person goes on with: git does not take that merge back. What is said to do then does.
        lab.hook("pre-merge-commit", "echo mine >> a.txt; exit 1", in: shop)
        let whole = lab.git("ls-files", "--stage", "-v", in: shop) + lab.git("status", "--porcelain=v2", in: shop), stuck = await work.merge(try await work.tryMerge(place))
        let abort = "git -C '\(shop)' merge --abort"
        check(stuck == .half("git stopped half way, and shop could not be put back as it was: look at a.txt. main has not moved: it is at \(lab.git("rev-parse", "--short", "main", in: shop)). The merge is still open there. This ends it, once what you changed there is out of the way:", command: abort),
              "A merge that can't be taken back is told with what to do: \(stuck)")
        check(lab.read(shop + "/a.txt").hasSuffix("mine\n"), "And what the person wrote is there")
        lab.git("restore", "a.txt", in: shop); lab.run(["/bin/sh", "-c", abort], in: lab.root.path)
        check(whole == lab.git("ls-files", "--stage", "-v", in: shop) + lab.git("status", "--porcelain=v2", in: shop) && !fm.fileExists(atPath: shop + "/.git/MERGE_HEAD"), "The command that is told brings the folder back")
        lab.git("update-ref", "ORIG_HEAD", "HEAD~", in: shop)
        // A lock that nobody takes away.
        lab.hook("pre-merge-commit", "touch .git/index.lock; exit 1", in: shop)
        let held = await work.merge(try await work.tryMerge(place))
        if case .half(let words, command: abort) = held { check(words.contains("git left its lock behind: delete ") && words.hasSuffix("The merge is still open there. This ends it:"), "A lock that stays is named: \(words)") } else { check(false, "\(held)") }
        try fm.removeItem(atPath: shop + "/.git/index.lock"); lab.run(["/bin/sh", "-c", abort], in: lab.root.path)
        check(whole == lab.git("ls-files", "--stage", "-v", in: shop) + lab.git("status", "--porcelain=v2", in: shop) && !fm.fileExists(atPath: shop + "/.git/MERGE_HEAD"), "Without it the command that is told brings the folder back")
        lab.git("update-ref", "ORIG_HEAD", "HEAD~", in: shop)
        // The same where git was killed before it noted that a merge is open: only what is staged is left of it.
        lab.hook("pre-merge-commit", "touch .git/index.lock; kill -9 $PPID", in: shop)
        let staged = await work.merge(try await work.tryMerge(place)), reset = "git -C '\(shop)' reset"
        if case .half(let words, command: reset) = staged {
            check(words.contains("git left its lock behind: delete ") && words.hasSuffix(" What is staged is not as it was. This takes all of it back out, and changes no file:") && !words.contains("look at"), "What is staged, and no file, is told: \(words)")
        } else { check(false, "\(staged)") }
        try fm.removeItem(atPath: shop + "/.git/index.lock"); lab.run(["/bin/sh", "-c", reset], in: lab.root.path)
        check(whole == lab.git("ls-files", "--stage", "-v", in: shop) + lab.git("status", "--porcelain=v2", in: shop), "That command brings the folder back too")
        lab.git("update-ref", "ORIG_HEAD", "HEAD~", in: shop)
        // A Mac on which no git starts any more, as one that has run out of open files: for a moment, and for longer.
        let gone = lab.root.path + "/gone"
        lab.program("[ -e \"\(gone)\" ] && exit 71\nexec \"\(lab.git)\" \"$@\"", lab.bin + "/fails")
        work.tool = lab.bin + "/fails"
        lab.hook("pre-merge-commit", "touch \"\(gone)\"; (sleep 2; rm \"\(gone)\") > /dev/null 2>&1 & exit 1", in: shop)
        try await fails("A Mac that starts no git for a moment") { if case .refused(hook: "pre-merge-commit", _) = $0 { true } else { false } }
        lab.hook("pre-merge-commit", "touch \"\(gone)\"; exit 1", in: shop)
        work.pauses = [0.1]
        let silent = await work.merge(try await work.tryMerge(place))
        if case .half(let words, command: nil) = silent { check(words.hasSuffix("Shellstar looks again when you next open it."), "One that starts none for longer: \(words)") } else { check(false, "\(silent)") }
        try fm.removeItem(atPath: gone); try fm.removeItem(atPath: shop + "/.git/hooks/pre-merge-commit")
        check(fm.fileExists(atPath: shop + "/.git/MERGE_HEAD"), "The merge is open then")
        work = lab.work
        let later = await work.recover(tree)
        check(later.count == 1 && later[0].left.isEmpty && !later[0].unsure && later[0].text.hasSuffix("Nothing was merged, and shop is as it was."), "The next start takes it back: \(later.map(\.text))")
        check(whole == lab.git("ls-files", "--stage", "-v", in: shop) + lab.git("status", "--porcelain=v2", in: shop) && lab.read(shop + "/c.txt") == "not committed\n" && !fm.fileExists(atPath: shop + "/.git/MERGE_HEAD")
              && lab.git("rev-parse", "ORIG_HEAD", in: shop) == lab.git("rev-parse", "HEAD~", in: shop), "And all is as it was")

        // The disk is full half way: a file longer than what may be written.
        var random = SystemRandomNumberGenerator()
        try Data((0 ..< 60_000).map { _ in UInt8.random(in: 0 ... 255, using: &random) }).write(to: URL(fileURLWithPath: tree + "/m.bin"))
        lab.git("add", ".", in: tree); lab.git("commit", "-qm", "M", in: tree)
        lab.program("while [ \"$1\" != -c ]; do shift; done\nulimit -f 30\nshift; script=$1; shift 2; eval \"$script\"", lab.bin + "/full")
        work.shell = ChatShell(path: lab.bin + "/full", flags: ["-l"])
        try await fails("A disk that is full") { if case .failed = $0 { true } else { false } }
        work = lab.work

        // The same, where git goes on after it: it sets the folder back to the last commit, and can't put the person's own
        // changes on again. A long file of theirs would be cut off.
        lab.program("while [ \"$1\" != -c ]; do shift; done\ntrap '' XFSZ\nulimit -f 30\nshift; script=$1; shift 2; eval \"$script\"", lab.bin + "/fuller")
        work.shell = ChatShell(path: lab.bin + "/fuller", flags: ["-l"])
        lab.write("d\n", shop + "/gone/only.txt"); lab.git("add", "gone", in: shop); lab.git("commit", "-qm", "Gone", in: shop); try fm.removeItem(atPath: shop + "/gone/only.txt")
        lab.write(String(repeating: "mine, and long\n", count: 9000), shop + "/c.txt"); chmod(shop + "/c.txt", 0o755)
        try await fails("A disk that is full, with much of the person's own there") { if case .failed(let text) = $0 { text.hasPrefix("git: error: unable to write file") } else { false } }
        check(lab.read(shop + "/c.txt").count == 135_000 && !fm.fileExists(atPath: shop + "/gone/only.txt") && folder(shop + "/gone"), "Their file is whole, and what they had deleted is not back")
        lab.write("not committed\n", shop + "/c.txt"); chmod(shop + "/c.txt", 0o644)
        work = lab.work
        // A git that is stopped after it set the folder back, and before it put the person's changes on again, leaves a file
        // there that they had deleted, or an index that is not theirs. A hook does it here, so that it happens every time.
        for (label, damage) in [("A deleted file that comes back", "echo d > gone/only.txt"), ("An index that is another", "git update-index --assume-unchanged b.txt")] {
            lab.hook("pre-merge-commit", damage + "; echo ran > \"\(lab.root.path)/damaged\"; exit 1", in: shop)
            try await fails(label) { if case .refused(hook: "pre-merge-commit", _) = $0 { true } else { false } }
            check(fm.fileExists(atPath: lab.root.path + "/damaged"), label + ": the hook did it")
            try fm.removeItem(atPath: lab.root.path + "/damaged"); try fm.removeItem(atPath: shop + "/.git/hooks/pre-merge-commit")
        }
        check(!fm.fileExists(atPath: shop + "/gone/only.txt") && folder(shop + "/gone"), "What was deleted is deleted again, and its folder stays")
        // A folder that can't be written in.
        lab.write("k\n", shop + "/locked/k.txt"); lab.git("add", "locked", in: shop); lab.git("commit", "-qm", "K", in: shop)
        lab.git("merge", "-q", "--no-edit", "main", in: tree); lab.write("l\n", tree + "/locked/l.txt"); lab.git("add", ".", in: tree); lab.git("commit", "-qm", "L", in: tree)
        lab.write("k2\n", shop + "/k2.txt"); lab.git("add", "k2.txt", in: shop); lab.git("commit", "-qm", "K2", in: shop)
        chmod(shop + "/locked", 0o555)
        try await fails("A folder that can't be written in") { if case .failed(let text) = $0 { text.contains("locked/l.txt") } else { false } }
        chmod(shop + "/locked", 0o755)

        // Both have moved since the try.
        let tried = try await work.tryMerge(place)
        lab.write("later\n", tree + "/later.txt"); lab.git("add", ".", in: tree); lab.git("commit", "-qm", "Later", in: tree)
        try await fails("A branch that has gone on since", tried: tried) { if case .moved(let now) = $0 { now.tip != tried.tip && now.commits == tried.commits + 1 } else { false } }
        let again = try await work.tryMerge(place)
        lab.git("commit", "-q", "--allow-empty", "-m", "Main too", in: shop)
        try await fails("A shop that has gone on since", tried: again) { if case .moved(let now) = $0 { now.base != again.base } else { false } }
        // Right before git starts, after the app looked: the shell is what moves the branch here.
        let third = try await work.tryMerge(place)
        lab.program("while [ \"$1\" != -c ]; do shift; done\n[ -e \"\(lab.root.path)/moved\" ] || { \"\(lab.git)\" -C '\(shop)' commit -q --allow-empty -m Between; touch \"\(lab.root.path)/moved\"; }\nshift; script=$1; shift 2; eval \"$script\"", lab.bin + "/moving")
        work.shell = ChatShell(path: lab.bin + "/moving", flags: ["-l"])
        let between = await work.merge(third)
        if case .moved(let now) = between { check(now.base != third.base && lab.git("log", "-1", "--format=%s", "main", in: shop) == "Between", "A branch that moves in the last moment is not merged into") } else { check(false, "\(between)") }
        work = lab.work

        // A merge driver that sees a conflict where the try saw none.
        lab.write("b\n2\n3\n", shop + "/b.txt"); lab.git("commit", "-qm", "B3", "b.txt", in: shop); lab.write("0\nb\n", tree + "/b.txt"); lab.git("commit", "-qam", "B0", in: tree)
        // It agrees at the look right before too, and refuses the merge itself: only there GIT_REFLOG_ACTION is set.
        lab.program("[ -n \"$GIT_REFLOG_ACTION\" ] && exit 1; exit 0", lab.bin + "/driver")
        lab.git("config", "merge.mine.driver", "driver %A", in: shop); lab.write("b.txt merge=mine\n", shop + "/.git/info/attributes")
        let driven = await work.place(tree)!, fourth = try await work.tryMerge(driven)
        guard case .clean = fourth.finding, driven.filtered else { check(false, "The driver agrees at the try: \(fourth.finding)"); return }
        try await fails("A conflict after all", tried: fourth) { $0 == .conflicts([GitPath("b.txt")]) }

        // A merge of someone else's is never taken back.
        lab.git("config", "--remove-section", "merge.mine", in: shop); try fm.removeItem(atPath: shop + "/.git/info/attributes")
        lab.git("merge", "--no-commit", "--no-ff", "fix~3", in: shop, fails: true)
        check(fm.fileExists(atPath: shop + "/.git/MERGE_HEAD"), "A merge is under way in the shop")
        try await fails("With a merge under way", tried: fourth) { if case .moved(let now) = $0 { now.finding == .obstacle(GitState.Unfinished.merge.words) } else { false } }
        check(fm.fileExists(atPath: shop + "/.git/MERGE_HEAD"), "And it is still under way")
    }

    // MARK: Removing

    private static func gitRemovals(_ temp: URL) async throws {
        let lab = try GitLab(temp, "removals"), work = lab.work, (shop, tree) = pair(lab)
        let place = await work.place(tree)!, record = shop + "/.git/worktrees/shop-fix"
        /// A worktree that is not offered, and a try to remove it all the same, with what was seen when it could go.
        func stays(_ label: String, _ reason: String, listed: Bool = true, working: @escaping @Sendable (String) async -> Bool = { _ in false }, as seen: GitRemoval? = nil) async throws {
            let before = lab.whole(shop, tree), here = await work.place(tree)!
            let look = try await work.look(here, listed: listed, working: working)
            check(look.reason == reason, "\(label): \(look.reason ?? "offered")")
            var pretended = seen ?? look
            pretended.reason = nil
            let end = await work.remove(pretended, listed: { listed }, working: working)
            if case .changed(let now) = end { check(now.reason == reason, label + ": a click removes nothing") } else { check(false, "\(label): \(end)") }
            same(before, lab.whole(shop, tree), label + ": nothing has changed")
        }
        try await stays("Commits that are not merged", "fix has 1 commit that is not in main.")
        lab.git("merge", "-q", "fix", in: shop)
        let fine = try await work.look(place, listed: true)
        check(fine.reason == nil && !fine.squashed && fine.extras.isEmpty && fine.question == "Remove the worktree for fix?"
              && fine.says == "Everything in it is in main. The folder goes to the Trash, and the branch is deleted." && fine.warning == nil, "One that is merged can go")
        try await stays("One the app does not have", GitRemoval.foreign, listed: false)
        try await stays("A chat at work", GitRemoval.working, working: { $0 == tree })
        lab.write("x\n", tree + "/x.txt")
        try await stays("A new file", "1 file is not committed.", as: fine)
        lab.write("changed\n", tree + "/b.txt")
        try await stays("And a changed one", "2 files are not committed.", as: fine)
        try fm.removeItem(atPath: tree + "/x.txt"); lab.git("checkout", "-q", "b.txt", in: tree)
        lab.git("worktree", "lock", "--reason", "on a stick", tree, in: shop)
        try await stays("A lock", GitRemoval.locked, as: fine)
        lab.git("worktree", "unlock", tree, in: shop)
        lab.git("checkout", "-q", "--detach", in: tree)
        try await stays("On no branch", GitState.noBranch, as: fine)
        lab.write("lost\n", tree + "/lost.txt"); lab.git("add", ".", in: tree); lab.git("commit", "-qm", "Lost", in: tree)
        try await stays("Commits on no branch", GitRemoval.lost, as: fine)
        lab.git("checkout", "-q", "fix", in: tree)
        lab.git("bisect", "start", in: tree)
        try await stays("A bisect under way", GitState.Unfinished.bisect.words, as: fine)
        lab.git("bisect", "reset", in: tree)
        lab.git("worktree", "add", "-q", "-b", "nested", tree + "/nested", in: shop)
        try await stays("Another worktree inside", GitRemoval.inside, as: fine)
        lab.git("worktree", "remove", tree + "/nested", in: shop)
        lab.git("checkout", "-q", "--detach", in: shop)
        try await stays("A shop on no branch", "shop has no branch open. Open one there first.", as: fine)
        lab.git("checkout", "-q", "main", in: shop)
        let own = try await work.look(await work.place(shop)!, listed: true)
        check(own.reason == GitRemoval.foreign, "The repository's own folder is never removed")

        // Submodules, also one that was never filled.
        let library = lab.repository("library")
        lab.run([lab.git, "-c", "protocol.file.allow=always", "submodule", "--quiet", "add", library, "sub"], in: shop)
        lab.git("commit", "-qm", "Sub", in: shop)
        lab.git("merge", "-q", "main", in: tree)
        try await stays("A submodule", GitRemoval.submodules, as: fine)
        lab.git("reset", "-q", "--hard", "HEAD~", in: tree); lab.git("reset", "-q", "--hard", "HEAD~", in: shop)
        try? fm.removeItem(atPath: tree + "/sub"); try? fm.removeItem(atPath: shop + "/sub"); try? fm.removeItem(atPath: shop + "/.git/modules")

        // What git ignores is named, the likely secret first; so is what git was told not to look at.
        lab.write(".env\nnode_modules/\n*.log\n", tree + "/.gitignore"); lab.git("add", ".", in: tree); lab.git("commit", "-qm", "Ignore", in: tree); lab.git("merge", "-q", "fix", in: shop)
        lab.write("KEY=1\n", tree + "/.env"); lab.write(String(repeating: "x", count: 9000), tree + "/node_modules/p/i.js"); lab.write("l\n", tree + "/deep/a.log")
        lab.git("update-index", "--assume-unchanged", "b.txt", in: tree); lab.write("hidden\n", tree + "/b.txt")
        lab.git("update-index", "--skip-worktree", "c.txt", in: tree)
        let full = try await work.look(place, listed: true)
        check(full.reason == nil && full.extras.map(\.path.text) == [".env", "b.txt", "deep/a.log", "node_modules"] && full.extras[3].size ?? 0 >= 9000 && full.extras[1].hidden,
              "What is not in git is named, a likely secret first: \(full.extras)")
        check(full.warning?.hasPrefix("Not in git, and going to the Trash with it: .env, b.txt, deep/a.log, node_modules (") == true, "In words: \(full.warning ?? "")")

        lab.write("KEY=2\n", tree + "/.env.local")
        let secret = try await work.look(place, listed: true)
        check(secret.reason == nil && secret.extras.map(\.path.text) == [".env", ".env.local", "b.txt", "deep/a.log", "node_modules"],
              "A new file that looks like a secret has to be in no commit, and is named: \(secret.reason ?? "") \(secret.extras.map(\.path.text))")
        let unnamed = await work.remove(full)
        if case .changed(let now) = unnamed { check(now.extras.count == 5 && fm.fileExists(atPath: tree + "/.env.local"), "One that was not named stops it") } else { check(false, "One that was not named stops it: \(unnamed)") }
        try fm.removeItem(atPath: tree + "/.env.local")

        /// A try that has to be stopped before anything is done.
        func stopped(_ label: String, _ work: GitWork, as seen: GitRemoval, end: @escaping @Sendable (String) async -> Void = { _ in }, besides: Set<String> = [], _ wanted: (GitRemovalEnd) -> Bool) async {
            let before = lab.all(shop), refs = lab.refs(shop), files = lab.all(tree), forgotten = Shared(0)
            let done = await work.remove(seen, end: end, forget: { _ in forgotten.update { $0 += 1 } })
            check(wanted(done), "\(label): \(done)")
            check(lab.all(shop) == before && lab.refs(shop) == refs && lab.all(tree, besides: besides) == files && forgotten.get() == 0, label + ": nothing was removed")
        }
        await stopped("A file that was not named", work, as: fine) { if case .changed(let now) = $0 { now.reason == nil && now.extras.count == 4 } else { false } }
        await stopped("A file written while the chats end", work, as: full, end: { lab.write("late\n", $0 + "/late.txt") }, besides: ["late.txt"]) { if case .changed(let now) = $0 { now.reason == "1 file is not committed." } else { false } }
        try fm.removeItem(atPath: tree + "/late.txt")
        await stopped("An ignored file written while the chats end", work, as: full, end: { lab.write("late\n", $0 + "/late.log") }, besides: ["late.log"]) { if case .changed(let now) = $0 { now.reason == nil && now.extras.count == 5 } else { false } }
        try fm.removeItem(atPath: tree + "/late.log")
        var failing = work
        failing.trash = { _ in throw CocoaError(.featureUnsupported) }
        await stopped("A disk without a Trash", failing, as: full) { if case .failed(let text) = $0 { text.hasPrefix("The folder could not go to the Trash:") && text.hasSuffix("Nothing was removed.") } else { false } }
        failing.trash = { _ in }
        await stopped("A Trash that only says so", failing, as: full) { if case .failed(let text) = $0 { text.contains("still there") } else { false } }

        // It goes: the folder to the Trash whole, this record and no other, the branch. No hook of the project's is run.
        let away = lab.worktree("away", of: shop), stick = lab.root.path + "/stick"
        lab.git("branch", "other", in: shop)
        try fm.moveItem(atPath: away, toPath: stick)
        lab.git("config", "core.hooksPath", "hooks", in: shop)
        for hook in ["reference-transaction", "post-index-change", "post-checkout"] { lab.program("echo \(hook) >> \"\(lab.root.path)/ran\"", shop + "/hooks/" + hook) }
        lab.write("hooks/\n", shop + "/.git/info/exclude")
        let files = lab.all(tree), main = lab.git("rev-parse", "main", in: shop), ended = Shared<[String]>([])
        let before = lab.all(shop, besides: [".git/worktrees/shop-fix"]).filter { !$0.key.hasPrefix(".git/worktrees/shop-fix") && $0.key != ".git/refs/heads/fix" }
        let end = await work.remove(full, end: { folder in ended.update { $0.append("end " + folder) } }, forget: { folder in ended.update { $0.append("forget " + folder) } })
        check(end == .done(kept: nil), "A worktree with everything merged is removed: \(end)")
        check(!fm.fileExists(atPath: tree) && lab.all(lab.trashed.path + "/shop-fix") == files && files[".env"] != nil, "The folder is in the Trash with all that was in it")
        check(!fm.fileExists(atPath: record) && lab.git("branch", "--list", "fix", in: shop) == "" && lab.git("rev-parse", "main", in: shop) == main, "git no longer lists it, and its branch is gone")
        check(lab.git("worktree", "list", "--porcelain", in: shop).contains(away) && lab.git("branch", "--list", in: shop).contains("away"), "A worktree whose disk is not connected keeps its record")
        check(lab.all(shop).filter { $0.key != ".git/refs/heads/fix" } == before, "The repository's own folder, its settings and its other branches are as they were")
        check(!fm.fileExists(atPath: lab.root.path + "/ran"), "No hook was run")
        check(ended.get() == ["end " + tree, "forget " + tree], "The chats are ended before, and the app's list is told after")
        lab.git("config", "--unset", "core.hooksPath", in: shop)

        // Squashed: the folder goes and the branch stays. An upstream that lacks the commits: git keeps the branch.
        for (branch, squash) in [("squash", true), ("pushed", false)] {
            let folder = lab.worktree(branch, of: shop)
            lab.write(branch, folder + "/" + branch); lab.git("add", ".", in: folder)
            if !squash {
                lab.git("clone", "-q", "--bare", shop, lab.root.path + "/server.git", in: lab.root.path)
                lab.git("remote", "add", "origin", lab.root.path + "/server.git", in: shop); lab.git("fetch", "-q", "origin", in: shop)
                lab.git("branch", "-q", "--set-upstream-to=origin/main", branch, in: shop)
            }
            lab.git("commit", "-qm", branch, in: folder)
            lab.write(branch + "2", folder + "/" + branch); lab.git("commit", "-qam", branch, in: folder)
            if squash { lab.git("merge", "-q", "--squash", branch, in: shop); lab.git("commit", "-qm", "Squashed", in: shop) } else { lab.git("merge", "-q", branch, in: shop) }
            let look = try await work.look(await work.place(folder)!, listed: true)
            check(look.reason == nil && look.squashed == squash, "\(branch): it can go")
            if squash { check(look.says == "Everything in it is in main. The folder goes to the Trash. The branch stays: git can't tell that it was merged.", "And the question says that the branch stays") }
            let end = await work.remove(look)
            if case .done(let kept?) = end {
                check(squash ? kept == GitRemoval.kept : kept.hasPrefix("The branch pushed stays. git: error: the branch 'pushed' is not fully merged"), "\(branch): the branch stays, and why: \(kept)")
            } else { check(false, "\(branch): \(end)") }
            check(!fm.fileExists(atPath: folder) && lab.git("branch", "--list", branch, in: shop) != "", "\(branch): the folder is gone and the branch there")
        }

        // Of a bare repository, and one whose project is a folder in it.
        lab.git("clone", "-q", "--bare", shop, lab.root.path + "/bare.git", in: lab.root.path)
        let hall = lab.root.path + "/hall"
        lab.git("worktree", "add", "-q", "-b", "side", hall, "main", in: lab.root.path + "/bare.git")
        lab.write("s\n", hall + "/web/s.txt"); lab.git("add", ".", in: hall); lab.git("commit", "-qm", "S", in: hall)
        let web = await work.place(hall + "/web")!, unmerged = try await work.look(web, listed: true)
        check(unmerged.reason == "side has 1 commit that is not in main.", "A bare repository's first branch is the one that counts: \(unmerged.reason ?? "")")
        lab.git("update-ref", "refs/heads/main", "side", in: lab.root.path + "/bare.git")
        let bare = await work.remove(try await work.look(web, listed: true))
        check(bare == .done(kept: nil) && !fm.fileExists(atPath: hall) && lab.git("worktree", "list", in: lab.root.path + "/bare.git").split(separator: "\n").count == 1, "A worktree of a bare repository is removed as a whole: \(bare)")
    }

    // MARK: At a glance

    private static func gitGlances(_ temp: URL) async throws {
        let lab = try GitLab(temp, "glances"), work = lab.work, (shop, tree) = pair(lab)
        lab.write("x\n", shop + "/x.txt")
        // Programs that a repository names, and that must not run without a click.
        for (key, value) in ["core.fsmonitor": "spy", "diff.external": "spy", "core.hooksPath": "hooks", "gpg.program": "spy", "core.sshCommand": "spy", "core.pager": "spy", "core.editor": "spy"] { lab.git("config", key, value, in: shop) }
        lab.program("echo ran >> \"\(lab.root.path)/ran\"", lab.bin + "/spy")
        for hook in ["post-index-change", "reference-transaction", "pre-commit"] { lab.program("echo ran >> \"\(lab.root.path)/ran\"", tree + "/hooks/" + hook) }
        try? fm.removeItem(atPath: lab.root.path + "/ran")
        let files = lab.all(shop), refs = fm.contents(atPath: shop + "/.git/index"), own = await work.glance(shop, listed: true), linked = await work.glance(tree, listed: true)
        check(own == GitGlance(linked: false, branch: "main", changes: 1), "A repository's own folder at a glance")
        check(linked == GitGlance(linked: true, branch: "fix", changes: 3, remove: "3 files are not committed."), "And a worktree: \(String(describing: linked))")
        try fm.removeItem(atPath: tree + "/hooks")
        let after = await work.glance(tree, listed: true)
        check(after?.remove == "fix has 1 commit that is not in main.", "Then what is not merged")
        check(!fm.fileExists(atPath: lab.root.path + "/ran") && lab.all(shop) == files && fm.contents(atPath: shop + "/.git/index") == refs, "Nothing of the repository's is run, and nothing changes")
        lab.write("*.x filter=spy\n", tree + "/.gitattributes")
        let unsure = await work.glance(tree, listed: true)
        check(unsure == nil, "Files that git would convert are not counted without a click")
        // The rules may also stand in a folder further down, where only git finds them.
        try fm.removeItem(atPath: tree + "/.gitattributes")
        lab.git("config", "filter.spy.clean", "spy", in: shop)
        lab.write("*.x filter=spy\n", tree + "/deep/.gitattributes")
        let deep = await work.glance(tree, listed: true)
        check(deep == nil && !fm.fileExists(atPath: lab.root.path + "/ran"), "Nor with the rules further down: \(String(describing: deep))")
        let nowhere = await work.glance(lab.root.path, listed: true)
        check(nowhere == nil, "A folder in no repository has nothing to say")
    }
}
