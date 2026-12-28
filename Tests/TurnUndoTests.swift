import Foundation

/// Undo a Turn, on throwaway folders with a Trash of their own: SHELLSTAR_TEST_ONLY=undo runs these alone.
/// SHELLSTAR_FUZZ=3000 plays that many random turns instead of a few, and SHELLSTAR_FUZZ_SEED=<seed> begins with that one,
/// as a failure names it.
extension Tests {
    static func turnUndo(_ temp: URL) async throws {
        let root = temp.appendingPathComponent("undo")
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        // SHELLSTAR_UNDO_PARTS=late,gone runs these of them alone.
        let env = ProcessInfo.processInfo.environment, wanted = env["SHELLSTAR_UNDO_PARTS"].map { Set($0.split(separator: ",").map(String.init)) }
        undoPaths()
        undoEdits()
        let parts: [(String, @MainActor (URL) async throws -> Void)] = [
            ("whole", undoWhole), ("stays", undoStays), ("letters", undoLetters), ("links", undoLinks), ("company", undoCompany),
            ("repositories", undoRepositories), ("inner", undoInner), ("innerquits", undoInnerQuits), ("lends", undoInnerLends), ("secrets", undoSecrets), ("folders", undoFolders), ("limits", undoLimits), ("room", undoRoom), ("waits", undoWaits),
            ("late", undoLate), ("gone", undoGone), ("twice", undoTwice), ("many", undoMany), ("upkeep", undoUpkeep), ("quits", undoQuits),
            ("others", undoOthers), ("chat", undoChat), ("box", undoBox), ("review", undoReview),
        ]
        for (name, part) in parts where wanted?.contains(name) ?? true { try await part(root) }
        if wanted != nil, wanted?.contains("fuzz") != true { return }

        let first = env["SHELLSTAR_FUZZ_SEED"].flatMap(UInt64.init) ?? 1
        let count = env["SHELLSTAR_FUZZ"].flatMap(Int.init) ?? (env["SHELLSTAR_FUZZ_SEED"] == nil ? 24 : 1)
        let bad = await UndoFuzz.run(root.appendingPathComponent("fuzz"), first: first, count: count)
        if let bad { print("SHELLSTAR_TEST_ONLY=undo SHELLSTAR_FUZZ_SEED=… plays it again: " + bad) }
        check(bad == nil, "\(count) random turns from seed \(first) on, undone and redone: every byte, permission and link is as before, and what somebody changed since stays")
    }

    // MARK: Room on the disk

    /// A large file that is written anew at each of fifty steps: each look copies it, and the copies nothing needs go while the turn
    /// still runs. SHELLSTAR_UNDO_LARGE makes it as large as asked, to see what that takes with the limits of the app.
    @MainActor static func undoRoom(_ root: URL) async throws {
        let asked = ProcessInfo.processInfo.environment["SHELLSTAR_UNDO_LARGE"].flatMap(Int.init), size = asked ?? 300_000
        var limits = UndoLimits()
        if asked == nil { limits.spare = 2_000_000 }
        let bench = try UndoBench(root, "room", limits: limits)
        func fill(_ name: String) throws {
            var data = Data(count: size)
            data.withUnsafeMutableBytes { arc4random_buf($0.baseAddress, size) }
            try data.write(to: URL(fileURLWithPath: bench.path(name)))
        }
        func read(_ name: String) throws -> Data { try Data(contentsOf: URL(fileURLWithPath: bench.path(name))) }
        for name in ["a.txt", "inside/b.txt"] { try bench.write(name, "1\n") }
        try bench.git(["init", "-q", "inside"])
        try fill("large.bin")
        try fill("inside/large.bin")
        let first = try read("large.bin"), inside = try read("inside/large.bin")
        await bench.store.warm()
        // A turn before it, whose copies are needed.
        let before = try await bench.turn { try fill("large.bin") }!, ticket = bench.store.ask("chat")
        await bench.store.wait(for: ticket)
        let start = TurnUndo.size(bench.place)
        var most = start, looks = 0, slowest = Duration.zero
        for step in 1 ... 50 {
            try fill(step % 2 == 0 ? "large.bin" : "inside/large.bin")
            var look = UndoGlance.busy
            let clock = ContinuousClock.now
            for _ in 0 ..< 400 {
                look = await bench.store.glance(ticket)
                if case .busy = look { try await Task.sleep(for: .milliseconds(10)) } else { break }
            }
            slowest = max(slowest, .now - clock)
            if case .seen = look { looks += 1 }
            most = max(most, TurnUndo.size(bench.place))
        }
        let turn = try await bench.end(ticket, chat: "chat")!
        await bench.store.warm()
        let last = TurnUndo.size(bench.place)
        if asked != nil { print("MEASURED room: \(size) bytes, \(looks) looks: \(start / 1_000_000) MB before the turn, at most \(most / 1_000_000) MB, \(last / 1_000_000) MB after it, slowest look \(slowest)") }
        check(looks == 50 && most < start + limits.spare + Int64(size * 6) && last < start + limits.spare + Int64(size * 6), "room: of a large file that every step writes anew only what is needed stays: \(start) → \(most) → \(last), \(looks) looks")
        check(turn.files.map(\.shown) == ["large.bin"] && turn.inner?.flatMap(\.files).map(\.shown) == ["inside/large.bin"], "room: and the turn has both files: \(turn.files.map(\.shown))")
        for turn in [turn, before] { _ = try await bench.undo(turn) }
        let back = await bench.store.takeBack([UndoBack(path: UndoPath("inside/large.bin"), turns: [turn.id])])
        check(try read("large.bin") == first && read("inside/large.bin") == inside, "room: and each turn's copy is still there to go back to: \(back)")
    }

    // MARK: Names

    static func undoPaths() {
        let good = ["a", "a/b", "...", "..a", ".gitignore", "git", ".git2", "č/ž", "-r", "a b"], bad = ["", "/a", "a/", "a//b", ".", "..", "a/../b", "a/.", ".git", "a/.GIT/b", ".g\u{200C}it", "a\u{0}b"]
        check(good.allSatisfy { UndoPath($0).sound } && bad.allSatisfy { !UndoPath($0).sound }, "A path that leads out of the project, or into its repository, is no path to put a file at")
        let secret = [".env", ".env.local", "a/.ENV", "server.pem", "x/tls.KEY", "a.p12", "id_rsa", "id_ed25519.pub", ".npmrc", ".netrc", "aws-credentials.json", "Credentials/x",
                      // Below a package folder too: what is no code, what is a secret wherever it is, and what a folder above the packages says.
                      "node_modules/x/credentials.json", "node_modules/x/credentials", "vendor/id_rsa", "node_modules/x/.env", "node_modules/x/tls.key", "node_modules/x/.npmrc",
                      "node_modules/x/key.pem/index.js", "credentials/node_modules/a.js", "src/credentials.js", "Node_Modules/x/credentials.js"]
        let plain = [".env.example", "env", "keyboard.ts", "pem.txt", "grid_x", "environment.swift", "src/monkey.swift",
                     "node_modules/@grpc/grpc-js/build/src/call-credentials.js", "lib/python3.13/site-packages/botocore/credentials.py", "node_modules/x/Credentials/index.D.TS",
                     "vendor/aws/src/Credentials/CredentialProvider.php", ".build/checkouts/soto/id_token.swift"]
        check(secret.allSatisfy { TurnUndo.secret(UndoPath($0)) } && plain.allSatisfy { !TurnUndo.secret(UndoPath($0)) }, "Which names say that a file holds a secret")
        // Packages count only from the project's folder on: one that lies in a folder of that name is no package.
        check(TurnUndo.secret(UndoPath("vendor/shop/src/credentials.js"), below: UndoPath("vendor/shop")) && !TurnUndo.secret(UndoPath("vendor/shop/node_modules/x/credentials.js"), below: UndoPath("vendor/shop")),
              "And where the project itself lies says nothing")
        let one = UndoPath("\u{010D}"), two = UndoPath("c\u{030C}")
        check(one != two && one.folded == two.folded && UndoPath("ΣΑΣ").folded == UndoPath("σας").folded && UndoPath("Src/A").folded == UndoPath("sRC/a").folded,
              "Names are told apart by their bytes, and compared as the volume does it only where that is asked")
        let odd = UndoPath([0x61, 0xFF, 0x2F, 0x62]), coded = try? JSONDecoder().decode([UndoPath].self, from: JSONEncoder().encode([odd, one]))
        check(coded == [odd, one], "A name that is not text is written down and read back whole")
    }

    // MARK: Back as it was

    static func undoWhole(_ root: URL) async throws {
        let bench = try UndoBench(root, "whole")
        try bench.repository()
        try bench.write("src/app.ts", "one\ntwo\nthree\n")
        try bench.write("src/dos.txt", "one\r\ntwo\r\n")
        try bench.write("private.txt", "for me\n", 0o600)
        try bench.write("run.sh", "#!/bin/sh\n", 0o755)
        try bench.write("old name.txt", "moved\n")
        try bench.write("go/away.txt", "gone\n")
        try bench.write("Letters.txt", "same\n")
        try bench.write("was/a/folder.txt", "in it\n")
        try bench.write("was-a-file", "a file\n")
        try bench.write("žaba 🐸/-r", "odd\n")
        try bench.write(String(repeating: "n", count: 250), "long\n")
        symlink("src/app.ts", bench.path("link"))
        symlink("nowhere", bench.path("broken"))
        mkdir(bench.path("empty"), 0o750)
        // What a hostile project could have in wait: a filter, a hook and a watcher that leave a mark.
        let mark = bench.base.appendingPathComponent("ran").path
        try bench.write(".gitattributes", "* text=auto eol=crlf filter=mark working-tree-encoding=UTF-16 ident\n")
        try bench.append("/.git/config", "[core]\n\tfsmonitor = touch '\(mark)'\n\thooksPath = hooks\n[filter \"mark\"]\n\tclean = touch '\(mark)'; cat\n\tsmudge = touch '\(mark)'; cat\n\trequired = true\n[include]\n\tpath = more\n")
        try bench.append("/.git/hooks/post-index-change", "#!/bin/sh\ntouch '\(mark)'\n")
        chmod(bench.path(".git/hooks/post-index-change"), 0o755)
        let before = bench.disk(), repository = UndoDisk(bench.path(".git"))
        let turn = try await bench.turn {
            try bench.write("src/app.ts", "one\nzwei\nthree\nfour\n")
            try bench.write("src/dos.txt", "one\ntwo\n")
            try bench.write("private.txt", "for all\n")
            chmod(bench.path("private.txt"), 0o644)
            chmod(bench.path("run.sh"), 0o644)
            rename(bench.path("old name.txt"), bench.path("new name.txt"))
            try fm.removeItem(atPath: bench.path("go"))
            rename(bench.path("Letters.txt"), bench.path("LETTERS.txt"))
            try fm.removeItem(atPath: bench.path("was"))
            try bench.write("was", "a file now\n")
            unlink(bench.path("was-a-file"))
            try bench.write("was-a-file/now.txt", "a folder now\n")
            try bench.write("žaba 🐸/-r", "changed\n")
            unlink(bench.path(String(repeating: "n", count: 250)))
            unlink(bench.path("link"))
            try bench.write("link", "a file now\n")
            unlink(bench.path("broken"))
            symlink("/etc/hosts", bench.path("broken"))
            rmdir(bench.path("empty"))
            try bench.write("brand/new/file.txt", "new\n")
        }
        let after = bench.disk()
        check(turn != nil && turn!.count == turn!.files.count && turn!.aside.isEmpty && turn!.others.isEmpty && !turn!.committed && !turn!.switched, "A turn that changed files is kept")
        let kinds = Dictionary(turn!.files.map { ($0.shown, $0.kind) }) { $1 }
        check(kinds["src/app.ts"] == .changed && kinds["brand/new/file.txt"] == .new && kinds["go/away.txt"] == .deleted && kinds["new name.txt"] == .new && kinds["old name.txt"] == .deleted
              && kinds["run.sh"] == .changed && kinds["Letters.txt"] == .changed && kinds["LETTERS.txt"] == nil && kinds["link"] == .changed, "Which files it changed, made and took away; a name in other letters is one file")
        let counts = turn!.files.first { $0.shown == "src/app.ts" }
        check(counts?.added == 2 && counts?.removed == 1, "The lines it added and removed")
        let undone = try await bench.undo(turn!)
        check(undone.failed.isEmpty && undone.stayed.isEmpty && undone.done.count == turn!.count && bench.disk() == before,
              "Undone, every byte, line end, permission, link, name and folder is as it was: " + before.against(bench.disk()))
        check(UndoDisk(bench.path(".git")) == repository && !fm.fileExists(atPath: mark), "The project's repository is as it was, and none of its filters, hooks and watchers ran")
        let trash = try fm.contentsOfDirectory(atPath: bench.base.path + "/trash")
        check(trash.count >= 3 && bench.inTrash("new\n") && bench.inTrash("a folder now\n"), "What was new went to the Trash")
        let redone = try await bench.redo(turn!)
        check(redone.failed.isEmpty && redone.stayed.isEmpty && bench.disk() == after, "Redone, all of it is as the turn left it: " + after.against(bench.disk()))
        check(try await bench.undo(turn!).failed.isEmpty && bench.disk() == before, "And undone once more")
        check(UndoDisk(bench.path(".git")) == repository && !fm.fileExists(atPath: mark), "Still nothing of the project's ran")

        let nothing = try await bench.turn {}
        let same = try await bench.turn { try bench.write("src/app.ts", "one\ntwo\nthree\n") }
        check(nothing == nil && same == nil, "A turn that changed nothing, or wrote the same again, has nothing to undo")
        mkfifo(bench.path("pipe"), 0o644)
        check(try await bench.turn { try bench.write("beside the pipe", "x") }?.files.map(\.shown) == ["beside the pipe"], "Something that is no file is passed over, and holds nothing up")

        // Nor does what something wrote into the store itself.
        let planted = try UndoBench(root, "planted"), sign = planted.base.appendingPathComponent("ran").path, hooks = planted.base.appendingPathComponent("hooks")
        try planted.write("a.txt", "1\n")
        _ = try await planted.turn { try planted.write("a.txt", "2\n") }
        try fm.createDirectory(at: hooks, withIntermediateDirectories: true)
        try "#!/bin/sh\ntouch '\(sign)'\n".write(to: hooks.appendingPathComponent("post-index-change"), atomically: false, encoding: .utf8)
        chmod(hooks.path + "/post-index-change", 0o755)
        let settings = planted.place.appendingPathComponent("store.git/config")
        try (String(contentsOf: settings, encoding: .utf8) + "[core]\n\tfsmonitor = touch '\(sign)'\n\thooksPath = \(hooks.path)\n").write(to: settings, atomically: false, encoding: .utf8)
        let own = try await planted.turn { try planted.write("a.txt", "3\n") }!
        check(try await planted.undo(own).done == ["a.txt"] && planted.read("a.txt") == "2\n" && !fm.fileExists(atPath: sign), "Settings and hooks in the store run nothing either")
    }

    // MARK: The person's own work

    static func undoStays(_ root: URL) async throws {
        let bench = try UndoBench(root, "stays")
        try bench.repository()
        for name in ["a", "b", "c", "d"] { try bench.write(name + ".txt", name + "\n") }
        let turn = try await bench.turn {
            for name in ["a", "b", "c"] { try bench.write(name + ".txt", name + " by the turn\n") }
            unlink(bench.path("d.txt"))
            try bench.write("new.txt", "new\n")
            try bench.write("new too.txt", "new\n")
        }!
        // The person goes on with some of them.
        try bench.write("b.txt", "b by me\n")
        chmod(bench.path("c.txt"), 0o600)
        try bench.write("d.txt", "d by me\n")
        try bench.write("new.txt", "new, and mine\n")
        let plan = try await bench.store.plan(turn.id, said: ["a.txt", bench.path("b.txt"), "new too.txt"]).get()
        check(plan.files(.since).map(\.shown) == ["b.txt", "c.txt", "d.txt", "new.txt"] && plan.files(.said).map(\.shown) == ["a.txt", "new too.txt"] && plan.asks,
              "A file that is not as the turn left it any more is named as changed since, also when only its permissions are other")
        let all = try await bench.store.undo(turn.id, only: Set(plan.files.map(\.path))).get()
        check(all.done == ["a.txt", "new too.txt"] && all.stayed == ["b.txt", "c.txt", "d.txt", "new.txt"] && all.failed.isEmpty, "It is not put back, though it was asked for")
        check(bench.read("a.txt") == "a\n" && bench.read("b.txt") == "b by me\n" && bench.read("c.txt") == "c by the turn\n" && bench.perms("c.txt") == 0o600
              && bench.read("d.txt") == "d by me\n" && bench.read("new.txt") == "new, and mine\n" && bench.read("new too.txt") == nil, "The person's own work is as they left it")
        check(all.turn.stayedFiles == all.stayed && all.turn.undoneFiles == all.done, "What went back and what stayed is written down")
        try bench.write("a.txt", "a by me, after the undo\n")
        let redone = try await bench.redo(turn)
        check(redone.stayed == ["a.txt"] && redone.done == ["new too.txt"] && bench.read("a.txt") == "a by me, after the undo\n" && bench.read("new too.txt") == "new\n",
              "Redo too leaves what was changed since the undo")

        // Only some of them.
        let two = try await bench.turn { try bench.write("a.txt", "1\n"); try bench.write("b.txt", "2\n") }!
        let some = try await bench.store.undo(two.id, only: [UndoPath("b.txt")]).get()
        check(some.done == ["b.txt"] && some.stayed == ["a.txt"] && bench.read("a.txt") == "1\n" && bench.read("b.txt") == "b by me\n", "Only the files that were chosen go back")
        let none = try await bench.turn { try bench.write("a.txt", "3\n") }!
        check(try await bench.store.undo(none.id, only: []).get().turn.undone == nil && bench.read("a.txt") == "3\n", "None chosen, none touched, and the turn can still be undone")

        // Folders the person made or took away since the turn are theirs too.
        try bench.write("old/x.txt", "1\n")
        let folders = try await bench.turn { try fm.removeItem(atPath: bench.path("old")); try bench.write("a.txt", "4\n"); mkdir(bench.path("made"), 0o755) }!
        mkdir(bench.path("old"), 0o755)
        rmdir(bench.path("made"))
        let own = bench.disk()
        _ = try await bench.undo(folders)
        check(bench.read("old/x.txt") == "1\n" && !bench.there("made"), "A file comes back into a folder that somebody made again")
        _ = try await bench.redo(folders)
        check(bench.disk() == own, "Redo leaves that folder, and does not make one that somebody took away: " + own.against(bench.disk()))

        // Saved in the very moment in which the file is changed.
        try await undoMoments(root)
    }
    /// A file that is saved at any step of an undo or a redo stays where it is, whichever file it is. Only the one that
    /// is on its way to the Trash in that very step may be found there.
    static func undoMoments(_ root: URL) async throws {
        let late = UndoStep(), bench = try UndoBench(root, "moment", step: late)
        var lost: [String] = [], steps = 0
        for back in [false, true] {
            for name in ["a.txt", "gone.txt", "new.txt"] {
                var binned = 0, number = 1
                while true {
                    try bench.write("a.txt", "before\n")
                    try bench.write("gone.txt", "before\n")
                    unlink(bench.path("new.txt"))
                    let turn = try await bench.turn { try bench.write("a.txt", "after\n"); try bench.write("new.txt", "after\n"); unlink(bench.path("gone.txt")) }!
                    if back { _ = try await bench.store.undo(turn.id).get() }
                    let words = back ? "redo" : "undo", mine = "mine, at step \(number) of the \(words) of \(name)\n"
                    late.at(number) { try? bench.write(name, mine) }
                    let answer = back ? await bench.store.redo(turn.id) : await bench.store.undo(turn.id)
                    guard late.came else { break }
                    late.at(0) {}
                    if bench.read(name) != mine {
                        if bench.inTrash(mine), name == (back ? "gone.txt" : "new.txt") { binned += 1 } else { lost.append("\(mine)\(answer)") }
                    }
                    number += 1
                    steps += 1
                }
                late.at(0) {}
                if binned > 1 { lost.append("\(name) went to the Trash at \(binned) steps") }
            }
        }
        check(lost.isEmpty && steps >= 24, "What is saved as a step of an undo or a redo is about to happen stays, at each of \(steps) steps: \(lost)")
    }

    // MARK: Letters

    static func undoLetters(_ root: URL) async throws {
        // The volume says which names are one. That is asked for every letter that has another form, as a file lost for
        // two names that are one is lost for good.
        let bench = try UndoBench(root, "letters")
        var names: [String] = [], seen = Set<[UInt8]>()
        for value in UInt32(0x41) ... 0x1FFFF where !(0xAC00 ... 0xD7A3).contains(value) {
            guard let letter = Unicode.Scalar(value), letter.properties.generalCategory != .unassigned, letter.properties.generalCategory != .privateUse else { continue }
            let text = String(letter), forms = [text.lowercased(), text.uppercased(), text.decomposedStringWithCanonicalMapping, text.folding(options: .caseInsensitive, locale: nil)]
            guard letter.properties.changesWhenCaseFolded || letter.properties.changesWhenUppercased || forms.contains(where: { Array($0.utf8) != Array(text.utf8) }) else { continue }
            for name in [text] + forms where seen.insert(Array(name.utf8)).inserted { names.append(name) }
        }
        names += ["a\u{301}\u{327}", "a\u{327}\u{301}", "\u{AC00}", "\u{1100}\u{1161}", "\u{1C87}", "x\u{200D}y", "xy"]
        var files: [UInt64: [String]] = [:]
        for name in names {
            let file = open(bench.path(name), O_CREAT | O_WRONLY | O_CLOEXEC, 0o600)
            var info = stat()
            guard file >= 0, fstat(file, &info) == 0 else { return check(false, "A file named \(name.debugDescription)") }
            close(file)
            files[info.st_ino, default: []].append(name)
        }
        let folds = try !UndoFolder(bench.project).tellsCase
        let split = files.values.filter { Set($0.map { UndoPath($0).folded }).count > 1 }
        check(!folds || split.isEmpty, "Names that are one file to the volume are one to Undo, for each of \(names.count): \(split.prefix(3))")
        let joined = Dictionary(grouping: files.values.map { UndoPath($0[0]).folded }) { $0 }.filter { $1.count > 1 }
        check(!folds || joined.isEmpty, "And no others are: \(joined.keys.prefix(3).map(\.text))")
        try fm.removeItem(atPath: bench.project)
        try bench.write("vendor/ß", "one\n")
        try bench.write("vendor/x", "x\n")
        let before = bench.disk()
        let turn = try await bench.turn { rename(bench.path("vendor/ß"), bench.path("vendor/SS")); rename(bench.path("vendor"), bench.path("VENDOR")) }!
        let after = bench.disk()
        check(try await bench.undo(turn).failed.isEmpty && bench.disk() == before, "A name and its folder in other letters go back: " + before.against(bench.disk()))
        check(try await bench.redo(turn).failed.isEmpty && bench.disk() == after, "And are redone: " + after.against(bench.disk()))
    }

    // MARK: Links and folders that lead elsewhere

    static func undoLinks(_ root: URL) async throws {
        let bench = try UndoBench(root, "links")
        let outside = bench.base.appendingPathComponent("outside")
        try fm.createDirectory(at: outside, withIntermediateDirectories: true)
        try "theirs\n".write(to: outside.appendingPathComponent("file.txt"), atomically: false, encoding: .utf8)
        try bench.write("src/file.txt", "before\n")
        try bench.write("src/gone.txt", "before\n")
        let turn = try await bench.turn {
            try bench.write("src/file.txt", "theirs\n")
            unlink(bench.path("src/gone.txt"))
            try bench.write("src/new.txt", "new\n")
        }!
        // The folder is a link out of the project now, to one with a file that looks as the turn left it.
        rename(bench.path("src"), bench.path("src-old"))
        symlink(outside.path, bench.path("src"))
        let there = UndoDisk(outside.path), answer = try await bench.store.undo(turn.id).get()
        check(answer.done.isEmpty && answer.stayed == ["src/file.txt", "src/gone.txt"] && UndoDisk(outside.path) == there, "A folder that was turned into a link is not followed out of the project")
        check(try fm.destinationOfSymbolicLink(atPath: bench.path("src")) == outside.path && bench.read("src-old/new.txt") == "new\n", "The link stays, and so does what was moved")

        // A link the turn made to something outside: the link goes, what it points to stays.
        let link = try await bench.turn { symlink(outside.path, bench.path("way out")); symlink(outside.path + "/file.txt", bench.path("file out")) }!
        check(link.files.map(\.shown) == ["file out", "way out"], "A link counts as itself, not as what it points to")
        check(try await bench.store.undo(link.id).get().done.count == 2 && UndoDisk(outside.path) == there && !bench.there("way out") && !bench.there("file out"), "Taking a link away leaves what it points to")

        // A folder that is swapped for a link after the look and before the file is written.
        let late = UndoStep(), quick = try UndoBench(root, "swap", step: late)
        try quick.write("src/file.txt", "before\n")
        let made = try await quick.turn { try quick.write("src/file.txt", "after\n") }!
        late.at(1) { rename(quick.path("src"), quick.path("away")); symlink(outside.path, quick.path("src")) }
        _ = try await quick.store.undo(made.id).get()
        check(UndoDisk(outside.path) == there, "A folder that is swapped for a link in the middle of it does not lead out either")

        // One that is swapped before the undo comes to it, for a link to a folder with the very same file.
        let twin = quick.base.appendingPathComponent("twin")
        try fm.createDirectory(at: twin, withIntermediateDirectories: true)
        try Data("after\n".utf8).write(to: twin.appendingPathComponent("file.txt"))
        try quick.write("a.txt", "before\n")
        try quick.write("later/file.txt", "before\n")
        let two = try await quick.turn { try quick.write("a.txt", "after\n"); try quick.write("later/file.txt", "after\n") }!
        late.at(1) { rename(quick.path("later"), quick.path("moved")); symlink(twin.path, quick.path("later")) }
        let half = try await quick.store.undo(two.id).get()
        check(half.done == ["a.txt"] && half.failed.map(\.shown) == ["later/file.txt"] && (try? Data(contentsOf: twin.appendingPathComponent("file.txt"))) == Data("after\n".utf8) && quick.read("moved/file.txt") == "after\n",
              "Nor does one swapped before its turn comes, and the file is named: \(half.done) \(half.failed)")

        // The project reached by a link is the folder it leads to.
        let real = try UndoBench(root, "real"), alias = real.base.appendingPathComponent("alias").path
        symlink(real.project, alias)
        let keeper = UndoKeeper(real.base.appendingPathComponent("keep"), tools: real.tools)
        check(keeper.store(alias) === keeper.store(real.project) && keeper.store(real.project + "/") === keeper.store(real.project), "A folder has one store, by whichever way a chat came to it")
    }

    // MARK: Others at work in the folder

    static func undoCompany(_ root: URL) async throws {
        let bench = try UndoBench(root, "company")
        try bench.repository()
        try bench.write("mine.txt", "1\n")
        try bench.write("theirs.txt", "1\n")
        let company = UndoCompany(), folder = bench.store.folder
        let mine = bench.store.ask("one"), theirs = bench.store.ask("two")
        company.began(mine.id, folder: folder, chat: "one", name: "Add codes")
        company.began(theirs.id, folder: folder, chat: "two", name: "Fix the header")
        let first = await bench.store.wait(for: mine), second = await bench.store.wait(for: theirs)
        check(first && second, "Two chats in one folder each have their picture")
        try bench.write("mine.txt", "2\n")
        try bench.write("theirs.txt", "2\n")
        let turn = try await bench.end(mine, chat: "one", others: company.ended(mine.id))!
        check(turn.others == ["Fix the header"] && Set(turn.files.map(\.shown)) == ["mine.txt", "theirs.txt"], "The chat that worked there at the same time is named")
        let plan = try await bench.store.plan(turn.id, said: ["mine.txt"]).get()
        check(plan.asks && plan.ticked == [UndoPath("mine.txt")] && plan.files(.unsaid).map(\.shown) == ["theirs.txt"], "What the harness did not say it changed is not ticked then")
        let done = try await bench.store.undo(turn.id, said: ["mine.txt"]).get()
        check(done.done == ["mine.txt"] && bench.read("theirs.txt") == "2\n", "And stays, unless it is ticked")
        try bench.write("theirs.txt", "3\n")
        let other = try await bench.end(theirs, chat: "two", others: company.ended(theirs.id))!
        check(other.others == ["Add codes"], "The other chat's turn knows of the first, though that ended before it")

        // One in a folder inside the other's, and one somewhere else.
        let a = UUID(), b = UUID(), c = UUID()
        company.began(a, folder: "/p/app", chat: "1", name: "Whole")
        company.began(b, folder: "/p/app/web", chat: "2", name: "Part")
        company.began(c, folder: "/p/apple", chat: "3", name: "Else")
        company.changed("/p/app", chat: "4", name: "Undone there")
        check(company.ended(a) == ["Part", "Undone there"] && company.ended(b) == ["Undone there", "Whole"] && company.ended(c).isEmpty && company.ended(c).isEmpty,
              "Chats in one another's folders meet, neighbours do not, and an undo in another chat counts")
    }

    // MARK: Repositories

    static func undoRepositories(_ root: URL) async throws {
        let bench = try UndoBench(root, "commits")
        try bench.repository()
        try bench.write("a.txt", "1\n")
        try bench.git(["add", "a.txt"])
        try bench.git(["commit", "-qm", "one"])
        let one = try bench.git(["rev-parse", "HEAD"])
        let turn = try await bench.turn {
            try bench.write("a.txt", "2\n")
            try bench.write("b.txt", "new\n")
            try bench.git(["add", "-A"])
            try bench.git(["commit", "-qm", "two"])
        }!
        let two = try bench.git(["rev-parse", "HEAD"]), index = UndoDisk(bench.path(".git"))
        let plan = try await bench.store.plan(turn.id, said: ["a.txt", "b.txt"]).get()
        check(turn.committed && !turn.switched && plan.asks && plan.ticked.count == 2, "A turn that committed can be undone, and the sheet says that the commit stays")
        check(try await bench.undo(turn).done.count == 2 && bench.read("a.txt") == "1\n" && !bench.there("b.txt"), "Its files go back")
        check(try bench.git(["rev-parse", "HEAD"]) == two && one != two && UndoDisk(bench.path(".git")) == index, "The commit and the index stay as they are")
        _ = try await bench.redo(turn)
        // The person commits on: the files are as they were still.
        try bench.write("c.txt", "mine\n")
        try bench.git(["add", "-A"])
        try bench.git(["commit", "-qm", "three"])
        check(try await bench.store.plan(turn.id, said: []).get().ticked.count == 2, "Commits of the person's after it are not in its way")

        let switched = try await bench.turn {
            try bench.git(["checkout", "-qb", "other", one])
            try bench.write("d.txt", "new\n")
            try bench.git(["add", "-A"])
            try bench.git(["commit", "-qm", "elsewhere"])
        }!
        check(switched.switched && !switched.committed, "A turn that went to another branch is known as one")
        if case .failure(let reason) = await bench.store.undo(switched.id) { check(reason == .switched && bench.there("d.txt"), "It is not undone, as the files are the other branch's") } else { check(false, "A switched turn is refused") }
        let stay = try await bench.turn { try bench.write("d.txt", "2\n") }!
        try bench.git(["stash", "-q"])
        try bench.git(["checkout", "-q", "main"])
        if case .failure(let reason) = await bench.store.undo(stay.id) { check(reason == .elsewhere, "Nor is one whose branch the person has left") } else { check(false, "A turn on a branch that was left is refused") }
        let branch = try await bench.turn { try bench.git(["checkout", "-qb", "same"]); try bench.write("e.txt", "new\n") }!
        let branched = try await bench.undo(branch)
        check(!branch.switched && branched.done == ["e.txt"], "A new branch on the same commit has the same files")

        // A repository inside the project, and a project inside a repository.
        let nested = try UndoBench(root, "nested")
        try nested.repository()
        try nested.write("a.txt", "1\n")
        try nested.write("vendor/lib/file.txt", "1\n")
        try nested.git(["init", "-q", "vendor/lib"])
        let both = try await nested.turn { try nested.write("a.txt", "2\n"); try nested.write("vendor/lib/file.txt", "2\n") }!
        check(both.files.map(\.shown) == ["a.txt"] && both.count == 1 && both.inner?.map(\.shown) == ["vendor/lib"] && both.aside == [UndoAside(shown: "vendor/lib", why: .repository)], "Changes in a repository of its own are apart from the project's, and are named: \(both.files.map(\.shown)) \(both.aside)")
        let asked = try await nested.store.plan(both.id, said: ["a.txt"]).get()
        check(asked.asks && asked.repositories == ["vendor/lib"], "The sheet asks, to say so")
        check(try await nested.undo(both).done == ["a.txt"] && nested.read("vendor/lib/file.txt") == "2\n", "Undo leaves them")
        try nested.write(".gitignore", "third/\n")
        try nested.write("third/lib/file.txt", "1\n")
        try nested.write("third/other.txt", "1\n")
        try nested.git(["init", "-q", "third/lib"])
        let ignored = try await nested.turn { try nested.write("a.txt", "3\n"); try nested.write("third/lib/file.txt", "2\n"); try nested.write("third/other.txt", "2\n") }!
        check(ignored.files.map(\.shown) == ["a.txt"] && ignored.aside == [UndoAside(shown: "third/lib", why: .repository)], "One in a folder that git ignores is named too, and the rest of that folder is not: \(ignored.aside)")
        let inside = try UndoBench(root, "inside", project: "repo/packages/app")
        try inside.repository(at: "repo")
        try inside.write("a.txt", "1\n")
        try inside.write("../other/b.txt", "1\n")
        let part = try await inside.turn { try inside.write("a.txt", "2\n"); try inside.write("../other/b.txt", "2\n") }!
        check(part.files.map(\.shown) == ["a.txt"] && inside.read("../other/b.txt") == "2\n", "Of a project inside a repository, the files are the project's alone, by their paths in it")
        let own = try await inside.store.plan(part.id, said: ["a.txt"]).get(), kept = try await inside.undo(part)
        check(own.files(.said).count == 1 && kept.done == ["a.txt"] && inside.read("a.txt") == "1\n" && inside.read("../other/b.txt") == "2\n",
              "Undo stays in it")

        // One with more in it than is gone through: what was looked at is as it was, so it isn't said to have changed.
        var limits = UndoLimits()
        limits.repository = 40
        let large = try UndoBench(root, "large repository", limits: limits)
        try large.write("a.txt", "1\n")
        for number in 10 ..< 90 { try large.write("big/z/f\(number).txt", "\(number)\n") }
        for name in ["big/a.txt", "big/y/behind.txt"] { try large.write(name, "1\n") }
        try large.git(["init", "-q", "big"])
        // It has pictures of its own, unless it is one too many.
        limits.repositories = 0
        let known = try await large.turn { try large.write("a.txt", "0\n") }!
        check(known.aside.isEmpty && known.unread == nil, "Pictures of its own say that nothing changed in it: \(known.unread ?? [])")
        let other = try UndoBench(root, "large repository without", folder: large.project, limits: limits), beside = try await other.turn { try large.write("a.txt", "2\n") }!
        check(beside.files.map(\.shown) == ["a.txt"] && beside.aside.isEmpty && beside.unread == ["big"], "A repository too large to go through isn't said to have changed when nothing did, but to be one of those: \(beside.aside) \(beside.unread ?? [])")
        check(try await other.turn {} == nil, "Nor is a turn that changed nothing said to have changed it")
        let seen = try await other.turn { try large.write("big/a.txt", "2\n") }!
        check(seen.aside == [UndoAside(shown: "big", why: .repository)] && seen.unread == nil && seen.inner == nil, "What changed in the part that was looked at is seen: \(seen.aside)")

        // A linked worktree, whose repository is elsewhere, and a repository in it.
        let tree = bench.base.appendingPathComponent("linked").path
        try bench.git(["worktree", "add", "-q", tree, one])
        let linked = try UndoBench(root, "worktree", folder: tree)
        try linked.write("own/x.txt", "1\n")
        try linked.git(["init", "-q", "own"])
        let common = UndoDisk(bench.path(".git"))
        let work = try await linked.turn { try linked.write("a.txt", "in the worktree\n"); try linked.write("own/x.txt", "2\n") }!
        check(work.files.map(\.shown) == ["a.txt"] && work.aside.map(\.shown) == ["own"] && work.headBefore?.commit == one && work.headBefore?.branch == nil, "A linked worktree is a folder as any other, with a head of its own")
        check(try await linked.undo(work).done == ["a.txt"] && linked.read("a.txt") == "1\n" && linked.read(".git") != nil && UndoDisk(bench.path(".git")) == common, "It is undone, and the repository it belongs to is as it was")
    }

    // MARK: What is never copied

    static func undoSecrets(_ root: URL) async throws {
        var limits = UndoLimits()
        limits.file = 100_000
        let bench = try UndoBench(root, "secrets", limits: limits)
        try bench.repository()
        let word = "hunter2-hunter2-hunter2"
        try bench.write(".gitignore", "ignored.txt\n!.env\n!*.pem\n")
        for name in [".env", ".env.local", "server.pem", "keys/id_rsa", "sub/.npmrc", "aws-credentials.json", "ignored.txt"] { try bench.write(name, word + "\n") }
        try bench.write(".env.example", "KEY=\n")
        try bench.write("large.bin", String(repeating: word, count: 10_000))
        try bench.write("a.txt", "1\n")
        let turn = try await bench.turn {
            try bench.write("a.txt", "2\n")
            try bench.write(".env", word + word)
            try bench.write("new.pem", word)
            try bench.write("large.bin", String(repeating: word, count: 10_001))
            unlink(bench.path("keys/id_rsa"))
            try bench.write(".env.example", "KEY=\nMORE=\n")
        }!
        check(turn.files.map(\.shown) == [".env.example", "a.txt"], "What a turn changed of the files that are copied")
        check(turn.aside.map(\.shown) == [".env", "keys/id_rsa", "large.bin", "new.pem"] && turn.aside.map(\.why) == [.secret, .secret, .large, .secret], "What it changed that is never copied is named, whatever .gitignore asks for")
        let held = try bench.held()
        check(held.contains("MORE=") && !held.contains(word), "No secret is in the store, nor a large file, nor one that git ignores")
        let plan = try await bench.store.plan(turn.id, said: ["a.txt", "ignored.txt", ".env"]).get()
        check(plan.aside.count == 4, "The sheet has them too")
        check(try await bench.undo(turn).done.count == 2 && bench.read(".env") == word + word && bench.read("new.pem") == word && !bench.there("keys/id_rsa"), "Undo leaves them as they are")
        check(try !bench.held().contains(word), "Nor do they come into the store as something is undone")

        // A turn that changes what git ignores: a file that was there all along is not new.
        try bench.write("was ignored.txt", "mine from before\n")
        try bench.write(".gitignore", "was ignored.txt\n")
        let rules = try await bench.turn { try bench.write(".gitignore", ""); try bench.write("really new.txt", "new\n") }!
        check(!rules.files.contains { $0.shown == "was ignored.txt" }, "A file that git ignored before the turn does not count as made by it")
        _ = try await bench.undo(rules)
        check(bench.read("was ignored.txt") == "mine from before\n" && !bench.there("really new.txt") && bench.read(".gitignore") == "was ignored.txt\n", "Undo does not take it away")
        let hides = try await bench.turn { try bench.write(".gitignore", "a.txt\nwas ignored.txt\n"); try bench.write("a.txt", "9\n") }!
        check(try await bench.undo(hides).failed.isEmpty && bench.there("a.txt"), "A file the turn told git to ignore is not taken for deleted")

        // The store itself.
        let open = (fm.enumerator(at: bench.place, includingPropertiesForKeys: nil)?.allObjects ?? []).compactMap { $0 as? URL }.map(\.path).filter { bench.mode($0) & 0o077 != 0 }
        check(open.isEmpty && bench.mode(bench.place.path) == 0o700, "Every file and folder of the store can be read by the person alone: \(open.prefix(3))")
        let keeper = UndoKeeper(bench.base.appendingPathComponent("keep"), tools: bench.tools)
        keeper.make()
        check(try keeper.base.resourceValues(forKeys: [.isExcludedFromBackupKey]).isExcludedFromBackup == true && bench.mode(keeper.base.path) == 0o700, "And the folder of them all is in no backup")
    }

    // MARK: Which folders

    static func undoFolders(_ root: URL) async throws {
        let bench = try UndoBench(root, "plain")
        try bench.write("a.txt", "1\n")
        try bench.write("node_modules/x/index.js", "1\n")
        let turn = try await bench.turn { try bench.write("a.txt", "2\n"); try bench.write("b.txt", "2\n"); try bench.write("node_modules/x/index.js", "2\n") }!
        check(turn.files.map(\.shown) == ["a.txt", "b.txt"] && turn.headBefore == nil, "A folder without git works as any other, without the folders that tools fill")
        check(try await bench.undo(turn).done.count == 2 && bench.read("a.txt") == "1\n" && !bench.there("b.txt") && !bench.there(".git") && bench.read("node_modules/x/index.js") == "2\n", "It is undone, and gets no repository")

        // Chats without a project have theirs beside the store.
        let support = root.appendingPathComponent("home/Library/Application Support/Shellstar"), chat = support.appendingPathComponent("Chats/2026-12-21")
        try fm.createDirectory(at: chat, withIntermediateDirectories: true)
        var tools = UndoFuzz.tools(root.appendingPathComponent("home-tools"))
        tools.home = root.appendingPathComponent("home").path
        let keeper = UndoKeeper(support.appendingPathComponent("Undo"), tools: tools)
        keeper.make()
        func began(_ folder: String) async -> UndoTicket.State {
            let store = keeper.store(folder), ticket = store.ask("x")
            await store.wait(for: ticket)
            return ticket.state
        }
        try "1".write(to: chat.appendingPathComponent("notes.md"), atomically: false, encoding: .utf8)
        let store = keeper.store(chat.path), ticket = store.ask("x")
        check(await store.wait(for: ticket), "A chat's folder in Application Support has Undo")
        try "2".write(to: chat.appendingPathComponent("notes.md"), atomically: false, encoding: .utf8)
        let made = try await store.end(ticket, UndoTurn(harness: "h", session: "s", turn: "1", began: Date(), ended: Date()), chat: "x", hurries: store.hurries).get()!
        check(try await store.undo(made.id).get().done == ["notes.md"] && String(contentsOf: chat.appendingPathComponent("notes.md"), encoding: .utf8) == "1", "And is undone")
        for folder in [tools.home, root.path, "/", support.path, keeper.base.path, keeper.base.path + "/x"] {
            guard case .refused(.home) = await began(folder) else { check(false, "No copies of \(folder)"); return }
        }
        check(try fm.contentsOfDirectory(atPath: keeper.base.path).filter { !$0.hasPrefix(".") } == [store.place.lastPathComponent], "The home folder, a folder around it, the whole disk and the store itself get no copies, and nothing is made for them")
        let apart = UndoKeeper(root.appendingPathComponent("copies elsewhere"), tools: tools).store(tools.home), asked = apart.ask("x")
        await apart.wait(for: asked)
        check(asked.state == .refused(.home), "Nor does the home folder when the copies are kept outside it")
        guard case .refused = await began(root.path + "/not there") else { return check(false, "A folder that is not there") }
        check(true, "A folder that is not there holds nothing up")
    }

    // MARK: Limits

    static func undoLimits(_ root: URL) async throws {
        var limits = UndoLimits()
        check(limits.files == 50_000 && limits.bytes == 2_000_000_000 && limits.file == 20_000_000 && limits.message == .seconds(1) && limits.later == .seconds(120) && limits.quit == .seconds(6) && limits.age == 7 * 86_400
              && limits.turns == 100 && limits.store == 5_000_000_000 && limits.free == 5_000_000_000, "The limits are the ones that the app says it has")
        limits.files = 20
        let many = try UndoBench(root, "many", limits: limits)
        for number in 0 ..< 25 { try many.write("f\(number)", "x") }
        let ticket = many.store.ask("chat")
        await many.store.wait(for: ticket)
        guard case .refused(.files(20)) = ticket.state else { return check(false, "Too many files: \(ticket.state)") }
        check(UndoReason.files(50_000).words == "It has more than 50,000 files that git does not ignore." && UndoReason.files(1).lasts && !UndoReason.late.lasts, "A folder with too many files has no Undo, and says why")
        check(await many.store.warm() == .files(20), "Also as the chat opens")
        for number in 0 ..< 10 { unlink(many.path("f\(number)")) }
        check(await many.store.warm() == nil, "Until it has fewer")

        limits = UndoLimits()
        limits.bytes = 1_000
        let big = try UndoBench(root, "big", limits: limits)
        try big.write("a", String(repeating: "x", count: 2_000))
        check(await big.store.warm() == .bytes(1_000), "Nor has one with too much in it")

        let full = try UndoBench(root, "full")
        try full.write("a", "1")
        var tools = full.tools
        tools.free = { _ in 1_000_000 }
        let tight = TurnUndo(folder: full.store.folder, place: full.place, tools: tools), space = tight.ask("chat")
        await tight.wait(for: space)
        guard case .refused(.space) = space.state else { return check(false, "A full disk: \(space.state)") }
        check(try full.held().isEmpty, "With little space left on the Mac nothing is copied")
        tools = full.tools
        tools.git = { nil }
        let bare = TurnUndo(folder: full.store.folder, place: full.base.appendingPathComponent("store/none"), tools: tools)
        check(await bare.warm() == .git, "Without git there are no copies")
    }

    // MARK: Nothing holds a message up

    static func undoWaits(_ root: URL) async throws {
        // A git that does nothing until it is let go: how long the message waits does not depend on it.
        let bench = try UndoBench(root, "slow")
        try bench.write("a.txt", "1\n")
        check(await bench.store.warm() == nil, "The first picture is taken as the chat opens")
        let gate = bench.base.appendingPathComponent("go").path, fake = bench.base.appendingPathComponent("git").path, real = Git.tool()!
        try "#!/bin/sh\nwhile [ ! -e '\(gate)' ]; do /bin/sleep 0.05; done\nexec '\(real)' \"$@\"\n".write(toFile: fake, atomically: false, encoding: .utf8)
        chmod(fake, 0o755)
        var tools = bench.tools
        tools.git = { fake }
        var limits = UndoLimits()
        limits.message = .milliseconds(200)
        limits.later = .seconds(600)
        limits.first = .seconds(600)
        let slow = TurnUndo(folder: bench.store.folder, place: bench.place, limits: limits, tools: tools)
        let ticket = slow.ask("chat"), took = await slow.wait(for: ticket)
        check(!took && !fm.fileExists(atPath: gate), "A message goes while git is still at work")
        try bench.write("a.txt", "2\n")
        let hurries = slow.hurries
        fm.createFile(atPath: gate, contents: nil)
        let late = await slow.end(ticket, UndoTurn(harness: "h", session: "s", turn: "1", began: Date(), ended: Date()), chat: "chat", hurries: hurries)
        check(late == .failure(.late), "Its turn has no Undo: nobody knows what was there before it")
        try bench.write("a.txt", "3\n")
        let next = slow.ask("chat")
        // Without a limit on the wait: this only has to come right again.
        while case .waiting = next.state { try await Task.sleep(for: .milliseconds(10)) }
        try bench.write("a.txt", "4\n")
        let turn = try await slow.end(next, UndoTurn(harness: "h", session: "s", turn: "2", began: Date(), ended: Date()), chat: "chat", hurries: slow.hurries).get()
        let back = try await slow.undo(turn!.id).get()
        check(turn?.files.map(\.shown) == ["a.txt"] && back.done == ["a.txt"] && bench.read("a.txt") == "3\n", "The next one has")

        // A message that went before its picture was there may have changed files under the picture of the turn before.
        let one = slow.ask("a"), before = await slow.wait(for: one)
        check(before || !before, "Another turn begins")
        let count = slow.hurries
        unlink(gate)
        let two = slow.ask("b")
        check(await !slow.wait(for: two) && slow.hurries == count + 1, "A message that did not wait for its picture is counted")
        try bench.write("a.txt", "5\n")
        fm.createFile(atPath: gate, contents: nil)
        check(await slow.end(one, UndoTurn(harness: "h", session: "s", turn: "3", began: Date(), ended: Date()), chat: "a", hurries: count) == .failure(.late), "And the picture it may have run into is not used")

        // One that hangs is ended, with what it started, also where neither goes when asked.
        let hang = bench.base.appendingPathComponent("hang").path, pids = bench.base.appendingPathComponent("pids").path
        try "#!/bin/sh\ntrap '' TERM\necho $$ >> '\(pids)'\n/bin/sleep 600 &\necho $! >> '\(pids)'\nwait\n".write(toFile: hang, atomically: false, encoding: .utf8)
        chmod(hang, 0o755)
        tools.git = { hang }
        limits.first = .milliseconds(300)
        limits.later = .milliseconds(300)
        let stuck = TurnUndo(folder: bench.store.folder, place: bench.base.appendingPathComponent("store/stuck"), limits: limits, tools: tools)
        check(await stuck.warm() == .slow, "A git that does not come to its end is given up")
        let left = (try? String(contentsOfFile: pids, encoding: .utf8))?.split(separator: "\n").compactMap { pid_t($0) } ?? []
        var alive = left
        for _ in 0 ..< 1_000 where !alive.isEmpty { alive = alive.filter { kill($0, 0) == 0 }; if !alive.isEmpty { try await Task.sleep(for: .milliseconds(20)) } }
        check(!left.isEmpty && alive.isEmpty, "And ended, with what it started")
    }

    // MARK: Keeping and letting go

    static func undoUpkeep(_ root: URL) async throws {
        let clock = UndoClock()
        var limits = UndoLimits()
        limits.turns = 3
        let bench = try UndoBench(root, "upkeep", limits: limits, clock: clock)
        try bench.write("a.txt", "first contents\n")
        var turns: [UndoTurn] = []
        for number in 0 ..< 5 {
            turns.append(try await bench.turn { try bench.write("a.txt", "contents \(number)\n") }!)
            clock.pass(86_400)
        }
        check(try bench.held().contains("first contents"), "The copies are in the store")
        // The project's folder is moved away, and comes back: whatever is asked meanwhile, the copies stay.
        let aside = URL(fileURLWithPath: bench.project + "-moved")
        try fm.moveItem(at: URL(fileURLWithPath: bench.project), to: aside)
        if case .failure(let reason) = await bench.store.undo(turns[4].id) { check(reason == .away, "With the project's folder away an undo says so (\(reason))") } else { check(false, "An undo in a folder that is away") }
        check(await bench.store.warm() == .away, "A look at it says so too")
        if case .failure(let reason) = await bench.store.end(bench.store.ask("away"), turns[4], chat: "away", hurries: bench.store.hurries) { check(reason == .away, "And a turn that ends there") } else { check(false, "A turn in a folder that is away") }
        check(try await bench.store.files(of: turns[4].id).get().map(\.shown) == ["a.txt"], "What a turn changed can still be read")
        await bench.store.tidy()
        // The app is opened anew while it is away: nothing is known of its disk any more.
        let later = TurnUndo(folder: bench.store.folder, place: bench.place, limits: limits, tools: bench.tools)
        check(await later.turns(harness: "h", session: "s").contains { $0.id == turns[4].id }, "A new start still has its turns")
        if case .failure(let reason) = await later.undo(turns[4].id) { check(reason == .away, "And says the same of an undo (\(reason))") } else { check(false, "An undo after a new start in a folder that is away") }
        check(!fm.fileExists(atPath: bench.project), "Nothing is made in its place")
        try fm.moveItem(at: aside, to: URL(fileURLWithPath: bench.project))
        check(try await bench.store.undo(turns[4].id).get().done == ["a.txt"] && bench.read("a.txt") == "contents 3\n", "Once it is back, the turn can be undone")
        check(try await bench.store.redo(turns[4].id).get().done == ["a.txt"] && bench.read("a.txt") == "contents 4\n", "And redone")
        await bench.store.tidy()
        check(await bench.store.turns(harness: "h", session: "s").map(\.id) == turns.suffix(3).map(\.id), "A folder keeps its newest turns, as many as it may")
        check(try !bench.held().contains("first contents") && bench.held().contains("contents 1"), "What no turn needs any more is gone from the disk")
        check(try await bench.store.undo(turns[4].id).get().done == ["a.txt"] && bench.read("a.txt") == "contents 3\n", "The ones that are kept can be undone")
        if case .failure(let reason) = await bench.store.undo(turns[0].id) { check(reason == .gone, "One that was let go can't") } else { check(false, "A turn that was let go") }
        clock.pass(5.5 * 86_400)
        await bench.store.tidy()
        check(await bench.store.turns(harness: "h", session: "s").map(\.id) == [turns[4].id], "Copies older than seven days go")
        clock.pass(30 * 86_400)
        await bench.store.tidy()
        check(await bench.store.turns(harness: "h", session: "s").isEmpty && !fm.fileExists(atPath: bench.place.path + "/store.git"), "And with the last of them the folder's store")
        check(bench.read("a.txt") == "contents 3\n", "The project's files stay as they are")

        // All of them together.
        limits = UndoLimits()
        limits.store = 300_000
        let keeper = UndoKeeper(root.appendingPathComponent("upkeep/keep"), limits: limits, tools: bench.tools)
        keeper.make()
        var stores: [TurnUndo] = []
        for name in ["one", "two"] {
            let folder = root.appendingPathComponent("upkeep/" + name)
            try fm.createDirectory(at: folder, withIntermediateDirectories: true)
            let store = keeper.store(folder.path)
            stores.append(store)
            for number in 0 ..< 4 {
                clock.pass(60)
                let ticket = store.ask("x")
                await store.wait(for: ticket)
                // Random bytes, which take as much room in the store.
                try Data((0 ..< 40_000).map { _ in UInt8.random(in: 0 ... 255) }).write(to: folder.appendingPathComponent("f\(number)"))
                _ = await store.end(ticket, UndoTurn(harness: "h", session: "s", turn: "\(number)", began: Date(), ended: Date()), chat: "x", hurries: store.hurries)
            }
        }
        let much = await keeper.size()
        await keeper.tidy()
        let less = await keeper.size(), first = await stores[0].count, second = await stores[1].count
        check(much > limits.store && less <= limits.store && first < 4 && second >= first && second > 0, "Too much of it all together, and the oldest go first: \(much) to \(less), \(first) and \(second) turns")
        await keeper.deleteAll()
        let empty = await keeper.size(), none = await stores[1].turns(harness: "h", session: "s")
        check(empty == 0 && none.isEmpty && fm.fileExists(atPath: root.appendingPathComponent("upkeep/two/f3").path), "Delete Copies takes every copy, and no file of a project")
        let ticket = stores[1].ask("x")
        check(await stores[1].wait(for: ticket), "The next message has a picture again")

        // Damage of every kind: made anew, and nothing in the way of a message.
        for (name, harm) in [("turns", { (place: URL) in try "{".write(to: place.appendingPathComponent("turns.json"), atomically: false, encoding: .utf8) }),
                             ("objects", { place in try fm.removeItem(at: place.appendingPathComponent("store.git/objects")); try fm.createDirectory(at: place.appendingPathComponent("store.git/objects"), withIntermediateDirectories: true) }),
                             ("index", { place in try "junk".write(to: place.appendingPathComponent("store.git/index"), atomically: false, encoding: .utf8) }),
                             ("head", { place in try fm.removeItem(at: place.appendingPathComponent("store.git/HEAD")) }),
                             ("lock", { place in fm.createFile(atPath: place.path + "/store.git/index.lock", contents: nil) }),
                             ("all", { place in try fm.removeItem(at: place.appendingPathComponent("store.git")) })] as [(String, (URL) throws -> Void)] {
            let bench = try UndoBench(root, "damage-" + name)
            try bench.write("a.txt", "1\n")
            _ = try await bench.turn { try bench.write("a.txt", "2\n") }
            try harm(bench.place)
            for store in [bench.store, TurnUndo(folder: bench.store.folder, place: bench.place, limits: bench.store.limits, tools: bench.tools)] {
                _ = await store.warm()
                let ticket = store.ask("x"), took = await store.wait(for: ticket)
                try bench.write("a.txt", "again\n" + UUID().uuidString)
                let turn = await store.end(ticket, UndoTurn(harness: "h", session: "s", turn: "9", began: Date(), ended: Date()), chat: "x", hurries: store.hurries)
                guard took, case .success(let made?) = turn, case .success = await store.undo(made.id) else { check(false, "A store damaged in its \(name) is made anew: \(ticket.state) \(turn)"); return }
            }
        }
        check(true, "A store that is damaged is made anew, and the next turn can be undone")

        // Another copy of the app has the store.
        let two = try UndoBench(root, "lock")
        try two.write("a.txt", "1\n")
        check(await two.store.warm() == nil, "A store")
        let file = open(two.place.path + "/lock", O_RDWR | O_CLOEXEC)
        check(flock(file, LOCK_EX | LOCK_NB) == 0, "Nobody holds it between two uses")
        check(await two.store.warm() == .late, "While somebody else does, there is no picture")
        close(file)
        check(await two.store.warm() == nil, "And after it there is")
    }

    // MARK: Quit half way through

    static func undoQuits(_ root: URL) async throws {
        let counter = UndoStep()
        let bench = try UndoBench(root, "quit", step: counter)
        for number in 0 ..< 4 { try bench.write("keep\(number).txt", "before \(number)\n") }
        try bench.write("go/x.txt", "before\n")
        let before = bench.disk()
        let turn = try await bench.turn {
            for number in 0 ..< 4 { try bench.write("keep\(number).txt", "after \(number)\n") }
            try fm.removeItem(atPath: bench.path("go"))
            try bench.write("new/a.txt", "after\n")
            try bench.write("new/b/c.txt", "after\n")
        }!
        let after = bench.disk()
        var step = 1, halves = 0
        while true {
            // The disk as it is at each step, taken aside, is what an app that was quit there leaves.
            let copy = root.appendingPathComponent("quit-\(step)")
            counter.at(step) { copyfile(bench.base.path, copy.path, nil, copyfile_flags_t(COPYFILE_ALL | COPYFILE_RECURSIVE | COPYFILE_CLONE)) }
            _ = try await bench.undo(turn)
            counter.at(0) {}
            guard bench.disk() == before else { return check(false, "Undone") }
            _ = try await bench.redo(turn)
            guard bench.disk() == after else { return check(false, "Redone") }
            guard fm.fileExists(atPath: copy.path) else { break }
            // The one that was quit takes the bench's place: a project that is somewhere else has other copies.
            let aside = root.appendingPathComponent("quit-aside")
            rename(bench.base.path, aside.path)
            rename(copy.path, bench.base.path)
            let left = UndoDisk(bench.project), store = TurnUndo(folder: bench.store.folder, place: bench.place, limits: bench.store.limits, tools: UndoFuzz.tools(bench.base))
            let whole = left.things.allSatisfy { path, thing in thing.kind == "d" || before[path] == thing || after[path] == thing || String(decoding: path, as: UTF8.self).contains(".shellstar-undo-") }
            guard whole else { return check(false, "Each file is whole at step \(step): " + before.against(left)) }
            let kept = await store.turns(harness: "h", session: "s").first { $0.id == turn.id }
            guard let kept else { return check(false, "The turn is there after a quit at step \(step)") }
            if kept.undone != nil {
                halves += 1
                guard case .success(let redone) = await store.redo(turn.id), redone.failed.isEmpty, bench.disk() == after else {
                    return check(false, "Quit at step \(step), it can be redone: " + after.against(bench.disk()))
                }
            }
            guard case .success(let again) = await store.undo(turn.id), again.failed.isEmpty, bench.disk() == before else {
                return check(false, "Quit at step \(step), it can be undone: " + before.against(bench.disk()))
            }
            rename(bench.base.path, copy.path)
            rename(aside.path, bench.base.path)
            try fm.removeItem(at: copy)
            step += 1
        }
        // The project was moved while an undo was cut short: its copies are another folder's now, and nothing falls over.
        let moved = root.appendingPathComponent("quit-moved")
        counter.at(3) { copyfile(bench.base.path, moved.path, nil, copyfile_flags_t(COPYFILE_ALL | COPYFILE_RECURSIVE | COPYFILE_CLONE)) }
        _ = try await bench.undo(turn)
        counter.at(0) {}
        let store = TurnUndo(folder: TurnUndo.real(moved.path + "/project"), place: moved.appendingPathComponent("store/one"), limits: bench.store.limits, tools: UndoFuzz.tools(moved))
        let there = UndoDisk(moved.path + "/project"), turns = await store.turns(harness: "h", session: "s"), gone = await store.redo(turn.id)
        check(turns.isEmpty && gone == .failure(.gone) && UndoDisk(moved.path + "/project") == there, "A project that was moved meanwhile has no Undo for its old turns, and is left as it is")
        check(step > 6 && halves > 4, "Quit at any of its \(step - 1) steps, every file is whole, and Redo and Undo are there at the next start")
    }

    // MARK: What others ask

    static func undoOthers(_ root: URL) async throws {
        let bench = try UndoBench(root, "others")
        try bench.repository()
        try bench.write("a.txt", "1\n")
        try bench.write("b.txt", "1\n")
        try bench.write(".gitignore", "ignored\n")
        try bench.write("sub/run.sh", "1\n", 0o755)
        symlink("a.txt", bench.path("link"))
        try bench.write("ignored", "1\n")
        let before = bench.disk()
        let turn = try await bench.turn { try bench.write("a.txt", "2\n"); try bench.write("new/c.txt", "2\n"); unlink(bench.path("sub/run.sh")) }!
        let after = bench.disk()

        // 6. The two pictures, taken out.
        let out = bench.base.appendingPathComponent("out")
        for (side, then) in [(UndoSide.before, before), (.after, after)] {
            let target = out.appendingPathComponent(side == .before ? "before" : "after")
            _ = try await bench.store.takeOut(turn.id, side, to: target).get()
            var expected = then
            expected.things = expected.things.filter { String(decoding: $0.key, as: UTF8.self) != "ignored" }
            check(UndoDisk(target.path) == expected, "The project as it was \(side == .before ? "before" : "after") the turn, taken out: " + expected.against(UndoDisk(target.path)))
        }
        check(await bench.store.takeOut(turn.id, .before, to: bench.base) == .failure(.failed), "Never into a folder that has something in it")

        // 5. Still as the turn left it.
        try bench.write("b.txt", "mine\n")
        let still = try await bench.store.compare(["a.txt", bench.path("b.txt"), "new/c.txt", "sub/run.sh", "ignored", "/etc/hosts"], harness: "h", session: "s").get()
        check(still == ["a.txt": .same, bench.path("b.txt"): .changed, "new/c.txt": .same, "sub/run.sh": .same, "ignored": .unknown, "/etc/hosts": .unknown], "Which files are still as the last turn left them: \(still)")
        try bench.git(["add", "a.txt"])
        try bench.git(["commit", "-qm", "one"])
        check(try await bench.store.compare(["a.txt"], harness: "h", session: "s").get()["a.txt"] == .same, "A commit changes nothing of that")
        _ = try await bench.undo(turn)
        check(try await bench.store.compare(["a.txt", "new/c.txt"], harness: "h", session: "s").get() == ["a.txt": .same, "new/c.txt": .same], "What was undone since counts as the undo left it")
        check(await bench.store.compare(["a.txt"], harness: "h", session: "another") == .failure(.gone), "Without a turn that is kept there is no knowing")
        _ = try await bench.redo(turn)

        // 3. What a check wrote.
        let ticket = bench.store.ask("chat")
        await bench.store.wait(for: ticket)
        try bench.write("a.txt", "3\n")
        let short = try await bench.end(ticket, chat: "chat")!
        try bench.write("report.txt", "by the check\n")
        let long = try await bench.store.extend(short.id, hurries: bench.store.hurries).get()!
        check(short.count == 1 && long.id == short.id && long.files.map(\.shown) == ["a.txt", "report.txt"], "What ran after the turn belongs to it once that is said")
        check(try await bench.store.files(of: long.id).get().count == 2, "All of its files")
        let next = bench.store.ask("chat")
        await bench.store.wait(for: next)
        try bench.write("later.txt", "by the next turn\n")
        check(await bench.store.extend(short.id, hurries: bench.store.hurries) == .failure(.late), "But not once the chat's next message has begun")
        await bench.store.drop(next)
        let zero = bench.store.ask("chat")
        await bench.store.wait(for: zero)
        try bench.write("a.txt", "4\n")
        let gone = try await bench.end(zero, chat: "chat")!
        try bench.write("a.txt", "3\n")
        check(try await bench.store.extend(gone.id, hurries: bench.store.hurries).get() == nil, "A check that put everything back leaves nothing to undo")

        // One file's change, also with a name that git would read as more than one.
        let odd = try await bench.turn { try bench.write(":(glob)*", "x\n"); try bench.write("a.txt", "3\nfour\n") }!
        let text = try await bench.store.difference(odd.id, UndoPath("a.txt")).get(), strange = try await bench.store.difference(odd.id, UndoPath(":(glob)*")).get()
        check(text.contains("+four") && !text.contains("+x") && strange.contains("+x") && !strange.contains("+four"), "What the turn changed in one file")

        // A turn that no message began goes on from the last picture there was as it began.
        let own = bench.store.mark("chat")
        try bench.write("early.txt", "by itself\n")
        let theirs = bench.store.ask("another")
        await bench.store.wait(for: theirs)
        try bench.write("a.txt", "by itself\n")
        let alone = await bench.store.end(own, UndoTurn(harness: "h", session: "s", turn: "x", began: Date(), ended: Date()), chat: "chat", hurries: bench.store.hurries)
        check(try alone.get()?.files.map(\.shown) == ["a.txt", "early.txt"], "A turn that no message began has an undo too, also of what it did before another chat took a picture")

        // Kept over a start of the app, and by conversation.
        let again = TurnUndo(folder: bench.store.folder, place: bench.place, tools: bench.tools)
        let all = await again.turns(harness: "h", session: "s"), there = await bench.store.turns(harness: "h", session: "s")
        let others = await again.turns(harness: "h", session: "t") + again.turns(harness: "other", session: "s")
        check(all.map(\.id) == there.map(\.id) && !all.isEmpty && others.isEmpty,
              "The turns are there at the next start, each for its own conversation")
        check(try await again.undo(try alone.get()!.id).get().done == ["a.txt", "early.txt"] && bench.read("a.txt") == "3\nfour\n", "And can be undone")
    }
}

// MARK: - The folders these checks work in

/// Something that happens as a step of an undo is about to.
final class UndoStep: @unchecked Sendable {
    private let lock = NSLock()
    private var count = 0, wanted = 0, action: @Sendable () -> Void = {}
    func at(_ number: Int, _ action: @escaping @Sendable () -> Void) { lock.withLock { count = 0; wanted = number; self.action = action } }
    /// That step has been.
    var came: Bool { lock.withLock { count >= wanted } }
    func step() {
        let now = lock.withLock { () -> (@Sendable () -> Void)? in count += 1; return count == wanted ? action : nil }
        now?()
    }
}
/// A clock that only goes when it is told to.
final class UndoClock: @unchecked Sendable {
    private let lock = NSLock()
    private var time = Date(timeIntervalSince1970: 1_780_000_000)
    var now: Date { lock.withLock { time } }
    func pass(_ seconds: TimeInterval) { lock.withLock { time += seconds } }
}

/// A project in a throwaway folder, with a store and a Trash of its own.
struct UndoBench: Sendable {
    let base: URL
    let project: String
    let place: URL
    let tools: UndoTools
    let store: TurnUndo

    /// `folder` is a project that is there already, `project` its name below the bench's folder.
    init(_ root: URL, _ name: String, project: String = "project", folder: String? = nil, limits: UndoLimits? = nil, step: UndoStep? = nil, clock: UndoClock? = nil) throws {
        let base = root.appendingPathComponent(name)
        self.base = base
        self.project = folder ?? base.appendingPathComponent(project).path
        try fm.createDirectory(atPath: self.project, withIntermediateDirectories: true)
        place = base.appendingPathComponent("store/one")
        var tools = step.map { step in UndoFuzz.tools(base) { step.step() } } ?? UndoFuzz.tools(base)
        if let clock { tools.now = { clock.now } }
        // Long enough on a busy Mac: what these check is not how fast it is.
        var limits = limits ?? UndoLimits()
        limits.message = .seconds(120)
        limits.later = .seconds(120)
        limits.undo = .seconds(120)
        self.tools = tools
        store = TurnUndo(folder: TurnUndo.real(self.project), place: place, limits: limits, tools: tools)
    }

    func path(_ name: String) -> String { project + "/" + name }
    func write(_ name: String, _ text: String, _ mode: mode_t? = nil) throws {
        let url = URL(fileURLWithPath: path(name))
        try fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(text.utf8).write(to: url)
        if let mode { chmod(url.path, mode) }
    }
    func append(_ name: String, _ text: String) throws {
        let url = URL(fileURLWithPath: project + name)
        try fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try ((try? String(contentsOf: url, encoding: .utf8)) ?? "").appending(text).write(to: url, atomically: false, encoding: .utf8)
    }
    func read(_ name: String) -> String? { (try? Data(contentsOf: URL(fileURLWithPath: path(name)))).map { String(decoding: $0, as: UTF8.self) } }
    func there(_ name: String) -> Bool { var info = stat(); return lstat(path(name), &info) == 0 }
    func mode(_ path: String) -> mode_t { var info = stat(); return lstat(path, &info) == 0 ? info.st_mode & 0o7777 : 0 }
    func perms(_ name: String) -> mode_t { mode(path(name)) }
    func disk() -> UndoDisk { UndoDisk(project, except: [".git"]) }
    func inTrash(_ text: String) -> Bool {
        for case let url as URL in fm.enumerator(at: base.appendingPathComponent("trash"), includingPropertiesForKeys: nil)! where (try? Data(contentsOf: url)) == Data(text.utf8) { return true }
        return false
    }

    func repository(at folder: String? = nil) throws {
        let top = folder.map { base.appendingPathComponent($0).path } ?? project
        try git(["init", "-q", "-b", "main", top])
    }
    /// git in the project, as somebody at a terminal would run it, but with nobody's own settings.
    @discardableResult func git(_ arguments: [String], fails: Bool = false) throws -> String {
        let process = Process(), pipe = Pipe()
        process.executableURL = URL(fileURLWithPath: Git.tool()!)
        process.arguments = ["-c", "core.fsmonitor=false", "-c", "core.hooksPath=/dev/null"] + arguments
        process.currentDirectoryURL = URL(fileURLWithPath: project)
        process.environment = ["HOME": base.path, "PATH": "/usr/bin:/bin", "GIT_CONFIG_GLOBAL": "/dev/null", "GIT_CONFIG_NOSYSTEM": "1", "GIT_AUTHOR_NAME": "Checks", "GIT_AUTHOR_EMAIL": "checks@shellstar.invalid",
                               "GIT_COMMITTER_NAME": "Checks", "GIT_COMMITTER_EMAIL": "checks@shellstar.invalid"]
        process.standardOutput = pipe
        try process.run()
        let said = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        guard process.terminationStatus == 0 || fails else { throw CocoaError(.executableNotLoadable) }
        return String(decoding: said, as: UTF8.self).trimmingCharacters(in: .newlines)
    }
    /// All that the store holds, read as git reads it.
    func held() throws -> String {
        let process = Process(), pipe = Pipe()
        guard fm.fileExists(atPath: place.path + "/store.git/HEAD") else { return "" }
        process.executableURL = URL(fileURLWithPath: Git.tool()!)
        process.arguments = ["--git-dir=" + place.path + "/store.git", "cat-file", "--batch-all-objects", "--batch"]
        process.environment = ["HOME": base.path, "PATH": "/usr/bin:/bin", "GIT_CONFIG_GLOBAL": "/dev/null", "GIT_CONFIG_NOSYSTEM": "1"]
        process.standardOutput = pipe
        try process.run()
        let said = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return String(decoding: said, as: UTF8.self)
    }

    /// One turn: a message, what the harness does, and the turn's end. Nil when it changed nothing.
    @MainActor func turn(_ body: () throws -> Void) async throws -> UndoTurn? {
        let ticket = store.ask("chat")
        guard await store.wait(for: ticket) else { throw UndoFault("no picture before the turn: \(ticket.state)") }
        try body()
        return try await end(ticket, chat: "chat")
    }
    func end(_ ticket: UndoTicket, chat: String, others: [String] = []) async throws -> UndoTurn? {
        try await store.end(ticket, UndoTurn(harness: "h", session: "s", turn: UUID().uuidString, began: Date(), ended: Date(), others: others), chat: chat, hurries: store.hurries).get()
    }
    func undo(_ turn: UndoTurn) async throws -> UndoOutcome { try await store.undo(turn.id).get() }
    func redo(_ turn: UndoTurn) async throws -> UndoOutcome { try await store.redo(turn.id).get() }
}
