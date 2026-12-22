import Foundation

// Remove Worktree…: the folder of a worktree to the Trash, and its branch gone, once everything in it is committed and
// merged. A new file that looks like a secret doesn't count as uncommitted, or one would have to commit it: it is named, as
// what git ignores is. Before the question and again right before the Trash the app looks at all of it. git's own `worktree remove`
// deletes what git ignores without a word, `.env` too: here that is named first, and goes to the Trash with the folder.

/// What removing a worktree would do, or why it is not offered.
struct GitRemoval: Equatable, Sendable {
    /// Something in the folder that git does not have, and that goes to the Trash with it.
    struct Extra: Equatable, Sendable {
        var path: GitPath
        /// What a folder holds, in bytes. Nil for a file, and where it was not counted.
        var size: Int64?
        /// Changed, and git was told not to look.
        var folder = false
        var hidden = false
        var secret: Bool { GitSecret.likely(path) }

        /// ".env", "node_modules (312 MB)"
        var words: String { path.shown + (size.map { " (" + ByteCountFormatter.string(fromByteCount: $0, countStyle: .file) + ")" } ?? "") }
    }
    var place: GitPlace
    var branch: String?
    /// The branch it has to be merged into: the one the repository's own folder has open.
    var target: String?
    var tip: String?
    /// Where git is run once the folder is gone: the repository's own folder, or a bare repository.
    var home: String
    /// Why it is not offered. Nil when it is.
    var reason: String?
    /// Merged by what is in the files and not by the commits. Then the branch stays.
    var squashed = false
    var extras: [Extra] = []

    static let missing = "The folder is not there."
    static let foreign = "This is not a worktree of a chat of yours."
    static let locked = "The worktree is locked."
    static let working = "A chat is working in it."
    static func silent(_ harness: String) -> String { "A chat is open in it, and \(harness) does not say whether it is working. Close the chat first." }
    static let submodules = "It has submodules."
    static let lost = "It has commits on no branch."
    static let inside = "Another worktree is inside it."
    static let kept = "The branch stays: git can't tell that it was merged."
    static func uncommitted(_ count: Int) -> String { count == 1 ? "1 file is not committed." : "\(count) files are not committed." }
    static func unmerged(_ branch: String, _ count: Int, _ target: String) -> String {
        "\(branch) has " + (count == 1 ? "1 commit that is" : "\(count) commits that are") + " not in \(target)."
    }

    /// "Remove the worktree for fix-login?"
    var question: String { "Remove the worktree for \(GitPath.shown(branch ?? place.name))?" }
    /// "Everything in it is in main. The folder goes to the Trash, and the branch is deleted."
    var says: String {
        "Everything in it is in \(GitPath.shown(target ?? "")). The folder goes to the Trash" + (squashed ? ". " + Self.kept : ", and the branch is deleted.")
    }
    /// "Not in git, and going to the Trash with it: .env, node_modules (312 MB)."
    var warning: String? {
        guard !extras.isEmpty else { return nil }
        let shown = extras.prefix(8).map(\.words).joined(separator: ", ")
        return "Not in git, and going to the Trash with it: " + shown + (extras.count > 8 ? " and \(extras.count - 8) more." : ".")
    }
}

enum GitRemovalEnd: Equatable, Sendable {
    /// `kept`: why the branch is still there, if it is.
    case done(kept: String?)
    /// Something is not as the question said. Nothing was done, and this is how it is now: ask again, or say why not.
    case changed(GitRemoval)
    /// It did not go, and the words say what is where.
    case failed(String)
}

extension GitWork {
    /// Looks at a worktree: may it go, and what goes with it.
    ///
    /// - Parameters:
    ///   - listed: whether the app has the worktree among its own projects. One it doesn't have it never removes.
    ///   - working: whether a chat is working in the folder with this path, or in one inside it.
    ///   - passive: nobody clicked. What the folder holds besides is not named then.
    ///   - sizes: whether the folders that git ignores are counted. That can take a while.
    func look(_ place: GitPlace, listed: Bool, working: @Sendable (String) async -> Bool = { _ in false }, passive: Bool = false, sizes: Bool = true) async throws(GitFault) -> GitRemoval {
        let trees = try await worktrees(place, passive: passive)
        guard let first = trees.first else { throw GitFault("git could not list the worktrees.") }
        var look = GitRemoval(place: place, home: first.bare ? place.common : first.path)
        // The folder has to be the one the repository's record of it means, and the record the folder's.
        guard listed, place.linked, let own = trees.dropFirst().first(where: { GitPlace.real($0.path) == place.top }), !own.bare,
              place.data.hasPrefix(place.common + "/worktrees/"),
              let named = try? String(contentsOfFile: place.data + "/gitdir", encoding: .utf8),
              GitPlace.real(named.trimmingCharacters(in: .newlines)) == place.top + "/.git", place.top != home else {
            look.reason = GitRemoval.foreign
            return look
        }
        look.target = await target(first, place, passive: passive)
        if own.locked { look.reason = GitRemoval.locked; return look }
        if trees.contains(where: { $0.path != own.path && (GitPlace.real($0.path) ?? $0.path).hasPrefix(place.top + "/") }) || place.common.hasPrefix(place.top + "/") {
            look.reason = GitRemoval.inside
            return look
        }
        if await working(place.top) { look.reason = GitRemoval.working; return look }
        // git takes a submodule's own repository away with the worktree, and what was never pushed from it.
        let index = await ask(["ls-files", "--stage", "-z"], place, passive: passive)
        guard index.ok else { throw GitFault(index.fault("git could not list the files.")) }
        if fm.fileExists(atPath: place.data + "/modules") || index.fields.contains(where: { $0.bytes.starts(with: "160000 ".utf8) }) {
            look.reason = GitRemoval.submodules
            return look
        }
        let state = try await state(place, whole: true, passive: passive)
        look.branch = state.branch
        look.tip = state.head
        if let words = state.unfinished?.words { look.reason = words; return look }
        guard let branch = state.branch else {
            // git removes such a worktree without a word, and then nothing leads to its commits.
            let kept = await ask(["rev-list", "--count", "HEAD", "--not", "--branches", "--tags", "--remotes"], place, passive: passive)
            look.reason = kept.ok && kept.line == "0" ? GitState.noBranch : GitRemoval.lost
            return look
        }
        let open = state.changes.count { !$0.aside }
        if open > 0 { look.reason = GitRemoval.uncommitted(open); return look }
        guard let target = look.target, let tip = state.head, let base = await commit("refs/heads/" + target, place, passive: passive) else {
            look.reason = GitMergeTry.closed((look.home as NSString).lastPathComponent)
            return look
        }
        if !(await has(base, tip, place, passive: passive)) {
            guard await squashed(base, tip, place, passive: passive) else {
                let count = await ask(["rev-list", "--count", base + ".." + tip], place, passive: passive)
                look.reason = GitRemoval.unmerged(branch, max(Int(count.line) ?? 1, 1), target)
                return look
            }
            look.squashed = true
        }
        if !passive { look.extras = try await extras(place, sizes: sizes) }
        return look
    }

    /// The branch the repository's own folder has open. A bare repository has no folder, and says which is its first.
    private func target(_ first: GitWorktree, _ place: GitPlace, passive: Bool) async -> String? {
        guard first.bare else { return first.branch }
        guard let head = try? String(contentsOfFile: place.common + "/HEAD", encoding: .utf8), head.hasPrefix("ref: refs/heads/") else { return nil }
        return head.dropFirst(16).trimmingCharacters(in: .newlines)
    }
    /// Squashed on a server and pulled: none of the commits is there, and merging them would change nothing.
    private func squashed(_ base: String, _ tip: String, _ place: GitPlace, passive: Bool) async -> Bool {
        guard await atLeast(2, 38) == true, let scratch = Self.scratch() else { return false }
        defer { try? fm.removeItem(at: scratch) }
        guard case .success((let tree, nil)) = await mergeTree(base, tip, place, scratch: scratch, passive: passive) else { return false }
        return await ask(["rev-parse", "--verify", "--quiet", base + "^{tree}"], place, passive: passive).line == tree
    }

    /// What is in the folder and not in git: the files and folders it ignores, new files that look like secrets, and files
    /// that changed where git was told not to look. What may hold a key comes first.
    private func extras(_ place: GitPlace, sizes: Bool) async throws(GitFault) -> [GitRemoval.Extra] {
        let listed = await ask(["status", "--porcelain=v2", "-z", "--untracked-files=all", "--ignored=matching", "--ignore-submodules=dirty"], place, files: true)
        guard listed.ok else { throw GitFault(listed.fault("git could not say what it ignores.")) }
        var extras: [GitRemoval.Extra] = []
        for entry in GitEntry.read(listed.fields).entries where entry.kind == .ignored || entry.kind == .untracked && GitSecret.likely(entry.path) {
            let isFolder = entry.path.bytes.last == UInt8(ascii: "/")
            let path = isFolder ? GitPath(entry.path.bytes.dropLast()) : entry.path
            extras.append(GitRemoval.Extra(path: path, size: isFolder && sizes ? Self.size(of: place.file(path)) : nil, folder: isFolder))
        }
        extras += try await hidden(place).map { GitRemoval.Extra(path: $0, hidden: true) }
        func rank(_ extra: GitRemoval.Extra) -> Int { extra.secret ? 0 : extra.hidden ? 1 : extra.folder ? 3 : 2 }
        return extras.sorted { (rank($0), $0.path) < (rank($1), $1.path) }
    }
    /// Files marked "assume unchanged" or "skip worktree" that are not what git has: `git status` says nothing of them.
    private func hidden(_ place: GitPlace) async throws(GitFault) -> [GitPath] {
        let listed = await ask(["ls-files", "-v", "-z"], place)
        guard listed.ok else { throw GitFault(listed.fault("git could not list the files.")) }
        let marked = listed.fields.filter { field in
            guard let tag = field.bytes.first else { return false }
            return (UInt8(ascii: "a") ... UInt8(ascii: "z")).contains(tag) || tag == UInt8(ascii: "S")
        }.map { GitPath($0.bytes.dropFirst(2)) }.filter { GitMark.of(place.file($0)) != nil }
        guard !marked.isEmpty else { return [] }
        // The marks are taken off in a copy of the index, and then git is asked.
        guard let scratch = Self.scratch() else { throw GitFault(GitAnswer.unstarted) }
        defer { try? fm.removeItem(at: scratch) }
        let copy = scratch.appendingPathComponent("index").path
        guard (try? fm.copyItem(atPath: place.data + "/index", toPath: copy)) != nil else { throw GitFault("git could not list the files.") }
        let list = Data(marked.flatMap { $0.bytes + [0] })
        let opened = await ask(["update-index", "--no-assume-unchanged", "-z", "--stdin"], place, index: copy, input: list)
        let shown = await ask(["update-index", "--no-skip-worktree", "-z", "--stdin"], place, index: copy, input: list)
        let changed = await ask(["diff-files", "--name-only", "-z", "--ignore-submodules=dirty"], place, files: true, index: copy)
        guard opened.ok, shown.ok, changed.ok else { throw GitFault(changed.fault("git could not say what has changed.")) }
        return Set(changed.fields).intersection(marked).sorted()
    }
    /// What a folder holds on the disk. Nil for one with so many files that counting them would take long.
    private static func size(of folder: String, most: Int = 400_000) -> Int64? {
        let keys: [URLResourceKey] = [.totalFileAllocatedSizeKey, .isRegularFileKey]
        guard let files = fm.enumerator(at: URL(fileURLWithPath: folder), includingPropertiesForKeys: keys) else { return nil }
        var total: Int64 = 0, count = 0
        while let file = files.nextObject() as? URL {
            count += 1
            if count > most { return nil }
            if let values = try? file.resourceValues(forKeys: Set(keys)), values.isRegularFile == true { total += Int64(values.totalFileAllocatedSize ?? 0) }
        }
        return total
    }

    // MARK: Removing

    /// Removes the worktree that was looked at. Everything is looked at again: once, then the chats in the folder are
    /// ended, and once more, since a program can write as it ends. Only if all is as the question said does the folder go.
    ///
    /// The order is one that a failure can stop anywhere: the folder to the Trash; git's record of the worktree, that one
    /// and no other; the branch, where git itself agrees that it is merged; the app's own list.
    func remove(_ seen: GitRemoval, listed: @Sendable () async -> Bool = { true }, working: @Sendable (String) async -> Bool = { _ in false },
                end: @Sendable (String) async -> Void = { _ in }, forget: @Sendable (String) async -> Void = { _ in }) async -> GitRemovalEnd {
        await GitQueue.shared.alone(seen.place) {
            await removeAlone(seen, listed: listed, working: working, end: end, forget: forget)
        }
    }

    private func removeAlone(_ seen: GitRemoval, listed: @Sendable () async -> Bool, working: @Sendable (String) async -> Bool,
                             end: @Sendable (String) async -> Void, forget: @Sendable (String) async -> Void) async -> GitRemovalEnd {
        let top = seen.place.top
        for last in [false, true] {
            guard let place = await place(seen.place.folder), place.top == top else { return .failed(GitRemoval.missing + " Nothing was removed.") }
            let now: GitRemoval
            do { now = try await look(place, listed: await listed(), working: working, sizes: false) } catch { return .failed(error.text + " Nothing was removed.") }
            // The sizes may differ, and something named may be gone. Something that was not named may not go.
            let named = Set(seen.extras.map(\.path))
            guard now.reason == nil, seen.reason == nil, now.branch == seen.branch, now.target == seen.target, now.tip == seen.tip,
                  now.squashed == seen.squashed, now.extras.allSatisfy({ named.contains($0.path) }), let branch = now.branch else {
                // The question that comes now says how much there is.
                return .changed(now.reason != nil ? now : (try? await look(place, listed: await listed(), working: working)) ?? now)
            }
            if !last {
                await end(top)
                continue
            }
            do { try trash(URL(fileURLWithPath: top, isDirectory: true)) } catch {
                return .failed("The folder could not go to the Trash: \(error.localizedDescription) Nothing was removed.")
            }
            guard Self.isGone(top) else { return .failed("The folder is still there after it was put in the Trash. Nothing else was removed.") }
            // The record of this worktree alone. `prune` would take those with it whose disk is not connected.
            let cleared = await plain(["worktree", "remove", top], in: now.home)
            guard cleared.ok, !fm.fileExists(atPath: place.data) else {
                return .failed("The folder is in the Trash. \(cleared.fault("git still lists the worktree.")) The branch \(branch) is still there.")
            }
            var kept: String?
            if now.squashed { kept = GitRemoval.kept } else {
                let gone = await plain(["branch", "--delete", "--quiet", "--", branch], in: now.home)
                if !gone.ok { kept = "The branch \(branch) stays. " + gone.fault("git did not delete it.") }
            }
            await forget(top)
            return .done(kept: kept)
        }
        return .failed("Nothing was removed.")
    }
    private static func isGone(_ path: String) -> Bool {
        var info = stat()
        return lstat(path, &info) != 0 && errno == ENOENT
    }
    /// git, in a folder, for what needs none of the repository's programs: no hook is run, so it needs no fence.
    private func plain(_ arguments: [String], in folder: String) async -> GitAnswer {
        await run(["-C", folder, "-c", "core.hooksPath=/dev/null", "-c", "core.fsmonitor=false", "-c", "gc.auto=0", "-c", "maintenance.auto=false"] + arguments, fenced: nil)
    }

    // MARK: At a glance

    /// What the menus say of a folder, asked without a click: nothing of the repository's that could name a program is
    /// followed. Nil when that can't be told safely; then the items are offered, and the click looks properly.
    func glance(_ folder: String, listed: Bool, working: @Sendable (String) async -> Bool = { _ in false }) async -> GitGlance? {
        guard let place = GitPlace.of(folder) else { return nil }
        func size(_ path: String) -> Int64 { GitMark.of(path)?.size ?? 0 }
        guard size(place.common + "/info/attributes") == 0 else { return nil }
        // Files that git converts would read as changed.
        if let rules = try? String(contentsOfFile: place.top + "/.gitattributes", encoding: .utf8), Git.converts(rules) { return nil }
        guard await !filters(place), let state = try? await state(place, passive: true) else { return nil }
        var glance = GitGlance(linked: place.linked, branch: state.branch, changes: state.changes.count, obstacle: state.obstacle)
        if place.linked { glance.remove = (try? await look(place, listed: listed, working: working, passive: true))?.reason }
        return glance
    }
}

/// What a menu needs to know of a chat's folder.
struct GitGlance: Equatable, Sendable {
    var linked = false
    var branch: String?
    var changes = 0
    /// Why nothing can be committed there, whatever has changed.
    var obstacle: String?
    /// Why Remove Worktree… is not offered.
    var remove: String?
}
