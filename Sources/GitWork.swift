import Foundation
import os

// What the app does to a repository, and only when the person clicks it: a commit (`GitCommit.swift`), a merge
// (`GitMerge.swift`), the end of a worktree (`GitRemove.swift`), and a new worktree (`Git.addWorktree`). It never pushes,
// never forces, and never settles a conflict.
//
// How to use it, also for the worktrees of Run Later:
//
//     let work = GitWork(fence: fence, trash: trash)
//     guard let place = await work.place(folder) else { … }        // no repository, or not one to touch
//     let state = await work.state(place)                          // the branch, what is under way, the changed files
//     await work.commit(files, message: text, as: state, in: place)
//     let tried = await work.tryMerge(place)                       // touches no file
//     await work.merge(tried)                                      // only while both branches are where they were
//     let look = await work.look(place)                            // may the worktree go, and what goes with it
//     await work.remove(look, …)
//
// Three rules hold for all of it:
// - What changes something goes through `run`: the account's shell, so that git is the person's own and finds what its
//   hooks and filters need; no questions; a limit on the time; and the fence around it, because a hook can live in the
//   project, where a fenced chat may write.
// - What only reads goes through `ask`: git itself, without hooks, without a file watcher, without optional locks. It
//   leaves the repository as it is, byte for byte.
// - Every step looks at the repository again right before it, and compares it afterwards. What can't be told is said to
//   have failed, never to have worked.

/// A path as git has it: bytes from the top of the repository, which need not be text and may hold a line break.
struct GitPath: Hashable, Comparable, Sendable {
    let bytes: [UInt8]
    init(_ bytes: some Sequence<UInt8>) { self.bytes = Array(bytes) }
    init(_ text: String) { bytes = Array(text.utf8) }

    static func < (a: GitPath, b: GitPath) -> Bool { a.bytes.lexicographicallyPrecedes(b.bytes) }
    var text: String { String(decoding: bytes, as: UTF8.self) }
    var isEmpty: Bool { bytes.isEmpty }
    /// The file's own name, without the folders and without the slash git puts after a folder.
    var name: String { text.split(separator: "/").last.map(String.init) ?? text }
    /// The path for the screen: a line break and other marks that would not show are drawn as one.
    var shown: String { Self.shown(text) }
    static func shown(_ text: String) -> String {
        var result = String.UnicodeScalarView()
        for scalar in text.unicodeScalars {
            switch scalar.properties.generalCategory {
            case .control: result.append(scalar.value < 0x20 ? Unicode.Scalar(0x2400 + scalar.value)! : "\u{2421}")
            case .format where scalar.value != 0x200D && scalar.value != 0x200C: result.append("\u{FFFD}")
            case .lineSeparator, .paragraphSeparator: result.append("\u{2424}")
            default: result.append(scalar)
            }
        }
        return String(result)
    }
    /// The folders it is in, the outermost first: `a`, `a/b` for `a/b/c`.
    var parents: [GitPath] {
        bytes.indices.filter { bytes[$0] == UInt8(ascii: "/") }.map { GitPath(bytes[..<$0]) }.filter { !$0.isEmpty }
    }
    func within(_ folder: GitPath) -> Bool {
        folder.isEmpty || bytes == folder.bytes || bytes.starts(with: folder.bytes + [UInt8(ascii: "/")])
    }
    /// As git takes it when it must mean this one path, whatever characters are in it: from the top, and no pattern. Not
    /// through `GIT_LITERAL_PATHSPECS`, which every hook would inherit, and lose its own patterns to.
    var pathspec: [UInt8] { Array(":(top,literal)".utf8) + bytes }
}

/// A folder's place in a repository, read from the repository's own files. No process is started for it.
struct GitPlace: Equatable, Sendable {
    /// The top folder of the files, by its real path.
    let top: String
    /// Where git keeps what is this folder's alone: `HEAD`, the index.
    let data: String
    /// What all the worktrees of the repository share: the branches, the objects, the settings.
    let common: String
    /// The project's folder in it. Empty when the project is the whole of it.
    var inner = GitPath("")
    var sha256 = false
    /// Whether git runs a program over the files as it reads or merges them, such as Git LFS. Set by `GitWork.place`.
    var filtered = false

    /// A linked worktree: its own `HEAD`, someone else's branches.
    var linked: Bool { data != common }
    var name: String { (top as NSString).lastPathComponent }
    /// The project's own folder.
    var folder: String { inner.isEmpty ? top : top + "/" + inner.text }
    /// The tree with nothing in it.
    var emptyTree: String {
        sha256 ? "6ef19b41225c5369f1c104d45d8d85efa9b057b53b14b4b9b939dd74decc5321" : Git.emptyTree
    }
    var noObject: String { String(repeating: "0", count: sha256 ? 64 : 40) }
    /// A file of the repository on the disk.
    func file(_ path: GitPath) -> String { top + "/" + path.text }

    /// Nil for a folder in no repository, for a bare repository, and for one whose files are not all this account's: git
    /// asks who owns a repository before it runs what is set in it, and so does this.
    static func of(_ folder: String, user: uid_t = geteuid()) -> GitPlace? {
        guard let found = Git.place(for: folder), let top = real(found.top.path), let data = real(found.data.path),
              let here = real(folder), top != "/", ![top, data].contains(where: { $0.contains("\n") }) else { return nil }
        var common = data
        if let named = FileManager.default.contents(atPath: data + "/commondir") {
            var bytes = named[...]
            while bytes.last == 10 || bytes.last == 13 { bytes.removeLast() }
            guard let text = String(data: bytes, encoding: .utf8), !text.isEmpty,
                  let there = real(text.hasPrefix("/") ? text : data + "/" + text) else { return nil }
            common = there
        }
        guard [top, data, common].allSatisfy({ owner($0) == user }), fm.fileExists(atPath: common + "/objects") else { return nil }
        // Inside the repository's own folder there are no files of the person's to commit.
        guard here == top || here.hasPrefix(top + "/"), here != data, !here.hasPrefix(data + "/") else { return nil }
        let inner = here == top ? "" : String(here.dropFirst(top.count + 1))
        return GitPlace(top: top, data: data, common: common, inner: GitPath(inner), sha256: sha256(common + "/config"))
    }
    /// Whether the repository names its objects by SHA-256: `objectformat` in `[extensions]`.
    private static func sha256(_ config: String) -> Bool {
        guard let text = try? String(contentsOfFile: config, encoding: .utf8) else { return false }
        return text.split(whereSeparator: \.isNewline).contains { line in
            let parts = line.lowercased().split(separator: "=", maxSplits: 1).map { $0.trimmingCharacters(in: .whitespaces) }
            return parts.count == 2 && parts[0].split(whereSeparator: { $0 == " " || $0 == "]" }).last == "objectformat" && parts[1].hasPrefix("sha256")
        }
    }
    static func real(_ path: String) -> String? {
        guard let found = realpath(path, nil) else { return nil }
        defer { free(found) }
        return String(validatingCString: found)
    }
    private static func owner(_ path: String) -> uid_t? {
        var info = stat()
        return stat(path, &info) == 0 ? info.st_uid : nil
    }
}

/// One commit or one merge while git is at it: the person's word that it is to stop, and what it is at. Only git itself is
/// stopped by it, with all it started. What looks at the folder after that, and puts it back, comes to its end.
final class GitRun: Sendable, Equatable {
    private let told = OSAllocatedUnfairLock(initialState: (stopped: false, trace: String?.none))
    var stopped: Bool { told.withLock { $0.stopped } }
    func stop() { told.withLock { $0.stopped = true } }
    /// Where git writes down what it does.
    func follow(_ trace: String) { told.withLock { $0.trace = trace } }
    /// The hook of the repository's that runs at this moment.
    @concurrent func hook() async -> String? { told.withLock { $0.trace }.flatMap(GitTrace.running) }
    static func == (a: GitRun, b: GitRun) -> Bool { a === b }
}

/// What came of asking git for something.
struct GitAnswer: Sendable {
    enum End: Equatable, Sendable {
        case exit(Int32)
        /// It took longer than it was given, and was stopped.
        case late
        /// A signal ended it.
        case stopped
        /// There is no git on this Mac.
        case missing
        case unstarted
        /// The fence was asked for and could not be put around it, so it was not started.
        case unfenced
    }
    var end: End
    /// It was stopped because the person said so, and not for the time it took. Then it ends `late` too.
    var halted = false
    /// What it printed, and what it said of itself. Hooks speak through the second.
    var output = Data()
    var said = Data()
    var ok: Bool { end == .exit(0) }
    /// Whether git answered a question of yes or no at all. One that was stopped or could not start has not said no.
    var told: Bool { end == .exit(0) || end == .exit(1) }
    /// The first line of what it printed.
    var line: String { String(decoding: output.prefix { $0 != 10 }, as: UTF8.self) }
    /// What it printed, by the zero bytes in it.
    var fields: [GitPath] {
        var parts = output.split(separator: 0, omittingEmptySubsequences: false).map { GitPath($0) }
        if parts.last?.isEmpty == true { parts.removeLast() }
        return parts
    }

    static let missing = "git was not found on this Mac."
    static let unstarted = "Could not start git."
    static let late = "git did not finish in time."
    static let unfenced = "git was not started: Keep to This Folder could not be put around it."
    static let halted = "Stopped."
    /// Why git was stopped, for one that ended `late`. `hook`: the one of the repository's that it was at.
    func unfinished(_ hook: String?) -> String { halted ? Self.halted : hook.map { "The repository's \($0) hook did not finish in time." } ?? Self.late }
    /// Why it did not work, in words: git's own line for it, which starts with "fatal:" or "error:", else `otherwise`.
    func fault(_ otherwise: String) -> String {
        switch end {
        case .missing: return Self.missing
        case .unstarted: return Self.unstarted
        case .unfenced: return Self.unfenced
        case .late: return Self.late
        case .exit, .stopped:
            let lines = Self.lines(said).map { TerminalText.plain($0, limit: 240) }
            return lines.last { $0.hasPrefix("fatal:") || $0.hasPrefix("error:") }.map { "git: " + $0 } ?? otherwise
        }
    }
    /// What a program wrote, line by line, as plain text: its last `limit` lines.
    static func lines(_ data: Data, limit: Int = 40) -> [String] {
        String(decoding: data.suffix(64 * 1024), as: UTF8.self).split(omittingEmptySubsequences: false, whereSeparator: \.isNewline)
            .map { plain(String($0)) }.filter { !$0.isEmpty }.suffix(limit)
    }
    /// One line without colours and other codes. The spaces it begins with stay: they say what belongs to what.
    private static func plain(_ line: String) -> String {
        var text = String(String.UnicodeScalarView(DevServerWatch.plain(line).unicodeScalars.filter { scalar in
            switch scalar.properties.generalCategory {
            case .format, .privateUse, .surrogate, .unassigned: false
            default: true
            }
        }))
        while text.last?.isWhitespace == true { text.removeLast() }
        return text.count > 400 ? text.prefix(399) + "…" : text
    }
}

/// Something that went wrong, in words for the person.
struct GitFault: Error, Equatable {
    let text: String
    init(_ text: String) { self.text = text }
}

/// One thing at a time in a repository: two sheets of this app never change one together.
actor GitQueue {
    static let shared = GitQueue()
    private var waiting: [String: [CheckedContinuation<Void, Never>]] = [:]

    private func enter(_ key: String) async {
        if waiting[key] == nil { waiting[key] = [] } else { await withCheckedContinuation { waiting[key]!.append($0) } }
    }
    private func leave(_ key: String) {
        if waiting[key]?.isEmpty == false { waiting[key]!.removeFirst().resume() } else { waiting[key] = nil }
    }
    nonisolated func alone<T: Sendable>(_ place: GitPlace, _ work: @Sendable () async -> T) async -> T {
        await enter(place.common)
        let result = await work()
        await leave(place.common)
        return result
    }
}

/// Runs git for the app. See the top of this file.
struct GitWork: Sendable {
    /// Puts the fence of Keep to This Folder around a command that may write in these folders and nowhere else: the
    /// command as it is where the chat has no fence, and nil when it has one that can't be put up. Then git isn't started.
    typealias Fence = @Sendable (_ command: [String], _ folders: [String]) -> [String]?

    var tool: String? = Git.tool()
    var shell = ChatShell.account
    var environment = env
    var patience: Duration = .seconds(180)
    /// What stops the one git that a commit or a merge is, when the person says so. The questions around it have none.
    var going: GitRun?
    /// The limit for the merge itself where it is another than `patience`: the checks stop it early.
    var mergePatience: Duration?
    /// How long it waits, in seconds, before it asks or tries once more to put a repository back. A Mac that has run out of
    /// open files, or of memory, starts no git for a while.
    var pauses = [0.5, 1, 2, 4, 8, 15]
    /// What puts a repository back waits longer: a Mac with a model at work is slow, and a folder left half way is worse
    /// than a wait. It has a limit at all because a filter of the project's can hang.
    var patient: GitWork {
        var work = self
        work.patience = max(patience, .seconds(600))
        work.going = nil
        return work
    }
    var fence: Fence = { command, _ in command }
    /// Moves a folder to the Trash. The checks put one of their own here.
    var trash: @Sendable (URL) throws -> Void = { try FileManager.default.trashItem(at: $0, resultingItemURL: nil) }

    /// Settings and variables that would send git to another repository, another index or other objects, or change what
    /// a path means. The person's shell files may set them for work of their own.
    static let redirecting = [
        "GIT_DIR", "GIT_WORK_TREE", "GIT_COMMON_DIR", "GIT_INDEX_FILE", "GIT_OBJECT_DIRECTORY", "GIT_ALTERNATE_OBJECT_DIRECTORIES",
        "GIT_NAMESPACE", "GIT_PREFIX", "GIT_CONFIG", "GIT_CONFIG_PARAMETERS", "GIT_CONFIG_COUNT", "GIT_SHALLOW_FILE", "GIT_GRAFT_FILE",
        "GIT_REPLACE_REF_BASE", "GIT_NO_REPLACE_OBJECTS", "GIT_ATTR_SOURCE", "GIT_QUARANTINE_PATH", "GIT_LITERAL_PATHSPECS",
        "GIT_GLOB_PATHSPECS", "GIT_NOGLOB_PATHSPECS", "GIT_ICASE_PATHSPECS", "GIT_MERGE_AUTOEDIT", "GIT_DEFAULT_HASH",
        "GIT_EXTERNAL_DIFF", "GIT_DIFF_OPTS", "GIT_REFLOG_ACTION", "GIT_TRACE", "GIT_TRACE_SETUP", "GIT_TRACE2", "GIT_TRACE2_PERF",
        "GIT_TRACE2_PARENT_SID", "GIT_TRACE2_PARENT_NAME",
    ]
    /// The app's own variables without git's: those are of whatever the app was started from. Where git's settings are is kept.
    private var values: [String: String] {
        var values = ChatEnvironment.make(environment, version: version)
            .filter { !$0.key.hasPrefix("GIT_") || $0.key.hasPrefix("GIT_CONFIG_") && $0.key != "GIT_CONFIG_PARAMETERS" && $0.key != "GIT_CONFIG_COUNT" }
        values["SHELLSTAR_EMBEDDED"] = nil
        // Nobody is there to answer a question, so git must not wait for one.
        values["GIT_TERMINAL_PROMPT"] = "0"
        return values
    }

    /// Runs git as a chat is run: through the account's shell. Nothing is asked, `patience` limits it, and what it prints
    /// goes to a private file. A `-C` with the folder belongs in the arguments.
    ///
    /// - Parameters:
    ///   - variables: set for git whatever the person's shell files say.
    ///   - fenced: the folders it may write in, for the fence; nil runs it without one. Only what runs no program of the
    ///     project's may go without: no hook, no filter, no merge driver.
    ///   - guarded: a line of shell that must hold right before git starts, with its own arguments. Else it ends with 97.
    ///     In `notes`, git's number is written when it starts, and the file for its end gets a new date when it is over,
    ///     for whoever comes after this app: that takes no room on a full disk.
    @concurrent func run(_ arguments: [String], variables: [String: String] = [:], input: Data? = nil, fenced: [String]?,
                         guarded: (line: String, arguments: [String], notes: URL)? = nil) async -> GitAnswer {
        guard let tool else { return GitAnswer(end: .missing) }
        var command = [tool] + arguments
        if let guarded {
            command = ["/bin/sh", "-c", "git=$1; number=$2; over=$3; count=$4; shift 4; " + guarded.line + " || exit 97; shift \"$count\"; "
                        + "/bin/sh -c 'echo $$ > \"$1\"; shift; exec \"$@\"' sh \"$number\" \"$git\" \"$@\"; code=$?; /usr/bin/touch \"$over\"; exit $code", "sh",
                       tool, guarded.notes.appendingPathComponent(GitRecord.process).path, guarded.notes.appendingPathComponent(GitRecord.over).path,
                       String(guarded.arguments.count)] + guarded.arguments + arguments
        }
        if let fenced {
            guard let inside = fence(command, fenced), !inside.isEmpty else { return GitAnswer(end: .unfenced) }
            command = inside
        }
        // git's words for a fault are looked for by their first word, which it translates. An editor would wait for ever.
        let own = ["LANGUAGE": "en", "GIT_TERMINAL_PROMPT": "0", "GIT_EDITOR": "true", "GIT_SEQUENCE_EDITOR": "true"].merging(variables) { $1 }
        let outer = Self.redirecting.flatMap { ["-u", $0] } + own.sorted { $0.key < $1.key }.map { $0.key + "=" + $0.value }
        // A shell's own files may print before git does. What comes before this mark is not git's.
        let mark = "shellstar-" + UUID().uuidString
        let script = "printf '%s\\n' \"$1\"; printf '%s\\n' \"$1\" >&2; shift; exec \"$@\""
        let values = values
        let home = values["HOME"].flatMap { $0.hasPrefix("/") && folder($0) ? $0 : nil } ?? "/"
        var answer = await Self.launch(shell.path, shell.arguments(["/bin/sh", "-c", script, "sh", mark, "/usr/bin/env"] + outer + command),
                                       environment: values, directory: home, input: input, patience: patience, going: going)
        guard let output = Self.after(mark, answer.output), let said = Self.after(mark, answer.said) else {
            // The shell ended or was stopped before it came to git.
            return GitAnswer(end: answer.end == .late ? .late : .unstarted, said: answer.said)
        }
        answer.output = output
        answer.said = said
        return answer
    }
    private static func after(_ mark: String, _ data: Data) -> Data? {
        data.range(of: Data((mark + "\n").utf8)).map { Data(data[$0.upperBound...]) }
    }

    /// Asks git something, and leaves the repository as it is: no hooks, no file watcher, no optional locks, no other
    /// programs. Where git runs a filter over the files (`filtered`), a question that reads them goes the way of `run`.
    ///
    /// - Parameters:
    ///   - files: whether the answer depends on what is in the files now.
    ///   - passive: nobody clicked. Then nothing of the repository is followed that could name a program: no attributes.
    ///   - index: another index than the repository's.
    ///   - objects: a folder for the objects git writes to work something out, so that the repository gets none.
    @concurrent func ask(_ arguments: [String], _ place: GitPlace, files: Bool = false, passive: Bool = false, index: String? = nil,
                         objects: URL? = nil, input: Data? = nil) async -> GitAnswer {
        guard let tool else { return GitAnswer(end: .missing) }
        var settings = ["-c", "core.fsmonitor=false", "-c", "core.hooksPath=/dev/null", "-c", "log.showSignature=false",
                        "-c", "gc.auto=0", "-c", "maintenance.auto=false", "-c", "submodule.recurse=false"]
        if passive { settings += ["-c", "core.attributesFile=/dev/null", "-c", "merge.default=text", "--attr-source=" + place.emptyTree] }
        // git is told which repository to read, the one looked at here. Left to search, it can settle on another.
        let all = ["-C", place.top, "--git-dir=" + place.data, "--work-tree=" + place.top, "--no-optional-locks"] + settings + arguments
        var own = ["GIT_NO_LAZY_FETCH": "1"]
        own["GIT_INDEX_FILE"] = index
        if let objects {
            own["GIT_OBJECT_DIRECTORY"] = objects.path
            // A list with colons between, so a path is quoted.
            let quoted = (place.common + "/objects").replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"")
            own["GIT_ALTERNATE_OBJECT_DIRECTORIES"] = "\"" + quoted + "\""
        }
        if files && place.filtered && !passive { return await run(all, variables: own, input: input, fenced: [place.top, place.common]) }
        var values = values.merging(own) { $1 }
        values["LANGUAGE"] = "en"
        return await Self.launch(tool, all, environment: values, directory: "/", input: input, patience: patience)
    }

    /// The folder's place in its repository, with what only git can tell of it. Nil as `GitPlace.of` says.
    func place(_ folder: String) async -> GitPlace? {
        guard var place = GitPlace.of(folder) else { return nil }
        place.filtered = await filters(place)
        return place
    }
    /// Whether git would run a program over the files as it reads or merges them: one is set up, and something says for
    /// which files.
    func filters(_ place: GitPlace) async -> Bool {
        let set = await ask(["config", "--name-only", "-z", "--get-regexp", "^(filter\\..*\\.(clean|smudge|process)|merge\\..*\\.driver|merge\\.default)$"], place)
        // 1: nothing of the name is set.
        if set.end == .exit(1) { return false }
        // A driver for every file needs no attribute to name it.
        if !set.ok || set.fields.contains(where: { $0.text == "merge.default" }) { return true }
        let named = await ask(["config", "-z", "--path", "--get", "core.attributesFile"], place)
        let usual = (values["XDG_CONFIG_HOME"].flatMap { $0.isEmpty ? nil : $0 } ?? (values["HOME"] ?? home) + "/.config") + "/git/attributes"
        let inside = await ask(["ls-files", "-z", "--cached", "--others", "--exclude-standard", "--", ":(top,glob)**/.gitattributes"], place)
        guard inside.ok else { return true }
        let files = [place.common + "/info/attributes", named.ok ? named.fields.first?.text ?? usual : usual] + inside.fields.map(place.file)
        return files.contains { path in
            guard let data = fm.contents(atPath: path) else { return false }
            let text = String(decoding: data, as: UTF8.self)
            return text.contains("filter=") || text.contains("merge=")
        }
    }
    /// Whether git is new enough: 2.38 for `git merge-tree --write-tree`.
    func atLeast(_ major: Int, _ minor: Int) async -> Bool? {
        guard let tool else { return nil }
        let answer = await Self.launch(tool, ["--version"], environment: values, directory: "/", input: nil, patience: patience)
        let parts = answer.line.split(separator: " ").dropFirst(2).first?.split(separator: ".").compactMap { Int($0) } ?? []
        guard answer.ok, parts.count >= 2 else { return nil }
        return (parts[0], parts[1]) >= (major, minor)
    }

    // MARK: The process

    /// A folder of one run's own, which only this account can open.
    static func scratch(in folder: URL = fm.temporaryDirectory) -> URL? {
        let url = folder.appendingPathComponent("shellstar-" + UUID().uuidString)
        do { try fm.createDirectory(at: url, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700]) } catch { return nil }
        return url
    }

    @concurrent private static func launch(_ path: String, _ arguments: [String], environment: [String: String], directory: String,
                                           input: Data?, patience: Duration, going: GitRun? = nil) async -> GitAnswer {
        guard let scratch = scratch() else { return GitAnswer(end: .unstarted) }
        defer { try? fm.removeItem(at: scratch) }
        let out = scratch.appendingPathComponent("out"), err = scratch.appendingPathComponent("err"), feed = scratch.appendingPathComponent("in")
        guard fm.createFile(atPath: out.path, contents: nil), fm.createFile(atPath: err.path, contents: nil),
              let output = FileHandle(forWritingAtPath: out.path), let said = FileHandle(forWritingAtPath: err.path) else { return GitAnswer(end: .unstarted) }
        defer {
            try? output.close()
            try? said.close()
        }
        let process = Process(), command = FileMask.handing([path] + arguments)
        process.executableURL = URL(fileURLWithPath: command[0])
        process.arguments = Array(command.dropFirst())
        process.environment = environment
        process.currentDirectoryURL = URL(fileURLWithPath: directory)
        if let input {
            guard (try? input.write(to: feed)) != nil, let handle = FileHandle(forReadingAtPath: feed.path) else { return GitAnswer(end: .unstarted) }
            process.standardInput = handle
        } else { process.standardInput = FileHandle.nullDevice }
        // To files, not to a pipe: something a hook leaves running would hold a pipe open for ever.
        process.standardOutput = output
        process.standardError = said
        let ended = OSAllocatedUnfairLock(initialState: false), late = OSAllocatedUnfairLock(initialState: false)
        let guarding = OSAllocatedUnfairLock<Task<Void, Never>?>(initialState: nil)
        let started: Bool = await withCheckedContinuation { done in
            process.terminationHandler = { _ in
                ended.withLock { $0 = true }
                done.resume(returning: true)
            }
            do { try process.run() } catch {
                process.terminationHandler = nil
                done.resume(returning: false)
                return
            }
            let pid = process.processIdentifier
            let watch = Task.detached {
                // A Mac that sleeps does not use up the time.
                let clock = SuspendingClock(), deadline = clock.now + patience
                while clock.now < deadline, going?.stopped != true {
                    if ended.withLock({ $0 }) { return }
                    try? await Task.sleep(for: min(.milliseconds(going == nil ? 500 : 100), deadline - clock.now))
                }
                guard !ended.withLock({ $0 }), let entry = ProcessTree.entry(pid) else { return }
                late.withLock { $0 = true }
                await stop(entry)
            }
            guarding.withLock { $0 = watch }
        }
        if let input = process.standardInput as? FileHandle, input !== FileHandle.nullDevice { try? input.close() }
        guard started else { return GitAnswer(end: .unstarted) }
        var answer = GitAnswer(end: process.terminationReason == .exit ? .exit(process.terminationStatus) : .stopped)
        if late.withLock({ $0 }) {
            answer.end = .late
            answer.halted = going?.stopped == true
            // The shell may be gone before the git it started. Whoever reads this answer goes on in the same repository, so
            // nothing of it may run any more.
            await guarding.withLock { $0 }?.value
        }
        guard let printed = try? Data(contentsOf: out), let words = try? Data(contentsOf: err) else { return GitAnswer(end: .stopped) }
        answer.output = printed
        answer.said = words
        return answer
    }

    /// Stops git as Control-C in a terminal does: git takes its locks away, and a hook puts back what it had moved out of
    /// its way. What does not end for that is ended as a chat is.
    /// `others`: what of it is known already, for a leader that is no shell of the app's.
    static func stop(_ leader: ProcessEntry, with others: [ProcessEntry] = []) async {
        var family = others
        /// What runs of it now, in one look: what still carries the shell's number, and what those that were found before have
        /// started. The shell may have started git at the very moment it was told to stop, and be gone since.
        func running() -> [ProcessEntry] {
            let table = ProcessTree.table(), found = ProcessTree.left(by: leader, in: table) + ProcessTree.survivors(of: family, in: table)
            family = Array(Set(family + found))
            return Array(Set(found))
        }
        var told: Set<ProcessEntry> = []
        for _ in 0 ..< 60 {
            let now = running()
            guard !now.isEmpty else { return }
            for entry in now where told.insert(entry).inserted && ProcessTree.alive(entry) { kill(entry.pid, SIGINT) }
            try? await Task.sleep(for: .milliseconds(50))
        }
        for grace in [Duration.seconds(4), .seconds(2), .seconds(2)] {
            let now = running()
            guard !now.isEmpty else { return }
            await ProcessTree.end(ProcessTree.Targets(leftovers: now), grace: grace)
        }
    }
}
