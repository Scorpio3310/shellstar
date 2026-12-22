import Foundation

// A merge that the app was stopped in, and what its next start does about it. The merge runs in this program started once
// more (SHELLSTAR_TEST_ONLY=gitcrash), and is ended as a crash ends an app: by force, with git left behind.
extension Tests {
    /// Merges a worktree back in a repository of the checks'. Only for the checks below, which end it.
    static func gitCrash() async throws {
        let values = ProcessInfo.processInfo.environment
        guard let root = values["GITCRASH_ROOT"], let tree = values["GITCRASH_TREE"] else { fatalError("FAILED: gitcrash is started by the checks") }
        let lab = GitLab(root: URL(fileURLWithPath: root))
        var work = lab.work
        let place = await work.place(tree)!, tried = try await work.tryMerge(place)
        if let shell = values["GITCRASH_SHELL"] { work.shell = ChatShell(path: shell, flags: ["-l"]) }
        lab.write("\(await work.merge(tried))", root + "/over")
    }

    /// A shop whose main has gone on, with work of the person's in it that no commit has, and a worktree to merge.
    private static func shop(_ temp: URL, _ name: String) throws -> (lab: GitLab, shop: String, tree: String) {
        let lab = try GitLab(temp, "crash " + name), (shop, tree) = pair(lab)
        lab.write("stashed\n", shop + "/c.txt"); lab.git("stash", "-q", in: shop)
        lab.write("b\n2\n", shop + "/b.txt"); lab.write("d\n", shop + "/gone/only.txt"); lab.git("add", ".", in: shop); lab.git("commit", "-qm", "B", in: shop)
        try fm.removeItem(atPath: shop + "/gone/only.txt")
        lab.write(String(repeating: "mine, and long\n", count: 9000), shop + "/c.txt"); chmod(shop + "/c.txt", 0o755)
        lab.write("mine\n", shop + "/mine.txt")
        var random = SystemRandomNumberGenerator()
        try Data((0 ..< 60_000).map { _ in UInt8.random(in: 0 ... 255, using: &random) }).write(to: URL(fileURLWithPath: tree + "/m.bin"))
        lab.git("add", ".", in: tree); lab.git("commit", "-qm", "M", in: tree)
        lab.git("update-ref", "ORIG_HEAD", "HEAD~", in: shop)
        return (lab, shop, tree)
    }
    /// Starts the merge in a program of its own, and ends that by force once a file is there.
    private static func crash(_ lab: GitLab, _ tree: String, shell: String? = nil, at file: String) async throws {
        let app = Process()
        app.executableURL = Bundle.main.executableURL
        var values = ProcessInfo.processInfo.environment
        try fm.createDirectory(atPath: lab.root.path + "/tmp", withIntermediateDirectories: true)
        values.merge(["SHELLSTAR_TEST_ONLY": "gitcrash", "GITCRASH_ROOT": lab.root.path, "GITCRASH_TREE": tree, "TMPDIR": lab.root.path + "/tmp/"]) { $1 }
        values["GITCRASH_SHELL"] = shell
        app.environment = values
        (app.standardInput, app.standardOutput, app.standardError) = (FileHandle.nullDevice, FileHandle.nullDevice, FileHandle.nullDevice)
        try app.run()
        await lab.until { fm.fileExists(atPath: lab.root.path + "/" + file) || !app.isRunning }
        check(app.isRunning, "The merge was still going when its app was ended: \(lab.read(lab.root.path + "/over"))")
        kill(app.processIdentifier, SIGKILL)
        app.waitUntilExit()
    }
    private static func number(_ file: String) -> pid_t { pid_t(((try? String(contentsOfFile: file, encoding: .utf8)) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)) ?? 0 }
    /// What the merge left in git's folder.
    private static func left(_ shop: String) -> [String] { ((try? fm.contentsOfDirectory(atPath: shop + "/.git")) ?? []).filter { $0.hasPrefix("shellstar-") } }
    /// The index is compared by its entries: git writes the files' dates anew.
    private static func whole(_ lab: GitLab, _ shop: String, _ tree: String) -> [GitLab.Whole] {
        lab.whole(shop, tree).map { GitLab.Whole(files: $0.files.filter { $0.key != ".git/index" }, refs: $0.refs + lab.git("ls-files", "--stage", "-v", in: shop) + lab.git("status", "--porcelain=v2", in: shop)) }
    }
    /// Ends a program that these checks left running, and nothing else: its number is from the file it wrote itself.
    private static func end(_ file: String) { let pid = number(file); if pid > 1 { kill(pid, SIGKILL) } }

    static func gitCrashes(_ temp: URL) async throws {
        try await crashedWhileWriting(temp)
        try await crashedWithCutFiles(temp)
        try await crashedAndGitWentOn(temp)
        try await crashedInAHook(temp)
        try await crashedInAHookThatHangs(temp)
        try await crashedElsewhere(temp)
    }

    /// The Mac loses its power while git writes the files.
    private static func crashedWhileWriting(_ temp: URL) async throws {
        let (lab, shop, tree) = try shop(temp, "power"), work = lab.work, root = lab.root.path
        lab.write("z\n", tree + "/z.slow"); lab.git("add", ".", in: tree); lab.git("commit", "-qm", "Z", in: tree)
        lab.program("echo $$ > \"\(root)/filter\"; echo began > \"\(root)/began\"; while [ ! -e \"\(root)/release\" ]; do sleep 0.05; done; exec cat", lab.bin + "/slow")
        lab.git("config", "filter.slow.smudge", "slow", in: shop); lab.write("*.slow filter=slow\n", shop + "/.git/info/attributes")
        let before = whole(lab, shop, tree)
        try await crash(lab, tree, at: "began")
        check(lab.read(shop + "/a.txt").hasPrefix("one\n") && left(shop).count == 1, "Half of the files are written when the app goes")
        // git is at work still: whoever looks now waits.
        let done = Shared(false), waiting = Task { let told = await work.recover(shop); done.set(true); return told }
        try await Task.sleep(for: .milliseconds(400))
        check(!done.get(), "A git that is still at work is let come to its end")
        // The one that waits for git goes first, as all go at once when the power does: nobody notes that git is over.
        let git = number(shop + "/.git/" + left(shop)[0] + "/git")
        if let parent = ProcessTree.entry(git)?.parent, parent > 1 { kill(parent, SIGKILL) }
        kill(git, SIGKILL); end(root + "/filter")
        let first = await waiting.value
        check(first == [GitRecovery(shop: "shop", branch: "fix", target: "main", lock: shop + "/.git/index.lock")] && left(shop).count == 1,
              "Nothing is touched while git's lock is there: \(first)")
        check(first[0].text.contains("git left its lock behind: ") && first[0].title == "A merge did not come to its end", "And it is said: \(first[0].text)")
        // The Mac has started since: the lock is no one's. While git can't be started for what is left, nothing is said to be
        // as it was, and what is needed for it stays.
        try fm.removeItem(atPath: shop + "/.git/info/attributes"); lab.git("config", "--remove-section", "filter.slow", in: shop)
        var kept = work
        kept.fence = { _, _ in nil }
        let unsure = await kept.recover(shop, booted: Date())
        check(unsure == [GitRecovery(shop: "shop", branch: "fix", target: "main", unsure: true)] && left(shop).count == 1 && unsure[0].text.hasSuffix("git could not say how shop stands now. Look at it in the terminal."),
              "Not taken back is not said to be: \(unsure)")
        lab.git("config", "filter.slow.smudge", "slow", in: shop); lab.write("*.slow filter=slow\n", shop + "/.git/info/attributes")
        let told = await work.recover(shop, booted: Date())
        same(before, whole(lab, shop, tree), "A merge that a power cut stopped is taken back")
        check(told == [GitRecovery(shop: "shop", branch: "fix", target: "main")] && told[0].title == "A merge was taken back"
              && told[0].text == "Shellstar was stopped while it merged fix into main in shop. Nothing was merged, and shop is as it was.", "And said: \(told)")
        let again = await work.recover(tree, booted: Date())
        check(again.isEmpty && left(shop).isEmpty, "Once")
    }

    /// The disk was full, git set the folder back and could not put the person's changes on again, and the app went before
    /// it could.
    private static func crashedWithCutFiles(_ temp: URL) async throws {
        for what in ["cut", "edited", "put back", "committed"] {
            let (lab, shop, tree) = try shop(temp, what), work = lab.work, root = lab.root.path, mine = lab.read(shop + "/c.txt")
            lab.program("while [ \"$1\" != -c ]; do shift; done\nshift; script=$1; shift 2\n(trap '' XFSZ; ulimit -f 30; eval \"$script\")\necho $$ > \"\(root)/shell\"\nwhile :; do sleep 0.05; done", lab.bin + "/full")
            let before = whole(lab, shop, tree)
            try await crash(lab, tree, shell: lab.bin + "/full", at: "shell")
            end(root + "/shell")
            let over = (try? fm.attributesOfItem(atPath: shop + "/.git/" + left(shop)[0] + "/over"))?[.modificationDate] as? Date
            check(over.map { $0 > Date(timeIntervalSinceNow: -3600) } == true, "When git was over is noted, though the disk is full")
            check(lab.read(shop + "/c.txt").count < mine.count && mine.hasPrefix(lab.read(shop + "/c.txt")), "git leaves the person's file cut off: \(lab.read(shop + "/c.txt").count) of \(mine.count)")
            switch what {
            case "cut":
                let told = await work.recover(shop, slack: 0)
                same(before, whole(lab, shop, tree), "The person's own file is whole again, and all else as it was")
                check(told == [GitRecovery(shop: "shop", branch: "fix", target: "main", back: [GitPath("c.txt")])] && told[0].title == "Your changes are back"
                      && told[0].text == "Shellstar was stopped while it merged fix into main in shop. git had not put your own changes to c.txt back whole. They are as they were again. Nothing was merged.", "And it is said: \(told)")
            case "edited":
                let cut = lab.read(shop + "/c.txt")
                lab.write(cut + "and more\n", shop + "/c.txt")
                let told = await work.recover(shop, slack: 0)
                check(lab.read(shop + "/c.txt") == cut + "and more\n", "What the person wrote since is not written over")
                check(told.count == 1 && told[0].back.isEmpty && told[0].left == [GitPath("c.txt")] && lab.read((told[0].copies ?? "") + "/c.txt") == mine, "The copy is where they can find it: \(told)")
                check(told[0].title == "A merge did not come to its end" && told[0].text.contains("c.txt changed since, so it was left alone. A copy of your own changes is in "), "And it is said: \(told[0].text)")
                let again = await work.recover(shop, slack: 0)
                check(again.isEmpty && lab.read((told[0].copies ?? "") + "/c.txt") == mine, "The copy stays")
            case "put back":
                // It looks as git may have left it. By its date it is the person's.
                lab.git("checkout", "--", "c.txt", in: shop)
                let told = await work.recover(shop, slack: 0)
                check(lab.read(shop + "/c.txt") == "c\n" && told.count == 1 && told[0].back.isEmpty && told[0].left == [GitPath("c.txt")] && lab.read((told[0].copies ?? "") + "/c.txt") == mine,
                      "What the person put back themselves is not changed again: \(told)")
            default:
                lab.write("other\n", shop + "/b.txt"); lab.git("commit", "-qm", "Later", "b.txt", in: shop)
                let after = lab.all(shop), told = await work.recover(shop, slack: 0)
                check(told.count == 1 && told[0].moved && told[0].left == [GitPath("c.txt")] && lab.read((told[0].copies ?? "") + "/c.txt") == mine && !told[0].text.contains("Nothing was merged"),
                      "Where the person has committed since, only the copy is given: \(told)")
                check(lab.all(shop).filter { !$0.key.hasPrefix(".git/shellstar-") } == after.filter { !$0.key.hasPrefix(".git/shellstar-") }, "And nothing is touched")
            }
        }
    }

    /// The app goes before git has even begun, and git does it all alone.
    private static func crashedAndGitWentOn(_ temp: URL) async throws {
        for edited in [false, true] {
            let (lab, shop, tree) = try shop(temp, edited ? "alone, then edited" : "alone"), work = lab.work, root = lab.root.path, mine = lab.read(shop + "/c.txt")
            lab.program("while [ \"$1\" != -c ]; do shift; done\nshift; script=$1; shift 2\necho waits > \"\(root)/waits\"\nwhile [ ! -e \"\(root)/go\" ]; do sleep 0.05; done\neval \"$script\"", lab.bin + "/late")
            try await crash(lab, tree, shell: lab.bin + "/late", at: "waits")
            let done = Shared(false), waiting = Task { let told = await work.recover(shop); done.set(true); return told }
            try await Task.sleep(for: .milliseconds(400))
            check(!done.get() && left(shop).count == 1, "A shell that takes its time is waited for")
            if edited {
                // It is over, and the person has gone on, before the next start.
                waiting.cancel()
                _ = await waiting.value
                lab.write("", root + "/go")
                await lab.until { number(shop + "/.git/" + (left(shop).first ?? "") + "/git") > 1 }
                let git = number(shop + "/.git/" + left(shop)[0] + "/git")
                await lab.until { ProcessTree.entry(git).map(\.zombie) ?? true }
                lab.write("less\n", shop + "/c.txt")
                let told = await work.recover(shop, slack: 0)
                check(told.isEmpty && left(shop).isEmpty && lab.read(shop + "/c.txt") == "less\n" && fm.fileExists(atPath: shop + "/m.bin"), "After a merge that went well, what the person does is no matter for the app: \(told)")
                continue
            }
            lab.write("", root + "/go")
            let told = await waiting.value
            check(told.isEmpty && left(shop).isEmpty, "A merge that came to its end alone is no news: \(told)")
            check(lab.git("log", "-1", "--format=%s", in: shop) == "Merge branch 'fix'" && fm.fileExists(atPath: shop + "/m.bin") && lab.read(shop + "/c.txt") == mine
                  && !fm.fileExists(atPath: shop + "/gone/only.txt"), "It is merged, and the person's changes are there")
        }
    }

    /// The app goes while a hook runs, and the hook says no.
    private static func crashedInAHook(_ temp: URL) async throws {
        for staged in [false, true] {
            let (lab, shop, tree) = try shop(temp, staged ? "staged" : "hook"), work = lab.work, root = lab.root.path
            lab.hook("commit-msg", "echo began > \"\(root)/began\"; while [ ! -e \"\(root)/release\" ]; do sleep 0.05; done; exit 1", in: shop)
            let before = whole(lab, shop, tree)
            try await crash(lab, tree, at: "began")
            let git = number(shop + "/.git/" + left(shop)[0] + "/git")
            lab.write("", root + "/release")
            await lab.until { ProcessTree.entry(git).map(\.zombie) ?? true }
            check(fm.fileExists(atPath: shop + "/.git/MERGE_HEAD"), "git leaves its merge open")
            if staged {
                lab.write("settled\n", shop + "/a.txt"); lab.git("add", "a.txt", in: shop)
                let after = whole(lab, shop, tree), told = await work.recover(shop, slack: 0)
                same(after.map { GitLab.Whole(files: $0.files.filter { !$0.key.hasPrefix(".git/shellstar-") }, refs: $0.refs) }, whole(lab, shop, tree), "A merge that the person goes on with is theirs")
                check(told.isEmpty && fm.fileExists(atPath: shop + "/.git/MERGE_HEAD"), "And stays open: \(told)")
            } else {
                var kept = work
                kept.fence = { _, _ in nil }
                let unsure = await kept.recover(shop)
                check(unsure.count == 1 && unsure[0].unsure && fm.fileExists(atPath: shop + "/.git/MERGE_HEAD") && left(shop).count == 1, "A merge that can't be taken back is said to be open: \(unsure)")
                let told = await work.recover(shop)
                same(before, whole(lab, shop, tree), "A merge that a hook refused is taken back")
                check(told == [GitRecovery(shop: "shop", branch: "fix", target: "main")], "And said: \(told)")
            }
        }
    }

    /// The app is ended by force because a hook hangs, and git and the hook are there still when it is opened again.
    @MainActor private static func crashedInAHookThatHangs(_ temp: URL) async throws {
        for how in ["stopped", "in time"] {
            let (lab, shop, tree) = try shop(temp, "hangs, " + how), work = lab.work, root = lab.root.path
            lab.hook("commit-msg", "echo $$ > \"\(root)/began\"; while :; do sleep 0.05; done", in: shop)
            let before = whole(lab, shop, tree)
            try await crash(lab, tree, at: "began")
            await lab.until { number(root + "/began") > 1 }
            func gone() -> Bool { ProcessTree.entry(number(root + "/began")).map(\.zombie) ?? true }
            check(!gone(), "The hook hangs on when the app has gone")
            if how == "in time" {
                let done = Shared(false), waiting = Task { let told = await work.recover(tree, given: 0, grace: 2); done.set(true); return told }
                check(await lab.within { done.get() }, "The wait for a git from before has an end")
                let told = await waiting.value
                check(told == [GitRecovery(shop: "shop", branch: "fix", target: "main")] && gone(), "A git from before that hangs is stopped when its time is over: \(told)")
                same(before, whole(lab, shop, tree), "And its merge is taken back")
                continue
            }
            let desk = GitDesk(work: work), chat = GitTalk().chat(tree), other = GitTalk().chat(shop)
            let recovering = Task { await desk.recover([(shop, nil), (tree, nil)]) }
            _ = await lab.within { desk.pending(in: tree)?.hook != nil }
            let merge = desk.pending(in: shop)
            check(merge?.words.hasPrefix("git is still merging fix into main in shop, from before Shellstar was closed. The repository's commit-msg hook is running. If it is not done by ") == true && merge?.run != nil,
                  "It is said at once, in the project and in its worktree: \(merge?.words ?? "nothing")")
            check(desk.offer(chat) == GitOffer(linked: true, commit: GitPending.reason, merge: GitPending.reason, remove: GitPending.reason) && desk.offer(other)?.commit == GitPending.reason,
                  "Until it is settled none of the three is there: \(String(describing: desk.offer(chat)))")
            desk.go(.merge, chat)
            check(desk.sheet == nil && desk.refused == merge, "Also not from a line in the conversation, which says why")
            desk.understood()
            // git's lock stays behind, as of a git that had to be killed.
            lab.write("", shop + "/.git/index.lock")
            merge?.run?.stop()
            check(await lab.within { gone() }, "Stop ends git and its hook")
            await recovering.value
            let stuck = desk.pending(in: tree)
            check(stuck?.run == nil && stuck?.command == "rm '\(shop)/.git/index.lock'" && desk.offer(chat)?.merge == GitPending.reason && desk.told.count == 1, "What is in the way is told, with the command for it: \(stuck?.words ?? "nothing") \(stuck?.command ?? "")")
            desk.read()
            lab.run(["/bin/sh", "-c", stuck?.command ?? "false"], in: root)
            desk.lookAgain(tree)
            _ = await lab.within { !desk.told.isEmpty }
            check(desk.told == [GitRecovery(shop: "shop", branch: "fix", target: "main")] && desk.pending.isEmpty && desk.offer(chat)?.merge == nil, "Looked at again after that, it is taken back, and all three are there: \(desk.told)")
            same(before, whole(lab, shop, tree), "And all is as it was")
        }
    }

    /// What is not a merge of an app that has gone is let be.
    private static func crashedElsewhere(_ temp: URL) async throws {
        let (lab, shop, tree) = try shop(temp, "else"), work = lab.work, root = lab.root.path, data = shop + "/.git/"
        lab.hook("commit-msg", "echo began > \"\(root)/began\"; while [ ! -e \"\(root)/release\" ]; do sleep 0.05; done", in: shop)
        let place = await work.place(tree)!, tried = try await work.tryMerge(place)
        let merging = Task { await work.merge(tried) }
        await lab.until { fm.fileExists(atPath: root + "/began") }
        let during = left(shop), done = Shared(false), looking = Task { let told = await work.recover(shop, booted: Date()); done.set(true); return told }
        // It comes back at once. Should it wait for the merge, both would wait for ever.
        for _ in 0 ..< 1200 where !done.get() { try await Task.sleep(for: .milliseconds(50)) }
        if !done.get() { lab.write("", root + "/release"); check(false, "A merge that is going on is not waited for") }
        let told = await looking.value
        check(told.isEmpty && during.count == 1 && left(shop) == during && fm.fileExists(atPath: data + "MERGE_HEAD"), "A merge that is going on is not touched")
        lab.write("", root + "/release")
        let end = await merging.value
        if case .done = end {} else { check(false, "And comes to its end: \(end)") }
        check(left(shop).isEmpty, "Then nothing is left of it")

        func folder(_ name: String, _ files: [String], old: Bool) throws -> String {
            for file in files { lab.write("x", data + name + "/" + file) }
            if old { try fm.setAttributes([.modificationDate: Date(timeIntervalSinceNow: -200_000)], ofItemAtPath: data + name) }
            return name
        }
        let young = try folder("shellstar-" + UUID().uuidString, ["index", "message"], old: false), old = try folder("shellstar-" + UUID().uuidString, ["index", "message", "paths", "trace"], old: true)
        let foreign = try folder("shellstar-" + UUID().uuidString, ["index", "letter"], old: true), unread = try folder("shellstar-" + UUID().uuidString, ["merge", "yours/0"], old: true)
        let kept = try folder("shellstar-kept-" + UUID().uuidString, ["c.txt"], old: true)
        let none = await work.recover(shop)
        check(none.isEmpty && Set(left(shop)) == [young, foreign, unread, kept] && !fm.fileExists(atPath: data + old),
              "Of a commit that was stopped the leavings go after a day. What the app does not know, what it can't read and the copies stay: \(left(shop))")
        let outside = await work.recover(root)
        check(outside.isEmpty, "Outside a repository there is nothing to do")
    }
}
