import Foundation

extension Tests {
    /// A merge that is stopped at a moment of its own each time: SHELLSTAR_GIT_STOPS="100 20 1500" for a hundred, after 20 to 1500
    /// milliseconds. Every other one doesn't listen when it is asked to end. What it stands for is a busy Mac, so run it
    /// under load, or with `taskpolicy -b` before it.
    static func gitStops(_ temp: URL) async throws {
        let given = (ProcessInfo.processInfo.environment["SHELLSTAR_GIT_STOPS"] ?? "").split(separator: " ").compactMap { Int($0) }
        let (count, least, most) = given.count == 3 ? (given[0], given[1], given[2]) : (100, 20, 1500)
        let lab = try GitLab(temp, "stops"), (shop, tree) = pair(lab)
        lab.write("stashed\n", shop + "/c.txt"); lab.git("stash", "-q", in: shop)
        lab.write("b\n2\n", shop + "/b.txt"); lab.git("commit", "-qm", "B", "b.txt", in: shop)
        lab.write("not committed\n", shop + "/c.txt"); lab.write("mine\n", shop + "/mine.txt")
        lab.write("z\n", tree + "/z.slow"); lab.git("add", ".", in: tree); lab.git("commit", "-qm", "Z", in: tree)
        lab.git("update-ref", "ORIG_HEAD", "HEAD~", in: shop)
        // A filter that never ends holds git while it writes the files.
        lab.program("while :; do sleep 0.05; done", lab.bin + "/slow")
        lab.git("config", "filter.slow.smudge", "slow", in: shop); lab.write("*.slow filter=slow\n", shop + "/.git/info/attributes")
        lab.program("trap '' INT HUP TERM\nexec \"$@\"", lab.bin + "/deaf")
        var work = lab.work
        let place = await work.place(tree)!
        func whole() -> [GitLab.Whole] {
            lab.whole(shop, tree).map { GitLab.Whole(files: $0.files.filter { $0.key != ".git/index" }, refs: $0.refs + lab.git("ls-files", "--stage", "-v", in: shop) + lab.git("status", "--porcelain=v2", in: shop)) }
        }
        let before = whole()
        var moments = SystemRandomNumberGenerator()
        for round in 1 ... max(1, count) {
            let after = Int.random(in: least ... most, using: &moments), deaf = round.isMultiple(of: 2)
            work.fence = { command, _ in deaf ? ["deaf"] + command : command }
            work.mergePatience = .milliseconds(after)
            let began = Date(), end = await work.merge(try await work.tryMerge(place)), took = Date().timeIntervalSince(began)
            if case .done(let at) = end {
                // The filter was ended before git was, and git got through without it. Then it is merged, and said to be.
                check(lab.git("log", "-1", "--format=%P", "main", in: shop) == lab.git("rev-parse", at, "fix", in: shop).replacingOccurrences(of: "\n", with: " "), "Stop \(round), after \(after) ms, came too late: it is merged")
                try? fm.removeItem(atPath: shop + "/.git/index.lock")
                lab.git("reset", "-q", "--keep", at, in: shop); lab.git("update-ref", "ORIG_HEAD", "HEAD~", in: shop)
                check(before == whole(), "And without it all is as it was")
                continue
            }
            guard case .failed(let words) = end, words.hasPrefix(GitAnswer.late) else { check(false, "Stop \(round), after \(after) ms: \(end)"); return }
            // Only one that had to be killed may leave its lock.
            if deaf { try? fm.removeItem(atPath: shop + "/.git/index.lock") }
            let now = whole()
            check(before == now, "Stop \(round)\(deaf ? ", by force" : ""), after \(after) ms, is taken back in \(String(format: "%.1f", took)) s" + (before == now ? "" : ": \(GitLab.different(before, now))"))
        }
    }
}
