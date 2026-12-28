import CryptoKit
import Foundation

/// Repositories inside the project (TurnUndoInner.swift): what a turn changed there, file by file, however the person's git keeps
/// them. Part of SHELLSTAR_TEST_ONLY=undo ("inner"). And that a repository of the person's is only read, and nothing that it names is
/// run: a part by itself ("lends").
extension Tests {
    static func undoInner(_ root: URL) async throws {
        try await undoInnerFiles(root)
        try await undoInnerKinds(root)
        try await undoInnerFew(root)
        try await undoInnerTidy(root)
    }

    /// Every file and folder below these: what it holds, and when it was written and touched, to the nanosecond.
    private static func state(_ folders: [String]) -> [String: String] {
        var all: [String: String] = [:]
        for folder in folders {
            for path in [folder] + (fm.enumerator(atPath: folder)?.allObjects as? [String] ?? []).map({ folder + "/" + $0 }) {
                var info = stat()
                guard lstat(path, &info) == 0 else { continue }
                let text = info.st_mode & S_IFMT == S_IFREG ? SHA256.hash(data: (try? Data(contentsOf: URL(fileURLWithPath: path))) ?? Data()).prefix(8).map { String($0) }.joined(separator: ".") : ""
                all[path] = "\(info.st_mode) \(info.st_ino) \(info.st_size) \(info.st_mtimespec.tv_sec).\(info.st_mtimespec.tv_nsec) \(info.st_ctimespec.tv_sec).\(info.st_ctimespec.tv_nsec) \(text)"
            }
        }
        return all
    }
    private static func other(_ a: [String: String], _ b: [String: String]) -> [String] { Set(a.keys).union(b.keys).filter { a[$0] != b[$0] }.sorted() }
    /// A repository below the project, with these files committed.
    private static func repository(_ bench: UndoBench, _ name: String, _ files: [String: String]) throws {
        for (file, text) in files { try bench.write(name + "/" + file, text) }
        try bench.git(["init", "-q", "-b", "main", name])
        try bench.git(["-C", name, "add", "-A"])
        try bench.git(["-C", name, "commit", "-qm", "First"])
    }
    private static func files(_ turn: UndoTurn?) -> [String] { (turn?.inner ?? []).flatMap(\.files).map { "\($0.kind == .new ? "+" : $0.kind == .deleted ? "-" : "")\($0.shown)" } }

    // MARK: What changed there

    private static func undoInnerFiles(_ root: URL) async throws {
        let bench = try UndoBench(root, "inner files")
        try bench.write("notes.txt", "1\n")
        try repository(bench, "web", ["index.html": "a\nb\nc\n", "run.sh": "#!/bin/sh\necho hi", "gone.txt": "one\ntwo", ".gitignore": "build/\n", "deep/er/x.txt": "x\n", "same.txt": "same\n"])
        try repository(bench, "api", ["routes.ts": "1\n"])
        chmod(bench.path("web/run.sh"), 0o755)
        try bench.git(["-C", "web", "commit", "-qam", "It runs"])
        try bench.git(["-C", "web", "worktree", "add", "-q", bench.path("web-two"), "-b", "two"])
        try repository(bench, "web/vendor/lib", ["lib.ts": "1\n"])
        await bench.store.warm()

        let turn = try await bench.turn {
            try bench.write("notes.txt", "2\n")
            try bench.write("web/index.html", "a\nB\nc\nd\n")
            try bench.write("web/data/menu.json", "{\n}\n")
            try fm.removeItem(atPath: bench.path("web/gone.txt"))
            try bench.write("web/build/out.js", "built\n")
            try bench.write("web/.env", "KEY=made up\n")
            try Data([0, 1, 2, 255]).write(to: URL(fileURLWithPath: bench.path("web/logo.bin")))
            // Written again as it was, it hasn't changed.
            try bench.write("web/same.txt", "same\n")
            try bench.write("web-two/index.html", "a\nb\n")
            try bench.write("web/vendor/lib/lib.ts", "2\n")
        }
        check(turn?.files.map(\.shown) == ["notes.txt"] && turn?.count == 1, "inner: the project's own files are counted by themselves, as an undo has them: \(turn?.files.map(\.shown) ?? [])")
        check(turn?.inner?.map(\.shown) == ["web", "web/vendor/lib", "web-two"] && files(turn) == ["+web/data/menu.json", "-web/gone.txt", "web/index.html", "+web/logo.bin", "web/vendor/lib/lib.ts", "web-two/index.html"],
              "inner: each repository, also a linked worktree and one inside another, has its files by name: \(turn?.inner?.map(\.shown) ?? []) \(files(turn))")
        let index = turn?.inner?.first?.files.first { $0.shown == "web/index.html" }
        check(index?.added == 2 && index?.removed == 1 && turn?.inner?.first.map { ($0.count, $0.added, $0.removed) == (4, 4, 3) } == true && turn?.total == 8, "inner: with their lines, and the secret one beside them: \(turn?.inner?.first?.added ?? -1) \(turn?.inner?.first?.removed ?? -1) \(turn?.total ?? -1)")
        check(turn?.aside.filter(\.file) == [UndoAside(shown: "web/.env", why: .secret, kind: .new)] && turn?.aside.filter { !$0.file }.map(\.shown) == ["web", "web/vendor/lib", "web-two"], "inner: what is never copied is named there too, and what git ignores isn't: \(turn?.aside.map(\.shown) ?? [])")
        guard let turn else { return }
        let lines = try await bench.store.lines(of: turn.id).get()
        guard case .text(let text)? = lines[UndoPath("web/index.html")] else { return check(false, "inner: Review has the lines: \(lines.keys.map(\.text).sorted())") }
        check(text.contains("-b\n") && text.contains("+B\n") && lines[UndoPath("web/logo.bin")] == .words(UndoLines.binary) && lines[UndoPath("web/vendor/lib/lib.ts")].map { if case .text = $0 { true } else { false } } == true,
              "inner: Review has the lines, or why there are none")
        check(try await bench.store.difference(turn.id, UndoPath("web-two/index.html")).get().contains("-c"), "inner: and the card has them")

        // Undo is about the project's own files; Review takes back a file there, to the last byte.
        let plan = try await bench.store.plan(turn.id, said: []).get()
        check(plan.files.map(\.shown) == ["notes.txt"] && plan.asks && plan.repositories == ["web", "web/vendor/lib", "web-two"], "inner: an undo has none of them, and its sheet names the repositories: \(plan.files.map(\.shown)) \(plan.repositories)")
        check(try await bench.undo(turn).done == ["notes.txt"] && bench.read("web/index.html") == "a\nB\nc\nd\n", "inner: and leaves them")
        let taken = try await bench.store.takeBack([UndoBack(path: UndoPath("web/gone.txt"), turns: [turn.id]), UndoBack(path: UndoPath("web/data/menu.json"), turns: [turn.id]), UndoBack(path: UndoPath("web/vendor/lib/lib.ts"), turns: [turn.id])]).get()
        check(taken.done.map(\.text).sorted() == ["web/data/menu.json", "web/gone.txt", "web/vendor/lib/lib.ts"] && bench.read("web/gone.txt") == "one\ntwo" && !bench.there("web/data") && bench.read("web/vendor/lib/lib.ts") == "1\n",
              "inner: files there go back from their own pictures: \(taken.done.map(\.text)) \(taken.failed.map(\.words))")
        try bench.write("web/index.html", "mine\n")
        check(try await bench.store.takeBack([UndoBack(path: UndoPath("web/index.html"), turns: [turn.id])]).get().stayed.map(\.text) == ["web/index.html"] && bench.read("web/index.html") == "mine\n", "inner: one that somebody changed since stays")

        // The next start, and a commit in there, which changes no file.
        let again = TurnUndo(folder: bench.store.folder, place: bench.place, limits: bench.store.limits, tools: bench.tools)
        let kept = await again.turns(harness: "h", session: "s").first { $0.id == turn.id }
        let read = try await again.lines(of: turn.id).get()
        check(kept?.inner == turn.inner && read[UndoPath("web/logo.bin")] == .words(UndoLines.binary), "inner: after a new start they are there, with their lines")
        await bench.store.warm()
        check(try await bench.turn { try bench.git(["-C", "api", "commit", "-q", "--allow-empty", "-m", "Nothing"]) } == nil, "inner: a commit there alone is no change")
        let both = try await bench.turn { try bench.write("api/routes.ts", "2\n"); try bench.git(["-C", "api", "commit", "-qam", "Second"]) }
        check(files(both) == ["api/routes.ts"] && both?.count == 0, "inner: a file changed and committed there has changed: \(files(both))")
        check(try await bench.store.takeBack([UndoBack(path: UndoPath("api/routes.ts"), turns: [both!.id])]).get().done.count == 1 && bench.read("api/routes.ts") == "1\n", "inner: and can go back, the commit stays")

        // More than are named by the turn itself.
        let many = try await bench.turn { for number in 0 ..< 260 { try bench.write("api/many/\(number).ts", "\(number)\n") } }
        let all = await bench.store.inners(of: many!.id)
        check(many?.inner?.first?.count == 260 && many?.inner?.first?.files.count == 200 && many?.shortened == true && all.first?.files.count == 260 && all.first?.files.allSatisfy { $0.shown.hasPrefix("api/many/") } == true, "inner: of very many the store has every name: \(all.first?.files.count ?? 0)")
        if case .seen(let look) = await undoInnerLook(bench, { try bench.write("api/look.ts", "x\n") }) { check(files(look) == ["+api/look.ts"], "inner: a look in the middle of a turn has them as well: \(files(look))") } else { check(false, "inner: a look is taken") }
    }
    private static func undoInnerLook(_ bench: UndoBench, _ body: () throws -> Void) async -> UndoGlance {
        let ticket = bench.store.ask("chat")
        await bench.store.wait(for: ticket)
        try? await Task.sleep(for: .milliseconds(200))
        try? body()
        let look = await bench.store.glance(ticket)
        await bench.store.drop(ticket)
        return look
    }

    // MARK: Only read

    /// The app went as Review put files back in a repository inside: the next start clears up there, and it can be done again.
    static func undoInnerQuits(_ root: URL) async throws {
        let counter = UndoStep(), bench = try UndoBench(root, "inner quits", step: counter)
        for name in ["a.txt", "b.txt"] { try bench.write("web/" + name, "1\n") }
        try bench.git(["init", "-q", "-b", "main", "web"])
        await bench.store.warm()
        guard let turn = try await bench.turn({ for name in ["a.txt", "b.txt"] { try bench.write("web/" + name, "2\n") } }) else { return check(false, "inner quits: a turn") }
        let back = ["web/a.txt", "web/b.txt"].map { UndoBack(path: UndoPath($0), turns: [turn.id]) }, copy = root.appendingPathComponent("inner-quit"), aside = root.appendingPathComponent("inner-quit-aside")
        // Its new self lies beside the first file, and nothing has changed places yet.
        counter.at(1) { copyfile(bench.base.path, copy.path, nil, copyfile_flags_t(COPYFILE_ALL | COPYFILE_RECURSIVE | COPYFILE_CLONE)) }
        _ = await bench.store.takeBack(back)
        counter.at(0) {}
        rename(bench.base.path, aside.path)
        rename(copy.path, bench.base.path)
        func spare() -> Bool { ((try? fm.contentsOfDirectory(atPath: bench.path("web"))) ?? []).contains { $0.hasPrefix(".shellstar-undo-") } }
        let left = spare(), store = TurnUndo(folder: bench.store.folder, place: bench.place, limits: bench.store.limits, tools: UndoFuzz.tools(bench.base))
        _ = await store.turns(harness: "h", session: "s")
        check(left && !spare(), "inner quits: what was cut short leaves nothing in the repository: \(left)")
        let taken = try await store.takeBack(back).get()
        check(taken.done.count == 2 && taken.stayed.isEmpty && bench.read("web/a.txt") == "1\n" && bench.read("web/b.txt") == "1\n", "inner quits: and the files go back then: \(taken.done.map(\.text)) \(taken.stayed.map(\.text))")
    }

    /// The promise: nothing in a repository of the person's is written, neither its list of files, its stash nor its hooks, not even the
    /// time of one of its files, and nothing it names is run. That is so for the project's own repository and for each one inside it,
    /// with turns, looks, Undo, Redo, Review and tidying.
    static func undoInnerLends(_ root: URL) async throws {
        // Without a space in its path, at which a shell would part the programs' names.
        let bench = try UndoBench(root, "inner-lends"), marker = bench.base.appendingPathComponent("ran").path
        try repository(bench, "loose", ["a.txt": "1\n", "b.txt": "1\n", "sub/c.txt": "1\n"])
        try repository(bench, "packed", ["a.txt": "1\n", "b.txt": "1\n", "sub/c.txt": "1\n"])
        try bench.git(["-C", "packed", "gc", "-q"])
        try bench.git(["-C", "loose", "worktree", "add", "-q", bench.path("linked"), "-b", "linked"])
        // The project is one as well, and each has something put aside.
        try bench.write("own.txt", "1\n")
        try bench.repository()
        try bench.git(["add", "own.txt"])
        try bench.git(["commit", "-qm", "First"])
        for (folder, file) in [(".", "own.txt"), ("loose", "loose/a.txt"), ("packed", "packed/a.txt")] {
            try bench.write(file, "put aside\n")
            try bench.git(["-C", folder, "stash", "-q"])
        }
        // Everything by which a repository can have a git run something.
        let trap = bench.base.appendingPathComponent("trap.sh").path
        try "#!/bin/sh\necho \"$0 $*\" >> '\(marker)'\ncat\n".write(toFile: trap, atomically: false, encoding: .utf8)
        chmod(trap, 0o755)
        let more = bench.base.appendingPathComponent("more.config").path
        try "[core]\n\tfsmonitor = \(trap)\n[filter \"more\"]\n\tclean = \(trap)\n".write(toFile: more, atomically: false, encoding: .utf8)
        let settings = """
            [core]
            \tfsmonitor = \(trap)
            \tpager = \(trap)
            \teditor = \(trap)
            \tsshCommand = \(trap)
            \thooksPath = \(bench.base.path)/hooks
            \talternateRefsCommand = \(trap)
            [filter "trap"]
            \tclean = \(trap)
            \tsmudge = \(trap)
            \tprocess = \(trap)
            \trequired = true
            [diff "trap"]
            \ttextconv = \(trap)
            \tcommand = \(trap)
            [diff]
            \texternal = \(trap)
            [merge "trap"]
            \tdriver = \(trap)
            [pager]
            \tstatus = \(trap)
            \tdiff = \(trap)
            [credential]
            \thelper = \(trap)
            [gpg]
            \tprogram = \(trap)
            [uploadpack]
            \tpackObjectsHook = \(trap)
            [include]
            \tpath = \(more)

            """
        let hooks = ["applypatch-msg", "pre-commit", "post-checkout", "post-index-change", "reference-transaction", "fsmonitor-watchman", "pre-auto-gc", "post-rewrite", "proc-receive", "post-merge"]
        for folder in ["\(bench.base.path)/hooks", bench.path(".git/hooks"), bench.path("loose/.git/hooks"), bench.path("packed/.git/hooks")] {
            try fm.createDirectory(atPath: folder, withIntermediateDirectories: true)
            for hook in hooks { try? fm.removeItem(atPath: folder + "/" + hook); try fm.copyItem(atPath: trap, toPath: folder + "/" + hook) }
        }
        for name in ["", "loose/", "packed/"] {
            let config = URL(fileURLWithPath: bench.path(name + ".git/config"))
            try (String(contentsOf: config, encoding: .utf8) + settings).write(to: config, atomically: false, encoding: .utf8)
            try bench.write(name + ".gitattributes", "* filter=trap diff=trap merge=trap\n")
            try bench.write(name + ".git/info/attributes", "* filter=trap diff=trap\n")
        }
        try? fm.removeItem(atPath: marker)
        let places = [".git", "loose/.git", "packed/.git"].map(bench.path), before = state(places)
        check(places.allSatisfy { place in ["index", "refs/stash", "hooks/pre-commit", "config"].allSatisfy { before[place + "/" + $0] != nil } }, "lends: what is watched has a list of files, a stash, hooks and settings: \(before.count) files")
        var after: [String: String] = [:]

        await bench.store.warm()
        after = state(places)
        check(other(before, after).isEmpty, "lends: the first pictures leave the person's repositories as they are, to the time of each file: \(other(before, after).prefix(4))")
        check(!fm.fileExists(atPath: marker), "lends: and run nothing that they name: \((try? String(contentsOfFile: marker, encoding: .utf8))?.prefix(300) ?? "")")
        let turn = try await bench.turn {
            try bench.write("own.txt", "2\n")
            try bench.write("own-new.txt", "x\n")
            for name in ["loose", "packed", "linked"] {
                try bench.write(name + "/a.txt", "2\n")
                try bench.write(name + "/new.txt", "x\n")
                try fm.removeItem(atPath: bench.path(name + "/sub/c.txt"))
            }
        }
        check(files(turn).count == 9 && turn?.files.map(\.shown) == ["own-new.txt", "own.txt"], "lends: a turn changed two files of the project's own and three in each repository inside: \(turn?.files.map(\.shown) ?? []) \(files(turn))")
        guard let turn else { return }
        _ = try await bench.undo(turn)
        check(bench.read("own.txt") == "1\n" && !bench.there("own-new.txt") && bench.read("loose/a.txt") == "2\n", "lends: Undo puts back the project's own files")
        _ = try await bench.redo(turn)
        check(bench.read("own.txt") == "2\n", "lends: and Redo the turn's")
        after = state(places)
        check(other(before, after).isEmpty, "lends: neither writes anything into a repository: \(other(before, after).prefix(4))")
        _ = await bench.store.lines(of: turn.id)
        _ = await bench.store.difference(turn.id, UndoPath("packed/a.txt"))
        _ = await bench.store.inners(of: turn.id)
        _ = try await undoInnerLook(bench) { try bench.write("loose/look.txt", "x\n") }
        _ = await bench.store.takeBack([UndoBack(path: UndoPath("loose/a.txt"), turns: [turn.id]), UndoBack(path: UndoPath("packed/sub/c.txt"), turns: [turn.id])])
        check(bench.read("loose/a.txt") == "1\n" && bench.read("packed/sub/c.txt") == "1\n", "lends: files go back")
        // Written as they were, which are contents that the repositories have already.
        _ = try await bench.turn { for name in ["loose", "packed", "linked"] { try bench.write(name + "/a.txt", "1\n"); try bench.write(name + "/copy.txt", "1\n") } }
        await bench.store.tidy()
        let again = TurnUndo(folder: bench.store.folder, place: bench.place, limits: bench.store.limits, tools: bench.tools)
        await again.warm()
        await again.tidy(keeping: 0)
        after = state(places)
        check(other(before, after).isEmpty, "lends: nor do turns, looks, Review and tidying: \(other(before, after).prefix(4))")
        check(!fm.fileExists(atPath: marker), "lends: and no hook, filter, monitor or other program that they name was run: \((try? String(contentsOfFile: marker, encoding: .utf8))?.prefix(300) ?? "")")
        // The trap is one, and the look at the files sees more than nothing: with the person's own git it goes off, and its list is another.
        for name in [".", "loose", "packed"] {
            try? fm.removeItem(atPath: marker)
            let own = bench.path(name == "." ? ".git" : name + "/.git"), now = state([own])
            try bench.write(name == "." ? "own.txt" : name + "/a.txt", "3\n")
            try bench.git(["-C", name, "add", name == "." ? "own.txt" : "a.txt"], fails: true)
            try bench.git(["-C", name, "update-index", "--force-remove", name == "." ? "own.txt" : "a.txt"])
            check(fm.fileExists(atPath: marker) && other(now, state([own])).contains(own + "/index"), "lends: which a git of the person's does in \(name): \(other(now, state([own])).count) files")
        }
    }

    // MARK: However it is kept

    /// Repositories that keep their files in other ways: each has a turn's changes to the file, and only those.
    private static func undoInnerKinds(_ root: URL) async throws {
        let big = String(repeating: "row of a large table\n", count: 40)
        /// Its name, how it is made from a usual one, and what is there beside it.
        let kinds: [(name: String, make: (UndoBench) throws -> Void)] = [
            ("usual", { _ in }),
            ("a filter, as Git LFS has one", { bench in
                try bench.write("in/.gitattributes", "*.dat filter=big\n")
                for name in ["b.dat", "touched.dat"] { try bench.write("in/" + name, big) }
                try bench.git(["-C", "in", "-c", "filter.big.clean=sh -c 'cat >/dev/null; echo pointer to a large file'", "add", "-A"])
                try bench.git(["-C", "in", "-c", "filter.big.clean=sh -c 'cat >/dev/null; echo pointer to a large file'", "commit", "-qm", "Large"])
            }),
            ("other line ends", { bench in
                try bench.write("in/.gitattributes", "*.dat text eol=crlf\n")
                for name in ["b.dat", "touched.dat"] { try bench.write("in/" + name, "one\r\ntwo\r\n") }
                try bench.git(["-C", "in", "add", "-A"])
                try bench.git(["-C", "in", "commit", "-qm", "Ends"])
            }),
            ("a sparse checkout", { bench in
                try bench.write("in/away/far.txt", "1\n")
                try bench.git(["-C", "in", "add", "-A"])
                try bench.git(["-C", "in", "commit", "-qm", "Away"])
                try bench.git(["-C", "in", "sparse-checkout", "set", "--sparse-index", "sub"])
                guard !bench.there("in/away") else { throw UndoFault("not sparse") }
            }),
            ("a split list of files", { bench in
                try bench.git(["-C", "in", "update-index", "--split-index"])
                guard try fm.contentsOfDirectory(atPath: bench.path("in/.git")).contains(where: { $0.hasPrefix("sharedindex.") }) else { throw UndoFault("not split") }
            }),
            ("a file that git is told not to look at", { bench in try bench.git(["-C", "in", "update-index", "--assume-unchanged", "a.txt"]) }),
            ("a conflict", { bench in
                try bench.git(["-C", "in", "checkout", "-qb", "side"])
                try bench.write("in/both.txt", "side\n")
                try bench.git(["-C", "in", "commit", "-qam", "Side"])
                try bench.git(["-C", "in", "checkout", "-q", "main"])
                try bench.write("in/both.txt", "main\n")
                try bench.git(["-C", "in", "commit", "-qam", "Main"])
                _ = try? bench.git(["-C", "in", "merge", "-q", "side"])
                guard bench.read("in/both.txt")?.contains("<<<<<<<") == true else { throw UndoFault("no conflict") }
            }),
            ("changes that aren't committed", { bench in try bench.write("in/a.txt", "0\n"); try bench.write("in/b.txt", "staged\n"); try bench.git(["-C", "in", "add", "b.txt"]) }),
            ("digests of another kind", { bench in
                try fm.removeItem(atPath: bench.path("in/.git"))
                try bench.git(["init", "-q", "-b", "main", "--object-format=sha256", "in"])
                try bench.git(["-C", "in", "add", "-A"])
                try bench.git(["-C", "in", "commit", "-qm", "First"])
            }),
            ("no commit yet", { bench in try fm.removeItem(atPath: bench.path("in/.git")); try bench.git(["init", "-q", "in"]) }),
            ("a colon in its path", { bench in try fm.moveItem(atPath: bench.path("in"), toPath: bench.path("in:side")); try fm.createSymbolicLink(atPath: bench.path("in"), withDestinationPath: "in:side") }),
            ("contents borrowed from elsewhere", { bench in
                try fm.moveItem(atPath: bench.path("in"), toPath: bench.base.appendingPathComponent("origin").path)
                try bench.git(["clone", "-q", "--shared", bench.base.appendingPathComponent("origin").path, "in"])
            }),
        ]
        for (index, kind) in kinds.enumerated() {
            let bench = try UndoBench(root, "inner kind \(index)")
            try repository(bench, "in", ["a.txt": "1\n", "b.txt": "1\n", "both.txt": "1\n", "gone.txt": "1\n", "sub/c.txt": "1\n", "touched.txt": "1\n"])
            try kind.make(bench)
            // git takes a file that is as new as its list for one that may have changed. Not so later on.
            try await Task.sleep(for: .milliseconds(1_100))
            try bench.git(["-C", "in", "update-index", "-q", "--refresh"], fails: true)
            await bench.store.warm()
            let place = bench.path("in/.git"), before = state([place]), table = bench.there("in/b.dat")
            let turn = try await bench.turn {
                try bench.write("in/a.txt", "2\n3\n")
                try bench.write("in/new.txt", "x\n")
                try fm.removeItem(atPath: bench.path("in/gone.txt"))
                try bench.write("in/both.txt", "settled\n")
                if table { try bench.append("/in/b.dat", "one more\n") }
                // Written again as it was: only its time is another.
                for name in ["touched.txt", "touched.dat"] where bench.there("in/" + name) { try bench.write("in/" + name, bench.read("in/" + name)!) }
            }
            let name = kind.name.hasPrefix("a colon") ? "in:side" : "in"
            var wanted = ["\(name)/a.txt", "\(name)/both.txt", "-\(name)/gone.txt", "+\(name)/new.txt"]
            if table { wanted.append("\(name)/b.dat") }
            check(files(turn).sorted() == wanted.sorted(), "kinds: \(kind.name): the turn's files and no others: \(files(turn))")
            let row = turn?.inner?.first?.files.first { $0.shown.hasSuffix(table ? "b.dat" : "/a.txt") }
            check(table ? row?.added == 1 && row?.removed == 0 : row?.added == 2 && row?.removed == 1, "kinds: \(kind.name): with the lines that changed: +\(row?.added ?? -1) −\(row?.removed ?? -1)")
            check(other(before, state([place])).isEmpty, "kinds: \(kind.name): the repository is as it was: \(other(before, state([place])).prefix(3))")

            // The person cleans up: what only the turn's first picture needs is gone there.
            guard !kind.name.hasPrefix("no commit"), !kind.name.hasPrefix("a conflict"), let turn else { continue }
            try bench.git(["-C", "in", "checkout", "-q", "--orphan", "fresh"])
            try bench.git(["-C", "in", "rm", "-rqf", "--cached", "."])
            try bench.write("in/only.txt", "only\n")
            try bench.git(["-C", "in", "add", "only.txt"])
            try bench.git(["-C", "in", "commit", "-qm", "Fresh"])
            _ = try? bench.git(["-C", "in", "branch", "-D", "main"])
            try bench.git(["-C", "in", "reflog", "expire", "--expire=now", "--all"])
            try bench.git(["-C", "in", "gc", "-q", "--prune=now"])
            let again = TurnUndo(folder: bench.store.folder, place: bench.place, limits: bench.store.limits, tools: bench.tools), lines = try await again.lines(of: turn.id).get()
            check(turn.inner?.isEmpty == false && (turn.inner ?? []).flatMap(\.files).allSatisfy { if case .text? = lines[$0.path] { true } else { false } }, "kinds: \(kind.name): once the person's repository has cleaned up, the turn's lines are still there: \(lines.filter { if case .words = $0.value { true } else { false } })")
            await again.warm()
            let next = try await again.warm() == nil ? bench.turn { try bench.write("in/a.txt", "4\n") } : nil
            check(files(next) == ["\(name)/a.txt"], "kinds: \(kind.name): and so are the next turn's: \(files(next))")
        }
    }

    // MARK: What isn't known

    /// Too many repositories, and one that came or went with a turn: that something changed is known, and no more.
    private static func undoInnerFew(_ root: URL) async throws {
        var limits = UndoLimits()
        limits.repositories = 1
        let bench = try UndoBench(root, "inner few", limits: limits)
        try repository(bench, "one", ["a.txt": "1\n"])
        try repository(bench, "two", ["a.txt": "1\n"])
        await bench.store.warm()
        let turn = try await bench.turn { try bench.write("one/a.txt", "2\n"); try bench.write("two/a.txt", "2\n") }
        check(files(turn) == ["one/a.txt"] && turn?.aside.map(\.shown) == ["one", "two"], "few: past the most that have pictures one is named, without its files: \(files(turn)) \(turn?.aside.map(\.shown) ?? [])")
        let came = try await bench.turn { try repository(bench, "another", ["a.txt": "1\n"]); try fm.removeItem(atPath: bench.path("two")) }
        check(files(came).isEmpty && came?.aside.map(\.shown) == ["another", "two"], "few: so is one that the turn made, and one that it took away: \(came?.aside.map(\.shown) ?? [])")
        let still = try await bench.turn { try bench.write("one/a.txt", "3\n"); try bench.write("another/a.txt", "2\n") }
        check(files(still) == ["one/a.txt"] && still?.aside.map(\.shown) == ["another", "one"], "few: one that had pictures keeps them when another comes, whatever that one's name: \(files(still)) \(still?.aside.map(\.shown) ?? [])")
        // One whose own data is elsewhere and gone is a folder without git.
        try bench.write("three/.git", "gitdir: /nowhere/at/all\n")
        try bench.write("three/a.txt", "1\n")
        for name in ["one", "another"] { try fm.removeItem(atPath: bench.path(name)) }
        await bench.store.warm()
        let broken = try await bench.turn { try bench.write("three/a.txt", "2\n") }
        check(broken?.files.map(\.shown) == ["three/a.txt"] && broken?.inner == nil && broken?.aside.isEmpty == true, "few: a broken one is a plain folder, with its files among the project's own: \(broken?.files.map(\.shown) ?? []) \(files(broken)) \(broken?.aside.map(\.shown) ?? [])")
    }

    /// What the kept turns don't need goes, also of the repositories inside.
    private static func undoInnerTidy(_ root: URL) async throws {
        let clock = UndoClock(), bench = try UndoBench(root, "inner tidy", clock: clock)
        try repository(bench, "web", ["a.txt": "1\n"])
        try repository(bench, "api", ["a.txt": "1\n"])
        await bench.store.warm()
        let first = try await bench.turn { try bench.write("web/a.txt", "2\n") }!
        for number in 3 ..< 8 { _ = try await bench.turn { try bench.write("web/a.txt", "\(number)\n") } }
        let inner = bench.place.appendingPathComponent("inner")
        guard fm.fileExists(atPath: inner.path) else { return check(false, "tidy: the repositories inside have stores of their own") }
        func pictures() -> Int { (fm.enumerator(atPath: inner.path)?.allObjects as? [String] ?? []).count { $0.contains("refs/pictures/") } }
        let before = pictures()
        await bench.store.tidy(keeping: 2)
        let kept = await bench.store.turns(harness: "h", session: "s"), last = try await bench.store.lines(of: kept.last!.id).get()
        check(kept.count == 2 && pictures() < before && last[UndoPath("web/a.txt")].map { if case .text = $0 { true } else { false } } == true, "tidy: the pictures of turns that are gone go, and the others keep their lines: \(before) to \(pictures())")
        check(await bench.store.lines(of: first.id) == .failure(.gone), "tidy: of the first nothing is left")
        try fm.removeItem(atPath: bench.path("api"))
        await bench.store.warm()
        clock.pass(8 * 86_400)
        _ = try await bench.turn { try bench.write("web/a.txt", "9\n") }
        await bench.store.tidy()
        check(try fm.contentsOfDirectory(atPath: inner.path).count == 1, "tidy: nor of a repository that is gone")
        let open = (fm.enumerator(at: inner, includingPropertiesForKeys: nil)?.allObjects ?? []).compactMap { $0 as? URL }.map(\.path).filter { bench.mode($0) & 0o077 != 0 }
        check(open.isEmpty && bench.mode(inner.path) == 0o700, "tidy: and all of it can be read by the person alone: \(open.prefix(3))")
        await bench.store.erase()
        check(!fm.fileExists(atPath: inner.path), "tidy: Delete Copies takes these too")
    }
}
