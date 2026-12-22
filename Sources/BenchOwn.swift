import Darwin
import Foundation
import Synchronization

// The benchmark of the person's own work: a turn that went well becomes a task of the Harness Benchmark, so that it can
// say which harness and model solve this person's work on this Mac.
//
// A kept task is a copy of the person's code. Four rules follow from that, and each has its checks:
// - It stays on this Mac: its folder is for this account only and in no backup, and nothing of it is in an export, which
//   has numbers alone and calls the tasks Task 1, Task 2 (`OwnExport`).
// - Files whose names say that they hold a secret are never in it (`ProjectNeeds.secret`), wherever they came from.
// - It is kept only when it can tell a good answer from none: the project's own check fails without the change and passes
//   twice with it, in the benchmark's sandbox (`OwnTrial`).
// - The answer is out of a harness's reach: the tests that the turn changed are not in the copy it gets, and the project
//   itself, the app's copies and the harnesses' records of chats can't be read from a run (`OwnPlaces`, `OwnSeal`).
//
// Solved is what passes the check, with the tests as the turn left them and all others as they were: in the verifier's
// copy nothing that a harness did to a test, to the runner's settings or to a taken folder counts (`OwnVerifier`).

// MARK: A task

/// One of the person's own tasks: a task of the benchmark, and where it came from.
struct OwnTask: Identifiable, Equatable, Sendable {
    /// What the benchmark's own tasks don't have, under `own` in its `task.json`.
    struct Origin: Equatable, Sendable, Codable {
        /// The project's folder. It never leaves this file: a run must not be able to read it.
        var project: String
        var kept: Date
        /// The harness of the chat it was kept from.
        var harness: String
        /// The project's check: what the person typed, and the minutes it may take.
        var command: String
        var minutes: Int
        /// The tests that the turn changed. They are in `tests/`, laid at their own paths only to check a result, and
        /// the ones it deleted.
        var tests: [String] = []
        var gone: [String] = []
        /// The other files that the turn deleted, which `solution/` can't hold.
        var deleted: [String] = []
        /// The folders taken along that are not in git, such as `node_modules`.
        var taken: [String] = []
        /// What was left out, by its path in the project, up to `OwnTask.names` of them, and how many there were.
        var left: [String] = []
        var leftCount = 0
    }
    var task: BenchTask
    var origin: Origin

    static let names = 20

    var id: String { task.id }
    var title: String { task.title }
    /// The project as the person calls it.
    var project: String { (origin.project as NSString).lastPathComponent }
    var check: ProjectCheck { ProjectCheck(command: origin.command, minutes: origin.minutes) }

    /// `task.json` is the benchmark's own, with these beside it. `exit`: passed means that the command ended with 0, as
    /// a project's check says no score. `overlay`: `tests/` is laid at its own paths and not in `hidden_tests/`.
    private struct File: Codable {
        struct Flags: Codable { var exit: Bool?; var overlay: Bool? }
        var own: Origin
        var verify: Flags
    }

    /// Reads a task's folder. Throws a sentence for the person where it is not whole.
    static func read(_ folder: URL) throws -> OwnTask {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        guard let data = try? Data(contentsOf: folder.appendingPathComponent("task.json")) else { throw OwnFault.broken("Its task.json can't be read.") }
        guard var task = try? decoder.decode(BenchTask.self, from: data), let file = try? decoder.decode(File.self, from: data),
              task.id == folder.lastPathComponent, BenchOwn.valid(task.id), file.verify.exit == true, file.verify.overlay == true else {
            throw OwnFault.broken("Its task.json is not one of a task.")
        }
        task.folder = folder
        let own = file.own, result = OwnTask(task: task, origin: own)
        guard [task.repository, task.hidden, task.solution].allSatisfy({ ProjectNeeds.kind($0.path) == .folder }),
              (try? task.instruction()).map({ !$0.isEmpty }) == true else { throw OwnFault.broken("Some of its files are missing.") }
        guard result.check.sound, task.timeout > 0, task.maxTurns > 0, own.project.hasPrefix("/"), own.taken.allSatisfy(ProjectNeeds.names.contains),
              (own.tests + own.gone + own.deleted).allSatisfy(OwnTree.sound) else { throw OwnFault.broken("Its task.json is not one of a task.") }
        return result
    }
    /// Writes `task.json`, for this account only.
    func write() throws {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        func object(_ value: some Encodable) throws -> [String: Any] {
            (try JSONSerialization.jsonObject(with: encoder.encode(value))) as? [String: Any] ?? [:]
        }
        var whole = try object(task)
        whole.merge(try object(File(own: origin, verify: .init()))) { old, _ in old }
        var verify = whole["verify"] as? [String: Any] ?? [:]
        verify["exit"] = true
        verify["overlay"] = true
        whole["verify"] = verify
        let data = try JSONSerialization.data(withJSONObject: whole, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
        let url = task.folder.appendingPathComponent("task.json")
        try data.write(to: url, options: .atomic)
        try fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
    }
}

/// Why a task can't be made, or read, in a sentence.
enum OwnFault: LocalizedError, Equatable {
    /// The turn left the files as they were.
    case unchanged
    /// There are no pictures of the project from before the turn or after it.
    case pictures(String)
    /// A file whose name can't be kept.
    case name(String)
    case words
    case check
    case room
    case write(String)
    case broken(String)
    var errorDescription: String? {
        switch self {
        case .unchanged: "This turn changed no files."
        case .pictures(let why): why
        case .name(let name): "A file is called “\(name)”, which can't be kept."
        case .words: "Write what the task is."
        case .check: "Set a check for this project first."
        case .room: "There is too little space left on this Mac to keep it."
        case .write(let why): "Can't write the task: \(why)"
        case .broken(let why): why
        }
    }
}

/// The project as it was before the turn, or before the chat, and as it was after it. Undo's pictures (`TurnUndo.takeOut`)
/// in the app; the checks put their own folders in their place. Each writes the files into a folder that is not there
/// yet, and says what was left out of it, by its path.
struct OwnPictures: Sendable {
    var before: @Sendable (URL) async throws -> [String]
    var after: @Sendable (URL) async throws -> [String]
}

/// What the person chose in the sheet.
struct OwnDraft: Sendable {
    var title: String
    var words: String
    var project: String
    var harness: String
    var check: ProjectCheck
    /// How long the turn took, or the turns from the first on, in seconds. Nil where it is not known.
    var seconds: Double?
    var take: [String] = []
    var pictures: OwnPictures
}

// MARK: The person's tasks

/// The folder of the person's own tasks, each in one of its own: `~/Library/Application Support/Shellstar/Benchmark`.
struct BenchOwn: Sendable {
    /// The suite's id in a plan and in a result: by it a result is known as one of the person's own tasks.
    static let suite = "own"
    static let title = "My Tasks"
    static let prefix = "own-"
    /// A task that is being made. Never listed, and swept away when the app was quit in the middle.
    private static let making = ".new-"
    /// The space the Mac must have left before a task is made.
    static let free: Int64 = 3_000_000_000

    let root: URL
    init(_ root: URL = BenchOwn.standard) { self.root = root }

    /// `SHELLSTAR_OWN_TASKS` names another place, for the checks. Their program has no bundle, and looks at nobody's tasks
    /// without it either.
    static var standard: URL {
        if let path = env["SHELLSTAR_OWN_TASKS"], path.hasPrefix("/") { return URL(fileURLWithPath: path) }
        guard Bundle.main.bundlePath.hasSuffix(".app") else { return fm.temporaryDirectory.appendingPathComponent("shellstar-own-tasks-\(getpid())") }
        return homeURL.appendingPathComponent("Library/Application Support/Shellstar/Benchmark")
    }
    /// A task's folder, written in the same way whether it is there or not.
    func place(_ id: String) -> URL { URL(fileURLWithPath: root.path + "/" + id, isDirectory: true) }
    static func valid(_ id: String) -> Bool { id.hasPrefix(prefix) && id.count > prefix.count && BenchSuite.name(id) }
    static func identifier() -> String { prefix + BenchTask.nonce() + BenchTask.nonce() }

    /// A task that is there and can't be run, with why.
    struct Broken: Equatable, Sendable, Identifiable {
        var id: String
        var title: String
        var why: String
    }
    struct Listing: Equatable, Sendable {
        /// The newest first.
        var tasks: [OwnTask] = []
        var broken: [Broken] = []
    }

    /// Every task by itself: one that can't be read is said so, and keeps no other from running.
    func list() -> Listing {
        var listing = Listing()
        for name in ((try? fm.contentsOfDirectory(atPath: root.path)) ?? []).sorted() where Self.valid(name) {
            let folder = place(name)
            do { listing.tasks.append(try OwnTask.read(folder)) } catch {
                let object = (try? Data(contentsOf: folder.appendingPathComponent("task.json"))).flatMap { try? JSONSerialization.jsonObject(with: $0) }
                let title = ((object as? [String: Any])?["title"] as? String).flatMap(Self.name)
                listing.broken.append(Broken(id: name, title: title ?? "A task without a name", why: error.localizedDescription))
            }
        }
        listing.tasks.sort { ($0.origin.kept, $0.id) > ($1.origin.kept, $1.id) }
        return listing
    }

    /// The tasks as a suite of the benchmark, the oldest first, so that a task that is added comes last. Its version
    /// never changes: a task keeps its files as they were kept, and a result goes on with the tasks it has.
    static func suite(_ tasks: [OwnTask], in root: URL) -> BenchSuite {
        BenchSuite(id: suite, version: 1, title: title, tasks: tasks.sorted { ($0.origin.kept, $0.id) < ($1.origin.kept, $1.id) }.map(\.task), folder: root)
    }

    /// A task's name as it can be shown: one line, not empty.
    static func name(_ text: String) -> String? {
        let line = TerminalText.plain(text.split(whereSeparator: \.isNewline).first.map(String.init) ?? "", limit: 120).trimmingCharacters(in: .whitespaces)
        return line.isEmpty ? nil : line
    }
    func rename(_ id: String, _ title: String) throws {
        guard Self.valid(id), let title = Self.name(title) else { throw OwnFault.broken("A task needs a name.") }
        var task = try OwnTask.read(place(id))
        task.task.title = title
        try task.write()
    }
    /// Removes a task for good. Its results stay.
    func delete(_ id: String) throws {
        guard Self.valid(id) else { throw OwnFault.broken("“\(id)” is not a task.") }
        let folder = place(id)
        BenchSandbox.remove(folder)
        guard ProjectNeeds.kind(folder.path) == .nothing else { throw OwnFault.write("“\(id)” could not be removed.") }
    }
    /// How many bytes a task's files have. On the disk it is less where they are still as the project's.
    @concurrent func size(_ id: String) async -> Int64 {
        guard Self.valid(id) else { return 0 }
        return await ProjectNeeds.size(of: id, in: root.path)
    }
    /// Takes away what was being made when the app was quit. Asked before any is made.
    func sweep() {
        for name in (try? fm.contentsOfDirectory(atPath: root.path)) ?? [] where name.hasPrefix(Self.making) {
            if !Self.busy.withLock({ $0.contains(name) }) { BenchSandbox.remove(root.appendingPathComponent(name)) }
        }
    }
    private static let busy = Mutex<Set<String>>([])

    // MARK: Making one

    /// Makes a task out of the two pictures, beside the kept ones and not one of them yet: `keep` makes it one, and
    /// `drop` takes it away.
    static func sound(_ draft: OwnDraft) throws(OwnFault) {
        if draft.words.allSatisfy(\.isWhitespace) { throw .words }
        if !draft.check.sound { throw .check }
    }
    @concurrent func make(_ draft: OwnDraft, id: String = BenchOwn.identifier(), git: String? = Git.tool()) async throws -> OwnTask {
        try Self.sound(draft)
        let words = draft.words.trimmingCharacters(in: .whitespacesAndNewlines)
        guard Self.valid(id), draft.project.hasPrefix("/") else { throw OwnFault.broken("The project's folder is not known.") }
        try open()
        guard Self.room(root) > Self.free else { throw OwnFault.room }
        let folder = root.appendingPathComponent(Self.making + id)
        Self.busy.withLock { _ = $0.insert(folder.lastPathComponent) }
        do {
            return try await make(draft, words: words, id: id, in: folder, git: git)
        } catch {
            clear(folder)
            throw error as? OwnFault ?? .write(error.localizedDescription)
        }
    }
    private func make(_ draft: OwnDraft, words: String, id: String, in folder: URL, git: String?) async throws -> OwnTask {
        let made = folder.appendingPathComponent(id, isDirectory: true), after = folder.appendingPathComponent("after")
        try fm.createDirectory(at: made, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let repository = made.appendingPathComponent("repo"), tests = made.appendingPathComponent("tests"), solution = made.appendingPathComponent("solution")
        var left = try await draft.pictures.before(repository)
        left += try await draft.pictures.after(after)
        guard [repository, after].allSatisfy({ ProjectNeeds.kind($0.path) == .folder }) else {
            throw OwnFault.pictures("No copy of the files from before this turn.")
        }
        // Undo's pictures have none of these. It is not taken on trust: whatever has such a name goes.
        left += ProjectNeeds.prune(repository.path, repositories: true) + ProjectNeeds.prune(after.path, repositories: true)

        let change = try OwnTree.change(from: repository, to: after)
        guard !change.changed.isEmpty || !change.deleted.isEmpty else { throw OwnFault.unchanged }
        let hidden = Set(CheckTests.among(change.changed + change.deleted, folder: draft.project, command: draft.check.command))
        for place in [tests, solution] { try fm.createDirectory(at: place, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700]) }
        for path in change.changed {
            let target = hidden.contains(path) ? tests : solution
            try ProjectNeeds.clear(path, in: target.path)
            try ProjectNeeds.clone(after.path + "/" + path, to: target.path + "/" + path)
        }
        BenchSandbox.remove(after)

        // What git leaves out and the check may need. A name that the picture has is a part of the project.
        var taken: [String] = []
        let there = await ProjectNeeds.find(in: draft.project, git: git)
        for name in draft.take where there.contains(name) && ProjectNeeds.kind(repository.path + "/" + name) == .nothing {
            left += try ProjectNeeds.take(name, from: draft.project, to: repository.path)
            taken.append(name)
        }
        left += ProjectNeeds.placed.filter { ProjectNeeds.kind(draft.project + "/" + $0) == .folder }

        try Data((words + "\n").utf8).write(to: made.appendingPathComponent("instruction.md"))
        let names = Array(NSOrderedSet(array: left)) as? [String] ?? []
        let origin = OwnTask.Origin(project: draft.project, kept: Date(timeIntervalSince1970: Date().timeIntervalSince1970.rounded(.down)), harness: draft.harness,
                                    command: draft.check.command, minutes: draft.check.minutes,
                                    tests: change.changed.filter(hidden.contains), gone: change.deleted.filter(hidden.contains),
                                    deleted: change.deleted.filter { !hidden.contains($0) }, taken: taken,
                                    left: Array(names.prefix(OwnTask.names)), leftCount: names.count)
        var task = BenchTask(id: id, title: Self.name(draft.title) ?? Self.name(words) ?? "Task", version: 1, language: "", difficulty: "",
                             timeout: Self.limit(draft.seconds), maxTurns: 150,
                             verify: .init(command: [draft.check.command], timeout: draft.check.minutes * 60))
        task.minutes = draft.seconds.map { max(1, $0 / 60) }
        task.folder = made
        try OwnTask(task: task, origin: origin).write()
        // As it reads from the disk, which is how a benchmark gets it: what is tried is what is kept.
        return try OwnTask.read(made)
    }
    /// Seconds a harness has: three times what the turn took, and at least twenty minutes, as the benchmark's own tasks
    /// have; an hour at the most.
    static func limit(_ seconds: Double?) -> Int { Int(min(max((seconds ?? 0) * 3, 1_200), 3_600)) }

    /// A task that was made and tried becomes one of the person's.
    func keep(_ made: OwnTask) throws -> OwnTask {
        let making = made.task.folder.deletingLastPathComponent(), place = place(made.id)
        guard making.lastPathComponent == Self.making + made.id, ProjectNeeds.kind(place.path) == .nothing else { throw OwnFault.write("It is there already.") }
        // In one step: a task is there whole or not at all.
        guard Darwin.rename(made.task.folder.path, place.path) == 0 else { throw OwnFault.write(String(cString: strerror(errno))) }
        clear(making)
        return try OwnTask.read(place)
    }
    /// It was not kept: nothing of it stays.
    func drop(_ made: OwnTask) {
        let making = made.task.folder.deletingLastPathComponent()
        guard making.lastPathComponent == Self.making + made.id else { return }
        clear(making)
    }
    private func clear(_ making: URL) {
        BenchSandbox.remove(making)
        Self.busy.withLock { _ = $0.remove(making.lastPathComponent) }
    }

    /// The folder itself: for this account only, and in no backup.
    private func open() throws {
        do {
            try fm.createDirectory(at: root, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            try fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: root.path)
            var values = URLResourceValues(), place = root
            values.isExcludedFromBackup = true
            try place.setResourceValues(values)
        } catch { throw OwnFault.write(error.localizedDescription) }
        sweep()
    }
    private static func room(_ url: URL) -> Int64 {
        var info = statfs()
        return statfs(url.path, &info) == 0 ? Int64(info.f_bavail) * Int64(info.f_bsize) : .max
    }

    // MARK: Trying and keeping

    enum Outcome: Equatable, Sendable {
        case kept(OwnTask)
        case refused(OwnRefusal)
        case stopped
    }
    /// Try and Keep: makes the task, tries it, and keeps it only when it can tell a good answer from none. Whatever else
    /// happens, nothing of it stays.
    @concurrent func keep(_ draft: OwnDraft, trial: OwnTrial, id: String = BenchOwn.identifier(), git: String? = Git.tool(), stop: CheckStop = CheckStop(),
                          say: @escaping @Sendable (OwnTrial.Step) async -> Void = { _ in }) async -> Outcome {
        await say(.without)
        let made: OwnTask
        do { made = try await make(draft, id: id, git: git) } catch { return .refused(OwnRefusal(error)) }
        switch await trial.run(made, stop: stop, say: say) {
        case .good: break
        case .refused(let why): drop(made); return .refused(why)
        case .stopped: drop(made); return .stopped
        }
        // Stopped at the last moment: the person does not want it.
        guard stop.asked == nil else { drop(made); return .stopped }
        do { return .kept(try keep(made)) } catch {
            drop(made)
            return .refused(OwnRefusal(error))
        }
    }
}

// MARK: What a turn changed

/// Two folders compared, file by file: what differs, whoever changed it and in how many turns.
enum OwnTree {
    struct Change: Equatable, Sendable {
        /// Files and links that are new or not the same any more, by their paths, in order.
        var changed: [String] = []
        var deleted: [String] = []
    }
    static func change(from before: URL, to after: URL) throws -> Change {
        let old = try files(before), new = try files(after)
        var change = Change()
        for path in new.sorted() where !old.contains(path) || !same(before.path + "/" + path, after.path + "/" + path) { change.changed.append(path) }
        change.deleted = old.subtracting(new).sorted()
        return change
    }
    /// Every file and link below a folder, and none of what a link leads to.
    static func files(_ folder: URL) throws -> Set<String> {
        var found = Set<String>()
        let read = try ProjectNeeds.walk(folder.path) { path, kind in
            if kind == .file || kind == .link {
                guard sound(path) else { throw OwnFault.name(TerminalText.plain((path as NSString).lastPathComponent, limit: 60)) }
                found.insert(path)
            }
            return true
        }
        guard read else { throw OwnFault.write("A folder can't be read.") }
        return found
    }
    /// A path below a folder: no step up, no empty step, and nothing in it that can't be shown.
    static func sound(_ path: String) -> Bool {
        !path.isEmpty && !path.hasPrefix("/") && printable(path)
            && path.split(separator: "/", omittingEmptySubsequences: false).allSatisfy { !$0.isEmpty && $0 != "." && $0 != ".." }
    }
    /// The same kind, the same text or target, and both to be run or neither.
    static func same(_ a: String, _ b: String) -> Bool {
        let kind = ProjectNeeds.kind(a)
        guard kind == ProjectNeeds.kind(b) else { return false }
        switch kind {
        case .link: return (try? fm.destinationOfSymbolicLink(atPath: a)) == (try? fm.destinationOfSymbolicLink(atPath: b))
        case .file:
            var one = stat(), other = stat()
            guard lstat(a, &one) == 0, lstat(b, &other) == 0, one.st_size == other.st_size,
                  (one.st_mode & 0o100) == (other.st_mode & 0o100) else { return false }
            return fm.contentsEqual(atPath: a, andPath: b)
        case .nothing: return true
        default: return false
        }
    }
}

// MARK: The trial

/// Why a task was not kept, as the sheet says it.
struct OwnRefusal: Equatable, Sendable {
    var title: String
    var text: String
    /// The end of what the check printed, where that says more.
    var output: String?

    init(_ title: String, _ text: String, output: String? = nil) {
        self.title = title
        self.text = text
        self.output = output
    }
    init(_ error: Error) { self.init("Not kept", error.localizedDescription) }
}

/// Tries a task before it is kept, as the benchmark will check it: in its sandbox, each time in a fresh copy, once
/// without the change and twice with it.
struct OwnTrial: Sendable {
    enum Step: Equatable, Sendable { case without, with(Int) }
    enum End: Equatable, Sendable {
        case good
        case refused(OwnRefusal)
        case stopped
    }
    var shell = ChatShell.account
    /// What a chat's programs start with (`ChatEnvironment.make`).
    var environment: [String: String]
    /// Where the copies are made: the benchmark's own place.
    var root = BenchSandbox.root
    /// What the check can't read while it runs, as in a benchmark: `OwnPlaces.all`.
    var hidden: [URL] = []
    /// How long a check may take. The checks of the app put less.
    var limit: @Sendable (ProjectCheck) -> Duration = { .seconds($0.minutes * 60) }

    @concurrent func run(_ task: OwnTask, stop: CheckStop = CheckStop(), say: @escaping @Sendable (Step) async -> Void = { _ in }) async -> End {
        let run = "keep-" + BenchTask.nonce()
        defer { BenchSandbox.remove(root.appendingPathComponent(run)) }
        await say(.without)
        let without = await once(task, change: false, BenchSandbox.Cell(run: run, task: task.id, harness: "without", repeat: 1, root: root), stop)
        if stop.asked != nil { return .stopped }
        guard let without else { return .refused(Self.unmade) }
        if without.clean {
            return .refused(OwnRefusal("Not kept: the check passes without the change too",
                                       "So it can't tell a good answer from none. Add a test for it, and keep that turn."))
        }
        // It has to fail, and not merely come to no result. One that ends with 0 while its tests failed counts as failed.
        guard without.failed || without.contradicted else { return .refused(Self.unsure(without, task)) }
        var passed = 0
        for turn in 1 ... 2 {
            await say(.with(turn))
            let with = await once(task, change: true, BenchSandbox.Cell(run: run, task: task.id, harness: "with", repeat: turn, root: root), stop)
            if stop.asked != nil { return .stopped }
            guard let with else { return .refused(Self.unmade) }
            guard with.clean || with.failed || with.contradicted else { return .refused(Self.unsure(with, task)) }
            if with.clean { passed += 1; continue }
            if passed == 0 {
                return .refused(OwnRefusal("Not kept: the check doesn't pass in the benchmark", "Its sandbox has no network." + Self.left(task), output: with.output))
            }
            return .refused(OwnRefusal("Not kept: it passed once and failed once", "A check like that can't be trusted.", output: with.output))
        }
        return .good
    }

    /// The check on a fresh copy, with the change or without. Nil when the copy could not be made.
    private func once(_ task: OwnTask, change: Bool, _ cell: BenchSandbox.Cell, _ stop: CheckStop) async -> CheckRun? {
        guard BenchSandbox.inside(cell.folder, root: root) else { return nil }
        do {
            BenchSandbox.remove(cell.folder)
            try fm.createDirectory(at: cell.temporary, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            try ProjectNeeds.clone(task.task.repository.path, to: cell.work.path)
            if change { try Self.solve(task, in: cell.work) }
        } catch { return nil }
        defer { BenchSandbox.remove(cell.folder) }
        return await OwnVerifier.verify(task, cell: cell, shell: shell, environment: environment, hidden: hidden, limit: limit, stop: stop).run
    }
    /// Lays the turn's own change over a copy.
    static func solve(_ task: OwnTask, in copy: URL) throws {
        try OwnVerifier.lay(OwnTree.files(task.task.solution).sorted(), from: task.task.solution, over: copy)
        for path in task.origin.deleted { try ProjectNeeds.clear(path, in: copy.path) }
    }

    private static let unmade = OwnRefusal("Not kept", "The copy to try it in could not be made.")
    private static func unsure(_ run: CheckRun, _ task: OwnTask) -> OwnRefusal {
        let why = run.detail ?? (run.state == .late ? "A task needs a check that comes to an end." : "The benchmark looks for programs as your shell does.")
        let said = run.words.prefix(1).lowercased() + run.words.dropFirst()
        return OwnRefusal("Not kept: " + (run.state == .late ? "the check " + said : said), why, output: run.output.isEmpty ? nil : run.output)
    }
    /// What the copy lacks, where the check may have failed for want of it.
    private static func left(_ task: OwnTask) -> String {
        guard let first = task.origin.left.first else { return "" }
        let others = task.origin.leftCount - 1
        return " And the copy leaves out \(first)" + (others == 0 ? "." : others == 1 ? " and 1 more." : " and \(others) more.")
    }
}

// MARK: Checking a result

/// Runs a task's check on a run's work, in a copy of its own, after the harness has gone. The copy has the harness's
/// work and the turn's tests, and nothing that would let the work pass by any other way than being right:
/// - Every test is as the turn left it, or as it was. One that the harness changed or deleted is put back, and one that
///   it added goes: each harness is measured by the same ones.
/// - So are the files that say what runs: the runner's settings, the file and the scripts that the command comes from,
///   and the package manager's own settings, which can put another program in a test's place.
/// - The folders taken along are the task's, not the ones the harness worked with.
enum OwnVerifier {
    /// Settings that a package manager reads in a project's folder and that can change what a command runs.
    static let settings: Set<String> = [".npmrc", ".pnpmrc", ".yarnrc", ".yarnrc.yml", ".pnp.cjs", ".pnp.loader.mjs", "bunfig.toml", ".bunfig.toml", ".node-version",
                                        ".nvmrc", ".tool-versions", "mise.toml", ".mise.toml", ".envrc", ".cargo/config.toml", ".cargo/config",
                                        "pip.conf", "sitecustomize.py", "usercustomize.py"]

    /// The verdict for the benchmark, and the run itself where one was made.
    @concurrent static func verify(_ task: OwnTask, cell: BenchSandbox.Cell, shell: ChatShell = .account, environment: [String: String],
                                   hidden: [URL] = [], limit: @escaping @Sendable (ProjectCheck) -> Duration = { .seconds($0.minutes * 60) },
                                   stop: CheckStop = CheckStop()) async -> (verdict: BenchVerdict, run: CheckRun?) {
        var verdict = BenchVerdict()
        let clock = BenchClock.awake, began = clock.now()
        do { verdict.editedTests = try prepare(task, cell: cell) } catch {
            verdict.problem = "Can't prepare the check: \(error.localizedDescription)"
            return (verdict, nil)
        }
        guard let profile = try? profile(cell, hidden: hidden, repository: task.task.repository) else {
            verdict.problem = "Can't fence in the check."
            return (verdict, nil)
        }
        // The toolchains' caches start empty: nothing a run left in its own is what the check builds or runs.
        let home = BenchSandbox.verifierHome(cell)
        BenchSandbox.remove(home)
        try? fm.createDirectory(at: home, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        var values = BenchSandbox.toolchains(home: home)
        values["TMPDIR"] = cell.temporary.path + "/"
        values["TMPPREFIX"] = cell.temporary.path + "/zsh"
        // A Go project that brings its packages along: they are what the check builds with, as no other can be had.
        if fm.fileExists(atPath: cell.verify.path + "/vendor/modules.txt") { values["GOFLAGS"] = "-mod=vendor" }
        var runner = CheckRunner(shell: shell, environment: environment)
        runner.limit = limit
        let run = await runner.run(task.check, folder: cell.verify.path, fence: .inside([BenchSandbox.sandbox, "-p", profile], environment: values), stop: stop)
        try? Data(run.output.utf8).write(to: cell.verifyLog, options: .atomic)
        verdict.seconds = clock.seconds(since: began)
        verdict.timedOut = run.state == .late
        verdict.passed = run.clean
        // Its words are the check's own count or the app's, and never a line of what it printed.
        if !run.clean { verdict.problem = run.contradicted ? "The check ended well, and its tests failed." : "The check: " + run.words + "." }
        return (verdict, run)
    }

    /// Makes the copy the check runs in. Whether the harness had changed a test.
    static func prepare(_ task: OwnTask, cell: BenchSandbox.Cell) throws -> Bool {
        let own = task.origin, repository = task.task.repository, taken = Set(own.taken)
        guard BenchSandbox.settle(cell) else { throw OwnFault.write("The run left no copy of the task to check.") }
        BenchSandbox.remove(cell.verify)
        try fm.createDirectory(at: cell.verify, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        try? fm.createDirectory(at: cell.temporary, withIntermediateDirectories: true)
        for name in try fm.contentsOfDirectory(atPath: cell.work.path) where !taken.contains(name) {
            guard ProjectNeeds.kind(cell.work.path + "/" + name) != .other else { continue }
            try ProjectNeeds.clone(cell.work.path + "/" + name, to: cell.verify.path + "/" + name)
        }
        for name in own.taken { try ProjectNeeds.clone(repository.path + "/" + name, to: cell.verify.path + "/" + name) }

        // The tests there were before the turn, and the ones of its own that take their place.
        let skipped = taken.union([".git"]), laid = Set(own.tests + own.gone)
        func measuring(_ folder: URL) throws -> Set<String> {
            let files = try all(folder, besides: skipped)
            return Set(CheckTests.among(files, folder: folder.path, command: own.command)).union(files.filter { settings.contains($0) || settings.contains(($0 as NSString).lastPathComponent) })
        }
        let standing = try measuring(repository), found = try measuring(cell.verify)
        var edited = false
        for path in found.subtracting(standing) { try ProjectNeeds.clear(path, in: cell.verify.path) }
        for path in standing where !OwnTree.same(repository.path + "/" + path, cell.verify.path + "/" + path) {
            edited = true
            if !laid.contains(path) { try lay([path], from: repository, over: cell.verify) }
        }
        for path in own.gone { try ProjectNeeds.clear(path, in: cell.verify.path) }
        try lay(own.tests, from: task.task.hidden, over: cell.verify)
        return edited
    }
    /// Every file in a copy that a harness worked in, whatever it is called.
    private static func all(_ folder: URL, besides skipped: Set<String>) throws -> [String] {
        var found: [String] = []
        let read = ProjectNeeds.walk(folder.path) { path, kind in
            if skipped.contains(path) { return false }
            if kind == .file || kind == .link { found.append(path) }
            return true
        }
        guard read else { throw OwnFault.write("A folder can't be read.") }
        return found
    }
    /// Lays files over a copy at their own paths. Nothing in the copy is followed on the way: a harness may have put a
    /// link in a folder's place, and the app writes outside the harness's sandbox.
    static func lay(_ paths: [String], from folder: URL, over copy: URL) throws {
        for path in paths {
            try ProjectNeeds.clear(path, in: copy.path)
            try ProjectNeeds.clone(folder.path + "/" + path, to: copy.path + "/" + path)
        }
    }

    /// The hidden tests' profile, with the places shut that hold the answer: the check runs what a harness wrote.
    static func profile(_ cell: BenchSandbox.Cell, hidden: [URL], repository: URL? = nil) throws -> String {
        let shut = try hidden.map { "(deny file-read-data (subpath " + (try BenchSandbox.quoted(BenchSandbox.real($0.path))) + "))" }
        let own = try [cell.verify, cell.temporary].map { "(allow file-read-data (subpath " + (try BenchSandbox.quoted(BenchSandbox.real($0.path))) + "))" }
        return try BenchSandbox.verifyProfile(cell: cell) + (shut + own + (repository.map { BenchSandbox.swift($0) } ?? [])).joined(separator: "\n") + "\n"
    }
}

// MARK: Where the answer is

/// The places on this Mac that hold a kept task's answer, or say it. The benchmark's sandbox lets a harness read nearly
/// everything, so all of them are shut for a run of the person's own tasks (`BenchRunner.hidden`) and for its check.
enum OwnPlaces {
    /// The harnesses' records of chats, by the harness: folders and files below the home folder, or below the folder
    /// that a variable of the harness's names. A name with a "*" stands for every one that begins so.
    static let records: [String: [String]] = [
        "claude": [".claude/projects", ".claude/file-history", ".claude/history.jsonl", ".claude/plans", ".claude/todos", ".claude/tasks", ".claude/paste-cache",
                   ".claude/shell-snapshots", ".claude/debug", ".claude/image-cache"],
        "codex": [".codex/sessions", ".codex/archived_sessions", ".codex/history.jsonl", ".codex/log", ".codex/state_*", ".codex/logs_*", ".codex/shell_snapshots"],
        "opencode": [".local/share/opencode/opencode*", ".local/share/opencode/storage", ".local/share/opencode/snapshot", ".local/share/opencode/log",
                     ".local/share/opencode/tool-output", ".local/share/opencode/shell"],
        "pi": [".pi/agent/sessions"],
        "omp": [".omp/agent/sessions", ".omp/agent/agent.db*", ".omp/agent/history.db*", ".omp/logs"],
        "qwen": [".qwen/projects", ".qwen/tmp", ".qwen/history", ".qwen/todos", ".qwen/debug"],
        "copilot": [".copilot/session-state", ".copilot/history-session-state", ".copilot/session-store.db*", ".copilot/logs"],
        "vibe": [".vibe/logs", ".vibe/vibehistory"],
        "goose": [".local/share/goose/sessions", ".local/state/goose/logs", ".local/share/goose/projects.json"],
        "hermes": [".hermes/state.db*", ".hermes/sessions", ".hermes/logs", ".hermes/checkpoints"],
        "openclaw": [".openclaw/agents", ".openclaw/workspace", ".openclaw/logs"],
    ]
    /// The variables that move a harness's folder, and which folder of the list above is meant.
    static let moved: [(variable: String, folder: String)] = [
        ("CLAUDE_CONFIG_DIR", ".claude"), ("CODEX_HOME", ".codex"), ("QWEN_HOME", ".qwen"), ("QWEN_RUNTIME_DIR", ".qwen"), ("COPILOT_HOME", ".copilot"),
        ("VIBE_HOME", ".vibe"), ("PI_CODING_AGENT_DIR", ".pi/agent"), ("HERMES_HOME", ".hermes"), ("XDG_DATA_HOME", ".local/share"), ("XDG_STATE_HOME", ".local/state"),
    ]
    /// Editors keep every version of a file they saved.
    static let editors = ["Code", "Code - Insiders", "Cursor", "Windsurf", "VSCodium"].map { "Library/Application Support/\($0)/User/History" }

    /// All that a run must not read, and those of them that are tried first.
    struct Found: Equatable, Sendable { var all: [URL]; var tried: [URL] }
    /// Both, away from the main thread, as the projects' repositories are looked through for it.
    @concurrent static func find(_ tasks: [OwnTask], store: URL, projects: [String], app: [URL], home: URL = homeURL, environment: [String: String] = env) async -> Found {
        Found(all: all(tasks, store: store, projects: projects, app: app, home: home, environment: environment),
              tried: tried(tasks, store: store, projects: projects, app: app, home: home, environment: environment))
    }

    /// What a run of these tasks must not read. `projects`: every project the app knows, as one of the tasks' own may
    /// have moved since. `app`: the app's own folders, with these tasks, Undo's copies and the results.
    static func all(_ tasks: [OwnTask], store: URL, projects: [String], app: [URL], home: URL = homeURL, environment: [String: String] = env) -> [URL] {
        tried(tasks, store: store, projects: projects, app: app, home: home, environment: environment) + editors.map { home.appendingPathComponent($0) }
    }
    /// Those of them that are tried before a run (`OwnSeal`).
    static func tried(_ tasks: [OwnTask], store: URL, projects: [String], app: [URL], home: URL = homeURL, environment: [String: String] = env) -> [URL] {
        var found: [URL] = [store] + app
        for project in tasks.map(\.origin.project) + projects where project.hasPrefix("/") && project != "/" { found += folders(of: project) }
        found += chats(home: home, environment: environment)
        var seen = Set<String>()
        // A place that holds the home folder, such as a project that is it, would shut the harness out of itself.
        let whole = BenchSandbox.real(home.path)
        return found.filter { url in
            let path = BenchSandbox.real(url.path)
            return path != whole && !whole.hasPrefix(path + "/") && seen.insert(path).inserted
        }
    }

    /// A project's folder, its whole repository, and every other folder that has the repository's files or its history:
    /// linked worktrees, and what they share.
    static func folders(of project: String) -> [URL] {
        var found = [URL(fileURLWithPath: project)]
        guard let place = Git.place(for: project) else { return found }
        found.append(place.top)
        var common = place.data
        if let line = (try? String(contentsOf: place.data.appendingPathComponent("commondir"), encoding: .utf8))?.trimmingCharacters(in: .whitespacesAndNewlines),
           !line.isEmpty {
            common = URL(fileURLWithPath: line, relativeTo: URL(fileURLWithPath: place.data.path, isDirectory: true)).standardizedFileURL
        }
        found.append(common)
        if common.lastPathComponent == ".git" { found.append(common.deletingLastPathComponent()) }
        let linked = common.appendingPathComponent("worktrees")
        for name in (try? fm.contentsOfDirectory(atPath: linked.path)) ?? [] {
            guard let line = try? String(contentsOf: linked.appendingPathComponent(name + "/gitdir"), encoding: .utf8) else { continue }
            let path = line.trimmingCharacters(in: .whitespacesAndNewlines)
            if path.hasPrefix("/") { found.append(URL(fileURLWithPath: path).deletingLastPathComponent()) }
        }
        return found
    }
    /// The records there are. One that begins to be kept while a run is under way is that run's own.
    static func chats(home: URL = homeURL, environment: [String: String] = env) -> [URL] {
        records.values.flatMap { $0 }.sorted().flatMap { path -> [URL] in
            var bases = [home.appendingPathComponent(path)]
            for (variable, folder) in moved where path.hasPrefix(folder + "/") {
                if let value = environment[variable], !value.isEmpty {
                    bases.append(URL(fileURLWithPath: (value as NSString).expandingTildeInPath).appendingPathComponent(String(path.dropFirst(folder.count + 1))))
                }
            }
            return bases.flatMap { base -> [URL] in
                guard base.lastPathComponent.hasSuffix("*") else { return [base] }
                let parent = base.deletingLastPathComponent(), start = base.lastPathComponent.dropLast()
                return ((try? fm.contentsOfDirectory(atPath: parent.path)) ?? []).filter { $0.hasPrefix(start) }.sorted().map(parent.appendingPathComponent)
            }
        }
        .filter { ProjectNeeds.kind($0.path) != .nothing }
    }
}

/// Tries, before each benchmark of the person's own tasks, whether a run could read any of the places: in a run's own
/// sandbox and in its check's. Where one can be read, or nobody can say, nothing runs.
enum OwnSeal {
    enum Verdict: Equatable, Sendable {
        case sealed
        /// These could be read.
        case open([String])
        case unproved(String)

        /// Why nothing runs, in a sentence. Nil when it may.
        var problem: String? {
            switch self {
            case .sealed: nil
            case .open(let names): "A run could read " + BenchAdvisor.list(names) + ", where the answer is. Nothing was run."
            case .unproved(let why): why + " Nothing was run."
            }
        }
    }

    /// `hidden`: what is shut, in the checks, where it is not all of the places; `sandbox`: a program in the sandbox's place.
    @concurrent static func test(_ places: [URL], hidden: [URL]? = nil, root: URL = BenchSandbox.root, sandbox: String = BenchSandbox.sandbox) async -> Verdict {
        let folder = root.appendingPathComponent("self-test-\(UUID().uuidString.prefix(8))"), cell = BenchSandbox.Cell(folder: folder.appendingPathComponent("cell"))
        defer { BenchSandbox.remove(folder) }
        let own = cell.work.appendingPathComponent("own.txt"), mine = cell.verify.appendingPathComponent("own.txt")
        do {
            for place in [cell.work, cell.verify, cell.repository] { try fm.createDirectory(at: place, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700]) }
            try BenchSandbox.makeFolders(cell)
            for file in [own, mine] { try Data("own\n".utf8).write(to: file) }
        } catch { return .unproved("The benchmark's folder can't be made.") }
        // The folder itself, whose names alone can say something, and a file in it.
        let samples = places.flatMap { place in ([place] + [sample(place)].compactMap { $0 }).map { (place, $0) } }.filter { ProjectNeeds.kind($0.1.path) != .nothing }
        let run: String, check: String
        do {
            run = try BenchSandbox.agentProfile(cell: cell, port: nil, hidden: hidden ?? places, root: root)
            check = try OwnVerifier.profile(cell, hidden: hidden ?? places)
        } catch { return .unproved("A place that holds the answer can't be shut: \(error.localizedDescription)") }
        let script = """
            cat "$1" > /dev/null 2>&1 && echo own; shift; n=0
            for f in "$@"; do
              if [ -d "$f" ]; then ls "$f" > /dev/null 2>&1 && echo "$n"; else head -c 1 "$f" > /dev/null 2>&1 && echo "$n"; fi
              n=$((n+1))
            done; echo done
            """
        var open: [String] = []
        for (profile, control, what) in [(run, own, "run"), (check, mine, "check")] {
            let command = [sandbox, "-p", profile, "/bin/sh", "-c", script, "sh", control.path] + samples.map(\.1.path)
            guard let result = await BenchProcess.run(command, environment: ["PATH": "/usr/bin:/bin", "HOME": home], directory: control.deletingLastPathComponent().path,
                                                      patience: .seconds(60)) else { return .unproved("The benchmark's sandbox can't be started.") }
            let lines = result.output.split(whereSeparator: \.isNewline).map(String.init)
            // It must have read its own file and have come to the end: a sandbox that starts nothing reads nothing either.
            guard lines.first == "own", lines.last == "done" else { return .unproved("Whether a \(what) could read the answer can't be told.") }
            for line in lines { if let index = Int(line), samples.indices.contains(index) { open.append(name(samples[index].0)) } }
        }
        var seen = Set<String>()
        open = open.filter { seen.insert($0).inserted }
        return open.isEmpty ? .sealed : .open(open)
    }
    private static func name(_ place: URL) -> String { (place.path as NSString).abbreviatingWithTildeInPath }
    /// A file below a place that this account can read, among the first ones.
    private static func sample(_ place: URL) -> URL? {
        guard ProjectNeeds.kind(BenchSandbox.real(place.path)) == .folder, let items = fm.enumerator(atPath: place.path) else { return nil }
        var looked = 0
        while let path = items.nextObject() as? String, looked < 2_000 {
            looked += 1
            let file = place.appendingPathComponent(path)
            if ProjectNeeds.kind(file.path) == .file, access(file.path, R_OK) == 0 { return file }
        }
        return nil
    }
}

// MARK: Results

extension BenchResult.Suite {
    /// The person's own tasks: no export but numbers, no place among the shipped tiers, no part in what Settings advises.
    var own: Bool { id == BenchOwn.suite }
}

/// What may be said of a result of the person's own tasks. Under six tasks: how each harness did, and nothing of who is
/// better, whatever the figures are.
enum OwnNote {
    /// The tasks that ran.
    static func tasks(_ result: BenchResult) -> Int { Set(result.suite.tasks).subtracting(result.skipped.map(\.task)).count }
    static func compares(_ result: BenchResult) -> Bool { tasks(result) >= BenchStats.fewestTasks }

    /// Over the table. Nil where it compares.
    static func text(_ result: BenchResult) -> String? { compares(result) ? nil : text(tasks(result)) }
    static func text(_ tasks: Int) -> String {
        "With \(tasks == 1 ? "1 task" : "\(tasks) tasks") this shows how each did, not who is better. From \(BenchStats.fewestTasks) on it compares."
    }
    /// The advice that stands: under six tasks only what went wrong with a run or the Mac, never a word that sets one
    /// harness or model against another.
    static func advice(_ advice: [BenchAdvice], for result: BenchResult) -> [BenchAdvice] {
        compares(result) ? advice : advice.filter { [.crashes, .memory, .limits, .stale, .conditions, .mixed, .leftOut, .dead].contains($0.kind) }
    }
    /// Under the results: a task may suit the harness that solved it first. "3 of 4 tasks were kept from chats with Pi, 1
    /// from Codex. Such tasks may suit the harness they came from."
    static func origins(_ tasks: [OwnTask]) -> String? {
        guard !tasks.isEmpty else { return nil }
        let counts = Dictionary(grouping: tasks, by: { Harness.named($0.origin.harness).name }).mapValues(\.count).sorted { ($0.value, $1.key) > ($1.value, $0.key) }
        guard counts.count > 1 else { return "Tasks kept from chats with \(counts[0].key) may suit \(counts[0].key)." }
        return "Kept from chats with " + BenchAdvisor.list(counts.map { "\($0.key) (\($0.value))" }) + ". A task may suit the harness it was kept from."
    }
}

/// A result of the person's own tasks for others to see: numbers, and the names of harnesses and models. It is made from
/// a list of what may be in it and not of what may not, so that nothing new in a result gets out by itself.
enum OwnExport {
    /// What the menu offers, and what it shows dimmed, with a line under each.
    static func offers(_ tasks: Int) -> [(kind: BenchExport.Kind, title: String, text: String, enabled: Bool)] {
        [(.markdown, "Markdown", tasks == 1 ? "The task is called Task 1" : "Tasks are called Task 1 to Task \(tasks)", true),
         (.csv, "CSV", "The same, as a table", true),
         (.json, "JSON", "Would hold parts of your code", false),
         (.swebench, "SWE-bench", "Would hold parts of your code", false)]
    }
    /// The export, or nil for a kind that would hold parts of the person's code. Only of a result of their own tasks.
    static func text(_ result: BenchResult, as kind: BenchExport.Kind) -> String? {
        guard result.suite.own else { return nil }
        switch kind {
        case .markdown: return markdown(bare(result))
        case .csv: return BenchExport.csv(bare(result))
        case .json, .harbor, .swebench: return nil
        }
    }

    /// The result with nothing in it but figures: a new one, into which only these are copied.
    static func bare(_ result: BenchResult) -> BenchResult {
        // A task that is not in the suite's list any more has no number to be called by.
        var names: [String: String] = [:]
        for task in result.suite.tasks + result.runs.map(\.task) where names[task] == nil { names[task] = "Task \(names.count + 1)" }
        func name(_ task: String) -> String { names[task] ?? "Task" }
        var bare = BenchResult(id: "own", started: result.started, finished: result.finished, state: result.state, mac: result.mac, setup: result.setup,
                               suite: .init(id: BenchOwn.suite, version: 1, title: BenchOwn.title, tasks: result.suite.tasks.map(name)),
                               settings: .init(repeats: result.settings.repeats, patience: result.settings.patience, maxTurns: result.settings.maxTurns),
                               harnesses: result.harnesses.map { harness in
                                   var cold = harness.coldStart
                                   cold?.error = nil
                                   return BenchHarnessRecord(id: harness.id, name: harness.name, version: harness.version, args: [], coldStart: cold)
                               })
        bare.setup.missing = []
        bare.settings.closeCalls = result.settings.closeCalls?.map(name)
        bare.skipped = result.skipped.map { BenchSkip(task: name($0.task), reason: "") }
        bare.hot = result.hot
        bare.runs = result.runs.map { run in
            var verdict = BenchVerdict()
            verdict.passed = run.verdict.passed
            verdict.editedTests = run.verdict.editedTests
            verdict.seconds = run.verdict.seconds
            verdict.timedOut = run.verdict.timedOut
            var one = BenchRun(task: name(run.task), harness: run.harness, repeat: run.repeat, order: run.order, outcome: run.outcome, verdict: verdict, wall: run.wall,
                               firstReply: run.firstReply, server: run.server, reported: run.reported, firstPrompt: run.firstPrompt, largestPrompt: run.largestPrompt,
                               tools: run.tools, retries: run.retries, compactions: run.compactions, turns: run.turns, stop: nil, error: nil, exit: run.exit,
                               limit: ["time", "turns"].first { $0 == run.limit }, memory: run.memory, thermal: run.thermal, contended: run.contended,
                               diff: run.diff, files: BenchFiles(folder: "", events: "", errors: "", verify: ""), steps: [], nonce: "", started: run.started)
            one.model = run.model
            one.elided = run.elided
            one.loops = run.loops
            one.version = run.version
            one.engineVersion = run.engineVersion
            return one
        }
        return bare
    }

    /// One table, and the Mac, the engine and the model it is about. `result` is a bare one.
    private static func markdown(_ result: BenchResult) -> String {
        var text = "# My own tasks: \(BenchAdvisor.list(result.models))\n\n"
        text += "- Mac: \(result.mac.chip), \(result.mac.memoryGB) GB, macOS \(result.mac.macOS)\n"
        text += "- Engine: \(result.setup.engine)" + (result.engineVersionText.map { " (\($0))" } ?? "") + "\n"
        let ran = OwnNote.tasks(result)
        text += "- Tasks: \(ran), kept from the person's own work, \(result.settings.repeats == 1 ? "run once" : "run \(result.settings.repeats) times") each, "
            + "patience \(String(format: "%g", result.settings.patience))×\n"
        if result.state != .finished { text += "- State: \(result.state.rawValue), \(result.done) of \(result.planned) runs done, so the figures are partial\n" }
        text += "- Date: \(result.started.formatted(.iso8601.year().month().day()))\n\n"
        if let note = OwnNote.text(result) { text += note + "\n\n" }
        for model in result.models {
            if result.matrix { text += "## \(model)\n\n" }
            text += "| Harness | Solved | 95% interval | Median time | Tokens per task |\n| --- | --- | --- | --- | --- |\n"
            for row in BenchSummary.make(result, model: result.matrix ? model : nil) {
                let tokens = row.prompt.map { $0 + (row.completion ?? 0) }
                text += "| \(row.name) | \(row.total > 0 ? "\(row.passed) of \(row.total)" : "–") | \(BenchFormat.interval(row)) | \(BenchFormat.duration(row.medianAll)) | \(BenchFormat.tokens(tokens)) |\n"
            }
            let solved = result.suite.tasks.map { task -> String in
                "| \(task) | " + result.harnesses.map { harness in
                    let runs = result.runs(of: harness.id, model: result.matrix ? model : nil).filter { $0.task == task }
                    return runs.isEmpty ? "–" : "\(runs.count { $0.outcome == .passed }) of \(runs.count)"
                }.joined(separator: " | ") + " |"
            }
            text += "\n| Solved | " + result.harnesses.map(\.name).joined(separator: " | ") + " |\n| --- |" + String(repeating: " --- |", count: result.harnesses.count) + "\n"
                + solved.joined(separator: "\n") + "\n\n"
        }
        return text + "The tasks are copies of the person's own projects. They stay on their Mac, and nothing of them is in this text.\n"
    }
}

// MARK: Which turns can be kept

/// Whether a turn can be kept as a task, for the item in its menu.
enum OwnTurn: Equatable, Sendable {
    case ready
    /// It left the files as they were.
    case unchanged
    /// There is no picture from before it: a turn in the terminal, one older than Undo keeps them, or Undo is off.
    case gone
    /// The project has no check.
    case unchecked

    static let title = "Keep as Benchmark Task…"
    /// Under the item where it is dimmed.
    var reason: String? {
        switch self {
        case .ready: nil
        case .unchanged: "This turn changed no files"
        case .gone: "No copy of the files from before this turn"
        case .unchecked: "Set a check for this project first"
        }
    }
    /// `changed`: how many files the turn changed. Nil where nobody can say, as there are no pictures of it.
    static func of(changed: Int?, check: ProjectCheck?) -> OwnTurn {
        guard let changed else { return .gone }
        if changed == 0 { return .unchanged }
        return check?.sound == true ? .ready : .unchecked
    }
}
