import Foundation

// A merge that the app itself was stopped in: it crashed, was ended by force, or the Mac lost its power. git may have gone
// on and come to its end alone, may have stopped half way, or may have set the folder back and not put the person's own
// changes on again. Nobody was there to take that back, so the next start does.
//
// Before git starts, the merge writes down what it is about to do (`GitRecord`), beside the copies of the person's own
// changes (`GitKept`), and holds a lock on that file. The system lets the lock go however the app ends, so a record that
// can be locked is one whose app is gone.
//
// The next start puts back only what is plainly git's: the beginning of what stood there, or what a commit has of it, and
// not written since. Any other file of the person's that is not what it was stays as it is, and the copy is kept where
// they can find it: they may have gone on with a file that git had cut. Whatever was done is said.

/// What a merge writes down before git starts.
struct GitRecord: Codable, Sendable {
    struct Folder: Codable { var path: GitPath, mode: UInt16 }
    struct Copy: Codable { var path: GitPath, name: String }

    var branch: String, target: String, tip: String, base: String
    /// What `HEAD` led to, and what stood beside the branches.
    var head: String
    var beside: [String: String]
    /// The entries of the index, as git lists them.
    var index: Data
    var folders: [Folder]
    var files: [Copy]
    var gone: [GitPath]
    var writes: [GitTreeChange]

    /// The files beside it: git's number, the one whose date is when git was over, and the one that says that the app had
    /// begun to take the merge back.
    static let name = "merge", process = "git", over = "over", taking = "taking"

    init(_ tried: GitMergeTry, _ before: GitProof, _ kept: GitKept) {
        (branch, target, tip, base) = (tried.branch, tried.target, tried.tip, tried.base)
        (head, beside, index) = (before.branch, before.beside, before.index)
        folders = before.folders.map { Folder(path: $0.key, mode: UInt16($0.value)) }
        files = kept.files.map { Copy(path: $0.key, name: $0.value.lastPathComponent) }
        gone = kept.gone
        writes = tried.writes
    }

    /// Writes it whole, to the disk itself, and gives back the lock on it: close it when the merge is over. Nil when it
    /// can't be written. Then there must be no merge.
    func write(in folder: URL) -> Int32? {
        let encoder = PropertyListEncoder()
        encoder.outputFormat = .binary
        let next = folder.appendingPathComponent(Self.name + ".new").path
        guard let data = try? encoder.encode(self), fm.createFile(atPath: folder.appendingPathComponent(Self.over).path, contents: nil),
              (try? fm.setAttributes([.modificationDate: Date(timeIntervalSince1970: 0)], ofItemAtPath: folder.appendingPathComponent(Self.over).path)) != nil else { return nil }
        let descriptor = open(next, O_RDWR | O_CREAT | O_EXCL | O_CLOEXEC, 0o600)
        guard descriptor >= 0 else { return nil }
        let handle = FileHandle(fileDescriptor: descriptor, closeOnDealloc: false)
        guard flock(descriptor, LOCK_EX | LOCK_NB) == 0, (try? handle.write(contentsOf: data)) != nil,
              fcntl(descriptor, F_FULLFSYNC) == 0 || fsync(descriptor) == 0,
              rename(next, folder.appendingPathComponent(Self.name).path) == 0 else {
            close(descriptor)
            return nil
        }
        return descriptor
    }
}

extension GitPath: Codable {
    init(from decoder: any Decoder) throws { bytes = Array(try decoder.singleValueContainer().decode(Data.self)) }
    func encode(to encoder: any Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(Data(bytes))
    }
}

/// What was done at a start about a merge that the app was stopped in, for the person.
struct GitRecovery: Equatable, Sendable {
    var shop: String
    var branch: String
    var target: String
    /// The person's own files that are whole again.
    var back: [GitPath] = []
    /// What may be damaged and was changed since, so that it was left alone.
    var left: [GitPath] = []
    /// The folder with the copies of those.
    var copies: String?
    /// git's lock, which is in the way of putting anything back.
    var lock: String?
    /// How it stands could not be told.
    var unsure = false
    /// The branch has gone on since, so what is in it is not for the app to say.
    var moved = false

    var title: String {
        if lock != nil || unsure || !left.isEmpty { return "A merge did not come to its end" }
        return back.isEmpty ? "A merge was taken back" : "Your changes are back"
    }
    var text: String {
        let shop = GitPath.shown(shop)
        var parts = ["Shellstar was stopped while it merged \(GitPath.shown(branch)) into \(GitPath.shown(target)) in \(shop)."]
        if let lock { parts.append("git left its lock behind: \(shortened(lock)). Delete it when no git is at work, and choose Look Again on the project's page.") }
        if !back.isEmpty { parts.append("git had not put your own changes to \(MergeSheet.names(back)) back whole. They are as they were again.") }
        if unsure { parts.append("git could not say how \(shop) stands now. Look at it in the terminal.") }
        if lock == nil, !unsure {
            if !left.isEmpty {
                parts.append("\(MergeSheet.names(left)) changed since, so \(left.count == 1 ? "it was" : "they were") left alone."
                             + (copies.map { " A copy of your own changes is in \(shortened($0))." } ?? ""))
            }
            if !moved { parts.append(back.isEmpty && left.isEmpty ? "Nothing was merged, and \(shop) is as it was." : "Nothing was merged.") }
        }
        return parts.joined(separator: " ")
    }
}

/// A merge from before the app was stopped that is not settled: git is at it still, or it could not be taken back yet.
/// Until it is, nothing else is done in that repository.
struct GitPending: Equatable, Sendable {
    let shop: String, branch: String, target: String
    /// The hook of the repository's that git is at.
    var hook: String?
    /// When git is stopped, if it is not done by then.
    var until: Date?
    /// Stops it now. Nil when git is no longer at it: then it can be looked at again.
    var run: GitRun?
    /// What the person can do about it in a terminal, once git is no longer at it.
    var command: String?
    var lock = false

    static let reason = "A merge from before is not settled yet."
    var words: String {
        let what = "\(GitPath.shown(branch)) into \(GitPath.shown(target)) in \(GitPath.shown(shop))"
        if let until {
            return "git is still merging \(what), from before Shellstar was closed." + (hook.map { " The repository's \($0) hook is running." } ?? "")
                + " If it is not done by \(until.formatted(date: .omitted, time: .shortened)), it is stopped and taken back."
        }
        return "The merge of \(what) is not taken back yet. " + (lock ? "git left its lock behind. This deletes it, when no git is at work:" : "git could not say how \(GitPath.shown(shop)) stands. This asks it:")
    }

    init(shop: String, branch: String, target: String, hook: String?, until: Date, run: GitRun) {
        (self.shop, self.branch, self.target, self.hook, self.until, self.run) = (shop, branch, target, hook, until, run)
    }
    /// What is left to do after a merge was looked at. Nil when it is settled. `top`: the folder it went into.
    init?(_ told: GitRecovery, top: String) {
        guard told.lock != nil || told.unsure else { return nil }
        (shop, branch, target, lock) = (told.shop, told.branch, told.target, told.lock != nil)
        command = told.lock.map { "rm " + GitWork.quoted($0) } ?? "git -C \(GitWork.quoted(top)) status"
    }
}

extension GitWork {
    /// When this Mac started: nothing that was written before has a program at work on it any more.
    static let started: Date = {
        var time = timeval(), size = MemoryLayout<timeval>.stride
        guard sysctlbyname("kern.boottime", &time, &size, nil, 0) == 0 else { return .distantPast }
        return Date(timeIntervalSince1970: Double(time.tv_sec) + Double(time.tv_usec) / 1_000_000)
    }()

    /// Looks in a project's repository for a merge that the app was stopped in, and takes back what is left of it. Cheap
    /// where there is none: one folder's names. What a commit left behind is thrown away after a day.
    ///
    /// `slack`: how long after git's own word that it ended something still counts as git's. A git that is at work still has
    /// `given` seconds from its beginning, as it had from the app that began it, and at least `grace` from now. Then it is
    /// stopped. `pending` hears of it while it is waited for, and of the hook it is at.
    @concurrent func recover(_ folder: String, booted: Date = GitWork.started, slack: TimeInterval = 2, given: TimeInterval = 180, grace: TimeInterval = 20,
                             pending: @Sendable (GitPending) async -> Void = { _ in }) async -> [GitRecovery] {
        guard let place = GitPlace.of(folder) else { return [] }
        var told: [GitRecovery] = []
        for data in Set([place.common, place.data]) {
            for name in (try? fm.contentsOfDirectory(atPath: data)) ?? [] where name.hasPrefix("shellstar-") && UUID(uuidString: String(name.dropFirst(10))) != nil {
                let left = URL(fileURLWithPath: data).appendingPathComponent(name)
                if let one = await recover(left, of: place, booted: booted, slack: slack, given: given, grace: grace, pending: pending) { told.append(one) }
            }
        }
        return told
    }

    private func recover(_ left: URL, of place: GitPlace, booted: Date, slack: TimeInterval, given: TimeInterval, grace: TimeInterval,
                         pending: @Sendable (GitPending) async -> Void) async -> GitRecovery? {
        func path(_ name: String) -> String { left.appendingPathComponent(name).path }
        let descriptor = open(path(GitRecord.name), O_RDWR | O_CLOEXEC)
        guard descriptor >= 0 else {
            // git never started on a merge here: a commit's own index, its message, its list of files.
            let known: Set = ["index", "index.lock", "trace", "paths", "message", "yours", GitRecord.over, GitRecord.name + ".new"]
            if let made = (try? fm.attributesOfItem(atPath: left.path))?[.modificationDate] as? Date, made < Date(timeIntervalSinceNow: -86_400),
               let names = try? fm.contentsOfDirectory(atPath: left.path), known.isSuperset(of: names) { try? fm.removeItem(at: left) }
            return nil
        }
        defer { close(descriptor) }
        // Another copy of the app is at it, or this one.
        guard flock(descriptor, LOCK_EX | LOCK_NB) == 0 else { return nil }
        guard let data = fm.contents(atPath: path(GitRecord.name)), let record = try? PropertyListDecoder().decode(GitRecord.self, from: data) else { return nil }
        // git is a program of its own, and may be at work still, or about to begin: a shell can take its time. It is let
        // come to its end, but not for ever: a hook can hang.
        let begun = Self.changed(path(GitRecord.name)) ?? .distantPast, asked = Date(), until = max(begun + given, asked + grace)
        let run = GitRun(), shop = ((place.common as NSString).deletingLastPathComponent as NSString).lastPathComponent
        run.follow(path("trace"))
        var shown: GitPending?
        while true {
            let git = working(path(GitRecord.process))
            guard git.map({ $0 != nil }) ?? (begun > booted && Date().timeIntervalSince(begun) < 300) else { break }
            if let git = git ?? nil, run.stopped || Date() > until {
                await Self.stop(git, with: [git])
                // Nothing ends it, so nothing in this folder can be touched.
                if working(path(GitRecord.process)) ?? nil != nil { return GitRecovery(shop: shop, branch: record.branch, target: record.target, unsure: true) }
                continue
            }
            // One that is about to be done is not worth a word.
            if Date().timeIntervalSince(asked) > 1 {
                let now = GitPending(shop: shop, branch: record.branch, target: record.target, hook: await run.hook(), until: until, run: run)
                if now != shown { await pending(now) }
                shown = now
            }
            guard (try? await Task.sleep(for: .milliseconds(200))) != nil else { return nil }
        }
        guard let first = try? await worktrees(place).first, let into = await self.place(first.path), !into.linked, into.common == place.common else { return nil }
        return await GitQueue.shared.alone(into) { await takeBack(record, left, into, begun: begun, booted: booted, slack: slack) }
    }
    /// The git with the number in this file, if it is still there. A program that got the number later began later. Nil
    /// while there is no number: the file is there for a moment before what is in it.
    private func working(_ file: String) -> ProcessEntry?? {
        guard let text = try? String(contentsOfFile: file, encoding: .utf8), let pid = pid_t(text.trimmingCharacters(in: .whitespacesAndNewlines)) else { return nil }
        guard let written = Self.changed(file), let entry = ProcessTree.entry(pid), !entry.zombie,
              Double(entry.started) / 1_000_000 <= written.timeIntervalSince1970 + 0.01 else { return .some(nil) }
        return entry
    }

    private func takeBack(_ record: GitRecord, _ left: URL, _ into: GitPlace, begun: Date, booted: Date, slack: TimeInterval) async -> GitRecovery? {
        func path(_ name: String) -> String { left.appendingPathComponent(name).path }
        var told = GitRecovery(shop: into.name, branch: record.branch, target: record.target)
        let own = left.appendingPathComponent("yours")
        let kept = GitKept(index: left.appendingPathComponent("index"), files: Dictionary(record.files.map { ($0.path, own.appendingPathComponent($0.name)) }) { first, _ in first }, gone: record.gone)
        /// The person's own files that are not what they were, whoever changed them.
        func other() -> [GitPath] { record.files.map(\.path).sorted().filter { !kept.same($0, into) } }
        /// Leaves them as they are, with the copies where the person can find them.
        func leave(_ files: [GitPath]) -> GitRecovery? {
            told.left = files
            if !files.isEmpty { told.copies = kept.save(beside: into, only: Set(files)) }
            try? fm.removeItem(at: left)
            return files.isEmpty ? nil : told
        }

        guard let head = await commit("HEAD", into), let now = await GitProof.of(into, self, writes: record.writes) else {
            told.unsure = true
            return told
        }
        // git came to its end without the app, and all went well.
        let code = GitTrace.ended(path("trace"))
        if code == 0 { return leave([]) }
        // The person has gone on from here themselves.
        if head != record.base || now.branch != record.head {
            told.moved = true
            return leave(other())
        }

        // Until when what was written is git's own. Its end is noted; where there was no one left to note it, it is at most the
        // three minutes that a merge is given, and never past the start of this Mac.
        let trace = Self.changed(path("trace")), taking = Self.changed(path(GitRecord.taking))
        guard let last = [trace, taking, Self.changed(path(GitRecord.process))].compactMap(\.self).max() else { return leave(other()) }
        let noted = (try? fm.attributesOfItem(atPath: path(GitRecord.over)))?[.modificationDate] as? Date, over = noted.flatMap { $0 > begun ? $0 : nil }
        let end = taking == nil && over != nil ? over! + slack : min(last + 180, booted > last ? booted : .distantFuture)
        /// Whether a file, or what took it away, is later than that.
        func newer(_ file: String) -> Bool {
            var path = file
            while Self.changed(path) == nil, path != into.top, path.count > 1 { path = (path as NSString).deletingLastPathComponent }
            return Self.changed(path).map { $0 > end } ?? true
        }
        // Asked of all of them before anything is touched: what is put back changes the dates of the folders it is in.
        let folders = Dictionary(record.folders.map { ($0.path, mode_t($0.mode)) }) { first, _ in first }
        let late = Set((record.writes.map(\.path) + record.gone + record.files.map(\.path) + folders.keys).filter { newer(into.file($0)) })
        let names = GitProof.names.filter { !newer(into.data + "/" + $0) }

        let index = into.data + "/index", lock = index + ".lock"
        if let locked = Self.changed(lock) {
            // The Mac has started since, so whoever had it is gone; and it is from the time of the merge.
            if locked < booted, locked <= end { unlink(lock) } else {
                told.lock = lock
                return told
            }
        }
        let known = Set(GitEntry.read(now.status.split(separator: 0).map { GitPath($0) }).entries.map(\.path))
        let untouched = now.index == record.index && now.beside == record.beside && record.files.allSatisfy { kept.same($0.path, into) }
            && !record.gone.contains { Self.changed(into.file($0)) != nil } && known.isDisjoint(with: record.writes.map(\.path))
        if untouched, await commit("MERGE_HEAD", into) == nil {
            try? fm.removeItem(at: left)
            return nil
        }
        // Someone has staged something since: they are at it themselves.
        if now.index != record.index, newer(index) { return leave(other()) }

        if await commit("MERGE_HEAD", into) == record.tip {
            _ = await run(["-C", into.top, "-c", "core.hooksPath=/dev/null", "-c", "submodule.recurse=false", "merge", "--abort"], fenced: [into.top, into.common])
            guard await commit("MERGE_HEAD", into) == nil else {
                told.unsure = true
                return told
            }
        }
        await restore(record.beside, into, names)
        for change in record.writes where change.before == nil {
            if !late.contains(change.path) { await discard(change, folders, into) }
            else if known.contains(change.path), let after = change.after, await holds(after, change.path, into) { told.left.append(change.path) }
        }
        for file in record.gone where !late.contains(file) { await discard(file, of: record.base, folders, into) }
        for (folder, mode) in folders.sorted(by: { $0.key < $1.key }) where !late.contains(folder) { Self.make(folder, mode, into) }
        if await ask(["ls-files", "--stage", "-v", "-z"], into).output != record.index { kept.putIndexBack(into) }

        // The files the merge was writing. None of them had changes of the person's then; one with changes now is theirs.
        var half: [GitPath] = []
        for change in record.writes where known.contains(change.path) {
            guard let before = change.before, let after = change.after ?? change.before else { continue }
            let file = into.file(change.path), there = Self.changed(file) != nil
            if there, await holds(before, change.path, into, whole: true) { continue }
            if there {
                var begun = await holds(after, change.path, into)
                if !begun { begun = await holds(before, change.path, into) }
                guard begun else { continue }
            }
            if late.contains(change.path) { told.left.append(change.path) } else { half.append(change.path) }
        }
        if !half.isEmpty {
            _ = await run(["-C", into.top, "-c", "core.hooksPath=/dev/null", "checkout-index", "--force", "--quiet", "-z", "--stdin"],
                          variables: ["GIT_INDEX_FILE": kept.index.path], input: Data(half.flatMap { $0.bytes + [0] }), fenced: [into.top, into.common])
        }
        // Said to be as it was only when it is. Else the record stays, and the next start looks again.
        let after = await GitProof.of(into, self, writes: record.writes)
        var stands = after?.index == record.index && after?.head == record.base && after?.branch == record.head
        for path in half {
            guard stands, let before = record.writes.first(where: { $0.path == path })?.before else { continue }
            stands = await holds(before, path, into, whole: true)
        }
        let bad = other()
        var plain: Set<GitPath> = []
        for file in bad where !late.contains(file) { if await cut(file, kept, record.base, into) { plain.insert(file) } }
        kept.putFilesBack(into, only: plain)
        told.back = bad.filter { kept.same($0, into) }
        guard stands else {
            told.unsure = true
            return told
        }
        let files = bad.filter { !kept.same($0, into) }
        if !files.isEmpty { told.copies = kept.save(beside: into, only: Set(files)) }
        told.left = (told.left + files).sorted()
        try? fm.removeItem(at: left)
        // What the person has done since is no news to them.
        if told.back.isEmpty, told.left.isEmpty, await GitProof.of(into, self, writes: record.writes) == now { return nil }
        return told
    }

    /// Whether a file of the person's is plainly what git made of it: nothing, the beginning of what it was, or what the
    /// last commit has.
    func cut(_ path: GitPath, _ kept: GitKept, _ base: String, _ into: GitPlace) async -> Bool {
        guard let now = Self.contents(into.file(path)) else { return Self.changed(into.file(path)) == nil }
        if let copy = kept.files[path].flatMap({ Self.contents($0.path) }), copy.starts(with: now) { return true }
        let blob = await ask(["rev-parse", "--verify", "--quiet", base + ":" + path.text], into)
        guard blob.ok, !blob.line.isEmpty else { return false }
        return await holds(GitFile(mode: "100644", object: blob.line), path, into, whole: true)
    }
    /// When a file, or what it is called or may do, was changed last.
    static func changed(_ path: String) -> Date? {
        var info = stat()
        guard lstat(path, &info) == 0 else { return nil }
        func date(_ time: timespec) -> Date { Date(timeIntervalSince1970: Double(time.tv_sec) + Double(time.tv_nsec) / 1_000_000_000) }
        return max(date(info.st_mtimespec), date(info.st_ctimespec))
    }
}
