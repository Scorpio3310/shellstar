import Foundation

// Commit…: what has changed in a folder, and a commit of the files the person ticked and nothing else.
//
// The person's own index is never what git works with. git gets a copy of it, and only once the commit is made are the
// committed files, and only those, put in the person's index as the commit has them. So a hook that refuses, a signature
// that fails, a full disk or a git that is stopped leaves what was staged as it was, byte for byte.

/// One file that a commit could take: how it differs from the last commit.
struct GitChange: Identifiable, Equatable, Sendable {
    enum Kind: Equatable, Sendable {
        case changed, created, deleted
        /// A repository of its own in the folder. git would take a link to its commit, not its files.
        case nested
    }
    var path: GitPath
    /// Where it was before, for a file that was renamed. The commit takes both.
    var from: GitPath?
    var kind = Kind.changed
    /// Lines added and taken out. Nil for what is not text, and for what is too long to count.
    var added: Int?
    var removed: Int?
    /// Some of it is staged and some not. A commit takes the whole file.
    var partly = false
    /// The index has nothing of it, so git has to be told of it first.
    var fresh = false
    /// The file as it was when it was listed. Nil where there is none.
    var mark: GitMark?

    var id: GitPath { path }
    /// All the paths a commit of it takes.
    var paths: [GitPath] { from.map { [$0, path] } ?? [path] }
    var secret: Bool { paths.contains(where: GitSecret.likely) }
    /// New, not in git, and by its name a secret: nobody has to commit it to merge or to be done.
    var aside: Bool { fresh && kind == .created && secret }
}

/// A file as the disk has it, without reading it: any change to it changes this.
struct GitMark: Equatable, Sendable {
    let node: UInt64, size: Int64, mode: UInt32
    let changed: [Int]

    static func of(_ path: String) -> GitMark? {
        var info = stat()
        guard lstat(path, &info) == 0 else { return nil }
        return GitMark(node: UInt64(info.st_ino), size: Int64(info.st_size), mode: UInt32(info.st_mode),
                       changed: [info.st_mtimespec.tv_sec, info.st_mtimespec.tv_nsec, info.st_ctimespec.tv_sec, info.st_ctimespec.tv_nsec])
    }
}

/// Names that usually hold a key or a password. Such a file is never ticked by the app, and never read for a draft.
enum GitSecret {
    private static let endings = ["pem", "key", "p12", "pfx", "p8", "ppk", "jks", "keystore", "kdbx", "ovpn", "tfstate", "asc", "gpg", "mobileprovision"]
    private static let names: Set = [".netrc", "_netrc", ".npmrc", ".pypirc", ".htpasswd", ".git-credentials", ".pgpass", ".my.cnf", ".envrc",
                                     ".dockercfg", ".vault-token", "htpasswd", "authinfo"]
    private static let folders: Set = [".ssh", ".aws", ".gnupg", ".azure", ".kube", ".docker"]

    static func likely(_ path: GitPath) -> Bool {
        let parts = path.text.lowercased().split(separator: "/").map(String.init)
        guard let name = parts.last else { return false }
        if parts.dropLast().contains(where: folders.contains) || names.contains(name) { return true }
        let pieces = name.split(separator: ".", omittingEmptySubsequences: false).map(String.init)
        // An example to copy is meant to be shared: .env.example.
        let shared = pieces.contains { ["example", "sample", "template", "dist"].contains($0) }
        if pieces.contains("env"), name.hasPrefix(".env") || name.hasSuffix(".env") { return !shared }
        if name.hasPrefix("id_"), !name.contains(".") { return true }
        if pieces.count > 1, let ending = pieces.last, endings.contains(ending) { return !shared }
        if ["credentials", "credential", "secrets", "secret"].contains(pieces[0].isEmpty && pieces.count > 1 ? pieces[1] : pieces[0]) { return !shared }
        return name.hasSuffix(".json") && ["service-account", "service_account", "serviceaccount", "client_secret"].contains(where: name.hasPrefix)
    }
}

/// How a folder of a repository stands: its branch, its last commit, and what has changed since.
struct GitState: Equatable, Sendable {
    /// What someone began in the repository and has not finished.
    enum Unfinished: Equatable, Sendable {
        case merge, rebase, cherryPick, revert, bisect, conflicts
        /// "A merge is under way in this repository."
        var words: String {
            let what = switch self {
            case .merge: "A merge is under way"
            case .rebase: "A rebase is under way"
            case .cherryPick: "A cherry-pick is under way"
            case .revert: "A revert is under way"
            case .bisect: "A bisect is under way"
            case .conflicts: "There are conflicts"
            }
            return what + " in this repository. Finish it in the terminal first."
        }
    }
    /// The branch, or nil when `HEAD` is on none.
    var branch: String?
    /// The last commit. Nil in a repository without one.
    var head: String?
    var unfinished: Unfinished?
    var changes: [GitChange] = []

    static let noBranch = "No branch is open in this folder. Open one in the terminal first."
    /// Why nothing can be committed here, whatever is ticked.
    var obstacle: String? { unfinished?.words ?? (branch == nil ? Self.noBranch : nil) }
}

/// How a commit ended.
enum GitCommitEnd: Equatable, Sendable {
    /// `note`: something that did not go as it should, though the commit is made.
    case done(commit: String, note: String? = nil)
    /// A hook of the repository said no. Nothing was committed.
    case refused(hook: String, output: [String])
    /// The files, the branch or the repository are not as they were listed. Nothing was committed.
    case moved
    /// Nothing was committed, and why.
    case failed(String)
}

extension GitWork {
    // MARK: What has changed

    /// How the folder stands. Only the project's folder is listed, `whole` the repository's whole work tree.
    func state(_ place: GitPlace, whole: Bool = false, passive: Bool = false) async throws(GitFault) -> GitState {
        let limit = whole || place.inner.isEmpty ? [] : ["--", String(decoding: place.inner.pathspec, as: UTF8.self)]
        let listed = await ask(["status", "--porcelain=v2", "-z", "--branch", "--untracked-files=all", "--ignore-submodules=dirty", "--renames"] + limit,
                               place, files: true, passive: passive)
        guard listed.ok else { throw GitFault(listed.fault("git could not say what has changed.")) }
        var state = GitState(), entries: [GitEntry] = []
        (state.branch, state.head, entries) = GitEntry.read(listed.fields)
        state.unfinished = await unfinished(place) ?? (entries.contains { $0.kind == .conflict } ? .conflicts : nil)
        guard !entries.isEmpty else { return state }
        // What a commit of a whole file would change: the last commit against the file, whatever the index says.
        let counted = await ask(["diff", "--numstat", "-z", "-M", "--no-ext-diff", "--no-textconv", "--ignore-submodules=dirty", state.head ?? place.emptyTree]
                                + (limit.isEmpty ? ["--"] : limit), place, files: true, passive: passive)
        guard counted.ok else { throw GitFault(counted.fault("git could not say what has changed.")) }
        state.changes = changes(entries, counts: GitCount.read(counted.fields), place)
        return state
    }

    private func changes(_ entries: [GitEntry], counts: [GitPath: GitCount], _ place: GitPlace) -> [GitChange] {
        var changes: [GitPath: GitChange] = [:]
        for entry in entries {
            let count = counts[entry.path]
            var change = GitChange(path: entry.path, added: count?.added, removed: count?.removed, mark: GitMark.of(place.file(entry.path)))
            switch entry.kind {
            case .untracked:
                if entry.path.bytes.last == UInt8(ascii: "/") {
                    change = GitChange(path: GitPath(entry.path.bytes.dropLast()), kind: .nested)
                } else if let staged = changes[entry.path], staged.kind == .deleted {
                    // Taken out of the index, and still there. What a commit would take is the file.
                    change.kind = .changed
                    change.fresh = true
                    (change.added, change.removed) = (nil, nil)
                } else {
                    change.kind = .created
                    change.fresh = true
                    change.added = Self.lines(in: place.file(entry.path))
                    change.removed = change.added == nil ? nil : 0
                }
            case .conflict: break
            case .ignored: continue
            case .tracked:
                // Staged, and then put back or taken away again: a commit of the file would change nothing.
                guard count != nil || entry.staged == "D" || entry.unstaged == "A" else {
                    // A file that was renamed and then deleted is only gone from where it was.
                    if let from = entry.from, let old = counts[from] { changes[from] = GitChange(path: from, kind: .deleted, added: old.added, removed: old.removed, partly: true) }
                    continue
                }
                change.partly = entry.staged != "." && entry.unstaged != "."
                if entry.staged == "D" || entry.unstaged == "D" { change.kind = .deleted }
                else if entry.staged == "A" || entry.unstaged == "A" || entry.staged == "C" { change.kind = .created }
                else if entry.staged == "R" || entry.unstaged == "R" { change.from = entry.from }
                if change.kind == .deleted { change.mark = nil }
            }
            changes[change.path] = change
        }
        return changes.values.sorted { $0.path < $1.path }
    }

    /// The lines of a file git does not know yet, as git counts them. Nil for what is not text, and beyond 4 MB.
    static func lines(in path: String) -> Int? {
        var info = stat()
        guard lstat(path, &info) == 0 else { return nil }
        if info.st_mode & S_IFMT == S_IFLNK { return 1 }
        guard info.st_mode & S_IFMT == S_IFREG, info.st_size <= 4 << 20, let data = fm.contents(atPath: path) else { return nil }
        if data.prefix(8000).contains(0) { return nil }
        return data.count { $0 == 10 } + (data.isEmpty || data.last == 10 ? 0 : 1)
    }

    /// What is under way in the folder, from the files git keeps of it. In a repository with its refs in a table, two of
    /// them are in there.
    func unfinished(_ place: GitPlace) async -> GitState.Unfinished? {
        func there(_ name: String) -> Bool { fm.fileExists(atPath: place.data + "/" + name) }
        if there("MERGE_HEAD") { return .merge }
        if there("rebase-merge") || there("rebase-apply") { return .rebase }
        if there("CHERRY_PICK_HEAD") { return .cherryPick }
        if there("REVERT_HEAD") { return .revert }
        if there("BISECT_LOG") { return .bisect }
        if fm.fileExists(atPath: place.common + "/reftable") {
            if await commit("CHERRY_PICK_HEAD", place) != nil { return .cherryPick }
            if await commit("REVERT_HEAD", place) != nil { return .revert }
        }
        return there("sequencer") ? .cherryPick : nil
    }
    /// The commit a name stands for. Nil where it stands for none.
    func commit(_ name: String, _ place: GitPlace, passive: Bool = false) async -> String? {
        let answer = await ask(["rev-parse", "--verify", "--quiet", "--end-of-options", name + "^{commit}"], place, passive: passive)
        return answer.ok && !answer.line.isEmpty ? answer.line : nil
    }
    /// The first characters of a commit's name, as many as tell it from every other.
    func short(_ commit: String, _ place: GitPlace) async -> String {
        let answer = await ask(["rev-parse", "--short", "--verify", "--quiet", commit], place)
        return answer.ok && !answer.line.isEmpty ? answer.line : String(commit.prefix(7))
    }

    // MARK: The commit

    static let locked = "Another git is at work in this repository. Try again in a moment."
    static let nameless = "git does not know who you are yet. Set your name and email in the terminal, with git config user.name and git config user.email, then commit again."
    static let unsigned = "Signing needs your key, which the fence keeps out. Commit in your terminal."
    static let nothing = "There is nothing to commit in these files."

    /// The message as it goes to git: line ends as git has them, no spaces at the ends of lines, no control characters.
    static func message(_ text: String) -> String {
        let lines = text.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n").components(separatedBy: "\n").map { line in
            var line = String(String.UnicodeScalarView(line.unicodeScalars.filter { $0 == "\t" || $0.properties.generalCategory != .control }))
            while line.last?.isWhitespace == true { line.removeLast() }
            return line
        }
        return lines.joined(separator: "\n").trimmingCharacters(in: .newlines)
    }

    /// Commits these files, whole, and nothing else. What is staged of other files stays staged and stays out.
    ///
    /// `seen` is what the person was shown. If the branch, the last commit or one of the files is not as it was there,
    /// nothing is committed.
    ///
    /// `going`: stops it, also while a hook hangs.
    func commit(_ files: [GitChange], message: String, as seen: GitState, in place: GitPlace, going: GitRun? = nil) async -> GitCommitEnd {
        await GitQueue.shared.alone(place) { await commitAlone(files, message: message, as: seen, in: place, going) }
    }

    private func commitAlone(_ files: [GitChange], message: String, as seen: GitState, in place: GitPlace, _ going: GitRun?) async -> GitCommitEnd {
        let text = Self.message(message)
        guard !files.isEmpty, !text.isEmpty, !files.contains(where: { $0.kind == .nested }) else { return .failed(Self.nothing) }
        let now: GitState
        do { now = try await state(place) } catch { return .failed(error.text) }
        if let obstacle = now.obstacle { return .failed(obstacle) }
        guard now.branch == seen.branch, now.head == seen.head,
              files.allSatisfy({ file in now.changes.contains(file) }) else { return .moved }
        // git would refuse to work with an index that someone holds. It gets a copy of it, so this looks.
        let index = place.data + "/index"
        guard !fm.fileExists(atPath: index + ".lock") else { return .failed(Self.locked) }
        // In git's own folder: there the fence lets git write, and nothing that lists the files comes across it.
        guard let scratch = Self.scratch(in: URL(fileURLWithPath: place.data)) else { return .failed("git's folder can't be written to.") }
        defer { try? fm.removeItem(at: scratch) }
        let began = Date()
        let copy = scratch.appendingPathComponent("index").path, trace = scratch.appendingPathComponent("trace").path
        let paths = scratch.appendingPathComponent("paths"), words = scratch.appendingPathComponent("message")
        do {
            if fm.fileExists(atPath: index) { try fm.copyItem(atPath: index, toPath: copy) }
            try Data(files.flatMap(\.paths).flatMap { $0.pathspec + [0] }).write(to: paths)
            try Data((text + "\n").utf8).write(to: words)
        } catch { return .failed("The commit could not be prepared: " + error.localizedDescription) }

        // A file git does not know is not one it commits by name. It is told of it in the copy.
        let fresh = files.filter(\.fresh).map(\.path)
        if !fresh.isEmpty {
            let told = await ask(["add", "--intent-to-add", "--pathspec-from-file=-", "--pathspec-file-nul"], place, index: copy,
                                 input: Data(fresh.flatMap { $0.pathspec + [0] }))
            guard told.ok else { return .failed(told.fault("git could not add the new files.")) }
        }
        guard going?.stopped != true else { return .failed(GitAnswer.halted + " Nothing was committed.") }
        going?.follow(trace)
        var committing = self
        committing.going = going
        let made = await committing.run(["-C", place.top,
                              // Tidying up would go by this index, in the background, after it is gone.
                              "-c", "gc.auto=0", "-c", "maintenance.auto=false", "-c", "i18n.commitEncoding=utf-8",
                              // Without a name and an email git makes them up from the account and the Mac's name.
                              "-c", "user.useConfigOnly=true",
                              "commit", "--only", "--quiet", "--cleanup=whitespace", "-F", words.path,
                              "--pathspec-from-file=" + paths.path, "--pathspec-file-nul"],
                             variables: ["GIT_INDEX_FILE": copy, "GIT_TRACE2_EVENT": trace], fenced: [place.top, place.common])
        Self.sweep(place, since: began)
        // Whether there is a commit is what the branch says, not how git ended: it may have been stopped right after.
        // No answer is not a no: a Mac that has run out of open files starts no git for a while.
        var head = await patient.commit("HEAD", place)
        for pause in pauses where head == nil && now.head != nil {
            try? await Task.sleep(for: .seconds(pause))
            head = await patient.commit("HEAD", place)
        }
        if head == nil, now.head != nil { return .failed("git could not say whether it committed. Look at the branch in your terminal.") }
        guard head != now.head, let head, let own = await patient.own(from: now.head, to: head, message: text, certain: made.ok, place) else {
            return ended(made, trace: trace, place, signing: made.end == .exit(128) ? await signs(place) : false)
        }
        let settled = await patient.settle(from: now.head, to: own, ticked: Set(files.flatMap(\.paths)), place)
        return .done(commit: await short(own, place), note: settled ? nil : "git's index was in use, so git status may show these files as staged. Your files are as they were.")
    }

    /// Why nothing was committed.
    private func ended(_ made: GitAnswer, trace: String, _ place: GitPlace, signing: Bool) -> GitCommitEnd {
        if made.end == .late { return .failed(made.unfinished(GitTrace.running(trace)) + " Nothing was committed.") }
        let said = String(decoding: made.said, as: UTF8.self)
        if case .exit = made.end, let hook = GitTrace.refused(trace) { return .refused(hook: hook, output: GitAnswer.lines(made.said)) }
        if said.contains("Please tell me who you are") { return .failed(Self.nameless) }
        // The key and the program that has it are outside the fence.
        if signing, fence(["git"], [place.top, place.common]) != ["git"], GitTrace.signed(said) { return .failed(Self.unsigned) }
        return .failed(made.fault(made.end == .exit(1) ? Self.nothing : "git did not commit, and did not say why."))
    }
    private func signs(_ place: GitPlace) async -> Bool {
        let answer = await ask(["config", "--type=bool", "--get", "commit.gpgSign"], place)
        return answer.ok && answer.line == "true"
    }

    /// The commit that was made on top of `before`: by its place, and where git did not end as it should, by its message.
    private func own(from before: String?, to head: String, message: String, certain: Bool, _ place: GitPlace) async -> String? {
        let range = before.map { ["--max-count=200", $0 + ".." + head] } ?? ["--max-count=200", head]
        let listed = await ask(["rev-list", "--first-parent", "--parents"] + range, place)
        guard listed.ok, let last = String(decoding: listed.output, as: UTF8.self).split(separator: "\n").last?.split(separator: " ").map(String.init),
              last.count > 1 ? last[1] == before : before == nil else { return nil }
        if certain { return last[0] }
        let said = await ask(["log", "-1", "--format=%s", last[0]], place)
        return said.line == message.prefix { $0 != "\n" } ? last[0] : nil
    }

    /// Puts in the person's index what the commit has of the files it took. The others are left alone, but for one that a
    /// hook added to the commit and the person had nothing of in the index: it would look like a change put back.
    private func settle(from before: String?, to commit: String, ticked: Set<GitPath>, _ place: GitPlace) async -> Bool {
        let compared = await ask(["diff-tree", "-r", "-z", "--no-renames", "--no-commit-id", before ?? place.emptyTree, commit], place)
        guard compared.ok else { return false }
        var taken = GitTreeChange.read(compared.fields)
        let extra = taken.filter { !ticked.contains($0.path) }
        if !extra.isEmpty {
            let held = await ask(["ls-files", "--stage", "-z"], place)
            guard held.ok else { return false }
            let index = GitIndexEntry.read(held.fields)
            taken.removeAll { change in
                !ticked.contains(change.path) && index[change.path] != change.before.map { [GitIndexEntry(file: $0, stage: 0)] }
            }
        }
        return await put(taken.map { ($0.path, $0.after) }, place)
    }
    /// Sets entries of the person's index, and leaves the rest of it. Waits a while for whoever holds it.
    func put(_ entries: [(path: GitPath, entry: GitFile?)], _ place: GitPlace) async -> Bool {
        guard !entries.isEmpty else { return true }
        // First what goes, so that a file can come where a folder was.
        let lines = entries.filter { $0.entry == nil } + entries.filter { $0.entry != nil }
        var input = Data()
        for line in lines {
            let file = line.entry ?? GitFile(mode: "0", object: place.noObject)
            input.append(Data("\(file.mode) \(file.object)\t".utf8))
            input.append(contentsOf: line.path.bytes + [0])
        }
        for attempt in 0 ..< 60 {
            if attempt > 0 { try? await Task.sleep(for: .milliseconds(100)) }
            if await ask(["update-index", "-z", "--index-info"], place, input: input).ok {
                // Only what the index remembers of the files' dates: without it some scripts take them for changed.
                if !place.filtered { _ = await ask(["update-index", "-q", "--refresh"], place) }
                return true
            }
            guard fm.fileExists(atPath: place.data + "/index.lock") else { return false }
        }
        return false
    }

    /// git leaves files of its own work behind when it is killed: the index it hands to hooks, and the one it makes a stash
    /// with. Their names have the number of the git it was, and one that is younger than the work and whose git has gone is
    /// ours.
    static func sweep(_ place: GitPlace, since began: Date) {
        for name in (try? fm.contentsOfDirectory(atPath: place.data)) ?? [] {
            let number = if name.hasPrefix("next-index-"), name.hasSuffix(".lock") { name.dropFirst(11).dropLast(5) }
                else if name.hasPrefix("index.stash.") { name.hasSuffix(".lock") ? name.dropFirst(12).dropLast(5) : name.dropFirst(12) } else { Substring() }
            let path = place.data + "/" + name
            guard let pid = pid_t(number), ProcessTree.entry(pid) == nil,
                  let made = (try? fm.attributesOfItem(atPath: path))?[.creationDate] as? Date, made >= began.addingTimeInterval(-1) else { continue }
            try? fm.removeItem(atPath: path)
        }
    }
}

// MARK: What git prints

/// One line of `git status --porcelain=v2 -z`.
struct GitEntry: Equatable, Sendable {
    enum Kind: Equatable, Sendable { case tracked, untracked, conflict, ignored }
    var kind: Kind
    var path: GitPath
    var from: GitPath?
    /// The two letters: the index against the last commit, and the file against the index.
    var staged: Character = "."
    var unstaged: Character = "."

    static func read(_ fields: [GitPath]) -> (branch: String?, head: String?, entries: [GitEntry]) {
        var branch: String?, head: String?, entries: [GitEntry] = [], index = 0
        while index < fields.count {
            let bytes = fields[index].bytes
            index += 1
            let line = fields[index - 1].text
            switch bytes.first {
            case UInt8(ascii: "#"):
                if line.hasPrefix("# branch.oid ") { head = line.hasSuffix(" (initial)") ? nil : String(line.dropFirst(13)) }
                if line.hasPrefix("# branch.head ") { branch = line.hasSuffix(" (detached)") ? nil : String(line.dropFirst(14)) }
            case UInt8(ascii: "!"): entries.append(GitEntry(kind: .ignored, path: GitPath(bytes.dropFirst(2))))
            case UInt8(ascii: "?"): entries.append(GitEntry(kind: .untracked, path: GitPath(bytes.dropFirst(2))))
            case UInt8(ascii: "1"), UInt8(ascii: "2"), UInt8(ascii: "u"):
                // The path comes after a fixed number of words, and may have spaces of its own.
                let words = bytes.first == UInt8(ascii: "1") ? 8 : bytes.first == UInt8(ascii: "2") ? 9 : 10
                let parts = bytes.split(separator: UInt8(ascii: " "), maxSplits: words, omittingEmptySubsequences: false)
                guard parts.count == words + 1, parts[1].count == 2 else { continue }
                let letters = Array(String(decoding: parts[1], as: UTF8.self))
                var entry = GitEntry(kind: bytes.first == UInt8(ascii: "u") ? .conflict : .tracked, path: GitPath(parts[words]), staged: letters[0], unstaged: letters[1])
                if bytes.first == UInt8(ascii: "2"), index < fields.count {
                    entry.from = fields[index]
                    index += 1
                }
                entries.append(entry)
            default: break
            }
        }
        return (branch, head, entries)
    }
}

/// The lines a file gained and lost, from `git diff --numstat -z`. Nil for what is not text.
struct GitCount: Equatable, Sendable {
    var added: Int?
    var removed: Int?

    static func read(_ fields: [GitPath]) -> [GitPath: GitCount] {
        var counts: [GitPath: GitCount] = [:], index = 0
        while index < fields.count {
            let parts = fields[index].bytes.split(separator: 9, maxSplits: 2, omittingEmptySubsequences: false)
            index += 1
            guard parts.count == 3 else { continue }
            let count = GitCount(added: Int(String(decoding: parts[0], as: UTF8.self)), removed: Int(String(decoding: parts[1], as: UTF8.self)))
            // A renamed file has no path here: the old one and the new one follow.
            if parts[2].isEmpty, index + 1 < fields.count {
                counts[fields[index + 1]] = count
                index += 2
            } else { counts[GitPath(parts[2])] = count }
        }
        return counts
    }
}

/// A file in a tree or in the index: what it is, and the object with what is in it.
struct GitFile: Equatable, Codable, Sendable {
    var mode: String
    var object: String
}

/// What a file was in one tree and is in another, from `git diff-tree -r -z`.
struct GitTreeChange: Equatable, Codable, Sendable {
    var path: GitPath
    var before: GitFile?
    var after: GitFile?

    static func read(_ fields: [GitPath]) -> [GitTreeChange] {
        var changes: [GitTreeChange] = [], index = 0
        while index + 1 < fields.count {
            let words = fields[index].text.split(separator: " ").map(String.init)
            guard words.count == 5, words[0].hasPrefix(":") else { index += 1; continue }
            func side(_ mode: String, _ object: String) -> GitFile? { mode == "000000" ? nil : GitFile(mode: mode, object: object) }
            changes.append(GitTreeChange(path: fields[index + 1], before: side(String(words[0].dropFirst()), words[2]), after: side(words[1], words[3])))
            index += 2
        }
        return changes
    }
}

/// What the index has of a file, from `git ls-files --stage -z`: one entry, or up to three where there is a conflict.
struct GitIndexEntry: Equatable, Sendable {
    var file: GitFile
    var stage: Int

    static func read(_ fields: [GitPath]) -> [GitPath: [GitIndexEntry]] {
        var entries: [GitPath: [GitIndexEntry]] = [:]
        for field in fields {
            let parts = field.bytes.split(separator: 9, maxSplits: 1, omittingEmptySubsequences: false)
            let words = parts.first.map { String(decoding: $0, as: UTF8.self).split(separator: " ").map(String.init) } ?? []
            guard parts.count == 2, words.count == 3 else { continue }
            entries[GitPath(parts[1]), default: []].append(GitIndexEntry(file: GitFile(mode: words[0], object: words[1]), stage: Int(words[2]) ?? 0))
        }
        return entries
    }
}

/// What git writes of its own doing, one JSON object a line (`GIT_TRACE2_EVENT`): the way to know which hook said no.
enum GitTrace {
    /// The hooks that can keep a commit or a merge from being made.
    static let refusing: Set = ["pre-commit", "pre-merge-commit", "prepare-commit-msg", "commit-msg", "reference-transaction"]

    static func refused(_ path: String) -> String? { hooks(path).refused }
    /// The hook that has begun and not ended: what git is at, or was stopped at.
    static func running(_ path: String) -> String? { hooks(path).running }
    private static func hooks(_ path: String) -> (refused: String?, running: String?) {
        guard let data = fm.contents(atPath: path) else { return (nil, nil) }
        var hooks: [String: String] = [:], found: String?, last: String?
        for line in data.split(separator: 10) {
            guard let event = try? JSONSerialization.jsonObject(with: Data(line)) as? [String: Any], let sid = event["sid"] as? String else { continue }
            // A git that a hook runs writes here too, and has the name of the git above it before a slash in its own.
            guard !sid.contains("/"), let child = (event["child_id"] as? Int).map({ sid + " \($0)" }) else { continue }
            switch event["event"] as? String {
            case "child_start":
                hooks[child] = event["child_class"] as? String == "hook" ? event["hook_name"] as? String : nil
                last = hooks[child] == nil ? nil : child
            case "child_exit":
                if let hook = hooks[child], refusing.contains(hook), event["code"] as? Int != 0 { found = hook }
                if last == child { last = nil }
            default: break
            }
        }
        return (found, last.flatMap { hooks[$0] })
    }
    /// The code a merge ended with. Nil when git was stopped before it could write that down, which it does last.
    static func ended(_ path: String) -> Int? {
        guard let data = fm.contents(atPath: path) else { return nil }
        var merge: String?
        for line in data.split(separator: 10) {
            guard let event = try? JSONSerialization.jsonObject(with: Data(line)) as? [String: Any], let sid = event["sid"] as? String, !sid.contains("/") else { continue }
            if event["event"] as? String == "cmd_name", event["name"] as? String == "merge" { merge = sid }
            if event["event"] as? String == "atexit", sid == merge { return event["code"] as? Int }
        }
        return nil
    }
    /// Whether git says that the signature is what failed.
    static func signed(_ said: String) -> Bool {
        ["failed to sign", "gpg", "signing", "failed to write commit object"].contains { said.localizedCaseInsensitiveContains($0) }
    }
}
