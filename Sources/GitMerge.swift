import Foundation

// Merge Back…: the branch of a worktree into the branch that the repository's own folder has open.
//
// It is tried first, and the try leaves no trace: what git writes to work it out goes to a folder that is thrown away.
// The merge itself goes only while both branches are where they were at the try. If it does not come to its end, it is
// taken back at once and the folder is compared with how it was, file by file and entry by entry.

/// A work tree of a repository, from `git worktree list --porcelain -z`. The first is the repository's own.
struct GitWorktree: Equatable, Sendable {
    var path: String
    var head: String?
    var branch: String?
    var bare = false
    var locked = false

    static func read(_ fields: [GitPath]) -> [GitWorktree] {
        var trees: [GitWorktree] = []
        for field in fields.map(\.text) {
            if field.hasPrefix("worktree ") { trees.append(GitWorktree(path: String(field.dropFirst(9)))) }
            guard !trees.isEmpty else { continue }
            if field.hasPrefix("HEAD ") { trees[trees.count - 1].head = String(field.dropFirst(5)) }
            if field.hasPrefix("branch refs/heads/") { trees[trees.count - 1].branch = String(field.dropFirst(18)) }
            if field == "bare" { trees[trees.count - 1].bare = true }
            if field == "locked" || field.hasPrefix("locked ") { trees[trees.count - 1].locked = true }
        }
        return trees
    }
}

/// What came of trying the merge.
struct GitMergeTry: Equatable, Sendable {
    enum Finding: Equatable, Sendable {
        /// It goes. The tree is what the files will be.
        case clean(tree: String)
        case conflicts([GitPath])
        /// Files in the worktree that no commit has.
        case uncommitted([GitPath])
        /// The person's own changes in the repository's folder, to files the merge would write.
        case inTheWay([GitPath])
        /// A chat is working in the repository's folder.
        case working
        /// Everything is there already. `squashed`: by what is in the files, not by the commits.
        case merged(squashed: Bool)
        /// It can't be tried, and why.
        case obstacle(String)
    }
    /// The worktree, and the repository's own folder.
    var from: GitPlace
    var into: GitPlace
    var branch: String
    var target: String
    /// The last commit of each at the try.
    var tip: String
    var base: String
    var commits = 0
    var files = 0
    var finding: Finding
    /// New files that look like secrets. They are in no commit, and stay in the worktree.
    var left: [GitPath] = []
    /// What the merge does to the files of the repository's folder.
    var writes: [GitTreeChange] = []

    static let old = "Merge Back needs git 2.38 or later."
    static func closed(_ name: String) -> String { "\(name) has no branch open. Open one there first." }
}

enum GitMergeEnd: Equatable, Sendable {
    /// `before`: where the branch was, short.
    case done(before: String)
    /// Something is not as it was at the try. Nothing was done, and this is the new try.
    case moved(GitMergeTry)
    /// The files did not go together after all: a merge driver of the repository's said so. All is as it was.
    case conflicts([GitPath])
    /// A hook said no. All is as it was.
    case refused(hook: String, output: [String])
    /// It did not work, and all is as it was.
    case failed(String)
    /// It did not work, and the folder could not be put back as it was. The words say what is where, and `command` brings
    /// the rest back in a terminal.
    case half(String, command: String?)
}

extension GitWork {
    /// What the chat is asked to do about a conflict: in its own worktree, where nothing of the person's can break.
    static func request(_ branch: String, _ target: String) -> String {
        "Merge the branch \(target) into \(branch), here in this folder. Where both changed the same lines, keep what both sides meant. "
            + "Then commit the merge. Don't push, and don't change \(target)."
    }

    func worktrees(_ place: GitPlace, passive: Bool = false) async throws(GitFault) -> [GitWorktree] {
        let listed = await ask(["worktree", "list", "--porcelain", "-z"], place, passive: passive)
        guard listed.ok else { throw GitFault(listed.fault("git could not list the worktrees.")) }
        return GitWorktree.read(listed.fields)
    }
    /// Whether everything `commit` stands on is in `other`.
    func has(_ other: String, _ commit: String, _ place: GitPlace, passive: Bool = false) async -> Bool {
        await ask(["merge-base", "--is-ancestor", commit, other], place, passive: passive).ok
    }

    // MARK: The try

    /// Tries to merge the worktree's branch into what the repository's folder has open. Nothing is changed: no file, no
    /// branch, no index, and no object is left behind.
    ///
    /// `working`: whether a chat is working in the folder with this path.
    func tryMerge(_ place: GitPlace, working: @Sendable (String) async -> Bool = { _ in false }) async throws(GitFault) -> GitMergeTry {
        let trees = try await worktrees(place)
        guard place.linked, let first = trees.first, !first.bare, let into = await self.place(first.path), !into.linked, into.common == place.common else {
            throw GitFault("This repository has no folder of its own to merge into.")
        }
        guard let target = first.branch else { throw GitFault(GitMergeTry.closed(into.name)) }
        let state = try await state(place, whole: true)
        guard let branch = state.branch else { throw GitFault(GitState.noBranch) }
        guard let tip = state.head, let base = await commit("refs/heads/" + target, into), await commit("HEAD", into) == base else {
            throw GitFault("There is no commit to merge yet.")
        }
        var tried = GitMergeTry(from: place, into: into, branch: branch, target: target, tip: tip, base: base, finding: .obstacle(""))
        let counted = await ask(["rev-list", "--count", base + ".." + tip], place)
        tried.commits = Int(counted.line) ?? 0
        let touched = await ask(["diff", "--name-only", "-z", "-M", "--no-ext-diff", "--no-textconv", base + "..." + tip, "--"], place)
        tried.files = touched.fields.count
        if await working(into.top) { tried.finding = .working; return tried }
        if let words = state.unfinished?.words { tried.finding = .obstacle(words); return tried }
        if let words = await unfinished(into)?.words { tried.finding = .obstacle(words); return tried }
        let open = state.changes.filter { !$0.aside }
        if !open.isEmpty { tried.finding = .uncommitted(open.map(\.path)); return tried }
        tried.left = state.changes.map(\.path)
        if await has(base, tip, place) { tried.finding = .merged(squashed: false); return tried }
        guard await atLeast(2, 38) != false else { tried.finding = .obstacle(GitMergeTry.old); return tried }

        guard let scratch = Self.scratch() else { throw GitFault(GitAnswer.unstarted) }
        defer { try? fm.removeItem(at: scratch) }
        switch await mergeTree(base, tip, place, scratch: scratch) {
        case .failure(let fault): throw fault
        case .success((_, let conflicts?)): tried.finding = .conflicts(conflicts)
        case .success((let tree, nil)):
            if await ask(["rev-parse", "--verify", "--quiet", base + "^{tree}"], place).line == tree {
                tried.finding = .merged(squashed: true)
                return tried
            }
            let compared = await ask(["diff-tree", "-r", "-z", "--no-renames", "--no-commit-id", base, tree], place, objects: scratch)
            guard compared.ok else { throw GitFault(compared.fault("git could not compare the branches.")) }
            let changes = GitTreeChange.read(compared.fields)
            tried.writes = changes
            let blocked = try await inTheWay(changes, tried)
            tried.finding = blocked.isEmpty ? .clean(tree: tree) : .inTheWay(blocked)
        }
        return tried
    }

    /// What a merge of two commits would be: its tree, and the files with conflicts, if any. The objects go to `scratch`.
    func mergeTree(_ base: String, _ tip: String, _ place: GitPlace, scratch: URL, passive: Bool = false) async -> Result<(tree: String, conflicts: [GitPath]?), GitFault> {
        // A merge driver is a program of the person's or the repository's, named by the files' attributes, as a filter is.
        let answer = await ask(["merge-tree", "--write-tree", "--name-only", "--no-messages", "-z", base, tip], place, files: true, passive: passive, objects: scratch)
        let fields = answer.fields
        guard answer.end == .exit(0) || answer.end == .exit(1), let tree = fields.first?.text, tree.count >= 40, tree.allSatisfy(\.isHexDigit) else {
            return .failure(GitFault(answer.fault("git could not try the merge.")))
        }
        return .success((tree, answer.ok ? nil : Array(Set(fields.dropFirst())).sorted()))
    }

    /// The person's own files in the repository's folder that the merge would write over, or that keep git from it.
    private func inTheWay(_ changes: [GitTreeChange], _ tried: GitMergeTry) async throws(GitFault) -> [GitPath] {
        let into = tried.into
        let listed = await ask(["status", "--porcelain=v2", "-z", "--untracked-files=no", "--ignore-submodules=dirty", "--no-renames"], into, files: true)
        guard listed.ok else { throw GitFault(listed.fault("git could not say what has changed.")) }
        let touched = Set(changes.map(\.path)), entries = GitEntry.read(listed.fields).entries
        var found = Set(entries.map(\.path).filter(touched.contains))
        // A merge commit is made from the index: git refuses while anything at all is staged. Moving a branch on is not.
        let joins = await ask(["config", "--get", "merge.ff"], into).line.lowercased() == "false"
        let forward = !joins ? await has(tried.tip, tried.base, into) : false
        if !forward { found.formUnion(entries.filter { $0.staged != "." }.map(\.path)) }
        // git writes over a file it was told to ignore without a word. A `.env` that the branch has and the folder too is
        // the person's until they say otherwise.
        let gone = changes.filter { $0.after == nil }
        let going = Set(gone.map(\.path))
        // On a disk that takes a.txt and A.txt for one, a file that only changes its case is there under its old name.
        let nodes = Set(gone.compactMap { GitMark.of(into.file($0.path))?.node })
        for change in changes where change.before == nil {
            if let parent = change.path.parents.first(where: { !going.contains($0) && Self.kind(into.file($0)).map { $0 != S_IFDIR } == true }) {
                found.insert(parent)
                continue
            }
            guard let mark = GitMark.of(into.file(change.path)) else { continue }
            if mark.mode & UInt32(S_IFMT) == UInt32(S_IFDIR) {
                if Self.holds(into.file(change.path), besides: { going.contains(GitPath(change.path.bytes + Array(("/" + $0).utf8))) }) { found.insert(change.path) }
            } else if !nodes.contains(mark.node) { found.insert(change.path) }
        }
        return found.sorted()
    }
    private static func kind(_ path: String) -> mode_t? {
        var info = stat()
        return lstat(path, &info) == 0 ? info.st_mode & S_IFMT : nil
    }
    /// Whether a folder has a file in it that `besides` does not name.
    private static func holds(_ folder: String, besides: (String) -> Bool) -> Bool {
        guard let files = fm.enumerator(atPath: folder) else { return true }
        for case let file as String in files where kind(folder + "/" + file) != S_IFDIR && !besides(file) { return true }
        return false
    }

    // MARK: The merge

    /// Merges what was tried. Only a try that came out clean goes, and only while everything is as it was then.
    ///
    /// `going`: stops it, also while a hook hangs. The folder is put back then as after any other merge that did not end.
    func merge(_ tried: GitMergeTry, going: GitRun? = nil, working: @Sendable (String) async -> Bool = { _ in false }) async -> GitMergeEnd {
        await GitQueue.shared.alone(tried.into) { await mergeAlone(tried, going, working: working) }
    }

    private func mergeAlone(_ tried: GitMergeTry, _ going: GitRun?, working: @Sendable (String) async -> Bool) async -> GitMergeEnd {
        let into = tried.into
        let now: GitMergeTry
        do { now = try await tryMerge(tried.from, working: working) } catch { return .failed(error.text) }
        guard now == tried, case .clean = tried.finding else { return .moved(now) }
        guard !fm.fileExists(atPath: into.data + "/index.lock") else { return .failed(Self.locked) }
        guard let before = await GitProof.of(into, self, writes: tried.writes), before.head == tried.base else { return .failed("git could not say what has changed.") }
        // Let go of last, after what it stands for is gone.
        var record: Int32 = -1
        defer { if record >= 0 { close(record) } }
        guard let scratch = Self.scratch(in: URL(fileURLWithPath: into.data)) else { return .failed("git's folder can't be written to.") }
        var stays = false
        defer { if !stays { try? fm.removeItem(at: scratch) } }
        let trace = scratch.appendingPathComponent("trace").path
        // When a merge can't write a file, git itself sets the whole folder back to the last commit and puts the person's
        // changes on again from a stash. On a full disk that second part fails, and their work is cut off or gone. So it
        // is kept here first; on the Mac's own disks a copy takes no room.
        guard let kept = GitKept(before, into, in: scratch) else { return .failed("Your own changes in \(into.name) could not be kept safe first. Nothing was merged.") }
        let began = Date()
        if await working(into.top) {
            var now = now
            now.finding = .working
            return .moved(now)
        }
        guard going?.stopped != true else { return .failed(GitAnswer.halted + " Nothing was merged.") }
        going?.follow(trace)
        // For the next start of the app, if it is stopped before this is over. See GitRecover.swift.
        guard let held = GitRecord(tried, before, kept).write(in: scratch) else { return .failed("git's folder can't be written to.") }
        record = held

        let settings = ["gc.auto=0", "maintenance.auto=false", "submodule.recurse=false", "rerere.enabled=false", "user.useConfigOnly=true",
                        "i18n.commitEncoding=utf-8"].flatMap { ["-c", $0] }
        // A branch's own options could turn this into another merge than the one that was tried.
        let options = ["GIT_CONFIG_COUNT": "1", "GIT_CONFIG_KEY_0": "branch.\(tried.target).mergeOptions", "GIT_CONFIG_VALUE_0": ""]
        var merging = self
        merging.patience = mergePatience ?? patience
        merging.going = going
        let made = await merging.run(["-C", into.top] + settings
                                + ["merge", "--no-edit", "--no-autostash", "--no-squash", "--commit", "--no-stat", "--no-overwrite-ignore", "-s", "ort",
                                   "-m", "Merge branch '\(tried.branch)'", tried.tip],
                             variables: options.merging(["GIT_TRACE2_EVENT": trace]) { $1 }, fenced: [into.top, into.common],
                             // Asked once more right before git starts: a shell can take a second to get there.
                             guarded: ("[ \"$(\"$git\" -C \"$1\" symbolic-ref -q HEAD)\" = \"$2\" ] && [ \"$(\"$git\" -C \"$1\" rev-parse -q --verify HEAD)\" = \"$3\" ]"
                                        + " && [ \"$(\"$git\" -C \"$1\" rev-parse -q --verify \"$4\")\" = \"$5\" ]",
                                       [into.top, "refs/heads/" + tried.target, tried.base, "refs/heads/" + tried.branch, tried.tip], scratch))
        if made.end == .exit(97) {
            do { return .moved(try await tryMerge(tried.from, working: working)) } catch { return .failed(error.text) }
        }
        let end: GitMergeEnd
        (end, stays) = await patient.settle(tried, made, before, kept, since: began, scratch)
        return end
    }

    /// Looks at what came of a merge, and takes it back if it did not come to its end. `later`: the next start of the app
    /// has to look again, and needs what was kept for that.
    private func settle(_ tried: GitMergeTry, _ made: GitAnswer, _ before: GitProof, _ kept: GitKept, since began: Date, _ scratch: URL) async -> (end: GitMergeEnd, later: Bool) {
        let into = tried.into, trace = scratch.appendingPathComponent("trace").path
        // What the branch says counts, not how git ended.
        var done = await merged(tried)
        for pause in pauses where done == nil {
            try? await Task.sleep(for: .seconds(pause))
            done = await merged(tried)
        }
        guard let done else { return (.half(Self.unsure(into), command: nil), true) }
        if done { return (.done(before: await short(tried.base, into)), false) }
        // Whose hook it was, and which files, is only there until it is taken back.
        let hook = made.end == .late ? GitTrace.running(trace) : GitTrace.refused(trace)
        let unmerged = await ask(["diff", "--name-only", "--diff-filter=U", "-z", "--no-ext-diff"], into).fields
        fm.createFile(atPath: scratch.appendingPathComponent(GitRecord.taking).path, contents: nil)
        let half = await takeBack(tried, to: before, kept)
        Self.sweep(into, since: began)
        if let half {
            // What could not be put back is not thrown away with the rest.
            let saved = half.later ? nil : kept.save(beside: into)
            return (.half(half.words + (saved.map { " A copy of your own changes is in \(shortened($0))." } ?? ""), command: half.command), half.later)
        }
        return (failed(made, hook: hook, unmerged: unmerged, into), false)
    }
    /// Why nothing was merged, where all is as it was.
    private func failed(_ made: GitAnswer, hook: String?, unmerged: [GitPath], _ into: GitPlace) -> GitMergeEnd {
        // Only a git that had to be killed leaves its lock. Whether another has it by now can't be told, so it stays.
        let lock = fm.fileExists(atPath: into.data + "/index.lock") ? " It left its lock behind: \(shortened(into.data))/index.lock. Delete it when no git is at work." : ""
        if made.end == .late { return .failed(made.unfinished(hook) + " Nothing was merged." + lock) }
        if !unmerged.isEmpty { return .conflicts(Array(Set(unmerged)).sorted()) }
        // git adds how to finish a merge that is no longer there.
        if let hook { return .refused(hook: hook, output: GitAnswer.lines(made.said).filter { !$0.hasPrefix("Not committing merge;") }) }
        let said = String(decoding: made.said, as: UTF8.self)
        if said.contains("Please tell me who you are") { return .failed(Self.nameless) }
        if fence(["git"], [into.top, into.common]) != ["git"], said.contains("failed to write commit object") { return .failed(Self.unsigned) }
        return .failed(made.fault("git did not merge, and did not say why."))
    }

    /// Whether the branch has the merge. Nil when git does not say: that is not a no.
    private func merged(_ tried: GitMergeTry) async -> Bool? {
        let head = await ask(["rev-parse", "--verify", "--quiet", "HEAD^{commit}"], tried.into)
        guard head.ok, !head.line.isEmpty else { return nil }
        if head.line == tried.base { return false }
        for commit in [tried.tip, tried.base] {
            switch await ask(["merge-base", "--is-ancestor", commit, head.line], tried.into).end {
            case .exit(0): continue
            case .exit(1): return false
            default: return nil
            }
        }
        return true
    }

    /// Takes a merge back that did not come to its end. Nil when the folder is as it was, else what is not, and the command
    /// that brings it back.
    ///
    /// It is tried again for some seconds: another git, such as an editor's, may hold a lock for a moment.
    private func takeBack(_ tried: GitMergeTry, to before: GitProof, _ kept: GitKept) async -> GitHalf? {
        let into = tried.into
        var now = await takeBack(tried, to: before, kept, again: false)
        for pause in pauses {
            if let now, await stands(now, as: before, kept, tried) { return nil }
            // What git has said three times is so. Only an answer that does not come is waited for longer.
            if pause > 2, now != nil { break }
            try? await Task.sleep(for: .seconds(pause))
            now = await takeBack(tried, to: before, kept, again: true)
        }
        guard let now else { return GitHalf(words: Self.unsure(into), later: true) }
        return await half(tried, before, now, kept)
    }
    /// One go at it, and how the folder stands after it.
    private func takeBack(_ tried: GitMergeTry, to before: GitProof, _ kept: GitKept, again: Bool) async -> GitProof? {
        let into = tried.into
        // Only a merge of this very commit is ours to take back.
        if await commit("MERGE_HEAD", into) == tried.tip {
            _ = await run(["-C", into.top, "-c", "core.hooksPath=/dev/null", "-c", "submodule.recurse=false", "merge", "--abort"], fenced: [into.top, into.common])
        }
        await restore(before.beside, into)
        guard let now = await GitProof.of(into, self, writes: tried.writes), !(await stands(now, as: before, kept, tried)),
              // git was stopped while it wrote the files, or could not write one: there is no merge to take back, and some of
              // the files are new already. Which ones the merge writes is known from the try, and that none of them had
              // changes of the person's.
              now.head == before.head, now.branch == before.branch, await object("MERGE_HEAD", into) == .some(nil) else {
            return await GitProof.of(into, self, writes: tried.writes)
        }
        for change in tried.writes where change.before == nil { await discard(change, before.folders, into) }
        // A file that the person had deleted, and git put there again.
        for path in kept.gone { await discard(path, of: tried.base, before.folders, into) }
        // git takes a folder away with the last file in it, and the person had left it.
        for (path, mode) in before.folders.sorted(by: { $0.key < $1.key }) { Self.make(path, mode, into) }
        if now.index != before.index { kept.putIndexBack(into) }
        // The files come from the index as it was, by way of the copy: a git that was killed may have left its lock on the
        // index itself.
        // The person may have gone on with one of them while git was at it. What they wrote is not git's, and stays.
        let changed = Set(now.different(from: before))
        let list = await written(tried.writes.filter { $0.before != nil && changed.contains($0.path) }, into)
        if !list.isEmpty {
            _ = await run(["-C", into.top, "-c", "core.hooksPath=/dev/null", "checkout-index", "--force", "--quiet", "-z", "--stdin"],
                          variables: ["GIT_INDEX_FILE": kept.index.path], input: Data(list.flatMap { $0.path.bytes + [0] }), fenced: [into.top, into.common])
        }
        // Only what git made of the person's own files is written over: they may have gone on with one while a hook ran.
        var broken: Set<GitPath> = []
        for path in kept.files.keys where !kept.same(path, into) { if await cut(path, kept, tried.base, into) { broken.insert(path) } }
        kept.putFilesBack(into, only: broken)
        return await GitProof.of(into, self, writes: tried.writes)
    }
    /// The files in which only git has written: gone, or the beginning of what the merge or the last commit has of them.
    private func written(_ changes: [GitTreeChange], _ into: GitPlace) async -> [GitTreeChange] {
        var ours: [GitTreeChange] = [], rest: [GitTreeChange] = []
        for change in changes {
            var known = Self.contents(into.file(change.path)) == nil
            for file in [change.after, change.before].compactMap(\.self) where !known { known = await holds(file, change.path, into, filters: false) == true }
            if known { ours.append(change) } else { rest.append(change) }
        }
        // A filter may be what git hung in. The first that doesn't answer is the last that is asked: what it would have known
        // stays, and is told.
        var brief = self
        brief.patience = .seconds(20)
        for change in rest {
            for file in [change.after, change.before].compactMap(\.self) {
                guard let known = await brief.holds(file, change.path, into, filters: true) else { return ours }
                if known {
                    ours.append(change)
                    break
                }
            }
        }
        return ours
    }
    /// Whether nothing of the merge is left: all of git's own is as it was, and so is every file that git could have
    /// touched. What the person has written meanwhile is theirs, and stays.
    private func stands(_ now: GitProof, as before: GitProof, _ kept: GitKept, _ tried: GitMergeTry) async -> Bool {
        guard now.branch == before.branch, now.head == before.head, now.beside == before.beside, now.index == before.index else { return false }
        let writes = Set(tried.writes.map(\.path)).union(kept.gone), within = Set(writes.flatMap(\.parents)).union(before.folders.keys)
        guard now.folders.filter({ within.contains($0.key) }) == before.folders else { return false }
        if now.status != before.status, !writes.isDisjoint(with: now.different(from: before)) { return false }
        for (path, mark) in before.marks where now.marks[path] != mark && !kept.same(path, tried.into) {
            if await cut(path, kept, tried.base, tried.into) { return false }
        }
        return true
    }
    /// A word for a shell, in quotes only where it needs them.
    static func quoted(_ word: String) -> String {
        word.unicodeScalars.allSatisfy { $0.properties.isAlphabetic || "0123456789_@%+=:,./-".unicodeScalars.contains($0) } ? word : "'" + word.replacingOccurrences(of: "'", with: #"'\''"#) + "'"
    }
    /// What the person is told when it could not be put back, and what they can do about it.
    private func half(_ tried: GitMergeTry, _ before: GitProof, _ now: GitProof, _ kept: GitKept) async -> GitHalf {
        let into = tried.into, at = await short(tried.base, into), target = GitPath.shown(tried.target)
        let writes = Dictionary(tried.writes.map { ($0.path, $0) }) { first, _ in first }
        // An open merge has all its files staged: the ones that keep it from being taken back are changed besides.
        let open = await commit("MERGE_HEAD", into) == tried.tip
        var new: [GitPath] = [], old: [GitPath] = [], own: [GitPath] = []
        if open {
            old = GitEntry.read(now.status.split(separator: 0).map { GitPath($0) }).entries.filter { $0.unstaged != "." && writes[$0.path] != nil }.map(\.path)
        } else {
            // By what is in the folder, not by what is staged, which may be the merge's still.
            let changed = await ask(["diff", "--name-only", "-z", "--no-ext-diff", "--no-renames"], into, files: true, index: kept.index.path)
            old = (changed.ok ? changed.fields : now.different(from: before)).filter { writes[$0]?.before != nil }
            new = tried.writes.filter { $0.before == nil && Self.changed(into.file($0.path)) != nil }.map(\.path)
            own = kept.gone.filter { Self.changed(into.file($0)) != nil }
            for path in before.marks.keys where !kept.same(path, into) { if await cut(path, kept, tried.base, into) { own.append(path) } }
        }
        let files = (new + old + own).sorted()
        func list(_ files: [GitPath]) -> String {
            let shown = files.sorted().prefix(6).map(\.shown)
            return files.count > 6 ? shown.joined(separator: ", ") + " and \(files.count - 6) more" : ChatRevert.list(shown)
        }
        func git(_ words: [String]) -> String { (["git", "-C", into.top] + words).map(Self.quoted).joined(separator: " ") }
        var half = GitHalf(words: "git stopped half way, and \(GitPath.shown(into.name)) could not be put back as it was" + (files.isEmpty ? "." : ": look at \(list(files))."))
        guard now.head == before.head, now.branch == before.branch else {
            half.words += " \(target) was at \(at), and has gone on since."
            return half
        }
        half.words += " \(target) has not moved: it is at \(at)."
        let lock = into.data + "/index.lock"
        if fm.fileExists(atPath: lock) { half.words += " git left its lock behind: delete \(shortened(lock)) first, when no git is at work." }
        if open {
            half.words += " The merge is still open there. This ends it\(files.isEmpty ? "" : ", once what you changed there is out of the way"):"
            half.command = git(["merge", "--abort"])
            return half
        }
        // One that is as git wrote it is gone by now, so the person has written in it, or it can't be deleted.
        if !new.isEmpty { half.words += " \(list(new)) \(new.count == 1 ? "was" : "were") not there before: delete \(new.count == 1 ? "it if you don't need it" : "them if you don't need them")." }
        let staged = now.index != before.index, back = "brings \(list(old)) back, without what was changed in \(old.count == 1 ? "it" : "them") since"
        if staged, old.isEmpty {
            half.words += " What is staged is not as it was. This takes all of it back out, and changes no file:"
        } else if !old.isEmpty {
            half.words += staged ? " What is staged is not as it was. This takes all of it back out, and \(back):" : " This \(back):"
        } else if files.isEmpty {
            half.words += " Your files and what is staged are as they were. Only ORIG_HEAD, git's note of where a branch was before, is another."
            half.later = true
        }
        let commands = (staged ? [git(["reset"])] : []) + (old.isEmpty ? [] : [git(["restore", "--source=" + at, "--"] + old.sorted().map(\.text))])
        if !commands.isEmpty { half.command = commands.joined(separator: " && ") }
        return half
    }
    private static func unsure(_ place: GitPlace) -> String {
        "The merge did not come to its end, and git could not say how \(place.name) stands now. Shellstar looks again when you next open it."
    }
    /// Takes away a file that the merge had begun to write. It was not there before the merge; what is in it now has to
    /// be the branch's, or the beginning of it, else it stays.
    func discard(_ change: GitTreeChange, _ folders: [GitPath: mode_t], _ into: GitPlace) async {
        guard let after = change.after, await holds(after, change.path, into) else { return }
        try? fm.removeItem(atPath: into.file(change.path))
        for parent in change.path.parents.reversed() where folders[parent] == nil {
            // Not one with something in it.
            guard rmdir(into.file(parent)) == 0 else { break }
        }
    }
    /// The same for a file that a commit has and the person had deleted.
    func discard(_ path: GitPath, of commit: String, _ folders: [GitPath: mode_t], _ into: GitPlace) async {
        let blob = await ask(["rev-parse", "--verify", "--quiet", commit + ":" + path.text], into)
        guard blob.ok, !blob.line.isEmpty else { return }
        await discard(GitTreeChange(path: path, after: GitFile(mode: "100644", object: blob.line)), folders, into)
    }
    /// Whether a file on the disk is what git has of it, as far as it was written, or `whole`. A filter is only asked
    /// where the object alone does not say it: it may be what git was stopped at.
    func holds(_ file: GitFile, _ path: GitPath, _ into: GitPlace, whole: Bool = false) async -> Bool {
        if await holds(file, path, into, whole: whole, filters: false) == true { return true }
        return await holds(file, path, into, whole: whole, filters: true) == true
    }
    /// The same of the object as it is, or as the project's `filters` make a file of it. Nil when git does not say.
    private func holds(_ file: GitFile, _ path: GitPath, _ into: GitPlace, whole: Bool = false, filters: Bool) async -> Bool? {
        guard let written = Self.contents(into.file(path)) else { return false }
        if !whole, written.isEmpty { return true }
        if filters, file.mode == "120000" { return false }
        let object = filters ? await ask(["cat-file", "--filters", "--path=" + path.text, file.object], into, files: true)
            : await ask(["cat-file", "blob", file.object], into)
        guard object.ok else { return object.end == .late ? nil : false }
        return whole ? object.output == written : object.output.starts(with: written)
    }
    /// What is in a file, or where a link leads. Nil for a folder, and where there is nothing.
    static func contents(_ path: String) -> Data? {
        switch kind(path) {
        case S_IFLNK: (try? fm.destinationOfSymbolicLink(atPath: path)).map { Data($0.utf8) }
        case S_IFREG: try? Data(contentsOf: URL(fileURLWithPath: path), options: .mappedIfSafe)
        default: nil
        }
    }
    /// Makes a folder again that was there.
    static func make(_ path: GitPath, _ mode: mode_t, _ into: GitPlace) {
        guard kind(into.file(path)) == nil else { return }
        try? fm.createDirectory(atPath: into.file(path), withIntermediateDirectories: false, attributes: [.posixPermissions: mode])
    }
    /// The names git keeps beside the branches as they were: the person may count on `ORIG_HEAD` to go back to.
    func restore(_ marks: [String: String], _ place: GitPlace, _ names: [String] = GitProof.names) async {
        for name in names {
            guard let now = await object(name, place), now != marks[name] else { continue }
            _ = await ask(["update-ref"] + (marks[name].map { [name, $0] } ?? ["-d", name]), place)
        }
    }
    /// What a name stands for, or that it is not there. Nil when git does not say.
    fileprivate func object(_ name: String, _ place: GitPlace) async -> String?? {
        let answer = await ask(["rev-parse", "--verify", "--quiet", name], place)
        guard answer.told else { return nil }
        return .some(answer.ok && !answer.line.isEmpty ? answer.line : nil)
    }
}

/// A folder that could not be put back: what is where, what brings the rest back in a terminal, and whether the next start
/// of the app looks at it again.
private struct GitHalf {
    var words: String
    var command: String?
    var later = false
}

/// How a folder stood, so that afterwards it can be proved to stand the same: the branch and its commit, every entry of
/// the index, what has changed, and the files that have, by their dates.
struct GitProof: Equatable, Sendable {
    let branch: String
    let head: String?
    /// What `ORIG_HEAD` and `AUTO_MERGE` stood for.
    let beside: [String: String]
    let index: Data
    let status: Data
    let marks: [GitPath: GitMark]
    /// The folders the merge writes in, and those of files that the person deleted, as far as they are there.
    let folders: [GitPath: mode_t]
    static let names = ["ORIG_HEAD", "AUTO_MERGE"]

    static func of(_ place: GitPlace, _ work: GitWork, writes: [GitTreeChange] = []) async -> GitProof? {
        let branch = await work.ask(["symbolic-ref", "-q", "HEAD"], place), index = await work.ask(["ls-files", "--stage", "-v", "-z"], place)
        let status = await work.ask(["status", "--porcelain=v2", "-z", "--untracked-files=all", "--ignore-submodules=dirty", "--no-renames"], place, files: true)
        guard index.ok, status.ok else { return nil }
        var marks: [GitPath: GitMark] = [:], beside: [String: String] = [:]
        // A question without an answer is not a name that is not there.
        guard branch.told, let head = await work.object("HEAD^{commit}", place) else { return nil }
        for name in names {
            guard let known = await work.object(name, place) else { return nil }
            beside[name] = known
        }
        let paths = GitEntry.read(status.fields).entries.map(\.path)
        for path in paths { marks[path] = GitMark.of(place.file(path)) }
        var folders: [GitPath: mode_t] = [:]
        for path in Set((writes.map(\.path) + paths).flatMap(\.parents)) {
            if let mark = GitMark.of(place.file(path)), mark.mode & UInt32(S_IFMT) == UInt32(S_IFDIR) { folders[path] = mode_t(mark.mode) & 0o7777 }
        }
        return GitProof(branch: branch.line, head: head, beside: beside,
                        index: index.output, status: status.output, marks: marks, folders: folders)
    }
    /// The files that are not as they were.
    func different(from before: GitProof) -> [GitPath] {
        func paths(_ proof: GitProof) -> Set<GitPath> { Set(GitEntry.read(proof.status.split(separator: 0).map { GitPath($0) }).entries.map(\.path)) }
        return Array(paths(self).symmetricDifference(paths(before)).union(marks.filter { before.marks[$0.key] != $0.value }.keys)).sorted()
    }
}

/// The person's own changes and their index, kept while a merge goes on. In git's own folder, so that a copy is made on
/// the same disk.
struct GitKept: Sendable {
    let index: URL
    let files: [GitPath: URL]
    /// What git has and the person had deleted.
    let gone: [GitPath]

    init(index: URL, files: [GitPath: URL], gone: [GitPath]) { (self.index, self.files, self.gone) = (index, files, gone) }
    /// Nil when not all of it could be copied. Then there must be no merge.
    init?(_ proof: GitProof, _ place: GitPlace, in folder: URL) {
        let own = folder.appendingPathComponent("yours")
        index = folder.appendingPathComponent("index")
        var files: [GitPath: URL] = [:], gone: [GitPath] = []
        do {
            try fm.createDirectory(at: own, withIntermediateDirectories: false)
            try fm.copyItem(atPath: place.data + "/index", toPath: index.path)
            // What git does not know it leaves alone; what it does know and has changed is what it would write.
            for entry in GitEntry.read(proof.status.split(separator: 0).map { GitPath($0) }).entries where entry.kind == .tracked {
                guard let mark = proof.marks[entry.path] else { gone.append(entry.path); continue }
                guard mark.mode & UInt32(S_IFMT) != UInt32(S_IFDIR) else { continue }
                let copy = own.appendingPathComponent("\(files.count)")
                try fm.copyItem(atPath: place.file(entry.path), toPath: copy.path)
                files[entry.path] = copy
            }
        } catch { return nil }
        self.files = files
        self.gone = gone
        // Nothing was written while it was copied.
        guard files.allSatisfy({ GitMark.of(place.file($0.key)) == proof.marks[$0.key] }) else { return nil }
    }
    /// Whether a file is what it was: the same bytes and the same mode.
    func same(_ path: GitPath, _ place: GitPlace) -> Bool {
        guard let copy = files[path], let was = GitMark.of(copy.path), let now = GitMark.of(place.file(path)), was.mode == now.mode else { return false }
        if was.mode & UInt32(S_IFMT) == UInt32(S_IFLNK) {
            return (try? fm.destinationOfSymbolicLink(atPath: copy.path)) == (try? fm.destinationOfSymbolicLink(atPath: place.file(path)))
        }
        return was.size == now.size && fm.contentsEqual(atPath: copy.path, andPath: place.file(path))
    }
    /// Writes back the files that are not what they were. Each comes whole or not at all.
    func putFilesBack(_ place: GitPlace, only: Set<GitPath>? = nil) {
        for (path, copy) in files where only?.contains(path) != false && !same(path, place) {
            let file = place.file(path), next = file + ".shellstar-" + UUID().uuidString
            try? FileMask.makeFolder(URL(fileURLWithPath: (file as NSString).deletingLastPathComponent))
            guard (try? fm.copyItem(atPath: copy.path, toPath: next)) != nil else { continue }
            if rename(next, file) != 0 { try? fm.removeItem(atPath: next) }
        }
    }
    /// Puts the index back as git itself does: under its lock, and all at once. Not while another git has the lock.
    func putIndexBack(_ place: GitPlace) {
        let lock = place.data + "/index.lock"
        let descriptor = open(lock, O_WRONLY | O_CREAT | O_EXCL, 0o644)
        guard descriptor >= 0 else { return }
        let handle = FileHandle(fileDescriptor: descriptor, closeOnDealloc: true)
        // The copy has the permissions that the index had.
        var was = stat()
        if stat(index.path, &was) == 0 { fchmod(descriptor, was.st_mode & 0o777) }
        guard let data = fm.contents(atPath: index.path), (try? handle.write(contentsOf: data)) != nil, (try? handle.close()) != nil,
              rename(lock, place.data + "/index") == 0 else {
            unlink(lock)
            return
        }
    }
    /// Puts the copies where the person finds them, when they could not all be put back. Gives the folder.
    func save(beside place: GitPlace, only: Set<GitPath>? = nil) -> String? {
        let lost = files.filter { only?.contains($0.key) != false && !same($0.key, place) }
        guard !lost.isEmpty else { return nil }
        let folder = place.data + "/shellstar-kept-" + UUID().uuidString
        for (path, copy) in lost {
            let target = folder + "/" + path.text
            try? fm.createDirectory(atPath: (target as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
            try? fm.moveItem(atPath: copy.path, toPath: target)
        }
        return folder
    }
}
