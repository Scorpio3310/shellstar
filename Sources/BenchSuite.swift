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
        /// The groups the hidden tests report, as `GROUP <name>: a/b` lines before `SCORE: x/y`: `["target", "keep"]`.
        /// `target` fails before the change and passes after it; `keep` passes before and after. Nil for a task
        /// whose tests report one score.
        var groups: [String]?
        /// The tests say their verdict on the verifier's channel, descriptor 3 as `SHELLSTAR_VERDICT_FD` names it,
        /// which the code they test never has, and only there: a line for each test, `TEST <group> <status> <id>`,
        /// then the groups, `RESOLUTION FULL`, `PARTIAL` or `NO`, and the score, and `TAMPERED <why>` when the run
        /// was. Nil for tests that print their score on standard output, as the benchmark's first tasks did.
        var channel: Bool?
        /// One of the person's own tasks (BenchOwn.swift): passed means that the project's check ended with 0, as it says
        /// no score, and the hidden tests are laid at their own paths, not in `hidden_tests/`.
        var exit: Bool?
        var overlay: Bool?
    }
    /// What kind of work the task is.
    enum Kind: String, Equatable, Sendable, Codable, CaseIterable {
        case bug, feature, refactor, debug, tests, ops
    }
    /// The tiers are nested: Standard holds Quick's tasks and more, Full holds Standard's and more.
    enum Tier: String, Equatable, Sendable, Codable, CaseIterable, Comparable {
        case quick, standard, full
        var title: String {
            switch self {
            case .quick: "Quick"
            case .standard: "Standard"
            case .full: "Full"
            }
        }
        static func < (a: Tier, b: Tier) -> Bool { allCases.firstIndex(of: a)! < allCases.firstIndex(of: b)! }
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
    /// Programs the task needs, each with the oldest version that will do where one matters: `python3`,
    /// `node>=22.18`, `go>=1.22`, `cargo`. `requirements` reads them.
    var requires: [String] = []
    /// Paths in the repository, or folders ending in "/", put back from the task before grading: a run that
    /// changed its tests cannot pass by it.
    var protected: [String] = []
    var verify: Verify

    // Version 2 of task.json. Every field is optional: a task of version 1 reads as it did.
    var kind: Kind?
    /// The smallest tier the task is in. Nil in a suite without tiers.
    var tier: Tier?
    /// Its place in the suite's runs, from 1. Tasks without one come after, in the suite's order.
    var order: Int?
    /// What marks a run of the visible tests in a harness's commands: `python3 -m unittest`, `node --test`, `go test`.
    var testCommands: [String]?
    /// The files the reference solution changes, relative to the repository.
    var expectedFiles: [String]?
    /// An expert's estimate, in minutes at the reference speed.
    var minutes: Double?
    /// A word that is in task.json and the hidden tests and never in what the agent sees: a model that knows it
    /// has seen the tests.
    var canary: String?

    /// Where the task's folder is. Not in `task.json`: it is where the file was found.
    var folder = URL(fileURLWithPath: "/")
    var repository: URL { folder.appendingPathComponent("repo") }
    var hidden: URL { folder.appendingPathComponent("tests") }
    var solution: URL { folder.appendingPathComponent("solution") }

    private enum CodingKeys: String, CodingKey {
        case id, title, version, language, difficulty, tags, timeout, maxTurns, requires, protected, verify
        case kind, tier, order, testCommands, expectedFiles, minutes, canary
    }

    /// What `requires` names, read. An entry that does not read is left out; a suite with one does not load.
    var requirements: [BenchRequirement] { requires.compactMap(BenchRequirement.init) }

    /// The instruction as it is written, without the words every task gets.
    func instruction() throws -> String {
        try String(contentsOf: folder.appendingPathComponent("instruction.md"), encoding: .utf8)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Every harness gets the same words: the task's, a line that says nobody will answer, and a word of its own for the
    /// run, so that no two runs make the same request. The engine's cache may still have the harness's own prompt and the
    /// task's text before that word: a few hundred tokens that the first run of a task reads and a repeat does not.
    static let suffix = "Work on your own until the task is done; there is no one to answer questions. When you are done, stop."
    static func prompt(_ instruction: String, nonce: String) -> String {
        instruction + "\n\n" + suffix + "\n\nRun " + nonce + "."
    }
    /// Six hexadecimal digits.
    static func nonce() -> String { String(format: "%06x", UInt32.random(in: 0 ... 0xFFFFFF)) }

    /// The command that runs the visible tests as a person would, for the oracle: the longest command in backticks
    /// in the instruction that `testCommands` match, such as `sh report.sh && python3 check.py`, else the first of
    /// them. Nil where the task names none.
    func check() -> String? {
        guard let patterns = testCommands, let first = patterns.first else { return nil }
        let spans = ((try? instruction()) ?? "").components(separatedBy: "`").enumerated().filter { $0.offset % 2 == 1 }.map(\.element)
        let commands = spans.filter { !$0.contains("\n") && BenchParser.runsTests($0, patterns: patterns) }
        return commands.reduce(nil as String?) { best, next in next.count > (best?.count ?? 0) ? next : best } ?? first
    }
}

/// A program a task needs, and the oldest version of it that will do: `node>=22.18` is Node.js 22.18 or later,
/// `cargo` is any cargo.
struct BenchRequirement: Equatable, Sendable {
    /// The program's name, as `command -v` finds it.
    var program: String
    /// The oldest version's numbers, [22, 18] for 22.18. Nil when any version will do.
    var minimum: [Int]?

    init(program: String, minimum: [Int]? = nil) {
        self.program = program
        self.minimum = minimum
    }
    /// Reads `program` or `program>=1.2.3`. Nil for anything else.
    init?(_ text: String) {
        let parts = text.components(separatedBy: ">=")
        guard parts.count <= 2, let name = parts.first, !name.isEmpty, name.count <= 40,
              name.unicodeScalars.allSatisfy({ ("a" ... "z").contains($0) || ("0" ... "9").contains($0) || "-_.+".unicodeScalars.contains($0) }),
              let first = name.unicodeScalars.first, ("a" ... "z").contains(first) else { return nil }
        program = name
        if parts.count == 2 {
            let numbers = parts[1].split(separator: ".", omittingEmptySubsequences: false).map { Int($0) }
            guard !numbers.isEmpty, numbers.count <= 4, numbers.allSatisfy({ ($0 ?? -1) >= 0 }) else { return nil }
            minimum = numbers.compactMap { $0 }
        } else {
            minimum = nil
        }
    }

    /// The oldest version as it is written: "22.18". Nil when any will do.
    var version: String? { minimum.map { $0.map(String.init).joined(separator: ".") } }
}

/// A set of tasks run together, with a version that results record: a result is comparable with another only
/// on the same suite and version.
struct BenchSuite: Identifiable, Equatable, Sendable {
    let id: String
    var version: Int
    var title: String
    var tasks: [BenchTask]
    var folder: URL
    /// The suite's tiers, smallest first. Empty for a suite that is all one tier.
    var tiers: [BenchTask.Tier] = []
    /// Whether this is the suite the window offers first.
    var `default` = false
    /// Whether its tasks are still being checked against real models: the window says so, and its results are a first look.
    var preview = false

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
        let tiers: [BenchTask.Tier]?
        let `default`: Bool?
        let preview: Bool?
    }

    /// Reads a suite and every task in it. A task whose files are not all there, or whose words are not what
    /// the runner takes, makes the whole suite unreadable: a suite runs as a whole or not at all.
    static func load(_ folder: URL) throws -> BenchSuite {
        let decoder = JSONDecoder()
        guard let data = try? Data(contentsOf: folder.appendingPathComponent("suite.json")) else {
            throw Fault.unreadable(folder.lastPathComponent + "/suite.json")
        }
        guard let file = try? decoder.decode(File.self, from: data), name(file.id), !file.tasks.isEmpty,
              Set(file.tasks).count == file.tasks.count, (file.tiers ?? []) == (file.tiers ?? []).sorted(),
              Set(file.tiers ?? []).count == (file.tiers ?? []).count else {
            throw Fault.invalid("\(folder.lastPathComponent)/suite.json is not a suite.")
        }
        let tiers = file.tiers ?? []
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
            // Version 2's fields, where a task has them. In a suite with tiers every task is in one of them.
            guard task.requirements.count == task.requires.count,
                  (task.expectedFiles ?? []).allSatisfy(Self.relative), task.minutes.map({ $0 > 0 && $0.isFinite }) ?? true,
                  task.order.map({ $0 > 0 }) ?? true, (task.testCommands ?? []).allSatisfy({ !$0.isEmpty && printable($0) }),
                  (task.verify.groups ?? []).allSatisfy(name), Set(task.verify.groups ?? []).count == (task.verify.groups ?? []).count,
                  tiers.isEmpty || task.tier.map(tiers.contains) == true else {
                throw Fault.invalid("\(id)/task.json is not a task.")
            }
            tasks.append(task)
        }
        return BenchSuite(id: file.id, version: file.version, title: file.title ?? file.id, tasks: tasks, folder: folder,
                          tiers: tiers, default: file.default ?? false, preview: file.preview ?? false)
    }

    /// The tasks of a tier and of every tier below it, in their `order`: Standard is Quick's tasks and Standard's
    /// own. A suite without tiers is all one tier, whichever is asked for.
    func tier(_ tier: BenchTask.Tier) -> BenchSuite {
        guard !tiers.isEmpty else { return self }
        var copy = self
        copy.title = tier.title
        copy.tasks = tasks.enumerated()
            .filter { _, task in task.tier.map { $0 <= tier } ?? false }
            .sorted { ($0.element.order ?? Int.max, $0.offset) < ($1.element.order ?? Int.max, $1.offset) }
            .map(\.element)
        return copy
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

/// The programs tasks need, as a chat's shell finds them, and their versions. A task whose program is missing, or
/// older than it needs, is left out of a run, with the reason. OpenClaw's is looked for too: the benchmark starts it
/// itself, and on an engine other than oMLX the app's list of harnesses can't say whether it is installed.
struct BenchToolchains: Equatable, Sendable {
    /// Each program and where it is, nil where it is missing.
    var found: [String: String?] = [:]
    /// Each program's version as it says it, [24, 11, 1] for Node.js 24.11.1. A program that was not asked, or did
    /// not say, has none, and any version of it will do.
    var versions: [String: [Int]] = [:]

    func has(_ program: String) -> Bool { (found[program] ?? nil) != nil }
    /// What a task needs that is not here, by the program's name. Empty when it can run, versions aside.
    func missing(for task: BenchTask) -> [String] { task.requirements.map(\.program).filter { !has($0) } }
    /// What a task needs that is here in an older version than it needs, by the program's name.
    func old(for task: BenchTask) -> [String] {
        task.requirements.filter { requirement in
            guard has(requirement.program), let minimum = requirement.minimum, let version = versions[requirement.program] else { return false }
            return !Self.atLeast(version, minimum)
        }.map(\.program)
    }
    /// Why a task cannot run here, in a few words: "Needs Node.js 22.18 or later (this Mac has 20.11.1)". Nil when it can.
    func reason(for task: BenchTask) -> String? {
        let missing = Set(missing(for: task)), old = Set(old(for: task))
        let needs = task.requirements.filter { missing.contains($0.program) || old.contains($0.program) }.map { requirement in
            Self.title(requirement.program, version: requirement.version)
                + (old.contains(requirement.program) ? " (this Mac has " + (versions[requirement.program] ?? []).map(String.init).joined(separator: ".") + ")" : "")
        }
        return needs.isEmpty ? nil : "Needs " + needs.joined(separator: " and ")
    }
    /// A program as a person knows it, with the oldest version that will do: "Python 3.9 or later", "Node.js".
    static func title(_ program: String, version: String? = nil) -> String {
        let name = switch program {
        case "python3": version == nil ? "Python 3" : "Python"
        case "node": "Node.js"
        case "go": "Go"
        case "cargo": "Rust"
        case "swiftc": "Swift"
        default: program
        }
        return name + (version.map { " \($0) or later" } ?? "")
    }
    /// Whether a version is the oldest that will do or later: 22.18.0 is 22.18 or later, 22.9 is not.
    static func atLeast(_ version: [Int], _ minimum: [Int]) -> Bool {
        for index in 0 ..< max(version.count, minimum.count) {
            let have = index < version.count ? version[index] : 0, need = index < minimum.count ? minimum[index] : 0
            if have != need { return have > need }
        }
        return true
    }
    /// The programs whose version is asked, and how each says it.
    static let versioned = ["node", "python3", "go", "cargo", "swiftc"]
    /// A version in a line a program printed: "v24.11.1", "Python 3.9.6", "go version go1.23.4 darwin/arm64",
    /// "cargo 1.83.0 (5ffbef321 2024-10-29)", "swift-driver version: 1.115 Apple Swift version 6.0.3 (…)". Nil
    /// where there is none.
    static func version(_ line: String) -> [Int]? {
        var text = Substring(line)
        // swiftc names its driver's version first.
        if let swift = line.range(of: "Swift version ") { text = line[swift.upperBound...] }
        guard let start = text.firstIndex(where: \.isNumber) else { return nil }
        let numbers = text[start...].prefix { $0.isNumber || $0 == "." }.split(separator: ".").prefix(4).compactMap { Int($0) }
        return numbers.count >= 2 ? numbers : nil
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
            // The system's python3, swiftc and git without the developer tools are stand-ins.
            if ["python3", "swiftc", "git"].contains(program), path == "/usr/bin/" + program, !developerTools { path = nil }
            result.found[program] = path
        }
        return result
    }
    /// What each program said of its version, one line each in the order asked, "-" for one that said none.
    mutating func read(versions text: String, programs: [String]) {
        let lines = text.split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }.suffix(programs.count)
        guard lines.count == programs.count else { return }
        for (program, line) in zip(programs, lines) { versions[program] = Self.version(line) }
    }

    /// Asks the account's login shell, as a chat's harness would find them, and each one found its version. The
    /// shell finds them by its own PATH and settings, as for a harness; `go` says its version as `go version`.
    @concurrent static func look(shell: ChatShell = .account, environment: [String: String] = env,
                                 programs: [String] = ["python3", "node", "sh", "git", "go", "cargo", "swiftc", "openclaw"]) async -> BenchToolchains {
        let script = "for p in \"$@\"; do command -v \"$p\" 2>/dev/null || echo -; done"
        let command = [shell.path] + shell.arguments(["/bin/sh", "-c", script, "sh"] + programs)
        let text = await BenchProcess.output(command, environment: environment, patience: .seconds(15)) ?? ""
        // `xcode-select -p` answers without a dialog, unlike the stand-ins it decides about.
        let tools = await BenchProcess.output(["/usr/bin/xcode-select", "-p"], environment: environment) != nil
        var result = parse(text, programs: programs, developerTools: tools)
        let asked = versioned.filter { result.found[$0].flatMap { $0 } != nil }
        guard !asked.isEmpty else { return result }
        let paths = asked.compactMap { result.found[$0] ?? nil }
        let ask = """
            for p in "$@"; do
              case "${p##*/}" in go) v=$("$p" version 2>&1 </dev/null);; *) v=$("$p" --version 2>&1 </dev/null);; esac
              v=$(printf '%s\\n' "$v" | grep -m 1 '[0-9]\\.[0-9]'); echo "${v:--}"
            done
            """
        let said = await BenchProcess.output([shell.path] + shell.arguments(["/bin/sh", "-c", ask, "sh"] + paths), environment: environment,
                                             patience: .seconds(30)) ?? ""
        result.read(versions: said, programs: asked)
        return result
    }
}
