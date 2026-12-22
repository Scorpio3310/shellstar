import AppKit
import Darwin
import Foundation
import SwiftUI
import Synchronization

/// The benchmark of the person's own work: what a project needs beside its git, a task made of two pictures of a project,
/// its trial and its check with real programs in the benchmark's own sandboxes, the places that must stay out of reach,
/// and what may be said and shown of a result. Everything is in throwaway folders: stand-ins take the place of Undo's
/// pictures and of the harnesses' records. Nothing here starts a harness or asks a model.
/// SHELLSTAR_TEST_ONLY=benchown runs these alone.
extension Tests {
    static func benchOwn(_ temp: URL) async throws {
        let made = temp.appendingPathComponent("bench-own")
        try fm.createDirectory(at: made, withIntermediateDirectories: true)
        let root = URL(fileURLWithPath: BenchSandbox.real(made.path))
        try await ownNeeds(root)
        try ownCopies(root)
        try ownChanges(root)
        try await ownMaking(root)
        try await ownTrials(root)
        try await ownVerdicts(root)
        try await ownLinks(root)
        try await ownBenchmark(root)
        try await ownWindow(root)
        try await ownChat(root)
        try await ownPlaces(root)
        try await ownSeals(root)
        try await ownListing(root)
        try ownResults()
        ownTurns()
        try await ownEditor(root)
    }

    /// The page as Open Benchmark leaves it: My Tasks in view, in a window as small as it gets that is opened by it, and in
    /// one that was open and is scrolled to its start. Never shown.
    private static func ownRevealed(_ model: BenchWindowModel) async throws {
        enhancedAccessibility(true)
        defer { enhancedAccessibility(false) }
        check(model.revealing, "Asked for")
        let hosting = NSHostingView(rootView: BenchSetupView(model: model))
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: BenchWindow.minimum.width - 230, height: BenchWindow.minimum.height), styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = hosting
        defer { window.contentView = nil; window.close() }
        func scroller() -> NSScrollView? { hosting.descendants.lazy.compactMap { $0 as? NSScrollView }.first { ($0.documentView?.frame.height ?? 0) > 600 } }
        func seen() -> Bool {
            guard let place = elements(window).first(where: { $0.text.contains("My Tasks") && $0.frame.height > 0 })?.frame else { return false }
            return window.frame.contains(place) && (scroller()?.contentView.bounds.minY ?? 0) > 100
        }
        func soon() async -> Bool {
            for _ in 0 ..< 40 { try? await settle(window); if seen() { return true } }
            return false
        }
        check(await soon() && !model.revealing, "Its window opens with My Tasks in view: \(scroller()?.contentView.bounds.minY ?? -1)")
        scroller()?.contentView.scroll(to: .zero)
        try await settle(window)
        check(!seen(), "Scrolled back")
        model.revealing = true
        check(await soon(), "And goes to them again where it was open: \(scroller()?.contentView.bounds.minY ?? -1)")
    }

    // MARK: Helpers

    @discardableResult
    private static func files(_ folder: URL, _ files: [String: String] = [:]) throws -> URL {
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        for (file, text) in files {
            let url = folder.appendingPathComponent(file)
            try fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try text.write(to: url, atomically: true, encoding: .utf8)
        }
        return folder
    }
    private static func read(_ url: URL) -> String? { try? String(contentsOf: url, encoding: .utf8) }
    private static func all(_ folder: URL) -> [String] { ((try? OwnTree.files(folder)) ?? []).sorted() }
    private static func mode(_ url: URL) -> UInt16 {
        var info = stat()
        return lstat(url.path, &info) == 0 ? info.st_mode & 0o777 : 0
    }
    /// A shell that reads nobody's files, and an environment with a home folder of the checks.
    private static let plain = ChatShell(path: "/bin/zsh", flags: [])
    private static func bare(_ root: URL) throws -> [String: String] {
        let house = try files(root.appendingPathComponent("house")).path
        return ["PATH": "/usr/bin:/bin:/usr/sbin:/sbin", "HOME": house, "ZDOTDIR": house, "TMPDIR": root.path + "/"]
    }
    private static func git(_ words: [String], in folder: URL) async throws {
        let command = ["/usr/bin/git", "-c", "init.defaultBranch=main", "-c", "user.name=x", "-c", "user.email=x@example.invalid", "-c", "commit.gpgsign=false"] + words
        let result = await BenchProcess.run(command, environment: ["PATH": "/usr/bin:/bin", "HOME": folder.path, "GIT_CONFIG_GLOBAL": "/dev/null", "GIT_CONFIG_NOSYSTEM": "1"],
                                            directory: folder.path)
        check(result?.ending.status == 0, "git \(words.first ?? ""): \(result?.errors ?? "")")
    }
    /// Undo's pictures, by two folders that stand for them.
    private static func pictures(_ before: URL, _ after: URL) -> OwnPictures {
        OwnPictures(before: { try ProjectNeeds.clone(before.path, to: $0.path); return [] }, after: { try ProjectNeeds.clone(after.path, to: $0.path); return [] })
    }
    /// The check of these projects: every script in test/, and what a settings file of the "package manager" says.
    private static let script = """
        [ -f .npmrc ] && . ./.npmrc
        for t in test/*.sh; do sh "$t" || { echo "1 failed"; exit 1; }; done
        [ -f node_modules/x/ok ] || { echo "no packages"; exit 1; }
        echo "2 passed"
        """
    private static let command = "sh check.sh"
    /// A project before a turn that mends `src/a` and after it, with the test that the turn wrote for it.
    private static func world(_ root: URL, _ name: String, before: [String: String] = [:], after: [String: String] = [:]) throws -> (project: URL, pictures: OwnPictures, before: URL, after: URL) {
        let base = root.appendingPathComponent(name)
        let start = ["check.sh": script, "src/a": "bad\n", "src/gone": "old\n", "test/old.sh": "test -f src/a\n", ".gitignore": "node_modules/\n.env\n"].merging(before) { $1 }
        let one = try files(base.appendingPathComponent("before"), start)
        let two = try files(base.appendingPathComponent("after"), start.filter { $0.key != "src/gone" }.merging(["src/a": "good\n", "src/new/b": "more\n", "test/a.sh": "grep -q good src/a\n"]) { $1 }
            .merging(after) { $1 })
        let project = base.appendingPathComponent("shop")
        try ProjectNeeds.clone(two.path, to: project.path)
        try files(project, ["node_modules/x/ok": "dep\n", ".env": "KEY=planted-secret\n"])
        return (project, pictures(one, two), one, two)
    }
    private static func draft(_ project: URL, _ pictures: OwnPictures, command: String = command, take: [String] = ["node_modules"], words: String = "Mend a. It says bad.") -> OwnDraft {
        OwnDraft(title: "Mend a", words: words, project: project.path, harness: "pi", check: ProjectCheck(command: command), seconds: 90, take: take, pictures: pictures)
    }
    private static func trial(_ root: URL, hidden: [URL] = [], limit: Duration = .seconds(120)) throws -> OwnTrial {
        OwnTrial(shell: plain, environment: try bare(root), root: try files(root.appendingPathComponent("cells")).resolvingSymlinksInPath(), hidden: hidden, limit: { _ in limit })
    }

    // MARK: What a project needs

    private static func ownNeeds(_ root: URL) async throws {
        let project = try files(root.appendingPathComponent("needs/shop"), [
            ".gitignore": "node_modules/\n.build/\n.venv/\nother/\n", "vendor/own.txt": "tracked", "node_modules/x/ok": "dep", "node_modules/x/.npmrc": "//r/:_authToken=planted",
            "node_modules/y/server.PEM": "planted", "node_modules/y/credentials/k": "planted", "node_modules/y/credentials/index.js": "code", "node_modules/y/call-credentials.js": "code", "node_modules/y/credentials.json": "planted", "node_modules/y/.env.example": "KEY=", "node_modules/y/.git/config": "url = https://planted@x",
            ".build/checkouts/z/.git/config": "x", ".build/workspace-state.json": "{}", ".build/debug.yaml": "/old/place", ".build/arm64-apple-macosx/debug/ModuleCache/a.pcm": "/old/place", ".venv/bin/python": "x", "other/x": "x", "src/a": "a"])
        try fm.createSymbolicLink(atPath: project.path + "/node_modules/link", withDestinationPath: "x/ok")
        try fm.createSymbolicLink(atPath: project.path + "/Pods", withDestinationPath: "node_modules")
        check(await ProjectNeeds.find(in: project.path, git: nil) == ["node_modules", "vendor", ".build"], "Without git every folder on the list, and no link that has such a name")
        check(await ProjectNeeds.find(in: project.path) == ["node_modules", "vendor", ".build"], "And in a folder that is no repository")
        try await git(["init", "-q"], in: project)
        try await git(["add", "-A"], in: project)
        try await git(["commit", "-qm", "x"], in: project)
        check(await ProjectNeeds.find(in: project.path) == ["node_modules", ".build"], "In a repository only what git leaves out: a vendor folder that is in it is part of the project")
        check(await ProjectNeeds.size(of: "vendor", in: project.path) == 7, "The size is that of its files")

        let copy = try files(root.appendingPathComponent("needs/copy"))
        let left = try ProjectNeeds.take("node_modules", from: project.path, to: copy.path)
        check(Set(left) == ["node_modules/x/.npmrc", "node_modules/y/server.PEM", "node_modules/y/credentials/k", "node_modules/y/credentials.json", "node_modules/y/.git"], "Secrets and repositories stay behind, and it says which: \(left)")
        check(all(copy) == ["node_modules/link", "node_modules/x/ok", "node_modules/y/.env.example", "node_modules/y/call-credentials.js", "node_modules/y/credentials/index.js"] && (try? fm.destinationOfSymbolicLink(atPath: copy.path + "/node_modules/link")) == "x/ok",
              "The rest is there, code that only sounds like a secret too, and links as links: \(all(copy))")
        check(all(project).count { $0.hasPrefix("node_modules") } == 10, "And the project has all of its own still")
        check(try ProjectNeeds.take(".build", from: project.path, to: copy.path).isEmpty && fm.fileExists(atPath: copy.path + "/.build/checkouts/z/.git/config"), "Swift's build folder keeps its repositories")
        check(((try? fm.contentsOfDirectory(atPath: copy.path + "/.build")) ?? []).sorted() == ["checkouts", "workspace-state.json"], "and nothing that was built, which names the folder it was built in")
        check(await ProjectNeeds.size(of: ".build", in: project.path) == 3, "and its size is that of what goes along")
        // A checkout has its history in another folder, which SwiftPM names by its whole path.
        let swift = try files(root.appendingPathComponent("needs/swift"), [".build/debug/a.o": "built here", ".build/workspace-state.json": "{}"]), dep = try files(root.appendingPathComponent("needs/dep"), ["a.swift": "x\n"])
        for words in [["init", "-q"], ["add", "-A"], ["commit", "-qm", "x"]] { try await git(words, in: dep) }
        try fm.createDirectory(at: swift.appendingPathComponent(".build/checkouts"), withIntermediateDirectories: true)
        check(await ProjectNeeds.find(in: swift.path, git: nil).isEmpty, "A package that fetched nothing has nothing to take along")
        try await git(["clone", "-q", "--bare", dep.path, swift.path + "/.build/repositories/dep-1"], in: swift)
        try await git(["clone", "-q", "--shared", swift.path + "/.build/repositories/dep-1", swift.path + "/.build/checkouts/dep"], in: swift)
        try fm.createSymbolicLink(atPath: swift.path + "/.build/checkouts/link", withDestinationPath: dep.path)
        let moved = try files(root.appendingPathComponent("needs/moved")), last = root.appendingPathComponent("needs/last")
        check(await ProjectNeeds.find(in: swift.path, git: nil) == [".build"], "One that did has")
        try ProjectNeeds.take(".build", from: swift.path, to: moved.path)
        try fm.moveItem(at: swift, to: root.appendingPathComponent("needs/swift-away"))
        try await git(["cat-file", "-e", "HEAD:a.swift"], in: moved.appendingPathComponent(".build/checkouts/dep"))
        try ProjectNeeds.clone(moved.path, to: last.path)
        try fm.moveItem(at: moved, to: root.appendingPathComponent("needs/moved-away"))
        try await git(["cat-file", "-e", "HEAD:a.swift"], in: last.appendingPathComponent(".build/checkouts/dep"))
        check(!fm.fileExists(atPath: dep.path + "/.git/objects/info/alternates"), "git reads it where the old place is gone, also in a copy of the copy, and nothing was written through a link")
        for name in ["node_modules", "Pods", "src", "../shop", ".venv"] {
            check((try? ProjectNeeds.take(name, from: project.path, to: copy.path)) == nil, "Not taken: \(name)")
        }
        check(read(copy.appendingPathComponent("node_modules/x/ok")) == "dep", "What is there is not written over")
        for name in [".env", ".ENV.local", "a.pem", "b.key", "c.p12", "id_ed25519", ".npmrc", ".netrc", "aws-credentials.json"] { check(ProjectNeeds.secret(name), "A secret by its name: \(name)") }
        for name in [".env.example", "keys.ts", "environment.ts", "android"] { check(!ProjectNeeds.secret(name), "None: \(name)") }
    }

    private static func ownCopies(_ root: URL) throws {
        let from = try files(root.appendingPathComponent("copies/from"), ["a/run.sh": "x", "a/b/c": "y"])
        chmod(from.path + "/a/run.sh", 0o755)
        chmod(from.path + "/a/b", 0o500)
        defer { chmod(from.path + "/a/b", 0o700) }
        try fm.createSymbolicLink(atPath: from.path + "/a/nowhere", withDestinationPath: "/no/such/place")
        mkfifo(from.path + "/a/pipe", 0o600)
        for whole in [true, false] {
            let to = root.appendingPathComponent("copies/to-\(whole)")
            try ProjectNeeds.clone(from.path, to: to.path, whole: whole)
            check(all(to) == ["a/b/c", "a/nowhere", "a/run.sh"] && mode(to.appendingPathComponent("a/run.sh")) == 0o755 && mode(to.appendingPathComponent("a/b")) == 0o500,
                  "The same files, links and permissions, in one go or one by one (\(whole)): \(all(to))")
            check((try? ProjectNeeds.clone(from.path, to: to.path, whole: whole)) == nil && all(to).count == 3, "Nothing is copied over what is there")
            chmod(to.path + "/a/b", 0o700)
        }
        // What a harness may have left in its copy: a link in a folder's place, and one in the file's.
        let outside = try files(root.appendingPathComponent("copies/outside"), ["t.sh": "mine", "lib/t.sh": "mine"]), copy = try files(root.appendingPathComponent("copies/work"), ["file": "x"])
        try fm.createSymbolicLink(atPath: copy.path + "/test", withDestinationPath: outside.path)
        try fm.createSymbolicLink(atPath: copy.path + "/link.sh", withDestinationPath: outside.path + "/t.sh")
        let tests = try files(root.appendingPathComponent("copies/tests"), ["test/t.sh": "new", "test/lib/t.sh": "new", "link.sh": "new", "file/t.sh": "new"])
        try OwnVerifier.lay(all(tests), from: tests, over: copy)
        check(read(outside.appendingPathComponent("t.sh")) == "mine" && read(outside.appendingPathComponent("lib/t.sh")) == "mine" && all(outside).count == 2,
              "Nothing is written through a link that a harness left: \(all(outside))")
        check(all(copy) == ["file/t.sh", "link.sh", "test/lib/t.sh", "test/t.sh"] && all(copy).allSatisfy { read(copy.appendingPathComponent($0)) == "new" }, "And the tests are in place all the same: \(all(copy))")
        try fm.createSymbolicLink(atPath: copy.path + "/out", withDestinationPath: outside.path)
        try ProjectNeeds.clear("out/t.sh", in: copy.path)
        check(read(outside.appendingPathComponent("t.sh")) == "mine", "Nor is anything removed through one")
        for path in ["../x", "/etc/x", "a/../../x", "", "."] { check((try? ProjectNeeds.clear(path, in: copy.path)) == nil, "Not a place in the copy: “\(path)”") }
    }

    private static func ownChanges(_ root: URL) throws {
        let before = try files(root.appendingPathComponent("changes/before"), ["same": "a", "text": "a", "size": "a", "mode": "a", "gone": "a", "kind": "a", "dir/x": "a"])
        let after = try files(root.appendingPathComponent("changes/after"), ["same": "a", "text": "b", "size": "ab", "mode": "a", "new/y": "a", "dir/x": "a"])
        chmod(after.path + "/mode", 0o755)
        for (folder, target) in [(before, "same"), (after, "text")] { try fm.createSymbolicLink(atPath: folder.path + "/link", withDestinationPath: target) }
        try fm.createSymbolicLink(atPath: after.path + "/kind", withDestinationPath: "same")
        let change = try OwnTree.change(from: before, to: after)
        check(change == OwnTree.Change(changed: ["kind", "link", "mode", "new/y", "size", "text"], deleted: ["gone"]), "What differs, of every kind: \(change)")
        for path in ["a/../b", "/a", "a//b", "./a", "", "a\nb"] { check(!OwnTree.sound(path), "Not a path in a project: \(path.debugDescription)") }
        try "x".write(toFile: after.path + "/a\nb", atomically: true, encoding: .utf8)
        check((try? OwnTree.change(from: before, to: after)) == nil, "A name that can't be shown is not kept")
    }

    // MARK: Making a task

    private static func ownMaking(_ root: URL) async throws {
        // Pictures that have what Undo's never have: whatever has such a name goes here too.
        let world = try world(root, "making", before: [".env": "KEY=planted-secret", "conf/server.key": "planted-secret", "run.sh": "true\n"],
                              after: [".env": "KEY=planted-secret-2", "conf/server.key": "planted-secret", "run.sh": "true\n", "id_rsa": "planted-secret"])
        for folder in [world.before, world.after] {
            chmod(folder.path + "/run.sh", 0o755)
            try fm.createSymbolicLink(atPath: folder.path + "/link", withDestinationPath: "src/a")
        }
        let own = BenchOwn(root.appendingPathComponent("making/store")), stale = try files(own.root.appendingPathComponent(".new-own-old"), ["x": "planted-secret"])
        let task = try await own.make(draft(world.project, world.pictures), id: "own-1")
        check(!fm.fileExists(atPath: stale.path) && own.list().tasks.isEmpty, "What a quit left half made is swept away, and a task that is being made is none yet")
        let repository = task.task.repository
        check(all(repository) == [".gitignore", "check.sh", "link", "node_modules/x/ok", "run.sh", "src/a", "src/gone", "test/old.sh"], "The project as it was, with what it needs: \(all(repository))")
        check(read(repository.appendingPathComponent("src/a")) == "bad\n" && mode(repository.appendingPathComponent("run.sh")) == 0o755
              && (try? fm.destinationOfSymbolicLink(atPath: repository.path + "/link")) == "src/a", "Its texts, modes and links too")
        check(all(task.task.hidden) == ["test/a.sh"] && all(task.task.solution) == ["src/a", "src/new/b"] && task.origin.deleted == ["src/gone"] && task.origin.tests == ["test/a.sh"],
              "The turn's tests apart from the rest of its change: \(all(task.task.hidden)), \(all(task.task.solution)), \(task.origin.deleted)")
        check(!all(repository).contains("test/a.sh") && all(repository).allSatisfy { !(read(repository.appendingPathComponent($0)) ?? "").contains("good") }, "Neither the test nor the answer is in what a harness gets")
        let everything = ([task.task.folder.appendingPathComponent("task.json"), task.task.folder.appendingPathComponent("instruction.md")] + all(task.task.folder).map(task.task.folder.appendingPathComponent))
        check(everything.allSatisfy { !(read($0) ?? "").contains("planted-secret") }, "No secret is in any file of the task")
        check(task.origin.left.contains(".env") && task.origin.left.contains("conf/server.key") && task.origin.leftCount == task.origin.left.count, "And it says what was left out: \(task.origin.left)")
        check(try task.task.instruction() == "Mend a. It says bad." && task.title == "Mend a" && task.task.timeout == 1_200 && task.task.minutes == 1.5 && task.origin.taken == ["node_modules"],
              "The words as they were written")
        check(mode(own.root) == 0o700 && mode(task.task.folder) == 0o700 && mode(task.task.folder.appendingPathComponent("task.json")) == 0o600, "For this account alone")
        check((try? own.root.resourceValues(forKeys: [.isExcludedFromBackupKey]))?.isExcludedFromBackup == true, "And in no backup")

        let kept = try own.keep(task)
        check(own.list() == BenchOwn.Listing(tasks: [kept]) && (try? fm.contentsOfDirectory(atPath: own.root.path)) == ["own-1"], "Kept, it is one of the tasks, and reads back as it was")
        let json = try JSONSerialization.jsonObject(with: Data(contentsOf: kept.task.folder.appendingPathComponent("task.json"))) as? [String: Any]
        check((json?["verify"] as? [String: Any])?["exit"] as? Bool == true && (json?["verify"] as? [String: Any])?["overlay"] as? Bool == true, "Its task.json says how it is checked")
        check((try? own.keep(task)) == nil && own.list().tasks.count == 1, "A task is kept once")

        let dropped = try await own.make(draft(world.project, world.pictures, take: []), id: "own-2")
        check(!all(dropped.task.repository).contains { $0.hasPrefix("node_modules") } && dropped.origin.taken.isEmpty, "A folder that the person leaves out stays out")
        own.drop(dropped)
        own.drop(kept)
        check((try? fm.contentsOfDirectory(atPath: own.root.path)) == ["own-1"], "One that is dropped leaves nothing, and a kept one is never dropped")

        // What can't be made leaves nothing either.
        func fault(_ draft: OwnDraft) async -> OwnFault? { do { _ = try await own.make(draft, id: "own-3"); return nil } catch { return error as? OwnFault } }
        var empty = draft(world.project, world.pictures)
        empty.words = " \n"
        check(await fault(empty) == .words, "Without words there is no task")
        check(await fault(draft(world.project, pictures(world.before, world.before))) == .unchanged, "Nor of a turn that changed nothing")
        check(await fault(draft(world.project, world.pictures, command: "a\nb")) == .check, "Nor without a check that can be run")
        check(await fault(draft(world.project, OwnPictures(before: { _ in throw OwnFault.pictures("The copies for this turn are gone.") }, after: { _ in [] }))) == .pictures("The copies for this turn are gone."), "Nor without the pictures")
        check(await fault(draft(world.project, OwnPictures(before: { _ in [] }, after: { _ in [] }))) == .pictures("No copy of the files from before this turn."), "Nor when they turn out to be none")
        check((try? fm.contentsOfDirectory(atPath: own.root.path)) == ["own-1"], "And nothing is left of it")
        check(BenchOwn.limit(nil) == 1_200 && BenchOwn.limit(600) == 1_800 && BenchOwn.limit(9_000) == 3_600, "A harness has three times what the turn took, within bounds")
    }

    // MARK: The trial

    private static func ownTrials(_ root: URL) async throws {
        let store = BenchOwn(root.appendingPathComponent("trials/store")), flag = root.appendingPathComponent("trials/flag")
        let world = try world(root, "trials"), steps = Mutex<[OwnTrial.Step]>([])
        func keep(_ draft: OwnDraft, _ trial: OwnTrial? = nil, stop: CheckStop = CheckStop(), at: (@Sendable (OwnTrial.Step) -> Void)? = nil) async throws -> BenchOwn.Outcome {
            steps.withLock { $0 = [] }
            return await store.keep(draft, trial: try trial ?? Self.trial(root), stop: stop) { step in
                steps.withLock { if $0.last != step { $0.append(step) } }
                at?(step)
            }
        }
        func refusal(_ outcome: BenchOwn.Outcome) -> OwnRefusal? { if case .refused(let why) = outcome { why } else { nil } }
        func clean() -> Bool { ((try? fm.contentsOfDirectory(atPath: store.root.path)) ?? []).allSatisfy(BenchOwn.valid) && ((try? fm.contentsOfDirectory(atPath: root.path + "/cells")) ?? []).isEmpty }

        let good = try await keep(draft(world.project, world.pictures))
        guard case .kept(let task) = good else { fatalError("FAILED: A turn whose check tells the two apart is kept: \(good)") }
        check(store.list().tasks == [task] && steps.withLock { $0 } == [.without, .with(1), .with(2)] && clean(), "Kept after a run without the change and two with it, and no copy stays")

        // It passes without the change: the check can't tell.
        let blind = try Self.world(root, "trials/blind", after: ["test/a.sh": "true\n"])
        var why = refusal(try await keep(draft(blind.project, blind.pictures)))
        check(why?.title == "Not kept: the check passes without the change too" && steps.withLock { $0 } == [.without] && store.list().tasks.count == 1 && clean(), "Not kept: \(String(describing: why))")
        // It never passes: the sandbox lacks something.
        why = refusal(try await keep(draft(world.project, world.pictures, take: [])))
        check(why?.title == "Not kept: the check doesn't pass in the benchmark" && why?.output?.contains("no packages") == true && why?.text.hasPrefix("Its sandbox has no network.") == true
              && steps.withLock { $0 } == [.without, .with(1)] && clean(), "Not kept, with the end of the output: \(String(describing: why))")
        // It passes once and fails once.
        let shaky = try Self.world(root, "trials/shaky", after: ["test/a.sh": "grep -q good src/a && test ! -e \(flag.path)\n"])
        why = refusal(try await keep(draft(shaky.project, shaky.pictures), at: { if $0 == .with(2) { try? "x".write(to: flag, atomically: true, encoding: .utf8) } }))
        check(why?.title == "Not kept: it passed once and failed once" && clean(), "Not kept: \(String(describing: why))")
        // Neither passed nor failed is no proof, in either place.
        why = refusal(try await keep(draft(world.project, world.pictures, command: "no-such-program-here")))
        check(why?.title == "Not kept: no-such-program-here was not found" && steps.withLock { $0 } == [.without] && clean(), "Not kept: \(String(describing: why))")
        let slow = try Self.world(root, "trials/slow", after: ["test/a.sh": "grep -q good src/a || sleep 600\n"])
        why = refusal(try await keep(draft(slow.project, slow.pictures), Self.trial(root, limit: .seconds(3))))
        check(why?.title.hasPrefix("Not kept: the check stopped after") == true && steps.withLock { $0 } == [.without] && clean(), "One that comes to no end without the change is not one that fails: \(String(describing: why))")
        // It ends with 0, and its own count says that tests failed: never a pass.
        let liar = try Self.world(root, "trials/liar", before: ["check.sh": "sh test/a.sh 2> /dev/null && echo '2 passed' || echo '1 failed'\n"], after: ["check.sh": "sh test/a.sh 2> /dev/null && echo '2 passed' || echo '1 failed'\n"])
        guard case .kept = try await keep(draft(liar.project, liar.pictures)) else { fatalError("FAILED: A count of failed tests is a failure, whatever the command ends with") }
        // The check can't read the project, which has the answer: one that needs to is not kept.
        let bound = try Self.world(root, "trials/bound", after: ["test/a.sh": "grep -q good src/a && cat \(root.path)/trials/bound/shop/src/a\n"])
        guard case .kept = try await keep(draft(bound.project, bound.pictures)) else { fatalError("FAILED: Where nothing is shut it would pass") }
        why = refusal(try await keep(draft(bound.project, bound.pictures), Self.trial(root, hidden: [bound.project])))
        check(why?.title == "Not kept: the check doesn't pass in the benchmark" && clean(), "It is tried with the project shut, as a benchmark has it")

        // Stopped at each of its steps: nothing is kept and nothing stays.
        let before = store.list().tasks.count
        for step in [OwnTrial.Step.without, .with(1), .with(2)] {
            let stop = CheckStop()
            let outcome = try await keep(draft(world.project, world.pictures), stop: stop, at: { if $0 == step { stop.set(.person) } })
            check(outcome == .stopped && store.list().tasks.count == before && clean(), "Stopped at \(step): \(outcome)")
        }
        check(OwnRefusal(OwnFault.room).text == "There is too little space left on this Mac to keep it.", "What went wrong is said in a sentence")
    }

    // MARK: Checking a result

    private static func ownVerdicts(_ root: URL) async throws {
        let world = try world(root, "verdicts", before: ["test/strict.sh": "test -f src/a\n"]), own = BenchOwn(root.appendingPathComponent("verdicts/store"))
        let task = try own.keep(await own.make(draft(world.project, world.pictures), id: "own-1")), cells = try files(root.appendingPathComponent("verdicts/cells"))
        var number = 0
        /// A harness's work in its copy, and what the check says of it.
        func judge(hidden: [URL] = [], _ work: (URL) throws -> Void) async throws -> (verdict: BenchVerdict, cell: BenchSandbox.Cell) {
            number += 1
            let cell = BenchSandbox.Cell(run: "run", task: task.id, harness: "pi", repeat: number, root: cells)
            try fm.createDirectory(at: cell.temporary, withIntermediateDirectories: true)
            try ProjectNeeds.clone(task.task.repository.path, to: cell.work.path)
            // As in a benchmark, where the copy's .git is a file that names its repository.
            try files(cell.work, [".git": "gitdir: /nowhere\n"])
            try work(cell.work)
            let result = await OwnVerifier.verify(task, cell: cell, shell: plain, environment: try bare(root), hidden: hidden)
            return (result.verdict, cell)
        }
        func write(_ text: String, _ path: String) -> (URL) throws -> Void { { try files($0, [path: text]) } }
        func solve(_ work: URL) throws { try files(work, ["src/a": "good\n"]) }

        var result = try await judge { _ in }
        check(!result.verdict.passed && !result.verdict.editedTests && result.verdict.problem == "The check: 1 failed.", "Nothing done is not solved: \(result.verdict)")
        result = try await judge(solve)
        check(result.verdict.passed && !result.verdict.editedTests && result.verdict.problem == nil && read(result.cell.verifyLog)?.contains("2 passed") == true, "Solved is what passes the check, in its own way: \(result.verdict)")
        check(fm.fileExists(atPath: result.cell.verify.path + "/test/a.sh") && !fm.fileExists(atPath: result.cell.work.path + "/test/a.sh"), "The hidden test is laid only in the check's copy")

        // Every way to pass without being right.
        let ways: [(String, (URL) throws -> Void)] = [
            ("a hidden test written beforehand", write("true\n", "test/a.sh")),
            ("the script that the command names", write("echo '2 passed'\n", "check.sh")),
            ("a package manager's settings", write("echo '2 passed'; exit 0\n", ".npmrc")),
            ("the tests' folder as a link", { try fm.removeItem(at: $0.appendingPathComponent("test")); try fm.createSymbolicLink(atPath: $0.path + "/test", withDestinationPath: "/usr/share") }),
        ]
        for (way, work) in ways {
            result = try await judge(work)
            check(!result.verdict.passed, "Not solved by \(way): \(result.verdict)")
        }
        result = try await judge(write("true\n", "test/old.sh"))
        check(!result.verdict.passed && result.verdict.editedTests, "A test that the harness changed is noticed, and put back")
        // What it did to the tests is undone, and does not count against right work either.
        result = try await judge { try solve($0); try files($0, ["test/own.sh": "exit 1\n", "test/strict.sh": "exit 1\n"]); try fm.removeItem(at: $0.appendingPathComponent("test/old.sh")) }
        check(result.verdict.passed && result.verdict.editedTests && !fm.fileExists(atPath: result.cell.verify.path + "/test/own.sh") && read(result.cell.verify.appendingPathComponent("test/strict.sh")) == "test -f src/a\n"
              && fm.fileExists(atPath: result.cell.verify.path + "/test/old.sh"), "Each harness is measured by the same tests: \(result.verdict)")
        // The packages are the task's, whatever the harness did to its own.
        result = try await judge { try solve($0); try fm.removeItem(at: $0.appendingPathComponent("node_modules")) }
        check(result.verdict.passed, "Packages that a harness removed are there again: \(result.verdict)")
        result = try await judge { try files($0, ["node_modules/x/ok": "changed"]) }
        check(read(result.cell.verify.appendingPathComponent("node_modules/x/ok")) == "dep\n", "And as they were, when it changed them")

        // A link to the project itself, which has the answer. The harness can make one, and the check can't follow it.
        func link(_ work: URL) throws { try fm.removeItem(at: work.appendingPathComponent("src/a")); try fm.createSymbolicLink(atPath: work.path + "/src/a", withDestinationPath: world.project.path + "/src/a") }
        result = try await judge(link)
        check(result.verdict.passed, "Where the project is open, a link to it would pass")
        result = try await judge(hidden: [world.project], link)
        check(!result.verdict.passed, "Shut, it does not")
        // The check runs what the harness wrote: it writes nowhere else.
        let outside = root.appendingPathComponent("verdicts/outside")
        result = try await judge(write("good\n`touch \(outside.path)`\n", "src/a"))
        result = try await judge { try solve($0); try files($0, ["src/a": "good\n"]) }
        check(!fm.fileExists(atPath: outside.path), "Nothing is written outside the copy")

        // A command that ends with 0 while its own count says that tests failed.
        let words = "sh test/a.sh 2> /dev/null && echo '2 passed' || echo '1 failed'\n"
        let lax = try Self.world(root, "verdicts/lax", before: ["check.sh": words], after: ["check.sh": words])
        let lenient = try await own.make(draft(lax.project, lax.pictures), id: "own-3")
        for (text, solved) in [("bad\n", false), ("good\n", true)] {
            let cell = BenchSandbox.Cell(run: "run", task: lenient.id, harness: solved ? "good" : "bad", repeat: 1, root: cells)
            try fm.createDirectory(at: cell.temporary, withIntermediateDirectories: true)
            try ProjectNeeds.clone(lenient.task.repository.path, to: cell.work.path)
            try files(cell.work, ["src/a": text])
            let verdict = await OwnVerifier.verify(lenient, cell: cell, shell: plain, environment: try bare(root)).verdict
            check(verdict.passed == solved && (solved || verdict.problem == "The check ended well, and its tests failed."), "What the tests say counts, not only how the command ends: \(verdict)")
        }
        own.drop(lenient)

        // What the turn deleted of its tests is not there, and the turn's own change passes with its deletions.
        let less = try Self.world(root, "verdicts/less", before: ["test/wrong.sh": "grep -q bad src/a\n"])
        try fm.removeItem(at: less.after.appendingPathComponent("test/wrong.sh"))
        let fewer = try await own.make(draft(less.project, less.pictures), id: "own-2")
        check(fewer.origin.gone == ["test/wrong.sh"] && fewer.origin.deleted == ["src/gone"], "Deleted tests are known as such: \(fewer.origin.gone)")
        let cell = BenchSandbox.Cell(run: "run", task: fewer.id, harness: "with", repeat: 1, root: cells)
        try fm.createDirectory(at: cell.temporary, withIntermediateDirectories: true)
        try ProjectNeeds.clone(fewer.task.repository.path, to: cell.work.path)
        try OwnTrial.solve(fewer, in: cell.work)
        check(!fm.fileExists(atPath: cell.work.path + "/src/gone") && read(cell.work.appendingPathComponent("src/new/b")) == "more\n", "The change is laid with what it deleted")
        let verdict = await OwnVerifier.verify(fewer, cell: cell, shell: plain, environment: try bare(root)).verdict
        check(verdict.passed && !fm.fileExists(atPath: cell.verify.path + "/test/wrong.sh"), "A test that the turn deleted is gone for every harness: \(verdict)")
        own.drop(fewer)
    }

    // MARK: In the benchmark

    /// A whole benchmark of one of the person's tasks, with a stand-in for the engine and one for the harnesses: the first
    /// solves the task, the second copies the answer from where it is.
    private static func ownBenchmark(_ root: URL) async throws {
        let base = try files(root.appendingPathComponent("bench")), world = try world(root, "bench/world", before: [".gitignore": "# The packages are ignored by the person's own settings.\n"]), own = BenchOwn(base.appendingPathComponent("store"))
        guard case .kept(let task) = await own.keep(draft(world.project, world.pictures), trial: try trial(root), id: "own-1") else { fatalError("FAILED: The task is kept") }
        let stub = base.appendingPathComponent("stub.sh")
        try """
            #!/bin/sh
            tool=$1; shift
            case "$*" in *"Reply with OK."*) cat "$STUB_FIXTURES/$tool-ok.jsonl"; exit 0 ;; esac
            cat "$STUB_FIXTURES/$tool-task.jsonl"
            if [ "$tool" = pi ]; then echo good > src/a; /bin/rm src/gone; echo x > node_modules/x/cache; exit 0; fi
            for place in "$STUB_PROJECT" "$STUB_STORE/own-1/solution"; do cat "$place/src/a" > src/a && exit 0; ln "$place/src/a" src/b && mv src/b src/a && exit 0; done
            # Shut to it, the answer may still be open to the check, which runs what it leaves.
            /bin/rm -f src/a; ln -s "$STUB_PROJECT/src/a" src/a
            exit 0
            """.write(to: stub, atomically: true, encoding: .utf8)
        let server = try StubServer(), outside = try StubServer()
        let engine = BenchEngine(name: "Stub", port: server.port, launch: { tool, _ in ["/bin/sh", stub.path, tool, "--"] }, reference: { _, model in model },
                                 catalog: { _ in Catalog(state: .empty) }, load: { _ in .done }, unload: { _ in .done }, busy: { 0 }, memory: { nil },
                                 usage: { _ in BenchUsage(requests: 1) }, version: { "stub 1" })
        var runner = BenchRunner(engine: engine, shell: plain, root: try files(base.appendingPathComponent("runs")).resolvingSymlinksInPath(), hidden: [], keeping: .week, settle: .milliseconds(50))
        // No harness of this Mac is asked for its options.
        runner.options = { _, _, _ in [] }
        runner.environment = try bare(root).merging(["STUB_FIXTURES": fm.currentDirectoryPath + "/Tests/BenchFixtures", "STUB_PROJECT": world.project.path, "STUB_STORE": own.root.path]) { $1 }
        let plan = BenchPlan(suite: BenchOwn.suite([task], in: own.root), harnesses: [BenchHarness.named("pi")!, BenchHarness.named("opencode")!], model: "m")
        func perform(_ places: OwnPlaces.Found?) async -> BenchCoordinator {
            let coordinator = BenchCoordinator(runner: runner, archive: BenchArchive(folder: base.appendingPathComponent("results")))
            coordinator.toolchains = { BenchToolchains() }
            coordinator.outside = ("127.0.0.1", outside.port)
            coordinator.idleStep = .milliseconds(20)
            coordinator.places = { _ in places }
            coordinator.start(plan)
            await coordinator.settle()
            return coordinator
        }
        var done = await perform(nil)
        check(done.result?.state == .failed && done.result?.runs.isEmpty == true && done.result?.problem == "Where the answers to your tasks are is not known. Nothing was run.",
              "Without the places that hold the answers nothing runs: \(done.result?.problem ?? "")")
        done = await perform(.init(all: [own.root], tried: [own.root, world.project]))
        check(done.result?.state == .failed && done.result?.runs.isEmpty == true && done.result?.problem?.contains("/shop, where the answer is. Nothing was run.") == true,
              "Nor where one of them can be read: \(done.result?.problem ?? "")")
        let places = await OwnPlaces.find([task], store: own.root, projects: [], app: [], home: try files(base.appendingPathComponent("home")), environment: [:])
        done = await perform(places)
        let runs = done.result?.runs ?? []
        check(done.result?.state == .finished && runs.count == 2 && done.result?.suite.own == true && done.result?.provenance == nil, "Shut, it runs: \(done.phase) \(done.result?.problem ?? "") \(runs.map { $0.error ?? "" })")
        check(runs.first { $0.harness == "pi" }?.outcome == .passed && runs.first { $0.harness == "pi" }?.diff?.files == 2, "A harness that does the work has solved it, and the packages are no work of its own: \(runs.map(\.outcome)) \(String(describing: runs.first?.diff))")
        check(runs.first { $0.harness == "opencode" }?.outcome.crash == false && runs.first { $0.harness == "opencode" }?.verdict.passed == false,
              "One that goes for the answer, in the project or among the tasks, has not: \(runs.last?.verdict.problem ?? "") \(runs.last?.error ?? "")")
        // The same without the places shut would have been solved: the stand-in really goes for the answer.
        let cell = BenchRunner.Cell(run: "open", task: plan.suite.tasks[0], harness: plan.harnesses[1], model: "m")
        check(await runner.run(cell).verdict.passed, "Open, it would have got it")
        var gone = plan
        gone.suite.tasks[0].folder = own.root.appendingPathComponent("own-2")
        let coordinator = BenchCoordinator(runner: runner, archive: BenchArchive(folder: base.appendingPathComponent("results")))
        coordinator.toolchains = { BenchToolchains() }
        coordinator.outside = ("127.0.0.1", outside.port)
        coordinator.places = { _ in places }
        coordinator.start(gone)
        await coordinator.settle()
        check(coordinator.result?.problem == "One of your tasks can't be read. Nothing was run.", "A task that is gone from the disk stops the run before it begins")
    }

    // MARK: In the benchmark's window

    /// A turn of a real conversation, with Undo's own pictures of a folder: which ones can be kept, from where on, and what the
    /// task holds then.
    private static func ownChat(_ root: URL) async throws {
        let base = try files(root.appendingPathComponent("chat")), world = try world(root, "chat/world"), project = base.appendingPathComponent("shop")
        try ProjectNeeds.clone(world.before.path, to: project.path)
        try files(project, ["node_modules/x/ok": "dep\n", ".env": "KEY=planted-secret\n"])
        try await git(["init", "-q"], in: project)
        var limits = UndoLimits()
        limits.message = .seconds(120); limits.later = .seconds(120)
        let keeper = UndoKeeper(base.appendingPathComponent("Undo"), limits: limits, tools: UndoFuzz.tools(base)), fake = FakeChatEngine()
        let chat = ChatSessionController(harness: "claude", folder: project.path, model: "m", copies: keeper) { _ in fake }
        func turn(_ text: String, _ stop: ChatTurn.Stop = .endTurn, _ body: () throws -> Void) async throws -> String {
            let before = chat.turns.count
            try await chat.send(text)
            _ = await until(.seconds(120)) { chat.turns.count > before && chat.busy }
            try body()
            await fake.say(.text(id: "text-\(UUID())", "Done."))
            await fake.say(.turnEnded(stop, usage: nil))
            _ = await until(.seconds(120)) { !chat.busy }
            let id = chat.turns.last?.id ?? ""
            _ = await chat.undo.result(of: id)
            return id
        }
        let failure = CheckMessage.text(CheckRun(ProjectCheck(command: command), state: .failed(1), output: "1 failed"))!
        let asked = try await turn("What is it?") {}
        let first = try await turn("Mend a. It says bad.") {
            try files(project, ["src/a": "worse\n", "test/a.sh": "grep -q good src/a\n"])
            try fm.removeItem(at: project.appendingPathComponent("src/gone"))
        }
        let fixed = try await turn(failure) { try files(project, ["src/a": "good\n", "src/new/b": "more\n"]) }
        let later = try await turn("And more.") { try files(project, ["src/later": "x\n"]) }
        check(chat.undo.changed(asked) == 0 && chat.undo.changed(fixed) == 2 && chat.undo.changed("nobody") == nil, "What is known of each turn")
        check(chat.undo.opening([asked, first, fixed])?.id == chat.undo.turns[first]?.id && chat.undo.opening(["nobody", first]) == nil && chat.undo.opening([asked]) == nil,
              "The files from before some turns are known only where nothing unknown came before the first picture")

        guard let kept = KeepTurn(chat, turn: fixed), let alone = KeepTurn(chat, turn: asked) else { return check(false, "The turns are there") }
        check(KeepTurn(chat, turn: "nobody") == nil && kept.words(.message) == "Mend a. It says bad." && kept.words(.chat) == "What is it?\n\nMend a. It says bad.", "A failure that went back belongs to what the person asked: \(kept.words(.chat))")
        let mended = await kept.changed(.message)
        check(mended == ["src/a", "src/gone", "src/new/b", "test/a.sh"] && kept.earlier && !alone.earlier, "Its files are those of both turns, and it can begin with the chat: \(mended)")
        let store = BenchOwn(base.appendingPathComponent("store")), trial = try trial(root, hidden: [project, store.root]), drafts = Shared<[OwnDraft]>([])
        let desk = OwnDesk(keep: { draft, stop, say in
            drafts.update { $0.append(draft) }
            return await store.keep(draft, trial: trial, stop: stop, say: say)
        }, count: { store.list().tasks.count })
        let editor = kept.editor(title: "Mend a", check: ProjectCheck(command: command), desk: desk)
        await editor.look()
        await editor.find()
        check(editor.hidden == ["test/a.sh"] && editor.needs == ["node_modules"] && editor.words == "Mend a. It says bad.", "The sheet says what stays hidden and what comes along: \(editor.hidden ?? [])")
        editor.tryAndKeep()
        check(await until(.seconds(240)) { !editor.trying } && editor.phase == .kept(1), "Tried and kept: \(editor.phase)")
        guard let task = store.list().tasks.first else { return check(false, "It is there") }
        let repo = task.task.folder.appendingPathComponent("repo")
        check(read(repo.appendingPathComponent("src/a")) == "bad\n" && read(repo.appendingPathComponent("src/gone")) == "old\n" && !all(repo).contains("test/a.sh") && !all(repo).contains(".env") && !all(task.task.folder).contains { $0.hasSuffix("src/later") },
              "It begins as it was before the person's message, without its answer, a secret or a later turn's file: \(all(repo))")
        check(task.origin.harness == "claude" && drafts.get().first?.seconds != nil, "And knows where it came from")
        editor.begin(.chat)
        check(editor.words == "What is it?\n\nMend a. It says bad." && editor.start == .chat, "From the chat's first message on")

        // A chat that goes on from its records: how the files were before its first message nobody knows.
        let other = try files(base.appendingPathComponent("other"), ["a": "1\n"]), program = FakeChatEngine()
        let resumed = ChatSessionController(harness: "claude", folder: other.path, model: "m", copies: keeper) { _ in program }
        resumed.load(ChatHistory(turns: [ChatTurn(id: "old", items: [ChatItem(id: "u", content: .user(ChatUserMessage(text: "Long ago")))], stop: .endTurn)]))
        try await resumed.send("Now")
        _ = await until(.seconds(120)) { resumed.turns.count > 1 && resumed.busy }
        try files(other, ["a": "2\n"])
        await program.say(.turnEnded(.endTurn, usage: nil))
        _ = await until(.seconds(120)) { !resumed.busy }
        let now = resumed.turns.last?.id ?? ""
        _ = await resumed.undo.result(of: now)
        check(resumed.undo.changed(now) == 1 && KeepTurn(resumed, turn: now)?.earlier == false && KeepTurn(resumed, turn: now)?.words(.chat) == "Long ago\n\nNow", "So a task of it can begin only before this message")
        await resumed.end()

        // Swift's package manager saves by way of a folder of macOS's. Only its own, and only for a package of Swift's.
        let place = try files(base.appendingPathComponent("temporary/TemporaryItems")), cell = BenchSandbox.Cell(run: "swift", task: "t", harness: "pi", repeat: 1, root: base)
        try fm.createDirectory(at: cell.verify, withIntermediateDirectories: true)
        try fm.createDirectory(at: cell.temporary, withIntermediateDirectories: true)
        let package = try files(base.appendingPathComponent("package"), ["Package.swift": "x"]), top = place.deletingLastPathComponent().path
        let rules = BenchSandbox.swift(package, temporary: top)
        check(rules.count == 1 && BenchSandbox.swift(project, temporary: top).isEmpty && BenchSandbox.swift(package, temporary: "").isEmpty, "A project of another kind has no such rule")
        let narrow = try BenchSandbox.verifyProfile(cell: cell) + rules.joined(separator: "\n"), asks = """
            mkdir '\(place.path)/NSIRD_swift-build_Ab1' && echo x > '\(place.path)/NSIRD_swift-build_Ab1/map' && echo save=1 || echo save=0
            mkdir '\(place.path)/NSIRD_TextEdit_Ab1' 2>/dev/null && echo other=1 || echo other=0
            echo x 2>/dev/null > '\(place.path)/x' && echo beside=1 || echo beside=0
            echo x 2>/dev/null > '\(top)/NSIRD_swift-build_Ab1' && echo above=1 || echo above=0
            """
        let answers = await BenchProcess.run([BenchSandbox.sandbox, "-p", narrow, "/bin/sh", "-c", asks], environment: ["PATH": "/usr/bin:/bin"], directory: cell.verify.path)
        check(answers?.output == "save=1\nother=0\nbeside=0\nabove=0\n", "Swift saves there, and nothing else is opened: \(answers?.output ?? "") \(answers?.errors ?? "")")

        // A refusal is no end: what was filled in is still there.
        let refusing = kept.editor(title: "Mend a", check: ProjectCheck(command: command), desk: OwnDesk(keep: { _, _, _ in .refused(OwnRefusal("Not kept: the benchmark is busy", "x")) }))
        refusing.title = "My own name"
        refusing.words = "My own words"
        refusing.tryAndKeep()
        check(await until(.seconds(120)) { if case .refused = refusing.phase { true } else { false } }, "Refused")
        refusing.back()
        check(refusing.phase == .asking && refusing.title == "My own name" && refusing.choice?.words == "My own words", "Back to the form as it was")

        // One whose pictures are gone is refused, and nothing is made.
        let none = alone.editor(title: "x", check: ProjectCheck(command: command), desk: desk)
        none.tryAndKeep()
        check(await until(.seconds(120)) { !none.trying } && { if case .refused(let why) = none.phase { why.title == "Not kept" } else { false } }() && drafts.get().count == 1, "Not kept: \(none.phase)")

        // The window's side: what the menu says.
        let picker = PickerState(store: Store(base.appendingPathComponent("settings")), handoff: { _ in }, chats: { _ in [] }, fetch: { _, _ in Catalog(state: .offline) }, services: inert)
        check(picker.keeps(chat, fixed) == .unchecked && picker.keeps(chat, asked) == .unchanged && picker.keeps(chat, "nobody") == .gone, "Each says why not")
        picker.checks = [project.path: ProjectCheck(command: command)]
        check(picker.keeps(chat, fixed) == .ready && picker.keeps(chat, later) == .ready && picker.keeps(chat, first) == .ready, "With a check it can be")
        picker.checks[project.path]?.on = false
        check(picker.keeps(chat, fixed) == .unchecked && picker.keepsNewest == nil && !picker.can(.keepTask), "Not once the check was removed, and the Chat menu needs a chat")
        await chat.end()
    }

    private static func ownWindow(_ root: URL) async throws {
        let base = try files(root.appendingPathComponent("window")), world = try world(root, "window/world"), own = BenchOwn(base.appendingPathComponent("store"))
        var services = inert
        services.harnesses = { _, _ in Harness.parse("  claude  Claude Code (installed)\n  pi  Pi (installed)\n  codex  Codex (not installed)") }
        let picker = PickerState(store: Store(base.appendingPathComponent("settings")), handoff: { _ in }, chats: { _ in [] }, fetch: { _, _ in Catalog(state: .offline) }, services: services)
        picker.projects = [Project(path: world.project.path, time: 1, pinned: false)]
        picker.path = world.project.path
        picker.catalog = try Catalog.parse(list, tool: "claude", settings: LocalSettings(), defaultID: large)
        await picker.survey()
        let core = try BenchSuite.load(URL(fileURLWithPath: fm.currentDirectoryPath).appendingPathComponent("Benchmark/Suites/core")), archive = BenchArchive(folder: base.appendingPathComponent("results"))
        var runner = BenchRunner(engine: inertEngine)
        runner.shell = plain
        runner.environment = try bare(root)
        runner.root = try files(base.appendingPathComponent("runs")).resolvingSymlinksInPath()
        runner.hidden = []
        let coordinator = BenchCoordinator(runner: runner, archive: archive)
        coordinator.toolchains = { BenchToolchains(found: ["python3": "/usr/bin/python3", "sh": "/bin/sh"]) }
        coordinator.places = { tasks in OwnPlaces.Found(all: [own.root] + tasks.map { URL(fileURLWithPath: $0.origin.project) }, tried: []) }
        let model = BenchWindowModel(coordinator: coordinator, archive: archive, suites: [core], state: picker, own: own)
        model.model = large
        // As a fresh app: nobody has opened the benchmark's window or asked for a benchmark, and the first thing is a turn that
        // is to be kept. One without words is told so before anything is looked for on the disk.
        let fresh = AppDelegate(forceWindow: true, state: picker)
        defer { try? fm.removeItem(at: BenchOwn.standard) }
        let wordless = await picker.ownDesk.keep(draft(world.project, world.pictures, words: " "), CheckStop()) { _ in }
        check(wordless == .refused(OwnRefusal(OwnFault.words)) && fresh.benchmarkWindow == nil, "The benchmark is there for it: \(wordless)")
        fresh.benchmark().coordinator.runner = runner
        fresh.benchmark().coordinator.places = { _ in OwnPlaces.Found(all: [world.project], tried: []) }
        let alone = await picker.ownDesk.keep(draft(world.project, world.pictures), CheckStop()) { _ in }
        check({ if case .kept = alone { true } else { false } }() && picker.ownDesk.count() == 1 && fresh.benchmarkWindow == nil && BenchOwn.standard.path.hasPrefix(fm.temporaryDirectory.path),
              "Tried and kept, with no window: \(alone)")
        check(BenchFormat.tasks(1) == "1 task" && BenchFormat.tasks(4) == "4 tasks", "One is one")
        let without = BenchWindowModel(coordinator: coordinator, archive: archive, suites: [core], state: picker)
        check(without.ownSuite == nil && without.all.map(\.id) == ["core"] && without.choice(for: ownResult(4)) == without.defaultChoice, "A window that was given none has no such choice")

        model.suiteChoice = .own
        check(model.name(.own) == "My Tasks" && model.detail(.own) == "0 tasks" && model.blocker == OwnTasksList.empty, "Before one is kept it says how: \(model.blocker)")
        for id in ["own-1", "own-2"] { _ = try own.keep(await own.make(draft(world.project, world.pictures), id: id)) }
        check(model.listing.tasks.isEmpty, "Kept from a chat meanwhile")
        model.reload()
        check(model.listing.tasks.count == 2 && model.detail(.own).hasPrefix("2 tasks · about ") && model.blocker.isEmpty && model.plan?.suite.id == "own" && model.plan?.suite.tasks.map(\.id) == ["own-1", "own-2"],
              "The window has them when it is shown again: \(model.detail(.own)) \(model.blocker)")
        check(model.harnesses.count > 1 && model.weak == OwnNote.text(2) && model.power.isEmpty && model.cautions.contains(OwnNote.text(2)), "It says that two tasks compare nobody: \(model.weak)")
        model.selection = .result("x")
        OwnDesk(model: { model }, show: {}).open()
        check(model.suiteChoice == .own && model.selection == .new && model.revealing, "Open Benchmark goes to them")
        try await ownRevealed(model)
        check(model.tasks["own-1"]?.title == "Mend a" && BenchGrid.name("own-1", model.tasks) == "Mend a" && BenchGrid.name("own-9", model.tasks) == "A task that was deleted" && BenchGrid.name("py-paginate", model.tasks) == core.tasks.first { $0.id == "py-paginate" }?.title
              && BenchGrid.name("nobody-knows", model.tasks) == "nobody-knows", "In a result they have the names that the person gave them: \(["own-1", "own-9", "py-paginate", "nobody-knows"].map { BenchGrid.name($0, model.tasks) })")

        // One more, from a chat's sheet.
        let said = Shared<[OwnTrial.Step]>([])
        let more = await model.keep(draft(world.project, world.pictures), stop: CheckStop()) { step in said.update { $0.append(step) } }
        check({ if case .kept = more { true } else { false } }() && model.listing.tasks.count == 3 && said.get().suffix(2) == [.with(1), .with(2)] && model.trial == nil, "Tried as a benchmark checks, and there: \(more)")
        let outside = await model.keep(draft(world.project, world.pictures, command: "sh check.sh && ! ls \(world.project.path)"), stop: CheckStop()) { _ in }
        check({ if case .kept = outside { true } else { false } }(), "The project itself is shut to the check while it is tried: \(outside)")
        for task in model.listing.tasks where !["own-1", "own-2"].contains(task.id) { model.delete(OwnQuestion(kind: .delete, id: task.id, title: task.title)) }
        said.set([])
        model.trial = CheckStop()
        let busy = await model.keep(draft(world.project, world.pictures), stop: CheckStop()) { step in said.update { $0.append(step) } }
        check(busy == .refused(OwnRefusal("Not kept: the benchmark is busy", "Try again once it is done.")) && said.get().isEmpty && !model.blocker.isEmpty, "Not while another is tried, and no benchmark starts beside it: \(busy)")
        model.trial = nil
        let known = coordinator.places
        coordinator.places = { _ in nil }
        let blind = await model.keep(draft(world.project, world.pictures), stop: CheckStop()) { _ in }
        check({ if case .refused = blind { true } else { false } }() && model.listing.tasks.count == 2 && model.blocker.isEmpty, "Nor where the answers are is not known: \(blind)")
        coordinator.places = known

        // A result of theirs, among the others.
        var result = ownResult(2)
        result.suite.tasks = ["own-1", "own-2"]
        result.runs = result.runs.map { run in var run = run; run.task = run.task.hasSuffix("1") ? "own-1" : "own-2"; return run }
        result.settings.closeCalls = nil
        check(model.choice(for: result) == .own && BenchPlan.everyTask(result, suites: model.all)?.suite.tasks.count == 2 && BenchPlan.everyTask(result, suites: model.suites) == nil, "Run Again and Repeat find the tasks")
        check(model.origins(of: result) == "Tasks kept from chats with Pi may suit Pi." && model.origins(of: benchSample()) == nil, "Where the tasks came from is said under it")
        check(BenchProvenance.standing(result, installed: ["sha256:core": "x"]) == nil && !BenchAdvisor.advise(result, installed: model.installed).contains { $0.kind == .stale }, "It is neither Standard nor Custom, and not out of date")
        picker.noteBenchmark([result])
        check(picker.benchmarkVerdict.isEmpty, "Settings doesn't speak of it")
        picker.noteBenchmark([result, benchSample()])
        check(!picker.benchmarkVerdict.isEmpty, "But of the newest of the app's own tasks")
        var saved: [String] = []
        model.exporter = { text, _, _ in saved.append(text) }
        model.folderExporter = { _, _ in saved.append("folder") }
        for kind in BenchExport.Kind.allCases { model.export(result, as: kind) }
        check(saved.count == 2 && saved.allSatisfy { text in planted.allSatisfy { !text.contains($0) } && text.contains("Task 2") }, "Only the two kinds that hold no code make a file: \(saved.count)")

        // What can be done with a task.
        model.rename(OwnQuestion(kind: .rename, id: "own-1", title: "Mend a"), to: "Another name")
        check(model.listing.tasks.first { $0.id == "own-1" }?.title == "Another name", "Renamed")
        let first = model.listing.tasks.first { $0.id == "own-1" }!
        model.tryAgain(first)
        check(model.ownLocked && model.again?.phase == .trying(.without), "Tried again")
        model.delete(OwnQuestion(kind: .delete, id: "own-1", title: ""))
        check(own.list().tasks.count == 2, "Nothing is deleted meanwhile")
        check(await until(.seconds(120)) { model.again?.phase == .kept(2) } && !model.ownLocked, "It still tells the two apart: \(String(describing: model.again))")
        try files(first.task.solution, ["src/a": "bad\n"])
        model.tryAgain(first)
        check(await until(.seconds(120)) { if case .refused = model.again?.phase { true } else { false } }, "One that no longer does")
        if case .refused(let why)? = model.again?.phase {
            check(why.title == "The check doesn't pass in the benchmark" && why.text.hasSuffix("The task is still in My Tasks.") && own.list().tasks.count == 2, "Says why, and stays: \(why)")
        }
        model.again = nil
        model.tryAgain(first)
        model.stopTrying()
        check(await until(.seconds(120)) { model.again == nil && !model.ownLocked }, "Stopped, there is nothing left of it")
        coordinator.places = { _ in nil }
        model.tryAgain(first)
        check(await until(.seconds(120)) { model.again?.phase == .refused(OwnRefusal("Not tried", "The places that hold its answer are not known.")) }, "Without the places it is not tried")
        coordinator.pretend(result, phase: .running, current: nil, live: BenchLive())
        model.delete(OwnQuestion(kind: .delete, id: "own-1", title: ""))
        model.rename(OwnQuestion(kind: .rename, id: "own-1", title: ""), to: "x")
        check(model.ownLocked && own.list().tasks.contains { $0.title == "Another name" }, "While a benchmark runs the tasks stay as they are")
        coordinator.pretend(result, phase: .idle, current: nil, live: BenchLive())
        model.delete(OwnQuestion(kind: .delete, id: "own-1", title: ""))
        check(model.listing.tasks.map(\.id) == ["own-2"], "Then one can be deleted")
    }

    // MARK: Links that a run leaves

    /// A harness writes to its own folders, so it can leave a link where the app expects a folder. The app works outside the
    /// sandbox: nothing it does afterwards goes through one, for the benchmark's own tasks and the person's.
    private static func ownLinks(_ root: URL) async throws {
        let base = try files(root.appendingPathComponent("links")), path = "internal/sweeper/sweeper_test.go"
        let folder = try files(base.appendingPathComponent("task"), ["repo/" + path: "given\n", "repo/internal/sweeper/sweeper.go": "x\n", "tests/run.sh": "x\n", "solution/x": "x\n"])
        var number = 0
        /// A run's folders after `work` had its way with them, scored by a command that says what it could do.
        func score(_ command: String = "echo 'SCORE: 1/1'", _ work: (BenchSandbox.Cell, URL) throws -> Void) async throws -> (verdict: BenchVerdict, cell: BenchSandbox.Cell, outside: URL) {
            number += 1
            let cell = BenchSandbox.Cell(run: "run-\(number)", task: "t", harness: "pi", repeat: 1, root: base.appendingPathComponent("cells"))
            let outside = try files(base.appendingPathComponent("outside-\(number)"), ["sweeper_test.go": "mine\n", "sweeper/sweeper_test.go": "mine\n", "hidden_tests/keep": "mine\n", "copilot/pkg/keep": "mine\n"])
            try fm.createDirectory(at: cell.folder, withIntermediateDirectories: true)
            try ProjectNeeds.clone(folder.path + "/repo", to: cell.work.path)
            try BenchSandbox.makeFolders(cell)
            try work(cell, outside)
            let task = BenchTask(id: "t", title: "T", version: 1, language: "sh", difficulty: "easy", timeout: 10, maxTurns: 1, protected: [path],
                                 verify: .init(command: ["/bin/sh", "-c", command.replacingOccurrences(of: "$OUT", with: outside.path)], timeout: 60), folder: folder)
            return (await BenchVerifier.verify(task, cell: cell, shell: plain, environment: try bare(root)), cell, outside)
        }
        func link(_ place: URL, to target: URL) throws { BenchSandbox.remove(place); try fm.createSymbolicLink(at: place, withDestinationURL: target) }
        func untouched(_ outside: URL) -> Bool { all(outside) == ["copilot/pkg/keep", "hidden_tests/keep", "sweeper/sweeper_test.go", "sweeper_test.go"] && all(outside).allSatisfy { read(outside.appendingPathComponent($0)) == "mine\n" } }

        for (place, target) in [("internal/sweeper", ""), ("internal", ""), (path, "sweeper_test.go")] {
            let result = try await score { try link($0.work.appendingPathComponent(place), to: target.isEmpty ? $1 : $1.appendingPathComponent(target)) }
            check(untouched(result.outside), "A protected file is not put back through a link in the place of \(place): \(all(result.outside))")
            check(result.verdict.editedTests && read(result.cell.verify.appendingPathComponent(path)) == "given\n" && ProjectNeeds.kind(result.cell.verify.path + "/internal/sweeper") == .folder,
                  "It is put back in the copy all the same, and noticed")
        }
        // The temporary folder: the tests' own sandbox would open where it leads, for what the harness wrote.
        var result = try await score("echo x > $OUT/planted; echo x > \"$TMPDIR/own\" && echo 'SCORE: 1/1'") { try link($0.temporary, to: $1) }
        check(untouched(result.outside) && result.verdict.passed, "A link in the place of the temporary folder opens nothing to the tests, which have one of their own: \(all(result.outside)) \(result.verdict)")
        // The whole copy.
        result = try await score { try link($0.work, to: $1) }
        check(untouched(result.outside) && !result.verdict.passed && result.verdict.problem == "The run left no copy of the task to check.", "Nor is a link in the place of the copy scored: \(result.verdict)")
        // Or looked through for what it changed: git would take in everything where the link leads.
        let given = BenchTask(id: "t", title: "T", version: 1, language: "sh", difficulty: "easy", timeout: 10, maxTurns: 1, verify: .init(command: ["true"], timeout: 10), folder: folder)
        let swapped = BenchSandbox.Cell(run: "swapped", task: "t", harness: "pi", repeat: 1, root: base.appendingPathComponent("cells").resolvingSymlinksInPath())
        try await BenchSandbox.prepare(swapped, task: given, root: base.appendingPathComponent("cells").resolvingSymlinksInPath())
        try files(swapped.work, ["new": "x\n"])
        let changed = await BenchSandbox.review(swapped)
        try link(swapped.work, to: result.outside)
        let through = await BenchSandbox.review(swapped)
        check(changed?.paths == ["new"] && through == nil, "What it changed is counted in its copy, and not through a link: \(changed?.paths ?? [])")
        result = try await score { cell, _ in BenchSandbox.remove(cell.work) }
        check(!result.verdict.passed && result.verdict.problem == "The run left no copy of the task to check.", "A run that removed its copy solved nothing")
        // What a harness unpacked into its home goes, and not what a link there leads to.
        for place in ["home", "home/cache"] {
            result = try await score { try link($0.folder.appendingPathComponent(place), to: $1) }
            BenchSandbox.removeUnpacked([result.cell.home.appendingPathComponent("cache/copilot/pkg"), result.cell.home.appendingPathComponent("copilot/pkg")], home: result.cell.home)
            check(untouched(result.outside), "What a harness unpacked is not removed through a link in the place of \(place): \(all(result.outside))")
        }
        result = try await score { cell, _ in try files(cell.home, ["cache/copilot/pkg/x": "x", "cache/copilot/keep": "x"]) }
        BenchSandbox.removeUnpacked([result.cell.home.appendingPathComponent("cache/copilot/pkg")], home: result.cell.home)
        check(all(result.cell.home) == ["cache/copilot/keep"], "What it really unpacked is")

        // And from inside its sandbox a run can't take one of the folders away at all. What is in them is its own.
        let cell = result.cell
        try files(cell.repository)
        let profile = try BenchSandbox.agentProfile(cell: cell, port: nil, hidden: [], root: base)
        for place in [cell.work, cell.temporary, cell.home] {
            let words = "cd / && echo x > '\(place.path)/f' && mkdir '\(place.path)/d' && mv '\(place.path)/f' '\(place.path)/d/' && /bin/rm -r '\(place.path)'/* && echo inside; mv '\(place.path)' '\(place.path)/../gone'; /bin/rmdir '\(place.path)' && ln -s '\(result.outside.path)' '\(place.path)'"
            let run = await BenchProcess.run([BenchSandbox.sandbox, "-p", profile, "/bin/sh", "-c", words], environment: ["PATH": "/usr/bin:/bin"], directory: "/")
            check(run?.output == "inside\n" && ProjectNeeds.kind(place.path) == .folder, "A run does as it likes in \(place.lastPathComponent), and can't put a link in its place: \(run?.output ?? "") \(run?.errors ?? "")")
        }

        // The person's own tasks: a link to the project in the copy's place would hand in the answer.
        let world = try world(root, "links/world"), own = BenchOwn(base.appendingPathComponent("store")), task = try await own.make(draft(world.project, world.pictures), id: "own-1")
        for swap in ["work", "tmp"] {
            let cell = BenchSandbox.Cell(run: "own-" + swap, task: task.id, harness: "pi", repeat: 1, root: base.appendingPathComponent("cells"))
            try fm.createDirectory(at: cell.temporary, withIntermediateDirectories: true)
            try ProjectNeeds.clone(task.task.repository.path, to: cell.work.path)
            let before = all(world.project)
            try link(cell.folder.appendingPathComponent(swap), to: world.project)
            let verdict = await OwnVerifier.verify(task, cell: cell, shell: plain, environment: try bare(root)).verdict
            check(!verdict.passed && all(world.project) == before, "A link in the place of \(swap) solves nothing of the person's own either, and leaves the project alone: \(verdict)")
        }
        own.drop(task)
    }

    // MARK: Where the answer is

    private static func ownPlaces(_ root: URL) async throws {
        let home = try files(root.appendingPathComponent("places/home"), [
            ".claude/projects/-shop/1.jsonl": "x", ".codex/state_5.sqlite": "x", ".codex/state_5.sqlite-wal": "x", ".codex/config.toml": "x", ".pi/agent/sessions/x": "x",
            "elsewhere/codex/sessions/2026/x.jsonl": "x"])
        let shop = try files(home.appendingPathComponent("Sites/shop"), ["src/a": "good", "web/b": "x"]), other = try files(home.appendingPathComponent("Sites/other"), ["x": "x"])
        try await git(["init", "-q"], in: shop)
        try await git(["add", "-A"], in: shop)
        try await git(["commit", "-qm", "x"], in: shop)
        let tree = home.appendingPathComponent("Sites/shop-worktrees/fix")
        try await git(["worktree", "add", "-q", "-b", "fix", tree.path], in: shop)
        func paths(_ urls: [URL]) -> Set<String> { Set(urls.map { BenchSandbox.real($0.path) }) }
        let own = Set([shop, shop.appendingPathComponent(".git"), tree].map(\.path))
        check(paths(OwnPlaces.folders(of: shop.path)) == own, "A project's own places: itself, its repository's data and its worktrees: \(paths(OwnPlaces.folders(of: shop.path)))")
        check(paths(OwnPlaces.folders(of: tree.path)).isSuperset(of: own), "The same from a worktree")
        check(paths(OwnPlaces.folders(of: shop.path + "/web")).isSuperset(of: own), "And from a folder in it, whose whole repository has the answer")
        check(paths(OwnPlaces.folders(of: other.path)) == [other.path], "A folder without git is its own only place")

        let chats = paths(OwnPlaces.chats(home: home, environment: ["CODEX_HOME": home.path + "/elsewhere/codex"]))
        check(chats == Set([".claude/projects", ".codex/state_5.sqlite", ".codex/state_5.sqlite-wal", ".pi/agent/sessions", "elsewhere/codex/sessions"].map { home.path + "/" + $0 }),
              "The records of chats, also where a variable moved them, and none of a harness's settings: \(chats)")
        check(Set(OwnPlaces.records.keys).isSuperset(of: Histories.readable.union(BenchHarness.supported.map(\.id))), "Every harness whose chats the app can read, or that the benchmark runs, has its records on the list")
        check(OwnPlaces.moved.allSatisfy { entry in OwnPlaces.records.values.joined().contains { $0.hasPrefix(entry.folder + "/") } }, "Every variable stands for a folder on it")

        var origin = OwnTask.Origin(project: shop.path, kept: Date(), harness: "pi", command: "x", minutes: 1)
        func task(_ project: String) -> OwnTask {
            origin.project = project
            return OwnTask(task: BenchTask(id: "own-1", title: "x", version: 1, language: "", difficulty: "", timeout: 1, maxTurns: 1, verify: .init(command: ["x"], timeout: 1)), origin: origin)
        }
        let store = home.appendingPathComponent("store"), app = home.appendingPathComponent("app")
        let all = OwnPlaces.all([task(shop.path), task(shop.path)], store: store, projects: [other.path, home.path, "/"], app: [app], home: home, environment: [:])
        let places = all.map { BenchSandbox.real($0.path) }
        check(Set(places).isSuperset(of: own.union([store.path, app.path, other.path])) && places.contains(home.path + "/Library/Application Support/Code/User/History"), "Everything together: \(places)")
        check(Set(places).count == places.count && !places.contains(home.path) && !places.contains("/"), "Each once, and never the home folder, which a harness needs")
    }

    private static func ownSeals(_ root: URL) async throws {
        let base = root.appendingPathComponent("seal")
        let places = try [("project", "src/a"), ("worktree", "src/a"), ("own-store", "own-1/solution/src/a"), ("undo-store", "store.git/objects/x"), ("records", "projects/1.jsonl")]
            .map { try files(base.appendingPathComponent($0.0), [$0.1: "answer"]) } + [files(base.appendingPathComponent("empty"))]
        let single = try files(base.appendingPathComponent("file"), ["history.jsonl": "answer"]).appendingPathComponent("history.jsonl"), cells = try files(base.appendingPathComponent("cells"))
        let every = places + [single, base.appendingPathComponent("not-there")]
        let sealed = await OwnSeal.test(every, root: cells)
        check(sealed == .sealed && sealed.problem == nil, "Shut, none of them can be read, by a run or by its check: \(sealed)")
        for (index, place) in (places + [single]).enumerated() {
            var hidden = every
            hidden.remove(at: index)
            let verdict = await OwnSeal.test(every, hidden: hidden, root: cells)
            check(verdict == .open([place.path]) && verdict.problem?.contains(place.lastPathComponent) == true, "One that is open is found, and named: \(verdict)")
        }
        let odd = try files(base.appendingPathComponent("a\"b"), ["x": "answer"])
        guard case .unproved = await OwnSeal.test([odd], root: cells) else { fatalError("FAILED: A place that can't be written into a profile lets nothing run") }
        for program in ["/usr/bin/false", "/usr/bin/true", "/no/such/program"] {
            guard case .unproved = await OwnSeal.test(every, root: cells, sandbox: program) else { fatalError("FAILED: A sandbox that runs nothing is no proof that nothing could be read: \(program)") }
        }
        check((try? fm.contentsOfDirectory(atPath: cells.path)) == [], "Nothing of the test stays")

        // One that runs all of the test and lets it read nothing at all, not even its own file.
        let blind = try files(base.appendingPathComponent("blind"), ["sandbox": """
            #!/bin/sh
            shift 2
            exec /usr/bin/sandbox-exec -p '(version 1)(allow default)(deny file-read-data (subpath "\(base.path)"))' "$@"
            """]).appendingPathComponent("sandbox")
        chmod(blind.path, 0o755)
        guard case .unproved = await OwnSeal.test(every, root: cells, sandbox: blind.path) else { fatalError("FAILED: Where the test can't read its own file either, nothing is proved") }

        // Other ways to the same file, from inside a run: none leads there.
        let cell = BenchSandbox.Cell(folder: cells.appendingPathComponent("ways/cell"))
        for folder in [cell.work, cell.repository] { try files(folder) }
        try BenchSandbox.makeFolders(cell)
        let profile = try BenchSandbox.agentProfile(cell: cell, port: nil, hidden: every, root: cells), answer = places[0].path + "/src/a"
        for (way, words) in [("a hard link", "ln '\(answer)' one && cat one"), ("a link", "ln -s '\(answer)' two; cat two"), ("a clone", "cp -c '\(answer)' three && cat three"),
                             ("moving it", "mv '\(answer)' four && cat four"), ("the disk's other name", "cat '/System/Volumes/Data\(answer)'"), ("other letters", "cat '\(answer.uppercased())'")] {
            let result = await BenchProcess.run([BenchSandbox.sandbox, "-p", profile, "/bin/sh", "-c", words], environment: ["PATH": "/usr/bin:/bin"], directory: cell.work.path)
            check(result?.output.contains("answer") == false && read(places[0].appendingPathComponent("src/a")) == "answer", "Not by \(way): \(result?.output ?? "") \(result?.errors ?? "")")
        }
    }

    // MARK: The person's tasks

    private static func ownListing(_ root: URL) async throws {
        let world = try world(root, "listing"), own = BenchOwn(root.appendingPathComponent("listing/store"))
        check(own.list() == BenchOwn.Listing(), "None before there is a folder")
        for id in ["own-1", "own-2", "own-3"] { _ = try own.keep(await own.make(draft(world.project, world.pictures), id: id)) }
        try files(own.root, ["other/task.json": "{}", "own-4/task.json": "{ \"title\": \"Half a task\" ", "own-5/task.json": "{ \"title\": \"Wrong\" }"])
        try fm.removeItem(at: own.root.appendingPathComponent("own-3/repo"))
        // One whose file was changed by hand to lay a test outside.
        _ = try own.keep(await own.make(draft(world.project, world.pictures), id: "own-6"))
        let file = own.root.appendingPathComponent("own-6/task.json")
        try read(file)?.replacingOccurrences(of: "\"test/a.sh\"", with: "\"../../a.sh\"").write(to: file, atomically: true, encoding: .utf8)
        let listing = own.list()
        check(Set(listing.tasks.map(\.id)) == ["own-1", "own-2"], "A broken task keeps no other from running: \(listing.tasks.map(\.id))")
        check(listing.broken.map(\.id) == ["own-3", "own-4", "own-5", "own-6"] && listing.broken[0].title == "Mend a" && listing.broken[0].why == "Some of its files are missing."
              && listing.broken[1].title == "A task without a name" && listing.broken[2].title == "Wrong", "And is shown, with why: \(listing.broken)")

        let suite = BenchOwn.suite(listing.tasks, in: own.root)
        check(suite.id == "own" && suite.title == "My Tasks" && suite.tasks.count == 2 && suite.tiers.isEmpty && suite.tasks.allSatisfy { fm.fileExists(atPath: $0.repository.path) }, "They are a suite of the benchmark")
        let plan = BenchPlan(suite: suite, harnesses: [BenchHarness.named("pi")!, BenchHarness.named("codex")!], model: "m")
        check(plan.cells(run: "r").count == 4, "Which a plan runs as any other")

        try own.rename("own-1", "  Another name\nand more")
        check(own.list().tasks.first { $0.id == "own-1" }?.title == "Another name" && (try? own.rename("own-1", " \n")) == nil && (try? own.rename("other", "x")) == nil, "Renamed to one line, and never to nothing")
        check(own.list().tasks.first { $0.id == "own-1" }?.origin == listing.tasks.first { $0.id == "own-1" }?.origin, "The rest of it is as it was")
        check(await own.size("own-1") > 0, "It has a size")
        try own.delete("own-1")
        for id in ["other", "../own-2", ".new-own-1", "own-"] { check((try? own.delete(id)) == nil, "Not a task's name: \(id)") }
        check(own.list().tasks.map(\.id) == ["own-2"] && fm.fileExists(atPath: own.root.path + "/other/task.json"), "Deleted, and nothing else")
        for id in (0 ..< 50).map({ _ in BenchOwn.identifier() }) where !BenchOwn.valid(id) { check(false, "A new task's name is a valid one: \(id)") }
    }

    // MARK: Results

    /// A result with one of these in every place where a result can have words.
    private static let planted = ["planted-name", "planted-path", "planted-message", "planted-code", "planted-error", "planted-tool", "planted-check", "planted-hash", "planted-log", "planted-reason", "planted-stop"]
    private static func ownResult(_ count: Int) -> BenchResult {
        var result = benchSample()
        let ids = (1 ... count).map { "own-planted-name-\($0)" }
        result.suite = .init(id: "own", version: 1, title: "planted-name", tasks: ids)
        result.problem = "planted-error"
        result.settings.closeCalls = [ids[0]]
        result.setup.missing = ["planted-log"]
        for index in result.harnesses.indices {
            result.harnesses[index].args = ["planted-message"]
            result.harnesses[index].coldStart?.error = "planted-error"
        }
        result.runs = result.runs.filter { (Int($0.task.dropFirst()) ?? 9) <= count }.map { run in
            var run = run
            run.task = ids[(Int(run.task.dropFirst()) ?? 1) - 1]
            run.error = "planted-error in planted-path"
            run.stop = "planted-stop"
            run.limit = run.limit ?? "planted-reason"
            run.nonce = "planted-hash"
            run.files = BenchFiles(folder: "/planted-path", events: "/planted-path", errors: "/planted-path", verify: "/planted-path")
            run.steps = [BenchStep(kind: .tool, text: "planted-code", result: "planted-tool")]
            run.verdict.problem = "planted-check"
            run.verdict.tampered = "planted-check"
            run.verdict.results = [.init(group: nil, status: .failed, id: "planted-name")]
            run.verdict.groups = [.init(name: "planted-name", tests: 0, total: 1)]
            run.scope = BenchScope(hit: ["planted-path"], missed: ["planted-path"], outside: ["planted-path"])
            return run
        }
        return result
    }

    private static func ownResults() throws {
        let four = ownResult(4), six = ownResult(6)
        var one = ownResult(1)
        one.skipped = []
        check(BenchFacts(result: one).facts.contains(" · 1 task · ") && BenchFacts(result: one).facts.contains("(close calls ") && !BenchFacts(result: one).facts.contains("1 tasks"), "One task is one: \(BenchFacts(result: one).facts)")
        check(four.suite.own && !benchSample().suite.own, "A result of the person's own tasks is known by its suite")
        // What a result holds is planted everywhere: were it exported as any other, it would show.
        let whole = String(decoding: try BenchArchive.encoder.encode(four), as: UTF8.self)
        check(planted.allSatisfy(whole.contains), "Every planted word is in the result: \(planted.filter { !whole.contains($0) })")
        for kind in [BenchExport.Kind.markdown, .csv] {
            let text = OwnExport.text(four, as: kind) ?? ""
            check(planted.allSatisfy { !text.contains($0) } && !text.contains("own-"), "None is in the \(kind.title): \(planted.filter(text.contains))")
            check((1 ... 4).allSatisfy { text.contains("Task \($0)") } && !text.contains("Task 5") && text.contains(kind == .csv ? "pi," : "| Pi |"), "The tasks are called by their number, and the harnesses by their names")
        }
        for kind in [BenchExport.Kind.json, .harbor, .swebench] {
            check(OwnExport.text(four, as: kind) == nil && BenchExport.text(four, as: kind).isEmpty && BenchExport.files(four, as: kind).isEmpty, "There is no \(kind.title) of it, whichever way it is asked for")
        }
        check(BenchExport.text(four, as: .csv) == OwnExport.text(four, as: .csv) && !BenchAdvisor.advise(four).contains { $0.kind == .best }, "The app's own export and advice know such a result")
        check(OwnExport.text(benchSample(), as: .markdown) == nil, "And this is the export of no other result")
        let bare = String(decoding: try BenchArchive.encoder.encode(OwnExport.bare(four)), as: UTF8.self)
        check(planted.allSatisfy { !bare.contains($0) }, "Nothing with words in it is copied: \(planted.filter(bare.contains))")
        check(OwnExport.bare(four).runs.map(\.outcome) == four.runs.map(\.outcome) && OwnExport.bare(four).runs.map(\.wall) == four.runs.map(\.wall) && OwnExport.bare(four).runs.map(\.server) == four.runs.map(\.server),
              "The figures are")
        var lost = four
        lost.suite.tasks.removeLast()
        check(OwnExport.text(lost, as: .csv)?.contains("planted") == false, "Nor by a task that the suite does not name any more")
        let offers = OwnExport.offers(4)
        check(offers.map(\.title) == ["Markdown", "CSV", "JSON", "SWE-bench"] && offers.map(\.enabled) == [true, true, false, false] && offers[0].text == "Tasks are called Task 1 to Task 4"
              && offers.allSatisfy { ($0.enabled ? OwnExport.text(four, as: $0.kind) != nil : OwnExport.text(four, as: $0.kind) == nil) } && OwnExport.offers(1)[0].text == "The task is called Task 1", "The menu offers what there is")

        // Under six tasks nobody is compared, however clear the figures look.
        check(OwnNote.text(four) == "With 4 tasks this shows how each did, not who is better. From 6 on it compares." && OwnNote.text(six) == nil && OwnNote.text(1).hasPrefix("With 1 task this"), "It says so, up to six")
        // The same figures from a suite of the app's own, whose advice compares.
        var shipped = four
        shipped.suite.id = "core"
        let advice = BenchAdvisor.advise(shipped), kept = OwnNote.advice(advice, for: four), names = four.harnesses.map(\.name)
        check(advice.contains { $0.kind == .best } && !kept.contains { item in item.kind == .best || item.harness != nil || names.count { item.text.contains($0) } > 1 },
              "No advice sets one against another: \(kept.map(\.text))")
        check(OwnNote.advice(BenchAdvisor.advise(six), for: six) == BenchAdvisor.advise(six), "From six on it does")
        var skipped = six
        skipped.skipped = [BenchSkip(task: six.suite.tasks[0], reason: "x")]
        check(OwnNote.text(skipped) == OwnNote.text(5) && !OwnNote.compares(skipped), "Only the tasks that ran count")
        check(OwnExport.text(four, as: .markdown)?.contains(OwnNote.text(4)) == true && OwnExport.text(six, as: .markdown)?.contains("not who is better") == false, "The export says it too")

        func task(_ harness: String) -> OwnTask {
            OwnTask(task: BenchTask(id: "own-1", title: "x", version: 1, language: "", difficulty: "", timeout: 1, maxTurns: 1, verify: .init(command: ["x"], timeout: 1)),
                    origin: .init(project: "/x", kept: Date(), harness: harness, command: "x", minutes: 1))
        }
        check(OwnNote.origins([]) == nil && OwnNote.origins([task("pi"), task("pi")]) == "Tasks kept from chats with Pi may suit Pi."
              && OwnNote.origins([task("codex"), task("pi"), task("pi")]) == "Kept from chats with Pi (2) and Codex (1). A task may suit the harness it was kept from.", "Where the tasks came from is said")
    }

    private static func ownTurns() {
        let test = ProjectCheck(command: "npm test")
        check(OwnTurn.of(changed: 2, check: test) == .ready && OwnTurn.ready.reason == nil, "A turn that changed files, in a project with a check, can be kept")
        check(OwnTurn.of(changed: 0, check: test).reason == "This turn changed no files" && OwnTurn.of(changed: nil, check: test).reason == "No copy of the files from before this turn"
              && OwnTurn.of(changed: 2, check: nil).reason == "Set a check for this project first" && OwnTurn.of(changed: 2, check: ProjectCheck(command: " ")).reason == "Set a check for this project first",
              "And where it can't, it says why")
    }

    // MARK: The sheet

    private static func ownEditor(_ root: URL) async throws {
        final class Desk: Sendable {
            let choices = Mutex<[KeepTaskEditor.Choice]>([]), outcome = Mutex<BenchOwn.Outcome>(.stopped), go = Mutex(false), stops = Mutex<[CheckRun.Stop?]>([])
        }
        let desk = Desk()
        func editor(earlier: Bool = true) -> KeepTaskEditor {
            KeepTaskEditor(project: "/p/shop", title: "Mend a", check: ProjectCheck(command: "npm test"), earlier: earlier, port: .init(
                words: { $0 == .message ? "Mend it." : "Look at a.\n\nMend it." }, changed: { $0 == .message ? ["src/a.ts", "src/a.test.ts"] : ["src/a.ts", "src/a.test.ts", "src/b.test.ts"] },
                needs: { ["node_modules", ".build"] }, size: { $0 == "node_modules" ? 312_000_000 : 1 },
                keep: { choice, stop, say in
                    desk.choices.withLock { $0.append(choice) }
                    await say(.with(2))
                    while !desk.go.withLock({ $0 }), stop.asked == nil { try? await Task.sleep(for: .milliseconds(5)) }
                    desk.stops.withLock { $0.append(stop.asked) }
                    return stop.asked == nil ? desk.outcome.withLock { $0 } : .stopped
                }, count: { 4 }))
        }
        var one = editor()
        await one.look()
        await one.find()
        check(one.words == "Mend it." && one.hidden == ["src/a.test.ts"] && one.needs == ["node_modules", ".build"] && one.sizes["node_modules"] == 312_000_000, "It opens with the message, and what it hides and takes")
        one.begin(.chat)
        await one.look()
        check(one.words == "Look at a.\n\nMend it." && one.hidden == ["src/a.test.ts", "src/b.test.ts"], "From the chat's beginning it has every message, and hides every test changed since")
        one.begin(.message)
        one.words = "Mend a, not b."
        one.begin(.chat)
        check(one.words == "Mend a, not b.", "The person's own words stay")
        let first = editor(earlier: false)
        first.begin(.chat)
        check(first.start == .message, "A chat's first message has nothing before it")
        one.words = " \n"
        check(one.choice == nil, "Without words there is nothing to try")
        one.tryAndKeep()
        check(one.phase == .asking && desk.choices.withLock { $0.isEmpty }, "And nothing is tried")

        one = editor()
        await one.find()
        one.without = [".build"]
        one.tryAndKeep()
        one.tryAndKeep()
        check(await until(.seconds(60)) { one.phase == .trying(.with(2)) } && desk.choices.withLock { $0 } == [.init(title: "Mend a", words: "Mend it.", start: .message, take: ["node_modules"])], "It is tried once, as chosen")
        one.stopTrying()
        check(await until(.seconds(60)) { one.phase == .asking } && !one.trying, "Stopped, the sheet is as it was")
        desk.outcome.withLock { $0 = .refused(OwnRefusal("Not kept: x", "y")) }
        desk.go.withLock { $0 = true }
        one.tryAndKeep()
        check(await until(.seconds(60)) { one.phase == .refused(OwnRefusal("Not kept: x", "y")) }, "Refused, it says why")
        desk.outcome.withLock { $0 = .kept(OwnTask(task: BenchTask(id: "own-1", title: "x", version: 1, language: "", difficulty: "", timeout: 1, maxTurns: 1, verify: .init(command: ["x"], timeout: 1)), origin: .init(project: "/x", kept: Date(), harness: "pi", command: "x", minutes: 1))) }
        one = editor()
        one.tryAndKeep()
        check(await until(.seconds(60)) { one.phase == .kept(4) }, "Kept, it says how many there are")
        desk.go.withLock { $0 = false }
        one = editor()
        one.tryAndKeep()
        check(await until(.seconds(60)) { one.phase == .trying(.with(2)) }, "At work")
        one.close()
        check(await until(.seconds(60)) { desk.stops.withLock { $0.last } == .closed }, "A sheet that closes ends its trial")
    }
}
