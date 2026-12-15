import Foundation

/// One task of a benchmark suite: a small repository with something to do in it, the words every harness is
/// given, the hidden tests that score the work, and a reference solution that the suite's self-check uses.
/// The layout follows Harbor's tasks, in JSON: `task.json`, `instruction.md`, `repo/`, `tests/`, `solution/`.
struct BenchTask: Identifiable, Equatable, Sendable, Codable {
    struct Verify: Equatable, Sendable, Codable {
        /// Run in the verifier's copy of the work, where the hidden tests are in `hidden_tests/`.
        var command: [String]
        /// Seconds.
        var timeout: Int
    }
    let id: String
    var title: String
    var version: Int
    var language: String
    var difficulty: String
    var tags: [String] = []
    /// Seconds the agent has, before Patience.
    var timeout: Int
    /// Turns, for the harnesses that take a limit. The others are bounded by time alone.
    var maxTurns: Int
    /// Programs the task needs: `python3`, `node`, `sh`.
    var requires: [String] = []
    /// Paths in the repository, or folders ending in "/", put back from the task before grading: a run that
    /// changed its tests cannot pass by it.
    var protected: [String] = []
    var verify: Verify

    /// Where the task's folder is. Not in `task.json`: it is where the file was found.
    var folder = URL(fileURLWithPath: "/")
    var repository: URL { folder.appendingPathComponent("repo") }
    var hidden: URL { folder.appendingPathComponent("tests") }
    var solution: URL { folder.appendingPathComponent("solution") }

    private enum CodingKeys: String, CodingKey {
        case id, title, version, language, difficulty, tags, timeout, maxTurns, requires, protected, verify
    }

    /// The instruction as it is written, without the words every task gets.
    func instruction() throws -> String {
        try String(contentsOf: folder.appendingPathComponent("instruction.md"), encoding: .utf8)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Every harness gets the same words: the task's, a line that says nobody will answer, and a word of its
    /// own for the run, so that no repeat finds the task's text in oMLX's cache while the harness's own prefix
    /// still is there.
    static let suffix = "Work on your own until the task is done; there is no one to answer questions. When you are done, stop."
    static func prompt(_ instruction: String, nonce: String) -> String {
        instruction + "\n\n" + suffix + "\n\nRun " + nonce + "."
    }
    /// Six hexadecimal digits.
    static func nonce() -> String { String(format: "%06x", UInt32.random(in: 0 ... 0xFFFFFF)) }
}

/// A set of tasks run together, with a version that results record: a result is comparable with another only
/// on the same suite and version.
struct BenchSuite: Identifiable, Equatable, Sendable {
    let id: String
    var version: Int
    var title: String
    var tasks: [BenchTask]
    var folder: URL

    enum Fault: LocalizedError, Equatable {
        case unreadable(String)
        case invalid(String)
        var errorDescription: String? {
            switch self {
            case .unreadable(let what): "Can't read \(what)."
            case .invalid(let what): what
            }
        }
    }

    private struct File: Decodable {
        let id: String
        let version: Int
        let title: String?
        let tasks: [String]
    }

    /// Reads a suite and every task in it. A task whose files are not all there, or whose words are not what
    /// the runner takes, makes the whole suite unreadable: a suite runs as a whole or not at all.
    static func load(_ folder: URL) throws -> BenchSuite {
        let decoder = JSONDecoder()
        guard let data = try? Data(contentsOf: folder.appendingPathComponent("suite.json")) else {
            throw Fault.unreadable(folder.lastPathComponent + "/suite.json")
        }
        guard let file = try? decoder.decode(File.self, from: data), name(file.id), !file.tasks.isEmpty,
              Set(file.tasks).count == file.tasks.count else {
            throw Fault.invalid("\(folder.lastPathComponent)/suite.json is not a suite.")
        }
        var tasks: [BenchTask] = []
        for id in file.tasks {
            guard name(id) else { throw Fault.invalid("“\(id)” is not a task's name.") }
            let place = folder.appendingPathComponent(id)
            guard let data = try? Data(contentsOf: place.appendingPathComponent("task.json")) else {
                throw Fault.unreadable(id + "/task.json")
            }
            guard var task = try? decoder.decode(BenchTask.self, from: data), task.id == id else {
                throw Fault.invalid("\(id)/task.json is not a task.")
            }
            task.folder = place
            guard task.timeout > 0, task.maxTurns > 0, !task.verify.command.isEmpty, task.verify.timeout > 0,
                  task.protected.allSatisfy(Self.relative), task.verify.command.allSatisfy(printable),
                  [task.repository, task.hidden, task.solution].allSatisfy({ Foundation.FileManager.default.fileExists(atPath: $0.path) }),
                  (try? task.instruction()).map({ !$0.isEmpty }) == true else {
                throw Fault.invalid("\(id) is not complete.")
            }
            tasks.append(task)
        }
        return BenchSuite(id: file.id, version: file.version, title: file.title ?? file.id, tasks: tasks, folder: folder)
    }

    /// Lower-case letters, digits and dashes: a name that is also a folder's.
    static func name(_ text: String) -> Bool {
        guard let first = text.unicodeScalars.first, text.count <= 60, ("a" ... "z").contains(first) else { return false }
        return text.unicodeScalars.allSatisfy { ("a" ... "z").contains($0) || ("0" ... "9").contains($0) || $0 == "-" }
    }
    /// A path inside the repository: no leading slash, nothing that climbs out of it.
    static func relative(_ path: String) -> Bool {
        printable(path) && !path.hasPrefix("/") && !path.split(separator: "/").contains("..")
    }

    /// Where the suites that come with the app are. `SHELLSTAR_BENCH_SUITES` names another folder, for the checks.
    static var shipped: URL? {
        if let path = env["SHELLSTAR_BENCH_SUITES"], path.hasPrefix("/") { return URL(fileURLWithPath: path) }
        return Bundle.main.resourceURL?.appendingPathComponent("BenchmarkSuites")
    }
    /// The suites that come with the app, by name. Empty when none can be read.
    static func available(in root: URL? = shipped) -> [BenchSuite] {
        guard let root, let names = try? fm.contentsOfDirectory(atPath: root.path) else { return [] }
        return names.sorted().compactMap { try? load(root.appendingPathComponent($0)) }
    }

    /// The first tasks, for a quick look: the three that take least.
    func quick() -> BenchSuite {
        var copy = self
        copy.title = "Quick"
        copy.tasks = Array(tasks.sorted { ($0.timeout, $0.difficulty == "easy" ? 0 : 1) < ($1.timeout, $1.difficulty == "easy" ? 0 : 1) }.prefix(3))
        return copy
    }
}

/// The programs tasks need, as a chat's shell finds them. A task whose program is missing is left out of a run,
/// with the reason.
struct BenchToolchains: Equatable, Sendable {
    /// Each program and where it is, nil where it is missing.
    var found: [String: String?] = [:]

    func has(_ program: String) -> Bool { (found[program] ?? nil) != nil }
    /// What a task needs that is not here. Empty when it can run.
    func missing(for task: BenchTask) -> [String] { task.requires.filter { !has($0) } }
    /// Why a task cannot run here, in a few words. Nil when it can.
    func reason(for task: BenchTask) -> String? {
        let missing = missing(for: task)
        guard !missing.isEmpty else { return nil }
        return "Needs " + missing.map(Self.title).joined(separator: " and ")
    }
    static func title(_ program: String) -> String {
        switch program {
        case "python3": "Python 3"
        case "node": "Node.js"
        default: program
        }
    }

    /// What `command -v` printed for each program, one line each in the order asked, "-" for one that is missing.
    /// The system's `/usr/bin/python3` without the developer tools is the stand-in that offers to install them:
    /// `developerTools` says whether they are there.
    static func parse(_ text: String, programs: [String], developerTools: Bool) -> BenchToolchains {
        // A shell's own files may print lines before the answer. The answer is the last lines.
        let lines = text.split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }.suffix(programs.count)
        var result = BenchToolchains()
        for (program, line) in zip(programs, Array(lines) + Array(repeating: "-", count: max(0, programs.count - lines.count))) {
            var path: String? = line.hasPrefix("/") ? line : nil
            if program == "python3", path == "/usr/bin/python3", !developerTools { path = nil }
            result.found[program] = path
        }
        return result
    }

    /// Asks the account's login shell, as a chat's harness would find them.
    @concurrent static func look(shell: ChatShell = .account, environment: [String: String] = env,
                                 programs: [String] = ["python3", "node", "sh", "git"]) async -> BenchToolchains {
        let script = "for p in \"$@\"; do command -v \"$p\" 2>/dev/null || echo -; done"
        let command = [shell.path] + shell.arguments(["/bin/sh", "-c", script, "sh"] + programs)
        let text = await BenchProcess.output(command, environment: environment, patience: .seconds(15)) ?? ""
        // `xcode-select -p` answers without a dialog, unlike the stand-ins it decides about.
        let tools = await BenchProcess.output(["/usr/bin/xcode-select", "-p"], environment: environment) != nil
        return parse(text, programs: programs, developerTools: tools)
    }
}
